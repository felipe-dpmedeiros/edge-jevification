#pragma once
// Kernels próprios do motor para a CPU do celular (AArch64 com dotprod e fp16), como operações "custom" do ggml: nada
// aqui mexe no ggml. Trocam os trechos do decodificador que o ggml faz devagar nos Cortex-A78:
//   - a atenção (Q·Kᵀ em int8 com sdot, softmax em f32 por bloco de 64 chaves, P·V em fp16), direto da saída do qkv,
//     sem as cópias de permute/cont/cast;
//   - o GELU exato, vetorizado e já somando o bias da camada anterior;
//   - a normalização de camada em um passe só (média, variância, peso e bias);
//   - a soma do bias com o resíduo em um passe.
// Fora do AArch64, ou com JEV_KERNELS=0 no ambiente, fast_kernels() devolve false e o chamador fica no grafo do ggml.
#include "ggml.h"

namespace jev {

struct AttnScratch;                        // memória de trabalho da atenção, uma fatia por thread
AttnScratch * attn_scratch_new();
void          attn_scratch_free(AttnScratch * s);

bool fast_kernels();

// y = gelu(x + bias), GELU exato (erf, erro < 1e-6), escrito em cima de x. x: [n, L] f32; bias: [n] f32.
ggml_tensor * gelu_erf_bias(ggml_context * ctx, ggml_tensor * x, ggml_tensor * bias);

// y = (x - média) / sqrt(variância + eps) * w + b, por coluna. x: [n, L] f32; w, b: [n] f32.
ggml_tensor * layer_norm_fused(ggml_context * ctx, ggml_tensor * x, ggml_tensor * w, ggml_tensor * b, float eps);

// y = x + bias + res, escrito em cima de x. x, res: [n, L] f32; bias: [n] f32.
ggml_tensor * add_bias_residual(ggml_context * ctx, ggml_tensor * x, ggml_tensor * bias, ggml_tensor * res);

// Atenção multi-cabeça a partir da saída crua da projeção qkv (sem o bias). qkv: [3*W, L] f32, cada coluna
// [q | k | v] com as cabeças em sequência; bias: [3*W] f32. Devolve [W, L]. A escala é 1/sqrt(W / n_head).
ggml_tensor * mhsa_from_qkv(ggml_context * ctx, ggml_tensor * qkv, ggml_tensor * bias, int n_head, AttnScratch * scratch);

}  // namespace jev
