#include "jev_gif.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>

namespace jev {

namespace {

struct Box { int a, b; };   // intervalo [a, b) no vetor de amostras

// Corte pela mediana: divide sempre a caixa com o maior eixo (alcance x quantidade de amostras), no eixo mais longo.
std::vector<std::array<uint8_t, 3>> median_cut(std::vector<std::array<uint8_t, 3>> & px, int colors) {
    std::vector<Box> boxes = { { 0, (int) px.size() } };
    auto range = [&](const Box & b, int & axis) {
        int lo[3] = { 255, 255, 255 }, hi[3] = { 0, 0, 0 };
        for (int i = b.a; i < b.b; ++i)
            for (int c = 0; c < 3; ++c) { lo[c] = std::min(lo[c], (int) px[i][c]); hi[c] = std::max(hi[c], (int) px[i][c]); }
        axis = 0;
        for (int c = 1; c < 3; ++c) if (hi[c] - lo[c] > hi[axis] - lo[axis]) axis = c;
        return hi[axis] - lo[axis];
    };
    while ((int) boxes.size() < colors) {
        int best = -1, best_axis = 0;
        double best_score = 0;
        for (int k = 0; k < (int) boxes.size(); ++k) {
            if (boxes[k].b - boxes[k].a < 2) continue;
            int axis = 0;
            const int r = range(boxes[k], axis);
            const double score = (double) r * std::sqrt((double) (boxes[k].b - boxes[k].a));
            if (r > 0 && score > best_score) { best_score = score; best = k; best_axis = axis; }
        }
        if (best < 0) break;
        Box b = boxes[best];
        const int mid = (b.a + b.b) / 2;
        std::nth_element(px.begin() + b.a, px.begin() + mid, px.begin() + b.b,
                         [&](const std::array<uint8_t, 3> & x, const std::array<uint8_t, 3> & y) { return x[best_axis] < y[best_axis]; });
        boxes[best] = { b.a, mid };
        boxes.push_back({ mid, b.b });
    }
    std::vector<std::array<uint8_t, 3>> pal;
    for (const Box & b : boxes) {
        if (b.b <= b.a) continue;
        double s[3] = { 0, 0, 0 };
        for (int i = b.a; i < b.b; ++i) for (int c = 0; c < 3; ++c) s[c] += px[i][c];
        const double n = b.b - b.a;
        pal.push_back({ (uint8_t) (s[0] / n + 0.5), (uint8_t) (s[1] / n + 0.5), (uint8_t) (s[2] / n + 0.5) });
    }
    if (pal.empty()) pal.push_back({ 0, 0, 0 });
    return pal;
}

// Tabela da cor mais próxima por célula de 6 bits por canal, calculada sob demanda.
struct Nearest {
    const std::vector<std::array<uint8_t, 3>> & pal;
    std::vector<int16_t> lut;
    explicit Nearest(const std::vector<std::array<uint8_t, 3>> & p) : pal(p), lut(64 * 64 * 64, -1) {}
    uint8_t operator()(int r, int g, int b) {
        const int key = ((r >> 2) << 12) | ((g >> 2) << 6) | (b >> 2);
        int16_t & v = lut[key];
        if (v < 0) {
            const int cr = (r & ~3) + 2, cg = (g & ~3) + 2, cb = (b & ~3) + 2;
            int best = 0, bd = 1 << 30;
            for (int i = 0; i < (int) pal.size(); ++i) {
                const int dr = cr - pal[i][0], dg = cg - pal[i][1], db = cb - pal[i][2];
                const int d = 2 * dr * dr + 4 * dg * dg + 3 * db * db;   // pesos aproximados da percepção
                if (d < bd) { bd = d; best = i; }
            }
            v = (int16_t) best;
        }
        return (uint8_t) v;
    }
};

struct BitWriter {
    std::vector<uint8_t> bytes;
    uint32_t acc = 0;
    int nbits = 0;
    void put(uint32_t code, int size) {
        acc |= code << nbits;
        nbits += size;
        while (nbits >= 8) { bytes.push_back((uint8_t) (acc & 0xFF)); acc >>= 8; nbits -= 8; }
    }
    void flush() { if (nbits > 0) { bytes.push_back((uint8_t) (acc & 0xFF)); acc = 0; nbits = 0; } }
};

// LZW do GIF com código mínimo de 8 bits; o dicionário é uma árvore (próximo[código][byte]), zerada quando chega a 4095.
void lzw(const std::vector<uint8_t> & idx, std::vector<uint8_t> & out) {
    const int min_size = 8, clear = 1 << min_size, eoi = clear + 1;
    static thread_local std::vector<uint16_t> next;
    next.assign(4096 * 256, 0);
    BitWriter bw;
    int size = min_size + 1, max_code = eoi;
    bw.put((uint32_t) clear, size);
    if (idx.empty()) { bw.put((uint32_t) eoi, size); bw.flush(); }
    else {
        int cur = idx[0];
        for (size_t i = 1; i < idx.size(); ++i) {
            const int c = idx[i];
            const uint16_t n = next[(size_t) cur * 256 + c];
            if (n) { cur = n; continue; }
            bw.put((uint32_t) cur, size);
            next[(size_t) cur * 256 + c] = (uint16_t) ++max_code;
            if (max_code >= (1 << size)) ++size;
            if (max_code == 4095) {
                bw.put((uint32_t) clear, size);
                std::fill(next.begin(), next.end(), 0);
                size = min_size + 1;
                max_code = eoi;
            }
            cur = c;
        }
        bw.put((uint32_t) cur, size);
        bw.put((uint32_t) eoi, size);
        bw.flush();
    }
    out.push_back((uint8_t) min_size);
    for (size_t p = 0; p < bw.bytes.size(); p += 255) {
        const size_t n = std::min<size_t>(255, bw.bytes.size() - p);
        out.push_back((uint8_t) n);
        out.insert(out.end(), bw.bytes.begin() + (long) p, bw.bytes.begin() + (long) (p + n));
    }
    out.push_back(0);
}

void put16(std::vector<uint8_t> & o, int v) { o.push_back((uint8_t) (v & 0xFF)); o.push_back((uint8_t) ((v >> 8) & 0xFF)); }

}  // namespace

bool encode_gif(const GifFrames & f, std::vector<uint8_t> & out, float dither, int keep) {
    out.clear();
    if (f.w <= 0 || f.h <= 0 || f.rgb.empty()) return false;
    const int W = f.w, H = f.h;
    const size_t N = (size_t) W * H;
    for (const auto & fr : f.rgb) if (fr.size() != N * 3) return false;

    // ---- paleta: amostras de até 8 quadros espalhados, 1 a cada 3 pixels ----
    std::vector<std::array<uint8_t, 3>> samples;
    const int nf = (int) f.rgb.size(), take = std::min(nf, 8);
    for (int k = 0; k < take; ++k) {
        const auto & fr = f.rgb[(size_t) k * nf / take];
        for (size_t p = (size_t) (k % 3); p < N; p += 3) samples.push_back({ fr[p * 3], fr[p * 3 + 1], fr[p * 3 + 2] });
    }
    const auto pal = median_cut(samples, 255);   // o índice 255 fica para a transparência
    const int transparent = 255;
    Nearest nearest(pal);

    static const int BAYER[8][8] = {
        { 0, 32, 8, 40, 2, 34, 10, 42 }, { 48, 16, 56, 24, 50, 18, 58, 26 }, { 12, 44, 4, 36, 14, 46, 6, 38 },
        { 60, 28, 52, 20, 62, 30, 54, 22 }, { 3, 35, 11, 43, 1, 33, 9, 41 }, { 51, 19, 59, 27, 49, 17, 57, 25 },
        { 15, 47, 7, 39, 13, 45, 5, 37 }, { 63, 31, 55, 23, 61, 29, 53, 21 } };

    // ---- cabeçalho, paleta global e laço infinito ----
    const char * sig = "GIF89a";
    out.insert(out.end(), sig, sig + 6);
    put16(out, W); put16(out, H);
    out.push_back(0xF7); out.push_back(0); out.push_back(0);          // paleta global de 256 cores
    for (int i = 0; i < 256; ++i) {
        const auto c = i < (int) pal.size() ? pal[i] : std::array<uint8_t, 3>{ 0, 0, 0 };
        out.push_back(c[0]); out.push_back(c[1]); out.push_back(c[2]);
    }
    const uint8_t netscape[] = { 0x21, 0xFF, 0x0B, 'N', 'E', 'T', 'S', 'C', 'A', 'P', 'E', '2', '.', '0', 0x03, 0x01, 0x00, 0x00, 0x00 };
    out.insert(out.end(), netscape, netscape + sizeof(netscape));

    // Tolerância entre quadros: se a cor nova (sem o pontilhado) ainda está a `keep` níveis da que já aparece no pixel,
    // ele fica como está. O pixel vira transparente no quadro seguinte: menos bytes e nada de pontilhado tremendo.
    const int keep2 = 9 * keep * keep;   // a mesma métrica do Nearest (2, 4, 3) com `keep` em cada canal
    std::vector<uint8_t> prev, cur(N), data;
    for (int k = 0; k < nf; ++k) {
        const auto & fr = f.rgb[k];
        for (int y = 0; y < H; ++y)
            for (int x = 0; x < W; ++x) {
                const size_t p = (size_t) y * W + x;
                const float t = ((float) BAYER[y & 7][x & 7] + 0.5f) / 64.f - 0.5f;
                const int off = (int) (t * 2.f * dither);
                const int r = std::min(255, std::max(0, fr[p * 3] + off));
                const int g = std::min(255, std::max(0, fr[p * 3 + 1] + off));
                const int b = std::min(255, std::max(0, fr[p * 3 + 2] + off));
                const uint8_t ni = nearest(r, g, b);
                if (!prev.empty() && ni != prev[p] && keep > 0) {
                    const auto & c = pal[prev[p]];
                    const int dr = fr[p * 3] - c[0], dg = fr[p * 3 + 1] - c[1], db = fr[p * 3 + 2] - c[2];
                    if (2 * dr * dr + 4 * dg * dg + 3 * db * db <= keep2) { cur[p] = prev[p]; continue; }
                }
                cur[p] = ni;
            }
        // retângulo que mudou (o primeiro quadro é inteiro)
        int x0 = 0, y0 = 0, x1 = W - 1, y1 = H - 1;
        if (!prev.empty()) {
            x0 = W; y0 = H; x1 = -1; y1 = -1;
            for (int y = 0; y < H; ++y)
                for (int x = 0; x < W; ++x)
                    if (cur[(size_t) y * W + x] != prev[(size_t) y * W + x]) {
                        x0 = std::min(x0, x); x1 = std::max(x1, x); y0 = std::min(y0, y); y1 = std::max(y1, y);
                    }
            if (x1 < 0) { x0 = 0; y0 = 0; x1 = 0; y1 = 0; }   // nada mudou: um pixel transparente segura o tempo do quadro
        }
        const int rw = x1 - x0 + 1, rh = y1 - y0 + 1;
        std::vector<uint8_t> idx((size_t) rw * rh);
        for (int y = 0; y < rh; ++y)
            for (int x = 0; x < rw; ++x) {
                const size_t p = (size_t) (y0 + y) * W + (x0 + x);
                idx[(size_t) y * rw + x] = (!prev.empty() && cur[p] == prev[p]) ? (uint8_t) transparent : cur[p];
            }
        // controle gráfico: não descartar, com transparência, atraso
        out.push_back(0x21); out.push_back(0xF9); out.push_back(4);
        out.push_back((uint8_t) ((1 << 2) | 1));
        put16(out, f.delay_cs);
        out.push_back((uint8_t) transparent);
        out.push_back(0);
        // descritor da imagem
        out.push_back(0x2C);
        put16(out, x0); put16(out, y0); put16(out, rw); put16(out, rh);
        out.push_back(0);
        data.clear();
        lzw(idx, data);
        out.insert(out.end(), data.begin(), data.end());
        prev = cur;
    }
    out.push_back(0x3B);
    return true;
}

}  // namespace jev
