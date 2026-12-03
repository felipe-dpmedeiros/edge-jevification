// jev_cli: gera uma imagem pelo pipeline completo do Jeveration (PC ou celular) e mostra os eventos ao vivo.
// Uso: jev_cli --backbone Qwen3.5-4B-Q4_K_M.gguf --heads jev-heads.gguf [--lora jev-lora.gguf]
//              [-p "prompt"] [--seed N] [-t N] [-o saida.png] [--frames pasta] [--no-taps] [--no-fa] [--repeat N]
//              [amostragem: --temp T --topk K --cfg G --cfg-refine G --rounds R --remask F --schedule maskgit|gibbs
//               --noise S --h H --flag F]
//              [edição: --mmproj mmproj.gguf --source jev-source.gguf --task hed|depth|colorize|anime|ghibli|watercolor
//               --image origem.png (512x512) [--caption "..."] [--wording 0..2]]
//              [densa: --mmproj mmproj.gguf --dense-gguf jev-dense.gguf --image foto (qualquer tamanho)
//               --dense depth,normal,seg|all [--out-dir pasta]]   grava os mapas em PNG e mostra estatísticas
//              [animação: --mmproj ... --dense-gguf ... --image foto --anim gif3d|giffocus|giflight [-o saida.gif]
//               [--anim-frames N] [--anim-delay cs]]
//              [--batch lista.tsv]   cada linha: saida.png <TAB> semente <TAB> opções (chave=valor separadas por espaço, ou -)
//                                    <TAB> prompt; o modelo carrega uma vez só. Chaves: as mesmas da amostragem, sem os "--".
#include "jev_pipeline.h"
#include "jev_dense.h"

#include <stb/stb_image.h>   // implementação compilada na libmtmd (mtmd-helper.cpp)

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>

using namespace jev;

static double now_s() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

// aplica uma opção de amostragem; devolve false se a chave não for de amostragem
static bool sampling_opt(JevSampling & s, const std::string & k, const std::string & v) {
    if (k == "temp") s.temperature = (float) atof(v.c_str());
    else if (k == "topk") s.top_k = atoi(v.c_str());
    else if (k == "cfg") s.cfg_first = (float) atof(v.c_str());
    else if (k == "cfg-refine") s.cfg_refine = (float) atof(v.c_str());
    else if (k == "rounds") s.rounds = atoi(v.c_str());
    else if (k == "remask") s.remask = (float) atof(v.c_str());
    else if (k == "schedule") s.schedule = v == "gibbs" ? 1 : 0;
    else if (k == "noise") s.noise = (float) atof(v.c_str());
    else if (k == "h") s.h = (float) atof(v.c_str());
    else if (k == "flag") s.flag = (float) atof(v.c_str());
    else return false;
    return true;
}

static void print_result(const char * tag, const Timings & tm) {
    printf("%s: prefixo %d tokens | texto %.2f s, visão %.2f s, backbone %.2f s (%d passes), cabeca %.2f s, decodificador %.2f s | total %.2f s"
           " | conf %.3f p_escolhido %.3f mudaram %d\n",
           tag, tm.prefix_tokens, tm.text, tm.vision, tm.backbone, tm.backbone_passes, tm.head, tm.decode, tm.total, tm.mean_conf, tm.mean_p_chosen, tm.changed);
}

int main(int argc, char ** argv) {
    JevPaths paths;
    JevOptions opt;
    std::string prompt = "A lone pine tree on a small island in a calm lake at dawn.", out = "jev.png", frames_dir, batch;
    JevEdit edit;
    std::string image_path, dense_gguf, dense_tasks, anim, out_dir = ".";
    int anim_frames = 60, anim_delay = 4;
    uint64_t seed = 0;
    int repeat = 1;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        auto next = [&]() -> std::string { return i + 1 < argc ? argv[++i] : ""; };
        if (a == "--backbone") paths.backbone_gguf = next();
        else if (a == "--heads") paths.heads_gguf = next();
        else if (a == "--lora") paths.lora_gguf = next();
        else if (a == "-p") prompt = next();
        else if (a == "--seed") seed = strtoull(next().c_str(), nullptr, 10);
        else if (a == "-t") opt.n_threads = atoi(next().c_str());
        else if (a == "-o") out = next();
        else if (a == "--frames") frames_dir = next();
        else if (a == "--repeat") repeat = atoi(next().c_str());
        else if (a == "--batch") batch = next();
        else if (a == "--mmproj") paths.mmproj_gguf = next();
        else if (a == "--source") paths.source_gguf = next();
        else if (a == "--task") edit.task = next();
        else if (a == "--image") image_path = next();
        else if (a == "--caption") edit.caption = next();
        else if (a == "--wording") edit.wording = atoi(next().c_str());
        else if (a == "--dense-gguf") dense_gguf = next();
        else if (a == "--dense") dense_tasks = next();
        else if (a == "--anim") anim = next();
        else if (a == "--anim-frames") anim_frames = atoi(next().c_str());
        else if (a == "--anim-delay") anim_delay = atoi(next().c_str());
        else if (a == "--out-dir") out_dir = next();
        else if (a == "--no-taps") opt.taps = false;
        else if (a == "--no-fa") opt.use_fa = false;
        else if (a.rfind("--", 0) == 0 && sampling_opt(opt.sampling, a.substr(2), i + 1 < argc ? argv[i + 1] : "")) ++i;
        else { fprintf(stderr, "opção desconhecida: %s\n", a.c_str()); return 2; }
    }
    if (paths.backbone_gguf.empty() || paths.heads_gguf.empty()) {
        fprintf(stderr,
            "usage: jev_cli --backbone Qwen3.5-4B-Q4_K_M.gguf --heads jev-heads.gguf [--lora jev-lora.gguf]\n"
            "               [-p \"prompt\"] [--seed N] [-t threads] [-o out.png] [--frames dir] [--repeat N] [--no-taps] [--no-fa]\n"
            "  sampling:    --temp T --topk K --cfg G --cfg-refine G --rounds R --remask F --schedule maskgit|gibbs\n"
            "               --noise S --h H --flag F   (--rounds 2 re-decides the least sure tokens once)\n"
            "  photo edit:  --mmproj mmproj-Qwen3.5-4B-Q8_0.gguf --source jev-source.gguf --image photo.png (512x512)\n"
            "               --task hed|depth|colorize|anime|ghibli|watercolor [--caption \"...\"] [--wording 0..2]\n"
            "  dense maps:  --mmproj ... --dense-gguf jev-dense.gguf --image photo --dense depth,normal,seg|all [--out-dir dir]\n"
            "  animation:   --mmproj ... --dense-gguf jev-dense.gguf --image photo --anim gif3d|giffocus|giflight [-o out.gif]\n"
            "               [--anim-frames N] [--anim-delay centiseconds]\n"
            "  batch:       --batch list.tsv   one line per image: out.png <TAB> seed <TAB> key=value options or - <TAB> prompt;\n"
            "               the model loads once. Keys: the sampling options without the dashes.\n");
        return 2;
    }

    JevPipeline pipe;
    std::string err;
    const double t0 = now_s();
    if (!pipe.load(paths, opt, err)) { fprintf(stderr, "carga: %s\n", err.c_str()); return 1; }
    // Profundidade -> imagem com uma foto colorida: a profundidade dela sai das cabeças densas (--dense-gguf)
    if (edit.task == "depth" && !dense_gguf.empty() && !pipe.ensure_dense(paths.mmproj_gguf, dense_gguf, err)) {
        fprintf(stderr, "densa: %s\n", err.c_str());
        return 1;
    }
    printf("carga: %.2f s\n", now_s() - t0);

    const bool quiet = !batch.empty();
    JevEvents ev;
    if (!quiet) {
        ev.on_stage = [](const char * s, bool begin, float t) { printf("  [%6.2f s] %s %s\n", t, s, begin ? "começa" : "termina"); };
        ev.on_layer = [](const char *, int layer, int layers, float t, int gw, int gh, const float * rgb, const float * act) {
            const int n = gw * gh;
            float a = 0, r = 0, g = 0, b = 0;
            for (int i = 0; i < n; ++i) { a += act[i]; r += rgb[i * 3]; g += rgb[i * 3 + 1]; b += rgb[i * 3 + 2]; }
            printf("  [%6.2f s] backbone camada %2d/%d  atividade média %.2f  cor média %.2f %.2f %.2f\n", t, layer, layers, a / n, r / n, g / n, b / n);
        };
        ev.on_codes = [](int gw, int gh, const float *, const float * conf) {
            const int n = gw * gh;
            float c = 0; for (int i = 0; i < n; ++i) c += conf[i];
            printf("  decisões %dx%d, confiança média %.3f\n", gw, gh, c / n);
        };
        ev.on_frame = [&](int layer, int layers, float t, const uint8_t * rgb, int w, int h) {
            printf("  [%6.2f s] decodificador camada %2d/%d\n", t, layer, layers);
            if (!frames_dir.empty()) write_png(frames_dir + "/frame" + std::to_string(layer) + ".png", rgb, w, h);
        };
    }

    std::vector<uint8_t> rgb;
    Timings tm;
    std::vector<uint8_t> source;

    // ---- mapas densos e animação: a foto pode ter qualquer tamanho ----
    if (!dense_tasks.empty() || !anim.empty()) {
        if (!pipe.ensure_dense(paths.mmproj_gguf, dense_gguf, err)) { fprintf(stderr, "densa: %s\n", err.c_str()); return 1; }
        int w = 0, h = 0, c = 0;
        unsigned char * px = stbi_load(image_path.c_str(), &w, &h, &c, 3);
        if (!px) { fprintf(stderr, "não li a imagem %s\n", image_path.c_str()); return 1; }
        std::vector<uint8_t> photo(px, px + (size_t) w * h * 3);
        stbi_image_free(px);
        if (!anim.empty()) {
            JevAnimRequest r;
            r.effect = anim; r.rgb = photo.data(); r.w = w; r.h = h; r.frames = anim_frames; r.delay_cs = anim_delay;
            std::vector<uint8_t> gif;
            for (int k = 0; k < repeat; ++k) {
                if (!pipe.animate(r, ev, gif, &tm, err)) { fprintf(stderr, "animação: %s\n", err.c_str()); return 1; }
                printf("animação %d: visão %.2f s, backbone %.2f s, cabeça %.2f s, renderização e GIF %.2f s, total %.2f s, %zu bytes\n",
                       k + 1, tm.vision, tm.backbone, tm.head, tm.decode, tm.total, gif.size());
            }
            FILE * f = fopen(out.c_str(), "wb");
            if (!f || fwrite(gif.data(), 1, gif.size(), f) != gif.size()) { fprintf(stderr, "não consegui gravar %s\n", out.c_str()); return 1; }
            fclose(f);
            printf("gravado %s\n", out.c_str());
            return 0;
        }
        std::vector<DenseTask> tasks;
        if (dense_tasks == "all" || dense_tasks.find("seg") != std::string::npos) tasks.push_back(DenseTask::Seg);
        if (dense_tasks == "all" || dense_tasks.find("depth") != std::string::npos) tasks.push_back(DenseTask::Depth);
        if (dense_tasks == "all" || dense_tasks.find("normal") != std::string::npos) tasks.push_back(DenseTask::Normal);
        std::vector<DenseMap> maps;
        if (!pipe.dense(photo.data(), w, h, tasks, ev, maps, &tm, err)) { fprintf(stderr, "densa: %s\n", err.c_str()); return 1; }
        printf("densa: visão %.2f s, backbone %.2f s (%d passes), cabeça %.2f s, total %.2f s, prefixo %d tokens\n",
               tm.vision, tm.backbone, tm.backbone_passes, tm.head, tm.total, tm.prefix_tokens);
        std::vector<uint8_t> cls;
        std::vector<float> nrm;
        for (const DenseMap & m : maps) {
            const size_t N = (size_t) m.w * m.h;
            std::vector<uint8_t> img(N * 3);
            if (m.task == DenseTask::Depth) {
                std::vector<float> depth, disp;
                dense_depth_m(m, depth);
                depth_to_disparity(depth, disp);
                std::vector<float> sd = depth;
                std::sort(sd.begin(), sd.end());
                printf("  profundidade: min %.2f m, p05 %.2f, mediana %.2f, p95 %.2f, max %.2f m\n", sd.front(), sd[N / 20], sd[N / 2], sd[N * 19 / 20], sd.back());
                for (size_t k = 0; k < N; ++k) img[k * 3] = img[k * 3 + 1] = img[k * 3 + 2] = (uint8_t) std::lround(disp[k] * 255.f);
            } else if (m.task == DenseTask::Normal) {
                dense_normals(m, nrm);
                for (size_t k = 0; k < N * 3; ++k) img[k] = (uint8_t) std::lround((nrm[k] * 0.5f + 0.5f) * 255.f);
            } else {
                dense_classes(m, cls);
                static const uint8_t pal[13][3] = { { 204, 115, 140 }, { 242, 204, 77 }, { 191, 217, 242 }, { 230, 140, 51 }, { 140, 102, 77 },
                                                    { 153, 89, 179 }, { 242, 242, 140 }, { 77, 191, 179 }, { 217, 77, 89 }, { 115, 166, 77 },
                                                    { 64, 64, 89 }, { 209, 204, 191 }, { 115, 179, 242 } };
                int hist[13] = { 0 };
                for (size_t k = 0; k < N; ++k) { for (int ch = 0; ch < 3; ++ch) img[k * 3 + ch] = pal[cls[k]][ch]; ++hist[cls[k]]; }
                printf("  segmentação:");
                for (int ch = 0; ch < 13; ++ch) if (hist[ch]) printf(" %s %.0f%%", JevDense::seg_classes()[ch], 100.0 * hist[ch] / (double) N);
                printf("\n");
            }
            const std::string path = out_dir + "/dense-" + JevDense::name(m.task) + ".png";
            write_png(path, img.data(), m.w, m.h);
            printf("  gravado %s (%dx%d)\n", path.c_str(), m.w, m.h);
        }
        // normal média por classe: confere o referencial das normais (chão, teto, parede)
        if (!cls.empty() && !nrm.empty()) {
            for (int ch : { 2, 4, 11 }) {
                double s[3] = { 0, 0, 0 };
                size_t cnt = 0;
                for (size_t k = 0; k < cls.size(); ++k)
                    if (cls[k] == ch) { for (int j = 0; j < 3; ++j) s[j] += nrm[k * 3 + j]; ++cnt; }
                if (cnt) printf("  normal média em %-8s (%zu px): %+.2f %+.2f %+.2f\n", JevDense::seg_classes()[ch], cnt, s[0] / cnt, s[1] / cnt, s[2] / cnt);
            }
        }
        return 0;
    }
    if (!edit.task.empty()) {
        int w = 0, h = 0, c = 0;
        unsigned char * px = stbi_load(image_path.c_str(), &w, &h, &c, 3);
        if (!px) { fprintf(stderr, "não li a imagem %s\n", image_path.c_str()); return 1; }
        if (w != IMAGE_SIZE || h != IMAGE_SIZE) { fprintf(stderr, "a origem precisa ter 512x512 (tem %dx%d)\n", w, h); stbi_image_free(px); return 1; }
        source.assign(px, px + (size_t) w * h * 3);
        stbi_image_free(px);
        edit.source = source.data();
    }
    if (!batch.empty()) {
        std::ifstream f(batch);
        if (!f) { fprintf(stderr, "não abri %s\n", batch.c_str()); return 1; }
        std::string line;
        int n = 0;
        while (std::getline(f, line)) {
            if (!line.empty() && line.back() == '\r') line.pop_back();
            if (line.empty() || line[0] == '#') continue;
            std::vector<std::string> col;
            std::stringstream ss(line);
            std::string c;
            while (std::getline(ss, c, '\t')) col.push_back(c);
            if (col.size() < 4) { fprintf(stderr, "linha sem 4 colunas: %s\n", line.c_str()); return 2; }
            JevSampling s = opt.sampling;
            if (col[2] != "-") {
                std::stringstream os(col[2]);
                std::string kv;
                while (os >> kv) {
                    const size_t eq = kv.find('=');
                    if (eq == std::string::npos || !sampling_opt(s, kv.substr(0, eq), kv.substr(eq + 1))) { fprintf(stderr, "opção inválida: %s\n", kv.c_str()); return 2; }
                }
            }
            pipe.set_sampling(s);
            const uint64_t sd = strtoull(col[1].c_str(), nullptr, 10);
            bool ok;
            if (!edit.task.empty()) {
                // na edição a coluna do prompt é a legenda (hed / depth) e pode trazer a tarefa: "tarefa|legenda"
                JevEdit e = edit;
                const size_t bar = col[3].find('|');
                if (bar != std::string::npos) { e.task = col[3].substr(0, bar); e.caption = col[3].substr(bar + 1); }
                else e.caption = col[3] == "-" ? "" : col[3];
                ok = pipe.generate_edit(e, sd, ev, rgb, &tm, err);
            } else {
                ok = pipe.generate(col[3], sd, ev, rgb, &tm, err);
            }
            if (!ok) { fprintf(stderr, "geracao: %s\n", err.c_str()); return 1; }
            if (!write_png(col[0], rgb.data(), IMAGE_SIZE, IMAGE_SIZE)) { fprintf(stderr, "não consegui gravar %s\n", col[0].c_str()); return 1; }
            print_result(col[0].c_str(), tm);
            fflush(stdout);
            ++n;
        }
        printf("lote: %d imagens\n", n);
        return 0;
    }
    for (int r = 0; r < repeat; ++r) {
        const bool ok = edit.task.empty() ? pipe.generate(prompt, seed + (uint64_t) r, ev, rgb, &tm, err)
                                          : pipe.generate_edit(edit, seed + (uint64_t) r, ev, rgb, &tm, err);
        if (!ok) { fprintf(stderr, "geracao: %s\n", err.c_str()); return 1; }
        print_result(("geracao " + std::to_string(r + 1)).c_str(), tm);
    }
    if (!write_png(out, rgb.data(), IMAGE_SIZE, IMAGE_SIZE)) { fprintf(stderr, "não consegui gravar %s\n", out.c_str()); return 1; }
    printf("gravado %s\n", out.c_str());
    return 0;
}
