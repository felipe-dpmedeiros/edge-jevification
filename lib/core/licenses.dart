import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The licenses of what the APK carries besides Flutter's own packages, for Ajustes › Licenças.
/// Flutter lists its packages by itself; the engine's code and the models come from here.
/// The texts are in assets/licenses/ (THIRD_PARTY_NOTICES.md in the repository says what each covers).
void registerThirdPartyLicenses() {
  LicenseRegistry.addLicense(_entries);
}

const _apache = 'assets/licenses/apache-2.0.txt';

const _sources = <(List<String>, String, String?)>[
  (['llama.cpp', 'ggml'], 'assets/licenses/llama.cpp.txt', null),
  (['stb_image'], 'assets/licenses/stb.txt', null),
  (['CLIP (OpenAI): BPE vocabulary'], 'assets/licenses/openai-clip.txt', null),
  (['stable-diffusion.cpp: layout of the CLIP vocabulary'], 'assets/licenses/stable-diffusion.cpp.txt', null),
  (
    ['Jeveration'],
    _apache,
    'Jeveration, Copyright 2026 The Jeveration Authors. The engine of this app is a port of its model '
        'code, and the app downloads its weights (converted for ggml). arXiv:2611.24738.',
  ),
  (
    ['TA-TiTok (1d-tokenizer)'],
    _apache,
    'Copyright (2024) Bytedance Ltd. and/or its affiliates. The decoder of the engine follows its '
        'TATiTokDecoder; the codebook comes from turkeyju/tokenizer_tatitok_bl128_vq.',
  ),
  (
    ['Qwen3.5-4B'],
    _apache,
    'The backbone (Qwen/Qwen3.5-4B), downloaded as a GGUF from unsloth/Qwen3.5-4B-GGUF, and its vision '
        'tower, from ggml-org/Qwen3.5-4B-GGUF.',
  ),
  (
    ['CLIP ViT-L/14-336 text tower'],
    _apache,
    'timm/vit_large_patch14_clip_336.openai (OpenAI CLIP weights), part of the decoder files the app downloads.',
  ),
];

Stream<LicenseEntry> _entries() async* {
  for (final (packages, asset, preface) in _sources) {
    final text = await rootBundle.loadString(asset);
    yield LicenseEntryWithLineBreaks(
      packages,
      preface == null ? text : '$preface\n\n$text',
    );
  }
}
