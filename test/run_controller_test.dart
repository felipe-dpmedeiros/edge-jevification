import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/engine/run_session.dart';
import 'package:edge_jevification/core/generation_controller.dart';

import 'support/catalog_fixture.dart';
import 'support/run_view_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  late Completer<Map<String, Object?>> finished;
  late StreamController<RunEvent> events;
  late int statusReads;
  late int notifications;

  GenerationController start() {
    finished = Completer<Map<String, Object?>>();
    events = StreamController<RunEvent>.broadcast();
    statusReads = 0;
    notifications = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'generateImage') return finished.future;
          if (call.method == 'imageEngineStatus') {
            statusReads++;
            return {'generationActive': true, 'generationPhase': 'loading'};
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    // O que o catálogo deixa nos ajustes com o Jeveration escolhido.
    return GenerationController(
        settings: const GenerationSettings(
          modelId: jevPack,
          resolution: 512,
          steps: 1,
        ),
      )
      ..runEventSource = (() => events.stream)
      ..addListener(() => notifications++);
  }

  const started = RunStarted(
    0,
    kind: 'generate',
    modelId: jevPack,
    modelName: 'Jeveration',
    family: 'jeveration',
    width: 512,
    height: 512,
    seed: 1,
  );

  testWidgets('com eventos do host a consulta de estado para', (tester) async {
    final controller = start();
    final pending = controller.generate('a glass greenhouse');
    expect(controller.run, isNotNull);
    expect(controller.run!.prompt, 'a glass greenhouse');

    // O primeiro evento chega antes do primeiro tique da consulta.
    events.add(started);
    await tester.pump(GenerationController.pollInterval * 3.2);
    expect(statusReads, 0);
    expect(controller.run!.isJev, isTrue);

    finished.complete({'path': '/out.png', 'elapsedMs': 900});
    await tester.pump();
    await pending;
    controller.dispose();
  });

  testWidgets('sem eventos a consulta continua valendo', (tester) async {
    final controller = start();
    final pending = controller.generate('a glass greenhouse');
    await tester.pump(GenerationController.pollInterval * 2.2);
    expect(statusReads, 2);
    expect(controller.stage, GenerationStage.loading);
    // E a sessão acompanha pelo que a consulta trouxe.
    expect(controller.run!.phase, 'loading');
    expect(controller.run!.jevLayers, isEmpty);

    finished.complete({'path': '/out.png', 'elapsedMs': 900});
    await tester.pump();
    await pending;
    controller.dispose();
  });

  testWidgets(
    'a etapa sai dos eventos da passada, sem avisar a cada telemetria nem a cada camada',
    (tester) async {
      final controller = start();
      final pending = controller.generate('a glass greenhouse');
      await tester.pump();
      events.add(started);
      await tester.pump();
      final before = notifications;

      events.add(
        const JevStageEvent(900, stage: 'text', state: 'begin', seconds: 0),
      );
      await tester.pump();
      expect(controller.stage, GenerationStage.conditioning);
      expect(notifications, greaterThan(before));

      events
        ..add(
          const JevStageEvent(1100, stage: 'text', state: 'end', seconds: 0.2),
        )
        ..add(
          const JevStageEvent(
            1100,
            stage: 'backbone',
            state: 'begin',
            seconds: 0.2,
          ),
        );
      await tester.pump();
      expect(controller.stage, GenerationStage.sampling);
      final afterStage = notifications;

      // Dez leituras de telemetria e dez camadas: a tela Criar inteira ouve o controlador e não
      // pode ser reconstruída por elas.
      for (var index = 1; index <= 10; index++) {
        events
          ..add(
            RunTelemetry(
              1100 + index * 190,
              cpuCores: 3.8,
              cpuPeakCores: 4.2,
              cpuCoresTotal: 8,
              pssMb: 4100,
              peakPssMb: 4260,
              appliedPlan: '4 núcleos rápidos · 4 threads · prioridade normal',
              memoryAvailableMb: 5000 - index * 10,
              thermalHeadroom: 0.6,
            ),
          )
          ..add(
            JevLayerEvent(
              1100 + index * 190,
              stage: 'backbone',
              layer: index,
              layers: 32,
              seconds: 0.2 + index * 0.19,
              grid: jevLayerGrid(index),
            ),
          );
      }
      await tester.pump();
      expect(notifications, afterStage);
      expect(controller.run!.telemetry, hasLength(10));
      expect(controller.run!.jevLayers, hasLength(10));
      expect(controller.memoryFreeMb, 4900);

      // A cabeça ainda é amostragem; pintar é decodificar.
      events
        ..add(
          const JevStageEvent(
            7000,
            stage: 'backbone',
            state: 'end',
            seconds: 6.3,
          ),
        )
        ..add(
          const JevStageEvent(
            7000,
            stage: 'head',
            state: 'begin',
            seconds: 6.3,
          ),
        )
        ..add(
          const JevStageEvent(7600, stage: 'head', state: 'end', seconds: 6.9),
        );
      await tester.pump();
      expect(controller.stage, GenerationStage.sampling);
      expect(notifications, afterStage);
      events.add(
        const JevStageEvent(
          7600,
          stage: 'decode',
          state: 'begin',
          seconds: 6.9,
        ),
      );
      await tester.pump();
      expect(controller.stage, GenerationStage.decoding);
      expect(notifications, afterStage + 1);

      finished.complete({
        'path': '/out.png',
        'elapsedMs': 11900,
        'conditioningMs': 200,
        'samplingMs': 6680,
        'decodeMs': 3960,
      });
      await tester.pump();
      await pending;
      expect(controller.run!.status, RunStatus.done);
      expect(controller.run!.stage(RunStageId.sampling).durationMs, 6680);
      controller.dispose();
    },
  );

  testWidgets(
    'gerar não pede a permissão de notificação: o diálogo tiraria o app da frente',
    (tester) async {
      final controller = start();
      final methods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            methods.add(call.method);
            if (call.method == 'generateImage') return finished.future;
            return null;
          });
      final pending = controller.generate('a glass greenhouse');
      await tester.pump();
      expect(methods, contains('generateImage'));
      expect(methods, isNot(contains('requestNotificationPermission')));

      finished.complete({'path': '/out.png', 'elapsedMs': 900});
      await tester.pump();
      await pending;
      controller.dispose();
    },
  );

  testWidgets('o cancelamento fecha a sessão como cancelada', (tester) async {
    final controller = start();
    final pending = controller.generate('a glass greenhouse');
    await tester.pump();
    finished.completeError(
      PlatformException(code: 'GENERATION_CANCELLED', message: 'Cancelada.'),
    );
    await tester.pump();
    await pending;
    expect(controller.run!.status, RunStatus.cancelled);
    controller.dispose();
  });
}
