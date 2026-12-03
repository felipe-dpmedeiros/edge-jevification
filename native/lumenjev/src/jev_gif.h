// Codificador de GIF animado, sem dependências: uma paleta global de 255 cores (corte pela mediana sobre amostras de vários
// quadros), pontilhado ordenado (Bayer 8x8, fixo no espaço: não "ferve" de um quadro para o outro como o Floyd-Steinberg),
// quadros seguintes só com o retângulo que mudou e índice transparente onde o pixel ficou igual, LZW de até 12 bits e laço
// infinito (extensão NETSCAPE2.0).
#pragma once

#include <cstdint>
#include <vector>

namespace jev {

struct GifFrames {
    int w = 0, h = 0;
    int delay_cs = 4;                              // centésimos de segundo por quadro
    std::vector<std::vector<uint8_t>> rgb;         // w*h*3 cada
};

// keep: tolerância (níveis por canal) para um pixel seguir com a cor do quadro anterior; 0 desliga.
bool encode_gif(const GifFrames & f, std::vector<uint8_t> & out, float dither = 6.f, int keep = 6);

}  // namespace jev
