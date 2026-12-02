# Architecture

## Processes

```
┌──────────────── app process ────────────────┐        ┌────────── :lumenjev process ──────────┐
│ Flutter (lib/)                              │        │ LumenJevWorkerService                  │
│   Criar · Editar · Galeria · Modelos        │ AIDL   │   liblumenjev.so (native/lumenjev)     │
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

There is one card, `jeveration`, with one recipe, `instant` (one pass, 512 × 512, English prompts). It has two packs:
`jeveration-512` (backbone, heads and LoRA: text to image) and `jeveration-512-edit`, which adds the photo-edit add-on
(the vision tower and the decoder's source branch). Files, sizes and hashes live in `engine/ModelCatalog.kt`; the card
the interface shows is built in `engine/catalog/ImageCards.kt` and read by Dart through `imageCatalogV2`.

## The engine (`native/lumenjev`)

| File | Role |
| --- | --- |
| `src/jev_pipeline.cpp` | the whole run: `generate()` for text to image, `generate_edit()` for a photo; timings and events |
| `src/jev_head.cpp` | the 8-block head: backbone states of the 128 decision tokens → logits over the 8192 TA-TiTok codes → 128 codes |
| `src/jev_decoder.cpp` | the TA-TiTok decoder (ViT-L, 24 layers) that turns the codes into 512 × 512 pixels, with the source branch for edits |
| `src/jev_clip.cpp` | the CLIP ViT-L/14 text tower that conditions the decoder (BPE in `third_party/vocab`) |
| `src/jev_vision.cpp` | the Qwen3.5 vision tower through libmtmd: a 512 × 512 photo becomes 256 tokens |
| `lumenjev_jni.cpp` | the JNI surface used by the worker |
| `tools/jev_cli.cpp`, `jev_probe.cpp`, `jev_test.cpp` | command line, backbone timing, parity tests |

**Text to image.** The backbone, Qwen3.5-4B in Q4_K_M with the Jeveration LoRA, runs through llama.cpp in two parts:
the chat-formatted prompt (causal attention), then 128 decision tokens that enter as embeddings (a random state:
masked with probability 0.6, noise σ 0.1) and attend to the prompt and to each other, not causally. The engine reads
their final normed states in embeddings mode; `patches/0001` makes llama.cpp skip the vocabulary head there, which
would otherwise cost 163 GFLOP per pass. The head picks all 128 codes in one decision, and the decoder paints them.
The prompt's KV state is kept, so another seed of the same prompt skips the prompt pass.

**Photo edits.** The prompt becomes `<|im_start|>user\n<|vision_start|>` + the 256 vision tokens of the photo (with
M-RoPE positions) + `<|vision_end|>` + the instruction (`Edit the image: …` for the styles) and the chat tail. The
decoder adds the source branch: a convolution stem over the photo (3 → 64 → 128 → 256 → 1024 channels), a task
embedding (drawing 1, depth 2, colorize 3, styles 4) and a gate every 4 layers. The photo's vision tokens and the
prefix state are cached by a hash of the photo, so another version of the same photo and task skips both.

**Callbacks.** The engine reports to a `JevListener` (`onStage`, `onLayer`, `onCodes`, `onFrame`, `onConvert`) that it
looks up by name with `GetMethodID`. R8 would rename those methods in a release build, so `proguard-rules.pro` keeps
them and `tools/check_jni_callbacks.py` checks the built APK.

## Speed

Measured inside the app, in front, on a phone with 4 × Cortex-A78 (2.6 GHz) + 4 × Cortex-A55, CPU only:

| | Time |
| --- | --- |
| load (first image after the app opens) | ~13 s |
| text to image | 14.4 s: backbone 7.7, head 0.7, decoder 5.9; peak memory 4.9 GB |
| first edit of a photo | 35 to 37 s: vision 6.4 to 6.8, backbone 20.4 to 21.9, head 0.7 to 0.9, decoder 7.0 to 7.3 |
| another version of the same photo and task | ~16 s |

What it took to get there:

- **ARM flags.** ggml is built with `armv8.2-a+dotprod+fp16`; without an explicit arch it leaves out both and runs about
  1.8 times slower.
- **Fast cores only.** The worker runs as many threads as there are fast cores, pinned to them, and follows the
  process cpuset when Android moves the app to the background (otherwise four threads end up sharing three cores and a
  run takes minutes).
- **No mmap** for the backbone: on the test phone mmap doubled the resident memory.
- **No animation loops while generating.** A spinning indicator cost 16 to 19 % of the run; the live view updates from
  the engine's events instead.

## The live view

Events arrive in Dart as a `RunSession` (`lib/core/engine/`): the stages (text, think, decide, paint), how much each of
the 32 backbone layers changed the decision tokens and how sure the head is, the 128 chosen codes as a grid colored by
a fixed PCA of the codebook, and decoder previews layer by layer (normalized luminance with a hint of color; the real
colors only arrive with the final image).
