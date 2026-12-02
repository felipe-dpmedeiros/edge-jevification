// Lado do gerador do Jeveration que não é o backbone: o estado aleatório compartilhado, os embeddings dos 128 tokens de
// decisão, a cabeça de imagem (8 blocos com adaLN) que lê os estados finais do backbone, e a amostragem dos códigos.
#pragma once

#include "jev_common.h"

#include <cstdint>
#include <vector>

namespace jev {

// Gerador determinístico entre plataformas (a std::normal_distribution muda de uma libstdc++ para outra).
struct Rng {
    uint64_t s;
    explicit Rng(uint64_t seed = 1) : s(seed * 0x9E3779B97F4A7C15ull + 0x1234567ull) {}
    uint64_t next() {
        s += 0x9E3779B97F4A7C15ull;
        uint64_t z = s;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
        return z ^ (z >> 31);
    }
    float uniform() { return (float) ((next() >> 40) * (1.0 / 16777216.0)); }                // [0, 1)
    float normal() {
        const float u1 = std::max(uniform(), 1e-7f), u2 = uniform();
        return std::sqrt(-2.f * std::log(u1)) * std::cos(6.28318530718f * u2);
    }
    int randint(int n) { return (int) (next() % (uint64_t) n); }
};

struct RandomState {
    std::vector<float> state;     // [128][64]
    float t = 0.f;                // fração de posições mascaradas
};

class JevHead {
public:
    bool init(Backend & be, const Model & m);

    RandomState sample_state(Rng & rng) const;
    // Estado de um passe de refinamento (experimental, fora do paper): as posições visíveis levam o código já escolhido, as
    // mascaradas o mask_emb, com ruído `noise` como no estado aleatório; t = fração mascarada.
    RandomState state_from_codes(const std::vector<int> & codes, const std::vector<char> & masked, float noise, Rng & rng) const;
    // [128][2560]: z_in(estado) + z_pos + t_mlp(t) + h_mlp(h); também devolve o vetor de condição c [512] da cabeça.
    // O paper usa h = 0 e CondEmbed(t, 0, 0, 0, 1); extra4 troca os quatro últimos escalares (experimental).
    bool tail_embeddings(const RandomState & rs, std::vector<float> & tail, std::vector<float> & cond, float h = 0.f, const float * extra4 = nullptr);
    // hq: [128][2560] estados finais do backbone -> logits [128][8192]; u_out opcional [128][2048]
    bool logits(const std::vector<float> & hq, const std::vector<float> & cond, const RandomState & rs, std::vector<float> & logits, bool use_fa);
    // Sorteia os códigos (temperatura e top-k; o paper usa 1 e todos). only: só as posições marcadas são sorteadas, as outras
    // mantêm o código atual. confidence = maior probabilidade (T = 1); p_chosen = probabilidade (T = 1) do código final.
    void sample_codes(const std::vector<float> & logits, Rng & rng, std::vector<int> & codes, std::vector<float> & confidence,
                      float temperature = 1.f, int top_k = 0, const std::vector<char> * only = nullptr, std::vector<float> * p_chosen = nullptr) const;

    const std::vector<float> & codebook() const { return codebook_; }                  // [8192][64], escala original (entrada do decodificador)
    // cor (RGB 0..1) de um vetor de 64 dimensões no espaço padronizado do codebook (PCA fixo do codebook)
    void code_color(const float * v64, float * rgb) const;

private:
    Backend * be_ = nullptr;
    const Model * m_ = nullptr;
    std::vector<float> codebook_, codebook_std_, mask_emb_, h0_;                       // h0_: h_mlp(0), constante
    std::vector<float> pca_mean_, pca_basis_;                                          // 64 e 3x64
    float pca_lo_[3] = {0, 0, 0}, pca_hi_[3] = {1, 1, 1};
    int depth_ = HEAD_DEPTH;
};

}  // namespace jev
