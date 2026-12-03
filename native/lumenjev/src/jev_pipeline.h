// Pipeline completo do Jeveration: prompt -> texto (CLIP) -> backbone Qwen3.5 (llama.cpp, dois passes) -> cabeça ->
// 128 códigos -> decodificador ViT -> 512x512. Emite eventos ao vivo para a tela mostrar o modelo construindo a imagem.
#pragma once

#include "jev_clip.h"
#include "jev_common.h"
#include "jev_decoder.h"
#include "jev_dense.h"
#include "jev_head.h"

#include <atomic>
#include <functional>
#include <memory>
#include <string>
#include <vector>

struct llama_model;
struct llama_context;
struct llama_adapter_lora;

namespace jev {

struct JevPaths {
    std::string backbone_gguf;   // Qwen3.5-4B (Q4_K_M)
    std::string lora_gguf;       // jev-lora.gguf (pode ser vazio: backbone puro, só para depuração)
    std::string heads_gguf;      // jev-heads.gguf
    // edição (opcionais): torre de visão do Qwen3.5-4B e o ramo da imagem de origem do decodificador
    std::string mmproj_gguf;     // mmproj-Qwen3.5-4B-Q8_0.gguf
    std::string source_gguf;     // jev-source.gguf
};

// Pedido de edição (image_to_image do paper). Tarefas: hed e depth (mapa de bordas suaves, branco no preto, ou de
// profundidade, claro = perto, mais a legenda da imagem desejada), colorize (foto, lida em cinza), anime, ghibli, watercolor.
struct JevEdit {
    std::string task;                    // em "depth", uma foto colorida passa antes pela profundidade decidida pelo modelo
    std::string caption;                 // hed / depth
    int wording = 0;                     // hed / depth / colorize: qual das três frases treinadas
    const uint8_t * source = nullptr;    // 512x512x3 RGB, já quadrada
};

// Prefixo do backbone: texto, tokens visuais opcionais (edição) e mais texto.
struct PrefixSpec {
    std::vector<int32_t> head;           // llama_token
    const float * img = nullptr;         // [img_nx * img_ny][2560], raster
    int img_nx = 0, img_ny = 0;
    std::vector<int32_t> after;
};

// Amostragem dos códigos. O padrão é o do paper (um passe, temperatura 1, sem CFG); o resto é experimental (2/12/2026): passes
// de refinamento que re-mascaram os códigos de menor confiança e decidem de novo, como a "correção" que o paper usa só no treino.
struct JevSampling {
    float temperature = 1.f;     // temperatura da amostragem dos códigos
    int   top_k       = 0;       // 0 = todos os 8192
    float cfg_first   = 1.f;     // guia sem classificador no primeiro passe (1 = desligado; o incondicional é o prompt vazio)
    float cfg_refine  = 1.f;     // ... nos passes de refinamento
    int   rounds      = 1;       // passes de decisão no total (1 = o paper)
    float remask      = 0.5f;    // fração re-mascarada depois do primeiro passe (a correção do paper usa 50%)
    int   schedule    = 0;       // 0 = maskgit (revela aos poucos, termina sem máscara); 1 = gibbs (re-mascara a mesma fração a cada passe)
    float noise       = 0.1f;    // ruído no estado dos passes de refinamento (o estado aleatório usa 0,1)
    float h           = 0.f;     // entrada do h_mlp nos passes de refinamento (o paper: 0)
    float flag        = 1.f;     // último escalar do CondEmbed nos passes de refinamento (o paper: 1)
};

// Efeito animado (GIF) feito com os mapas densos que o modelo decide para uma foto: "gif3d" (a câmera passeia, paralaxe pela
// profundidade), "giffocus" (o foco viaja do perto ao longe) e "giflight" (uma luz dá a volta na cena, pelas normais).
struct JevAnimRequest {
    std::string effect;
    const uint8_t * rgb = nullptr;   // a foto, w*h*3, qualquer tamanho
    int w = 0, h = 0;
    int frames = 60;
    int delay_cs = 4;                // 60 quadros a 4 cs: um laço de 2,4 s
};

struct JevOptions {
    int  n_threads     = 4;
    bool use_fa        = true;
    int  preview_every = 2;      // uma prévia do decodificador a cada N camadas (0 = nenhuma)
    bool taps          = true;   // estados por camada do backbone, ao vivo
    JevSampling sampling;
};

struct JevEvents {
    std::function<void(const char * stage, bool begin, float seconds)> on_stage;
    // backbone: layer = camadas já calculadas (0 = a entrada). rgb: 3*w*h em 0..1, activity: w*h em 0..1 (w=16, h=8)
    std::function<void(const char * stage, int layer, int layers, float seconds, int w, int h, const float * rgb, const float * activity)> on_layer;
    std::function<void(int w, int h, const float * rgb, const float * confidence)> on_codes;
    std::function<void(int layer, int layers, float seconds, const uint8_t * rgb, int w, int h)> on_frame;
    std::atomic<bool> * cancel = nullptr;
    // Contagem de threads desejada, atualizada de fora (o Android muda a cpuset no meio da geração): o pipeline aplica no começo
    // de cada etapa e a cada camada do decodificador. Com mais threads do que núcleos liberados a barreira do ggml trava.
    std::atomic<int> * threads = nullptr;
};

struct Timings {
    double text = 0, vision = 0, backbone = 0, head = 0, decode = 0, total = 0;
    int prefix_tokens = 0;
    int backbone_passes = 0;                 // passes de decisão no backbone (com CFG, dois por passe)
    float mean_conf = 0, mean_p_chosen = 0;  // do último passe: maior probabilidade e probabilidade do código escolhido, médias
    int changed = 0;                         // códigos que mudaram do primeiro passe para o final
};

class JevPipeline {
public:
    JevPipeline();
    ~JevPipeline();
    bool load(const JevPaths & p, const JevOptions & o, std::string & err);
    void set_threads(int n);
    void set_sampling(const JevSampling & s);
    // rgb: 512*512*3 bytes
    bool generate(const std::string & prompt, uint64_t seed, const JevEvents & ev, std::vector<uint8_t> & rgb, Timings * t, std::string & err);
    bool generate_edit(const JevEdit & e, uint64_t seed, const JevEvents & ev, std::vector<uint8_t> & rgb, Timings * t, std::string & err);
    bool can_edit() const;
    // carrega a torre de visão e o ramo de origem na primeira edição (fica carregado enquanto o contexto viver)
    bool ensure_edit(const std::string & mmproj, const std::string & source_gguf, std::string & err);
    // Predição densa (profundidade, normais, segmentação): carrega jev-dense.gguf e a torre de visão na primeira vez.
    bool can_dense() const;
    bool ensure_dense(const std::string & mmproj, const std::string & dense_gguf, std::string & err);
    // Mapas densos de uma foto de qualquer tamanho (vai a 768x576 como no paper). Uma passada do backbone por tarefa, sem
    // estado aleatório; a visão, o prefixo da foto e os mapas já decididos ficam guardados para a mesma foto.
    bool dense(const uint8_t * rgb, int w, int h, const std::vector<DenseTask> & tasks, const JevEvents & ev,
               std::vector<DenseMap> & out, Timings * t, std::string & err);
    // GIF animado (bytes do arquivo) a partir dos mapas densos da foto. Eventos: "text" (foto e visão), "backbone", "head"
    // (a decisão densa), "decode" (renderização e codificação); on_frame traz quadros do GIF enquanto ele é feito.
    bool animate(const JevAnimRequest & r, const JevEvents & ev, std::vector<uint8_t> & gif, Timings * t, std::string & err);
    struct Impl;
private:
    // t_origin: relógio dos eventos (0 = agora); snap_io: estado do prefixo reaproveitado entre pedidos (vazio = calcula e guarda)
    bool run(const std::string & clip_text, const PrefixSpec & cond, const PrefixSpec * uncond, const DecoderSource * source, uint64_t seed,
             const JevEvents & ev, std::vector<uint8_t> & rgb, Timings * t, std::string & err,
             double t_origin = 0.0, std::vector<uint8_t> * snap_io = nullptr);
    std::unique_ptr<Impl> d_;
};

}  // namespace jev
