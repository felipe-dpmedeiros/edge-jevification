#include "jev_common.h"

#include <algorithm>
#include <cstring>

namespace jev {

// ------------------------------------------------------------------------------------------------ backend

bool Backend::init(int threads) {
    n_threads = threads;
    cpu = ggml_backend_cpu_init();
    if (!cpu) return false;
    ggml_backend_cpu_set_n_threads(cpu, threads);
    galloc = ggml_gallocr_new(ggml_backend_get_default_buffer_type(cpu));
    return galloc != nullptr;
}

void Backend::set_threads(int n) {
    n_threads = n;
    if (cpu) ggml_backend_cpu_set_n_threads(cpu, n);
}

Backend::~Backend() {
    if (galloc) ggml_gallocr_free(galloc);
    if (cpu) ggml_backend_free(cpu);
}

// ------------------------------------------------------------------------------------------------ pesos

typedef ggml_backend_buffer_type_t * (*get_extra_bufts_t)(ggml_backend_dev_t);

static std::vector<ggml_backend_buffer_type_t> cpu_extra_bufts() {
    std::vector<ggml_backend_buffer_type_t> out;
    ggml_backend_dev_t dev = ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_CPU);
    if (!dev) return out;
    ggml_backend_reg_t reg = ggml_backend_dev_backend_reg(dev);
    auto fn = (get_extra_bufts_t) ggml_backend_reg_get_proc_address(reg, "ggml_backend_dev_get_extra_bufts");
    if (!fn) return out;
    for (ggml_backend_buffer_type_t * p = fn(dev); p && *p; ++p) out.push_back(*p);
    return out;
}

// O buffer de reempacotamento só aceita tensores que ele sabe converter: pergunta ao próprio backend, como o llama.cpp faz.
static bool buft_takes_weight(ggml_backend_buffer_type_t buft, const ggml_tensor * w) {
    if (ggml_n_dims(w) != 2 || !ggml_is_quantized(w->type)) return false;
    ggml_init_params ip = { ggml_tensor_overhead() * 8 + 1024, nullptr, true };
    ggml_context * c = ggml_init(ip);
    ggml_tensor * wc = ggml_new_tensor_2d(c, w->type, w->ne[0], w->ne[1]);
    ggml_tensor * x  = ggml_new_tensor_2d(c, GGML_TYPE_F32, w->ne[0], 128);
    ggml_tensor * op = ggml_mul_mat(c, wc, x);
    ggml_backend_buffer_t buf = ggml_backend_buft_alloc_buffer(buft, 0);
    wc->buffer = buf;
    ggml_backend_dev_t dev = ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_CPU);
    const bool ok = ggml_backend_dev_supports_op(dev, op);
    wc->buffer = nullptr;
    ggml_backend_buffer_free(buf);
    ggml_free(c);
    return ok;
}

bool Model::load(const std::string & path, std::string & err) {
    ggml_context * meta = nullptr;
    gguf_init_params gp = { /*no_alloc*/ true, &meta };
    gguf = gguf_init_from_file(path.c_str(), gp);
    if (!gguf) { err = "não consegui abrir " + path; return false; }

    const auto extra = cpu_extra_bufts();
    ggml_backend_buffer_type_t cpu_buft = ggml_backend_cpu_buffer_type();

    // um contexto por tipo de buffer
    std::map<ggml_backend_buffer_type_t, ggml_context *> by_buft;
    auto ctx_for = [&](ggml_backend_buffer_type_t b) {
        auto it = by_buft.find(b);
        if (it != by_buft.end()) return it->second;
        ggml_init_params ip = { ggml_tensor_overhead() * (size_t) (gguf_get_n_tensors(gguf) + 8), nullptr, true };
        ggml_context * c = ggml_init(ip);
        ctxs.push_back(c);
        return by_buft[b] = c;
    };

    std::vector<std::pair<ggml_tensor *, ggml_tensor *>> todo;   // (do arquivo, do buffer)
    for (ggml_tensor * s = ggml_get_first_tensor(meta); s; s = ggml_get_next_tensor(meta, s)) {
        ggml_backend_buffer_type_t buft = cpu_buft;
        for (auto b : extra) {
            if (buft_takes_weight(b, s)) { buft = b; break; }
        }
        ggml_tensor * d = ggml_dup_tensor(ctx_for(buft), s);
        ggml_set_name(d, s->name);
        t[s->name] = d;
        todo.emplace_back(s, d);
    }
    for (auto & kv : by_buft) {
        ggml_backend_buffer_t buf = ggml_backend_alloc_ctx_tensors_from_buft(kv.second, kv.first);
        if (!buf) { err = "sem memória para os pesos"; ggml_free(meta); return false; }
        ggml_backend_buffer_set_usage(buf, GGML_BACKEND_BUFFER_USAGE_WEIGHTS);
        bufs.push_back(buf);
    }

    FILE * f = fopen(path.c_str(), "rb");
    if (!f) { err = "não consegui reabrir " + path; ggml_free(meta); return false; }
    const size_t data_off = gguf_get_data_offset(gguf);
    std::vector<uint8_t> buf;
    for (auto & p : todo) {
        const int64_t idx = gguf_find_tensor(gguf, p.first->name);
        const size_t off = data_off + gguf_get_tensor_offset(gguf, idx);
        const size_t n = ggml_nbytes(p.first);
        buf.resize(n);
#ifdef _WIN32
        _fseeki64(f, (long long) off, SEEK_SET);
#else
        fseeko(f, (off_t) off, SEEK_SET);
#endif
        if (fread(buf.data(), 1, n, f) != n) { err = std::string("leitura curta em ") + p.first->name; fclose(f); ggml_free(meta); return false; }
        ggml_backend_tensor_set(p.second, buf.data(), 0, n);
    }
    fclose(f);
    ggml_free(meta);
    return true;
}

ggml_tensor * Model::get(const std::string & name) const {
    auto it = t.find(name);
    if (it == t.end()) {
        JEV_LOG("tensor ausente: %s", name.c_str());
        abort();
    }
    return it->second;
}

int64_t Model::kv_int(const char * key, int64_t def) const {
    const int64_t id = gguf_find_key(gguf, key);
    if (id < 0) return def;
    switch (gguf_get_kv_type(gguf, id)) {
        case GGUF_TYPE_UINT32: return gguf_get_val_u32(gguf, id);
        case GGUF_TYPE_INT32:  return gguf_get_val_i32(gguf, id);
        case GGUF_TYPE_UINT64: return (int64_t) gguf_get_val_u64(gguf, id);
        case GGUF_TYPE_INT64:  return gguf_get_val_i64(gguf, id);
        default: return def;
    }
}

float Model::kv_f32(const char * key, float def) const {
    const int64_t id = gguf_find_key(gguf, key);
    return id < 0 ? def : gguf_get_val_f32(gguf, id);
}

std::string Model::kv_str(const char * key) const {
    const int64_t id = gguf_find_key(gguf, key);
    return id < 0 ? "" : gguf_get_val_str(gguf, id);
}

size_t Model::bytes() const {
    size_t n = 0;
    for (auto b : bufs) n += ggml_backend_buffer_get_size(b);
    return n;
}

Model::~Model() {
    for (auto b : bufs) ggml_backend_buffer_free(b);
    for (auto c : ctxs) ggml_free(c);
    if (gguf) gguf_free(gguf);
}

// ------------------------------------------------------------------------------------------------ grafo

Graph::Graph(Backend & b, size_t max_nodes) : be(b) {
    ggml_init_params ip = { ggml_tensor_overhead() * max_nodes + ggml_graph_overhead_custom(max_nodes, false), nullptr, true };
    ctx = ggml_init(ip);
    gf  = ggml_new_graph_custom(ctx, max_nodes, false);
}

Graph::~Graph() { ggml_free(ctx); }

bool Graph::run() {
    if (!ggml_gallocr_alloc_graph(be.galloc, gf)) return false;
    return ggml_backend_graph_compute(be.cpu, gf) == GGML_STATUS_SUCCESS;
}

// ------------------------------------------------------------------------------------------------ blocos

ggml_tensor * layer_norm(ggml_context * ctx, ggml_tensor * x, ggml_tensor * w, ggml_tensor * b, float eps) {
    x = ggml_norm(ctx, x, eps);
    if (w) x = ggml_mul(ctx, x, w);
    if (b) x = ggml_add(ctx, x, b);
    return x;
}

ggml_tensor * linear(ggml_context * ctx, ggml_tensor * w, ggml_tensor * b, ggml_tensor * x) {
    x = ggml_mul_mat(ctx, w, x);
    if (b) x = ggml_add(ctx, x, b);
    return x;
}

ggml_tensor * attention(ggml_context * ctx, ggml_tensor * q, ggml_tensor * k, ggml_tensor * v, ggml_tensor * mask, float scale, bool use_fa) {
    const int64_t d = q->ne[0], nq = q->ne[1], nh = q->ne[2];
    if (use_fa) {
        // flash attention do ggml: K e V em f16, saída [d, n_head, n_q]
        ggml_tensor * kh = ggml_cast(ctx, k, GGML_TYPE_F16);
        ggml_tensor * vh = ggml_cast(ctx, v, GGML_TYPE_F16);
        ggml_tensor * o = ggml_flash_attn_ext(ctx, q, kh, vh, mask, scale, 0.0f, 0.0f);
        return ggml_reshape_2d(ctx, o, d * nh, nq);
    }
    // caminho de referência: softmax(K^T Q * scale + mask) V
    ggml_tensor * kq = ggml_mul_mat(ctx, k, q);                       // [n_kv, n_q, n_head]
    kq = ggml_soft_max_ext(ctx, kq, mask, scale, 0.0f);
    ggml_tensor * vt = ggml_cont(ctx, ggml_permute(ctx, v, 1, 0, 2, 3));  // [n_kv, d, n_head]
    ggml_tensor * o = ggml_mul_mat(ctx, vt, kq);                      // [d, n_q, n_head]
    o = ggml_permute(ctx, o, 0, 2, 1, 3);                             // [d, n_head, n_q]
    return ggml_cont_2d(ctx, o, d * nh, nq);
}

// ------------------------------------------------------------------------------------------------ PNG

static uint32_t crc32_update(uint32_t crc, const uint8_t * p, size_t n) {
    static uint32_t table[256];
    static bool init = false;
    if (!init) {
        for (uint32_t i = 0; i < 256; ++i) {
            uint32_t c = i;
            for (int k = 0; k < 8; ++k) c = (c & 1) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            table[i] = c;
        }
        init = true;
    }
    crc = ~crc;
    for (size_t i = 0; i < n; ++i) crc = table[(crc ^ p[i]) & 0xFF] ^ (crc >> 8);
    return ~crc;
}

static void put32(std::vector<uint8_t> & v, uint32_t x) { for (int i = 3; i >= 0; --i) v.push_back((uint8_t) (x >> (8 * i))); }

static void png_chunk(std::vector<uint8_t> & out, const char * type, const std::vector<uint8_t> & data) {
    put32(out, (uint32_t) data.size());
    std::vector<uint8_t> td(type, type + 4);
    td.insert(td.end(), data.begin(), data.end());
    out.insert(out.end(), td.begin(), td.end());
    put32(out, crc32_update(0, td.data(), td.size()));
}

bool write_png(const std::string & path, const uint8_t * rgb, int w, int h) {
    // dados brutos com filtro 0 por linha
    std::vector<uint8_t> raw;
    raw.reserve((size_t) (w * 3 + 1) * h);
    for (int y = 0; y < h; ++y) {
        raw.push_back(0);
        raw.insert(raw.end(), rgb + (size_t) y * w * 3, rgb + (size_t) (y + 1) * w * 3);
    }
    // zlib com blocos "stored" (sem compressão)
    std::vector<uint8_t> z = { 0x78, 0x01 };
    size_t pos = 0;
    uint32_t a = 1, b = 0;
    for (uint8_t c : raw) { a = (a + c) % 65521; b = (b + a) % 65521; }
    while (pos < raw.size()) {
        const size_t n = std::min<size_t>(65535, raw.size() - pos);
        z.push_back(pos + n >= raw.size() ? 1 : 0);
        z.push_back((uint8_t) (n & 0xFF)); z.push_back((uint8_t) (n >> 8));
        z.push_back((uint8_t) (~n & 0xFF)); z.push_back((uint8_t) ((~n >> 8) & 0xFF));
        z.insert(z.end(), raw.begin() + pos, raw.begin() + pos + n);
        pos += n;
    }
    put32(z, (b << 16) | a);

    std::vector<uint8_t> out = { 0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A };
    std::vector<uint8_t> ihdr;
    put32(ihdr, (uint32_t) w); put32(ihdr, (uint32_t) h);
    ihdr.push_back(8); ihdr.push_back(2); ihdr.push_back(0); ihdr.push_back(0); ihdr.push_back(0);
    png_chunk(out, "IHDR", ihdr);
    png_chunk(out, "IDAT", z);
    png_chunk(out, "IEND", {});
    FILE * f = fopen(path.c_str(), "wb");
    if (!f) return false;
    const bool ok = fwrite(out.data(), 1, out.size(), f) == out.size();
    fclose(f);
    return ok;
}

}  // namespace jev
