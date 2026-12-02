// Torre de texto do CLIP ViT-L/14-336 (a que o decodificador do TA-TiTok lê) e o tokenizador BPE do open_clip.
#pragma once

#include "jev_common.h"

#include <string>
#include <unordered_map>
#include <vector>

namespace jev {

// Tokenizador do open_clip: minúsculas, BPE de 49408 símbolos, contexto de 77 com [SOT] ... [EOT] e preenchimento com 0.
class ClipTokenizer {
public:
    ClipTokenizer();
    std::vector<int32_t> encode77(const std::string & text) const;
    std::vector<int32_t> encode(const std::string & text) const;   // sem SOT/EOT/preenchimento
private:
    std::unordered_map<std::string, int> encoder_;
    std::map<std::pair<std::string, std::string>, int> ranks_;
    std::string byte_enc_[256];
    mutable std::unordered_map<std::string, std::vector<int>> cache_;
    std::vector<int> bpe(const std::string & mapped) const;
};

class ClipText {
public:
    bool init(Backend & be, const Model & m);
    // ids: 77 tokens -> out: [77][768] (uma linha por token, 768 floats), a saída por token depois do ln_final
    bool encode(const std::vector<int32_t> & ids, std::vector<float> & out);
private:
    Backend * be_ = nullptr;
    const Model * m_ = nullptr;
    std::vector<float> causal_;
    int layers_ = CLIP_LAYERS;
};

}  // namespace jev
