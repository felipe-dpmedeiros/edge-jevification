// jev_probe: valida a mecânica do backbone do Jeveration em cima do llama.cpp, sem cabeça nem decodificador.
//
//   passe 1  prefixo "Generate an image: <prompt>" em formato de chat, atenção causal;
//   passe 2  128 tokens de decisão entrando como embeddings, atenção NÃO causal (os 128 se enxergam entre si e
//            enxergam o prefixo, como o `block_sequence_ids` do backbone_forward do paper); lê o estado final
//            e o de camadas escolhidas.
// Repete --iters vezes para separar o custo da primeira geração (reserva do escalonador) do regime.
//
// Uso: jev_probe -m <Qwen3.5-4B.gguf> [-l <lora.gguf>] [-t N] [-p "prompt"] [--layers 8,16,24,31] [--seed N] [--iters N]
#include "llama.h"
#include "ggml.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <sstream>
#include <string>
#include <vector>

static const int NUM_CODES = 128;

static std::vector<llama_token> tokenize(const llama_vocab * vocab, const std::string & s, int max_tokens = -1) {
    std::vector<llama_token> out(s.size() + 16);
    int n = llama_tokenize(vocab, s.c_str(), (int32_t) s.size(), out.data(), (int32_t) out.size(), /*add_special*/ false, /*parse_special*/ true);
    if (n < 0) {
        out.resize((size_t) -n);
        n = llama_tokenize(vocab, s.c_str(), (int32_t) s.size(), out.data(), (int32_t) out.size(), false, true);
    }
    out.resize(n < 0 ? 0 : (size_t) n);
    if (max_tokens > 0 && (int) out.size() > max_tokens) out.resize((size_t) max_tokens);
    return out;
}

static void stats(const char * what, const float * x, size_t n) {
    double sum = 0, sq = 0, mn = 1e30, mx = -1e30;
    size_t bad = 0;
    for (size_t i = 0; i < n; ++i) {
        const double v = x[i];
        if (!std::isfinite(v)) { ++bad; continue; }
        sum += v; sq += v * v; mn = std::min(mn, v); mx = std::max(mx, v);
    }
    const double cnt = (double) (n - bad ? n - bad : 1);
    const double m = sum / cnt;
    const double sd = std::sqrt(std::max(0.0, sq / cnt - m * m));
    printf("  %-18s n=%zu mean=%+.4f std=%.4f min=%+.3f max=%+.3f nonfinite=%zu\n", what, n, m, sd, mn, mx, bad);
}

int main(int argc, char ** argv) {
    std::string model_path, lora_path, prompt = "A lone pine tree on a small island in a calm lake at dawn.";
    std::string layers_arg = "8,16,24,31";
    int threads = 4, iters = 2;
    unsigned seed = 1234;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        auto next = [&]() -> std::string { return i + 1 < argc ? argv[++i] : ""; };
        if (a == "-m") model_path = next();
        else if (a == "-l") lora_path = next();
        else if (a == "-t") threads = atoi(next().c_str());
        else if (a == "-p") prompt = next();
        else if (a == "--layers") layers_arg = next();
        else if (a == "--seed") seed = (unsigned) strtoul(next().c_str(), nullptr, 10);
        else if (a == "--iters") iters = atoi(next().c_str());
    }
    if (model_path.empty()) { fprintf(stderr, "uso: jev_probe -m modelo.gguf [-l lora.gguf] [-t N] [-p prompt]\n"); return 2; }

    std::vector<int> layers;
    { std::stringstream ss(layers_arg); std::string t; while (std::getline(ss, t, ',')) if (!t.empty()) layers.push_back(atoi(t.c_str())); }

    llama_backend_init();
    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 0;
    mp.load_mode = LLAMA_LOAD_MODE_NONE; // sem mmap: o mmap dobrava a RAM no celular de teste
    const int64_t t_load0 = ggml_time_us();
    llama_model * model = llama_model_load_from_file(model_path.c_str(), mp);
    if (!model) { fprintf(stderr, "falha ao carregar o modelo\n"); return 1; }
    const int64_t t_load1 = ggml_time_us();

    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = 512; cp.n_batch = 512; cp.n_ubatch = 512; cp.n_seq_max = 1;
    cp.n_threads = threads; cp.n_threads_batch = threads;
    cp.embeddings = true; // fica ligado nos dois passes: virar a chave pede nova reserva do escalonador (o patch pula a cabeça do vocabulário)
    llama_context * ctx = llama_init_from_model(model, cp);
    if (!ctx) { fprintf(stderr, "falha ao criar o contexto\n"); return 1; }

    const int n_embd = llama_model_n_embd(model), n_layer = llama_model_n_layer(model);
    printf("modelo: n_embd=%d n_layer=%d  carga %.2f s\n", n_embd, n_layer, (t_load1 - t_load0) / 1e6);

    if (!lora_path.empty()) {
        const int64_t t0 = ggml_time_us();
        llama_adapter_lora * ad = llama_adapter_lora_init(model, lora_path.c_str());
        if (!ad) { fprintf(stderr, "falha ao carregar o LoRA\n"); return 1; }
        float scale = 1.0f;
        llama_set_adapters_lora(ctx, &ad, 1, &scale);
        printf("LoRA carregado em %.2f s\n", (ggml_time_us() - t0) / 1e6);
    }
    for (int l : layers) llama_set_embeddings_layer_inp(ctx, (uint32_t) l, true); // uma vez só: cada chamada pede nova reserva

    // Prompt no formato de chat do paper (enable_thinking=False).
    const llama_vocab * vocab = llama_model_get_vocab(model);
    std::vector<llama_token> prefix;
    for (auto t : tokenize(vocab, "<|im_start|>user\nGenerate an image: ")) prefix.push_back(t);
    for (auto t : tokenize(vocab, prompt, 128)) prefix.push_back(t);
    for (auto t : tokenize(vocab, "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n")) prefix.push_back(t);
    printf("prefixo: %zu tokens (+ %d de decisão = N %zu)\n", prefix.size(), NUM_CODES, prefix.size() + NUM_CODES);

    std::mt19937 rng(seed);
    std::normal_distribution<float> nd(0.f, 1.f);
    std::vector<float> dec((size_t) NUM_CODES * n_embd);

    const float * h = nullptr;
    for (int it = 0; it < iters; ++it) {
        printf("-- geração %d --\n", it + 1);
        const int64_t t_gen0 = ggml_time_us();

        // ---- passe 1: prefixo, causal ----
        llama_memory_clear(llama_get_memory(ctx), true);
        llama_set_causal_attn(ctx, true);
        {
            llama_batch_ext * b = llama_batch_ext_init(ctx);
            for (size_t i = 0; i < prefix.size(); ++i) {
                const int32_t idx = llama_batch_ext_add_token(b, 0, prefix[i]);
                llama_pos p = (llama_pos) i;
                llama_batch_ext_set_pos(b, idx, &p);
                llama_batch_ext_set_output_embd(b, idx, i + 1 == prefix.size());
            }
            const int64_t t0 = ggml_time_us();
            const int rc = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, b);
            printf("passe 1 (prefixo): rc=%d  %.2f s\n", rc, (ggml_time_us() - t0) / 1e6);
            llama_batch_ext_free(b);
            if (rc != 0) return 1;
        }

        // ---- passe 2: 128 tokens de decisão como embeddings, não causal ----
        for (auto & v : dec) v = 0.05f * nd(rng); // placeholder: o estado real vem da cabeça do Jeveration
        llama_set_causal_attn(ctx, false);
        {
            llama_batch_ext * b = llama_batch_ext_init(ctx);
            for (int i = 0; i < NUM_CODES; ++i) {
                llama_embd e = { dec.data() + (size_t) i * n_embd, 1, (size_t) n_embd };
                const int32_t idx = llama_batch_ext_add_embd(b, 0, e);
                const llama_pos p = (llama_pos) prefix.size() + i;
                const llama_pos p4[4] = { p, p, p, 0 }; // [t, y, x, z] do M-RoPE: as três primeiras iguais, como no HF
                llama_batch_ext_set_pos(b, idx, p4);
                llama_batch_ext_set_output_embd(b, idx, true);
            }
            const int64_t t0 = ggml_time_us();
            const int rc = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, b);
            printf("passe 2 (128 decisões, não causal): rc=%d  %.2f s\n", rc, (ggml_time_us() - t0) / 1e6);
            llama_batch_ext_free(b);
            if (rc != 0) return 1;
        }
        h = llama_get_embeddings(ctx);
        printf("geração %d: %.2f s\n", it + 1, (ggml_time_us() - t_gen0) / 1e6);
    }

    if (!h) { fprintf(stderr, "sem embeddings de saída\n"); return 1; }
    printf("estados (última geração):\n");
    stats("saída final", h, (size_t) NUM_CODES * n_embd);
    for (int l : layers) {
        const float * x = llama_get_embeddings_layer_inp(ctx, (uint32_t) l);
        char name[32]; snprintf(name, sizeof name, "entrada camada %d", l);
        stats(name, x, (size_t) NUM_CODES * n_embd);
    }
    // Amostra para comparar com outras implementações: 4 valores do primeiro e do último token de decisão.
    printf("saída[0][0..3]   = %+.5f %+.5f %+.5f %+.5f\n", h[0], h[1], h[2], h[3]);
    const float * last = h + (size_t) (NUM_CODES - 1) * n_embd;
    printf("saída[127][0..3] = %+.5f %+.5f %+.5f %+.5f\n", last[0], last[1], last[2], last[3]);

    llama_free(ctx);
    llama_model_free(model);
    llama_backend_free();
    return 0;
}
