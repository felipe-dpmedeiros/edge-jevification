<p align="center"><img src="assets/branding/edge_jevification_icon.png" width="112" alt="Edge Jevification icon"></p>

# Edge Jevification

Image generation and photo edits that run entirely on an Android phone, with
[Jeveration](https://arxiv.org/abs/2611.24738): a frozen Qwen3.5-4B decides all 128 tokens of a 512 × 512
image at once, so there are no diffusion steps, just **one forward pass**. On a phone CPU that is about
11 seconds per image. Nothing leaves the phone: the internet is only used to download the models.

**[Download the APK](https://github.com/felipe-dpmedeiros/edge-jevification/releases/latest)** for arm64 phones with
Android 11 or newer and 8 GB of RAM or more. The app fetches its models (4.3 GB) the first time you open it.

The app is available in Brazilian Portuguese, English, and Spanish. It follows your phone's language (English for any other) until you pick one in **Settings → App language**.

*Em português: veja o [resumo](#em-português) no fim.*

<p align="center"><img src="docs/images/samples.jpg" width="720" alt="Six 512 × 512 images made by the engine: a pine tree on a small island at dawn, a small dragon in a teacup, a pizza in front of a wood oven, a lion at sunset, an old man by a window, a bowl of ramen"></p>
<p align="center"><sub>Text to image with the engine in this repository: 512 × 512, one pass each.</sub></p>

## What it does

- **Criar** (text to image). An English prompt becomes a 512 × 512 image in about 11 s on a phone with four
  Cortex-A78 cores (backbone 6.4 s, head 0.5 s, decoder 4.3 s), plus about 8 s to load the model the first
  time. A second mode, *Refinado*, runs one more pass over the half of the image tokens the model was least
  sure of, which fixes hands, legs and duplicated animals, and takes about 17 s.
- **Editar** (photo edits). The six image-to-image tasks of the Jeveration checkpoint: anime, Ghibli,
  watercolor and colorize work on any photo, without a prompt; *drawing to image* (white lines on black) and
  *depth to image* (an ordinary photo, whose depth the model reads first, or a depth map where light is near)
  take a short English caption. The first edit of a photo takes about 30 s; another version of the same photo
  and task, about 12 s.
- **Animated GIFs** (also in Editar). Three effects made from the depth and surface normals that the
  checkpoint's dense heads read in a photo: *Foto 3D* (the camera drifts and what is near moves more than the
  background), *Foco* (the focus travels from near to far and back) and *Luz* (a light circles the scene and
  follows its relief). Each one is a looping 512 × 512 GIF of 2.4 s. The first effect on a photo takes about
  56 s, because the model reads the photo and decides its depth; after *Foto 3D*, *Foco* reuses that depth
  and takes about 1 s, and *Luz*, which needs the surface normals, about 23 s.
- **The model at work.** While it runs, the screen shows the pass itself: the 32 backbone layers thinking,
  the 128 decision tokens and how sure the head is of each one, and the 24 decoder layers painting the
  picture. For a GIF, the 432 dense queries (one per patch of the photo), the depth the head reads, and the
  frames of the loop.
- **Galeria.** Every image keeps its prompt, seed and timings, and GIFs play in place; export to
  *Pictures/EdgeJevification* or share.
- **Modelos.** The app downloads the models itself, checks their SHA-256 and can delete them again. With a
  single model there is no Modelos tab: its page (download, cancel, remove) opens from *Criar › model ›
  Detalhes do modelo*, and the tab appears by itself when the catalog gets a second model.

## Requirements

- An arm64 phone with Android 11 or newer and 8 GB of RAM or more: the engine peaks at about 3.8 GB
  (4.2 GB while editing, 4.4 GB while animating).
- 4.3 GB of free storage for text to image, 427 MB more for photo edits and GIFs.
- Nothing else. The engine runs on the CPU (the fast cores, ARMv8.2 with dotprod and fp16); no GPU or NPU is
  needed.

## Download

Get `edge-jevification-vX.Y.Z-arm64.apk` from the [Releases](https://github.com/felipe-dpmedeiros/edge-jevification/releases/latest)
page and install it. Android asks you to allow installs from your browser or file manager, and Play Protect may
offer to scan the app, as it does for any app that does not come from Google Play. The app downloads the models
from Hugging Face the first time you use it: the Qwen3.5-4B backbone as published, and the Jeveration weights
converted for ggml from [felipedpm/Jeveration-GGUF](https://huggingface.co/felipedpm/Jeveration-GGUF). Every release is built and signed by this repository's
[Release workflow](.github/workflows/release.yml); [SECURITY.md](SECURITY.md) shows how to verify an APK and how
to report a vulnerability.

## How it works

```
prompt ─► Qwen3.5-4B (Q4_K_M) + Jeveration LoRA ─► 8-block head ─► 128 TA-TiTok codes ─► ViT-L decoder ─► 512 × 512
          llama.cpp: prompt + 128 decision tokens    one decision     (codebook of 8192)     24 layers + CLIP text
```

The backbone reads the prompt and 128 decision tokens that see each other (not causally), the head turns
their states into 128 image codes in a single decision, and the TA-TiTok decoder paints the picture. For an
edit, the photo also goes through the Qwen3.5 vision tower (256 tokens) and a source branch of the decoder.
For a GIF, the backbone decides 432 dense queries instead, one per patch of the photo, small heads read depth
and surface normals from them, and the engine renders the frames and encodes the GIF on the CPU.
The engine is C++ on top of [llama.cpp](https://github.com/ggml-org/llama.cpp) and ggml, and runs in its own
process so that a crash or an out-of-memory kill never takes the interface down.
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) has the details.

## Build

```sh
git clone --recursive https://github.com/felipe-dpmedeiros/edge-jevification.git
cd edge-jevification
flutter pub get
flutter build apk --release --target-platform android-arm64
```

You need Flutter 3.32 or newer, the Android SDK with NDK 27.0.12077973 and CMake 3.22.1, and JDK 17 for
Gradle. Gradle builds the engine (`liblumenjev.so`) from source; the first build also compiles llama.cpp and
takes a few minutes. [docs/BUILDING.md](docs/BUILDING.md) covers the emulator, the command-line tools, the
tests and how to convert the weights yourself; [docs/RELEASING.md](docs/RELEASING.md) covers signing and
publishing a release.

## Repository

| Path | What |
| --- | --- |
| `lib/` | Flutter interface: Criar, Editar, Galeria (and Modelos once the catalog has a second model), the live view of the pass |
| `android/` | Kotlin host: platform channels, the download service, the `:lumenjev` worker process |
| `native/lumenjev/` | the C++ engine (backbone driver, head, decoder, CLIP text, vision) and its JNI |
| `native/third_party/llama.cpp/` | llama.cpp v1.1.0, as a git submodule |
| `tools/` | weight converter, PyTorch reference for the parity tests, phone runner, brand generator |
| `test/` | Flutter tests; the Kotlin tests are in `android/app/src/test` |

## Limits

- Prompts in English, one fixed size (512 × 512), one image per pass.
- *Drawing to image* expects the drawing itself (white lines on black); the annotator that makes one from a
  photo is not ported.
- The depth the model reads is at its best indoors and with a subject in front of a background. Outdoors it
  tends to come out as if the scene were a room (the paper evaluates the dense heads on NYUv2, an indoor
  dataset), and *Foto 3D*, *Foco* and *depth to image* from a photo inherit that.
- The vision tower runs through llama.cpp's preprocessing and was not compared tensor by tensor with the
  Hugging Face implementation.

## License

Apache License 2.0 (`LICENSE`, `NOTICE`). Jeveration and its weights are Apache-2.0 as well; the other
components and the models the app downloads are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Jeveration is the work of its authors; this project only ports it to phones. If you use it, cite the paper:

```bibtex
@article{liu2026jeveration,
  title   = {Jeveration: System One Models Now Generate},
  author  = {Liu, Yuhe and Li, Qi and Zhang, Shihua and Wang, Xinchao},
  journal = {arXiv preprint arXiv:2611.24738},
  year    = {2026}
}
```

## Em português

A interface está disponível em português do Brasil, inglês e espanhol. Ela segue o idioma do celular (inglês para qualquer outro) até você escolher um em **Ajustes → Idioma do app**.

O Edge Jevification gera imagens e edita fotos no próprio celular Android com o Jeveration: uma passada só,
sem passos de difusão, cerca de 11 s por imagem na CPU de um celular com quatro núcleos Cortex-A78. A aba
**Criar** transforma uma descrição em inglês numa imagem de 512 × 512; a aba **Editar** aplica a uma foto uma das
seis tarefas do modelo (anime, Ghibli, aquarela, colorir, desenho para imagem e profundidade para imagem) ou faz
dela um GIF animado a partir da profundidade que o modelo lê na foto: Foto 3D, Foco ou Luz. Durante a geração a
tela mostra o modelo trabalhando, camada por camada. Tudo fica no aparelho; a internet só baixa os modelos
(4,3 GB, mais 427 MB para editar e animar). Para instalar, baixe o APK da página de
[Releases](https://github.com/felipe-dpmedeiros/edge-jevification/releases/latest); para compilar, veja
[docs/BUILDING.md](docs/BUILDING.md).
