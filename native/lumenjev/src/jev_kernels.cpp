#include "jev_kernels.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <vector>

#if defined(__aarch64__) && defined(__ARM_NEON) && defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
#define JEV_NEON_KERNELS 1
#include <arm_neon.h>
#else
#define JEV_NEON_KERNELS 0
#endif

namespace jev {

constexpr int    MAX_TASKS = 16;   // fatias de memória de trabalho: a atenção usa no máximo este número de threads
constexpr int    QT        = 8;    // consultas por ladrilho (as 8 faixas de um vetor fp16)
constexpr int    KB        = 64;   // chaves por bloco do softmax
constexpr int    KS        = 16;   // chaves por sub-bloco do produto Q·K (16 acumuladores)
constexpr size_t ALIGN     = 64;

struct AttnScratch {
    std::vector<uint8_t> buf;
    size_t per_thread = 0;
    int    n_head     = 0;
};

AttnScratch * attn_scratch_new() { return new AttnScratch(); }
void attn_scratch_free(AttnScratch * s) { delete s; }

bool fast_kernels() {
#if JEV_NEON_KERNELS
    static const bool on = [] { const char * e = getenv("JEV_KERNELS"); return !(e && e[0] == '0'); }();
    return on;
#else
    return false;
#endif
}

#if JEV_NEON_KERNELS

static inline size_t align_up(size_t x) { return (x + ALIGN - 1) & ~(ALIGN - 1); }

// exp(x) para x em [-87, 0] (ARM optimized routines, o mesmo polinômio do ggml; sem o ramo dos expoentes extremos)
static inline float32x4_t v_expf(float32x4_t x) {
    const float32x4_t r = vdupq_n_f32(0x1.8p23f);
    const float32x4_t z = vfmaq_f32(r, x, vdupq_n_f32(0x1.715476p+0f));
    const float32x4_t n = vsubq_f32(z, r);
    const float32x4_t b = vfmsq_f32(vfmsq_f32(x, n, vdupq_n_f32(0x1.62e4p-1f)), n, vdupq_n_f32(0x1.7f7d1cp-20f));
    const uint32x4_t  e = vshlq_n_u32(vreinterpretq_u32_f32(z), 23);
    const float32x4_t k = vreinterpretq_f32_u32(vaddq_u32(e, vreinterpretq_u32_f32(vdupq_n_f32(1.0f))));
    const float32x4_t u = vmulq_f32(b, b);
    const float32x4_t j = vfmaq_f32(vmulq_f32(vdupq_n_f32(0x1.ffffecp-1f), b),
                                    vfmaq_f32(vfmaq_f32(vdupq_n_f32(0x1.fffdb6p-2f), vdupq_n_f32(0x1.555e66p-3f), b),
                                              vfmaq_f32(vdupq_n_f32(0x1.573e2ep-5f), vdupq_n_f32(0x1.0e4020p-7f), b), u), u);
    return vfmaq_f32(k, j, k);
}

// ------------------------------------------------------------------------------------------------ GELU

// gelu(x) = x/2 * (1 + erf(x / sqrt(2))), com erfc(u) = 1 / (1 + a1 u + ... + a6 u^6)^16 (Abramowitz e Stegun 7.1.28,
// erro absoluto do erf abaixo de 3e-7): para x < 0, x/2 * erfc(u); para x >= 0, x - x/2 * erfc(u); u = |x| / sqrt(2).
static inline float32x4_t gelu_erf_v(float32x4_t x) {
    const float32x4_t u = vmulq_n_f32(vabsq_f32(x), 0.70710678118f);
    float32x4_t t = vfmaq_f32(vdupq_n_f32(0.0002765672f), u, vdupq_n_f32(0.0000430638f));
    t = vfmaq_f32(vdupq_n_f32(0.0001520143f), u, t);
    t = vfmaq_f32(vdupq_n_f32(0.0092705272f), u, t);
    t = vfmaq_f32(vdupq_n_f32(0.0422820123f), u, t);
    t = vfmaq_f32(vdupq_n_f32(0.0705230784f), u, t);
    t = vfmaq_f32(vdupq_n_f32(1.0f), u, t);
    float32x4_t r = vdivq_f32(vdupq_n_f32(1.0f), t);
    r = vmulq_f32(r, r);
    r = vmulq_f32(r, r);
    r = vmulq_f32(r, r);
    r = vmulq_f32(r, r);                                       // erfc(u)
    const float32x4_t neg = vmulq_f32(vmulq_n_f32(x, 0.5f), r);
    return vbslq_f32(vcltzq_f32(x), neg, vsubq_f32(x, neg));
}

static void gelu_fun(ggml_tensor * dst, const ggml_tensor * a, const ggml_tensor * b, int ith, int nth, void *) {
    const int64_t n = a->ne[0], L = a->ne[1];
    const float * bias = (const float *) b->data;
    const int64_t c0 = L * ith / nth, c1 = L * (ith + 1) / nth;
    for (int64_t c = c0; c < c1; ++c) {
        const float * x = (const float *) a->data + c * n;
        float * y = (float *) dst->data + c * n;
        int64_t i = 0;
        for (; i + 8 <= n; i += 8) {
            const float32x4_t v0 = gelu_erf_v(vaddq_f32(vld1q_f32(x + i), vld1q_f32(bias + i)));
            const float32x4_t v1 = gelu_erf_v(vaddq_f32(vld1q_f32(x + i + 4), vld1q_f32(bias + i + 4)));
            vst1q_f32(y + i, v0);
            vst1q_f32(y + i + 4, v1);
        }
        for (; i < n; i += 4) vst1q_f32(y + i, gelu_erf_v(vaddq_f32(vld1q_f32(x + i), vld1q_f32(bias + i))));
    }
}

// ------------------------------------------------------------------------------------------------ normalização

static void norm_fun(ggml_tensor * dst, const ggml_tensor * a, const ggml_tensor * w, const ggml_tensor * b, int ith, int nth, void * userdata) {
    const int64_t n = a->ne[0], L = a->ne[1];
    float eps;
    const uintptr_t bits = (uintptr_t) userdata;
    const uint32_t b32 = (uint32_t) bits;
    memcpy(&eps, &b32, sizeof(float));
    const float * wv = (const float *) w->data;
    const float * bv = (const float *) b->data;
    const int64_t c0 = L * ith / nth, c1 = L * (ith + 1) / nth;
    const float inv_n = 1.0f / (float) n;
    for (int64_t c = c0; c < c1; ++c) {
        const float * x = (const float *) a->data + c * n;
        float * y = (float *) dst->data + c * n;
        float32x4_t s0 = vdupq_n_f32(0), s1 = s0, s2 = s0, s3 = s0;
        int64_t i = 0;
        for (; i + 16 <= n; i += 16) {
            s0 = vaddq_f32(s0, vld1q_f32(x + i));
            s1 = vaddq_f32(s1, vld1q_f32(x + i + 4));
            s2 = vaddq_f32(s2, vld1q_f32(x + i + 8));
            s3 = vaddq_f32(s3, vld1q_f32(x + i + 12));
        }
        for (; i < n; i += 4) s0 = vaddq_f32(s0, vld1q_f32(x + i));
        const float mean = vaddvq_f32(vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3))) * inv_n;
        const float32x4_t vm = vdupq_n_f32(mean);
        s0 = s1 = s2 = s3 = vdupq_n_f32(0);
        for (i = 0; i + 16 <= n; i += 16) {
            const float32x4_t d0 = vsubq_f32(vld1q_f32(x + i), vm), d1 = vsubq_f32(vld1q_f32(x + i + 4), vm);
            const float32x4_t d2 = vsubq_f32(vld1q_f32(x + i + 8), vm), d3 = vsubq_f32(vld1q_f32(x + i + 12), vm);
            s0 = vfmaq_f32(s0, d0, d0); s1 = vfmaq_f32(s1, d1, d1); s2 = vfmaq_f32(s2, d2, d2); s3 = vfmaq_f32(s3, d3, d3);
        }
        for (; i < n; i += 4) { const float32x4_t d0 = vsubq_f32(vld1q_f32(x + i), vm); s0 = vfmaq_f32(s0, d0, d0); }
        const float var = vaddvq_f32(vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3))) * inv_n;
        const float32x4_t vs = vdupq_n_f32(1.0f / sqrtf(var + eps));
        for (i = 0; i < n; i += 4) {
            const float32x4_t d = vmulq_f32(vsubq_f32(vld1q_f32(x + i), vm), vs);
            vst1q_f32(y + i, vfmaq_f32(vld1q_f32(bv + i), d, vld1q_f32(wv + i)));
        }
    }
}

static void add_fun(ggml_tensor * dst, const ggml_tensor * a, const ggml_tensor * b, const ggml_tensor * r, int ith, int nth, void *) {
    const int64_t n = a->ne[0], L = a->ne[1];
    const float * bias = (const float *) b->data;
    const int64_t c0 = L * ith / nth, c1 = L * (ith + 1) / nth;
    for (int64_t c = c0; c < c1; ++c) {
        const float * x = (const float *) a->data + c * n;
        const float * res = (const float *) r->data + c * n;
        float * y = (float *) dst->data + c * n;
        for (int64_t i = 0; i < n; i += 4) vst1q_f32(y + i, vaddq_f32(vaddq_f32(vld1q_f32(x + i), vld1q_f32(bias + i)), vld1q_f32(res + i)));
    }
}

// ------------------------------------------------------------------------------------------------ atenção

struct AttnLayout { size_t kt, vt, qt, s, p, o, mean, total; };

static AttnLayout attn_layout(int64_t Lp, int D) {
    AttnLayout l{};
    size_t off = ALIGN;
    l.kt   = off; off += align_up((size_t) Lp * D * sizeof(float16_t));
    l.vt   = off; off += align_up((size_t) Lp * D * sizeof(float16_t));
    l.qt   = off; off += align_up((size_t) D * QT * sizeof(float16_t));
    l.s    = off; off += align_up((size_t) KB * QT * sizeof(float));
    l.p    = off; off += align_up((size_t) KB * QT * sizeof(float16_t));
    l.o    = off; off += align_up((size_t) QT * D * sizeof(float));
    l.mean = off; off += align_up((size_t) D * sizeof(float));
    l.total = off + ALIGN;
    return l;
}

// K de uma cabeça: tira a média por canal (uma constante por consulta, que o softmax cancela, assim como o bias do K) e
// grava em fp16 transposto, em sub-blocos de 16 chaves: kt[sub][canal][16 chaves].
static void pack_k(const float * k0, size_t stride, int64_t L, int64_t Lp, int D, float16_t * kt, float * mean) {
    for (int d = 0; d < D; d += 4) vst1q_f32(mean + d, vdupq_n_f32(0));
    for (int64_t kk = 0; kk < L; ++kk) {
        const float * row = k0 + kk * stride;
        for (int d = 0; d < D; d += 4) vst1q_f32(mean + d, vaddq_f32(vld1q_f32(mean + d), vld1q_f32(row + d)));
    }
    const float inv_l = 1.0f / (float) L;
    for (int d = 0; d < D; ++d) mean[d] *= inv_l;
    for (int64_t s0 = 0; s0 < Lp; s0 += KS) {
        float16_t * dst = kt + s0 * D;
        for (int r = 0; r < KS; ++r) {
            const int64_t kk = s0 + r;
            if (kk >= L) {
                for (int d = 0; d < D; ++d) dst[d * KS + r] = 0;
                continue;
            }
            const float * row = k0 + kk * stride;
            for (int d = 0; d < D; d += 4) {
                const float16x4_t h = vcvt_f16_f32(vsubq_f32(vld1q_f32(row + d), vld1q_f32(mean + d)));
                dst[(d + 0) * KS + r] = vget_lane_f16(h, 0);
                dst[(d + 1) * KS + r] = vget_lane_f16(h, 1);
                dst[(d + 2) * KS + r] = vget_lane_f16(h, 2);
                dst[(d + 3) * KS + r] = vget_lane_f16(h, 3);
            }
        }
    }
}

// V de uma cabeça em fp16, [chave][canal] (o bias do V entra na saída: os pesos somam 1)
static void pack_v(const float * v0, size_t stride, int64_t L, int D, float16_t * vt) {
    for (int64_t kk = 0; kk < L; ++kk) {
        const float * row = v0 + kk * stride;
        float16_t * dst = vt + kk * D;
        for (int d = 0; d < D; d += 4) vst1_f16(dst + d, vcvt_f16_f32(vld1q_f32(row + d)));
    }
}

// Um ladrilho de até 8 consultas, com o bias e a escala, em fp16 transposto: qt[canal][8 consultas]
static void pack_q(const float * q0, size_t stride, int nq, int D, const float * bias, float scale, float16_t * qt) {
    const float32x4_t vs = vdupq_n_f32(scale);
    for (int t = 0; t < QT; ++t) {
        if (t >= nq) {
            for (int d = 0; d < D; ++d) qt[d * QT + t] = 0;
            continue;
        }
        const float * row = q0 + t * stride;
        for (int d = 0; d < D; d += 4) {
            const float16x4_t h = vcvt_f16_f32(vmulq_f32(vaddq_f32(vld1q_f32(row + d), vld1q_f32(bias + d)), vs));
            qt[(d + 0) * QT + t] = vget_lane_f16(h, 0);
            qt[(d + 1) * QT + t] = vget_lane_f16(h, 1);
            qt[(d + 2) * QT + t] = vget_lane_f16(h, 2);
            qt[(d + 3) * QT + t] = vget_lane_f16(h, 3);
        }
    }
}

// S[chave][consulta] das 64 chaves do bloco: fmla em fp16, um acumulador por chave com as 8 consultas nas faixas
static void scores_block(const float16_t * kt, const float16_t * qt, int D, float * S) {
    for (int sb = 0; sb < KB / KS; ++sb) {
        const float16_t * kp = kt + (size_t) sb * KS * D;
        float16x8_t a0 = vdupq_n_f16(0), a1 = a0, a2 = a0, a3 = a0, a4 = a0, a5 = a0, a6 = a0, a7 = a0;
        float16x8_t b0 = a0, b1 = a0, b2 = a0, b3 = a0, b4 = a0, b5 = a0, b6 = a0, b7 = a0;
        for (int d = 0; d < D; ++d) {
            const float16x8_t qv = vld1q_f16(qt + d * QT);
            const float16x8_t ka = vld1q_f16(kp + d * KS);
            const float16x8_t kb = vld1q_f16(kp + d * KS + 8);
            a0 = vfmaq_laneq_f16(a0, qv, ka, 0); a1 = vfmaq_laneq_f16(a1, qv, ka, 1);
            a2 = vfmaq_laneq_f16(a2, qv, ka, 2); a3 = vfmaq_laneq_f16(a3, qv, ka, 3);
            a4 = vfmaq_laneq_f16(a4, qv, ka, 4); a5 = vfmaq_laneq_f16(a5, qv, ka, 5);
            a6 = vfmaq_laneq_f16(a6, qv, ka, 6); a7 = vfmaq_laneq_f16(a7, qv, ka, 7);
            b0 = vfmaq_laneq_f16(b0, qv, kb, 0); b1 = vfmaq_laneq_f16(b1, qv, kb, 1);
            b2 = vfmaq_laneq_f16(b2, qv, kb, 2); b3 = vfmaq_laneq_f16(b3, qv, kb, 3);
            b4 = vfmaq_laneq_f16(b4, qv, kb, 4); b5 = vfmaq_laneq_f16(b5, qv, kb, 5);
            b6 = vfmaq_laneq_f16(b6, qv, kb, 6); b7 = vfmaq_laneq_f16(b7, qv, kb, 7);
        }
        float * s = S + (size_t) sb * KS * QT;
#define JEV_S_OUT(K, ACC)                                                    \
        vst1q_f32(s + (K) * QT,     vcvt_f32_f16(vget_low_f16(ACC)));       \
        vst1q_f32(s + (K) * QT + 4, vcvt_f32_f16(vget_high_f16(ACC)));
        JEV_S_OUT(0, a0) JEV_S_OUT(1, a1) JEV_S_OUT(2, a2) JEV_S_OUT(3, a3)
        JEV_S_OUT(4, a4) JEV_S_OUT(5, a5) JEV_S_OUT(6, a6) JEV_S_OUT(7, a7)
        JEV_S_OUT(8, b0) JEV_S_OUT(9, b1) JEV_S_OUT(10, b2) JEV_S_OUT(11, b3)
        JEV_S_OUT(12, b4) JEV_S_OUT(13, b5) JEV_S_OUT(14, b6) JEV_S_OUT(15, b7)
#undef JEV_S_OUT
    }
}

// softmax em linha sobre o bloco: reescala o que já foi acumulado quando o máximo da consulta sobe, e grava os pesos
// do bloco em fp16, P[chave][consulta]
static void softmax_block(int nvalid, const float * S, float16_t * P, float * M, float * Lsum, float * O, int D) {
    float32x4_t mx0 = vld1q_f32(S), mx1 = vld1q_f32(S + 4);
    for (int j = 1; j < nvalid; ++j) {
        mx0 = vmaxq_f32(mx0, vld1q_f32(S + j * QT));
        mx1 = vmaxq_f32(mx1, vld1q_f32(S + j * QT + 4));
    }
    const float32x4_t vfloor = vdupq_n_f32(-86.0f);
    const float32x4_t m0 = vld1q_f32(M), m1 = vld1q_f32(M + 4);
    const float32x4_t n0 = vmaxq_f32(m0, mx0), n1 = vmaxq_f32(m1, mx1);
    float alpha[QT];
    vst1q_f32(alpha,     v_expf(vmaxq_f32(vsubq_f32(m0, n0), vfloor)));   // no primeiro bloco M = -inf e O ainda é zero
    vst1q_f32(alpha + 4, v_expf(vmaxq_f32(vsubq_f32(m1, n1), vfloor)));
    for (int t = 0; t < QT; ++t) {
        if (alpha[t] == 1.0f) continue;
        float * o = O + t * D;
        const float32x4_t va = vdupq_n_f32(alpha[t]);
        for (int d = 0; d < D; d += 4) vst1q_f32(o + d, vmulq_f32(vld1q_f32(o + d), va));
        Lsum[t] *= alpha[t];
    }
    vst1q_f32(M, n0);
    vst1q_f32(M + 4, n1);
    float32x4_t s0 = vdupq_n_f32(0), s1 = s0;
    for (int j = 0; j < nvalid; ++j) {
        const float32x4_t e0 = v_expf(vmaxq_f32(vsubq_f32(vld1q_f32(S + j * QT), n0), vfloor));
        const float32x4_t e1 = v_expf(vmaxq_f32(vsubq_f32(vld1q_f32(S + j * QT + 4), n1), vfloor));
        s0 = vaddq_f32(s0, e0);
        s1 = vaddq_f32(s1, e1);
        vst1q_f16(P + j * QT, vcombine_f16(vcvt_f16_f32(e0), vcvt_f16_f32(e1)));
    }
    vst1q_f32(Lsum,     vaddq_f32(vld1q_f32(Lsum), s0));
    vst1q_f32(Lsum + 4, vaddq_f32(vld1q_f32(Lsum + 4), s1));
}

// O[consulta][:] += soma_j P[j][consulta] * V[j][:] (fmla em fp16 dentro do bloco, acúmulo em f32 entre blocos)
static void pv_block(const float16_t * vt, int nvalid, const float16_t * P, float * O, int D) {
    for (int d0 = 0; d0 < D; d0 += 16) {
        float16x8_t a0 = vdupq_n_f16(0), a1 = a0, a2 = a0, a3 = a0, a4 = a0, a5 = a0, a6 = a0, a7 = a0;
        float16x8_t b0 = a0, b1 = a0, b2 = a0, b3 = a0, b4 = a0, b5 = a0, b6 = a0, b7 = a0;
        for (int j = 0; j < nvalid; ++j) {
            const float16x8_t p  = vld1q_f16(P + j * QT);
            const float16x8_t v0 = vld1q_f16(vt + (size_t) j * D + d0);
            const float16x8_t v1 = vld1q_f16(vt + (size_t) j * D + d0 + 8);
            a0 = vfmaq_laneq_f16(a0, v0, p, 0); a1 = vfmaq_laneq_f16(a1, v0, p, 1);
            a2 = vfmaq_laneq_f16(a2, v0, p, 2); a3 = vfmaq_laneq_f16(a3, v0, p, 3);
            a4 = vfmaq_laneq_f16(a4, v0, p, 4); a5 = vfmaq_laneq_f16(a5, v0, p, 5);
            a6 = vfmaq_laneq_f16(a6, v0, p, 6); a7 = vfmaq_laneq_f16(a7, v0, p, 7);
            b0 = vfmaq_laneq_f16(b0, v1, p, 0); b1 = vfmaq_laneq_f16(b1, v1, p, 1);
            b2 = vfmaq_laneq_f16(b2, v1, p, 2); b3 = vfmaq_laneq_f16(b3, v1, p, 3);
            b4 = vfmaq_laneq_f16(b4, v1, p, 4); b5 = vfmaq_laneq_f16(b5, v1, p, 5);
            b6 = vfmaq_laneq_f16(b6, v1, p, 6); b7 = vfmaq_laneq_f16(b7, v1, p, 7);
        }
#define JEV_O_ACC(T, A, B)                                                                                     \
        {                                                                                                      \
            float * o = O + (T) * D + d0;                                                                      \
            vst1q_f32(o,      vaddq_f32(vld1q_f32(o),      vcvt_f32_f16(vget_low_f16(A))));                    \
            vst1q_f32(o + 4,  vaddq_f32(vld1q_f32(o + 4),  vcvt_f32_f16(vget_high_f16(A))));                   \
            vst1q_f32(o + 8,  vaddq_f32(vld1q_f32(o + 8),  vcvt_f32_f16(vget_low_f16(B))));                    \
            vst1q_f32(o + 12, vaddq_f32(vld1q_f32(o + 12), vcvt_f32_f16(vget_high_f16(B))));                   \
        }
        JEV_O_ACC(0, a0, b0) JEV_O_ACC(1, a1, b1) JEV_O_ACC(2, a2, b2) JEV_O_ACC(3, a3, b3)
        JEV_O_ACC(4, a4, b4) JEV_O_ACC(5, a5, b5) JEV_O_ACC(6, a6, b6) JEV_O_ACC(7, a7, b7)
#undef JEV_O_ACC
    }
}

static void attn_fun(ggml_tensor * dst, int ith, int nth, void * userdata) {
    AttnScratch * sc = (AttnScratch *) userdata;
    const ggml_tensor * qkv = dst->src[0];
    const float * bias = (const float *) dst->src[1]->data;
    const int     W = (int) dst->ne[0];
    const int64_t L = dst->ne[1];
    const int     H = sc->n_head, D = W / H;
    const int64_t Lp = (L + KB - 1) / KB * KB;
    const size_t  stride = (size_t) 3 * W;                                 // floats por token na saída do qkv
    const float * x = (const float *) qkv->data;
    float * out = (float *) dst->data;
    const float scale = 1.0f / sqrtf((float) D);
    const AttnLayout lay = attn_layout(Lp, D);
    uint8_t * base = sc->buf.data() + (size_t) ith * sc->per_thread;
    base = (uint8_t *) (((uintptr_t) base + ALIGN - 1) & ~(uintptr_t) (ALIGN - 1));
    float16_t * kt = (float16_t *) (base + lay.kt);
    float16_t * vt = (float16_t *) (base + lay.vt);
    float16_t * qt = (float16_t *) (base + lay.qt);
    float *     S  = (float *)     (base + lay.s);
    float16_t * P  = (float16_t *) (base + lay.p);
    float *     O  = (float *)     (base + lay.o);
    float *     mean = (float *)   (base + lay.mean);
    float M[QT], Lsum[QT];

    for (int h = ith; h < H; h += nth) {                                   // cada thread fica com cabeças inteiras
        pack_k(x + W + (size_t) h * D, stride, L, Lp, D, kt, mean);
        pack_v(x + 2 * (size_t) W + (size_t) h * D, stride, L, D, vt);
        const float * bq = bias + (size_t) h * D;
        const float * bv = bias + 2 * (size_t) W + (size_t) h * D;
        for (int64_t iq = 0; iq < L; iq += QT) {
            const int nq = (int) std::min<int64_t>(QT, L - iq);
            pack_q(x + (size_t) iq * stride + (size_t) h * D, stride, nq, D, bq, scale, qt);
            memset(O, 0, (size_t) QT * D * sizeof(float));
            for (int t = 0; t < QT; ++t) { M[t] = -INFINITY; Lsum[t] = 0.0f; }
            for (int64_t kb0 = 0; kb0 < L; kb0 += KB) {
                const int nvalid = (int) std::min<int64_t>(KB, L - kb0);
                scores_block(kt + (size_t) kb0 * D, qt, D, S);
                softmax_block(nvalid, S, P, M, Lsum, O, D);
                pv_block(vt + (size_t) kb0 * D, nvalid, P, O, D);
            }
            for (int t = 0; t < nq; ++t) {
                const float32x4_t vinv = vdupq_n_f32(Lsum[t] > 0.0f ? 1.0f / Lsum[t] : 0.0f);
                float * o = out + (size_t) (iq + t) * W + (size_t) h * D;
                const float * acc = O + t * D;
                for (int d = 0; d < D; d += 4) vst1q_f32(o + d, vfmaq_f32(vld1q_f32(bv + d), vld1q_f32(acc + d), vinv));
            }
        }
    }
}

#endif  // JEV_NEON_KERNELS

// ------------------------------------------------------------------------------------------------ nós do grafo

static bool is_cols_f32(const ggml_tensor * x) {
    return x && x->type == GGML_TYPE_F32 && x->ne[2] == 1 && x->ne[3] == 1 && x->ne[0] % 4 == 0 && ggml_is_contiguous(x);
}

static bool is_vec_f32(const ggml_tensor * v, int64_t n) {
    return v && v->type == GGML_TYPE_F32 && v->ne[0] == n && ggml_nelements(v) == n;
}

ggml_tensor * gelu_erf_bias(ggml_context * ctx, ggml_tensor * x, ggml_tensor * bias) {
#if JEV_NEON_KERNELS
    if (!fast_kernels() || !is_cols_f32(x) || !is_vec_f32(bias, x->ne[0])) return nullptr;
    return ggml_map_custom2_inplace(ctx, x, bias, gelu_fun, GGML_N_TASKS_MAX, nullptr);
#else
    (void) ctx; (void) x; (void) bias;
    return nullptr;
#endif
}

ggml_tensor * layer_norm_fused(ggml_context * ctx, ggml_tensor * x, ggml_tensor * w, ggml_tensor * b, float eps) {
#if JEV_NEON_KERNELS
    if (!fast_kernels() || !is_cols_f32(x) || !is_vec_f32(w, x->ne[0]) || !is_vec_f32(b, x->ne[0])) return nullptr;
    uint32_t bits;
    memcpy(&bits, &eps, sizeof(bits));
    return ggml_map_custom3(ctx, x, w, b, norm_fun, GGML_N_TASKS_MAX, (void *) (uintptr_t) bits);
#else
    (void) ctx; (void) x; (void) w; (void) b; (void) eps;
    return nullptr;
#endif
}

ggml_tensor * add_bias_residual(ggml_context * ctx, ggml_tensor * x, ggml_tensor * bias, ggml_tensor * res) {
#if JEV_NEON_KERNELS
    if (!fast_kernels() || !is_cols_f32(x) || !is_cols_f32(res) || !ggml_are_same_shape(x, res) || !is_vec_f32(bias, x->ne[0])) return nullptr;
    return ggml_map_custom3_inplace(ctx, x, bias, res, add_fun, GGML_N_TASKS_MAX, nullptr);
#else
    (void) ctx; (void) x; (void) bias; (void) res;
    return nullptr;
#endif
}

ggml_tensor * mhsa_from_qkv(ggml_context * ctx, ggml_tensor * qkv, ggml_tensor * bias, int n_head, AttnScratch * scratch) {
#if JEV_NEON_KERNELS
    if (!fast_kernels() || !scratch || !is_cols_f32(qkv) || qkv->ne[0] % 3 != 0 || !is_vec_f32(bias, qkv->ne[0])) return nullptr;
    const int64_t W = qkv->ne[0] / 3, L = qkv->ne[1];
    if (n_head <= 0 || W % n_head != 0) return nullptr;
    const int D = (int) (W / n_head);
    if (D % 16 != 0 || D > 256 || L < 1) return nullptr;
    const AttnLayout lay = attn_layout((L + KB - 1) / KB * KB, D);
    if (scratch->per_thread < lay.total || scratch->buf.size() < lay.total * MAX_TASKS) {
        scratch->per_thread = lay.total;
        scratch->buf.assign(lay.total * MAX_TASKS, 0);
    }
    scratch->n_head = n_head;
    ggml_tensor * args[2] = { qkv, bias };
    return ggml_custom_4d(ctx, GGML_TYPE_F32, W, L, 1, 1, args, 2, attn_fun, MAX_TASKS, scratch);
#else
    (void) ctx; (void) qkv; (void) bias; (void) n_head; (void) scratch;
    return nullptr;
#endif
}

}  // namespace jev
