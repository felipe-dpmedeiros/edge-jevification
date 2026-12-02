#include "jev_head.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <functional>

namespace jev {

static void read_f32(const ggml_tensor * t, std::vector<float> & out) {
    const int64_t n = ggml_nelements(t);
    out.resize((size_t) n);
    if (t->type == GGML_TYPE_F32) {
        ggml_backend_tensor_get(t, out.data(), 0, (size_t) n * sizeof(float));
    } else if (t->type == GGML_TYPE_F16) {
        std::vector<ggml_fp16_t> h((size_t) n);
        ggml_backend_tensor_get(t, h.data(), 0, h.size() * sizeof(ggml_fp16_t));
        ggml_fp16_to_fp32_row(h.data(), out.data(), n);
    } else {
        JEV_LOG("tipo %s não suportado em read_f32 (%s)", ggml_type_name(t->type), t->name);
        abort();
    }
}

// sin/cos do paper (heads.py::sinusoid): [sin(t f_i)..., cos(t f_i)...] com f_i = exp(-ln(10000) i / half)
static void sinusoid(float t, int dim, float * out) {
    const int half = dim / 2;
    for (int i = 0; i < half; ++i) {
        const float f = std::exp(-std::log(10000.0f) * (float) i / (float) half);
        out[i] = std::sin(t * f);
        out[half + i] = std::cos(t * f);
    }
}

// MLP de dois níveis com SiLU no meio: Linear(in,out) -> SiLU -> Linear(out,out)
static ggml_tensor * mlp2(ggml_context * ctx, const Model & m, const std::string & p, ggml_tensor * x) {
    x = linear(ctx, m.get(p + ".0.weight"), m.get(p + ".0.bias"), x);
    x = ggml_silu(ctx, x);
    return linear(ctx, m.get(p + ".2.weight"), m.get(p + ".2.bias"), x);
}

bool JevHead::init(Backend & be, const Model & m) {
    be_ = &be;
    m_ = &m;
    depth_ = (int) m.kv_int("jev.head.depth", HEAD_DEPTH);
    std::vector<float> cb, mean, stdv;
    read_f32(m.get("gen.codebook"), cb);
    read_f32(m.get("gen.lat_mean"), mean);
    read_f32(m.get("gen.lat_std"), stdv);
    read_f32(m.get("gen.mask_emb"), mask_emb_);
    codebook_ = cb;
    // set_codebook: o codebook passa por fp16 e é padronizado pelas estatísticas do checkpoint
    codebook_std_.resize(cb.size());
    for (int k = 0; k < CODEBOOK; ++k) {
        for (int c = 0; c < CODE_DIM; ++c) {
            const float v = ggml_fp16_to_fp32(ggml_fp32_to_fp16(cb[(size_t) k * CODE_DIM + c]));
            codebook_std_[(size_t) k * CODE_DIM + c] = (v - mean[c]) / stdv[c];
        }
    }

    // h_mlp(0): constante, calculada uma vez
    {
        Graph g(be, 256);
        ggml_tensor * in = ggml_new_tensor_1d(g.ctx, GGML_TYPE_F32, TIME_DIM);
        ggml_set_input(in);
        ggml_tensor * out = mlp2(g.ctx, m, "gen.h_mlp", in);
        ggml_set_output(out);
        ggml_build_forward_expand(g.gf, out);
        if (!ggml_gallocr_alloc_graph(be.galloc, g.gf)) return false;
        std::vector<float> s(TIME_DIM);
        sinusoid(0.f, TIME_DIM, s.data());
        Graph::set(in, s.data(), s.size() * sizeof(float));
        if (ggml_backend_graph_compute(be.cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
        h0_.resize(HIDDEN);
        Graph::get(out, h0_.data(), h0_.size() * sizeof(float));
    }

    // PCA fixo do codebook padronizado, para colorir estados e códigos (potência com deflação)
    pca_mean_.assign(CODE_DIM, 0.f);
    for (int k = 0; k < CODEBOOK; ++k)
        for (int c = 0; c < CODE_DIM; ++c) pca_mean_[c] += codebook_std_[(size_t) k * CODE_DIM + c] / CODEBOOK;
    std::vector<double> cov((size_t) CODE_DIM * CODE_DIM, 0.0);
    for (int k = 0; k < CODEBOOK; k += 4) {
        const float * x = &codebook_std_[(size_t) k * CODE_DIM];
        for (int i = 0; i < CODE_DIM; ++i)
            for (int j = 0; j < CODE_DIM; ++j) cov[(size_t) i * CODE_DIM + j] += (double) (x[i] - pca_mean_[i]) * (x[j] - pca_mean_[j]);
    }
    pca_basis_.assign(3 * CODE_DIM, 0.f);
    for (int comp = 0; comp < 3; ++comp) {
        std::vector<double> v(CODE_DIM);
        Rng r(100 + comp);
        for (auto & x : v) x = r.normal();
        for (int it = 0; it < 60; ++it) {
            std::vector<double> w(CODE_DIM, 0.0);
            for (int i = 0; i < CODE_DIM; ++i)
                for (int j = 0; j < CODE_DIM; ++j) w[i] += cov[(size_t) i * CODE_DIM + j] * v[j];
            double nrm = 0;
            for (double x : w) nrm += x * x;
            nrm = std::sqrt(nrm) + 1e-30;
            for (int i = 0; i < CODE_DIM; ++i) v[i] = w[i] / nrm;
        }
        double lam = 0;
        for (int i = 0; i < CODE_DIM; ++i) {
            double w = 0;
            for (int j = 0; j < CODE_DIM; ++j) w += cov[(size_t) i * CODE_DIM + j] * v[j];
            lam += v[i] * w;
        }
        for (int i = 0; i < CODE_DIM; ++i) {
            pca_basis_[(size_t) comp * CODE_DIM + i] = (float) v[i];
            for (int j = 0; j < CODE_DIM; ++j) cov[(size_t) i * CODE_DIM + j] -= lam * v[i] * v[j];
        }
    }
    // faixa de cada componente: percentis 2% e 98% sobre o codebook
    for (int comp = 0; comp < 3; ++comp) {
        std::vector<float> pr;
        for (int k = 0; k < CODEBOOK; k += 8) {
            float p = 0;
            for (int c = 0; c < CODE_DIM; ++c) p += (codebook_std_[(size_t) k * CODE_DIM + c] - pca_mean_[c]) * pca_basis_[(size_t) comp * CODE_DIM + c];
            pr.push_back(p);
        }
        std::sort(pr.begin(), pr.end());
        pca_lo_[comp] = pr[pr.size() * 2 / 100];
        pca_hi_[comp] = pr[pr.size() * 98 / 100];
    }
    return true;
}

void JevHead::code_color(const float * v, float * rgb) const {
    for (int comp = 0; comp < 3; ++comp) {
        float p = 0;
        for (int c = 0; c < CODE_DIM; ++c) p += (v[c] - pca_mean_[c]) * pca_basis_[(size_t) comp * CODE_DIM + c];
        const float u = (p - pca_lo_[comp]) / std::max(pca_hi_[comp] - pca_lo_[comp], 1e-6f);
        rgb[comp] = std::min(1.f, std::max(0.f, u));
    }
}

RandomState JevHead::sample_state(Rng & rng) const {
    RandomState rs;
    rs.state.resize((size_t) N_CODES * CODE_DIM);
    int masked = 0;
    // a mesma ordem de sorteios do random_state.py: máscaras, códigos, ruído
    std::vector<char> mk(N_CODES);
    for (int i = 0; i < N_CODES; ++i) { mk[i] = rng.uniform() < MASK_PROB; masked += mk[i]; }
    std::vector<int> cd(N_CODES);
    for (int i = 0; i < N_CODES; ++i) cd[i] = rng.randint(CODEBOOK);
    const float a = std::sqrt(1.f - STATE_NOISE * STATE_NOISE);
    for (int i = 0; i < N_CODES; ++i)
        for (int c = 0; c < CODE_DIM; ++c) {
            const float base = mk[i] ? mask_emb_[c] : codebook_std_[(size_t) cd[i] * CODE_DIM + c];
            rs.state[(size_t) i * CODE_DIM + c] = a * base + STATE_NOISE * rng.normal();
        }
    rs.t = (float) masked / (float) N_CODES;
    return rs;
}

RandomState JevHead::state_from_codes(const std::vector<int> & codes, const std::vector<char> & masked, float noise, Rng & rng) const {
    RandomState rs;
    rs.state.resize((size_t) N_CODES * CODE_DIM);
    int n_masked = 0;
    const float a = std::sqrt(std::max(0.f, 1.f - noise * noise));
    for (int i = 0; i < N_CODES; ++i) {
        n_masked += masked[i] ? 1 : 0;
        for (int c = 0; c < CODE_DIM; ++c) {
            const float base = masked[i] ? mask_emb_[c] : codebook_std_[(size_t) codes[i] * CODE_DIM + c];
            rs.state[(size_t) i * CODE_DIM + c] = noise > 0.f ? a * base + noise * rng.normal() : base;
        }
    }
    rs.t = (float) n_masked / (float) N_CODES;
    return rs;
}

bool JevHead::tail_embeddings(const RandomState & rs, std::vector<float> & tail, std::vector<float> & cond, float h_in, const float * extra4) {
    const Model & m = *m_;
    Graph g(*be_, 512);
    ggml_context * ctx = g.ctx;
    ggml_tensor * st  = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, CODE_DIM, N_CODES);
    ggml_tensor * sin_t = ggml_new_tensor_1d(ctx, GGML_TYPE_F32, TIME_DIM);
    ggml_tensor * cfeat = ggml_new_tensor_1d(ctx, GGML_TYPE_F32, 5 * TIME_DIM);
    ggml_set_input(st); ggml_set_input(sin_t); ggml_set_input(cfeat);

    ggml_tensor * tc = mlp2(ctx, m, "gen.t_mlp", sin_t);                                  // [2560]
    ggml_tensor * x = linear(ctx, m.get("gen.z_in.weight"), m.get("gen.z_in.bias"), st);  // [2560,128]
    x = ggml_add(ctx, x, m.get("gen.z_pos"));
    x = ggml_add(ctx, x, tc);
    ggml_tensor * c = mlp2(ctx, m, "gen.cond", cfeat);                                    // [512]
    // h_mlp(h): o paper usa sempre h = 0 (h0_, calculado uma vez); outro h entra no mesmo grafo
    ggml_tensor * sin_h = nullptr, * hv = nullptr;
    if (h_in != 0.f) {
        sin_h = ggml_new_tensor_1d(ctx, GGML_TYPE_F32, TIME_DIM);
        ggml_set_input(sin_h);
        hv = mlp2(ctx, m, "gen.h_mlp", sin_h);
        ggml_set_output(hv);
    }
    ggml_set_output(x); ggml_set_output(c);
    ggml_build_forward_expand(g.gf, x);
    ggml_build_forward_expand(g.gf, c);
    if (hv) ggml_build_forward_expand(g.gf, hv);
    if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;

    std::vector<float> s(TIME_DIM), cf(5 * TIME_DIM);
    sinusoid(rs.t, TIME_DIM, s.data());
    float ts[5] = { rs.t, 0.f, 0.f, 0.f, 1.f };                                             // CondEmbed: (t, 0, 0, 0, 1)
    if (extra4) for (int k = 0; k < 4; ++k) ts[1 + k] = extra4[k];
    for (int k = 0; k < 5; ++k) sinusoid(ts[k], TIME_DIM, cf.data() + (size_t) k * TIME_DIM);
    Graph::set(st, rs.state.data(), rs.state.size() * sizeof(float));
    Graph::set(sin_t, s.data(), s.size() * sizeof(float));
    Graph::set(cfeat, cf.data(), cf.size() * sizeof(float));
    if (sin_h) {
        std::vector<float> sh(TIME_DIM);
        sinusoid(h_in, TIME_DIM, sh.data());
        Graph::set(sin_h, sh.data(), sh.size() * sizeof(float));
    }
    if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;

    tail.resize((size_t) N_CODES * HIDDEN);
    cond.resize(COND_DIM);
    Graph::get(x, tail.data(), tail.size() * sizeof(float));
    Graph::get(c, cond.data(), cond.size() * sizeof(float));
    std::vector<float> hvec;
    if (hv) { hvec.resize(HIDDEN); Graph::get(hv, hvec.data(), hvec.size() * sizeof(float)); }
    const std::vector<float> & hadd = hv ? hvec : h0_;
    for (int i = 0; i < N_CODES; ++i)
        for (int k = 0; k < HIDDEN; ++k) tail[(size_t) i * HIDDEN + k] += hadd[k];        // + h_mlp(h)
    return true;
}

bool JevHead::logits(const std::vector<float> & hq, const std::vector<float> & cond, const RandomState & rs, std::vector<float> & logits, bool use_fa) {
    const Model & m = *m_;
    Graph g(*be_, 4096);
    ggml_context * ctx = g.ctx;
    ggml_tensor * hq_t = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, HIDDEN, N_CODES);
    ggml_tensor * st   = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, CODE_DIM, N_CODES);
    ggml_tensor * c    = ggml_new_tensor_1d(ctx, GGML_TYPE_F32, COND_DIM);
    ggml_set_input(hq_t); ggml_set_input(st); ggml_set_input(c);

    ggml_tensor * x = linear(ctx, m.get("head.inp.weight"), m.get("head.inp.bias"), hq_t);       // [2048,128]
    x = ggml_add(ctx, x, linear(ctx, m.get("head.zin.weight"), m.get("head.zin.bias"), st));
    x = ggml_add(ctx, x, m.get("head.pos"));
    ggml_tensor * sc = ggml_silu(ctx, c);

    const int W = HEAD_WIDTH, nh = HEAD_HEADS, d = W / nh;
    auto chunk = [&](ggml_tensor * v, int i) { return ggml_view_2d(ctx, v, W, 1, v->nb[1], (size_t) i * W * sizeof(float)); };
    auto modulate = [&](ggml_tensor * h, ggml_tensor * shift, ggml_tensor * scale) {
        return ggml_add(ctx, ggml_mul(ctx, h, ggml_scale_bias(ctx, ggml_cont(ctx, scale), 1.0f, 1.0f)), shift);
    };
    for (int b = 0; b < depth_; ++b) {
        const std::string p = "head.blocks." + std::to_string(b) + ".";
        ggml_tensor * ada = linear(ctx, m.get(p + "ada.weight"), m.get(p + "ada.bias"), sc);   // [12288]
        ggml_tensor *sh1 = chunk(ada, 0), *sc1 = chunk(ada, 1), *g1 = chunk(ada, 2), *sh2 = chunk(ada, 3), *sc2 = chunk(ada, 4), *g2 = chunk(ada, 5);

        ggml_tensor * h = modulate(ggml_norm(ctx, x, 1e-6f), ggml_cont(ctx, sh1), sc1);
        ggml_tensor * qkv = linear(ctx, m.get(p + "qkv.weight"), m.get(p + "qkv.bias"), h);   // [6144,128]
        auto part = [&](int i) {
            ggml_tensor * v = ggml_cont(ctx, ggml_view_2d(ctx, qkv, W, N_CODES, qkv->nb[1], (size_t) i * W * sizeof(float)));
            v = ggml_reshape_3d(ctx, v, d, nh, N_CODES);
            return ggml_cont(ctx, ggml_permute(ctx, v, 0, 2, 1, 3));                            // [d, 128, heads]
        };
        ggml_tensor * a = attention(ctx, part(0), part(1), part(2), nullptr, 1.0f / std::sqrt((float) d), use_fa);
        a = linear(ctx, m.get(p + "proj.weight"), m.get(p + "proj.bias"), a);
        x = ggml_add(ctx, x, ggml_mul(ctx, a, ggml_cont(ctx, g1)));

        h = modulate(ggml_norm(ctx, x, 1e-6f), ggml_cont(ctx, sh2), sc2);
        h = linear(ctx, m.get(p + "mlp.0.weight"), m.get(p + "mlp.0.bias"), h);
        h = ggml_gelu(ctx, h);                                                                   // GELU(approximate="tanh")
        h = linear(ctx, m.get(p + "mlp.2.weight"), m.get(p + "mlp.2.bias"), h);
        x = ggml_add(ctx, x, ggml_mul(ctx, h, ggml_cont(ctx, g2)));
    }
    ggml_tensor * adaf = linear(ctx, m.get("head.ada_f.weight"), m.get("head.ada_f.bias"), sc);  // [4096]
    ggml_tensor * u = modulate(ggml_norm(ctx, x, 1e-6f), ggml_cont(ctx, chunk(adaf, 0)), chunk(adaf, 1));
    ggml_tensor * proj = linear(ctx, m.get("head.out.weight"), m.get("head.out.bias"), u);       // [64,128]
    ggml_tensor * lg = ggml_add(ctx, linear(ctx, m.get("gen.code_head.weight"), m.get("gen.code_head.bias"), proj),
                                      linear(ctx, m.get("gen.code_wide.weight"), m.get("gen.code_wide.bias"), u));   // [8192,128]
    ggml_set_output(lg);
    ggml_build_forward_expand(g.gf, lg);
    if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
    Graph::set(hq_t, hq.data(), hq.size() * sizeof(float));
    Graph::set(st, rs.state.data(), rs.state.size() * sizeof(float));
    Graph::set(c, cond.data(), cond.size() * sizeof(float));
    if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
    logits.resize((size_t) N_CODES * CODEBOOK);
    Graph::get(lg, logits.data(), logits.size() * sizeof(float));
    return true;
}

void JevHead::sample_codes(const std::vector<float> & logits, Rng & rng, std::vector<int> & codes, std::vector<float> & confidence,
                           float temperature, int top_k, const std::vector<char> * only, std::vector<float> * p_chosen) const {
    if (codes.size() != (size_t) N_CODES) codes.assign(N_CODES, 0);
    confidence.assign(N_CODES, 0.f);
    if (p_chosen) p_chosen->assign(N_CODES, 0.f);
    const bool plain = temperature == 1.f && top_k <= 0;
    const float inv_t = 1.f / std::max(temperature, 1e-4f);
    std::vector<float> p(CODEBOOK), q(CODEBOOK), sorted;
    for (int i = 0; i < N_CODES; ++i) {
        const float * l = &logits[(size_t) i * CODEBOOK];
        float mx = l[0];
        for (int k = 1; k < CODEBOOK; ++k) mx = std::max(mx, l[k]);
        double sum = 0;
        for (int k = 0; k < CODEBOOK; ++k) { p[k] = std::exp(l[k] - mx); sum += p[k]; }
        float top = 0;
        for (int k = 0; k < CODEBOOK; ++k) top = std::max(top, p[k]);
        confidence[i] = (float) (top / sum);
        if (!only || (*only)[i]) {
            const float * w = p.data();
            double wsum = sum;
            if (!plain) {
                float thr = -INFINITY;
                if (top_k > 0 && top_k < CODEBOOK) {
                    sorted.assign(l, l + CODEBOOK);
                    std::nth_element(sorted.begin(), sorted.begin() + (top_k - 1), sorted.end(), std::greater<float>());
                    thr = sorted[(size_t) top_k - 1];
                }
                wsum = 0;
                for (int k = 0; k < CODEBOOK; ++k) { q[k] = l[k] >= thr ? std::exp((l[k] - mx) * inv_t) : 0.f; wsum += q[k]; }
                w = q.data();
            }
            const double u = (double) rng.uniform() * wsum;
            double acc = 0;
            int pick = CODEBOOK - 1;
            for (int k = 0; k < CODEBOOK; ++k) { acc += w[k]; if (acc >= u) { pick = k; break; } }
            codes[i] = pick;
        }
        if (p_chosen) (*p_chosen)[i] = (float) (p[codes[i]] / sum);
    }
}

}  // namespace jev
