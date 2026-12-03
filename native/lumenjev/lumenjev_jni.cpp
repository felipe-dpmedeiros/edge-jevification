// JNI do motor do Jeveration: io.github.felipedpmedeiros.edgejevification.engine.LumenJevNative + o ouvinte JevListener.
// Contrato (ver docs/ARCHITECTURE.md): nativeCreate / nativeGenerate / nativeCancel / nativeDestroy /
// nativeLastError / nativeSetAffinityAll / nativeSetThreads. Os eventos ao vivo voltam pelo ouvinte, na thread que gera.
#include <jni.h>

#include <android/log.h>
#include <dirent.h>
#include <sched.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <map>
#include <mutex>
#include <string>
#include <vector>

#include "jev_pipeline.h"

#include <stb/stb_image.h>   // implementação compilada na libmtmd (mtmd-helper.cpp)

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "lumenjev", __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, "lumenjev", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "lumenjev", __VA_ARGS__)

namespace {

std::string g_last_error;
std::mutex g_err_mu;

void set_error(const std::string & e) {
    std::lock_guard<std::mutex> lk(g_err_mu);
    g_last_error = e;
    LOGE("%s", e.c_str());
}

struct Handle {
    jev::JevPipeline pipe;
    std::string derived;          // files/jev-derived: jev-heads, jev-lora e, para editar, jev-source.gguf
    std::atomic<bool> cancel{false};
    std::atomic<int> threads{0};
    std::mutex gen_mu;
};

std::map<std::string, std::string> read_kv(JNIEnv * env, jobjectArray keys, jobjectArray values) {
    std::map<std::string, std::string> m;
    if (!keys || !values) return m;
    const jsize n = env->GetArrayLength(keys);
    for (jsize i = 0; i < n; ++i) {
        jstring k = (jstring) env->GetObjectArrayElement(keys, i);
        jstring v = (jstring) env->GetObjectArrayElement(values, i);
        const char * ck = env->GetStringUTFChars(k, nullptr);
        const char * cv = env->GetStringUTFChars(v, nullptr);
        m[ck] = cv;
        env->ReleaseStringUTFChars(k, ck);
        env->ReleaseStringUTFChars(v, cv);
        env->DeleteLocalRef(k);
        env->DeleteLocalRef(v);
    }
    return m;
}

int kv_int(const std::map<std::string, std::string> & m, const char * key, int def) {
    auto it = m.find(key);
    return it == m.end() ? def : atoi(it->second.c_str());
}

std::string kv_str(const std::map<std::string, std::string> & m, const char * key) {
    auto it = m.find(key);
    return it == m.end() ? "" : it->second;
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_nativeCreate(JNIEnv * env, jclass, jobjectArray keys, jobjectArray values) {
    try {
        const auto kv = read_kv(env, keys, values);
        jev::JevPaths paths;
        paths.backbone_gguf = kv_str(kv, "backbone_path");
        paths.lora_gguf     = kv_str(kv, "lora_path");
        paths.heads_gguf    = kv_str(kv, "heads_path");
        // O app passa a pasta dos arquivos derivados (files/jev-derived): lá ficam jev-heads.gguf e jev-lora.gguf, produzidos
        // a partir de jeveration.pt e decoder512.pt (conversão no aparelho) ou colocados à mão nos testes.
        const std::string derived = kv_str(kv, "derived_dir");
        if (paths.heads_gguf.empty() && !derived.empty()) paths.heads_gguf = derived + "/jev-heads.gguf";
        if (paths.lora_gguf.empty() && !derived.empty()) paths.lora_gguf = derived + "/jev-lora.gguf";
        jev::JevOptions opt;
        opt.n_threads     = kv_int(kv, "n_threads", 4);
        opt.use_fa        = kv_int(kv, "flash_attn", 1) != 0;
        opt.preview_every = kv_int(kv, "preview_every", 2);
        opt.taps          = kv_int(kv, "taps", 1) != 0;
        if (paths.backbone_gguf.empty() || access(paths.backbone_gguf.c_str(), R_OK) != 0) {
            set_error("JEV_BACKBONE_MISSING: backbone_path ausente ou ilegível: " + paths.backbone_gguf);
            return 0;
        }
        if (paths.heads_gguf.empty() || access(paths.heads_gguf.c_str(), R_OK) != 0 || (!paths.lora_gguf.empty() && access(paths.lora_gguf.c_str(), R_OK) != 0)) {
            // a conversão no aparelho (jeveration.pt + decoder512.pt -> jev-heads.gguf e jev-lora.gguf) ainda não está pronta
            set_error("JEV_FILES_MISSING: não achei jev-heads.gguf e jev-lora.gguf em '" + derived + "' (baixe o modelo de novo em Modelos)");
            return 0;
        }
        auto * h = new Handle();
        h->derived = derived;
        std::string err;
        if (!h->pipe.load(paths, opt, err)) {
            set_error(err);
            delete h;
            return 0;
        }
        LOGI("Jeveration carregado (threads %d)", opt.n_threads);
        return (jlong) (intptr_t) h;
    } catch (const std::exception & e) {
        set_error(std::string("exceção em nativeCreate: ") + e.what());
        return 0;
    }
}

JNIEXPORT jstring JNICALL
Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_nativeLastError(JNIEnv * env, jclass) {
    std::lock_guard<std::mutex> lk(g_err_mu);
    return env->NewStringUTF(g_last_error.c_str());
}

JNIEXPORT jstring JNICALL
Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_nativeGenerate(JNIEnv * env, jclass, jlong handle, jobjectArray keys, jobjectArray values, jobject listener) {
    auto * h = reinterpret_cast<Handle *>((intptr_t) handle);
    if (!h) return env->NewStringUTF("contexto inválido");
    std::lock_guard<std::mutex> lk(h->gen_mu);
    try {
        const auto kv = read_kv(env, keys, values);
        const std::string prompt = kv_str(kv, "prompt"), out_path = kv_str(kv, "out_path");
        const uint64_t seed = strtoull(kv_str(kv, "seed").c_str(), nullptr, 10);
        const int threads = kv_int(kv, "n_threads", 0);
        if (threads > 0) { h->pipe.set_threads(threads); h->threads = threads; }
        if (out_path.empty()) return env->NewStringUTF("falta out_path");
        h->cancel = false;

        jclass lc = env->GetObjectClass(listener);
        auto mid = [&](const char * name, const char * sig) -> jmethodID {
            jmethodID m = env->GetMethodID(lc, name, sig);
            if (!m) { env->ExceptionClear(); LOGW("ouvinte sem %s%s (R8 removeu?)", name, sig); }
            return m;
        };
        const jmethodID m_stage = mid("onStage", "(Ljava/lang/String;Ljava/lang/String;F)V");
        const jmethodID m_layer = mid("onLayer", "(Ljava/lang/String;IIFII[F[F)V");
        const jmethodID m_codes = mid("onCodes", "(II[F[F)V");
        const jmethodID m_frame = mid("onFrame", "(IIFII[B)V");

        jev::JevEvents ev;
        ev.cancel = &h->cancel;
        ev.threads = &h->threads;
        ev.on_stage = [&](const char * stage, bool begin, float seconds) {
            if (!m_stage) return;
            jstring s = env->NewStringUTF(stage), st = env->NewStringUTF(begin ? "begin" : "end");
            env->CallVoidMethod(listener, m_stage, s, st, (jfloat) seconds);
            env->DeleteLocalRef(s); env->DeleteLocalRef(st);
        };
        ev.on_layer = [&](const char * stage, int layer, int layers, float seconds, int w, int hh, const float * rgb, const float * act) {
            if (!m_layer) return;
            jstring s = env->NewStringUTF(stage);
            jfloatArray a = env->NewFloatArray(w * hh * 3), b = env->NewFloatArray(w * hh);
            env->SetFloatArrayRegion(a, 0, w * hh * 3, rgb);
            env->SetFloatArrayRegion(b, 0, w * hh, act);
            env->CallVoidMethod(listener, m_layer, s, (jint) layer, (jint) layers, (jfloat) seconds, (jint) w, (jint) hh, a, b);
            env->DeleteLocalRef(s); env->DeleteLocalRef(a); env->DeleteLocalRef(b);
        };
        ev.on_codes = [&](int w, int hh, const float * rgb, const float * conf) {
            if (!m_codes) return;
            jfloatArray a = env->NewFloatArray(w * hh * 3), b = env->NewFloatArray(w * hh);
            env->SetFloatArrayRegion(a, 0, w * hh * 3, rgb);
            env->SetFloatArrayRegion(b, 0, w * hh, conf);
            env->CallVoidMethod(listener, m_codes, (jint) w, (jint) hh, a, b);
            env->DeleteLocalRef(a); env->DeleteLocalRef(b);
        };
        ev.on_frame = [&](int layer, int layers, float seconds, const uint8_t * rgb, int w, int hh) {
            if (!m_frame) return;
            jbyteArray a = env->NewByteArray(w * hh * 3);
            env->SetByteArrayRegion(a, 0, w * hh * 3, (const jbyte *) rgb);
            env->CallVoidMethod(listener, m_frame, (jint) layer, (jint) layers, (jfloat) seconds, (jint) w, (jint) hh, a);
            env->DeleteLocalRef(a);
        };

        // Amostragem: o padrão é o do paper (um passe). "rounds" > 1 liga os passes de refinamento (re-mascara a fração
        // "remask" de menor confiança e decide de novo).
        jev::JevSampling sampling;
        sampling.rounds = std::max(1, kv_int(kv, "rounds", 1));
        if (!kv_str(kv, "remask").empty()) sampling.remask = (float) atof(kv_str(kv, "remask").c_str());
        h->pipe.set_sampling(sampling);

        std::vector<uint8_t> rgb;
        jev::Timings tm;
        std::string err;
        const std::string task = kv_str(kv, "task");
        std::string dense_gguf = kv_str(kv, "dense_gguf");
        if (dense_gguf.empty() && !h->derived.empty()) dense_gguf = h->derived + "/jev-dense.gguf";
        const std::string mmproj = kv_str(kv, "mmproj_path");
        if (task == "gif3d" || task == "giffocus" || task == "giflight") {
            // GIF animado a partir dos mapas densos que o modelo decide para a foto (qualquer tamanho): profundidade para a
            // Foto 3D e o Foco, normais para a Luz. Carrega jev-dense.gguf e a torre de visão na primeira vez.
            if (access(dense_gguf.c_str(), R_OK) != 0) {
                err = "JEV_DENSE_MISSING: não achei " + dense_gguf + " (baixe de novo o complemento de editar fotos)";
                set_error(err);
                return env->NewStringUTF(err.c_str());
            }
            if (!h->pipe.ensure_dense(mmproj, dense_gguf, err)) { set_error(err); return env->NewStringUTF(err.c_str()); }
            const std::string src_path = kv_str(kv, "source_path");
            int w = 0, hh = 0, c = 0;
            unsigned char * px = src_path.empty() ? nullptr : stbi_load(src_path.c_str(), &w, &hh, &c, 3);
            if (!px) { err = "não li a foto de origem " + src_path; set_error(err); return env->NewStringUTF(err.c_str()); }
            std::vector<uint8_t> photo(px, px + (size_t) w * hh * 3);
            stbi_image_free(px);
            jev::JevAnimRequest r;
            r.effect = task;
            r.rgb = photo.data();
            r.w = w;
            r.h = hh;
            r.frames = std::max(8, kv_int(kv, "frames", 60));
            r.delay_cs = std::max(2, kv_int(kv, "delay_cs", 4));
            std::vector<uint8_t> gif;
            if (!h->pipe.animate(r, ev, gif, &tm, err)) { set_error(err); return env->NewStringUTF(err.c_str()); }
            FILE * f = fopen(out_path.c_str(), "wb");
            const bool written = f && fwrite(gif.data(), 1, gif.size(), f) == gif.size();
            if (f) fclose(f);
            if (!written) return env->NewStringUTF(("não consegui gravar " + out_path).c_str());
            LOGI("GIF %s em %.2f s (visão %.2f, backbone %.2f, cabeça %.2f, animação %.2f), %zu bytes", task.c_str(), tm.total, tm.vision,
                 tm.backbone, tm.head, tm.decode, gif.size());
            return env->NewStringUTF("");
        }
        if (!task.empty()) {
            // Edição: a foto já vem quadrada (512x512, recorte central) do app; a torre de visão e o ramo de origem
            // carregam na primeira edição.
            std::string source_gguf = kv_str(kv, "source_gguf");
            if (source_gguf.empty() && !h->derived.empty()) source_gguf = h->derived + "/jev-source.gguf";
            if (!source_gguf.empty() && access(source_gguf.c_str(), R_OK) != 0) {
                err = "JEV_SOURCE_MISSING: não achei " + source_gguf + " (a conversão no aparelho ainda não existe)";
                set_error(err);
                return env->NewStringUTF(err.c_str());
            }
            if (!h->pipe.ensure_edit(mmproj, source_gguf, err)) { set_error(err); return env->NewStringUTF(err.c_str()); }
            // Profundidade -> imagem aceita uma foto comum: o motor decide a profundidade dela antes (precisa de jev-dense.gguf;
            // sem ele, só um mapa de profundidade em cinza funciona e o pipeline explica o erro).
            if (task == "depth" && access(dense_gguf.c_str(), R_OK) == 0 && !h->pipe.ensure_dense(mmproj, dense_gguf, err)) {
                set_error(err);
                return env->NewStringUTF(err.c_str());
            }
            const std::string src_path = kv_str(kv, "source_path");
            int w = 0, hh = 0, c = 0;
            unsigned char * px = src_path.empty() ? nullptr : stbi_load(src_path.c_str(), &w, &hh, &c, 3);
            if (!px) { err = "não li a foto de origem " + src_path; set_error(err); return env->NewStringUTF(err.c_str()); }
            if (w != jev::IMAGE_SIZE || hh != jev::IMAGE_SIZE) {
                stbi_image_free(px);
                err = "a foto de origem precisa ter 512x512 (tem " + std::to_string(w) + "x" + std::to_string(hh) + ")";
                set_error(err);
                return env->NewStringUTF(err.c_str());
            }
            std::vector<uint8_t> source(px, px + (size_t) w * hh * 3);
            stbi_image_free(px);
            jev::JevEdit e;
            e.task = task;
            e.caption = prompt;
            e.wording = kv_int(kv, "wording", 0);
            e.source = source.data();
            if (!h->pipe.generate_edit(e, seed, ev, rgb, &tm, err)) { set_error(err); return env->NewStringUTF(err.c_str()); }
        } else if (!h->pipe.generate(prompt, seed, ev, rgb, &tm, err)) {
            set_error(err);
            return env->NewStringUTF(err.c_str());
        }
        if (!jev::write_png(out_path, rgb.data(), jev::IMAGE_SIZE, jev::IMAGE_SIZE)) return env->NewStringUTF(("não consegui gravar " + out_path).c_str());
        LOGI("imagem em %.2f s (%s: visão %.2f, texto %.2f, backbone %.2f em %d passes, cabeça %.2f, decodificador %.2f)", tm.total,
             task.empty() ? "texto" : task.c_str(), tm.vision, tm.text, tm.backbone, tm.backbone_passes, tm.head, tm.decode);
        return env->NewStringUTF("");
    } catch (const std::exception & e) {
        set_error(std::string("exceção em nativeGenerate: ") + e.what());
        return env->NewStringUTF(e.what());
    }
}

JNIEXPORT void JNICALL
Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_nativeCancel(JNIEnv *, jclass, jlong handle) {
    auto * h = reinterpret_cast<Handle *>((intptr_t) handle);
    if (h) h->cancel = true;
}

JNIEXPORT void JNICALL
Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_nativeDestroy(JNIEnv *, jclass, jlong handle) {
    auto * h = reinterpret_cast<Handle *>((intptr_t) handle);
    if (!h) return;
    h->cancel = true;
    std::lock_guard<std::mutex> lk(h->gen_mu);   // espera uma geração em curso terminar
    delete h;
}

JNIEXPORT void JNICALL
Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_nativeSetThreads(JNIEnv *, jclass, jlong handle, jint threads) {
    auto * h = reinterpret_cast<Handle *>((intptr_t) handle);
    if (h && threads > 0) h->threads = threads;   // aplicado pelo pipeline no começo da próxima etapa
}

// Prende todas as threads do processo à máscara (mesma ideia do LumenSdNative: o Android reescreve a afinidade ao trocar de cpuset).
JNIEXPORT jint JNICALL
Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_nativeSetAffinityAll(JNIEnv *, jclass, jlong mask) {
    cpu_set_t set;
    CPU_ZERO(&set);
    for (int cpu = 0; cpu < 64; ++cpu) {
        if (mask & (1LL << cpu)) CPU_SET(cpu, &set);
    }
    DIR * dir = opendir("/proc/self/task");
    if (!dir) return 0;
    int pinned = 0;
    while (dirent * entry = readdir(dir)) {
        if (entry->d_name[0] < '0' || entry->d_name[0] > '9') continue;
        const pid_t tid = (pid_t) atoi(entry->d_name);
        if (tid > 0 && sched_setaffinity(tid, sizeof(set), &set) == 0) ++pinned;
    }
    closedir(dir);
    return pinned;
}

}  // extern "C"
