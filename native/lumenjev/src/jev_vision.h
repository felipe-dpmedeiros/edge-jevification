// Torre de visão do Qwen3.5-4B (mmproj do llama.cpp, projetor qwen3vl_merger) para a edição do Jeveration: uma foto de
// 512x512 vira 16x16 = 256 tokens visuais na largura do backbone (2560), como o `vision_tokens` do paper.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

struct llama_model;
struct mtmd_context;

namespace jev {

class JevVision {
public:
    ~JevVision();
    bool load(const std::string & mmproj, const llama_model * model, int n_threads, std::string & err);
    bool loaded() const { return ctx_ != nullptr; }
    // rgb: w*h*3 bytes -> embd [nx*ny][2560] em ordem raster, grade (nx, ny) depois da fusão 2x2
    bool encode(const uint8_t * rgb, int w, int h, std::vector<float> & embd, int & nx, int & ny, std::string & err);
    void unload();

private:
    mtmd_context * ctx_ = nullptr;
    int n_embd_ = 0;
};

}  // namespace jev
