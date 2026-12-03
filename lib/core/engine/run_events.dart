import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// O que uma geração conta enquanto roda. Os eventos saem do worker (`RunEvents.kt`), com o
/// instante [t] em milissegundos desde que o pedido foi aceito.
sealed class RunEvent {
  const RunEvent(this.t);

  final int t;

  /// Lê o mapa que o canal entrega. Um tipo desconhecido ou um mapa torto devolve nulo: um evento
  /// perdido nunca pode derrubar a geração.
  static RunEvent? parse(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.cast<Object?, Object?>();
    final t = _int(map['t']);
    return switch (map['type']) {
      'start' => RunStarted(
        t,
        kind: map['kind'] as String? ?? 'generate',
        modelId: map['modelId'] as String? ?? '',
        modelName: map['modelName'] as String? ?? '',
        family: map['family'] as String? ?? '',
        width: _int(map['width']),
        height: _int(map['height']),
        seed: _int(map['seed']),
        simulated: map['simulated'] == true,
        task: map['task'] as String?,
        passes: _int(map['passes']),
      ),
      'phase' => RunPhaseChanged(t, map['phase'] as String? ?? ''),
      'telemetry' => RunTelemetry(
        t,
        cpuCores: _double(map['cpuCores']) ?? 0,
        cpuPeakCores: _double(map['cpuPeakCores']) ?? 0,
        cpuCoresTotal: _int(map['cpuCoresTotal']),
        pssMb: _int(map['pssMb']),
        peakPssMb: _int(map['peakPssMb']),
        appliedPlan: map['appliedPlan'] as String?,
        memoryAvailableMb: _int(map['memoryAvailableMb']),
        thermalHeadroom: _double(map['thermalHeadroom']),
      ),
      'end' => RunEnded(t, ok: map['ok'] == true, code: map['code'] as String?),
      'notice' => RunNotice(
        t,
        code: map['code'] as String? ?? '',
        expectedMb: _int(map['expectedMb']),
        availableMb: _int(map['availableMb']),
        reclaimedMb: _int(map['reclaimedMb']),
      ),
      'jevStage' => JevStageEvent(
        t,
        stage: map['stage'] as String? ?? '',
        state: map['state'] as String? ?? '',
        seconds: _double(map['seconds']) ?? 0,
      ),
      'jevLayer' => switch (JevGrid.fromEvent(map, 'activity')) {
        final JevGrid grid => JevLayerEvent(
          t,
          stage: map['stage'] as String? ?? 'backbone',
          layer: _int(map['layer']),
          layers: _int(map['layers']),
          seconds: _double(map['seconds']) ?? 0,
          grid: grid,
        ),
        _ => null,
      },
      'jevCodes' => switch (JevGrid.fromEvent(map, 'confidence')) {
        final JevGrid grid => JevCodesEvent(t, grid: grid),
        _ => null,
      },
      'jevFrame' => switch (map['jpeg']) {
        final Uint8List jpeg => JevFrameEvent(
          t,
          layer: _int(map['layer']),
          layers: _int(map['layers']),
          seconds: _double(map['seconds']) ?? 0,
          jpeg: jpeg,
        ),
        _ => null,
      },
      'jevConvert' => JevConvertEvent(
        t,
        file: map['file'] as String? ?? '',
        done: _int(map['done']),
        total: _int(map['total']),
      ),
      _ => null,
    };
  }

  static int _int(Object? value) => value is num ? value.toInt() : 0;

  static double? _double(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;
}

class RunStarted extends RunEvent {
  const RunStarted(
    super.t, {
    required this.kind,
    required this.modelId,
    required this.modelName,
    required this.family,
    required this.width,
    required this.height,
    required this.seed,
    this.simulated = false,
    this.task,
    this.passes = 0,
  });

  /// `generate`, ou `reference` quando o pedido traz uma foto para editar.
  final String kind;

  /// A tarefa do Jeveration com a foto (`anime`… `depth`, ou um efeito animado: `gif3d`,
  /// `giffocus`, `giflight`); nula sem foto.
  final String? task;
  final String modelId;
  final String modelName;
  final String family;
  final int width;
  final int height;
  final int seed;

  /// Build de depuração sem o motor nativo: os dados vêm do motor simulado do worker.
  final bool simulated;

  /// Quantas passadas de decisão o pedido vai ter (1, ou 2 no modo "Refinado"); 0 quando o host
  /// não diz.
  final int passes;
}

class RunPhaseChanged extends RunEvent {
  const RunPhaseChanged(super.t, this.phase);

  /// `loading`, `preparing`, `conditioning`, `sampling`, `decoding`, `saving`, `finishing`.
  final String phase;
}

class RunTelemetry extends RunEvent {
  const RunTelemetry(
    super.t, {
    required this.cpuCores,
    required this.cpuPeakCores,
    required this.cpuCoresTotal,
    required this.pssMb,
    required this.peakPssMb,
    required this.appliedPlan,
    required this.memoryAvailableMb,
    required this.thermalHeadroom,
  });

  final double cpuCores;
  final double cpuPeakCores;
  final int cpuCoresTotal;
  final int pssMb;
  final int peakPssMb;
  final String? appliedPlan;
  final int memoryAvailableMb;
  final double? thermalHeadroom;
}

class RunEnded extends RunEvent {
  const RunEnded(super.t, {required this.ok, this.code});

  final bool ok;
  final String? code;
}

/// Algo que a pessoa deve saber sobre esta geração. Hoje só `LOW_MEMORY`: a memória livre não
/// comporta o pico que o modelo já atingiu antes, e a geração vai rodar mais devagar.
class RunNotice extends RunEvent {
  const RunNotice(
    super.t, {
    required this.code,
    required this.expectedMb,
    required this.availableMb,
    required this.reclaimedMb,
  });

  final String code;
  final int expectedMb;
  final int availableMb;

  /// Quanto o app devolveu ao sistema antes de começar (o assistente de prompt, o modelo de voz).
  final int reclaimedMb;
}

// ---------------------------------------------------------------------------------------------
// Jeveration: sem passos de difusão. Os eventos contam o que o modelo faz por dentro, numa
// passada ou, no modo "Refinado", em duas (pensar e decidir então começam e terminam duas vezes,
// e os códigos chegam uma vez por passada).
// ---------------------------------------------------------------------------------------------

/// Os 128 tokens de decisão (ou os 128 códigos) dispostos em [width] × [height] (16 × 8): três
/// valores de cor por célula, de 0 a 1, e um valor por célula que diz quanto ela mudou desde a
/// camada anterior (no mosaico das camadas) ou quão segura a cabeça estava (nos códigos).
class JevGrid {
  const JevGrid(this.width, this.height, this.rgb, this.values);

  final int width;
  final int height;
  final Float32List rgb;
  final Float32List values;

  int get cells => width * height;

  bool get isValid =>
      width > 0 &&
      height > 0 &&
      rgb.length >= cells * 3 &&
      values.length >= cells;

  /// A média de [values]: quanto a camada mudou, ou a confiança média dos códigos.
  double get meanValue {
    if (cells <= 0) return 0;
    var sum = 0.0;
    for (var i = 0; i < cells; i++) {
      sum += values[i];
    }
    return sum / cells;
  }

  /// Em quantas células a cor difere da de [other]. Nos códigos a cor de cada célula é a do
  /// código escolhido, então isto conta os códigos que mudaram de uma passada para a outra.
  int cellsDifferentFrom(JevGrid other) {
    if (other.cells != cells) return cells;
    var count = 0;
    for (var cell = 0; cell < cells; cell++) {
      final i = cell * 3;
      if (rgb[i] != other.rgb[i] ||
          rgb[i + 1] != other.rgb[i + 1] ||
          rgb[i + 2] != other.rgb[i + 2]) {
        count++;
      }
    }
    return count;
  }

  static JevGrid? fromEvent(Map<Object?, Object?> map, String valuesKey) {
    final width = map['w'];
    final height = map['h'];
    final rgb = _floats(map['rgb']);
    final values = _floats(map[valuesKey]);
    if (width is! int || height is! int || rgb == null || values == null) {
      return null;
    }
    final grid = JevGrid(width, height, rgb, values);
    return grid.isValid ? grid : null;
  }

  /// O canal entrega `FloatArray` como `Float64List` (ver `RunEvents.toMap`); a grade guarda em
  /// 32 bits, que é a precisão de origem e metade da memória do replay.
  static Float32List? _floats(Object? value) => switch (value) {
    final Float32List list => list,
    final Float64List list => Float32List.fromList(list),
    final List<Object?> list => Float32List.fromList([
      for (final item in list) item is num ? item.toDouble() : 0,
    ]),
    _ => null,
  };
}

/// Uma etapa da passada começou ou terminou: `text`, `backbone`, `head` ou `decode`.
class JevStageEvent extends RunEvent {
  const JevStageEvent(
    super.t, {
    required this.stage,
    required this.state,
    required this.seconds,
  });

  final String stage;

  /// `begin` ou `end`.
  final String state;

  /// Segundos desde o começo da passada, medidos pelo motor.
  final double seconds;

  bool get begins => state == 'begin';
}

/// Uma camada do backbone terminou: o mosaico dos tokens de decisão nessa camada.
class JevLayerEvent extends RunEvent {
  const JevLayerEvent(
    super.t, {
    required this.stage,
    required this.layer,
    required this.layers,
    required this.seconds,
    required this.grid,
  });

  final String stage;

  /// A partir de 1.
  final int layer;
  final int layers;
  final double seconds;

  /// Cores: PCA do estado oculto de cada token. Valores: quanto cada célula mudou.
  final JevGrid grid;
}

/// A cabeça escolheu os 128 códigos. Cores: PCA dos vetores do codebook. Valores: confiança.
class JevCodesEvent extends RunEvent {
  const JevCodesEvent(super.t, {required this.grid});

  final JevGrid grid;
}

/// Uma camada do decodificador terminou: a imagem como ela pintaria agora (JPEG 128 × 128).
class JevFrameEvent extends RunEvent {
  const JevFrameEvent(
    super.t, {
    required this.layer,
    required this.layers,
    required this.seconds,
    required this.jpeg,
  });

  final int layer;
  final int layers;
  final double seconds;
  final Uint8List jpeg;
}

/// Só na primeira geração: o motor prepara arquivos derivados dos pesos no aparelho.
class JevConvertEvent extends RunEvent {
  const JevConvertEvent(
    super.t, {
    required this.file,
    required this.done,
    required this.total,
  });

  final String file;
  final int done;
  final int total;

  double get fraction => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);
}

/// O canal por onde o host empurra os eventos. Um assinante por vez basta: quem assina é o
/// controlador da geração, e ele alimenta a sessão que as telas leem.
///
/// É o protocolo de um `EventChannel`, escrito à mão por um motivo: quando o host não existe
/// (testes, prévia de desktop) o `EventChannel` do SDK relata a falha como erro do framework, o
/// que derruba qualquer teste que gere uma imagem. Aqui a falha chega pelo próprio fluxo, e quem
/// ouve volta a ler o estado por consulta.
abstract final class RunEventChannel {
  static const name = 'io.github.felipedpmedeiros.edgejevification/run_events';
  static const _codec = StandardMethodCodec();
  static const _method = MethodChannel(name);

  static Stream<RunEvent> stream() {
    late final StreamController<RunEvent> controller;
    controller = StreamController<RunEvent>.broadcast(
      onListen: () async {
        ServicesBinding.instance.defaultBinaryMessenger.setMessageHandler(
          name,
          (reply) async {
            if (reply == null) {
              unawaited(controller.close());
              return null;
            }
            try {
              final event = RunEvent.parse(_codec.decodeEnvelope(reply));
              if (event != null) controller.add(event);
            } on PlatformException catch (error) {
              controller.addError(error);
            }
            return null;
          },
        );
        try {
          await _method.invokeMethod<void>('listen');
        } catch (error, stack) {
          if (!controller.isClosed) controller.addError(error, stack);
        }
      },
      onCancel: () async {
        ServicesBinding.instance.defaultBinaryMessenger.setMessageHandler(
          name,
          null,
        );
        try {
          await _method.invokeMethod<void>('cancel');
        } catch (_) {
          // O host já não está lá: não há o que cancelar.
        }
      },
    );
    return controller.stream;
  }
}
