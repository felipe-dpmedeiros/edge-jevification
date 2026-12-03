#include "jev_dense.h"

#include <algorithm>
#include <cmath>

namespace jev {

static const char * const NYU13[13] = { "bed", "books", "ceiling", "chair", "floor", "furniture", "objects", "picture", "sofa",
                                        "table", "tv", "wall", "window" };

const char * const * JevDense::seg_classes() { return NYU13; }

const char * JevDense::instruction(DenseTask t) {
    switch (t) {
        case DenseTask::Seg:
            return "Segment the image: give every pixel one of these classes: bed, books, ceiling, chair, floor, furniture, objects, "
                   "picture, sofa, table, tv, wall, window.";
        case DenseTask::Depth: return "Estimate the depth of every pixel of the image, in meters.";
        case DenseTask::Normal: return "Estimate the surface normal of every pixel of the image.";
    }
    return "";
}

int JevDense::channels(DenseTask t) { return t == DenseTask::Seg ? 13 : t == DenseTask::Depth ? 1 : 3; }

const char * JevDense::name(DenseTask t) { return t == DenseTask::Seg ? "seg" : t == DenseTask::Depth ? "depth" : "normal"; }

bool JevDense::init(Backend & be, const Model & m, std::string & err) {
    be_ = &be;
    gh_ = (int) m.kv_int("jev.dense.grid_h", 18);
    gw_ = (int) m.kv_int("jev.dense.grid_w", 24);
    sub_ = (int) m.kv_int("jev.dense.sub", 8);
    in_h_ = (int) m.kv_int("jev.dense.input_h", 576);
    in_w_ = (int) m.kv_int("jev.dense.input_w", 768);
    const char * need[] = { "dense.queries", "dense.q_vis.weight", "dense.q_vis.bias" };
    for (const char * n : need)
        if (!m.has(n)) { err = std::string("jev-dense.gguf sem ") + n; return false; }
    for (DenseTask t : { DenseTask::Seg, DenseTask::Depth, DenseTask::Normal }) {
        const std::string p = std::string("dense.") + name(t);
        if (!m.has(p + ".2.weight")) { err = "jev-dense.gguf sem a cabeça " + std::string(name(t)); return false; }
        if (m.get(p + ".2.weight")->ne[1] != 4 * sub_ * sub_ * channels(t)) { err = "cabeça densa com forma inesperada: " + p; return false; }
    }
    if (m.get("dense.queries")->ne[1] != gh_ * gw_ || m.get("dense.queries")->ne[0] != HIDDEN) { err = "consultas densas com forma inesperada"; return false; }
    m_ = &m;
    return true;
}

bool JevDense::queries(const float * vis, std::vector<float> & q) {
    const Model & m = *m_;
    const int n = this->n();
    Graph g(*be_, 64);
    ggml_tensor * v = ggml_new_tensor_2d(g.ctx, GGML_TYPE_F32, HIDDEN, n);
    ggml_set_input(v);
    ggml_tensor * x = ggml_add(g.ctx, linear(g.ctx, m.get("dense.q_vis.weight"), m.get("dense.q_vis.bias"), v), m.get("dense.queries"));
    ggml_set_output(x);
    ggml_build_forward_expand(g.gf, x);
    if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
    Graph::set(v, vis, (size_t) n * HIDDEN * sizeof(float));
    if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
    q.resize((size_t) n * HIDDEN);
    Graph::get(x, q.data(), q.size() * sizeof(float));
    return true;
}

bool JevDense::readout(DenseTask t, const std::vector<float> & hq, DenseMap & out) {
    const Model & m = *m_;
    const int n = this->n(), c = channels(t), win = 2 * sub_, per = win * win * c;
    if (hq.size() != (size_t) n * HIDDEN) return false;
    const std::string p = std::string("dense.") + name(t);
    Graph g(*be_, 64);
    ggml_tensor * h = ggml_new_tensor_2d(g.ctx, GGML_TYPE_F32, HIDDEN, n);
    ggml_set_input(h);
    ggml_tensor * x = linear(g.ctx, m.get(p + ".0.weight"), m.get(p + ".0.bias"), h);
    x = ggml_silu(g.ctx, x);
    x = linear(g.ctx, m.get(p + ".2.weight"), m.get(p + ".2.bias"), x);   // [win*win*c, n]
    ggml_set_output(x);
    ggml_build_forward_expand(g.gf, x);
    if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
    Graph::set(h, hq.data(), hq.size() * sizeof(float));
    if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
    std::vector<float> o((size_t) n * per);
    Graph::get(x, o.data(), o.size() * sizeof(float));

    // dense.py::assemble: F.fold com janela win, passo sub, preenchimento sub/2, peso em tenda separável, dividido pela soma
    // dos pesos. Cada consulta tem o bloco (linha, coluna, canal), com o canal variando mais rápido.
    const int W = gw_ * sub_, H = gh_ * sub_, pad = sub_ / 2;
    std::vector<float> tent(win);
    for (int k = 0; k < win; ++k) tent[k] = 1.f - std::fabs((float) k + 0.5f - (float) sub_) / (float) sub_;
    out.task = t; out.w = W; out.h = H; out.c = c;
    out.raw.assign((size_t) c * H * W, 0.f);
    std::vector<float> den((size_t) H * W, 0.f);
    for (int i = 0; i < n; ++i) {
        const int bi = i / gw_, bj = i % gw_;
        const float * oi = o.data() + (size_t) i * per;
        for (int kr = 0; kr < win; ++kr) {
            const int y = bi * sub_ - pad + kr;
            if (y < 0 || y >= H) continue;
            for (int kc = 0; kc < win; ++kc) {
                const int xx = bj * sub_ - pad + kc;
                if (xx < 0 || xx >= W) continue;
                const float wgt = tent[kr] * tent[kc];
                const float * v = oi + (size_t) (kr * win + kc) * c;
                for (int ch = 0; ch < c; ++ch) out.raw[((size_t) ch * H + y) * W + xx] += wgt * v[ch];
                den[(size_t) y * W + xx] += wgt;
            }
        }
    }
    for (int ch = 0; ch < c; ++ch)
        for (size_t k = 0; k < (size_t) H * W; ++k) out.raw[(size_t) ch * H * W + k] /= std::max(den[k], 1e-12f);
    return true;
}

void dense_depth_m(const DenseMap & m, std::vector<float> & depth) {
    depth.resize((size_t) m.w * m.h);
    for (size_t k = 0; k < depth.size(); ++k) depth[k] = std::exp(std::min(5.f, std::max(-5.f, m.raw[k])));
}

void dense_normals(const DenseMap & m, std::vector<float> & n3) {
    const size_t N = (size_t) m.w * m.h;
    n3.resize(N * 3);
    for (size_t k = 0; k < N; ++k) {
        const float x = m.raw[k], y = m.raw[N + k], z = m.raw[2 * N + k];
        const float s = 1.f / std::max(std::sqrt(x * x + y * y + z * z), 1e-12f);   // F.normalize: eps 1e-12
        n3[k * 3] = x * s; n3[k * 3 + 1] = y * s; n3[k * 3 + 2] = z * s;
    }
}

void dense_classes(const DenseMap & m, std::vector<uint8_t> & cls) {
    const size_t N = (size_t) m.w * m.h;
    cls.resize(N);
    for (size_t k = 0; k < N; ++k) {
        int best = 0;
        for (int ch = 1; ch < m.c; ++ch)
            if (m.raw[(size_t) ch * N + k] > m.raw[(size_t) best * N + k]) best = ch;
        cls[k] = (uint8_t) best;
    }
}

static float percentile(std::vector<float> v, float q) {
    if (v.empty()) return 0.f;
    const size_t k = std::min(v.size() - 1, (size_t) std::lround(q * (float) (v.size() - 1)));
    std::nth_element(v.begin(), v.begin() + (long) k, v.end());
    return v[k];
}

void depth_to_disparity(const std::vector<float> & depth, std::vector<float> & disp) {
    disp.resize(depth.size());
    for (size_t k = 0; k < depth.size(); ++k) disp[k] = 1.f / std::max(depth[k], 1e-3f);
    const float lo = percentile(disp, 0.02f), hi = percentile(disp, 0.98f);
    const float s = 1.f / std::max(hi - lo, 1e-6f);
    for (float & d : disp) d = std::min(1.f, std::max(0.f, (d - lo) * s));
}

// índices e pesos de uma linha do bilinear do PyTorch (align_corners=False, sem antialias)
static void lin_coeffs(int in, int out, std::vector<int> & i0, std::vector<int> & i1, std::vector<float> & l1) {
    i0.resize(out); i1.resize(out); l1.resize(out);
    const float scale = (float) in / (float) out;
    for (int d = 0; d < out; ++d) {
        float s = ((float) d + 0.5f) * scale - 0.5f;
        if (s < 0) s = 0;
        int a = (int) s;
        if (a > in - 1) a = in - 1;
        i0[d] = a;
        i1[d] = a + (a < in - 1 ? 1 : 0);
        l1[d] = s - (float) a;
    }
}

void resize_rgb_bilinear(const uint8_t * src, int sw, int sh, uint8_t * dst, int dw, int dh) {
    std::vector<int> x0, x1, y0, y1;
    std::vector<float> lx, ly;
    lin_coeffs(sw, dw, x0, x1, lx);
    lin_coeffs(sh, dh, y0, y1, ly);
    for (int y = 0; y < dh; ++y) {
        const uint8_t * r0 = src + (size_t) y0[y] * sw * 3, * r1 = src + (size_t) y1[y] * sw * 3;
        for (int x = 0; x < dw; ++x) {
            for (int c = 0; c < 3; ++c) {
                const float a = (1 - lx[x]) * r0[x0[x] * 3 + c] + lx[x] * r0[x1[x] * 3 + c];
                const float b = (1 - lx[x]) * r1[x0[x] * 3 + c] + lx[x] * r1[x1[x] * 3 + c];
                const float v = (1 - ly[y]) * a + ly[y] * b;
                dst[((size_t) y * dw + x) * 3 + c] = (uint8_t) std::min(255.f, std::max(0.f, std::nearbyint(v)));
            }
        }
    }
}

void resize_f32_bilinear(const float * src, int sw, int sh, int c, float * dst, int dw, int dh) {
    std::vector<int> x0, x1, y0, y1;
    std::vector<float> lx, ly;
    lin_coeffs(sw, dw, x0, x1, lx);
    lin_coeffs(sh, dh, y0, y1, ly);
    for (int y = 0; y < dh; ++y) {
        const float * r0 = src + (size_t) y0[y] * sw * c, * r1 = src + (size_t) y1[y] * sw * c;
        for (int x = 0; x < dw; ++x)
            for (int k = 0; k < c; ++k) {
                const float a = (1 - lx[x]) * r0[x0[x] * c + k] + lx[x] * r0[x1[x] * c + k];
                const float b = (1 - lx[x]) * r1[x0[x] * c + k] + lx[x] * r1[x1[x] * c + k];
                dst[((size_t) y * dw + x) * c + k] = (1 - ly[y]) * a + ly[y] * b;
            }
    }
}

}  // namespace jev
