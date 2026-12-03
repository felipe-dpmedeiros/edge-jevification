#include "jev_pipeline.h"
#include "jev_vision.h"

#include "llama.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>

namespace jev {

static double now_s() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

// ------------------------------------------------------------------------------------------------ cores do espaço latente
// Cada um dos 128 tokens de decisão vira uma célula 16x8. A cor é a projeção do estado do token, em cada camada, nas três
// direções principais da camada (PCA com potência, aquecida pela camada anterior, para as cores não pularem de uma camada
// para a outra). A atividade é o quanto o estado mudou desde a camada anterior.
struct LayerViz {
    static constexpr int STRIDE = 4;
    static constexpr int DS = HIDDEN / STRIDE;
    std::vector<float> basis[3];
    std::vector<float> prev_scores, prev_x;
    bool have_prev = false;
    Rng rng{7};

    void reset() { have_prev = false; prev_scores.clear(); prev_x.clear(); for (auto & b : basis) b.clear(); }

    void project(const float * X, float * rgb, float * activity) {
        std::vector<float> Z((size_t) N_CODES * DS);
        for (int c = 0; c < DS; ++c) {
            double mean = 0, var = 0;
            for (int i = 0; i < N_CODES; ++i) mean += X[(size_t) i * HIDDEN + c * STRIDE];
            mean /= N_CODES;
            for (int i = 0; i < N_CODES; ++i) { const double d = X[(size_t) i * HIDDEN + c * STRIDE] - mean; var += d * d; }
            const float inv = 1.f / (std::sqrt((float) (var / N_CODES)) + 1e-3f);
            for (int i = 0; i < N_CODES; ++i) Z[(size_t) i * DS + c] = (X[(size_t) i * HIDDEN + c * STRIDE] - (float) mean) * inv;
        }
        for (int k = 0; k < 3; ++k) {
            if (basis[k].empty()) { basis[k].resize(DS); for (auto & x : basis[k]) x = rng.normal(); }
            std::vector<float> & v = basis[k];
            for (int it = 0; it < 3; ++it) {
                std::vector<float> u(N_CODES), w(DS, 0.f);
                for (int i = 0; i < N_CODES; ++i) { float s = 0; for (int c = 0; c < DS; ++c) s += Z[(size_t) i * DS + c] * v[c]; u[i] = s; }
                for (int i = 0; i < N_CODES; ++i) for (int c = 0; c < DS; ++c) w[c] += u[i] * Z[(size_t) i * DS + c];
                for (int j = 0; j < k; ++j) {
                    float d = 0;
                    for (int c = 0; c < DS; ++c) d += w[c] * basis[j][c];
                    for (int c = 0; c < DS; ++c) w[c] -= d * basis[j][c];
                }
                float n = 0;
                for (float x : w) n += x * x;
                n = std::sqrt(n) + 1e-20f;
                for (int c = 0; c < DS; ++c) v[c] = w[c] / n;
            }
        }
        std::vector<float> sc((size_t) N_CODES * 3);
        for (int k = 0; k < 3; ++k)
            for (int i = 0; i < N_CODES; ++i) { float s = 0; for (int c = 0; c < DS; ++c) s += Z[(size_t) i * DS + c] * basis[k][c]; sc[(size_t) i * 3 + k] = s; }
        if (have_prev) {
            for (int k = 0; k < 3; ++k) {
                float corr = 0;
                for (int i = 0; i < N_CODES; ++i) corr += prev_scores[(size_t) i * 3 + k] * sc[(size_t) i * 3 + k];
                if (corr < 0) { for (auto & x : basis[k]) x = -x; for (int i = 0; i < N_CODES; ++i) sc[(size_t) i * 3 + k] = -sc[(size_t) i * 3 + k]; }
            }
        }
        prev_scores = sc;
        for (int k = 0; k < 3; ++k) {
            std::vector<float> s(N_CODES);
            for (int i = 0; i < N_CODES; ++i) s[i] = sc[(size_t) i * 3 + k];
            std::sort(s.begin(), s.end());
            const float lo = s[N_CODES * 5 / 100], hi = s[N_CODES * 95 / 100];
            for (int i = 0; i < N_CODES; ++i) rgb[(size_t) i * 3 + k] = std::min(1.f, std::max(0.f, (sc[(size_t) i * 3 + k] - lo) / std::max(hi - lo, 1e-6f)));
        }
        for (int i = 0; i < N_CODES; ++i) {
            float a = 0;
            if (have_prev) {
                double dn = 0, pn = 0;
                for (int c = 0; c < HIDDEN; ++c) {
                    const double d = (double) X[(size_t) i * HIDDEN + c] - prev_x[(size_t) i * HIDDEN + c];
                    dn += d * d; pn += (double) prev_x[(size_t) i * HIDDEN + c] * prev_x[(size_t) i * HIDDEN + c];
                }
                a = std::min(1.f, (float) (3.0 * std::sqrt(dn / (pn + 1e-9))));
            }
            activity[i] = a;
        }
        prev_x.assign(X, X + (size_t) N_CODES * HIDDEN);
        have_prev = true;
    }
};

// ------------------------------------------------------------------------------------------------ pipeline

struct JevPipeline::Impl {
    JevOptions opt;
    Backend be;
    Model heads;
    ClipTokenizer tok;
    ClipText clip;
    JevHead head;
    JevDecoder dec;
    Model src_model;          // jev-source.gguf (edição)
    JevVision vision;         // mmproj do Qwen3.5-4B (edição)
    // caches entre pedidos: os tokens visuais da última foto e o estado do backbone depois do último prefixo
    uint64_t img_key = 0;
    std::vector<float> img_embd;
    int img_nx = 0, img_ny = 0;
    std::string snap_key;
    std::vector<uint8_t> snap;
    llama_model * model = nullptr;
    llama_context * ctx = nullptr;
    llama_adapter_lora * lora = nullptr;
    int n_embd = HIDDEN, n_layer = 32;

    // estado dos taps ao vivo (cb_eval do llama.cpp)
    struct Tap {
        Impl * d = nullptr;
        bool active = false;
        double t0 = 0;
        const JevEvents * ev = nullptr;
        LayerViz viz;
        std::vector<float> buf, rgb, act;
    } tap;
};

static bool tap_cb(ggml_tensor * t, bool ask, void * ud) {
    JevPipeline::Impl::Tap * s = (JevPipeline::Impl::Tap *) ud;
    if (!s->active) return false;
    if (strncmp(t->name, "l_out-", 6) != 0) return false;
    if (ask) return true;
    const int il = atoi(t->name + 6);
    s->buf.resize((size_t) ggml_nelements(t));
    ggml_backend_tensor_get(t, s->buf.data(), 0, s->buf.size() * sizeof(float));
    s->rgb.resize(N_CODES * 3);
    s->act.resize(N_CODES);
    s->viz.project(s->buf.data(), s->rgb.data(), s->act.data());
    if (s->ev && s->ev->on_layer) s->ev->on_layer("backbone", il + 1, s->d->n_layer, (float) (now_s() - s->t0), 16, 8, s->rgb.data(), s->act.data());
    return true;
}

JevPipeline::JevPipeline() : d_(new Impl) {}

JevPipeline::~JevPipeline() {
    if (d_->ctx) llama_free(d_->ctx);
    if (d_->model) llama_model_free(d_->model);
}

void JevPipeline::set_sampling(const JevSampling & s) { d_->opt.sampling = s; }

void JevPipeline::set_threads(int n) {
    d_->opt.n_threads = n;
    d_->be.set_threads(n);
    if (d_->ctx) llama_set_n_threads(d_->ctx, n, n);
}

bool JevPipeline::load(const JevPaths & p, const JevOptions & o, std::string & err) {
    Impl & d = *d_;
    d.opt = o;
    if (!d.be.init(o.n_threads)) { err = "sem backend de CPU"; return false; }
    // As cabeças (1 GB: CLIP, cabeça e decodificador) carregam numa thread enquanto o backbone e o LoRA carregam nesta.
    llama_backend_init();
    std::string heads_err;
    bool heads_ok = false;
    std::thread heads_thread([&] { heads_ok = d.heads.load(p.heads_gguf, heads_err); });
    struct Joiner { std::thread & t; ~Joiner() { if (t.joinable()) t.join(); } } joiner{ heads_thread };
    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 0;
    // O motor só lê os estados finais; sem isto o llama.cpp carrega a cabeça do vocabulário, que é uma segunda cópia
    // (reempacotada) da tabela de tokens: 497 MiB lidos e nunca usados. A chave é do patch 0001.
    llama_model_kv_override no_head[2] = {};
    std::snprintf(no_head[0].key, sizeof(no_head[0].key), "lumenjev.no_lm_head");
    no_head[0].tag = LLAMA_KV_OVERRIDE_TYPE_BOOL;
    no_head[0].val_bool = true;
    mp.kv_overrides = no_head;
    mp.load_mode = LLAMA_LOAD_MODE_NONE;   // sem mmap: no celular de teste o mmap dobrava a RAM
    // Só a tabela de tokens fica mapeada no arquivo (o patch 0001 a marca para leitura sob demanda): o motor usa umas
    // duzentas linhas dela, então os 497 MiB não são lidos na carga nem ocupam RAM.
    mp.lazy_mode = LLAMA_LAZY_MODE_ON;
    d.model = llama_model_load_from_file(p.backbone_gguf.c_str(), mp);
    if (!d.model) { err = "falha ao carregar o backbone " + p.backbone_gguf; return false; }
    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = 512; cp.n_batch = 512; cp.n_ubatch = 512; cp.n_seq_max = 1;
    cp.n_threads = o.n_threads; cp.n_threads_batch = o.n_threads;
    cp.embeddings = true;   // o patch pula a cabeça do vocabulário neste modo
    d.tap.d = &d;
    if (o.taps) { cp.cb_eval = tap_cb; cp.cb_eval_user_data = &d.tap; }
    d.ctx = llama_init_from_model(d.model, cp);
    if (!d.ctx) { err = "falha ao criar o contexto do backbone"; return false; }
    d.n_embd = llama_model_n_embd(d.model);
    d.n_layer = llama_model_n_layer(d.model);
    if (d.n_embd != HIDDEN) { err = "backbone com largura inesperada"; return false; }
    if (!p.lora_gguf.empty()) {
        d.lora = llama_adapter_lora_init(d.model, p.lora_gguf.c_str());
        if (!d.lora) { err = "falha ao carregar o LoRA " + p.lora_gguf; return false; }
        float scale = 1.0f;
        llama_set_adapters_lora(d.ctx, &d.lora, 1, &scale);
    }
    heads_thread.join();
    if (!heads_ok) { err = heads_err; return false; }
    d.clip.init(d.be, d.heads);
    if (!d.head.init(d.be, d.heads)) { err = "falha ao iniciar a cabeça"; return false; }
    if (!d.dec.init(d.be, d.heads)) { err = "falha ao iniciar o decodificador"; return false; }
    if (!p.source_gguf.empty()) {
        if (!d.src_model.load(p.source_gguf, err)) return false;
        d.dec.init_source(d.src_model);
    }
    if (!p.mmproj_gguf.empty() && !d.vision.load(p.mmproj_gguf, d.model, o.n_threads, err)) return false;
    return true;
}

bool JevPipeline::can_edit() const { return d_->vision.loaded() && d_->dec.has_source(); }

// A edição carrega na primeira vez que é pedida: o texto -> imagem não paga os 0,4 GB da torre de visão e do ramo de origem.
bool JevPipeline::ensure_edit(const std::string & mmproj, const std::string & source_gguf, std::string & err) {
    Impl & d = *d_;
    if (!d.dec.has_source()) {
        if (source_gguf.empty()) { err = "JEV_SOURCE_MISSING: falta jev-source.gguf"; return false; }
        if (!d.src_model.load(source_gguf, err)) { err = "JEV_SOURCE_MISSING: " + err; return false; }
        d.dec.init_source(d.src_model);
    }
    if (!d.vision.loaded()) {
        if (mmproj.empty()) { err = "JEV_VISION_MISSING: falta a torre de visão (mmproj)"; return false; }
        if (!d.vision.load(mmproj, d.model, d.opt.n_threads, err)) { err = "JEV_VISION_MISSING: " + err; return false; }
    }
    return true;
}

// FNV-1a de 64 bits: chave do cache da foto (mesma foto e mesma tarefa = mesmos tokens visuais)
static uint64_t fnv1a(const uint8_t * p, size_t n, uint64_t h = 1469598103934665603ull) {
    for (size_t i = 0; i < n; ++i) { h ^= p[i]; h *= 1099511628211ull; }
    return h;
}

static std::vector<llama_token> tokenize(const llama_vocab * vocab, const std::string & s, int max_tokens = -1) {
    std::vector<llama_token> out(s.size() + 16);
    int n = llama_tokenize(vocab, s.c_str(), (int32_t) s.size(), out.data(), (int32_t) out.size(), false, true);
    if (n < 0) { out.resize((size_t) -n); n = llama_tokenize(vocab, s.c_str(), (int32_t) s.size(), out.data(), (int32_t) out.size(), false, true); }
    out.resize(n < 0 ? 0 : (size_t) n);
    if (max_tokens > 0 && (int) out.size() > max_tokens) out.resize((size_t) max_tokens);
    return out;
}

static bool abort_cb(void * ud) { return ((std::atomic<bool> *) ud)->load(); }

// ------------------------------------------------------------------------------------------------ textos da edição
// jeveration/config.py: três frases por tarefa de estrutura (a primeira é a padrão), uma por estilo, lida atrás de "Edit the image: ".
static bool edit_texts(const JevEdit & e, std::string & instruction, std::string & decoder_text, int & task_id) {
    static const char * HED[3] = { "Generate an image that follows this soft edge map. {cap}",
                                   "Render a picture with the structure of these soft edges. {cap}",
                                   "Create an image whose contours match this HED edge map. {cap}" };
    static const char * DEPTH[3] = { "Generate an image with this depth map. {cap}",
                                     "Render a picture whose depth layout matches this depth map. {cap}",
                                     "Create an image that follows this depth map (bright is near). {cap}" };
    static const char * COLOR[3] = { "Colorize this black-and-white photo.",
                                     "Add natural colors to this grayscale image.",
                                     "Turn this grayscale picture into a color image." };
    const int w = std::min(2, std::max(0, e.wording));
    auto fill = [&](const char * ins) {
        std::string s = ins;
        const size_t k = s.find("{cap}");
        if (k == std::string::npos) { instruction = s; decoder_text = s; return; }
        instruction = s.substr(0, k) + e.caption + s.substr(k + 5);
        decoder_text = e.caption;
    };
    if (e.task == "hed") { fill(HED[w]); task_id = 1; return true; }
    if (e.task == "depth") { fill(DEPTH[w]); task_id = 2; return true; }
    if (e.task == "colorize") { fill(COLOR[w]); task_id = 3; return true; }
    const char * style = nullptr;
    if (e.task == "anime") style = "Convert this image into a clean modern anime illustration, keep the same composition.";
    else if (e.task == "ghibli") style = "Transform this photo into a Studio Ghibli style anime illustration, keep the same composition and subjects.";
    else if (e.task == "watercolor") style = "Repaint this entire image as a loose watercolor painting on paper: soft washes, bleeding edges, visible paper "
                                             "texture, light pencil lines. Keep the same composition, people and objects in the same places.";
    if (!style) return false;
    instruction = std::string("Edit the image: ") + style;
    decoder_text = style;
    task_id = 4;
    return true;
}

bool JevPipeline::generate(const std::string & prompt, uint64_t seed, const JevEvents & ev, std::vector<uint8_t> & rgb_out, Timings * tm, std::string & err) {
    Impl & d = *d_;
    const llama_vocab * vocab = llama_model_get_vocab(d.model);
    auto chat_prefix = [&](const std::string & p) {
        PrefixSpec s;
        for (auto t : tokenize(vocab, "<|im_start|>user\nGenerate an image: ")) s.head.push_back(t);
        for (auto t : tokenize(vocab, p, 128)) s.head.push_back(t);
        for (auto t : tokenize(vocab, "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")) s.head.push_back(t);
        return s;
    };
    const PrefixSpec cond = chat_prefix(prompt), uncond = chat_prefix("");
    // outra semente do mesmo prompt reaproveita o estado do prefixo
    const std::string key = "t2i|" + prompt;
    if (d.snap_key != key) { d.snap.clear(); d.snap_key = key; }
    return run(prompt, cond, &uncond, nullptr, seed, ev, rgb_out, tm, err, 0.0, &d.snap);
}

bool JevPipeline::generate_edit(const JevEdit & e, uint64_t seed, const JevEvents & ev, std::vector<uint8_t> & rgb_out, Timings * tm, std::string & err) {
    Impl & d = *d_;
    if (!e.source) { err = "edição sem imagem de origem"; return false; }
    if (!d.vision.loaded()) { err = "edição sem a torre de visão (mmproj)"; return false; }
    if (!d.dec.has_source()) { err = "edição sem jev-source.gguf"; return false; }
    std::string instruction, decoder_text;
    int task_id = 0;
    if (!edit_texts(e, instruction, decoder_text, task_id)) { err = "tarefa de edição desconhecida: " + e.task; return false; }
    // colorir lê a origem em cinza (luma BT.601, images.py::to_gray); as outras tarefas usam a origem como veio
    std::vector<uint8_t> src(e.source, e.source + (size_t) IMAGE_SIZE * IMAGE_SIZE * 3);
    if (e.task == "colorize")
        for (size_t i = 0; i < (size_t) IMAGE_SIZE * IMAGE_SIZE; ++i) {
            const float y = 0.299f * src[i * 3] + 0.587f * src[i * 3 + 1] + 0.114f * src[i * 3 + 2];
            const uint8_t v = (uint8_t) std::min(255.f, std::max(0.f, std::nearbyint(y)));
            src[i * 3] = src[i * 3 + 1] = src[i * 3 + 2] = v;
        }
    // A leitura da foto conta como a etapa "text" (ler o pedido): a tela não ganha uma etapa nova.
    const double t0 = now_s();
    if (ev.on_stage) ev.on_stage("text", true, 0.f);
    // Os tokens da foto só dependem da foto (já em cinza no colorir): variações da mesma foto não repetem a visão.
    const uint64_t img_key = fnv1a(src.data(), src.size());
    if (d.img_key != img_key || d.img_embd.empty()) {
        d.img_embd.clear();
        if (!d.vision.encode(src.data(), IMAGE_SIZE, IMAGE_SIZE, d.img_embd, d.img_nx, d.img_ny, err)) { d.img_key = 0; return false; }
        d.img_key = img_key;
    }
    const double t_vision = now_s() - t0;
    if (ev.cancel && ev.cancel->load()) { err = "cancelado"; return false; }
    const llama_vocab * vocab = llama_model_get_vocab(d.model);
    PrefixSpec s;
    s.head = tokenize(vocab, "<|im_start|>user\n<|vision_start|>");
    s.img = d.img_embd.data(); s.img_nx = d.img_nx; s.img_ny = d.img_ny;
    s.after = tokenize(vocab, "<|vision_end|>");
    for (auto t : tokenize(vocab, instruction, 128)) s.after.push_back(t);
    for (auto t : tokenize(vocab, "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")) s.after.push_back(t);
    DecoderSource ds;
    ds.rgb = src.data();
    ds.task = task_id;
    // mesma foto, mesma instrução: o estado do prefixo (~300 tokens) também é reaproveitado
    const std::string key = "edit|" + std::to_string(img_key) + "|" + instruction;
    if (d.snap_key != key) { d.snap.clear(); d.snap_key = key; }
    const bool ok = run(decoder_text, s, nullptr, &ds, seed, ev, rgb_out, tm, err, t0, &d.snap);
    if (ok && tm) tm->vision = t_vision;
    return ok;
}

bool JevPipeline::run(const std::string & clip_text, const PrefixSpec & P, const PrefixSpec * U, const DecoderSource * source, uint64_t seed,
                      const JevEvents & ev, std::vector<uint8_t> & rgb_out, Timings * tm, std::string & err,
                      double t_origin, std::vector<uint8_t> * snap_io) {
    Impl & d = *d_;
    const double t_start = t_origin > 0 ? t_origin : now_s();
    auto stage = [&](const char * s, bool begin) { if (ev.on_stage) ev.on_stage(s, begin, (float) (now_s() - t_start)); };
    auto cancelled = [&]() { return ev.cancel && ev.cancel->load(); };
    Rng rng(seed);
    Timings T;
    int applied_threads = d.opt.n_threads;
    auto apply_threads = [&]() {
        if (!ev.threads) return;
        const int n = ev.threads->load();
        if (n > 0 && n != applied_threads) { set_threads(n); applied_threads = n; }
    };
    apply_threads();

    // ---- texto: CLIP ----
    stage("text", true);
    double t0 = now_s();
    std::vector<float> text;
    if (!d.clip.encode(d.tok.encode77(clip_text), text)) { err = "falha no texto do CLIP"; return false; }
    T.text = now_s() - t0;
    stage("text", false);
    if (cancelled()) { err = "cancelado"; return false; }

    // ---- prefixos (o incondicional só existe no texto -> imagem e só entra com CFG) ----
    const JevSampling & S = d.opt.sampling;
    const int rounds = std::max(1, S.rounds);
    const bool any_cfg = U && (S.cfg_first != 1.f || (rounds > 1 && S.cfg_refine != 1.f));
    T.prefix_tokens = (int) (P.head.size() + (size_t) P.img_nx * P.img_ny + P.after.size());
    if (ev.cancel) llama_set_abort_callback(d.ctx, abort_cb, ev.cancel);

    // Processa um pedaço de texto do prefixo em atenção causal, a partir da posição p0 (posições de texto: uma por token).
    auto text_batch = [&](const std::vector<llama_token> & toks, llama_pos p0) -> bool {
        if (toks.empty()) return true;
        llama_batch_ext * b = llama_batch_ext_init(d.ctx);
        for (size_t i = 0; i < toks.size(); ++i) {
            const int32_t idx = llama_batch_ext_add_token(b, 0, toks[i]);
            llama_pos p = p0 + (llama_pos) i;
            llama_batch_ext_set_pos(b, idx, &p);
            llama_batch_ext_set_output_embd(b, idx, false);
        }
        const int rc = llama_process(d.ctx, LLAMA_PROCESS_TYPE_DECODE, b);
        llama_batch_ext_free(b);
        if (rc != 0) { err = cancelled() ? "cancelado" : "falha no passe do prefixo"; return false; }
        return true;
    };

    // Um passe do backbone: prefixo (causal) e 128 decisões (não causal). taps: cores ao vivo por camada.
    // Com imagem (edição), as posições seguem o build_prefix do paper: texto 0..s-1, imagem [s, s+linha, s+coluna], o texto
    // seguinte a partir de s + max(linhas, colunas), e as decisões continuam depois do último token, como texto.
    // As 128 decisões, depois do prefixo já processado (posições a partir de `next`), em atenção não causal.
    auto decide_tail = [&](llama_pos next, const std::vector<float> & tail, std::vector<float> & hq, bool taps) -> bool {
        if (taps) {
            // a entrada da camada 0: as 128 decisões ainda sem o backbone (cores no mesmo PCA das camadas)
            d.tap.viz.reset();
            d.tap.d = &d;
            d.tap.ev = &ev;
            d.tap.t0 = t_start;
            if (ev.on_layer) {
                std::vector<float> rgb(N_CODES * 3), act(N_CODES);
                d.tap.viz.project(tail.data(), rgb.data(), act.data());
                ev.on_layer("backbone", 0, d.n_layer, (float) (now_s() - t_start), 16, 8, rgb.data(), act.data());
            }
        }
        apply_threads();
        llama_set_causal_attn(d.ctx, false);
        d.tap.active = taps && d.opt.taps;
        {
            llama_batch_ext * b = llama_batch_ext_init(d.ctx);
            for (int i = 0; i < N_CODES; ++i) {
                llama_embd e = { tail.data() + (size_t) i * HIDDEN, 1, (size_t) HIDDEN };
                const int32_t idx = llama_batch_ext_add_embd(b, 0, e);
                const llama_pos p = next + i;
                const llama_pos p4[4] = { p, p, p, 0 };
                llama_batch_ext_set_pos(b, idx, p4);
                llama_batch_ext_set_output_embd(b, idx, true);
            }
            const int rc = llama_process(d.ctx, LLAMA_PROCESS_TYPE_DECODE, b);
            llama_batch_ext_free(b);
            d.tap.active = false;
            if (rc != 0) { err = cancelled() ? "cancelado" : "falha no passe das decisões"; return false; }
        }
        const float * h = llama_get_embeddings(d.ctx);
        if (!h) { err = "o backbone não devolveu estados"; return false; }
        hq.assign(h, h + (size_t) N_CODES * HIDDEN);
        ++T.backbone_passes;
        return true;
    };

    // snap: o estado do backbone depois do prefixo (cache das 8 camadas de atenção + estado das 24 DeltaNet), guardado no
    // primeiro passe e restaurado nos seguintes: os passes de refinamento e o CFG não repetem o prefixo (na edição ele tem
    // ~300 tokens, mais que as 128 decisões).
    auto decide = [&](const PrefixSpec & pre, std::vector<uint8_t> & snap, const std::vector<float> & tail, std::vector<float> & hq, bool taps) -> bool {
        apply_threads();
        llama_memory_clear(llama_get_memory(d.ctx), true);
        llama_set_causal_attn(d.ctx, true);
        d.tap.active = false;
        const llama_pos s0 = (llama_pos) pre.head.size();
        const llama_pos end = s0 + (pre.img ? std::max(pre.img_nx, pre.img_ny) : 0) + (llama_pos) pre.after.size();
        static const bool no_snap = getenv("JEV_NO_SNAPSHOT") != nullptr;    // teste: refaz o prefixo em todo passe
        if (no_snap) snap.clear();
        if (!snap.empty()) {
            if (llama_state_seq_set_data(d.ctx, snap.data(), snap.size(), 0) > 0) return decide_tail(end, tail, hq, taps);
            llama_memory_clear(llama_get_memory(d.ctx), true);
            snap.clear();
        }
        if (!text_batch(pre.head, 0)) return false;
        llama_pos next = s0;
        if (pre.img) {
            llama_batch_ext * b = llama_batch_ext_init(d.ctx);
            for (int i = 0; i < pre.img_nx * pre.img_ny; ++i) {
                llama_embd e = { pre.img + (size_t) i * HIDDEN, 1, (size_t) HIDDEN };
                const int32_t idx = llama_batch_ext_add_embd(b, 0, e);
                const llama_pos p4[4] = { s0, s0 + i / pre.img_nx, s0 + i % pre.img_nx, 0 };   // [t, y, x, z]
                llama_batch_ext_set_pos(b, idx, p4);
                llama_batch_ext_set_output_embd(b, idx, false);
            }
            const int rc = llama_process(d.ctx, LLAMA_PROCESS_TYPE_DECODE, b);
            llama_batch_ext_free(b);
            if (rc != 0) { err = cancelled() ? "cancelado" : "falha no passe da imagem"; return false; }
            next = s0 + std::max(pre.img_nx, pre.img_ny);
        }
        if (!text_batch(pre.after, next)) return false;
        next += (llama_pos) pre.after.size();
        const size_t n_snap = llama_state_seq_get_size(d.ctx, 0);
        snap.resize(n_snap);
        if (llama_state_seq_get_data(d.ctx, snap.data(), n_snap, 0) != n_snap) snap.clear();
        return decide_tail(next, tail, hq, taps);
    };

    // ---- passes de decisão: o primeiro parte do estado aleatório (o paper para aqui); os seguintes re-mascaram ----
    // o estado do prefixo: o do pedido (guardado entre pedidos pelo chamador, quando ele passa snap_io) e o do incondicional
    std::vector<uint8_t> snap_local, snap_u;
    std::vector<uint8_t> & snap_c = snap_io ? *snap_io : snap_local;
    RandomState rs = d.head.sample_state(rng);
    std::vector<int> codes(N_CODES, 0), first_codes;
    std::vector<float> conf(N_CODES, 0.f), pch(N_CODES, 0.f);
    std::vector<char> masked(N_CODES, 1);                                  // posições a decidir neste passe
    const int m1 = std::min(N_CODES, std::max(0, (int) std::lround(S.remask * N_CODES)));
    auto lowest = [&](const std::vector<char> & among, int n) {            // as n posições de menor p_chosen entre `among`
        std::vector<int> idx;
        for (int i = 0; i < N_CODES; ++i) if (among[i]) idx.push_back(i);
        std::sort(idx.begin(), idx.end(), [&](int a, int b) { return pch[a] < pch[b]; });
        std::vector<char> out(N_CODES, 0);
        for (int k = 0; k < n && k < (int) idx.size(); ++k) out[idx[k]] = 1;
        return out;
    };
    for (int r = 0; r < rounds; ++r) {
        const float extra4[4] = { 0.f, 0.f, 0.f, r == 0 ? 1.f : S.flag };
        std::vector<float> tail, cond;
        if (!d.head.tail_embeddings(rs, tail, cond, r == 0 ? 0.f : S.h, extra4)) { err = "falha nos embeddings de decisão"; return false; }
        const float g = r == 0 ? S.cfg_first : S.cfg_refine;

        stage("backbone", true);
        t0 = now_s();
        std::vector<float> hq;
        if (!decide(P, snap_c, tail, hq, r == 0)) return false;
        T.backbone += now_s() - t0;
        stage("backbone", false);
        if (cancelled()) { err = "cancelado"; return false; }

        stage("head", true);
        apply_threads();
        t0 = now_s();
        std::vector<float> logits;
        if (!d.head.logits(hq, cond, rs, logits, d.opt.use_fa)) { err = "falha na cabeça"; return false; }
        T.head += now_s() - t0;
        if (g != 1.f && any_cfg) {
            t0 = now_s();
            if (!decide(*U, snap_u, tail, hq, false)) return false;
            T.backbone += now_s() - t0;
            t0 = now_s();
            std::vector<float> lu;
            if (!d.head.logits(hq, cond, rs, lu, d.opt.use_fa)) { err = "falha na cabeça"; return false; }
            for (size_t i = 0; i < logits.size(); ++i) logits[i] = lu[i] + g * (logits[i] - lu[i]);
            T.head += now_s() - t0;
        }
        t0 = now_s();
        d.head.sample_codes(logits, rng, codes, conf, S.temperature, S.top_k, r == 0 ? nullptr : &masked, &pch);
        if (r == 0) first_codes = codes;
        if (ev.on_codes) {
            std::vector<float> rgb(N_CODES * 3), cs(CODE_DIM);
            const std::vector<float> & cb = d.head.codebook();
            // as cores dos códigos usam o mesmo PCA do codebook padronizado
            for (int i = 0; i < N_CODES; ++i) {
                for (int c = 0; c < CODE_DIM; ++c) cs[c] = cb[(size_t) codes[i] * CODE_DIM + c];
                d.head.code_color(cs.data(), &rgb[(size_t) i * 3]);
            }
            ev.on_codes(16, 8, rgb.data(), conf.data());
        }
        T.head += now_s() - t0;
        stage("head", false);
        if (cancelled()) { err = "cancelado"; return false; }
        if (r + 1 == rounds) break;

        // o que fica mascarado no próximo passe
        if (r == 0 || S.schedule == 1) {
            masked = lowest(std::vector<char>(N_CODES, 1), m1);
        } else {
            // maskgit: das posições decididas neste passe, as menos confiantes continuam mascaradas (cosseno até zero)
            const int left = (int) std::floor(m1 * std::cos(1.5707963f * (float) r / (float) (rounds - 1)) + 1e-4f);
            masked = lowest(masked, left);
        }
        int n_masked = 0;
        for (char c : masked) n_masked += c;
        if (n_masked == 0) break;
        rs = d.head.state_from_codes(codes, masked, S.noise, rng);
    }
    {
        double c = 0, p = 0;
        for (int i = 0; i < N_CODES; ++i) { c += conf[i]; p += pch[i]; T.changed += codes[i] != first_codes[i]; }
        T.mean_conf = (float) (c / N_CODES);
        T.mean_p_chosen = (float) (p / N_CODES);
    }

    // ---- decodificador ----
    stage("decode", true);
    t0 = now_s();
    std::vector<float> image;
    FrameCb fcb = [&](int layer, int layers, const uint8_t * rgb, int w, int hh) {
        if (ev.on_frame) ev.on_frame(layer, layers, (float) (now_s() - t_start), rgb, w, hh);
    };
    const std::function<void()> before_layer = apply_threads;
    if (!d.dec.decode(codes, d.head.codebook(), text, d.opt.use_fa, d.opt.preview_every, fcb, ev.cancel, image, &before_layer, source)) { err = cancelled() ? "cancelado" : "falha no decodificador"; return false; }
    rgb_out.resize((size_t) IMAGE_SIZE * IMAGE_SIZE * 3);
    for (size_t i = 0; i < rgb_out.size(); ++i) rgb_out[i] = (uint8_t) std::lround(std::min(1.f, std::max(0.f, image[i])) * 255.f);
    T.decode = now_s() - t0;
    stage("decode", false);
    T.total = now_s() - t_start;
    if (tm) *tm = T;
    return true;
}

}  // namespace jev
