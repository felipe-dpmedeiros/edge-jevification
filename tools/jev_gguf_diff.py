"""Compara dois GGUF tensor a tensor (nomes em comum, byte a byte) e lista o que só existe em um deles.
Uso: python tools/jev_gguf_diff.py <a.gguf> <b.gguf> [--ignore-prefix test.]"""
import sys
import os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from jev_gguf import gguf  # noqa: E402

a, b = sys.argv[1], sys.argv[2]
ign = sys.argv[sys.argv.index("--ignore-prefix") + 1] if "--ignore-prefix" in sys.argv else "\0"
ra, rb = gguf.GGUFReader(a), gguf.GGUFReader(b)
ta = {t.name: t for t in ra.tensors if not t.name.startswith(ign)}
tb = {t.name: t for t in rb.tensors if not t.name.startswith(ign)}
only_a, only_b = sorted(set(ta) - set(tb)), sorted(set(tb) - set(ta))
bad = []
for n in sorted(set(ta) & set(tb)):
    x, y = ta[n], tb[n]
    if x.tensor_type != y.tensor_type or list(x.shape) != list(y.shape) or not np.array_equal(np.asarray(x.data).view(np.uint8), np.asarray(y.data).view(np.uint8)):
        bad.append(n)
print(f"em comum: {len(set(ta) & set(tb))}, diferentes: {len(bad)}, só em A: {len(only_a)}, só em B: {len(only_b)}")
for n in bad[:20]:
    print("  difere:", n, ta[n].tensor_type.name, list(ta[n].shape), "x", tb[n].tensor_type.name, list(tb[n].shape))
for n in only_a[:10]:
    print("  só em A:", n)
for n in only_b[:10]:
    print("  só em B:", n)
sys.exit(1 if bad or only_a or only_b else 0)
