# Architecture

## Processes

```
┌──────────────── app process ────────────────┐        ┌────────── :lumenjev process ──────────┐
│ Flutter (lib/)                              │        │ LumenJevWorkerService                  │
│   Criar · Editar · Galeria                  │ AIDL   │   liblumenjev.so (native/lumenjev)     │
│   live view of the pass                     │◄──────►│   model resident between images        │
│ Kotlin host (AiHostBridge, ImageEngine)     │        │   events: stage, layer, codes, frames  │
│   method channel  …edgejevification/ai_host │        └────────────────────────────────────────┘
│   event channel   …edgejevification/run_events
│ ModelDownloadService (foreground)           │
└─────────────────────────────────────────────┘
```

- **The interface** is Flutter. It talks to the Kotlin host over one method channel (`ai_host`: catalog, downloads,
  generation, gallery) and receives the live events of a run over an event channel (`run_events`).
- **The engine runs in its own process** (`:lumenjev`), bound over AIDL (`IJevWorker`, `IJevCallback`). The
  model stays loaded between images. If Android kills that process for memory, the run fails with a message and the
  app stays up.
- **Downloads** run in a foreground service: resumable HTTP range requests, SHA-256 computed while streaming, and a
  `.validated` marker per file so a finished file is not hashed again.

## Catalog

There is one card, `jeveration`, with two recipes on the same files: `instant` (the paper's single pass) and `refined`
(two passes: the second one re-decides the half of the codes the head was least sure of). Both are 512 × 512 with
English prompts, and a recipe's `steps` are its passes. The card has two packs: `jeveration-512` (backbone, heads and
LoRA: text to image) and `jeveration-512-edit`, which adds the photo-edit add-on (the vision tower, the decoder's
source branch and the dense heads for the GIFs, 427 MB in all). Files, sizes and hashes live in
`engine/ModelCatalog.kt`; the card the interface shows is built in `engine/catalog/ImageCards.kt` and read by Dart
through `imageCatalogV2`.

## The engine (`native/lumenjev`)

| File | Role |
| --- | --- |
| `src/jev_pipeline.cpp` | the whole run: `generate()` for text to image, `generate_edit()` for a photo, `animate()` for a GIF; timings and events |
| `src/jev_head.cpp` | the 8-block head: backbone states of the 128 decision tokens → logits over the 8192 TA-TiTok codes → 128 codes |
| `src/jev_decoder.cpp` | the TA-TiTok decoder (ViT-L, 24 layers) that turns the codes into 512 × 512 pixels, with the source branch for edits |
| `src/jev_kernels.cpp` | AArch64 kernels for the decoder (attention in fp16, GELU fused with the bias, norm and residual in one pass); `JEV_KERNELS=0` falls back to the ggml graph |
| `src/jev_clip.cpp` | the CLIP ViT-L/14 text tower that conditions the decoder (BPE in `third_party/vocab`) |
| `src/jev_vision.cpp` | the Qwen3.5 vision tower through libmtmd: a 512 × 512 photo becomes 256 tokens |
| `src/jev_dense.cpp` | dense prediction: 432 spatial queries (a 24 × 18 grid over the photo at 768 × 576) and the heads that read depth, surface normals and segmentation from their final states |
| `src/jev_anim.cpp`, `src/jev_gif.cpp` | the three GIF effects, rendered on the CPU from those maps, and a GIF encoder without dependencies (255-color palette, ordered dithering, LZW, endless loop) |
| `lumenjev_jni.cpp` | the JNI surface used by the worker |
| `tools/jev_cli.cpp`, `jev_probe.cpp`, `jev_test.cpp` | command line, backbone timing, parity tests |

**Text to image.** The backbone, Qwen3.5-4B in Q4_K_M with the Jeveration LoRA, runs through llama.cpp in two parts:
the chat-formatted prompt (causal attention), then 128 decision tokens that enter as embeddings (a random state:
masked with probability 0.6, noise σ 0.1) and attend to the prompt and to each other, not causally. The engine reads
their final normed states in embeddings mode; `patches/0001` makes llama.cpp skip the vocabulary head there, which
would otherwise cost 163 GFLOP per pass. The head picks all 128 codes in one decision, and the decoder paints them.
The prompt's KV state is kept, so another seed of the same prompt skips the prompt pass. In the `refined` recipe the
engine then masks the half of the positions the head was least sure of and runs the backbone and the head once more
over them (`rounds = 2`); a third pass adds nothing that the tests could see.

**Patches to llama.cpp** (`native/lumenjev/patches`, applied once by CMake): `0001` skips the vocabulary head in
embeddings mode, lets a caller drop it at load time (`lumenjev.no_lm_head`) and reads the token table on demand; `0002`
adds cache tiles to ggml's repacked matmul and repacks on several threads; `0003` keeps the LoRA adapters in the repack
buffer instead of taking the layers that have one out of it.

**Photo edits.** The prompt becomes `<|im_start|>user\n<|vision_start|>` + the 256 vision tokens of the photo (with
M-RoPE positions) + `<|vision_end|>` + the instruction (`Edit the image: …` for the styles) and the chat tail. The
decoder adds the source branch: a convolution stem over the photo (3 → 64 → 128 → 256 → 1024 channels), a task
embedding (drawing 1, depth 2, colorize 3, styles 4) and a gate every 4 layers. The photo's vision tokens and the
prefix state are cached by a hash of the photo, so another version of the same photo and task skips both.

**GIFs.** The photo, of any size, goes to 768 × 576 and through the vision tower, and the backbone decides 432 spatial
queries in one pass, with no random state. Small heads read depth (Foto 3D, Foco) or surface normals (Luz) from their
final states; the map is assembled at 192 × 144 and a guided filter brings its edges back to the photo's. The engine
then renders 60 frames on the CPU (parallax by relief mapping, a focal plane that travels from near to far, or a light
that circles the scene) and encodes a GIF that loops every 2.4 s. The vision tokens, the photo's prefix and the maps
already decided are kept for the same photo, so another effect on it goes almost straight to the rendering. The tasks
are `gif3d`, `giffocus` and `giflight`; the worker writes `.gif` files, and the gallery, sharing and export treat them
as `image/gif`. *Depth to image* uses the same depth when the photo is an ordinary picture rather than a depth map.

**Callbacks.** The engine reports to a `JevListener` (`onStage`, `onLayer`, `onCodes`, `onFrame`, `onConvert`) that it
looks up by name with `GetMethodID`. R8 would rename those methods in a release build, so `proguard-rules.pro` keeps
them and `tools/check_jni_callbacks.py` checks the built APK.

## Speed

Measured inside the app, in front, on a phone with 4 × Cortex-A78 (2.6 GHz) + 4 × Cortex-A55, CPU only:

| | Time |
| --- | --- |
| load (first image after the app opens) | 8 to 9 s |
| text to image, `instant` | 11 s: backbone 6.3 to 6.5, head 0.5, decoder 4.2 to 4.3; peak memory 3.8 GB |
| text to image, `refined` | 17 s: backbone 11.8 to 11.9 over the two passes, head 0.9, decoder 4.2 to 4.7 |
| first edit of a photo | 30 s: vision 6.6, backbone 18.2, head 0.5, decoder 5.0; peak memory 4.2 GB |
| another version of the same photo and task | 12 s |
| the same two in `refined` | 37 s and 18 s |
| a GIF | first effect on a photo, 56 s: photo 12.9, backbone 39.7, frames 2.3; then *Foco* after *Foto 3D*, 1 s (the same depth), and *Luz*, 23 s (it needs the normals); peak memory 4.4 GB |

What it took to get there:

- **ARM flags.** ggml is built with `armv8.2-a+dotprod+fp16`; without an explicit arch it leaves out both and runs about
  1.8 times slower.
- **Fast cores only.** The worker runs as many threads as there are fast cores, pinned to them, and follows the
  process cpuset when Android moves the app to the background (otherwise four threads end up sharing three cores and a
  run takes minutes).
- **No mmap** for the backbone: on the test phone mmap doubled the resident memory.
- **No animation loops while generating.** A spinning indicator cost 16 to 19 % of the run; the live view updates from
  the engine's events instead.
- **Own kernels where the time was.** The decoder's attention runs in fp16 straight from the qkv projection, with the
  GELU fused with the bias and the norm and the residual in one pass (`jev_kernels.cpp`): 5.6 s to 3.7 s in the command
  line. Cache tiles in the repacked matmul took the head from 0.70 s to 0.43 s, and keeping the LoRA in the repack
  buffer took the backbone from 5.7 s to 5.1 s.
- **Loading only what runs.** llama.cpp loaded the token table a second time as the output matrix of a vocabulary head
  that this engine never uses (497 MiB). Without it, with the token table read on demand and the repack on four
  threads, the load went from 13 s to 4.5 s in the command line (8 to 9 s in the app) and the engine uses 1 GB less.
- **Nothing in front of the app.** A system dialog over the app is enough for Android to take the fast cores away:
  with the notification-permission dialog up, a first image took almost two minutes. The app asks for that permission
  when a model download starts, never when a generation does.

## The live view

Events arrive in Dart as a `RunSession` (`lib/core/engine/`): the stages (text, think, decide, paint), how much each of
the 32 backbone layers changed the decision tokens and how sure the head is, the 128 chosen codes as a grid colored by
a fixed PCA of the codebook, and decoder previews layer by layer (normalized luminance with a hint of color; the real
colors only arrive with the final image). In the `refined` recipe the second pass shows as a review of the first one:
the positions being decided again, and the head's confidence before and after. For a GIF the grid is the 432 dense
queries (24 × 18), the head's reading is the depth (or the normals) of each cell on the engine's color ramp, and the
frames are the GIF's own, one every tenth of the loop; the finished GIF plays in place of the image. Another effect that
needs a map the engine already decided for the same photo sends no layers and no head: the run goes from the photo
straight to the frames, and the summary says the depth (or the relief) was already read.
