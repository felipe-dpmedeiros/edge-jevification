"""LoRA aleatório com as formas REAIS do Jeveration (32 camadas, rank 256), só para medir o custo do LoRA no aparelho.
Uso: python tools/jev_make_lora_random.py <saida.gguf> [--dtype f16|q8_0]"""
import os
import sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from jev_gguf import write_lora_gguf  # noqa: E402

out = sys.argv[1]
dtype = sys.argv[sys.argv.index("--dtype") + 1] if "--dtype" in sys.argv else "f16"
rng = np.random.default_rng(5)
r, loras = 256, {}
def mk(L, mod, i, o):
    loras[f"lm.layers.{L}.{mod}"] = (0.02 * rng.standard_normal((r, i), dtype=np.float32), 0.02 * rng.standard_normal((o, r), dtype=np.float32))
for L in range(32):
    if L % 4 != 3:
        mk(L, "linear_attn.in_proj_qkv", 2560, 8192); mk(L, "linear_attn.in_proj_z", 2560, 4096); mk(L, "linear_attn.out_proj", 4096, 2560)
    else:
        mk(L, "self_attn.q_proj", 2560, 8192); mk(L, "self_attn.k_proj", 2560, 1024); mk(L, "self_attn.v_proj", 2560, 1024); mk(L, "self_attn.o_proj", 4096, 2560)
    mk(L, "mlp.gate_proj", 2560, 9216); mk(L, "mlp.up_proj", 2560, 9216); mk(L, "mlp.down_proj", 9216, 2560)
write_lora_gguf(out, loras, 256.0, dtype)
print(out, f"{os.path.getsize(out) / 1e6:.0f} MB", dtype)
