import 'package:flutter/foundation.dart';

import '../ai_host.dart';
import 'run_events.dart';

/// As cinco etapas de uma geração, na ordem em que acontecem.
enum RunStageId { load, text, sampling, decode, save }

/// Uma etapa na linha do tempo: quando começou, quando terminou e quanto o motor diz que levou.
class RunStageSpan {
  RunStageSpan(this.id);

  final RunStageId id;
  int? startMs;
  int? endMs;

  /// A duração que o próprio motor mediu, conhecida quando a geração termina. Vale mais que a
  /// observada daqui, que depende de quando o evento atravessou dois processos.
  int? measuredMs;

  bool get started => startMs != null;
  bool get done => endMs != null || measuredMs != null;
  bool get active => started && !done;

  int? get durationMs {
    final measured = measuredMs;
    if (measured != null) return measured;
    final start = startMs;
    final end = endMs;
    return start != null && end != null ? end - start : null;
  }
}

/// Uma leitura por segundo do que o aparelho estava fazendo.
class TelemetrySample {
  const TelemetrySample({
    required this.t,
    required this.cpuCores,
    required this.memoryAvailableMb,
    required this.thermalHeadroom,
    required this.pssMb,
  });

  final int t;
  final double cpuCores;
  final int memoryAvailableMb;
  final double? thermalHeadroom;
  final int pssMb;
}

enum RunStatus { running, done, failed, cancelled }

/// As etapas da passada do Jeveration, na ordem: ler o prompt, pensar (32 camadas do backbone),
/// decidir (a cabeça escolhe os 128 códigos) e pintar (24 camadas do decodificador).
enum JevStageId { text, backbone, head, decode }

/// Uma etapa da passada, nos segundos do próprio motor.
class JevStageSpan {
  JevStageSpan(this.id);

  final JevStageId id;
  double? begin;
  double? end;

  bool get started => begin != null;
  bool get done => end != null;

  double? get seconds {
    final from = begin;
    final to = end;
    return from != null && to != null
        ? (to - from).clamp(0, 1e6).toDouble()
        : null;
  }
}

/// Uma camada do backbone como chegou: o mosaico dos tokens e quando.
class JevLayerSnapshot {
  const JevLayerSnapshot({
    required this.layer,
    required this.seconds,
    required this.grid,
  });

  /// A partir de 1.
  final int layer;
  final double seconds;
  final JevGrid grid;
}

/// Um quadro do decodificador como chegou.
class JevFrameSnapshot {
  const JevFrameSnapshot({
    required this.layer,
    required this.seconds,
    required this.jpeg,
  });

  final int layer;
  final double seconds;
  final Uint8List jpeg;
}

/// Um ponto da linha do tempo do Jeveration, que é o que a trilha percorre: as camadas do
/// backbone, os códigos e os quadros do decodificador, nessa ordem.
sealed class JevMoment {
  const JevMoment();
}

class JevLayerMoment extends JevMoment {
  const JevLayerMoment(this.snapshot);
  final JevLayerSnapshot snapshot;
}

class JevCodesMoment extends JevMoment {
  const JevCodesMoment(this.grid);
  final JevGrid grid;
}

class JevFrameMoment extends JevMoment {
  const JevFrameMoment(this.snapshot, this.index);
  final JevFrameSnapshot snapshot;

  /// A partir de 1, entre os quadros recebidos.
  final int index;
}

/// Um aviso que só diz "mudou". Cada bloco da tela de run ouve o seu, para que um quadro novo
/// repinte o palco e mais nada.
class RunSignal extends ChangeNotifier {
  void emit() => notifyListeners();
}

/// Tudo o que uma geração contou: as etapas com seus tempos, o que o modelo fez por dentro (as
/// camadas do backbone, os códigos e os quadros do decodificador) e as séries de CPU, memória e
/// calor. Vive em memória: é o que a tela de run desenha ao vivo e o que o replay percorre depois.
class RunSession {
  RunSession({
    required this.prompt,
    required this.modelId,
    required this.modelName,
    required this.width,
    required this.height,
    this.kind = 'generate',
    this.family = '',
    DateTime? startedAt,
    DateTime Function()? clock,
  }) : startedAt = startedAt ?? (clock ?? DateTime.now)(),
       _clock = clock ?? DateTime.now {
    stage(RunStageId.load).startMs = 0;
  }

  final String prompt;
  String modelId;
  String modelName;
  String kind;

  /// `jeveration`. Vem do estado do motor quando a sessão abre e o evento de início confirma.
  String family;

  /// Uma passada só, sem passos: a tela de run mostra o modelo por dentro (ver [jevLayers]).
  bool get isJev => family == 'jeveration';

  /// Build de depuração sem o motor nativo: o worker simula a passada.
  bool simulated = false;
  int width;
  int height;
  int? seed;
  final DateTime startedAt;
  final DateTime Function() _clock;

  /// Milissegundos desde que o pedido saiu. O relógio é injetado para os testes não dependerem
  /// da hora em que rodam.
  int get elapsedMs => _clock().difference(startedAt).inMilliseconds;

  RunStatus status = RunStatus.running;
  String phase = 'starting';
  String? failureCode;
  NativeImageResult? result;

  final List<RunStageSpan> stages = [
    for (final id in RunStageId.values) RunStageSpan(id),
  ];
  final List<TelemetrySample> telemetry = [];
  RunTelemetry? lastTelemetry;

  /// O aviso de memória curta que o host mandou antes de carregar o modelo, se mandou.
  RunNotice? lowMemory;

  /// Memória livre do sistema antes de o modelo carregar e o piso visto depois.
  int? memoryBaselineMb;
  int? memoryFloorMb;

  /// Uma etapa começou ou terminou.
  final RunSignal stagesChanged = RunSignal();

  /// Chegou uma leitura de telemetria.
  final RunSignal telemetryChanged = RunSignal();

  /// A geração terminou, falhou ou foi cancelada.
  final RunSignal statusChanged = RunSignal();

  // --- Jeveration ----------------------------------------------------------------------------

  /// Quantas camadas o backbone tem (32) e quantas o decodificador (24); o primeiro evento de
  /// cada uma confirma.
  int jevBackboneLayers = 32;
  int jevDecoderLayers = 24;

  /// De quantas em quantas camadas o decodificador manda um quadro (o motor manda um a cada 2).
  int jevFrameStride = 2;

  /// Os quadros que a pintura vai ter: a trilha reserva um lugar para cada um desde o começo.
  int get jevFrameSlots =>
      (jevDecoderLayers / jevFrameStride).ceil().clamp(1, 64);

  /// O mosaico de cada camada do backbone, na ordem em que chegaram.
  final List<JevLayerSnapshot> jevLayers = [];

  /// Os 128 códigos escolhidos e a confiança de cada um.
  JevGrid? jevCodes;

  /// Os quadros do decodificador, na ordem.
  final List<JevFrameSnapshot> jevFrames = [];

  final List<JevStageSpan> jevStages = [
    for (final id in JevStageId.values) JevStageSpan(id),
  ];

  /// O progresso da preparação dos pesos, na primeira geração; nulo quando não houve.
  JevConvertEvent? jevConvert;

  /// Chegou uma camada, os códigos, um quadro ou a etapa mudou.
  final RunSignal jevChanged = RunSignal();

  JevStageSpan jevStage(JevStageId id) => jevStages[id.index];

  /// A etapa da passada em andamento, ou a última que começou; nula antes da primeira.
  JevStageId? get jevCurrentStage {
    for (final span in jevStages.reversed) {
      if (span.started) return span.id;
    }
    return null;
  }

  /// Tamanho da linha do tempo da trilha: camadas, os códigos, quadros.
  int get jevTimelineLength => jevBackboneLayers + 1 + jevFrameSlots;

  /// Quantos pontos da linha do tempo já aconteceram: é até onde o dedo pode rever.
  int get jevMomentsDone =>
      jevLayers.length + (jevCodes == null ? 0 : 1) + jevFrames.length;

  /// O ponto [position] da linha do tempo (a partir de 1), se já aconteceu. As camadas ocupam
  /// as primeiras [jevBackboneLayers] posições, os códigos a seguinte, os quadros o resto.
  JevMoment? jevMomentAt(int position) {
    if (position < 1) return null;
    if (position <= jevBackboneLayers) {
      for (final snapshot in jevLayers) {
        if (snapshot.layer == position) return JevLayerMoment(snapshot);
      }
      return null;
    }
    if (position == jevBackboneLayers + 1) {
      final codes = jevCodes;
      return codes == null ? null : JevCodesMoment(codes);
    }
    final index = position - jevBackboneLayers - 1;
    if (index < 1 || index > jevFrames.length) return null;
    return JevFrameMoment(jevFrames[index - 1], index);
  }

  /// O ponto mais recente: o que o palco mostra ao vivo.
  JevMoment? get jevLatest {
    if (jevFrames.isNotEmpty) {
      return JevFrameMoment(jevFrames.last, jevFrames.length);
    }
    final codes = jevCodes;
    if (codes != null) return JevCodesMoment(codes);
    if (jevLayers.isNotEmpty) return JevLayerMoment(jevLayers.last);
    return null;
  }

  /// A posição na trilha do ponto mais recente.
  int get jevLatestPosition {
    if (jevFrames.isNotEmpty) return jevBackboneLayers + 1 + jevFrames.length;
    if (jevCodes != null) return jevBackboneLayers + 1;
    return jevLayers.isEmpty ? 0 : jevLayers.last.layer;
  }

  void _applyJev(RunEvent event) {
    switch (event) {
      case JevStageEvent():
        final id = switch (event.stage) {
          'text' => JevStageId.text,
          'backbone' => JevStageId.backbone,
          'head' => JevStageId.head,
          'decode' => JevStageId.decode,
          _ => null,
        };
        if (id == null) return;
        final span = jevStage(id);
        if (event.begins) {
          span.begin ??= event.seconds;
          // As etapas de sempre, para o resto do app (a barra de Criar, o resumo): ler o prompt é
          // o texto, pensar e decidir são a "amostragem", pintar é decodificar.
          switch (id) {
            case JevStageId.text:
              _begin(RunStageId.text, event.t);
            case JevStageId.backbone || JevStageId.head:
              _begin(RunStageId.sampling, event.t);
            case JevStageId.decode:
              _begin(RunStageId.decode, event.t);
          }
        } else {
          span
            ..begin ??= event.seconds
            ..end = event.seconds;
        }
        stagesChanged.emit();
        jevChanged.emit();
      case JevLayerEvent():
        if (event.layers > 0) jevBackboneLayers = event.layers;
        if (event.layer < 1) return;
        jevLayers
          ..removeWhere((item) => item.layer == event.layer)
          ..add(
            JevLayerSnapshot(
              layer: event.layer,
              seconds: event.seconds,
              grid: event.grid,
            ),
          )
          ..sort((a, b) => a.layer.compareTo(b.layer));
        jevStage(JevStageId.backbone).begin ??= event.seconds;
        _begin(RunStageId.sampling, event.t);
        jevChanged.emit();
      case JevCodesEvent():
        jevCodes = event.grid;
        jevChanged.emit();
      case JevFrameEvent():
        if (event.layers > 0) jevDecoderLayers = event.layers;
        // O primeiro quadro diz o passo do motor: um quadro na camada 2 é um a cada duas.
        if (jevFrames.isEmpty &&
            event.layer > 0 &&
            event.layer <= jevDecoderLayers) {
          jevFrameStride = event.layer;
        }
        jevFrames.add(
          JevFrameSnapshot(
            layer: event.layer,
            seconds: event.seconds,
            jpeg: event.jpeg,
          ),
        );
        _begin(RunStageId.decode, event.t);
        jevChanged.emit();
      case JevConvertEvent():
        jevConvert = event;
        jevChanged.emit();
      default:
        break;
    }
  }

  bool get isRunning => status == RunStatus.running;

  RunStageSpan stage(RunStageId id) => stages[id.index];

  /// A etapa em andamento, ou a última concluída quando nada está rodando.
  RunStageId get currentStage {
    for (final span in stages.reversed) {
      if (span.started) return span.id;
    }
    return RunStageId.load;
  }

  int? get memoryUsedMb {
    final baseline = memoryBaselineMb;
    final floor = memoryFloorMb;
    if (baseline == null || floor == null) return null;
    return (baseline - floor).clamp(0, 1 << 30);
  }

  void _begin(RunStageId id, int t) {
    final span = stage(id);
    if (span.started) return;
    // Uma etapa posterior já começou: esta passou sem ser vista (a leitura do prompt dura menos
    // que um tique da consulta de estado) e fica com duração zero, encostada no começo da seguinte.
    for (final later in stages.skip(id.index + 1)) {
      final start = later.startMs;
      if (start == null) continue;
      span
        ..startMs = start
        ..endMs = start;
      stagesChanged.emit();
      return;
    }
    // Uma etapa começa onde a anterior acaba: não há tempo sem dono entre elas.
    for (final earlier in stages) {
      if (earlier.id.index >= id.index) break;
      if (earlier.started && earlier.endMs == null) earlier.endMs = t;
    }
    span.startMs = t;
    stagesChanged.emit();
  }

  /// Aplica um evento do host. A fase e os eventos da passada contam a mesma mudança por dois
  /// caminhos, então cada transição só vale se a etapa ainda não tiver passado dali.
  void apply(RunEvent event) {
    switch (event) {
      case RunStarted():
        kind = event.kind;
        final wasJev = isJev;
        if (event.family.isNotEmpty) family = event.family;
        simulated = event.simulated;
        // A tela escolhe o palco pela família: se ela mudou, a tela precisa ouvir.
        if (wasJev != isJev || simulated) statusChanged.emit();
        if (event.modelId.isNotEmpty) modelId = event.modelId;
        if (event.modelName.isNotEmpty) modelName = event.modelName;
        if (event.width > 0) width = event.width;
        if (event.height > 0) height = event.height;
        seed = event.seed;
      case RunPhaseChanged():
        phase = event.phase;
        switch (event.phase) {
          case 'preparing' || 'conditioning' || 'sampling':
            _begin(RunStageId.text, event.t);
          case 'decoding':
            // Sem os eventos da passada é a fase que diz que o decodificador começou.
            _begin(RunStageId.decode, event.t);
          case 'saving' || 'finishing':
            _begin(RunStageId.save, event.t);
        }
        stagesChanged.emit();
      case RunTelemetry():
        lastTelemetry = event;
        telemetry.add(
          TelemetrySample(
            t: event.t,
            cpuCores: event.cpuCores,
            memoryAvailableMb: event.memoryAvailableMb,
            thermalHeadroom: event.thermalHeadroom,
            pssMb: event.pssMb,
          ),
        );
        noteMemory(event.memoryAvailableMb);
        telemetryChanged.emit();
      case JevStageEvent() ||
          JevLayerEvent() ||
          JevCodesEvent() ||
          JevFrameEvent() ||
          JevConvertEvent():
        _applyJev(event);
      case RunNotice():
        if (event.code == 'LOW_MEMORY') lowMemory = event;
        statusChanged.emit();
      case RunEnded():
        for (final span in stages) {
          if (span.started && span.endMs == null) span.endMs = event.t;
        }
        if (!event.ok && status == RunStatus.running) {
          failureCode = event.code;
          status = event.code == 'GENERATION_CANCELLED'
              ? RunStatus.cancelled
              : RunStatus.failed;
          statusChanged.emit();
        }
        stagesChanged.emit();
    }
  }

  /// Memória livre do sistema: guarda a linha de base e o piso, que é o que diz quanto a geração
  /// tirou do aparelho.
  void noteMemory(int availableMb) {
    if (availableMb <= 0) return;
    memoryBaselineMb ??= availableMb;
    final floor = memoryFloorMb;
    if (floor == null || availableMb < floor) memoryFloorMb = availableMb;
  }

  /// Caminho sem eventos: a fase lida no estado do motor.
  void notePhase(String value, int t) {
    if (value == phase) return;
    apply(RunPhaseChanged(t, value));
    if (value == 'sampling') _begin(RunStageId.sampling, t);
  }

  /// A imagem ficou pronta: entram os tempos que o motor mediu, que substituem os observados.
  void complete(NativeImageResult value) {
    result = value;
    status = RunStatus.done;
    void measured(RunStageId id, int? ms) {
      if (ms != null && ms >= 0) stage(id).measuredMs = ms;
    }

    measured(RunStageId.load, value.loadMs);
    measured(RunStageId.text, value.conditioningMs);
    measured(RunStageId.sampling, value.samplingMs);
    measured(RunStageId.decode, value.decodeMs);
    measured(RunStageId.save, value.saveMs);
    for (final span in stages) {
      span.startMs ??= 0;
      span.endMs ??= value.elapsedMs;
    }
    statusChanged.emit();
    stagesChanged.emit();
  }

  void fail(String? code) {
    if (status != RunStatus.running) return;
    failureCode = code;
    status = code == 'GENERATION_CANCELLED'
        ? RunStatus.cancelled
        : RunStatus.failed;
    statusChanged.emit();
  }

  void dispose() {
    stagesChanged.dispose();
    telemetryChanged.dispose();
    statusChanged.dispose();
    jevChanged.dispose();
  }
}
