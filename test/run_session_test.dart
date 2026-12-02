import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/engine/run_session.dart';

/// Os mapas abaixo têm a forma exata do que o host manda (`RunEvents.kt`) numa passada do
/// Jeveration a 512 px: 0,2 s de texto, 32 camadas de ~190 ms, 0,6 s de cabeça e o decodificador
/// mandando um quadro a cada duas das 24 camadas.
Float64List _floats(int count, double base) => Float64List.fromList([
  for (var index = 0; index < count; index++) (base + index * 0.07) % 1,
]);

Map<String, Object?> _layer(int layer) => {
  'type': 'jevLayer',
  't': 2300 + layer * 190,
  'stage': 'backbone',
  'layer': layer,
  'layers': 32,
  'seconds': 0.2 + layer * 0.19,
  'w': 16,
  'h': 8,
  'rgb': _floats(16 * 8 * 3, layer / 32),
  'activity': _floats(16 * 8, 0.5),
};

/// A passada até a camada [layers]; com as 32, também a cabeça e os dois primeiros quadros.
List<Map<String, Object?>> _jeveration({int layers = 32}) => [
  {
    'type': 'start',
    't': 0,
    'kind': 'generate',
    'modelId': 'jeveration-512',
    'modelName': 'Jeveration',
    'family': 'jeveration',
    'width': 512,
    'height': 512,
    'seed': 42,
    'simulated': false,
  },
  {'type': 'phase', 't': 300, 'phase': 'loading'},
  {
    'type': 'jevStage',
    't': 2100,
    'stage': 'text',
    'state': 'begin',
    'seconds': 0.0,
  },
  {
    'type': 'jevStage',
    't': 2300,
    'stage': 'text',
    'state': 'end',
    'seconds': 0.2,
  },
  {
    'type': 'jevStage',
    't': 2300,
    'stage': 'backbone',
    'state': 'begin',
    'seconds': 0.2,
  },
  for (var layer = 1; layer <= layers; layer++) _layer(layer),
  {
    'type': 'telemetry',
    't': 4000,
    'cpuCores': 3.8,
    'cpuPeakCores': 4.2,
    'cpuCoresTotal': 8,
    'pssMb': 4100,
    'peakPssMb': 4260,
    'appliedPlan': '4 núcleos rápidos · 4 threads · prioridade normal',
    'memoryAvailableMb': 4400,
    'thermalHeadroom': 0.52,
  },
  if (layers >= 32) ...[
    {
      'type': 'jevStage',
      't': 8380,
      'stage': 'backbone',
      'state': 'end',
      'seconds': 6.28,
    },
    {
      'type': 'jevStage',
      't': 8380,
      'stage': 'head',
      'state': 'begin',
      'seconds': 6.28,
    },
    {
      'type': 'jevCodes',
      't': 8980,
      'w': 16,
      'h': 8,
      'rgb': _floats(16 * 8 * 3, 0.3),
      'confidence': Float64List.fromList(List.filled(128, 0.8)),
    },
    {
      'type': 'jevStage',
      't': 8980,
      'stage': 'head',
      'state': 'end',
      'seconds': 6.88,
    },
    {
      'type': 'jevStage',
      't': 8980,
      'stage': 'decode',
      'state': 'begin',
      'seconds': 6.88,
    },
    for (final (index, t) in [(1, 9310), (2, 9640)])
      {
        'type': 'jevFrame',
        't': t,
        'layer': index * 2,
        'layers': 24,
        'seconds': 6.88 + index * 0.33,
        'jpeg': Uint8List.fromList([index]),
      },
  ],
];

RunSession _session() => RunSession(
  prompt: 'a glass greenhouse',
  modelId: 'jeveration-512',
  modelName: 'Jeveration',
  width: 512,
  height: 512,
);

void _feed(RunSession session, List<Map<String, Object?>> events) {
  for (final raw in events) {
    final event = RunEvent.parse(raw);
    expect(event, isNotNull, reason: 'evento ${raw['type']} não foi lido');
    session.apply(event!);
  }
}

void main() {
  test('as etapas da passada se sucedem sem tempo sem dono', () {
    final session = _session();
    _feed(session, _jeveration());
    expect(session.isJev, isTrue);
    final load = session.stage(RunStageId.load);
    final text = session.stage(RunStageId.text);
    final sampling = session.stage(RunStageId.sampling);
    final decode = session.stage(RunStageId.decode);
    expect((load.startMs, load.endMs), (0, 2100));
    expect((text.startMs, text.endMs), (2100, 2300));
    // Pensar e decidir são a "amostragem" do resto do app; pintar é decodificar.
    expect((sampling.startMs, sampling.endMs), (2300, 8980));
    expect(decode.startMs, 8980);
    expect(decode.active, isTrue);
    expect(session.currentStage, RunStageId.decode);
    expect(session.jevCurrentStage, JevStageId.decode);
    expect(session.jevLayers, hasLength(32));
    expect(session.jevFrames, hasLength(2));
  });

  test('a telemetria vira série e guarda o piso da memória', () {
    final session = _session()..noteMemory(6500);
    _feed(session, _jeveration());
    expect(session.telemetry, hasLength(1));
    expect(session.lastTelemetry!.cpuCoresTotal, 8);
    expect(session.memoryUsedMb, 6500 - 4400);
  });

  test('os tempos do motor substituem os observados ao terminar', () {
    final session = _session();
    _feed(session, _jeveration());
    session.complete(
      const NativeImageResult(
        path: '/x.png',
        width: 512,
        height: 512,
        elapsedMs: 11900,
        backend: 'CPU',
        steps: 1,
        loadMs: 700,
        conditioningMs: 200,
        samplingMs: 6680,
        decodeMs: 3960,
        saveMs: 60,
      ),
    );
    expect(session.status, RunStatus.done);
    expect(session.stage(RunStageId.load).durationMs, 700);
    expect(session.stage(RunStageId.text).durationMs, 200);
    expect(session.stage(RunStageId.sampling).durationMs, 6680);
    expect(session.stage(RunStageId.decode).durationMs, 3960);
    expect(session.stage(RunStageId.save).durationMs, 60);
  });

  test('um cancelamento no meio das camadas não vira falha', () {
    final session = _session();
    _feed(session, _jeveration(layers: 10));
    expect(session.currentStage, RunStageId.sampling);
    session.apply(
      RunEvent.parse({
        'type': 'end',
        't': 4500,
        'ok': false,
        'code': 'GENERATION_CANCELLED',
      })!,
    );
    expect(session.status, RunStatus.cancelled);
    expect(session.stage(RunStageId.sampling).endMs, 4500);
  });

  test('sem eventos da passada a sessão vive da consulta de estado', () {
    final session = _session();
    session.notePhase('loading', 400);
    session.notePhase('sampling', 2100);
    expect(session.currentStage, RunStageId.sampling);
    session.notePhase('decoding', 8980);
    expect(session.currentStage, RunStageId.decode);
    expect(session.stage(RunStageId.sampling).endMs, 8980);
    expect(session.jevLayers, isEmpty);
  });

  test('um evento desconhecido ou torto é ignorado', () {
    expect(RunEvent.parse({'type': 'novidade', 't': 1}), isNull);
    expect(RunEvent.parse('texto'), isNull);
    expect(RunEvent.parse({'type': 'jevFrame', 't': 1, 'layer': 2}), isNull);
    // Uma etapa que a sessão não conhece não mexe nas etapas.
    final session = _session();
    _feed(session, _jeveration(layers: 3));
    _feed(session, [
      {
        'type': 'jevStage',
        't': 5000,
        'stage': 'refino',
        'state': 'begin',
        'seconds': 3.0,
      },
    ]);
    expect(session.currentStage, RunStageId.sampling);
    expect(session.jevCurrentStage, JevStageId.backbone);
  });
}
