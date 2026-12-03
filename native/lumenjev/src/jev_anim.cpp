#include "jev_anim.h"

#include <algorithm>
#include <cmath>
#include <thread>

namespace jev {

namespace {

constexpr float PI2 = 6.28318530718f;

template <class F>
void parallel_rows(int h, int threads, F f) {
    threads = std::max(1, std::min(threads, h));
    if (threads == 1) { for (int y = 0; y < h; ++y) f(y); return; }
    std::vector<std::thread> ts;
    for (int t = 0; t < threads; ++t) ts.emplace_back([&, t] { for (int y = t; y < h; y += threads) f(y); });
    for (auto & th : ts) th.join();
}

// média numa janela (2r+1)^2 recortada na borda, por imagem integral
void box_mean(const float * src, int w, int h, int r, float * dst) {
    std::vector<double> I((size_t) (w + 1) * (h + 1), 0.0);
    for (int y = 0; y < h; ++y) {
        double row = 0;
        for (int x = 0; x < w; ++x) {
            row += src[(size_t) y * w + x];
            I[(size_t) (y + 1) * (w + 1) + x + 1] = I[(size_t) y * (w + 1) + x + 1] + row;
        }
    }
    for (int y = 0; y < h; ++y) {
        const int y0 = std::max(0, y - r), y1 = std::min(h - 1, y + r);
        for (int x = 0; x < w; ++x) {
            const int x0 = std::max(0, x - r), x1 = std::min(w - 1, x + r);
            const double s = I[(size_t) (y1 + 1) * (w + 1) + x1 + 1] - I[(size_t) y0 * (w + 1) + x1 + 1]
                           - I[(size_t) (y1 + 1) * (w + 1) + x0] + I[(size_t) y0 * (w + 1) + x0];
            dst[(size_t) y * w + x] = (float) (s / ((double) (x1 - x0 + 1) * (y1 - y0 + 1)));
        }
    }
}

inline float sample1(const float * m, int w, int h, float x, float y) {
    x = std::min((float) (w - 1), std::max(0.f, x));
    y = std::min((float) (h - 1), std::max(0.f, y));
    const int x0 = (int) x, y0 = (int) y, x1 = std::min(x0 + 1, w - 1), y1 = std::min(y0 + 1, h - 1);
    const float fx = x - (float) x0, fy = y - (float) y0;
    const float a = m[(size_t) y0 * w + x0] * (1 - fx) + m[(size_t) y0 * w + x1] * fx;
    const float b = m[(size_t) y1 * w + x0] * (1 - fx) + m[(size_t) y1 * w + x1] * fx;
    return a * (1 - fy) + b * fy;
}

inline void sample3(const uint8_t * img, int w, int h, float x, float y, uint8_t * out) {
    x = std::min((float) (w - 1), std::max(0.f, x));
    y = std::min((float) (h - 1), std::max(0.f, y));
    const int x0 = (int) x, y0 = (int) y, x1 = std::min(x0 + 1, w - 1), y1 = std::min(y0 + 1, h - 1);
    const float fx = x - (float) x0, fy = y - (float) y0;
    const uint8_t * p00 = img + ((size_t) y0 * w + x0) * 3, * p01 = img + ((size_t) y0 * w + x1) * 3;
    const uint8_t * p10 = img + ((size_t) y1 * w + x0) * 3, * p11 = img + ((size_t) y1 * w + x1) * 3;
    for (int c = 0; c < 3; ++c) {
        const float v = (p00[c] * (1 - fx) + p01[c] * fx) * (1 - fy) + (p10[c] * (1 - fx) + p11[c] * fx) * fy;
        out[c] = (uint8_t) std::min(255.f, v + 0.5f);
    }
}

float percentile(std::vector<float> v, float q) {
    if (v.empty()) return 0.f;
    const size_t k = std::min(v.size() - 1, (size_t) std::lround(q * (float) (v.size() - 1)));
    std::nth_element(v.begin(), v.begin() + (long) k, v.end());
    return v[k];
}

bool cancelled(const AnimParams & p) { return p.cancel && p.cancel->load(); }

void blur_gauss(const std::vector<float> & src, int w, int h, float sigma, std::vector<float> & dst, int threads) {
    const int r = std::max(1, (int) std::ceil(3.f * sigma));
    std::vector<float> k(2 * r + 1);
    float s = 0;
    for (int i = -r; i <= r; ++i) { k[i + r] = std::exp(-0.5f * (float) (i * i) / (sigma * sigma)); s += k[i + r]; }
    for (float & v : k) v /= s;
    std::vector<float> tmp(src.size());
    parallel_rows(h, threads, [&](int y) {
        for (int x = 0; x < w; ++x) {
            float a[3] = { 0, 0, 0 };
            for (int i = -r; i <= r; ++i) {
                const int xx = std::min(w - 1, std::max(0, x + i));
                const float * p = &src[((size_t) y * w + xx) * 3];
                a[0] += k[i + r] * p[0]; a[1] += k[i + r] * p[1]; a[2] += k[i + r] * p[2];
            }
            float * o = &tmp[((size_t) y * w + x) * 3];
            o[0] = a[0]; o[1] = a[1]; o[2] = a[2];
        }
    });
    dst.resize(src.size());
    parallel_rows(h, threads, [&](int y) {
        for (int x = 0; x < w; ++x) {
            float a[3] = { 0, 0, 0 };
            for (int i = -r; i <= r; ++i) {
                const int yy = std::min(h - 1, std::max(0, y + i));
                const float * p = &tmp[((size_t) yy * w + x) * 3];
                a[0] += k[i + r] * p[0]; a[1] += k[i + r] * p[1]; a[2] += k[i + r] * p[2];
            }
            float * o = &dst[((size_t) y * w + x) * 3];
            o[0] = a[0]; o[1] = a[1]; o[2] = a[2];
        }
    });
}

void begin_frames(GifFrames & out, int w, int h, const AnimParams & p) {
    out.w = w; out.h = h; out.delay_cs = p.delay_cs;
    out.rgb.assign((size_t) p.frames, std::vector<uint8_t>((size_t) w * h * 3));
}

}  // namespace

void guided_filter(const uint8_t * rgb, int w, int h, float * p, int c, int radius, float eps, int threads) {
    const size_t N = (size_t) w * h;
    std::vector<float> I(N), mI(N), mII(N), tmp(N);
    for (size_t k = 0; k < N; ++k) I[k] = (0.299f * rgb[k * 3] + 0.587f * rgb[k * 3 + 1] + 0.114f * rgb[k * 3 + 2]) / 255.f;
    box_mean(I.data(), w, h, radius, mI.data());
    for (size_t k = 0; k < N; ++k) tmp[k] = I[k] * I[k];
    box_mean(tmp.data(), w, h, radius, mII.data());
    std::vector<std::vector<float>> chans((size_t) c, std::vector<float>(N));
    for (size_t k = 0; k < N; ++k) for (int ch = 0; ch < c; ++ch) chans[ch][k] = p[k * c + ch];
    parallel_rows(c, std::min(threads, c), [&](int ch) {
        std::vector<float> & P = chans[ch];
        std::vector<float> mP(N), mIP(N), a(N), b(N), t2(N);
        box_mean(P.data(), w, h, radius, mP.data());
        for (size_t k = 0; k < N; ++k) t2[k] = I[k] * P[k];
        box_mean(t2.data(), w, h, radius, mIP.data());
        for (size_t k = 0; k < N; ++k) {
            const float var = mII[k] - mI[k] * mI[k], cov = mIP[k] - mI[k] * mP[k];
            a[k] = cov / (var + eps);
            b[k] = mP[k] - a[k] * mI[k];
        }
        box_mean(a.data(), w, h, radius, mP.data());
        box_mean(b.data(), w, h, radius, mIP.data());
        for (size_t k = 0; k < N; ++k) P[k] = mP[k] * I[k] + mIP[k];
    });
    for (size_t k = 0; k < N; ++k) for (int ch = 0; ch < c; ++ch) p[k * c + ch] = chans[ch][k];
}

bool anim_parallax(const uint8_t * rgb, int w, int h, const float * disp, const AnimParams & p, GifFrames & out, const FrameSink & sink) {
    // plano de foco: a mediana da disparidade no terço central (o assunto fica parado, o resto gira em volta dele)
    std::vector<float> center;
    for (int y = h / 3; y < 2 * h / 3; ++y)
        for (int x = w / 3; x < 2 * w / 3; ++x) center.push_back(disp[(size_t) y * w + x]);
    const float d0 = percentile(center, 0.5f);
    const float side = (float) std::min(w, h);
    const float amp = 0.03f * side;                     // deslocamento entre disparidade 1 e 0, em pixels
    const float zoom = 1.f + 2.f * amp * std::max(d0, 1.f - d0) / side + 0.01f;   // esconde as bordas que entram
    const float cx = 0.5f * (float) w, cy = 0.5f * (float) h;
    const int K = 24;
    begin_frames(out, w, h, p);
    for (int k = 0; k < p.frames; ++k) {
        if (cancelled(p)) return false;
        const float th = PI2 * (float) k / (float) p.frames;
        const float sx = amp * std::cos(th), sy = 0.6f * amp * std::sin(th);
        uint8_t * dst = out.rgb[k].data();
        parallel_rows(h, p.threads, [&](int y) {
            const float yt = cy + ((float) y + 0.5f - cy) / zoom - 0.5f;
            for (int x = 0; x < w; ++x) {
                const float xt = cx + ((float) x + 0.5f - cx) / zoom - 0.5f;
                float xs = xt + d0 * sx, ys = yt + d0 * sy;      // sem encontro: o plano do fundo (disparidade 0)
                float prev_f = 0.f, prev_d = 1.f;
                for (int s = 0; s <= K; ++s) {
                    const float dl = 1.f - (float) s / (float) K;
                    const float ox = xt - (dl - d0) * sx, oy = yt - (dl - d0) * sy;
                    const float f = sample1(disp, w, h, ox, oy) - dl;
                    if (f >= 0.f) {
                        if (s == 0) { xs = ox; ys = oy; }
                        else {
                            const float t = prev_f / (prev_f - f);
                            const float ds = prev_d + t * (dl - prev_d);
                            xs = xt - (ds - d0) * sx; ys = yt - (ds - d0) * sy;
                        }
                        break;
                    }
                    prev_f = f; prev_d = dl;
                }
                sample3(rgb, w, h, xs, ys, dst + ((size_t) y * w + x) * 3);
            }
        });
        if (sink) sink(k, p.frames, dst);
    }
    return true;
}

bool anim_focus(const uint8_t * rgb, int w, int h, const float * disp, const AnimParams & p, GifFrames & out, const FrameSink & sink) {
    const size_t N = (size_t) w * h;
    const float side = (float) std::min(w, h);
    // pilha de desfoques (sigma em pixels, escalado pelo tamanho da foto: 8 px a 512)
    const float rel[] = { 0.f, 1.f, 2.f, 3.5f, 5.5f, 8.f };
    const int L = 6;
    float sig[L];
    for (int i = 0; i < L; ++i) sig[i] = rel[i] * side / 512.f;
    std::vector<std::vector<float>> stack(L);
    stack[0].resize(N * 3);
    for (size_t k = 0; k < N * 3; ++k) stack[0][k] = rgb[k];
    for (int i = 1; i < L; ++i) {
        if (cancelled(p)) return false;
        blur_gauss(stack[0], w, h, sig[i], stack[i], p.threads);
    }
    std::vector<float> dv(disp, disp + N);
    const float lo = percentile(dv, 0.05f), hi = percentile(dv, 0.95f);
    const float span = std::max(hi - lo, 0.05f);
    begin_frames(out, w, h, p);
    for (int k = 0; k < p.frames; ++k) {
        if (cancelled(p)) return false;
        const float u = 0.5f - 0.5f * std::cos(PI2 * (float) k / (float) p.frames);   // 0 -> 1 -> 0
        const float f = hi + (lo - hi) * u;                                            // do perto ao longe e de volta
        uint8_t * dst = out.rgb[k].data();
        parallel_rows(h, p.threads, [&](int y) {
            for (int x = 0; x < w; ++x) {
                const size_t q = (size_t) y * w + x;
                const float s = std::min(sig[L - 1], sig[L - 1] * std::fabs(disp[q] - f) / span);
                int i = 0;
                while (i < L - 2 && s > sig[i + 1]) ++i;
                const float t = std::min(1.f, std::max(0.f, (s - sig[i]) / std::max(sig[i + 1] - sig[i], 1e-6f)));
                for (int c = 0; c < 3; ++c) {
                    const float v = stack[i][q * 3 + c] * (1 - t) + stack[i + 1][q * 3 + c] * t;
                    dst[q * 3 + c] = (uint8_t) std::min(255.f, std::max(0.f, v + 0.5f));
                }
            }
        });
        if (sink) sink(k, p.frames, dst);
    }
    return true;
}

void downscale_rgb_area(const uint8_t * rgb, int w, int h, int W, int H, std::vector<uint8_t> & out) {
    out.assign((size_t) W * H * 3, 0);
    const double sx = (double) w / W, sy = (double) h / H;
    for (int Y = 0; Y < H; ++Y) {
        const double fy0 = Y * sy, fy1 = (Y + 1) * sy;
        const int y0 = (int) fy0, y1 = std::min(h, (int) std::ceil(fy1));
        for (int X = 0; X < W; ++X) {
            const double fx0 = X * sx, fx1 = (X + 1) * sx;
            const int x0 = (int) fx0, x1 = std::min(w, (int) std::ceil(fx1));
            double acc[3] = { 0, 0, 0 }, wsum = 0;
            for (int y = y0; y < y1; ++y) {
                const double wy = std::min(fy1, (double) y + 1) - std::max(fy0, (double) y);
                for (int x = x0; x < x1; ++x) {
                    const double wt = wy * (std::min(fx1, (double) x + 1) - std::max(fx0, (double) x));
                    const uint8_t * px = rgb + ((size_t) y * w + x) * 3;
                    acc[0] += wt * px[0]; acc[1] += wt * px[1]; acc[2] += wt * px[2];
                    wsum += wt;
                }
            }
            uint8_t * o = out.data() + ((size_t) Y * W + X) * 3;
            for (int k = 0; k < 3; ++k) o[k] = (uint8_t) std::lround(std::min(255.0, acc[k] / std::max(wsum, 1e-9)));
        }
    }
}

bool anim_light(const uint8_t * rgb, int w, int h, const float * normals, const AnimParams & p, GifFrames & out, const FrameSink & sink) {
    const size_t N = (size_t) w * h;
    begin_frames(out, w, h, p);
    // A luz multiplica em luz linear (sRGB -> linear -> sRGB por tabela) e os brancos são comprimidos acima de 0,8: uma
    // parede branca de frente para a luz chega perto do branco sem estourar numa mancha chapada.
    float to_lin[256];
    for (int i = 0; i < 256; ++i) {
        const float c = (float) i / 255.f;
        to_lin[i] = c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f);
    }
    constexpr int LUT = 4096;
    std::vector<uint8_t> to_srgb(LUT + 1);
    for (int i = 0; i <= LUT; ++i) {
        const float c = (float) i / (float) LUT;
        const float s = c <= 0.0031308f ? c * 12.92f : 1.055f * std::pow(c, 1.f / 2.4f) - 0.055f;
        to_srgb[i] = (uint8_t) std::lround(std::min(1.f, std::max(0.f, s)) * 255.f);
    }
    const float strength = 1.5f;   // ganho = exp(força * (meia-Lambert - média do quadro)): x0,55 a x1,8 numa sala
    std::vector<float> S(N);
    for (int k = 0; k < p.frames; ++k) {
        if (cancelled(p)) return false;
        const float th = PI2 * (float) k / (float) p.frames;
        float l[3] = { 0.85f * std::cos(th), 0.55f * std::sin(th), 0.75f };
        const float ln = 1.f / std::sqrt(l[0] * l[0] + l[1] * l[1] + l[2] * l[2]);
        for (float & v : l) v *= ln;
        double mean = 0;
        for (size_t q = 0; q < N; ++q) {
            const float d = normals[q * 3] * l[0] + normals[q * 3 + 1] * l[1] + normals[q * 3 + 2] * l[2];
            S[q] = 0.5f * d + 0.5f;   // meia-Lambert: o lado de trás escurece sem virar preto
            mean += S[q];
        }
        const float mu = (float) (mean / (double) N);   // relativo à média: o brilho geral do quadro fica o da foto
        uint8_t * dst = out.rgb[k].data();
        parallel_rows(h, p.threads, [&](int y) {
            for (int x = 0; x < w; ++x) {
                const size_t q = (size_t) y * w + x;
                const float g = std::exp(strength * (S[q] - mu));
                // a luz é um pouco quente: onde ela bate o vermelho sobe e o azul desce
                const float warm = 0.06f * (g - 1.f);
                const float gc[3] = { g * (1.f + warm), g, g * (1.f - warm) };
                for (int c = 0; c < 3; ++c) {
                    float v = to_lin[rgb[q * 3 + c]] * gc[c];
                    if (v > 0.8f) v = 0.8f + 0.2f * std::tanh((v - 0.8f) / 0.2f);
                    dst[q * 3 + c] = to_srgb[(int) (std::max(0.f, v) * (float) LUT + 0.5f)];
                }
            }
        });
        if (sink) sink(k, p.frames, dst);
    }
    return true;
}

}  // namespace jev
