#include "jev_clip.h"

#include <algorithm>
#include <cstring>

// Dados do BPE do CLIP (as 48894 fusões do bpe_simple_vocab_16e6 da OpenAI, MIT), reaproveitados do fork do sd.cpp.
#include "vocab/clip_merges.hpp"

namespace jev {

// ------------------------------------------------------------------------------------------------ tokenizador

static void utf8_append(std::string & s, uint32_t cp) {
    if (cp < 0x80) s += (char) cp;
    else if (cp < 0x800) { s += (char) (0xC0 | (cp >> 6)); s += (char) (0x80 | (cp & 0x3F)); }
    else if (cp < 0x10000) { s += (char) (0xE0 | (cp >> 12)); s += (char) (0x80 | ((cp >> 6) & 0x3F)); s += (char) (0x80 | (cp & 0x3F)); }
    else { s += (char) (0xF0 | (cp >> 18)); s += (char) (0x80 | ((cp >> 12) & 0x3F)); s += (char) (0x80 | ((cp >> 6) & 0x3F)); s += (char) (0x80 | (cp & 0x3F)); }
}

// Divide em caracteres UTF-8 (cada elemento é a sequência de bytes de um ponto de código).
static std::vector<std::string> utf8_chars(const std::string & s) {
    std::vector<std::string> out;
    for (size_t i = 0; i < s.size();) {
        const unsigned char c = (unsigned char) s[i];
        const size_t n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
        out.push_back(s.substr(i, n));
        i += n;
    }
    return out;
}

enum CharClass { CC_SPACE, CC_LETTER, CC_NUMBER, CC_OTHER };

static CharClass classify(const std::string & ch) {
    const unsigned char c = (unsigned char) ch[0];
    if (c < 0x80) {
        if (c == ' ' || (c >= 9 && c <= 13)) return CC_SPACE;
        if (c >= '0' && c <= '9') return CC_NUMBER;
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) return CC_LETTER;
        return CC_OTHER;
    }
    if (ch == "\xC2\xA0" || ch == "\xE3\x80\x80" || (ch.size() == 3 && ch[0] == '\xE2' && ch[1] == '\x80' && (unsigned char) ch[2] >= 0x80 && (unsigned char) ch[2] <= 0x8A)) return CC_SPACE;
    return CC_LETTER;   // aproximação: o resto fora do ASCII conta como letra
}

ClipTokenizer::ClipTokenizer() {
    // bytes_to_unicode do GPT-2, na mesma ordem do open_clip
    std::vector<int> bs;
    for (int b = '!'; b <= '~'; ++b) bs.push_back(b);
    for (int b = 0xA1; b <= 0xAC; ++b) bs.push_back(b);
    for (int b = 0xAE; b <= 0xFF; ++b) bs.push_back(b);
    std::vector<int> cs = bs;
    int n = 0;
    for (int b = 0; b < 256; ++b) {
        if (std::find(bs.begin(), bs.end(), b) == bs.end()) { bs.push_back(b); cs.push_back(256 + n); ++n; }
    }
    std::vector<std::string> vocab;
    for (size_t i = 0; i < bs.size(); ++i) {
        std::string u;
        utf8_append(u, (uint32_t) cs[i]);
        byte_enc_[bs[i]] = u;
        vocab.push_back(u);
    }
    const size_t base = vocab.size();
    for (size_t i = 0; i < base; ++i) vocab.push_back(vocab[i] + "</w>");

    const std::string merges((const char *) clip_merges_utf8_c_str, sizeof(clip_merges_utf8_c_str));
    size_t pos = merges.find('\n') + 1;   // pula "#version: 0.2"
    int rank = 0;
    while (pos < merges.size() && rank < 49152 - 256 - 2) {
        size_t end = merges.find('\n', pos);
        if (end == std::string::npos) end = merges.size();
        const std::string line = merges.substr(pos, end - pos);
        const size_t sp = line.find(' ');
        if (sp != std::string::npos) {
            const std::string a = line.substr(0, sp), b = line.substr(sp + 1);
            ranks_[{a, b}] = rank++;
            vocab.push_back(a + b);
        }
        pos = end + 1;
    }
    vocab.push_back("<|startoftext|>");
    vocab.push_back("<|endoftext|>");
    for (size_t i = 0; i < vocab.size(); ++i) encoder_[vocab[i]] = (int) i;
}

std::vector<int> ClipTokenizer::bpe(const std::string & mapped) const {
    auto hit = cache_.find(mapped);
    if (hit != cache_.end()) return hit->second;
    std::vector<std::string> word = utf8_chars(mapped);
    word.back() += "</w>";
    while (word.size() > 1) {
        int best = INT32_MAX;
        std::pair<std::string, std::string> bigram;
        for (size_t i = 0; i + 1 < word.size(); ++i) {
            auto it = ranks_.find({word[i], word[i + 1]});
            if (it != ranks_.end() && it->second < best) { best = it->second; bigram = it->first; }
        }
        if (best == INT32_MAX) break;
        std::vector<std::string> nw;
        for (size_t i = 0; i < word.size();) {
            if (i + 1 < word.size() && word[i] == bigram.first && word[i + 1] == bigram.second) { nw.push_back(bigram.first + bigram.second); i += 2; }
            else { nw.push_back(word[i]); ++i; }
        }
        word.swap(nw);
    }
    std::vector<int> ids;
    for (auto & w : word) {
        auto it = encoder_.find(w);
        ids.push_back(it == encoder_.end() ? 49407 : it->second);
    }
    cache_[mapped] = ids;
    return ids;
}

std::vector<int32_t> ClipTokenizer::encode(const std::string & raw) const {
    // whitespace_clean + minúsculas
    std::string text;
    bool prev_space = true;
    for (char c : raw) {
        const unsigned char u = (unsigned char) c;
        const bool sp = (u == ' ' || (u >= 9 && u <= 13));
        if (sp) { if (!prev_space) text += ' '; prev_space = true; continue; }
        prev_space = false;
        text += (u >= 'A' && u <= 'Z') ? (char) (u + 32) : c;
    }
    while (!text.empty() && text.back() == ' ') text.pop_back();

    const std::vector<std::string> ch = utf8_chars(text);
    std::vector<int32_t> out;
    auto emit = [&](const std::string & token) {
        std::string mapped;
        for (unsigned char b : token) mapped += byte_enc_[b];
        for (int id : bpe(mapped)) out.push_back(id);
    };
    for (size_t i = 0; i < ch.size();) {
        const CharClass cc = classify(ch[i]);
        if (cc == CC_SPACE) { ++i; continue; }
        // contrações 's 't 're 've 'm 'll 'd
        if (ch[i] == "'") {
            auto lower = [&](size_t k) { return k < ch.size() ? ch[k] : std::string(); };
            const std::string a = lower(i + 1), b = lower(i + 2);
            size_t take = 0;
            if (a == "s" || a == "t" || a == "m" || a == "d") take = 2;
            else if ((a == "r" && b == "e") || (a == "v" && b == "e") || (a == "l" && b == "l")) take = 3;
            if (take) {
                std::string tok;
                for (size_t k = 0; k < take; ++k) tok += ch[i + k];
                emit(tok);
                i += take;
                continue;
            }
        }
        std::string tok;
        if (cc == CC_LETTER) {
            while (i < ch.size() && classify(ch[i]) == CC_LETTER) tok += ch[i++];
        } else if (cc == CC_NUMBER) {
            tok = ch[i++];
        } else {
            while (i < ch.size() && classify(ch[i]) == CC_OTHER) tok += ch[i++];
        }
        emit(tok);
    }
    return out;
}

std::vector<int32_t> ClipTokenizer::encode77(const std::string & text) const {
    std::vector<int32_t> toks = { 49406 };
    for (int t : encode(text)) toks.push_back(t);
    toks.push_back(49407);
    if ((int) toks.size() > TEXT_LEN) { toks.resize(TEXT_LEN); toks.back() = 49407; }
    toks.resize(TEXT_LEN, 0);   // open_clip preenche com 0
    return toks;
}

// ------------------------------------------------------------------------------------------------ torre de texto

bool ClipText::init(Backend & be, const Model & m) {
    be_ = &be;
    m_ = &m;
    layers_ = (int) m.kv_int("jev.clip.layers", CLIP_LAYERS);
    causal_.assign((size_t) TEXT_LEN * TEXT_LEN, 0.f);
    for (int q = 0; q < TEXT_LEN; ++q)
        for (int k = q + 1; k < TEXT_LEN; ++k) causal_[(size_t) q * TEXT_LEN + k] = -INFINITY;
    return true;
}

bool ClipText::encode(const std::vector<int32_t> & ids, std::vector<float> & out) {
    Graph g(*be_, 2048);
    ggml_context * ctx = g.ctx;
    const Model & m = *m_;

    ggml_tensor * tok = ggml_new_tensor_1d(ctx, GGML_TYPE_I32, TEXT_LEN);
    ggml_set_input(tok);
    ggml_tensor * mask = ggml_new_tensor_2d(ctx, GGML_TYPE_F32, TEXT_LEN, TEXT_LEN);
    ggml_set_input(mask);

    ggml_tensor * x = ggml_get_rows(ctx, m.get("clip.token_embedding.weight"), tok);      // [768, 77]
    x = ggml_add(ctx, x, m.get("clip.positional_embedding"));
    for (int l = 0; l < layers_; ++l) {
        const std::string p = "clip.blocks." + std::to_string(l) + ".";
        ggml_tensor * h = layer_norm(ctx, x, m.get(p + "ln_1.weight"), m.get(p + "ln_1.bias"), 1e-5f);
        ggml_tensor * qkv = linear(ctx, m.get(p + "attn.in_proj_weight"), m.get(p + "attn.in_proj_bias"), h);   // [2304, 77]
        const int d = TEXT_DIM / CLIP_HEADS;
        auto part = [&](int i) {
            ggml_tensor * v = ggml_view_2d(ctx, qkv, TEXT_DIM, TEXT_LEN, qkv->nb[1], (size_t) i * TEXT_DIM * sizeof(float));
            v = ggml_cont(ctx, v);
            v = ggml_reshape_3d(ctx, v, d, CLIP_HEADS, TEXT_LEN);
            return ggml_cont(ctx, ggml_permute(ctx, v, 0, 2, 1, 3));                       // [d, 77, heads]
        };
        ggml_tensor * a = attention(ctx, part(0), part(1), part(2), mask, 1.0f / std::sqrt((float) d), false);
        a = linear(ctx, m.get(p + "attn.out_proj.weight"), m.get(p + "attn.out_proj.bias"), a);
        x = ggml_add(ctx, x, a);
        h = layer_norm(ctx, x, m.get(p + "ln_2.weight"), m.get(p + "ln_2.bias"), 1e-5f);
        h = linear(ctx, m.get(p + "mlp.c_fc.weight"), m.get(p + "mlp.c_fc.bias"), h);
        h = ggml_gelu_quick(ctx, h);                                                       // QuickGELU: o CLIP da OpenAI
        h = linear(ctx, m.get(p + "mlp.c_proj.weight"), m.get(p + "mlp.c_proj.bias"), h);
        x = ggml_add(ctx, x, h);
    }
    x = layer_norm(ctx, x, m.get("clip.ln_final.weight"), m.get("clip.ln_final.bias"), 1e-5f);
    ggml_set_output(x);
    ggml_build_forward_expand(g.gf, x);
    if (!ggml_gallocr_alloc_graph(be_->galloc, g.gf)) return false;
    Graph::set(tok, ids.data(), ids.size() * sizeof(int32_t));
    Graph::set(mask, causal_.data(), causal_.size() * sizeof(float));
    if (ggml_backend_graph_compute(be_->cpu, g.gf) != GGML_STATUS_SUCCESS) return false;
    out.resize((size_t) TEXT_LEN * TEXT_DIM);
    Graph::get(x, out.data(), out.size() * sizeof(float));
    return true;
}

}  // namespace jev
