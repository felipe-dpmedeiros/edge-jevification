// Os efeitos animados feitos com os mapas densos que o modelo decide (jev_dense.h): Foto 3D (profundidade), Foco
// (profundidade) e Luz (normais). Tudo na CPU, em threads por linha, com a foto e os mapas já no mesmo tamanho.
#pragma once

#include "jev_gif.h"

#include <atomic>
#include <cstdint>
#include <functional>
#include <vector>

namespace jev {

// Filtro guiado (He et al., 2010) de um mapa de c canais intercalados, guiado pela luminância da foto: o mapa chega em
// 192x144 e é ampliado; o filtro devolve as bordas dele às bordas da foto.
void guided_filter(const uint8_t * rgb, int w, int h, float * p, int c, int radius, float eps, int threads = 1);

// Reduz uma foto RGB por média de área (cada pixel novo é a média do retângulo de origem que ele cobre): sem o
// serrilhado do bilinear quando a redução é grande, como de 12 MP para 640 px.
void downscale_rgb_area(const uint8_t * rgb, int w, int h, int W, int H, std::vector<uint8_t> & out);

// Progresso da renderização: quadro `index` (0..count-1) pronto.
using FrameSink = std::function<void(int index, int count, const uint8_t * rgb)>;

struct AnimParams {
    int frames = 60;
    int delay_cs = 4;
    int threads = 4;
    std::atomic<bool> * cancel = nullptr;
};

// Foto 3D: a câmera passeia num círculo pequeno; cada ponto desloca na proporção da disparidade (perto = 1) menos a do plano
// de foco. O pixel de origem é achado por uma marcha da frente para trás (relief mapping): a primeira superfície que o
// raio encontra cobre as de trás.
bool anim_parallax(const uint8_t * rgb, int w, int h, const float * disp, const AnimParams & p, GifFrames & out, const FrameSink & sink);

// Foco: o plano de foco vai do perto ao longe e volta; o desfoque de cada pixel cresce com a distância dele ao plano.
bool anim_focus(const uint8_t * rgb, int w, int h, const float * disp, const AnimParams & p, GifFrames & out, const FrameSink & sink);

// Luz: uma luz dá a volta na cena; o sombreamento vem das normais (n . l), com luz ambiente e o brilho médio de cada quadro
// segurado no da foto. normals: [h][w][3] unitárias, no referencial da tela (x à direita, y para cima, z para quem olha).
bool anim_light(const uint8_t * rgb, int w, int h, const float * normals, const AnimParams & p, GifFrames & out, const FrameSink & sink);

}  // namespace jev
