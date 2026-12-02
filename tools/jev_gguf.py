"""Formato dos GGUF do Jeveration no motor nativo (native/lumenjev) e o escritor em Python.

Dois arquivos por instalação:
  jev-heads.gguf  geradora (gen.*), cabeça de imagem (head.*), decodificador TA-TiTok (dec.*), texto do CLIP (clip.*)
  jev-lora.gguf   adaptador LoRA do backbone, no formato do llama.cpp (arch qwen35), já com as cabeças V reordenadas

Nomes e formas seguem o PyTorch do paper; a ordem das dimensões no GGUF é a inversa (o gguf-py inverte sozinho).
Política de tipos: matrizes 2D grandes em F16 ou Q8_0, o resto (vieses, normas, embeddings pequenos, codebook) em F32.
"""
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "native" / "third_party" / "llama.cpp" / "gguf-py"))   # gguf-py do llama.cpp v1.1.0 (submódulo)
import gguf  # noqa: E402

Q = gguf.GGMLQuantizationType


class JevWriter:
    def __init__(self, path, arch="jeveration", dtype="f16"):
        assert dtype in ("f32", "f16", "q8_0")
        self.w = gguf.GGUFWriter(path, arch)
        self.dtype = dtype
        self.n = 0
        self.bytes = 0

    def kv_int(self, key, v): self.w.add_uint32(key, int(v))
    def kv_float(self, key, v): self.w.add_float32(key, float(v))
    def kv_str(self, key, v): self.w.add_string(key, v)
    def kv_strs(self, key, v): self.w.add_array(key, list(v))

    def put(self, name, arr, force=None):
        """grava um tensor. force: 'f32'|'f16'|'q8_0'|'i32'; por padrão decide pela forma"""
        a = np.ascontiguousarray(arr)
        kind = force
        if kind is None:
            if a.dtype.kind in "iu":
                kind = "i32"
            elif a.ndim == 2 and min(a.shape) >= 32 and a.shape[-1] % 32 == 0 and a.size >= 4096:
                kind = self.dtype
            else:
                kind = "f32"
        if kind == "i32":
            self.w.add_tensor(name, a.astype(np.int32))
        elif kind == "f32":
            self.w.add_tensor(name, a.astype(np.float32))
        elif kind == "f16":
            self.w.add_tensor(name, a.astype(np.float16))
        elif kind == "q8_0":
            q = gguf.quants.quantize(a.astype(np.float32), Q.Q8_0)
            self.w.add_tensor(name, q, raw_dtype=Q.Q8_0)
        else:
            raise ValueError(kind)
        self.n += 1

    def close(self):
        self.w.write_header_to_file()
        self.w.write_kv_data_to_file()
        self.w.write_tensors_to_file(progress=False)
        self.w.close()


def reorder_v_idx(n, num_k_heads=16, num_v_per_k=2, head_dim=128):
    """índice de reordenação das cabeças V, de agrupadas por cabeça K (HF) para intercaladas (ggml):
    idem a _reorder_v_heads do convert_hf_to_gguf do llama.cpp. novo[i] = antigo[idx[i]]"""
    idx = np.arange(n).reshape(num_k_heads, num_v_per_k, head_dim)
    return idx.transpose(1, 0, 2).reshape(n)


def write_lora_gguf(path, loras, alpha=256.0, dtype="f16"):
    """loras: {nome HF do módulo (ex. 'lm.layers.3.mlp.up_proj'): (A [r,in], B [out,r])} -> adaptador GGUF (arch qwen35).
    A e B vão em F16 (ou Q8_0 com dtype="q8_0": a linha de A tem 2560/4096/9216 e a de B tem 256, todas múltiplas de 32). O mapeamento de nomes e as reordenações são os do conversor do llama.cpp:
      linear_attn.in_proj_qkv -> attn_qkv  (linhas V reordenadas: permuta as linhas de B)
      linear_attn.in_proj_z   -> attn_gate (linhas reordenadas: permuta as linhas de B)
      linear_attn.out_proj    -> ssm_out   (colunas de entrada reordenadas: permuta as colunas de A)
    """
    import re
    names = {
        "mlp.gate_proj": "ffn_gate", "mlp.up_proj": "ffn_up", "mlp.down_proj": "ffn_down",
        "self_attn.q_proj": "attn_q", "self_attn.k_proj": "attn_k", "self_attn.v_proj": "attn_v", "self_attn.o_proj": "attn_output",
        "linear_attn.in_proj_qkv": "attn_qkv", "linear_attn.in_proj_z": "attn_gate", "linear_attn.out_proj": "ssm_out",
    }
    w = gguf.GGUFWriter(path, "qwen35")
    w.add_type(gguf.GGUFType.ADAPTER)
    w.add_string(gguf.Keys.Adapter.TYPE, "lora")
    w.add_float32(gguf.Keys.Adapter.LORA_ALPHA, float(alpha))
    for mod, (A, B) in loras.items():
        m = re.match(r"lm\.layers\.(\d+)\.(.+)$", mod)
        assert m, mod
        layer, rest = int(m.group(1)), m.group(2)
        dest = f"blk.{layer}.{names[rest]}.weight"
        A = np.asarray(A, dtype=np.float32)
        B = np.asarray(B, dtype=np.float32)
        if rest == "linear_attn.in_proj_qkv":
            q_dim, k_dim = 16 * 128, 16 * 128                    # linhas de Q e K ficam; só as de V são reordenadas
            B = np.concatenate([B[:q_dim + k_dim], B[q_dim + k_dim:][reorder_v_idx(B.shape[0] - q_dim - k_dim)]], axis=0)
        elif rest == "linear_attn.in_proj_z":
            B = B[reorder_v_idx(B.shape[0])]
        elif rest == "linear_attn.out_proj":
            A = A[:, reorder_v_idx(A.shape[1])]
        for suffix, M in ((".lora_a", A), (".lora_b", B)):
            if dtype == "q8_0":
                w.add_tensor(dest + suffix, gguf.quants.quantize(np.ascontiguousarray(M), Q.Q8_0), raw_dtype=Q.Q8_0)
            else:
                w.add_tensor(dest + suffix, np.ascontiguousarray(M.astype(np.float16)))
    w.write_header_to_file()
    w.write_kv_data_to_file()
    w.write_tensors_to_file(progress=False)
    w.close()
