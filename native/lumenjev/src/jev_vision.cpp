#include "jev_vision.h"

#include "llama.h"
#include "mtmd.h"

namespace jev {

JevVision::~JevVision() { unload(); }

void JevVision::unload() {
    if (ctx_) mtmd_free(ctx_);
    ctx_ = nullptr;
}

bool JevVision::load(const std::string & mmproj, const llama_model * model, int n_threads, std::string & err) {
    unload();
    mtmd_context_params p = mtmd_context_params_default();
    p.use_gpu = false;
    p.print_timings = false;
    p.n_threads = n_threads;
    p.warmup = false;
    ctx_ = mtmd_init_from_file(mmproj.c_str(), model, p);
    if (!ctx_) { err = "falha ao carregar a torre de visão " + mmproj; return false; }
    if (!mtmd_support_vision(ctx_)) { err = "o mmproj não tem torre de visão"; unload(); return false; }
    n_embd_ = llama_model_n_embd_inp(model);
    return true;
}

bool JevVision::encode(const uint8_t * rgb, int w, int h, std::vector<float> & embd, int & nx, int & ny, std::string & err) {
    if (!ctx_) { err = "torre de visão não carregada"; return false; }
    mtmd_bitmap * bmp = mtmd_bitmap_init((uint32_t) w, (uint32_t) h, rgb);
    const std::string marker = mtmd_default_marker();
    mtmd_input_text txt = { marker.c_str(), marker.size(), false, true };
    mtmd_input_chunks * chunks = mtmd_input_chunks_init();
    const mtmd_bitmap * bmps[1] = { bmp };
    const int32_t rc = mtmd_tokenize(ctx_, chunks, &txt, bmps, 1);
    bool ok = false;
    if (rc != 0) {
        err = "mtmd_tokenize falhou (" + std::to_string(rc) + ")";
    } else {
        for (size_t i = 0; i < mtmd_input_chunks_size(chunks); ++i) {
            const mtmd_input_chunk * ch = mtmd_input_chunks_get(chunks, i);
            if (mtmd_input_chunk_get_type(ch) != MTMD_INPUT_CHUNK_TYPE_IMAGE) continue;
            const mtmd_image_tokens * it = mtmd_input_chunk_get_tokens_image(ch);
            const size_t n = mtmd_image_tokens_get_n_tokens(it);
            const mtmd_decoder_pos last = mtmd_image_tokens_get_decoder_pos(it, 0, n - 1);
            nx = (int) last.x + 1;
            ny = (int) last.y + 1;
            if ((size_t) nx * (size_t) ny != n) { err = "grade da imagem inesperada"; break; }
            if (mtmd_encode_chunk(ctx_, ch) != 0) { err = "a torre de visão falhou"; break; }
            const float * e = mtmd_get_output_embd(ctx_);
            const int ne = n_embd_ > 0 ? n_embd_ : 2560;
            embd.assign(e, e + n * (size_t) ne);
            ok = true;
            break;
        }
        if (!ok && err.empty()) err = "sem pedaço de imagem";
    }
    mtmd_input_chunks_free(chunks);
    mtmd_bitmap_free(bmp);
    return ok;
}

}  // namespace jev
