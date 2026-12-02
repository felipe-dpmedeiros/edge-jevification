// jev_cli: gera uma imagem pelo pipeline completo do Jeveration (PC ou celular) e mostra os eventos ao vivo.
// Uso: jev_cli --backbone Qwen3.5-4B-Q4_K_M.gguf --heads jev-heads.gguf [--lora jev-lora.gguf]
//              [-p "prompt"] [--seed N] [-t N] [-o saida.png] [--frames pasta] [--no-taps] [--no-fa] [--repeat N]
//              [amostragem: --temp T --topk K --cfg G --cfg-refine G --rounds R --remask F --schedule maskgit|gibbs
//               --noise S --h H --flag F]
//              [edição: --mmproj mmproj.gguf --source jev-source.gguf --task hed|depth|colorize|anime|ghibli|watercolor
//               --image origem.png (512x512) [--caption "..."] [--wording 0..2]]
//              [--batch lista.tsv]   cada linha: saida.png <TAB> semente <TAB> opções (chave=valor separadas por espaço, ou -)
//                                    <TAB> prompt; o modelo carrega uma vez só. Chaves: as mesmas da amostragem, sem os "--".
#include "jev_pipeline.h"

#include <stb/stb_image.h>   // implementação compilada na libmtmd (mtmd-helper.cpp)

#include <chrono>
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
    std::string image_path;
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
            "  batch:       --batch list.tsv   one line per image: out.png <TAB> seed <TAB> key=value options or - <TAB> prompt;\n"
            "               the model loads once. Keys: the sampling options without the dashes.\n");
        return 2;
    }

    JevPipeline pipe;
    std::string err;
    const double t0 = now_s();
    if (!pipe.load(paths, opt, err)) { fprintf(stderr, "carga: %s\n", err.c_str()); return 1; }
    printf("carga: %.2f s\n", now_s() - t0);

    const bool quiet = !batch.empty();
    JevEvents ev;
    if (!quiet) {
        ev.on_stage = [](const char * s, bool begin, float t) { printf("  [%6.2f s] %s %s\n", t, s, begin ? "começa" : "termina"); };
        ev.on_layer = [](const char *, int layer, int layers, float t, int, int, const float * rgb, const float * act) {
            float a = 0, r = 0, g = 0, b = 0;
            for (int i = 0; i < N_CODES; ++i) { a += act[i]; r += rgb[i * 3]; g += rgb[i * 3 + 1]; b += rgb[i * 3 + 2]; }
            printf("  [%6.2f s] backbone camada %2d/%d  atividade média %.2f  cor média %.2f %.2f %.2f\n", t, layer, layers, a / N_CODES, r / N_CODES, g / N_CODES, b / N_CODES);
        };
        ev.on_codes = [](int, int, const float *, const float * conf) {
            float c = 0; for (int i = 0; i < N_CODES; ++i) c += conf[i];
            printf("  códigos escolhidos, confiança média %.3f\n", c / N_CODES);
        };
        ev.on_frame = [&](int layer, int layers, float t, const uint8_t * rgb, int w, int h) {
            printf("  [%6.2f s] decodificador camada %2d/%d\n", t, layer, layers);
            if (!frames_dir.empty()) write_png(frames_dir + "/frame" + std::to_string(layer) + ".png", rgb, w, h);
        };
    }

    std::vector<uint8_t> rgb;
    Timings tm;
    std::vector<uint8_t> source;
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
