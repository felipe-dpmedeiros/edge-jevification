# Third-party notices

Edge Jevification is released under the Apache License 2.0 (`LICENSE`, `NOTICE`). It builds on the
components below, which keep their own licenses.

## Code in this repository or linked into the app

| Component | Where | License |
| --- | --- | --- |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) and ggml, v1.1.0 (`1715275`) | git submodule `native/third_party/llama.cpp`, with the patch in `native/lumenjev/patches/` applied at build time; linked statically into `liblumenjev.so` (including libmtmd for the vision tower) | MIT, Copyright (c) 2023-2026 The ggml authors |
| [stb_image](https://github.com/nothings/stb) | vendored by llama.cpp (`vendor/stb`), decodes the photos to edit | Public domain or MIT, at your choice |
| [Jeveration](https://github.com/Carol-lyh/Jeveration) | the engine in `native/lumenjev` ports its model code to C++/ggml; `tools/jev_ref_export.py` copies its PyTorch modules for the parity tests | Apache-2.0, Copyright 2026 The Jeveration Authors (see `NOTICE`) |
| [TA-TiTok](https://github.com/bytedance/1d-tokenizer) (1d-tokenizer) | `native/lumenjev/src/jev_decoder.cpp` follows its `TATiTokDecoder`; `tools/jev_ref_export.py` includes a copy of `blocks.py` | Apache-2.0, Copyright (2024) Bytedance Ltd. and/or its affiliates |
| OpenAI [CLIP](https://github.com/openai/CLIP) BPE vocabulary | `native/lumenjev/third_party/vocab/clip_merges.hpp`: the merges of `bpe_simple_vocab_16e6.txt` as a C++ array, in the layout used by [stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp) | MIT, Copyright (c) 2021 OpenAI; stable-diffusion.cpp: MIT, Copyright (c) 2023 leejet |
| Flutter and the Dart packages in `pubspec.yaml` (shared_preferences) | the app | BSD-3-Clause |
| AndroidX ExifInterface, Kotlin standard library | the app | Apache-2.0 |

The app lists the licenses of Flutter and its packages under **Ajustes › Licenças**.

## Model weights the app downloads (not in this repository)

The app downloads each file on the phone, checks its SHA-256 and keeps it in its private storage. The
sizes and hashes are pinned in `android/app/src/main/kotlin/io/github/felipedpmedeiros/edgejevification/engine/ModelCatalog.kt`.

| File | Source | License |
| --- | --- | --- |
| `Qwen3.5-4B-Q4_K_M.gguf`, 2.74 GB | [unsloth/Qwen3.5-4B-GGUF](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF), revision `e87f1764`: a GGUF of [Qwen/Qwen3.5-4B](https://huggingface.co/Qwen/Qwen3.5-4B), the frozen backbone | Apache-2.0 |
| `mmproj-Qwen3.5-4B-Q8_0.gguf`, 367 MB (photo edits only) | [ggml-org/Qwen3.5-4B-GGUF](https://huggingface.co/ggml-org/Qwen3.5-4B-GGUF), revision `8d43d974`: the vision tower of Qwen3.5-4B | Apache-2.0 |
| `jev-heads.gguf`, 1.03 GB | [felipedpm/Jeveration-GGUF](https://huggingface.co/felipedpm/Jeveration-GGUF), revision `218ebd49`, converted with `tools/jev_convert.py` from [linlinlinlinsdada/Jeveration](https://huggingface.co/linlinlinlinsdada/Jeveration) (`jeveration.pt`, `decoder512.pt`), the TA-TiTok codebook ([turkeyju/tokenizer_tatitok_bl128_vq](https://huggingface.co/turkeyju/tokenizer_tatitok_bl128_vq)) and the CLIP ViT-L/14-336 text tower ([timm/vit_large_patch14_clip_336.openai](https://huggingface.co/timm/vit_large_patch14_clip_336.openai)) | Apache-2.0 (all four sources) |
| `jev-lora.gguf`, 518 MB | the same repository: the LoRA of `jeveration.pt` in Q8_0 | Apache-2.0 |
| `jev-source.gguf`, 18 MB (photo edits only) | the same repository: the source branch of `source_decoder512.pt` | Apache-2.0 |
| `jev-dense.gguf`, 42 MB (photo edits only: the GIFs and depth to image) | the same repository, in a later revision: the dense heads of `jeveration.pt` (depth, surface normals, segmentation) and its 432 spatial queries | Apache-2.0 |

The converted files hold the weights of their sources, converted for ggml (most tensors quantized to
Q8_0) and renamed; nothing was trained or fine-tuned here. The model card of
[felipedpm/Jeveration-GGUF](https://huggingface.co/felipedpm/Jeveration-GGUF) credits the original authors and
lists what changed; `docs/BUILDING.md` shows how to convert the files yourself instead of downloading them.

## Paper

Yuhe Liu, Qi Li, Shihua Zhang, Xinchao Wang. *Jeveration: System One Models Now Generate.*
arXiv:2611.24738, 2026. <https://arxiv.org/abs/2611.24738>
