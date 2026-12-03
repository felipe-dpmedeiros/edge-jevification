"""Converte os pesos oficiais do Jeveration para os dois GGUF do motor nativo, lendo local ou por HTTP Range (em fluxo, sem
gravar os arquivos originais em disco).

  jev-heads.gguf  gen.* + head.* (de jeveration.pt), dec.* (de decoder512.pt), clip.* (texto do CLIP), codebook (TA-TiTok)
  jev-lora.gguf   LoRA rank 256 do backbone Qwen3.5-4B, formato de adaptador do llama.cpp, cabeças V reordenadas
  jev-source.gguf ramo da imagem de origem do decodificador (edição), com --source-pt
  jev-dense.gguf  cabeças densas (profundidade, normais, segmentação) e as 432 consultas espaciais, com --dense-pt

Uso:
  python tools/jev_convert.py --pt <jeveration.pt> --decoder-pt <decoder512.pt> --codebook <tatitok model.safetensors>
         --clip <open_clip_model.safetensors> --out-dir <pasta> [--dtype q8_0] [--lora-dtype f16|q8_0]
Cada entrada pode ser um caminho local ou uma URL https. Python sem -I: o script é nosso e importa jev_gguf.py ao lado.
Os formatos lidos (torch.save em zip, safetensors) são interpretados por leitores restritos, sem executar pickle arbitrário.
"""
import argparse
import collections
import concurrent.futures
import http.client
import io
import json
import os
import pickle
import re
import struct
import sys
import threading
import time
import urllib.parse
import urllib.request
import zipfile

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from jev_gguf import JevWriter, gguf, write_lora_gguf  # noqa: E402

STORAGE_NP = {"FloatStorage": np.float32, "HalfStorage": np.float16, "DoubleStorage": np.float64, "LongStorage": np.int64, "IntStorage": np.int32}


class RemoteFile(io.RawIOBase):
    """HTTP Range com conexões persistentes (keep-alive), blocos de 16 MiB e leitura antecipada em paralelo.
    Uma conexão nova por bloco de 4 MiB custava ~0,5 s de TCP+TLS e deixava o fluxo em ~4 MB/s."""
    BLOCK = 16 << 20
    WORKERS = 6
    AHEAD = 6
    KEEP = 10

    def __init__(self, url):
        self.orig = url
        self.lock = threading.Lock()
        self._resolve()
        self.pos = 0
        self.cache = collections.OrderedDict()
        self.futures = {}
        self.pool = concurrent.futures.ThreadPoolExecutor(self.WORKERS)
        self.local = threading.local()

    def _resolve(self):
        """a URL final do CDN do Hugging Face é assinada e expira: resolve de novo quando falhar"""
        req = urllib.request.Request(self.orig, headers={"Range": "bytes=0-0"})
        with urllib.request.urlopen(req, timeout=60) as r:
            url = r.geturl()
            size = int(r.headers["Content-Range"].split("/")[1])
        parts = urllib.parse.urlsplit(url)
        with self.lock:
            self.url, self.size = url, size
            self.host = parts.netloc
            self.path = parts.path + ("?" + parts.query if parts.query else "")

    def seekable(self): return True
    def readable(self): return True
    def tell(self): return self.pos

    def seek(self, off, whence=0):
        self.pos = off if whence == 0 else self.pos + off if whence == 1 else self.size + off
        return self.pos

    def _fetch(self, i):
        a = i * self.BLOCK
        b = min(a + self.BLOCK, self.size) - 1
        conn = getattr(self.local, "conn", None)
        err = None
        for attempt in range(8):
            try:
                if conn is None:
                    conn = http.client.HTTPSConnection(self.host, timeout=120)
                    self.local.conn = conn
                conn.request("GET", self.path, headers={"Range": f"bytes={a}-{b}"})
                r = conn.getresponse()
                data = r.read()
                if r.status not in (200, 206) or len(data) != b - a + 1:
                    raise IOError(f"HTTP {r.status}, {len(data)} de {b - a + 1} bytes")
                return data
            except Exception as e:  # rede instável ou URL expirada: reconecta e resolve de novo
                err = e
                try:
                    conn.close()
                except Exception:
                    pass
                conn = None
                self.local.conn = None
                print(f"  (repetindo bloco {i}: {e})", file=sys.stderr, flush=True)
                if attempt >= 1:
                    try:
                        self._resolve()
                    except Exception:
                        pass
                time.sleep(min(2 ** attempt, 10))
        raise IOError(f"bloco {i} falhou: {err}")

    def _block(self, i):
        nblocks = (self.size + self.BLOCK - 1) // self.BLOCK
        with self.lock:
            if i in self.cache:
                self.cache.move_to_end(i)
                return self.cache[i]
            for k in range(i, min(i + self.AHEAD + 1, nblocks)):
                if k not in self.cache and k not in self.futures:
                    self.futures[k] = self.pool.submit(self._fetch, k)
            fut = self.futures[i]
        data = fut.result()
        with self.lock:
            self.cache[i] = data
            self.futures.pop(i, None)
            while len(self.cache) > self.KEEP:
                self.cache.popitem(last=False)
        return data

    def read(self, n=-1):
        if n < 0 or self.pos + n > self.size:
            n = self.size - self.pos
        out, end = [], self.pos + n
        while self.pos < end:
            i, o = divmod(self.pos, self.BLOCK)
            take = self._block(i)[o:o + (end - self.pos)]
            out.append(take)
            self.pos += len(take)
        return b"".join(out)

    def readinto(self, b):
        d = self.read(len(b))
        b[:len(d)] = d
        return len(d)


def open_any(src):
    return RemoteFile(src) if src.startswith("http") else open(src, "rb")


class Desc:
    def __init__(self, key, storage, numel, offset, size, stride):
        self.key, self.storage, self.numel, self.offset, self.size, self.stride = key, storage, numel, offset, tuple(size), tuple(stride)


class Restricted(pickle.Unpickler):
    def find_class(self, module, name):
        if (module, name) == ("collections", "OrderedDict"):
            return collections.OrderedDict
        if (module, name) == ("torch._utils", "_rebuild_tensor_v2"):
            return lambda st, off, size, stride, *rest: Desc(st[0], st[1], st[2], off, size, stride)
        if (module, name) == ("torch._utils", "_rebuild_parameter"):
            return lambda data, *rest: data
        if module == "torch" and name in STORAGE_NP:
            return name
        raise pickle.UnpicklingError(f"classe recusada: {module}.{name}")

    def persistent_load(self, pid):
        kind, storage_type, key, _loc, numel = pid
        assert kind == "storage", kind
        return (key, storage_type, numel)


class TorchZip:
    """torch.save em zip: índice por data.pkl e leitura dos tensores por storage"""

    def __init__(self, src):
        self.f = open_any(src)
        self.zf = zipfile.ZipFile(self.f)
        pkl = next(n for n in self.zf.namelist() if n.endswith("/data.pkl"))
        self.root = pkl[:-len("data.pkl")]
        self.obj = Restricted(io.BytesIO(self.zf.read(pkl))).load()

    def state(self, top):
        return self.obj[top]

    def tensor(self, d):
        assert isinstance(d, Desc)
        n = 1
        for s in d.size:
            n *= s
        want = tuple(int(np.prod(d.size[i + 1:])) for i in range(len(d.size)))
        assert d.stride == want or n == 1, f"tensor não contíguo: {d.size} {d.stride}"
        dt = np.dtype(STORAGE_NP[d.storage])
        raw = self.zf.read(f"{self.root}data/{d.key}")
        arr = np.frombuffer(raw, dtype=dt, count=n, offset=d.offset * dt.itemsize)
        return arr.reshape(d.size).astype(np.float32)


class SafeTensors:
    """leitor de safetensors por faixa: só o cabeçalho JSON e os tensores pedidos"""

    def __init__(self, src):
        self.f = open_any(src)
        n = struct.unpack("<Q", self.f.read(8))[0]
        self.header = json.loads(self.f.read(n))
        self.base = 8 + n

    def get(self, name):
        m = self.header[name]
        a, b = m["data_offsets"]
        self.f.seek(self.base + a)
        raw = self.f.read(b - a)
        dt = {"F32": np.float32, "F16": np.float16, "BF16": None}[m["dtype"]]
        assert dt is not None, "BF16 não suportado"
        return np.frombuffer(raw, dtype=dt).reshape(m["shape"]).astype(np.float32)


def convert_source(src, out_dir, say):
    """jev-source.gguf: só o ramo do source_decoder512.pt que lê a imagem de origem (cond_*, 45 tensores, 31 MB em f32).
    O resto do source_decoder512.pt é igual ao decoder512.pt (conferido tensor a tensor em 2/12/2026), então a edição não
    precisa baixar o arquivo inteiro (1,25 GB): só o fim dele, por faixa."""
    sz = TorchZip(src)
    ss = sz.state("ema_plain")
    cond = [n for n in ss if n.startswith("cond_")]
    w = JevWriter(os.path.join(out_dir, "jev-source.gguf"), dtype="f16")
    n_gates = 1 + max(int(m.group(1)) for n in cond for m in [re.match(r"^cond_gates\.(\d+)\.", n)] if m)
    w.kv_int("jev.src.gates", n_gates)
    w.kv_int("jev.src.gate_every", 4)
    for n in cond:
        arr = sz.tensor(ss[n])
        # convoluções e vetores pequenos em f32; as projeções 1024x1024 das comportas em f16
        w.put("src." + n[len("cond_"):], arr, "f16" if n.endswith("proj.weight") else "f32")
    w.close()
    out = os.path.join(out_dir, "jev-source.gguf")
    say(f"{out}: {len(cond)} tensores, {os.path.getsize(out) / 1e6:.1f} MB ({n_gates} comportas)")


NYU13 = ("bed", "books", "ceiling", "chair", "floor", "furniture", "objects", "picture", "sofa", "table", "tv", "wall", "window")
DENSE_TASKS = (("seg", len(NYU13)), ("depth", 1), ("normal", 3))


def convert_dense(src, out_dir, say):
    """jev-dense.gguf: as três cabeças densas do jeveration.pt (segmentação NYU13, profundidade em log-metros, normais), as 432
    consultas espaciais (grade 18x24) e a projeção dos tokens visuais nelas, ~20 M de parâmetros. O conversor principal não as
    levava. Por faixa, só a região delas é lida (~80 MB dos 4 GB): dense_queries no começo do arquivo e o resto contíguo no fim."""
    RemoteFile.AHEAD = 1
    ck = TorchZip(src)
    ema = ck.state("ema")

    def T(n):
        return ck.tensor(ema[n])

    queries = T("dense_queries")
    gh, gw, sub, cell = 18, 24, 8, 32
    assert queries.shape == (gh * gw, 2560), queries.shape
    out = os.path.join(out_dir, "jev-dense.gguf")
    w = JevWriter(out, dtype="f16")
    w.kv_int("jev.dense.grid_h", gh)
    w.kv_int("jev.dense.grid_w", gw)
    w.kv_int("jev.dense.sub", sub)
    w.kv_int("jev.dense.input_h", gh * cell)
    w.kv_int("jev.dense.input_w", gw * cell)
    w.kv_strs("jev.dense.seg_classes", NYU13)
    w.put("dense.queries", queries, "f32")
    w.put("dense.q_vis.weight", T("dense_q_vis.weight"))
    w.put("dense.q_vis.bias", T("dense_q_vis.bias"))
    for task, ch in DENSE_TASKS:
        w0, w2 = T(f"dense_heads.{task}.0.weight"), T(f"dense_heads.{task}.2.weight")
        assert w2.shape == (4 * sub * sub * ch, w0.shape[0]), (task, w2.shape)
        w.put(f"dense.{task}.0.weight", w0)
        w.put(f"dense.{task}.0.bias", T(f"dense_heads.{task}.0.bias"))
        w.put(f"dense.{task}.2.weight", w2)
        w.put(f"dense.{task}.2.bias", T(f"dense_heads.{task}.2.bias"))
    w.close()
    say(f"{out}: {w.n} tensores, {os.path.getsize(out) / 1e6:.1f} MB (grade {gh}x{gw}, janelas {2 * sub}x{2 * sub})")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dense-pt", help="jeveration.pt: grava jev-dense.gguf (profundidade, normais, segmentação); sozinho, converte só isso")
    ap.add_argument("--pt")
    ap.add_argument("--decoder-pt")
    ap.add_argument("--codebook")
    ap.add_argument("--clip")
    ap.add_argument("--source-pt", help="source_decoder512.pt: grava jev-source.gguf (edição); sozinho, converte só isso")
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--dtype", default="q8_0", choices=["f32", "f16", "q8_0"])
    ap.add_argument("--lora-dtype", default="f16", choices=["f16", "q8_0"])
    ap.add_argument("--skip-lora", action="store_true")
    a = ap.parse_args()
    os.makedirs(a.out_dir, exist_ok=True)
    t0 = time.time()

    def say(msg):
        print(f"[{time.time() - t0:6.0f} s] {msg}", flush=True)

    if a.dense_pt:
        convert_dense(a.dense_pt, a.out_dir, say)
    if a.source_pt:
        convert_source(a.source_pt, a.out_dir, say)
    if (a.dense_pt or a.source_pt) and not a.pt:
        return
    if not (a.pt and a.decoder_pt and a.codebook and a.clip):
        ap.error("--pt, --decoder-pt, --codebook e --clip são obrigatórios (ou só --source-pt e/ou --dense-pt)")

    ck = TorchZip(a.pt)
    ema = ck.state("ema")
    names = list(ema.keys())
    say(f"{a.pt}: {len(names)} tensores em ema")

    # ---- LoRA ----
    if not a.skip_lora:
        mods = collections.OrderedDict()
        for n in names:
            m = re.match(r"^(lm\.layers\.\d+\.[a-z_]+\.[a-z_]+)\.lora_([AB])$", n)
            if m:
                mods.setdefault(m.group(1), {})[m.group(2)] = n
        loras = {}
        for k, (mod, ab) in enumerate(mods.items()):
            loras[mod] = (ck.tensor(ema[ab["A"]]), ck.tensor(ema[ab["B"]]))
            if k % 40 == 0:
                say(f"LoRA: lidos {k}/{len(mods)} módulos")
        out = os.path.join(a.out_dir, "jev-lora.gguf")
        write_lora_gguf(out, loras, alpha=256.0, dtype=a.lora_dtype)
        say(f"{out}: {len(loras)} módulos, {os.path.getsize(out) / 1e6:.0f} MB")
        del loras

    # ---- cabeças, gerador, decodificador, CLIP ----
    w = JevWriter(os.path.join(a.out_dir, "jev-heads.gguf"), dtype=a.dtype)
    depth = 1 + max(int(m.group(1)) for n in names for m in [re.match(r"^head\.blocks\.(\d+)\.", n)] if m)
    w.kv_int("jev.head.depth", depth)

    def f32_policy(name):
        return "f32" if any(s in name for s in ("pos", "class_embedding", "mask_token", "conv_out")) else ("f16" if "token_embedding" in name else None)

    def put(name, arr, force="auto"):
        w.put(name, arr, f32_policy(name) if force == "auto" else force)

    def T(n):
        return ck.tensor(ema[n])

    put("gen.z_in.weight", T("z_in.weight")); put("gen.z_in.bias", T("z_in.bias"))
    put("gen.z_pos", T("z_pos"), "f32"); put("gen.mask_emb", T("mask_emb"))
    put("gen.lat_mean", ck.tensor(ck.state("lat_mean"))); put("gen.lat_std", ck.tensor(ck.state("lat_std")))
    for src, dst in (("t_mlp", "gen.t_mlp"), ("h_mlp", "gen.h_mlp"), ("cond", "gen.cond")):
        for k in (0, 2):
            put(f"{dst}.{k}.weight", T(f"{src}.net.{k}.weight")); put(f"{dst}.{k}.bias", T(f"{src}.net.{k}.bias"))
    for n in ("code_head", "code_wide"):
        put(f"gen.{n}.weight", T(f"{n}.weight")); put(f"gen.{n}.bias", T(f"{n}.bias"))
    for n in names:
        if n.startswith("head."):
            put(n, T(n))

    say("cabeça e gerador lidos; lendo o decodificador")
    dc = TorchZip(a.decoder_pt)
    ds = dc.state("ema_plain")
    dec_layers = 1 + max(int(m.group(1)) for n in ds for m in [re.match(r"^transformer\.(\d+)\.", n)] if m)
    w.kv_int("jev.dec.layers", dec_layers)
    for n in ds:
        arr = dc.tensor(ds[n])
        k = n.replace("transformer.", "blocks.").replace("latent_token_positional_embedding", "latent_pos")
        k = k.replace("text_guidance_positional_embedding", "text_pos").replace("text_guidance_proj", "text_proj").replace("ffn.0.", "ffn.")
        if "ffn.weight" in k:
            arr = arr.reshape(arr.shape[0], arr.shape[1])
        if k.endswith("mask_token"):
            arr = arr.reshape(-1)
        put("dec." + k, arr)

    cb = SafeTensors(a.codebook).get("quantize.embedding.weight")
    assert cb.shape == (8192, 64), cb.shape
    put("gen.codebook", cb, "f32")

    say("decodificador e codebook lidos; lendo o texto do CLIP")
    cl = SafeTensors(a.clip)
    clip_layers = 1 + max(int(m.group(1)) for n in cl.header for m in [re.match(r"^transformer\.resblocks\.(\d+)\.", n)] if m)
    w.kv_int("jev.clip.layers", clip_layers)
    for n in cl.header:
        if n.split(".")[0] in ("token_embedding", "positional_embedding", "transformer", "ln_final"):
            put("clip." + n.replace("transformer.resblocks.", "blocks."), cl.get(n))
    w.close()
    say(f"{os.path.join(a.out_dir, 'jev-heads.gguf')}: {w.n} tensores, {os.path.getsize(os.path.join(a.out_dir, 'jev-heads.gguf')) / 1e6:.0f} MB "
          f"(cabeça {depth} blocos, decodificador {dec_layers} camadas, CLIP {clip_layers} camadas)")


if __name__ == "__main__":
    main()
