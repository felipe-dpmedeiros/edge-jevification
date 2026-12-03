/// O catálogo v2 que o host manda, para testes de widget e de controlador.
///
/// O app só tem o cartão do Jeveration: as receitas `instant` (uma passada) e `refined` (duas),
/// as duas a 512 × 512 e com os mesmos arquivos, e o complemento `vision` (torre de visão, ramo
/// da foto e cabeças densas), que liga a edição de fotos e os GIFs animados. Ids, textos,
/// arquivos e bytes espelham `ImageCards.kt`, `CatalogV2.kt` e `ModelCatalog.kt`.
library;

/// Só texto para imagem.
const jevPack = 'jeveration-512';

/// Texto para imagem e edição de fotos (com o complemento `vision`).
const jevEditPack = 'jeveration-512-edit';

const jevBackboneBytes = 2740937888;
const jevLoraBytes = 518089568;
const jevHeadsBytes = 1025666592;
const jevVisionBytes = 366894560;
const jevSourceBytes = 18361888;
const jevDenseBytes = 42213632;

/// O que o pacote de texto para imagem ocupa (4,28 GB).
const jevBaseBytes = jevBackboneBytes + jevLoraBytes + jevHeadsBytes;

/// O complemento "Editar fotos" (427 MB).
const jevAddOnBytes = jevVisionBytes + jevSourceBytes + jevDenseBytes;

/// O pacote com edição (4,71 GB).
const jevEditBytes = jevBaseBytes + jevAddOnBytes;

/// Segundos de referência de cada modo a 512 px (`referenceSeconds` das receitas).
const jevInstantSeconds = 11;
const jevRefinedSeconds = 17;

const _repo = 'felipedpm/Jeveration-GGUF';
const _weightsRevision = '218ebd49ec606eea9f1940dfe1386c75f2967ef3';

/// O commit do mesmo repositório que trouxe as cabeças densas.
const _denseRevision = 'cf3dbf7ca3a6992a1546c8c7f721b4b733527020';

Map<String, Object?> _component(
  String kind,
  String label,
  String repo,
  String file,
  String revision,
  int bytes, {
  required bool ready,
  String role = 'base',
}) => {
  'kind': kind,
  'label': label,
  'repo': repo,
  'file': file,
  'revision': revision,
  'bytes': bytes,
  'ready': ready,
  'roles': [role],
  'sharedWith': <String>[],
};

/// Uma combinação instalável. O que já está no aparelho conta como presente; o pacote que o
/// serviço baixa tem 42% do que falta em arquivo parcial.
Map<String, Object?> _variant(
  String packId, {
  required String recipe,
  required List<String> addOns,
  required List<String> capabilities,
  required int total,
  required int present,
  required bool downloading,
}) {
  final missing = total - present;
  final partial = downloading ? (missing * 0.42).round() : 0;
  return {
    'recipe': recipe,
    'encoder': 'default',
    'precision': 'q4_0',
    'addOns': addOns,
    'packId': packId,
    'installed': missing == 0,
    'installing': downloading,
    'totalBytes': total,
    'missingBytes': missing - partial,
    'progress': (present + partial) / total,
    'capabilities': capabilities,
  };
}

Map<String, Object?> _alias({List<String> addOns = const []}) => {
  'card': 'jeveration',
  'recipe': 'instant',
  'encoder': 'default',
  'precision': 'q4_0',
  'addOns': addOns,
};

/// [installed] são ids de pacote completos no aparelho ([jevEditPack] inclui o de texto para
/// imagem, como no aparelho: os arquivos são os mesmos); [downloading] é o que o serviço baixa.
/// O catálogo com [extra] cartões além do Jeveration (cópias dele com outro id), para o que só
/// existe quando há mais de um modelo.
Map<Object?, Object?> catalogFixtureWithExtraCards(
  int extra, {
  Set<String> installed = const {},
}) {
  final map = catalogFixture(installed: installed);
  final cards = (map['cards'] as List).cast<Map<Object?, Object?>>();
  return {
    ...map,
    'cards': [
      ...cards,
      for (var index = 0; index < extra; index++)
        {
          ...cards.first,
          'id': 'outro-$index',
          'name': 'Outro modelo $index',
          'shortName': 'Outro $index',
        },
    ],
  };
}

Map<Object?, Object?> catalogFixture({
  Set<String> installed = const {},
  String? downloading,
  int freeStorageBytes = 20000000000,
}) {
  final baseReady =
      installed.contains(jevPack) || installed.contains(jevEditPack);
  final addOnReady = installed.contains(jevEditPack);
  // Os dois modos rodam com os mesmos arquivos: cada pacote aparece uma vez por receita.
  Map<String, Object?> plainOf(String recipe) => _variant(
    jevPack,
    recipe: recipe,
    addOns: const [],
    capabilities: const ['text_to_image'],
    total: jevBaseBytes,
    present: baseReady ? jevBaseBytes : 0,
    downloading: downloading == jevPack,
  );
  Map<String, Object?> editOf(String recipe) => _variant(
    jevEditPack,
    recipe: recipe,
    addOns: const ['vision'],
    capabilities: const ['text_to_image', 'reference_edit'],
    total: jevEditBytes,
    present: (baseReady ? jevBaseBytes : 0) + (addOnReady ? jevAddOnBytes : 0),
    downloading: downloading == jevEditPack,
  );
  final base = plainOf('instant');
  final edit = editOf('instant');
  final downloaded = switch (downloading) {
    jevPack => base,
    jevEditPack => edit,
    _ => null,
  };
  return {
    'version': 2,
    'freeStorageBytes': freeStorageBytes,
    'download': downloaded == null
        ? null
        : {
            'packId': downloading,
            'phase': 'downloading',
            'downloadedBytes':
                ((downloaded['progress'] as double) *
                        (downloaded['totalBytes'] as int))
                    .round(),
            'bytesPerSecond': 12500000,
            'error': null,
          },
    'aliases': {
      jevPack: _alias(),
      jevEditPack: _alias(addOns: const ['vision']),
    },
    'cards': [
      {
        'id': 'jeveration',
        'name': 'Jeveration',
        'role': 'fast',
        'status': 'recommended',
        'summary':
            'Imagem de 512 px em ~$jevInstantSeconds s, prompts em inglês. Sem passos de '
            'difusão: dá para ver o modelo pensando, escolhendo e pintando. O modo Refinado '
            'revê a escolha numa segunda passada.',
        'family': 'jeveration',
        'custom': false,
        'license': {
          'name': 'Apache-2.0',
          'commercial': 'yes',
          'note':
              'Pesos do Jeveration e backbone Qwen3.5-4B sob Apache-2.0. Qualidade de '
              'rascunho; entende só inglês.',
          'attribution': null,
        },
        'capabilities': const ['text_to_image'],
        'sizes': const [512],
        'defaultResolution': 512,
        'recipes': [
          {
            'id': 'instant',
            'label': 'Instantâneo',
            'summary':
                'Uma passada: 32 camadas pensam, uma cabeça escolhe 128 códigos, 24 camadas '
                'pintam. Sem passos, CFG ou prompt negativo.',
            'kind': 'distilled',
            'steps': 1,
            'maxSteps': 1,
            'locked': true,
            'status': 'available',
            'precisions': const ['q4_0'],
            'precisionNotes': const <String, String>{},
            'referenceSeconds': const {'512': jevInstantSeconds},
          },
          {
            'id': 'refined',
            'label': 'Refinado',
            'summary':
                'Duas passadas: o modelo revê a metade dos códigos de que tinha menos certeza e '
                'decide de novo. Acerta mais a estrutura (mãos, bichos, objetos).',
            'kind': 'quality',
            'steps': 2,
            'maxSteps': 2,
            'locked': true,
            'status': 'available',
            'precisions': const ['q4_0'],
            'precisionNotes': const <String, String>{},
            'referenceSeconds': const {'512': jevRefinedSeconds},
          },
        ],
        'encoders': [
          {
            'id': 'default',
            'label': 'Padrão',
            'summary': 'O encoder oficial do modelo.',
          },
        ],
        'addOns': [
          {
            'id': 'vision',
            'label': 'Editar fotos',
            'summary':
                'Torre de visão do Qwen3.5-4B: anime, Ghibli, aquarela e colorir a partir de '
                'uma foto, desenho ou profundidade virando imagem, e GIFs animados da foto '
                '(Foto 3D, Foco e Luz).',
            'bytes': jevAddOnBytes,
            'unlocks': const ['reference_edit'],
          },
        ],
        'variants': [base, plainOf('refined'), edit, editOf('refined')],
        'components': [
          _component(
            'TEXT_ENCODER',
            'Backbone (Qwen3.5-4B)',
            'unsloth/Qwen3.5-4B-GGUF',
            'Qwen3.5-4B-Q4_K_M.gguf',
            'e87f176479d0855a907a41277aca2f8ee7a09523',
            jevBackboneBytes,
            ready: baseReady,
          ),
          _component(
            'LORA',
            'Adaptador LoRA',
            _repo,
            'jev-lora.gguf',
            _weightsRevision,
            jevLoraBytes,
            ready: baseReady,
          ),
          _component(
            'CHECKPOINT',
            'Cabeça e decodificador',
            _repo,
            'jev-heads.gguf',
            _weightsRevision,
            jevHeadsBytes,
            ready: baseReady,
          ),
          _component(
            'TEXT_ENCODER_VISION',
            'Torre de visão',
            'ggml-org/Qwen3.5-4B-GGUF',
            'mmproj-Qwen3.5-4B-Q8_0.gguf',
            '8d43d974efc48399cb58957ad49c8b26bf5a109c',
            jevVisionBytes,
            ready: addOnReady,
            role: 'addOn:vision',
          ),
          _component(
            'DECODER_SOURCE',
            'Ramo da foto (edição)',
            _repo,
            'jev-source.gguf',
            _weightsRevision,
            jevSourceBytes,
            ready: addOnReady,
            role: 'addOn:vision',
          ),
          _component(
            'DENSE_HEADS',
            'Profundidade e normais (GIFs)',
            _repo,
            'jev-dense.gguf',
            _denseRevision,
            jevDenseBytes,
            ready: addOnReady,
            role: 'addOn:vision',
          ),
        ],
      },
    ],
  };
}
