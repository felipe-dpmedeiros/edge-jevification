// Decodificador do TA-TiTok (ViT-L de 24 camadas, 512 px, texto do CLIP como guia): 128 códigos -> 512x512 RGB.
// Roda camada por camada, para mostrar a imagem se formando: depois de cada camada a saída passa pelo ln_post e pela
// cabeça de pixels (a "lente" logit), o que dá uma prévia de 128x128 do que o modelo já "pintou".
#pragma once

#include "jev_common.h"
#include "jev_kernels.h"

#include <atomic>
#include <functional>
#include <vector>

namespace jev {

using FrameCb = std::function<void(int layer, int layers, const uint8_t * rgb, int w, int h)>;

// Imagem de origem da edição (o SourceDecoder do paper): 512x512 RGB e o id da tarefa (hed 1, depth 2, colorize 3, estilos 4).
struct DecoderSource {
    const uint8_t * rgb = nullptr;
    int task = 0;
};

class JevDecoder {
public:
    ~JevDecoder();
    bool init(Backend & be, const Model & m);
    // ramo da imagem de origem (jev-source.gguf: src.in.*, src.task, src.gates.*); sem ele só há texto -> imagem
    bool init_source(const Model & src);
    bool has_source() const { return src_ != nullptr; }
    // codes: 128; codebook: [8192][64]; text: [77][768]. image: 512*512*3 floats (HWC), depois do conv_out, sem recorte.
    // source: só na edição; as comportas trocam parte dos remendos pelos traços da origem a cada 4 camadas.
    bool decode(const std::vector<int> & codes, const std::vector<float> & codebook, const std::vector<float> & text, bool use_fa,
                int preview_every, const FrameCb & on_frame, const std::atomic<bool> * cancel, std::vector<float> & image,
                const std::function<void()> * before_layer = nullptr, const DecoderSource * source = nullptr);
private:
    bool pixel_head(const std::vector<float> & x, std::vector<float> & out);               // x [1230][1024] -> [1024][768]
    bool source_features(const DecoderSource & s, std::vector<float> & ce);                // -> [1024 remendos][1024]
    Backend * be_ = nullptr;
    const Model * m_ = nullptr;
    const Model * src_ = nullptr;
    int gate_every_ = 4;
    std::vector<float> conv_w_, conv_b_;
    int layers_ = DEC_LAYERS;
    AttnScratch * attn_ = nullptr;   // memória de trabalho da atenção (jev_kernels.h)
};

}  // namespace jev
