// Núcleo compartilhado do motor do Jeveration: backend de CPU, carregador de pesos em GGUF (com o reempacotamento
// de Q8_0/Q4_0/K-quants do ggml-cpu) e utilitários de grafo. Tudo em ggml puro, no mesmo ggml que o llama.cpp usa.
#pragma once

#include "ggml.h"
#include "ggml-alloc.h"
#include "ggml-backend.h"
#include "ggml-cpu.h"
#include "gguf.h"

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <map>
#include <string>
#include <vector>

#define JEV_LOG(...) do { fprintf(stderr, "[jev] " __VA_ARGS__); fputc('\n', stderr); } while (0)

namespace jev {

// Constantes do checkpoint publicado (jeveration/config.py).
constexpr int N_CODES      = 128;
constexpr int CODE_DIM     = 64;
constexpr int CODEBOOK     = 8192;
constexpr int HIDDEN       = 2560;   // largura do Qwen3.5-4B
constexpr int HEAD_WIDTH   = 2048;
constexpr int HEAD_DEPTH   = 8;
constexpr int HEAD_HEADS   = 16;
constexpr int COND_DIM     = 512;
constexpr int TIME_DIM     = 256;
constexpr int DEC_WIDTH    = 1024;
constexpr int DEC_LAYERS   = 24;
constexpr int DEC_HEADS    = 16;
constexpr int DEC_GRID     = 32;     // 512 px / 16
constexpr int DEC_PATCH    = 16;
constexpr int TEXT_LEN     = 77;
constexpr int TEXT_DIM     = 768;
constexpr int CLIP_LAYERS  = 12;
constexpr int CLIP_HEADS   = 12;
constexpr int IMAGE_SIZE   = 512;
constexpr float MASK_PROB   = 0.6f;
constexpr float STATE_NOISE = 0.1f;

struct Backend {
    ggml_backend_t   cpu    = nullptr;
    ggml_gallocr_t   galloc = nullptr;
    int              n_threads = 4;

    bool init(int threads);
    void set_threads(int n);
    ~Backend();
};

// Um GGUF de pesos. Os tensores 2D quantizados que o ggml-cpu sabe reempacotar vão para o buffer de reempacotamento
// (kernels 4x4/8x4 com dotprod); o resto fica no buffer normal da CPU.
struct Model {
    gguf_context *                    gguf = nullptr;
    std::vector<ggml_context *>       ctxs;
    std::vector<ggml_backend_buffer_t> bufs;
    std::map<std::string, ggml_tensor *> t;

    bool load(const std::string & path, std::string & err);
    ggml_tensor * get(const std::string & name) const;   // aborta se não existir: arquivo errado
    bool has(const std::string & name) const { return t.count(name) != 0; }
    int64_t     kv_int(const char * key, int64_t def) const;
    float       kv_f32(const char * key, float def) const;
    std::string kv_str(const char * key) const;
    size_t      bytes() const;
    ~Model();
};

// Um grafo de uso único: contexto sem dados + alocação no gallocr do backend + execução.
struct Graph {
    ggml_context * ctx = nullptr;
    ggml_cgraph *  gf  = nullptr;
    Backend &      be;

    Graph(Backend & b, size_t max_nodes = 4096);
    ~Graph();
    bool run();                                      // aloca e calcula
    static void set(ggml_tensor * t, const void * data, size_t n_bytes) { ggml_backend_tensor_set(t, data, 0, n_bytes); }
    static void get(const ggml_tensor * t, void * data, size_t n_bytes)  { ggml_backend_tensor_get(t, data, 0, n_bytes); }
};

// Blocos de grafo reaproveitados pelo CLIP, pela cabeça e pelo decodificador.
ggml_tensor * layer_norm(ggml_context * ctx, ggml_tensor * x, ggml_tensor * w, ggml_tensor * b, float eps);
ggml_tensor * linear(ggml_context * ctx, ggml_tensor * w, ggml_tensor * b, ggml_tensor * x);  // w: [in,out] no ggml; b pode ser null
// Atenção multi-cabeça. q,k,v: [d_head, n_tokens, n_head] (f32). mask: [n_kv, n_q] f32 ou null. Retorna [d_head*n_head, n_q].
ggml_tensor * attention(ggml_context * ctx, ggml_tensor * q, ggml_tensor * k, ggml_tensor * v, ggml_tensor * mask, float scale, bool use_fa);

// PNG sem compressão (blocos "stored" do deflate), RGB 8 bits, só para os testes e para o resultado final.
bool write_png(const std::string & path, const uint8_t * rgb, int w, int h);

}  // namespace jev
