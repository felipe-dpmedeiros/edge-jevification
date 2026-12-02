"""Lê só o cabeçalho de um GGUF local (metadados e lista de tensores), sem tocar nos dados dos tensores.
Uso: python -I tools/jev_gguf_header.py <arquivo.gguf>      (no Windows, caminho C:/..., não /c/...)
Imprime os metadados da arquitetura (sem o vocabulário), os padrões de tensor por bloco com forma e tipo,
e a contagem de parâmetros por tipo. Serve para conferir as contas de FLOPs do spike do Jeveration.
"""
import re
import struct
import sys
from collections import OrderedDict

GGML_TYPES = {0: "F32", 1: "F16", 2: "Q4_0", 3: "Q4_1", 6: "Q5_0", 7: "Q5_1", 8: "Q8_0", 9: "Q8_1", 10: "Q2_K",
              11: "Q3_K", 12: "Q4_K", 13: "Q5_K", 14: "Q6_K", 15: "Q8_K", 20: "IQ4_NL", 23: "IQ4_XS", 30: "BF16"}
FIXED = {0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8}


def main(path):
    f = open(path, "rb")
    u32 = lambda: struct.unpack("<I", f.read(4))[0]
    u64 = lambda: struct.unpack("<Q", f.read(8))[0]
    string = lambda: f.read(u64()).decode("utf-8", "replace")
    assert f.read(4) == b"GGUF", "não é um GGUF"
    version, n_tensors, n_kv = u32(), u64(), u64()
    print(f"GGUF v{version}: {n_tensors} tensores, {n_kv} metadados")

    def value(t):
        if t == 8:
            return string()
        if t == 9:
            et, n = u32(), u64()
            if et == 8:
                for _ in range(n):
                    f.seek(u64(), 1)
                return f"<{n} strings>"
            f.seek(FIXED[et] * n, 1)
            return f"<{n} x tipo {et}>"
        fmt = {0: "<B", 1: "<b", 2: "<H", 3: "<h", 4: "<I", 5: "<i", 6: "<f", 7: "<?", 10: "<Q", 11: "<q", 12: "<d"}[t]
        return struct.unpack(fmt, f.read(FIXED[t]))[0]

    for _ in range(n_kv):
        key, t = string(), u32()
        v = value(t)
        if not key.startswith("tokenizer."):
            print(f"  {key} = {str(v)[:100]}")

    infos = []
    for _ in range(n_tensors):
        name, nd = string(), u32()
        dims = [u64() for _ in range(nd)]
        typ, _off = u32(), u64()
        infos.append((name, dims, GGML_TYPES.get(typ, f"tipo{typ}")))

    pat = OrderedDict()
    by_type, total = {}, 0
    for name, dims, typ in infos:
        n = 1
        for d in dims:
            n *= d
        total += n
        by_type[typ] = by_type.get(typ, 0) + n
        key = (re.sub(r"\.\d+\.", ".N.", name), tuple(dims), typ)
        pat[key] = pat.get(key, 0) + 1
    print("\nTensores por padrão (N = índice do bloco):")
    for (name, dims, typ), c in pat.items():
        print(f"  {c:3d} x {name:34s} {typ:6s} {dims}")
    print(f"\nParâmetros: {total / 1e9:.3f} B no total")
    for typ, n in sorted(by_type.items(), key=lambda kv: -kv[1]):
        print(f"  {typ:6s} {n / 1e9:7.3f} B")
    emb = sum(int(__import__('math').prod(d)) for n, d, t in infos if n.startswith("token_embd"))
    print(f"token_embd: {emb / 1e9:.3f} B (lookup, não entra na conta de FLOPs); corpo = {(total - emb) / 1e9:.3f} B")


if __name__ == "__main__":
    main(sys.argv[1])
