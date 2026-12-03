import 'package:flutter/services.dart';

import 'prompt_safety.dart';

/// Os efeitos animados do Jeveration (`jevTask`): o motor grava um GIF em laço da foto, e não um
/// PNG.
const jevAnimatedTasks = {'gif3d', 'giffocus', 'giflight'};

/// Um arquivo da galeria que é animação: o GIF de um efeito animado.
bool isAnimatedImagePath(String path) => path.toLowerCase().endsWith('.gif');

class ImageSourceRef {
  const ImageSourceRef.asset(this.value) : kind = 'asset';
  const ImageSourceRef.file(this.value) : kind = 'file';
  const ImageSourceRef.content(this.value) : kind = 'content';

  final String kind;
  final String value;

  Map<String, Object?> toMap() => {'kind': kind, 'value': value};

  factory ImageSourceRef.fromMap(Map<Object?, Object?> map) {
    final kind = map['kind'] as String? ?? 'file';
    final value = (map['value'] ?? map['path']) as String;
    return switch (kind) {
      'asset' => ImageSourceRef.asset(value),
      'content' => ImageSourceRef.content(value),
      _ => ImageSourceRef.file(value),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is ImageSourceRef && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);
}

class DeviceProfile {
  const DeviceProfile({
    required this.model,
    required this.androidVersion,
    required this.memoryGb,
    required this.isPhysical,
    this.soc,
  });

  final String model;
  final String androidVersion;
  final double memoryGb;
  final bool isPhysical;
  final String? soc;

  factory DeviceProfile.fallback() => const DeviceProfile(
    model: 'Prévia Flutter',
    androidVersion: 'Host não conectado',
    memoryGb: 0,
    isPhysical: false,
  );

  factory DeviceProfile.fromMap(Map<Object?, Object?> map) => DeviceProfile(
    model: map['model'] as String? ?? 'Android',
    androidVersion: map['androidVersion'] as String? ?? 'Android',
    memoryGb: (map['memoryGb'] as num?)?.toDouble() ?? 0,
    isPhysical: map['isPhysical'] as bool? ?? true,
    soc: map['soc'] as String?,
  );
}

class NativeImageResult {
  const NativeImageResult({
    required this.path,
    required this.width,
    required this.height,
    required this.elapsedMs,
    required this.backend,
    this.peakMemoryMb,
    this.model,
    this.modelId,
    this.seed,
    this.steps,
    this.loadMs,
    this.generateMs,
    this.prompt,
    this.contextReused,
    this.conditioningMs,
    this.samplingMs,
    this.decodeMs,
    this.saveMs,
    this.threads,
    this.cpuPlan,
    this.jevTask,
    this.format,
  });

  final String path;
  final int width;
  final int height;
  final int elapsedMs;
  final String backend;
  final int? peakMemoryMb;
  final String? model;
  final String? modelId;
  final int? seed;
  final int? steps;
  final int? loadMs;
  final int? generateMs;
  final String? prompt;

  /// O contexto do modelo já estava criado pela geração anterior.
  final bool? contextReused;

  /// Tempo por etapa, nos segundos que o próprio motor conta nos eventos de etapa da passada.
  /// [conditioningMs] é a leitura do prompt (e da foto, numa edição), [samplingMs] o backbone com
  /// a cabeça, [decodeMs] o decodificador, [saveMs] o PNG. Nulos quando o motor não mediu a etapa.
  final int? conditioningMs;
  final int? samplingMs;
  final int? decodeMs;
  final int? saveMs;

  /// Threads e núcleos que a geração de fato usou.
  final int? threads;
  final String? cpuPlan;

  /// A tarefa do Jeveration com a foto, e o formato do arquivo (`png`, ou `gif` num efeito
  /// animado).
  final String? jevTask;
  final String? format;

  /// Um GIF em laço: anima sozinho na tela, e não entra nas estimativas de tempo das imagens.
  bool get isAnimated => format == 'gif' || isAnimatedImagePath(path);

  /// O host manda -1 quando o motor não registrou a etapa.
  static int? _stageMs(Object? value) =>
      value is num && value >= 0 ? value.toInt() : null;

  factory NativeImageResult.fromMap(Map<Object?, Object?> map) =>
      NativeImageResult(
        path: map['path'] as String,
        width: (map['width'] as num?)?.toInt() ?? 0,
        height: (map['height'] as num?)?.toInt() ?? 0,
        elapsedMs: (map['elapsedMs'] as num?)?.toInt() ?? 0,
        backend: map['backend'] as String? ?? 'não informado',
        peakMemoryMb: (map['peakMemoryMb'] as num?)?.toInt(),
        model: map['model'] as String?,
        modelId: map['modelId'] as String?,
        seed: (map['seed'] as num?)?.toInt(),
        steps: (map['steps'] as num?)?.toInt(),
        loadMs: (map['loadMs'] as num?)?.toInt(),
        generateMs: (map['generateMs'] as num?)?.toInt(),
        prompt: map['prompt'] as String?,
        contextReused: map['contextReused'] as bool?,
        conditioningMs: _stageMs(map['conditioningMs']),
        samplingMs: _stageMs(map['samplingMs']),
        decodeMs: _stageMs(map['decodeMs']),
        saveMs: (map['saveMs'] as num?)?.toInt(),
        threads: (map['threads'] as num?)?.toInt(),
        cpuPlan: map['cpuPlan'] as String?,
        jevTask: map['jevTask'] as String?,
        format: map['format'] as String?,
      );
}

class ArtifactStatus {
  const ArtifactStatus({
    required this.kind,
    required this.repo,
    required this.file,
    required this.revision,
    required this.bytes,
    required this.sha256,
    required this.ready,
    this.partialBytes,
  });

  final String kind;
  final String repo;
  final String file;
  final String revision;
  final int bytes;
  final String sha256;
  final bool ready;
  final int? partialBytes;

  factory ArtifactStatus.fromMap(Map<Object?, Object?> map) => ArtifactStatus(
    kind: map['kind'] as String? ?? '',
    repo: map['repo'] as String? ?? '',
    file: map['file'] as String? ?? '',
    revision: map['revision'] as String? ?? '',
    bytes: (map['bytes'] as num?)?.toInt() ?? 0,
    sha256: map['sha256'] as String? ?? '',
    ready: map['ready'] as bool? ?? false,
    partialBytes: (map['partialBytes'] as num?)?.toInt(),
  );
}

class GenerationModelStatus {
  const GenerationModelStatus({
    required this.modelId,
    required this.modelName,
    required this.installed,
    required this.installing,
    required this.phase,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.progress,
    this.shortName,
    this.description,
    this.bytesPerSecond = 0,
    this.error,
    this.runtime,
    this.generationActive = false,
    this.generationModelId,
    this.generationPhase = 'idle',
    this.generationElapsedMs = 0,
    this.freeStorageBytes = 0,
    this.memoryTotalMb = 0,
    this.memoryAvailableMb = 0,
    this.lastFailureCode,
    this.lastFailureMessage,
    this.lastFailureTimestampMs,
    this.lastFailureExitReason,
    this.lastFailureExitStatus,
    this.lastFailureRssMb,
    this.artifacts = const [],
    this.tier = 'quality',
    this.sizes = const [],
    this.defaultResolution,
    this.license,
    this.custom = false,
    this.supportsEditing = false,
    this.family = '',
    this.workerPssMb = 0,
    this.workerPeakPssMb = 0,
    this.workerCpuCores = 0,
    this.workerCpuPeakCores = 0,
    this.cpuCoresTotal = 0,
    this.appliedPlan,
    this.thermalHeadroom,
  });

  /// Família do motor (`jeveration`), como o catálogo nativo a nomeia.
  final String family;

  final String tier;
  final List<int> sizes;
  final int? defaultResolution;
  final String? license;

  /// Veio de um manifesto JSON importado, não do catálogo do app.
  final bool custom;
  final bool supportsEditing;

  /// RAM do processo `:lumenjev` durante a geração, em MB. Zero quando nada está gerando —
  /// a memória livre do sistema é outra coisa e não substitui esta.
  final int workerPssMb;
  final int workerPeakPssMb;

  /// Quantos núcleos inteiros a geração está consumindo agora — 3,7 quer dizer o tempo de 3,7
  /// núcleos. Medido dentro do processo `:lumenjev` pelo `/proc/self/stat` dele, porque é lá que o
  /// modelo roda; do lado da interface só daria para medir a própria tela.
  final double workerCpuCores;
  final double workerCpuPeakCores;

  /// Núcleos que o aparelho tem, para a leitura virar fração ("3,7 de 8").
  final int cpuCoresTotal;

  /// O que o worker de fato aplicou nesta geração (núcleos, threads, prioridade efetiva). Vem do
  /// worker depois de aplicar, não da configuração pedida — um pedido de prioridade que o kernel
  /// recusa não aparece aqui.
  final String? appliedPlan;

  /// 0 folgado, 1 no limite do estrangulamento térmico. Nulo quando o aparelho não implementa a
  /// previsão do `PowerManager`.
  final double? thermalHeadroom;

  final String modelId;
  final String modelName;
  final String? shortName;
  final String? description;
  final bool installed;
  final bool installing;
  final String phase;
  final int downloadedBytes;
  final int totalBytes;
  final double progress;
  final int bytesPerSecond;
  final String? error;
  final String? runtime;
  final bool generationActive;
  final String? generationModelId;
  final String generationPhase;
  final int generationElapsedMs;
  final int freeStorageBytes;
  final int memoryTotalMb;
  final int memoryAvailableMb;
  final String? lastFailureCode;
  final String? lastFailureMessage;
  final int? lastFailureTimestampMs;
  final String? lastFailureExitReason;
  final int? lastFailureExitStatus;
  final int? lastFailureRssMb;
  final List<ArtifactStatus> artifacts;

  bool get downloadFailed => phase == 'failed';

  factory GenerationModelStatus.fromMap(
    Map<Object?, Object?> map,
  ) => GenerationModelStatus(
    modelId: map['modelId'] as String? ?? AiHost.defaultModelId,
    modelName: map['modelName'] as String? ?? 'Jeveration',
    shortName: map['shortName'] as String?,
    description: map['description'] as String?,
    installed: map['installed'] as bool? ?? false,
    installing: map['installing'] as bool? ?? false,
    phase: map['phase'] as String? ?? 'idle',
    downloadedBytes: (map['downloadedBytes'] as num?)?.toInt() ?? 0,
    totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
    progress: (map['progress'] as num?)?.toDouble() ?? 0,
    bytesPerSecond: (map['bytesPerSecond'] as num?)?.toInt() ?? 0,
    error: map['error'] as String?,
    runtime: map['runtime'] as String?,
    generationActive: map['generationActive'] as bool? ?? false,
    generationModelId: map['generationModelId'] as String?,
    generationPhase: map['generationPhase'] as String? ?? 'idle',
    generationElapsedMs: (map['generationElapsedMs'] as num?)?.toInt() ?? 0,
    freeStorageBytes: (map['freeStorageBytes'] as num?)?.toInt() ?? 0,
    memoryTotalMb: (map['memoryTotalMb'] as num?)?.toInt() ?? 0,
    memoryAvailableMb: (map['memoryAvailableMb'] as num?)?.toInt() ?? 0,
    lastFailureCode: map['lastFailureCode'] as String?,
    lastFailureMessage: map['lastFailureMessage'] as String?,
    lastFailureTimestampMs: (map['lastFailureTimestampMs'] as num?)?.toInt(),
    lastFailureExitReason: map['lastFailureExitReason'] as String?,
    lastFailureExitStatus: (map['lastFailureExitStatus'] as num?)?.toInt(),
    lastFailureRssMb: (map['lastFailureRssMb'] as num?)?.toInt(),
    artifacts: (map['artifacts'] as List<Object?>? ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map(ArtifactStatus.fromMap)
        .toList(growable: false),
    tier: map['tier'] as String? ?? 'quality',
    sizes: (map['sizes'] as List<Object?>? ?? const [])
        .whereType<num>()
        .map((value) => value.toInt())
        .toList(growable: false),
    defaultResolution: (map['defaultResolution'] as num?)?.toInt(),
    license: map['license'] as String?,
    custom: map['custom'] as bool? ?? false,
    supportsEditing: map['supportsEditing'] as bool? ?? false,
    family: map['family'] as String? ?? '',
    workerPssMb: (map['workerPssMb'] as num?)?.toInt() ?? 0,
    workerPeakPssMb: (map['workerPeakPssMb'] as num?)?.toInt() ?? 0,
    workerCpuCores: (map['workerCpuCores'] as num?)?.toDouble() ?? 0,
    workerCpuPeakCores: (map['workerCpuPeakCores'] as num?)?.toDouble() ?? 0,
    cpuCoresTotal: (map['cpuCoresTotal'] as num?)?.toInt() ?? 0,
    appliedPlan: (map['appliedPlan'] as String?)?.trim().isNotEmpty == true
        ? (map['appliedPlan'] as String).trim()
        : null,
    thermalHeadroom: (map['thermalHeadroom'] as num?)?.toDouble(),
  );
}

class AiHost {
  AiHost._();

  static const channelName = 'io.github.felipedpmedeiros.edgejevification/ai_host';

  /// Mensageiro alternativo para o canal do host. Só o modo de demonstração de depuração
  /// (`lib/demo/`) o define, antes do `runApp`; nulo é o mensageiro padrão do Flutter, o mesmo
  /// que os testes substituem com `setMockMethodCallHandler`.
  static BinaryMessenger? messengerOverride;

  static MethodChannel get _channel => MethodChannel(
    channelName,
    const StandardMethodCodec(),
    messengerOverride,
  );

  /// O pacote do Jeveration sem a edição de fotos (a edição é um complemento do mesmo cartão).
  static const defaultModelId = 'jeveration-512';

  /// Catálogo v2: cartões, opções e o estado de cada combinação e componente.
  static Future<Map<Object?, Object?>> imageCatalogV2() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'imageCatalogV2',
    );
    if (result == null) throw PlatformException(code: 'EMPTY_RESULT');
    return result;
  }

  /// Remove um cartão inteiro, ou só os componentes listados (por nome de arquivo). O que outro
  /// cartão instalado usa fica no disco. Devolve os bytes liberados.
  static Future<int> deleteCardFiles(
    String cardId, {
    List<String>? files,
  }) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'deleteCardFiles',
      {'cardId': cardId, if (files != null) 'files': files},
    );
    return (result?['freedBytes'] as num?)?.toInt() ?? 0;
  }

  /// Pastas privadas do app (`filesDir`, `cacheDir`). Nulo fora do Android.
  static Future<Map<String, String>?> storagePaths() async {
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'storagePaths',
      );
      if (result == null) return null;
      return {
        for (final entry in result.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } on MissingPluginException {
      return null;
    }
  }

  static Future<DeviceProfile> probeDevice() async {
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>(
        'probeDevice',
      );
      return result == null
          ? DeviceProfile.fallback()
          : DeviceProfile.fromMap(result);
    } on MissingPluginException {
      return DeviceProfile.fallback();
    }
  }

  static Future<GenerationModelStatus> generationModelStatus() =>
      imageEngineStatus(defaultModelId);

  static Future<GenerationModelStatus> imageEngineStatus(String modelId) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'imageEngineStatus',
      {'modelId': modelId},
    );
    if (result == null) throw PlatformException(code: 'EMPTY_RESULT');
    return GenerationModelStatus.fromMap(result);
  }

  /// Baixa um manifesto JSON (https) e adiciona o pacote ao catálogo.
  static Future<List<GenerationModelStatus>> imageEngineCatalog() async {
    final result = await _channel.invokeListMethod<Object?>(
      'imageEngineCatalog',
    );
    return (result ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map(GenerationModelStatus.fromMap)
        .toList(growable: false);
  }

  static Future<GenerationModelStatus> installGenerationModel() =>
      installImageEngine(defaultModelId);

  static Future<GenerationModelStatus> installImageEngine(
    String modelId,
  ) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'installImageEngine',
      {'modelId': modelId},
    );
    if (result == null) throw PlatformException(code: 'EMPTY_RESULT');
    return GenerationModelStatus.fromMap(result);
  }

  static Future<void> cancelImageInstall() async {
    await _channel.invokeMethod<Object?>('cancelImageInstall');
  }

  static Future<GenerationModelStatus> deleteImageEngine(String modelId) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'deleteImageEngine',
      {'modelId': modelId},
    );
    if (result == null) throw PlatformException(code: 'EMPTY_RESULT');
    return GenerationModelStatus.fromMap(result);
  }

  static Future<int> deleteOrphanModels() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'deleteOrphanModels',
    );
    return (result?['freedBytes'] as num?)?.toInt() ?? 0;
  }

  static Future<NativeImageResult> generateImage({
    required String prompt,
    ImageSourceRef? source,
    List<ImageSourceRef> sources = const [],
    String? photoMode,
    double strength = 0.65,
    String? jevTask,
    String modelId = defaultModelId,
    // No Jeveration são as passadas do modo: 1, ou 2 no "Refinado".
    int steps = 1,
    int width = 512,
    int height = 512,
    int? seed,
    bool safetyEnabled = true,
  }) async {
    if (safetyEnabled) {
      final category = PromptSafety.violation(prompt);
      if (category != null) {
        throw PlatformException(
          code: 'PROMPT_BLOCKED',
          message: PromptSafety.message(category),
        );
      }
    }
    final result = await _channel
        .invokeMapMethod<Object?, Object?>('generateImage', {
          'prompt': prompt,
          if (source != null) 'source': source.toMap(),
          if (sources.isNotEmpty)
            'sources': sources.map((item) => item.toMap()).toList(),
          if (photoMode != null) 'photoMode': photoMode,
          if (jevTask != null) 'jevTask': jevTask,
          'strength': strength,
          'modelId': modelId,
          'steps': steps,
          'width': width,
          'height': height,
          'safetyEnabled': safetyEnabled,
          if (seed != null) 'seed': seed,
        });
    if (result == null) throw PlatformException(code: 'EMPTY_RESULT');
    return NativeImageResult.fromMap(result);
  }

  static Future<void> cancelImageGeneration() async {
    await _channel.invokeMethod<Object?>('cancelImageGeneration');
  }

  static Future<void> requestNotificationPermission() async {
    try {
      await _channel.invokeMethod<Object?>('requestNotificationPermission');
    } on MissingPluginException {
      // Desktop/web previews have no notification surface.
    }
  }

  static Future<ImageSourceRef?> pickImage() async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'pickImage',
    );
    return result == null ? null : ImageSourceRef.fromMap(result);
  }
}

class GalleryItem {
  const GalleryItem({
    required this.path,
    required this.createdAtMs,
    this.prompt,
    this.seed,
    this.modelId,
    this.modelName,
    this.width,
    this.height,
    this.elapsedMs,
    this.backend,
    this.kind = 'generated',
    this.steps,
    this.photoMode,
    this.timings = const {},
    this.title,
    this.operations = const [],
    this.jevTask,
    this.format,
  });

  final String path;
  final int createdAtMs;
  final String? prompt;
  final int? seed;
  final String? modelId;
  final String? modelName;
  final int? width;
  final int? height;
  final int? elapsedMs;
  final String? backend;
  final String kind;
  final int? steps;

  /// Como a foto entrou na geração: `edit`, `base` ou `combine`. Nulo sem foto.
  final String? photoMode;

  /// Tempo por etapa gravado no sidecar (`conditioningMs`, `samplingMs`, `decodeMs`…).
  final Map<String, Object?> timings;

  /// Salvo pelo editor: o nome da sessão e as operações aplicadas, na ordem.
  final String? title;
  final List<String> operations;

  /// A tarefa do Jeveration que fez a imagem (`anime`… `depth`, `gif3d`, `giffocus`, `giflight`).
  final String? jevTask;

  /// `png` ou `gif`, pelo nome do arquivo.
  final String? format;

  /// Um GIF dos efeitos animados: anima na grade e no visualizador, e "Recriar" escolhe o mesmo
  /// efeito.
  bool get isAnimated => format == 'gif' || isAnimatedImagePath(path);

  ImageSourceRef get source => ImageSourceRef.file(path);

  /// O mesmo resultado no formato que o cartão de tempos entende.
  NativeImageResult toResult() {
    int? stage(String key) {
      final value = timings[key];
      return value is num && value >= 0 ? value.toInt() : null;
    }

    return NativeImageResult(
      path: path,
      width: width ?? 0,
      height: height ?? 0,
      elapsedMs: elapsedMs ?? 0,
      backend: backend ?? 'não informado',
      modelId: modelId,
      model: modelName,
      seed: seed,
      steps: steps,
      prompt: prompt,
      contextReused: timings['contextReused'] as bool?,
      loadMs: stage('loadMs'),
      conditioningMs: stage('conditioningMs'),
      samplingMs: stage('samplingMs'),
      decodeMs: stage('decodeMs'),
      saveMs: stage('saveMs'),
      jevTask: jevTask,
      format: format,
    );
  }

  factory GalleryItem.fromMap(Map<Object?, Object?> map) => GalleryItem(
    path: map['path'] as String,
    createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
    prompt: map['prompt'] as String?,
    seed: (map['seed'] as num?)?.toInt(),
    modelId: map['modelId'] as String?,
    modelName: map['modelName'] as String?,
    width: (map['width'] as num?)?.toInt(),
    height: (map['height'] as num?)?.toInt(),
    elapsedMs: (map['elapsedMs'] as num?)?.toInt(),
    backend: map['backend'] as String?,
    kind: map['kind'] as String? ?? 'generated',
    steps: (map['steps'] as num?)?.toInt(),
    photoMode: map['photoMode'] as String?,
    timings: {
      for (final entry
          in (map['timings'] as Map<Object?, Object?>? ?? const {}).entries)
        if (entry.key is String) entry.key as String: entry.value,
    },
    title: map['title'] as String?,
    operations: (map['operations'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toList(growable: false),
    jevTask: map['jevTask'] as String?,
    format: map['format'] as String?,
  );
}

/// Galeria: lista, apaga, exporta e compartilha as imagens que o motor gravou.
extension AiHostEditing on AiHost {
  static Future<List<GalleryItem>> listGallery() async {
    try {
      final result = await AiHost._channel.invokeListMethod<Object?>(
        'listGallery',
      );
      return (result ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map(GalleryItem.fromMap)
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    }
  }

  static Future<bool> deleteGalleryItem(String path) async {
    final result = await AiHost._channel.invokeMapMethod<Object?, Object?>(
      'deleteGalleryItem',
      {'path': path},
    );
    return result?['deleted'] as bool? ?? false;
  }

  /// Copies a PNG or a GIF into the system gallery (Pictures/EdgeJevification). Returns the content URI.
  static Future<String?> exportToGallery(String path) async {
    final result = await AiHost._channel.invokeMapMethod<Object?, Object?>(
      'exportToGallery',
      {'path': path},
    );
    return result?['uri'] as String?;
  }

  static Future<void> shareImage(String path, {String? text}) async {
    await AiHost._channel.invokeMethod<Object?>('shareImage', {
      'path': path,
      if (text != null) 'text': text,
    });
  }
}
