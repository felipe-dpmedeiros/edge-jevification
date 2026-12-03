import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ai_host.dart';
import 'catalog/image_format.dart';
import 'engine/run_events.dart';
import 'engine/run_session.dart';
import 'resolution_limits.dart';
import 'settings_store.dart';

/// User-facing settings for one text-to-image request.
class GenerationSettings {
  const GenerationSettings({
    this.modelId = AiHost.defaultModelId,
    this.resolution = 512,
    this.customSize = false,
    this.customWidth = 512,
    this.customHeight = 512,
    this.steps = 1,
    this.seed,
    this.safetyEnabled = true,
    this.aspect = 'square',
  });

  final String modelId;

  /// Lado do quadrado escolhido entre os presets que o pack declara.
  final int resolution;

  /// Quando ligado, [customWidth] e [customHeight] substituem [resolution].
  /// Os presets continuam sendo o caminho padrão: isto é opt-in.
  final bool customSize;
  final int customWidth;
  final int customHeight;
  final int steps;

  /// Dimensões que realmente vão para o motor, já normalizadas pelas regras do
  /// host (múltiplo de 64, entre 256 e 1024). Toda a UI e o controlador leem
  /// daqui para que nada mostre um número diferente do que foi gerado.
  int get width => customSize
      ? ResolutionRules.snap(customWidth)
      : ImageFormats.dimensions(resolution, ImageAspect.parse(aspect)).$1;
  int get height => customSize
      ? ResolutionRules.snap(customHeight)
      : ImageFormats.dimensions(resolution, ImageAspect.parse(aspect)).$2;

  /// Proporção escolhida por intenção ('square', 'portrait', 'landscape'). [resolution] é o lado
  /// do quadrado do mesmo nível de tamanho: retrato e paisagem mantêm a área parecida.
  final String aspect;
  final int? seed;
  final bool safetyEnabled;

  GenerationSettings copyWith({
    String? modelId,
    int? resolution,
    bool? customSize,
    int? customWidth,
    int? customHeight,
    int? steps,
    int? Function()? seed,
    bool? safetyEnabled,
    String? aspect,
  }) => GenerationSettings(
    modelId: modelId ?? this.modelId,
    resolution: resolution ?? this.resolution,
    customSize: customSize ?? this.customSize,
    customWidth: customWidth ?? this.customWidth,
    customHeight: customHeight ?? this.customHeight,
    steps: steps ?? this.steps,
    seed: seed == null ? this.seed : seed(),
    safetyEnabled: safetyEnabled ?? this.safetyEnabled,
    aspect: aspect ?? this.aspect,
  );

  /// O que vai para o disco entre aberturas. A semente fica de fora: ela é decidida a cada
  /// geração pela trava da tela Criar.
  Map<String, Object?> toJson() => {
    'modelId': modelId,
    'resolution': resolution,
    'customSize': customSize,
    'customWidth': customWidth,
    'customHeight': customHeight,
    'steps': steps,
    'safetyEnabled': safetyEnabled,
    'aspect': aspect,
  };

  /// Lê o que [toJson] gravou. Um campo ausente, de outro tipo ou fora da faixa volta ao padrão,
  /// e um campo desconhecido é ignorado, para um arquivo antigo ou corrompido nunca impedir a
  /// tela de abrir.
  factory GenerationSettings.fromJson(Map<String, Object?> json) {
    const base = GenerationSettings();
    bool flag(String key, bool fallback) {
      final value = json[key];
      return value is bool ? value : fallback;
    }

    int whole(String key, int min, int max, int fallback) {
      final value = json[key];
      return value is num ? value.round().clamp(min, max) : fallback;
    }

    String oneOf(String key, Set<String> allowed, String fallback) {
      final value = json[key];
      return value is String && allowed.contains(value) ? value : fallback;
    }

    final modelId = json['modelId'];
    return GenerationSettings(
      modelId: modelId is String && modelId.isNotEmpty ? modelId : base.modelId,
      resolution: whole('resolution', 256, 1024, base.resolution),
      customSize: flag('customSize', base.customSize),
      customWidth: whole('customWidth', 256, 1024, base.customWidth),
      customHeight: whole('customHeight', 256, 1024, base.customHeight),
      steps: whole('steps', 1, 100, base.steps),
      safetyEnabled: flag('safetyEnabled', base.safetyEnabled),
      aspect: oneOf('aspect', const {
        'square',
        'portrait',
        'landscape',
      }, base.aspect),
    );
  }
}

/// One finished generation kept in the session gallery.
class GeneratedImage {
  GeneratedImage({
    required this.source,
    required this.prompt,
    required this.result,
    DateTime? createdAt,
    this.photoMode,
  }) : createdAt = createdAt ?? DateTime.now();

  final ImageSourceRef source;
  final String prompt;
  final NativeImageResult result;
  final DateTime createdAt;

  /// Como a foto entrou no pedido ('edit', 'base', 'combine'); nulo sem foto.
  final String? photoMode;
}

enum GenerationStage {
  idle,
  preparing,
  loading,
  conditioning,
  sampling,
  decoding,
  saving,
  done,
  failed,
}

/// Drives the native engine: status polling, generation lifecycle and error translation.
class GenerationController extends ChangeNotifier {
  GenerationController({GenerationSettings? settings, SettingsStore? store})
    : settings = settings ?? const GenerationSettings(),
      store = store ?? SettingsStore.memory();

  /// Onde a seleção de modelo e os ajustes ficam guardados entre aberturas.
  final SettingsStore store;

  GenerationSettings settings;
  GenerationModelStatus? engineStatus;
  GenerationStage stage = GenerationStage.idle;
  String? message;
  String? errorCode;
  bool get isRunning =>
      stage != GenerationStage.idle &&
      stage != GenerationStage.done &&
      stage != GenerationStage.failed;
  Duration elapsed = Duration.zero;
  GeneratedImage? lastImage;
  final List<GeneratedImage> gallery = [];

  /// RAM livre do sistema no último poll, o piso visto durante esta geração e a
  /// leitura de antes de carregar o modelo: o que a geração tirou do sistema.
  int? memoryFreeMb;
  int? memoryFloorMb;
  int? _memoryBaselineMb;

  /// Quanto a geração consumiu desde que começou. Fica perto de zero quando o
  /// contexto do pack já estava carregado da geração anterior — isso é real, e
  /// não um erro de leitura.
  int? get memoryUsedMb {
    final baseline = _memoryBaselineMb;
    final floor = memoryFloorMb;
    if (baseline == null || floor == null) return null;
    final used = baseline - floor;
    return used > 0 ? used : 0;
  }

  /// A geração em curso, ou a última, com tudo o que ela contou: as etapas, as camadas do
  /// backbone, os códigos, os quadros do decodificador e as séries de CPU, memória e calor. É o
  /// que a tela de run desenha e o que o replay percorre.
  RunSession? run;

  StreamSubscription<RunEvent>? _runEvents;
  bool _runEventsSeen = false;

  /// De onde vêm os eventos do run. Os testes trocam por um fluxo próprio.
  @visibleForTesting
  Stream<RunEvent> Function() runEventSource = RunEventChannel.stream;

  Timer? _poller;

  /// Intervalo entre consultas de estado durante a geração, quando o host não manda eventos.
  ///
  /// 1 s, não os 350 ms de antes: cada tique reconstrói a tela, e a tela roda nos mesmos
  /// núcleos grandes que o modelo. Medido no celular de teste, com um modelo de imagem anterior
  /// ao Jeveration sobre o mesmo ggml: com a tela Criar visível, o redesenho a cada 350 ms deixava
  /// a geração 6% mais lenta; a 1 Hz, 3%.
  static const Duration pollInterval = Duration(milliseconds: 1000);
  DateTime? _startedAt;
  bool _disposed = false;

  Future<void> refreshStatus() async {
    try {
      final status = await AiHost.imageEngineStatus(settings.modelId);
      if (_disposed) return;
      engineStatus = status;
      notifyListeners();
    } on PlatformException catch (error) {
      if (_disposed) return;
      message = error.message ?? error.code;
      notifyListeners();
    } on MissingPluginException {
      // Desktop preview without the Android host.
    }
  }

  void update(GenerationSettings next) {
    final modelChanged = next.modelId != settings.modelId;
    settings = next;
    store.saveGeneration(next);
    notifyListeners();
    if (modelChanged) refreshStatus();
  }

  Future<GeneratedImage?> generate(
    String prompt, {
    ImageSourceRef? source,
    List<ImageSourceRef> sources = const [],
    String? photoMode,
    double strength = 0.65,
    String? jevTask,
    String? runLabel,
  }) async {
    if (isRunning) return null;
    final trimmed = prompt.trim();
    // A edição do Jeveration pode ir sem texto (estilos, colorir); o host confere o resto.
    if (trimmed.isEmpty && jevTask == null) {
      message = 'Descreva a imagem antes de gerar.';
      errorCode = 'EMPTY_PROMPT';
      stage = GenerationStage.failed;
      notifyListeners();
      return null;
    }
    stage = GenerationStage.preparing;
    message = null;
    errorCode = null;
    elapsed = Duration.zero;
    // A leitura anterior de RAM livre é a linha de base: o primeiro poll só
    // chega um segundo depois, com o carregamento do modelo já em andamento.
    _memoryBaselineMb = (engineStatus?.memoryAvailableMb ?? 0) > 0
        ? engineStatus!.memoryAvailableMb
        : null;
    memoryFreeMb = _memoryBaselineMb;
    memoryFloorMb = _memoryBaselineMb;
    _startedAt = DateTime.now();
    final animated = jevAnimatedTasks.contains(jevTask);
    // A linha embaixo do título da run: o texto, ou o nome da tarefa quando o pedido não tem.
    _beginRun(
      runLabel ??
          (animated
              ? 'Animando a foto'
              : trimmed.isEmpty
              ? 'Editando a foto'
              : trimmed),
      task: jevTask,
    );
    notifyListeners();
    try {
      // A permissão de notificação não é pedida aqui. O diálogo do sistema tira o app da frente, o
      // Android recolhe os núcleos rápidos do motor e a imagem leva minutos em vez de segundos.
      // Quem pede é o download do modelo (CatalogController.install), que não disputa CPU.
      final result = await AiHost.generateImage(
        prompt: trimmed,
        source: source,
        sources: sources,
        photoMode: photoMode,
        strength: strength,
        jevTask: jevTask,
        modelId: settings.modelId,
        steps: settings.steps,
        width: settings.width,
        height: settings.height,
        seed: settings.seed,
        safetyEnabled: settings.safetyEnabled,
      );
      final image = GeneratedImage(
        source: ImageSourceRef.file(result.path),
        // sem texto (edição do Jeveration) ou num GIF, o host devolve o nome da tarefa
        prompt: trimmed.isEmpty || animated ? (result.prompt ?? '') : trimmed,
        result: result,
        photoMode: source == null && sources.isEmpty
            ? null
            : (photoMode ?? 'base'),
      );
      lastImage = image;
      gallery.insert(0, image);
      stage = GenerationStage.done;
      message = null;
      elapsed = Duration(milliseconds: result.elapsedMs);
      run?.complete(result);
      return image;
    } on PlatformException catch (error) {
      stage = GenerationStage.failed;
      errorCode = error.code;
      message = friendlyError(error);
      run?.fail(error.code);
      return null;
    } catch (error) {
      stage = GenerationStage.failed;
      errorCode = 'UNKNOWN';
      message = error.toString();
      run?.fail('UNKNOWN');
      return null;
    } finally {
      _stopPolling();
      unawaited(refreshStatus());
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> cancel() async {
    if (!isRunning) return;
    message = 'Cancelando…';
    notifyListeners();
    try {
      await AiHost.cancelImageGeneration();
    } on PlatformException {
      // The status poll surfaces the outcome.
    }
  }

  /// Abre a sessão da geração e passa a ouvir os eventos do host. Com eles a tela não precisa
  /// consultar o estado, o que reconstruía a tela Criar inteira a cada segundo (ver
  /// [pollInterval]). Se nenhum evento chegar (host sem o canal, testes), a consulta volta a valer.
  void _beginRun(String prompt, {String? task}) {
    final session = RunSession(
      prompt: prompt,
      modelId: settings.modelId,
      modelName: engineStatus?.shortName ?? engineStatus?.modelName ?? '',
      width: settings.width,
      height: settings.height,
      // A tela de run escolhe o palco pela família; o evento de início do host confirma.
      family: engineStatus?.family ?? '',
      // Um efeito animado muda as palavras do palco desde o começo (ler a foto, animar).
      task: task,
      // As passadas do modo escolhido ("Refinado" tem duas): a trilha reserva uma marca para os
      // códigos de cada uma desde o começo.
      passes: settings.steps,
    );
    final baseline = _memoryBaselineMb;
    if (baseline != null) session.noteMemory(baseline);
    run = session;
    _runEventsSeen = false;
    _runEvents ??= runEventSource().listen(_onRunEvent, onError: (Object _) {});
    // A consulta começa como sempre e para no primeiro evento, que o host manda assim que
    // aceita o pedido: bem antes do primeiro tique dela.
    _startPolling();
  }

  void _onRunEvent(RunEvent event) {
    final session = run;
    if (_disposed || session == null || !isRunning) return;
    if (!_runEventsSeen) {
      _runEventsSeen = true;
      _stopPolling();
    }
    session.apply(event);
    // A tela Criar inteira ouve este controlador, então ele só avisa quando muda o que ela
    // mostra: a etapa. A telemetria de 1 Hz e as camadas vão direto para a sessão.
    if (event is RunTelemetry) {
      if (event.memoryAvailableMb > 0) {
        memoryFreeMb = event.memoryAvailableMb;
        final floor = memoryFloorMb;
        if (floor == null || event.memoryAvailableMb < floor) {
          memoryFloorMb = event.memoryAvailableMb;
        }
      }
      final started = _startedAt;
      if (started != null) elapsed = DateTime.now().difference(started);
    }
    final next = switch (session.currentStage) {
      RunStageId.load =>
        session.phase == 'loading'
            ? GenerationStage.loading
            : GenerationStage.preparing,
      RunStageId.text => GenerationStage.conditioning,
      RunStageId.sampling => GenerationStage.sampling,
      RunStageId.decode => GenerationStage.decoding,
      RunStageId.save => GenerationStage.saving,
    };
    if (next != stage) {
      stage = next;
      notifyListeners();
    }
  }

  void _startPolling() {
    _poller?.cancel();
    var polling = false;
    _poller = Timer.periodic(pollInterval, (_) async {
      if (_disposed) return;
      if (polling) return;
      polling = true;
      try {
        final status = await AiHost.imageEngineStatus(settings.modelId);
        if (_disposed || !isRunning) return;
        engineStatus = status;
        _sampleMemory(status);
        final session = run;
        final at = DateTime.now()
            .difference(_startedAt ?? DateTime.now())
            .inMilliseconds;
        if (status.generationActive) {
          // Sem eventos do host, a sessão vive do que a consulta traz: fase e telemetria.
          session?.notePhase(status.generationPhase, at);
          session?.apply(
            RunTelemetry(
              at,
              cpuCores: status.workerCpuCores,
              cpuPeakCores: status.workerCpuPeakCores,
              cpuCoresTotal: status.cpuCoresTotal,
              pssMb: status.workerPssMb,
              peakPssMb: status.workerPeakPssMb,
              appliedPlan: status.appliedPlan,
              memoryAvailableMb: status.memoryAvailableMb,
              thermalHeadroom: status.thermalHeadroom,
            ),
          );
          stage = switch (status.generationPhase) {
            'loading' => GenerationStage.loading,
            'conditioning' => GenerationStage.conditioning,
            // Pela consulta a fase de pensar não avança a etapa (a amostragem só sai dos eventos
            // da passada); logo depois do pedido ela conta como carga.
            'sampling' =>
              stage == GenerationStage.preparing
                  ? GenerationStage.loading
                  : stage,
            'decoding' => GenerationStage.decoding,
            'saving' || 'finishing' => GenerationStage.saving,
            _ =>
              stage == GenerationStage.preparing
                  ? GenerationStage.preparing
                  : stage,
          };
        }
        final started = _startedAt;
        if (started != null) elapsed = DateTime.now().difference(started);
        notifyListeners();
      } catch (_) {
        // A missed poll must not interrupt the generation.
      } finally {
        polling = false;
      }
    });
  }

  /// A RAM livre do sistema é o único número de memória que chega ao Dart
  /// durante a geração; guarda o piso para mostrar o consumo sem depender de um
  /// pico que o host não publica.
  void _sampleMemory(GenerationModelStatus status) {
    final free = status.memoryAvailableMb;
    if (free <= 0) return;
    memoryFreeMb = free;
    _memoryBaselineMb ??= free;
    final floor = memoryFloorMb;
    if (floor == null || free < floor) memoryFloorMb = free;
  }

  void _stopPolling() {
    _poller?.cancel();
    _poller = null;
  }

  static String friendlyError(PlatformException error) {
    final text = error.message?.trim();
    if (text != null && text.isNotEmpty) return text;
    return switch (error.code) {
      'PROMPT_BLOCKED' =>
        error.message ?? 'O prompt foi bloqueado pelo Safety local.',
      'MODEL_NOT_INSTALLED' => 'Baixe o modelo antes de gerar.',
      'GENERATION_CANCELLED' => 'Geração cancelada.',
      'WORKER_DIED' => 'O processo de IA foi encerrado pelo sistema.',
      _ => 'Falha ao gerar (${error.code}).',
    };
  }

  @override
  void dispose() {
    _disposed = true;
    _stopPolling();
    unawaited(_runEvents?.cancel());
    super.dispose();
  }
}
