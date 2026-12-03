// Predição densa do checkpoint do Jeveration (jev-dense.gguf): 432 consultas espaciais, uma por célula de 32x32 px da foto
// em 768x576 (grade 24x18), decididas de uma vez pelo backbone, e três cabeças MLP que leem os estados finais delas:
// segmentação (13 classes do NYUv2), profundidade (log de metros) e normais. O paper decide esses mapas de forma
// determinística: aqui não há estado aleatório. Cada consulta pinta uma janela de 16x16 amostras com passo 8; as janelas se
// sobrepõem pela metade e se somam com peso em tenda (jeveration/dense.py::assemble). O mapa sai em 192x144.
#pragma once

#include "jev_common.h"

#include <cstdint>
#include <string>
#include <vector>

namespace jev {

enum class DenseTask { Seg = 0, Depth = 1, Normal = 2 };

struct DenseMap {
    DenseTask task = DenseTask::Depth;
    int w = 0, h = 0, c = 0;      // 192 x 144; c = 13 (seg), 1 (depth), 3 (normal)
    std::vector<float> raw;       // [c][h][w] depois da montagem: logits, log de metros ou normal ainda sem normalizar
};

class JevDense {
public:
    bool init(Backend & be, const Model & m, std::string & err);
    bool ready() const { return m_ != nullptr; }
    int grid_w() const { return gw_; }
    int grid_h() const { return gh_; }
    int n() const { return gw_ * gh_; }
    int input_w() const { return in_w_; }
    int input_h() const { return in_h_; }
    int map_w() const { return gw_ * sub_; }
    int map_h() const { return gh_ * sub_; }
    // vis: [n][2560] tokens visuais da foto (um por célula, em ordem raster) -> q: [n][2560] = consultas + q_vis(vis)
    bool queries(const float * vis, std::vector<float> & q);
    // hq: [n][2560] estados finais das consultas -> mapa montado
    bool readout(DenseTask t, const std::vector<float> & hq, DenseMap & out);

    static const char * instruction(DenseTask t);     // config.DENSE_INSTRUCTIONS
    static int channels(DenseTask t);
    static const char * name(DenseTask t);
    static const char * const * seg_classes();        // as 13 classes do NYUv2, na ordem do checkpoint

private:
    Backend * be_ = nullptr;
    const Model * m_ = nullptr;
    int gh_ = 18, gw_ = 24, sub_ = 8, in_h_ = 576, in_w_ = 768;
};

// Pós-processamento (dense.py::to_predictions)
void dense_depth_m(const DenseMap & m, std::vector<float> & depth);     // [h][w] em metros: exp(clamp(raw, -5, 5))
void dense_normals(const DenseMap & m, std::vector<float> & n3);        // [h][w][3], vetores unitários
void dense_classes(const DenseMap & m, std::vector<uint8_t> & cls);     // [h][w], argmax das 13 classes

// Disparidade relativa em 0..1 (perto = 1): 1/profundidade, normalizada pelos percentis 2 e 98.
void depth_to_disparity(const std::vector<float> & depth, std::vector<float> & disp);

// Redimensionamento bilinear como o F.interpolate(align_corners=False) do PyTorch, sem antialias.
void resize_rgb_bilinear(const uint8_t * src, int sw, int sh, uint8_t * dst, int dw, int dh);     // arredonda e corta em 0..255
void resize_f32_bilinear(const float * src, int sw, int sh, int c, float * dst, int dw, int dh);  // [h][w][c] intercalado

}  // namespace jev
