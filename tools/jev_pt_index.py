"""Índice de um arquivo torch.save (zip) sem baixar os dados: nomes, formas e tipos dos tensores.
Lê local ou por HTTP Range (só o diretório central do zip e o data.pkl, alguns KB), com um unpickler restrito
(só OrderedDict, _rebuild_tensor_v2 e os tipos de storage; qualquer outra classe é recusada).

Uso: python -I tools/jev_pt_index.py <arquivo.pt | https://...> [--all] [--prefix ema.]
Serve de especificação para o conversor C++ do motor (native/lumenjev) e para conferir o checkpoint do Jeveration.
"""
import collections
import io
import pickle
import re
import sys
import urllib.request
import zipfile

STORAGE_BYTES = {"FloatStorage": 4, "DoubleStorage": 8, "HalfStorage": 2, "BFloat16Storage": 2, "LongStorage": 8,
                 "IntStorage": 4, "ShortStorage": 2, "CharStorage": 1, "ByteStorage": 1, "BoolStorage": 1}
STORAGE_DTYPE = {"FloatStorage": "f32", "DoubleStorage": "f64", "HalfStorage": "f16", "BFloat16Storage": "bf16",
                 "LongStorage": "i64", "IntStorage": "i32", "ShortStorage": "i16", "CharStorage": "i8",
                 "ByteStorage": "u8", "BoolStorage": "bool"}


class RemoteFile(io.RawIOBase):
    """arquivo somente leitura por HTTP Range, com cache de blocos de 1 MiB"""
    BLOCK = 1 << 20

    def __init__(self, url):
        req = urllib.request.Request(url, headers={"Range": "bytes=0-0"})
        with urllib.request.urlopen(req, timeout=60) as r:
            self.url = r.geturl()                       # URL final, depois do redirecionamento para o CDN
            self.size = int(r.headers["Content-Range"].split("/")[1])
        self.pos, self.cache, self.requests = 0, {}, 0

    def seekable(self): return True
    def readable(self): return True
    def tell(self): return self.pos

    def seek(self, off, whence=0):
        self.pos = off if whence == 0 else self.pos + off if whence == 1 else self.size + off
        return self.pos

    def _block(self, i):
        if i not in self.cache:
            a = i * self.BLOCK
            b = min(a + self.BLOCK, self.size) - 1
            req = urllib.request.Request(self.url, headers={"Range": f"bytes={a}-{b}"})
            with urllib.request.urlopen(req, timeout=120) as r:
                self.cache[i] = r.read()
            self.requests += 1
        return self.cache[i]

    def read(self, n=-1):
        if n < 0 or self.pos + n > self.size:
            n = self.size - self.pos
        out, end = [], self.pos + n
        while self.pos < end:
            i, o = divmod(self.pos, self.BLOCK)
            blk = self._block(i)
            take = blk[o:o + (end - self.pos)]
            out.append(take)
            self.pos += len(take)
        return b"".join(out)

    def readinto(self, b):
        d = self.read(len(b))
        b[:len(d)] = d
        return len(d)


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
        if module == "torch" and name in STORAGE_BYTES:
            return name
        raise pickle.UnpicklingError(f"classe recusada: {module}.{name}")

    def persistent_load(self, pid):
        kind, storage_type, key, _location, numel = pid
        assert kind == "storage", kind
        return (key, storage_type, numel)


def flatten(obj, prefix=""):
    if isinstance(obj, Desc):
        yield prefix, obj
    elif isinstance(obj, dict):
        for k, v in obj.items():
            yield from flatten(v, f"{prefix}{k}." if isinstance(v, (dict, collections.OrderedDict)) else f"{prefix}{k}")
    else:
        yield prefix, obj


def main():
    src = sys.argv[1]
    show_all = "--all" in sys.argv
    pref = sys.argv[sys.argv.index("--prefix") + 1] if "--prefix" in sys.argv else ""
    f = RemoteFile(src) if src.startswith("http") else open(src, "rb")
    zf = zipfile.ZipFile(f)
    pkl = next(n for n in zf.namelist() if n.endswith("/data.pkl"))
    root = pkl[: -len("data.pkl")]
    obj = Restricted(io.BytesIO(zf.read(pkl))).load()
    print(f"{src}: {len(zf.namelist())} entradas no zip, raiz '{root}'" + (f", {f.requests} requisições HTTP" if isinstance(f, RemoteFile) else ""))
    print("chaves de topo:", list(obj.keys()) if isinstance(obj, dict) else type(obj))
    total, nbytes, groups = 0, 0, collections.OrderedDict()
    rows = []
    for name, d in flatten(obj):
        if not isinstance(d, Desc):
            print(f"  {name}: {d!r}"[:160])
            continue
        n = 1
        for s in d.size:
            n *= s
        total += n
        nbytes += n * STORAGE_BYTES[d.storage]
        info = zf.getinfo(f"{root}data/{d.key}")
        rows.append((name, d, info))
        pat = re.sub(r"\.\d+\.", ".N.", name)
        g = groups.setdefault((pat, d.size, STORAGE_DTYPE[d.storage]), [0, 0])
        g[0] += 1
    print(f"{len(rows)} tensores, {total / 1e9:.3f} B de parâmetros, {nbytes / 1e9:.3f} GB")
    for (pat, size, dt), (c, _) in groups.items():
        if pref and not pat.startswith(pref):
            continue
        print(f"  {c:4d} x {pat:60s} {dt:5s} {list(size)}")
    if show_all:
        print("deslocamento absoluto de cada storage no arquivo (para o conversor):")
        for name, d, info in rows:
            if pref and not name.startswith(pref):
                continue
            # o dado vem logo depois do cabeçalho local do zip (30 bytes + nome + extra)
            f.seek(info.header_offset + 26)
            nlen, elen = int.from_bytes(f.read(2), "little"), int.from_bytes(f.read(2), "little")
            start = info.header_offset + 30 + nlen + elen
            print(f"  {name}  {STORAGE_DTYPE[d.storage]} {list(d.size)} stride={list(d.stride)} off={d.offset} dados@{start} bytes={info.file_size} compress={info.compress_type}")


if __name__ == "__main__":
    main()
