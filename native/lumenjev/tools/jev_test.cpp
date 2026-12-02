// jev_test: paridade do CLIP, da cabeça e do decodificador contra o PyTorch do paper, com pesos aleatórios.
// O GGUF de teste vem de tools/jev_ref_export.py (pesos + entradas + saídas de referência).
// Uso: jev_test <test.gguf> [-t N] [--fa]
#include "jev_clip.h"
#include "jev_decoder.h"
#include "jev_head.h"

#include <chrono>
#include <cstring>

using namespace jev;

static std::vector<float> read_f32(const Model & m, const char * name) {
    ggml_tensor * t = m.get(name);
    std::vector<float> v((size_t) ggml_nelements(t));
    if (t->type == GGML_TYPE_F32) ggml_backend_tensor_get(t, v.data(), 0, v.size() * sizeof(float));
    else if (t->type == GGML_TYPE_F16) {
        std::vector<ggml_fp16_t> h(v.size());
        ggml_backend_tensor_get(t, h.data(), 0, h.size() * sizeof(ggml_fp16_t));
        ggml_fp16_to_fp32_row(h.data(), v.data(), (int64_t) v.size());
    } else { JEV_LOG("tipo inesperado em %s", name); abort(); }
    return v;
}

static std::vector<int32_t> read_i32(const Model & m, const char * name) {
    ggml_tensor * t = m.get(name);
    std::vector<int32_t> v((size_t) ggml_nelements(t));
    ggml_backend_tensor_get(t, v.data(), 0, v.size() * sizeof(int32_t));
    return v;
}

static double g_tol_scale = 1.0;

static bool compare(const char * what, const std::vector<float> & a, const std::vector<float> & ref, double tol) {
    if (a.size() != ref.size()) { printf("FALHA %-28s tamanhos diferentes: %zu x %zu\n", what, a.size(), ref.size()); return false; }
    double se = 0, sr = 0, mx = 0;
    size_t bad = 0;
    for (size_t i = 0; i < a.size(); ++i) {
        if (!std::isfinite(a[i])) { ++bad; continue; }
        const double d = (double) a[i] - ref[i];
        se += d * d; sr += (double) ref[i] * ref[i];
        mx = std::max(mx, std::fabs(d));
    }
    const double rel = std::sqrt(se / a.size()) / (std::sqrt(sr / a.size()) + 1e-12);
    tol *= g_tol_scale;
    const bool ok = bad == 0 && rel < tol;
    printf("%s %-28s erro rms relativo %.2e (limite %.0e)  máx abs %.3e  não finitos %zu\n", ok ? "ok   " : "FALHA", what, rel, tol, mx, bad);
    return ok;
}

static double now_s() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

int main(int argc, char ** argv) {
    if (argc < 2) { fprintf(stderr, "uso: jev_test <test.gguf> [-t N] [--fa] [--tol multiplicador]\n"); return 2; }
    int threads = 8;
    bool fa = false;
    for (int i = 2; i < argc; ++i) {
        if (!strcmp(argv[i], "-t") && i + 1 < argc) threads = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--fa")) fa = true;
        else if (!strcmp(argv[i], "--tol") && i + 1 < argc) g_tol_scale = atof(argv[++i]);
    }
    Backend be;
    if (!be.init(threads)) { fprintf(stderr, "sem backend\n"); return 1; }
    Model m;
    std::string err;
    double t0 = now_s();
    if (!m.load(argv[1], err)) { fprintf(stderr, "%s\n", err.c_str()); return 1; }
    printf("pesos: %.1f MB em %.1f s  (threads %d, atenção %s)\n", m.bytes() / 1e6, now_s() - t0, threads, fa ? "flash" : "referência");
    bool all = true;

    // ---- tokenizador ----
    {
        ClipTokenizer tok;
        const int64_t kid = gguf_find_key(m.gguf, "test.prompts");
        if (kid >= 0) {
            const size_t n = gguf_get_arr_n(m.gguf, kid);
            std::vector<int32_t> ref = read_i32(m, "test.tok.ids");
            int bad = 0;
            for (size_t i = 0; i < n; ++i) {
                const std::string p = gguf_get_arr_str(m.gguf, kid, i);
                const std::vector<int32_t> got = tok.encode77(p);
                if (memcmp(got.data(), &ref[i * TEXT_LEN], TEXT_LEN * sizeof(int32_t)) != 0) {
                    ++bad;
                    printf("  difere: \"%s\"\n   obtido:", p.c_str());
                    for (int k = 0; k < 14; ++k) printf(" %d", got[k]);
                    printf("\n   esperado:");
                    for (int k = 0; k < 14; ++k) printf(" %d", ref[i * TEXT_LEN + k]);
                    printf("\n");
                }
            }
            printf("%s tokenizador: %zu prompts, %d diferentes\n", bad ? "FALHA" : "ok   ", n, bad);
            all &= bad == 0;
        }
    }

    // ---- CLIP ----
    ClipText clip;
    clip.init(be, m);
    {
        std::vector<int32_t> ids = read_i32(m, "test.clip.ids");
        std::vector<float> ref = read_f32(m, "test.clip.out");
        const size_t rows = ids.size() / TEXT_LEN;
        std::vector<float> got;
        t0 = now_s();
        for (size_t r = 0; r < rows; ++r) {
            std::vector<float> o;
            std::vector<int32_t> one(ids.begin() + r * TEXT_LEN, ids.begin() + (r + 1) * TEXT_LEN);
            if (!clip.encode(one, o)) { printf("FALHA CLIP: grafo\n"); return 1; }
            got.insert(got.end(), o.begin(), o.end());
        }
        printf("CLIP: %zu prompts em %.2f s\n", rows, now_s() - t0);
        all &= compare("clip texto (ln_final)", got, ref, 2e-3);
    }

    // ---- cabeça ----
    JevHead head;
    if (!head.init(be, m)) { printf("FALHA head.init\n"); return 1; }
    {
        RandomState rs;
        rs.state = read_f32(m, "test.head.state");
        rs.t = read_f32(m, "test.head.t")[0];
        std::vector<float> tail, cond, logits;
        t0 = now_s();
        if (!head.tail_embeddings(rs, tail, cond)) { printf("FALHA tail_embeddings\n"); return 1; }
        all &= compare("tokens de decisão (tail)", tail, read_f32(m, "test.head.tail"), 2e-3);
        all &= compare("vetor de condição c", cond, read_f32(m, "test.head.cond"), 2e-3);
        const std::vector<float> hq = read_f32(m, "test.head.hq");
        t0 = now_s();
        if (!head.logits(hq, cond, rs, logits, fa)) { printf("FALHA head.logits\n"); return 1; }
        printf("cabeça: %.2f s\n", now_s() - t0);
        all &= compare("logits dos códigos", logits, read_f32(m, "test.head.logits"), 3e-3);
    }

    // ---- decodificador ----
    JevDecoder dec;
    dec.init(be, m);
    {
        std::vector<int32_t> codes32 = read_i32(m, "test.dec.codes");
        std::vector<int> codes(codes32.begin(), codes32.end());
        std::vector<float> text = read_f32(m, "test.dec.text");
        std::vector<float> img;
        int frames = 0;
        t0 = now_s();
        const bool ok = dec.decode(codes, head.codebook(), text, fa, 1, [&](int, int, const uint8_t *, int, int) { ++frames; }, nullptr, img);
        if (!ok) { printf("FALHA decodificador: grafo\n"); return 1; }
        printf("decodificador: %.2f s, %d prévias\n", now_s() - t0, frames);
        all &= compare("imagem 512x512", img, read_f32(m, "test.dec.image"), 5e-3);
    }

    // ---- edição: o ramo da imagem de origem (cond_in, tarefa e comportas) ----
    if (m.has("test.src.image")) {
        dec.init_source(m);
        std::vector<int32_t> codes32 = read_i32(m, "test.dec.codes");
        std::vector<int> codes(codes32.begin(), codes32.end());
        std::vector<float> text = read_f32(m, "test.dec.text");
        std::vector<int32_t> rgb32 = read_i32(m, "test.src.rgb");
        std::vector<uint8_t> rgb(rgb32.begin(), rgb32.end());
        DecoderSource src;
        src.rgb = rgb.data();
        src.task = read_i32(m, "test.src.task")[0];
        std::vector<float> img;
        t0 = now_s();
        const bool ok = dec.decode(codes, head.codebook(), text, fa, 0, nullptr, nullptr, img, nullptr, &src);
        if (!ok) { printf("FALHA decodificador com origem: grafo\n"); return 1; }
        printf("decodificador com origem: %.2f s\n", now_s() - t0);
        all &= compare("imagem 512x512 (edição)", img, read_f32(m, "test.src.image"), 5e-3);
    }

    printf(all ? "\nTODOS OS TESTES PASSARAM\n" : "\nHÁ FALHAS\n");
    return all ? 0 : 1;
}
