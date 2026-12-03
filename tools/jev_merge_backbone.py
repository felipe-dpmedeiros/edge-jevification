"""Funde o LoRA do Jeveration no backbone Qwen3.5-4B: W' = W + (alpha / rank) * B @ A, tensor a tensor, em fluxo.

Ferramenta de um experimento, e o app NÃO usa o arquivo fundido. A ideia era o motor deixar de pagar as 400
multiplicações extras por passada (1,2 s no celular de teste) e de carregar o jev-lora.gguf (518 MB). O resultado medido
foi ruim: o delta do LoRA tem de 3 a 4 vezes a norma do peso base, e a quantização em 4 bits do modelo fundido o estraga
(os códigos batem com a referência em 59% das posições, contra 90% com a base em Q4_K_M e o LoRA em Q8_0 aplicado na
hora, que é o que o app faz). O script fica para quem quiser repetir a medida.

A saída tem o mesmo cabeçalho do GGUF de origem; os tensores fundidos saem em F16 (o BF16 só guarda 8 bits de mantissa e
arredondaria o delta do LoRA). Depois, quantize com o llama-quantize.

Uso:
  python tools/jev_merge_backbone.py --base <Qwen3.5-4B-BF16.gguf | URL https> --lora jev-lora.gguf --out fundido-f16.gguf

A origem pode ser uma URL do Hugging Face: o arquivo é lido por HTTP Range e nada além da saída vai para o disco.
Python sem -I: o script é nosso e importa jev_convert.py e jev_gguf.py ao lado.
"""
import argparse
import io
import os
import struct
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from jev_convert import open_any  # noqa: E402
from jev_gguf import gguf  # noqa: E402

F32, F16, BF16 = 0, 1, 30
ELEM_BYTES = {0: 4, 1: 2, 24: 1, 25: 2, 26: 4, 27: 8, 28: 8, 30: 2}   # tipos sem blocos: F32 F16 I8 I16 I32 I64 F64 BF16
KV_FIXED = {0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8}
CHUNK = 64 << 20


def read_header(f):
    """Devolve (tensores, alinhamento, fim_do_cabeçalho). Cada tensor: nome, dims (ordem do ggml), tipo, offset, pos_tipo."""
    r = io.BufferedReader(f, buffer_size=4 << 20)
    u32 = lambda: struct.unpack("<I", r.read(4))[0]
    u64 = lambda: struct.unpack("<Q", r.read(8))[0]
    string = lambda: r.read(u64()).decode("utf-8")
    assert r.read(4) == b"GGUF", "a origem não é um GGUF"
    version, n_tensors, n_kv = u32(), u64(), u64()
    assert version == 3, f"GGUF v{version} não suportado"
    alignment = 32

    def skip_value(t):
        if t == 8:
            r.seek(u64(), 1)
        elif t == 9:
            et, n = u32(), u64()
            if et == 8:
                for _ in range(n):
                    r.seek(u64(), 1)
            else:
                r.seek(KV_FIXED[et] * n, 1)
        else:
            r.seek(KV_FIXED[t], 1)

    for _ in range(n_kv):
        key, t = string(), u32()
        if key == "general.alignment" and t == 4:
            alignment = u32()
        else:
            skip_value(t)
    tensors = []
    for _ in range(n_tensors):
        name = string()
        dims = [u64() for _ in range(u32())]
        pos_type = r.tell()
        tensors.append({"name": name, "dims": dims, "type": u32(), "offset": u64(), "pos_type": pos_type})
    end = r.tell()
    r.detach()   # sem isto o leitor fecharia a origem ao sair de escopo
    return tensors, alignment, end


def load_lora(path):
    """nome do tensor da base -> (A [rank, entrada], B [saída, rank]) em float32, e a escala alpha / rank"""
    reader = gguf.GGUFReader(path)
    alpha = float(reader.fields["adapter.lora.alpha"].parts[-1][0])
    parts = {}
    for t in reader.tensors:
        base, _, kind = t.name.rpartition(".")
        assert kind in ("lora_a", "lora_b"), t.name
        parts.setdefault(base, {})[kind] = t
    out, rank = {}, None
    for base, ab in parts.items():
        a = gguf.quants.dequantize(ab["lora_a"].data, ab["lora_a"].tensor_type).astype(np.float32)
        b = gguf.quants.dequantize(ab["lora_b"].data, ab["lora_b"].tensor_type).astype(np.float32)
        assert a.shape[0] == b.shape[1], (base, a.shape, b.shape)
        rank = a.shape[0] if rank is None else rank
        assert a.shape[0] == rank
        out[base] = (a, b)
    return out, alpha / rank


def copy_bytes(src, dst, n):
    while n > 0:
        buf = src.read(min(n, CHUNK))
        if not buf:
            raise IOError("a origem acabou antes da hora")
        dst.write(buf)
        n -= len(buf)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--base", required=True, help="GGUF do Qwen3.5-4B em BF16, F16 ou F32 (caminho ou URL https)")
    ap.add_argument("--lora", required=True, help="jev-lora.gguf")
    ap.add_argument("--out", required=True)
    ap.add_argument("--dry-run", action="store_true", help="só lê o cabeçalho e mostra o que seria feito")
    ap.add_argument("--subtract", action="store_true", help="tira o LoRA de um backbone já fundido (devolve a base, para testes)")
    args = ap.parse_args()

    lora, scale = load_lora(args.lora)
    if args.subtract:
        scale = -scale
    print(f"LoRA: {len(lora)} matrizes, escala {scale:g}", flush=True)

    src = open_any(args.base)
    tensors, alignment, header_end = read_header(src)
    data_start = (header_end + alignment - 1) // alignment * alignment
    by_offset = sorted(tensors, key=lambda t: t["offset"])
    missing = set(lora) - {t["name"] for t in tensors}
    assert not missing, f"o LoRA tem alvos que a base não tem: {sorted(missing)[:4]}"

    if args.dry_run:
        kinds = {}
        for t in tensors:
            k = (t["type"], t["name"] in lora)
            kinds[k] = kinds.get(k, 0) + 1
        for (ty, merged), n in sorted(kinds.items()):
            print(f"  tipo {ty:2d} {'fundir' if merged else 'copiar'}: {n} tensores")
        last = by_offset[-1]
        print(f"  dados a partir de {data_start}, último tensor termina em "
              f"{data_start + last['offset'] + int(np.prod(last['dims'])) * ELEM_BYTES.get(last['type'], 0)}, origem com {getattr(src, 'size', '?')} bytes")
        return

    tmp = args.out + ".part"
    t0 = time.time()
    done_bytes = 0
    stats = {}
    with open(tmp, "wb") as dst:
        src.seek(0)
        header = bytearray(src.read(data_start))
        for t in tensors:
            if t["name"] in lora:
                assert t["type"] in (F32, F16, BF16), f"{t['name']}: a base precisa estar em F32, F16 ou BF16 (tipo {t['type']})"
                if t["type"] == BF16:
                    struct.pack_into("<I", header, t["pos_type"], F16)
        dst.write(header)
        pos = data_start
        for i, t in enumerate(by_offset):
            start = data_start + t["offset"]
            assert start >= pos, f"tensores sobrepostos em {t['name']}"
            copy_bytes(src, dst, start - pos)                 # enchimento do alinhamento
            n_elem = int(np.prod(t["dims"])) if t["dims"] else 1
            assert t["type"] in ELEM_BYTES, f"{t['name']}: tipo {t['type']} com blocos, a base precisa ser a de precisão cheia"
            n_bytes = n_elem * ELEM_BYTES[t["type"]]
            if t["name"] in lora:
                a, b = lora[t["name"]]
                shape = tuple(reversed(t["dims"]))            # (saída, entrada)
                assert shape == (b.shape[0], a.shape[1]), (t["name"], shape, a.shape, b.shape)
                raw = src.read(n_bytes)
                if t["type"] == BF16:
                    w = (np.frombuffer(raw, dtype="<u2").astype(np.uint32) << 16).view(np.float32).reshape(shape).copy()
                elif t["type"] == F16:
                    w = np.frombuffer(raw, dtype="<f2").astype(np.float32).reshape(shape)
                else:
                    w = np.frombuffer(raw, dtype="<f4").reshape(shape).copy()
                delta = (b @ a) * np.float32(scale)
                kind = t["name"].split(".", 2)[2]
                s = stats.setdefault(kind, [0.0, 0.0, 0])
                s[0] += float(np.linalg.norm(delta)); s[1] += float(np.linalg.norm(w)); s[2] += 1
                w += delta
                if t["type"] == F32:
                    dst.write(w.astype("<f4").tobytes())
                else:
                    h = w.astype("<f2")
                    assert np.isfinite(h).all(), f"{t['name']}: valor fora da faixa do F16"
                    dst.write(h.tobytes())
            else:
                copy_bytes(src, dst, n_bytes)
            pos = start + n_bytes
            done_bytes = pos
            if i % 40 == 0 or i == len(by_offset) - 1:
                dt = time.time() - t0
                print(f"  {i + 1}/{len(by_offset)} tensores, {done_bytes / 1e9:.2f} GB, {done_bytes / 1e6 / max(dt, 1e-3):.0f} MB/s", flush=True)
        size = getattr(src, "size", None) or os.path.getsize(args.base)
        copy_bytes(src, dst, size - pos)
    os.replace(tmp, args.out)
    print(f"gravado {args.out} ({os.path.getsize(args.out)} bytes) em {time.time() - t0:.0f} s")
    print("tamanho do delta do LoRA em relação ao peso (norma de Frobenius, média por tipo de tensor):")
    for kind, (dn, wn, n) in sorted(stats.items()):
        print(f"  {kind:22s} x{n:<3d} {100 * dn / wn:5.1f}%")


if __name__ == "__main__":
    main()
