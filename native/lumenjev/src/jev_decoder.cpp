#include "jev_decoder.h"

#include <algorithm>
#include <cstring>

namespace jev {

static const int L_TOKENS = 1 + DEC_GRID * DEC_GRID + N_CODES + TEXT_LEN;   // classe + remendos + códigos + texto = 1230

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

// Os kernels próprios quando existem para esta CPU (jev_kernels.h); senão, os blocos do ggml.
static ggml_tensor * norm(ggml_context * ctx, ggml_tensor * x, ggml_tensor * w, ggml_tensor * b) {
    if (ggml_tensor * y = layer_norm_fused(ctx, x, w, b, 1e-5f)) return y;
    return layer_norm(ctx, x, w, b, 1e-5f);
}

static ggml_tensor * gelu_bias(ggml_context * ctx, ggml_tensor * x, ggml_tensor * b) {                     // nn.GELU() exato de x + b
    if (ggml_tensor * y = gelu_erf_bias(ctx, x, b)) return y;
    return ggml_gelu_erf(ctx, ggml_add(ctx, x, b));
}

static ggml_tensor * residual(ggml_context * ctx, ggml_tensor * x, ggml_tensor * b, ggml_tensor * res) {  // res + x + b
    if (ggml_tensor * y = add_bias_residual(ctx, x, b, res)) return y;
    return ggml_add(ctx, res, ggml_add(ctx, x, b));
}

JevDecoder::~JevDecoder() {
    if (attn_) attn_scratch_free(attn_);
}

bool JevDecoder::init(Backend & be, const Model & m) {
    be_ = &be;
    if (!attn_) attn_ = attn_scratch_new();
    m_ = &m;
    layers_ = (int) m.kv_int("jev.dec.layers", DEC_LAYERS);
    read_f32(m.get("dec.conv_out.weight"), conv_w_);   // [3 saída][3 entrada][3][3]
    read_f32(m.get("dec.conv_out.bias"), conv_b_);
    return true;
}

bool JevDecoder::init_source(const Model & src) {
    src_ = &src;
    gate_every_ = (int) src.kv_int("jev.src.gate_every", 4);
    return true;
}

// cond_in do SourceDecoder: 3 -> 64 -> 128 -> 256 (3x3, passo 2, GELU) -> 1024 (2x2, passo 2) sobre a origem em [0, 1],
// mais o embedding da tarefa. 512x512 vira a grade 32x32 dos remendos do decodificador.
bool JevDecoder::source_features(const DecoderSource & s, std::vector<float> & ce) {
    const Model & m = *src_;
    Graph g(*be_, 256);
    ggml_context * ctx = g.ctx;
    ggml_tensor * img = ggml_new_tensor_4d(ctx, GGML_TYPE_F32, IMAGE_SIZE, IMAGE_SIZE, 3, 1);
    ggml_set_input(img);
    auto conv = [&](ggml_tensor * x, const char * n, int stride, int pad) {
        ggml_tensor * w = m.get(std::string("src.in.") + n + ".weight");
        ggml_tensor * b = m.get(std::string("src.in.") + n + ".bias");
        x = ggml_conv_2d(ctx, w, x, stride, stride, pad, pad, 1, 1);
        return ggml_add(ctx, x, ggml_reshape_4d(ctx, b, 1, 1, b->ne[0], 1));
    };
    ggml_tensor * x = ggml_gelu_erf(ctx, conv(img, "0", 2, 1));
    x = ggml_gelu_erf(ctx, conv(x, "2", 2, 1));
    x = ggml_gelu_erf(ctx, conv(x, "4", 2, 1));
    x = conv(x, "6", 2, 0);                                                   // [32, 32, 1024, 1]
    x = ggml_reshape_2d(ctx, x, x->ne[0] * x->ne[1], x->ne[2]);              // [1024 remendos, 1024 canais]
    x = ggml_cont(ctx, ggml_transpose(ctx, x));                               // [1024 canais, 1024 remendos]
    ggml_tensor * te = m.get("src.task.weight");                              // [1024, 5]
    x = ggml_add(ctx, x, ggml_view_1d(ctx, te, te->ne[0], (size_t) s.task * te->nb[1]));
    ggml_set_output(x);
    ggml_build_forward_expand(g.gf, x);
    if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
    std::vector<float> in((size_t) 3 * IMAGE_SIZE * IMAGE_SIZE);
    for (int c = 0; c < 3; ++c)
        for (int i = 0; i < IMAGE_SIZE * IMAGE_SIZE; ++i) in[(size_t) c * IMAGE_SIZE * IMAGE_SIZE + i] = s.rgb[(size_t) i * 3 + c] / 255.f;
    Graph::set(img, in.data(), in.size() * sizeof(float));
    if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
    ce.resize((size_t) DEC_GRID * DEC_GRID * DEC_WIDTH);
    Graph::get(x, ce.data(), ce.size() * sizeof(float));
    return true;
}

bool JevDecoder::pixel_head(const std::vector<float> & x, std::vector<float> & out) {
    const Model & m = *m_;
    Graph g(*be_, 256);
    ggml_context * ctx = g.ctx;
    ggml_tensor * xin = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, DEC_WIDTH, L_TOKENS);
    ggml_set_input(xin);
    ggml_tensor * p = ggml_cont(ctx, ggml_view_2d(ctx, xin, DEC_WIDTH, DEC_GRID * DEC_GRID, xin->nb[1], xin->nb[1]));   // sem o token de classe
    p = layer_norm(ctx, p, m.get("dec.ln_post.weight"), m.get("dec.ln_post.bias"), 1e-5f);
    p = linear(ctx, m.get("dec.ffn.weight"), m.get("dec.ffn.bias"), p);                                                  // [768, 1024]
    ggml_set_output(p);
    ggml_build_forward_expand(g.gf, p);
    if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
    Graph::set(xin, x.data(), x.size() * sizeof(float));
    if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
    out.resize((size_t) DEC_GRID * DEC_GRID * 768);
    Graph::get(p, out.data(), out.size() * sizeof(float));
    return true;
}

bool JevDecoder::decode(const std::vector<int> & codes, const std::vector<float> & codebook, const std::vector<float> & text, bool use_fa,
                        int preview_every, const FrameCb & on_frame, const std::atomic<bool> * cancel, std::vector<float> & image,
                        const std::function<void()> * before_layer, const DecoderSource * source) {
    const Model & m = *m_;
    std::vector<float> x((size_t) L_TOKENS * DEC_WIDTH);
    std::vector<float> ce;
    const bool gated = source && source->rgb && src_;
    if (source && source->rgb && !src_) { JEV_LOG("edição sem jev-source.gguf"); return false; }
    if (gated && !source_features(*source, ce)) return false;

    // ---- entrada: [classe | 1024 remendos | 128 códigos | 77 de texto], depois do ln_pre ----
    {
        Graph g(*be_, 512);
        ggml_context * ctx = g.ctx;
        ggml_tensor * z = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, CODE_DIM, N_CODES);
        ggml_tensor * tg = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, TEXT_DIM, TEXT_LEN);
        ggml_set_input(z); ggml_set_input(tg);
        ggml_tensor * pos = m.get("dec.positional_embedding");                                 // [1024, 1025]
        ggml_tensor * cls = ggml_add(ctx, m.get("dec.class_embedding"), ggml_cont(ctx, ggml_view_2d(ctx, pos, DEC_WIDTH, 1, pos->nb[1], 0)));
        ggml_tensor * patches = ggml_add(ctx, ggml_cont(ctx, ggml_view_2d(ctx, pos, DEC_WIDTH, DEC_GRID * DEC_GRID, pos->nb[1], pos->nb[1])), m.get("dec.mask_token"));
        ggml_tensor * lat = ggml_add(ctx, linear(ctx, m.get("dec.decoder_embed.weight"), m.get("dec.decoder_embed.bias"), z), m.get("dec.latent_pos"));
        ggml_tensor * txt = ggml_add(ctx, linear(ctx, m.get("dec.text_proj.weight"), m.get("dec.text_proj.bias"), tg), m.get("dec.text_pos"));
        ggml_tensor * x0 = ggml_concat(ctx, cls, patches, 1);
        x0 = ggml_concat(ctx, x0, lat, 1);
        x0 = ggml_concat(ctx, x0, txt, 1);
        x0 = layer_norm(ctx, x0, m.get("dec.ln_pre.weight"), m.get("dec.ln_pre.bias"), 1e-5f);
        ggml_set_output(x0);
        ggml_build_forward_expand(g.gf, x0);
        if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
        std::vector<float> zv((size_t) N_CODES * CODE_DIM);
        for (int i = 0; i < N_CODES; ++i) memcpy(&zv[(size_t) i * CODE_DIM], &codebook[(size_t) codes[i] * CODE_DIM], CODE_DIM * sizeof(float));
        Graph::set(z, zv.data(), zv.size() * sizeof(float));
        Graph::set(tg, text.data(), text.size() * sizeof(float));
        if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
        Graph::get(x0, x.data(), x.size() * sizeof(float));
    }

    // ---- 24 camadas, uma por grafo; entre elas a prévia pela cabeça de pixels ----
    std::vector<float> px;
    const int d = DEC_WIDTH / DEC_HEADS;
    for (int l = 0; l < layers_; ++l) {
        if (cancel && cancel->load()) return false;
        if (before_layer) (*before_layer)();
        {
            Graph g(*be_, 1024);
            ggml_context * ctx = g.ctx;
            const std::string p = "dec.blocks." + std::to_string(l) + ".";
            ggml_tensor * xin = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, DEC_WIDTH, L_TOKENS);
            ggml_set_input(xin);
            ggml_tensor * h = norm(ctx, xin, m.get(p + "ln_1.weight"), m.get(p + "ln_1.bias"));
            // a atenção direto da projeção qkv [3072, L] (kernel próprio) ou, sem ele, pelo ggml com as cabeças separadas
            ggml_tensor * a = nullptr;
            if (use_fa && fast_kernels()) {
                a = mhsa_from_qkv(ctx, ggml_mul_mat(ctx, m.get(p + "attn.in_proj_weight"), h), m.get(p + "attn.in_proj_bias"), DEC_HEADS, attn_);
            }
            if (!a) {
                ggml_tensor * qkv = linear(ctx, m.get(p + "attn.in_proj_weight"), m.get(p + "attn.in_proj_bias"), h);
                auto part = [&](int i) {
                    ggml_tensor * v = ggml_cont(ctx, ggml_view_2d(ctx, qkv, DEC_WIDTH, L_TOKENS, qkv->nb[1], (size_t) i * DEC_WIDTH * sizeof(float)));
                    v = ggml_reshape_3d(ctx, v, d, DEC_HEADS, L_TOKENS);
                    return ggml_cont(ctx, ggml_permute(ctx, v, 0, 2, 1, 3));                                      // [d, L, heads]
                };
                a = attention(ctx, part(0), part(1), part(2), nullptr, 1.0f / std::sqrt((float) d), use_fa);
            }
            ggml_tensor * y = residual(ctx, ggml_mul_mat(ctx, m.get(p + "attn.out_proj.weight"), a), m.get(p + "attn.out_proj.bias"), xin);
            h = norm(ctx, y, m.get(p + "ln_2.weight"), m.get(p + "ln_2.bias"));
            h = gelu_bias(ctx, ggml_mul_mat(ctx, m.get(p + "mlp.c_fc.weight"), h), m.get(p + "mlp.c_fc.bias"));
            y = residual(ctx, ggml_mul_mat(ctx, m.get(p + "mlp.c_proj.weight"), h), m.get(p + "mlp.c_proj.bias"), y);
            ggml_tensor * cet = nullptr;
            if (gated && (l + 1) % gate_every_ == 0) {
                // comporta k: hq = x * (1 - sigmoid(gx(x_in))) + sigmoid(gc(ce)) * proj(ce), só nos 1024 remendos
                const Model & s = *src_;
                const std::string gp = "src.gates." + std::to_string((l + 1) / gate_every_ - 1) + ".";
                const int G2 = DEC_GRID * DEC_GRID;
                cet = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, DEC_WIDTH, G2);
                ggml_set_input(cet);
                ggml_tensor * xp = ggml_cont(ctx, ggml_view_2d(ctx, xin, DEC_WIDTH, G2, xin->nb[1], xin->nb[1]));
                ggml_tensor * sx = ggml_sigmoid(ctx, linear(ctx, s.get(gp + "gx.weight"), s.get(gp + "gx.bias"), xp));   // [1, 1024]
                ggml_tensor * sc = ggml_sigmoid(ctx, linear(ctx, s.get(gp + "gc.weight"), s.get(gp + "gc.bias"), cet));  // [1, 1024]
                ggml_tensor * pj = linear(ctx, s.get(gp + "proj.weight"), s.get(gp + "proj.bias"), cet);                  // [1024, 1024]
                ggml_tensor * yp = ggml_cont(ctx, ggml_view_2d(ctx, y, DEC_WIDTH, G2, y->nb[1], y->nb[1]));
                ggml_tensor * hq = ggml_add(ctx, ggml_mul(ctx, yp, ggml_scale_bias(ctx, sx, -1.f, 1.f)), ggml_mul(ctx, pj, sc));
                ggml_tensor * y0 = ggml_cont(ctx, ggml_view_2d(ctx, y, DEC_WIDTH, 1, y->nb[1], 0));
                ggml_tensor * yr = ggml_cont(ctx, ggml_view_2d(ctx, y, DEC_WIDTH, L_TOKENS - 1 - G2, y->nb[1], (size_t) (1 + G2) * y->nb[1]));
                y = ggml_concat(ctx, ggml_concat(ctx, y0, hq, 1), yr, 1);
            }
            ggml_set_output(y);
            ggml_build_forward_expand(g.gf, y);
            if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
            Graph::set(xin, x.data(), x.size() * sizeof(float));
            if (cet) Graph::set(cet, ce.data(), ce.size() * sizeof(float));
            if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
            Graph::get(y, x.data(), x.size() * sizeof(float));
        }
        const bool last = (l == layers_ - 1);
        if (on_frame && preview_every > 0 && !last && ((l + 1) % preview_every == 0)) {
            if (!pixel_head(x, px)) return false;
            // Reduz 512x512 para 128x128 (média de blocos 4x4 dentro de cada remendo de 16x16). Nas camadas do meio a cabeça de
            // pixels devolve valores fora de [0,1] e cores saturadas: a estrutura já aparece, a cor ainda não. Por isso a
            // prévia é normalizada pela faixa robusta da luminância (percentis 2 e 98) e a cor entra aos poucos.
            std::vector<float> pf((size_t) 128 * 128 * 3), ys((size_t) 128 * 128);
            for (int py = 0; py < 128; ++py)
                for (int pxl = 0; pxl < 128; ++pxl) {
                    const int hh = py / 4, ww = pxl / 4, bi = py % 4, bj = pxl % 4;
                    const float * tok = &px[(size_t) (hh * DEC_GRID + ww) * 768];
                    float v[3];
                    for (int c = 0; c < 3; ++c) {
                        float s = 0;
                        for (int dy = 0; dy < 4; ++dy)
                            for (int dx = 0; dx < 4; ++dx) s += tok[((bi * 4 + dy) * DEC_PATCH + (bj * 4 + dx)) * 3 + c];
                        v[c] = s / 16.f;
                        pf[((size_t) py * 128 + pxl) * 3 + c] = v[c];
                    }
                    ys[(size_t) py * 128 + pxl] = 0.299f * v[0] + 0.587f * v[1] + 0.114f * v[2];
                }
            std::vector<float> sorted = ys;
            const size_t i2 = sorted.size() * 2 / 100, i98 = sorted.size() * 98 / 100;
            std::nth_element(sorted.begin(), sorted.begin() + i2, sorted.end());
            const float lo = sorted[i2];
            std::nth_element(sorted.begin(), sorted.begin() + i98, sorted.end());
            const float span = std::max(sorted[i98] - lo, 0.05f);
            const float prog = (float) (l + 1) / (float) layers_;
            const float u = std::min(1.f, std::max(0.f, (prog - 0.3f) / 0.6f));
            const float chroma = 0.2f * u * u * (3.f - 2.f * u);    // só um tom de cor nas últimas prévias: a cor de verdade chega com a imagem final
            std::vector<uint8_t> rgb((size_t) 128 * 128 * 3);
            for (size_t i = 0; i < (size_t) 128 * 128; ++i) {
                const float y = std::min(1.f, std::max(0.f, (ys[i] - lo) / span));
                for (int c = 0; c < 3; ++c) {
                    const float cn = std::min(1.f, std::max(0.f, (pf[i * 3 + c] - lo) / span));
                    rgb[i * 3 + c] = (uint8_t) std::lround((y * (1.f - chroma) + cn * chroma) * 255.f);
                }
            }
            on_frame(l + 1, layers_, rgb.data(), 128, 128);
        }
    }

    // ---- saída final: ln_post, conv 1x1 para 3x16x16 por remendo, rearranjo e conv 3x3 ----
    if (!pixel_head(x, px)) return false;
    const int S = IMAGE_SIZE;
    std::vector<float> img((size_t) S * S * 3);
    for (int hh = 0; hh < DEC_GRID; ++hh)
        for (int ww = 0; ww < DEC_GRID; ++ww) {
            const float * tok = &px[(size_t) (hh * DEC_GRID + ww) * 768];
            for (int p1 = 0; p1 < DEC_PATCH; ++p1)
                for (int p2 = 0; p2 < DEC_PATCH; ++p2)
                    for (int c = 0; c < 3; ++c)
                        img[((size_t) (hh * DEC_PATCH + p1) * S + (ww * DEC_PATCH + p2)) * 3 + c] = tok[(p1 * DEC_PATCH + p2) * 3 + c];
        }
    image.assign((size_t) S * S * 3, 0.f);
    for (int y = 0; y < S; ++y)
        for (int xx = 0; xx < S; ++xx)
            for (int co = 0; co < 3; ++co) {
                float s = conv_b_[co];
                for (int ci = 0; ci < 3; ++ci)
                    for (int ky = 0; ky < 3; ++ky) {
                        const int yy = y + ky - 1;
                        if (yy < 0 || yy >= S) continue;
                        for (int kx = 0; kx < 3; ++kx) {
                            const int x2 = xx + kx - 1;
                            if (x2 < 0 || x2 >= S) continue;
                            s += conv_w_[((co * 3 + ci) * 3 + ky) * 3 + kx] * img[((size_t) yy * S + x2) * 3 + ci];
                        }
                    }
                image[((size_t) y * S + xx) * 3 + co] = s;
            }
    return true;
}

}  // namespace jev
