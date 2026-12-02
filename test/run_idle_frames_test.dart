import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:edge_jevification/features/run/live/run_view.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';
import 'support/run_view_fixture.dart';

/// Medido no celular de teste: com um indicador girando no botão Gerar, a tela pedia 312 quadros
/// em 5 s sem ninguém tocar nela, e a thread de desenho tirava de 16% a 19% da geração. A passada
/// do Jeveration usa os mesmos núcleos rápidos: com a tela parada entre duas leituras do motor,
/// nada pode pedir quadro; aqui só a consulta de status, uma vez por segundo, redesenha.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  Map<String, Object?> status(String phase) => {
    'modelId': jevPack,
    'family': 'jeveration',
    'shortName': 'Jeveration',
    'installed': true,
    'phase': 'ready',
    'generationActive': true,
    'generationPhase': phase,
    'memoryAvailableMb': 6000,
  };

  CreateHarness jeveration() {
    final store = SettingsStore.memory()
      ..saveSelection(
        const ModelSelection(cardId: 'jeveration', recipeId: 'instant'),
      );
    return CreateHarness(store: store);
  }

  for (final phase in ['loading', 'sampling']) {
    testWidgets('gerando ($phase), a tela parada não pede quadros', (
      tester,
    ) async {
      final finished = Completer<Map<Object?, Object?>>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'imageCatalogV2':
            return catalogFixture(installed: {jevPack});
          case 'generateImage':
            return finished.future;
          case 'imageEngineStatus':
            return status(phase);
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final harness = jeveration();
      addTearDown(harness.dispose);
      // A tela do celular de teste: 384 × 854 dp.
      await harness.pump(tester, size: const Size(384, 854));

      unawaited(harness.generation.generate('a glass greenhouse at sunrise'));
      // Duas leituras do motor e o tempo de a tela assentar.
      for (var frame = 0; frame < 160; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(harness.generation.isRunning, isTrue);
      expect(find.textContaining('Gerando', skipOffstage: false), findsWidgets);

      // Cinco segundos sem toque: a medição do aparelho deu 312 quadros com o indicador girando.
      var wanted = 0;
      for (var frame = 0; frame < 312; frame++) {
        if (tester.binding.hasScheduledFrame) wanted++;
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        wanted,
        lessThan(12),
        reason:
            'algo anima em laço durante a geração: $wanted quadros pedidos em 5 s',
      );

      finished.completeError(
        PlatformException(code: 'GENERATION_CANCELLED', message: 'Cancelada.'),
      );
      for (var frame = 0; frame < 90; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      harness.dispose();
    });
  }

  // O caminho do motor de hoje: os eventos chegam, a consulta de status para no primeiro, e a
  // tela de run fica no palco. Entre duas camadas ninguém pede quadro; o relógio do cabeçalho
  // troca uma vez por segundo, a partir de um temporizador.
  testWidgets(
    'gerando com eventos do motor, a tela de run parada não pede quadros',
    (tester) async {
      final finished = Completer<Map<Object?, Object?>>();
      final events = StreamController<RunEvent>.broadcast();
      var statusReads = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'imageCatalogV2':
            return catalogFixture(installed: {jevPack});
          case 'generateImage':
            return finished.future;
          case 'imageEngineStatus':
            statusReads++;
            return status('sampling');
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final harness = jeveration();
      harness.generation.runEventSource = (() => events.stream);
      addTearDown(harness.dispose);
      addTearDown(events.close);
      await harness.pump(tester, size: const Size(384, 854));

      unawaited(harness.generation.generate('a glass greenhouse at sunrise'));
      events
        ..add(
          const RunStarted(
            0,
            kind: 'generate',
            modelId: jevPack,
            modelName: 'Jeveration',
            family: 'jeveration',
            width: 512,
            height: 512,
            seed: 42,
          ),
        )
        ..add(const RunPhaseChanged(300, 'loading'))
        ..add(
          const JevStageEvent(900, stage: 'text', state: 'begin', seconds: 0),
        )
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
      for (var layer = 1; layer <= 5; layer++) {
        events.add(
          JevLayerEvent(
            1100 + layer * 190,
            stage: 'backbone',
            layer: layer,
            layers: 32,
            seconds: 0.2 + layer * 0.19,
            grid: jevLayerGrid(layer),
          ),
        );
      }
      for (var frame = 0; frame < 160; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(harness.generation.isRunning, isTrue);
      expect(find.byType(RunView), findsOneWidget);
      expect(harness.generation.run!.jevLayers, hasLength(5));
      final readsBefore = statusReads;

      var wanted = 0;
      for (var frame = 0; frame < 312; frame++) {
        if (tester.binding.hasScheduledFrame) wanted++;
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        wanted,
        0,
        reason:
            'algo anima em laço durante a geração: $wanted quadros pedidos em 5 s',
      );
      // Com eventos a tela não consulta o motor.
      expect(statusReads, readsBefore);

      finished.completeError(
        PlatformException(code: 'GENERATION_CANCELLED', message: 'Cancelada.'),
      );
      for (var frame = 0; frame < 90; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      harness.dispose();
    },
  );
}
