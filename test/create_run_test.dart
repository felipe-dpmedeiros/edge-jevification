import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:edge_jevification/features/create/image/create_controls.dart';
import 'package:edge_jevification/features/run/live/hold_to_cancel.dart';
import 'package:edge_jevification/features/run/live/run_view.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';
import 'support/run_view_fixture.dart';

/// Criar com a tela de run no palco: ela assume enquanto o motor trabalha, continua ali como
/// resumo quando a imagem chega (a mesma tela, para a revelação acontecer no lugar), recolhe para
/// o palco comum e volta por "Rever o processo".
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  late File image;

  setUpAll(() async {
    image = File(
      '${Directory.systemTemp.createTempSync('lumen-create-run').path}/final.png',
    )..writeAsBytesSync(await scenePng(size: 256));
  });

  tearDownAll(() {
    // No Windows o decodificador pode ainda segurar o arquivo: a pasta temporária fica.
    try {
      if (image.parent.existsSync()) image.parent.deleteSync(recursive: true);
    } on FileSystemException {
      // Sem importância para o teste.
    }
  });

  Future<void> settle(WidgetTester tester, [int frames = 90]) async {
    for (var frame = 0; frame < frames; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('a run assume o palco, vira resumo no lugar, recolhe e volta', (
    tester,
  ) async {
    final finished = Completer<Map<Object?, Object?>>();
    final events = StreamController<RunEvent>.broadcast();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'imageCatalogV2':
          return catalogFixture(installed: {jevPack});
        case 'generateImage':
          return finished.future;
        case 'imageEngineStatus':
          return {
            'modelId': jevPack,
            'family': 'jeveration',
            'shortName': 'Jeveration',
            'installed': true,
            'phase': 'ready',
            'generationActive': !finished.isCompleted,
            'generationPhase': 'sampling',
            'memoryAvailableMb': 6000,
          };
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final store = SettingsStore.memory()
      ..saveSelection(
        const ModelSelection(cardId: 'jeveration', recipeId: 'instant'),
      );
    final harness = CreateHarness(store: store);
    harness.generation.runEventSource = (() => events.stream);
    addTearDown(harness.dispose);
    addTearDown(events.close);
    await harness.pump(tester, size: const Size(384, 854));
    await tester.runAsync(
      () => precacheImage(FileImage(image), tester.binding.rootElement!),
    );

    final pending = harness.generation.generate(
      'a glass greenhouse at sunrise',
    );
    var t = 1100;
    var seconds = 0.2;
    void layers(int from, int to) {
      for (var layer = from; layer <= to; layer++) {
        events.add(
          JevLayerEvent(
            t += 190,
            stage: 'backbone',
            layer: layer,
            layers: 32,
            seconds: seconds += 0.19,
            grid: jevLayerGrid(layer),
          ),
        );
      }
    }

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
      ..add(const JevStageEvent(900, stage: 'text', state: 'begin', seconds: 0))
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
    layers(1, 5);
    await settle(tester);

    // Gerando: a tela de run no palco, com o cancelar de segurar, e o palco dizendo a camada.
    expect(find.byType(RunView), findsOneWidget);
    // O cancelar fica na barra fixa, e não depois das leituras: sempre à vista.
    expect(
      find.descendant(
        of: find.byType(CreateActionBar),
        matching: find.byType(HoldToCancel),
      ),
      findsOneWidget,
    );
    expect(find.byType(HoldToCancel), findsOneWidget);
    expect(find.text('Gerando · Jeveration'), findsOneWidget);
    expect(find.text('camada 5 de 32'), findsOneWidget);
    final live = tester.state(find.byType(RunView));

    layers(6, 32);
    events
      ..add(JevStageEvent(t, stage: 'backbone', state: 'end', seconds: seconds))
      ..add(JevStageEvent(t, stage: 'head', state: 'begin', seconds: seconds))
      ..add(JevCodesEvent(t += 600, grid: jevCodesGrid()))
      ..add(
        JevStageEvent(t, stage: 'head', state: 'end', seconds: seconds += 0.6),
      )
      ..add(JevStageEvent(t, stage: 'decode', state: 'begin', seconds: seconds))
      ..add(
        JevStageEvent(
          t += 3920,
          stage: 'decode',
          state: 'end',
          seconds: seconds + 3.92,
        ),
      );
    // Os eventos chegam antes do resultado, como do worker.
    await settle(tester, 10);
    finished.complete({
      'path': image.path,
      'width': 512,
      'height': 512,
      'elapsedMs': 11900,
      'backend': 'CPU',
      'seed': 42,
      'steps': 1,
      'modelId': jevPack,
      'model': 'Jeveration · 512 px',
      'loadMs': 700,
      'conditioningMs': 200,
      'samplingMs': 6680,
      'decodeMs': 3960,
      'saveMs': 60,
      'peakMemoryMb': 4260,
    });
    await tester.pump();
    await pending;
    await settle(tester);

    // Pronta: a mesma tela, agora resumo, sem o cancelar e com o recolher.
    expect(harness.generation.isRunning, isFalse);
    expect(find.byType(RunView), findsOneWidget);
    expect(identical(tester.state(find.byType(RunView)), live), isTrue);
    expect(find.text('Pronta · Jeveration'), findsOneWidget);
    expect(find.byType(HoldToCancel), findsNothing);
    expect(find.textContaining('pensar 6,1 s'), findsOneWidget);

    await tester.tap(find.byTooltip('Recolher o processo'));
    await settle(tester);
    expect(find.byType(RunView), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('^Resultado: a glass greenhouse')),
      findsWidgets,
    );

    // Os detalhes dizem o modo que fez a imagem (uma passada), mesmo com outro modo escolhido
    // depois: os dois rodam com os mesmos arquivos.
    harness.catalog.selectRecipe('refined');
    await settle(tester, 10);

    // "Detalhes e tempos" traz o processo de volta enquanto a sessão existir.
    await tester.tap(find.byTooltip('Mais ações'));
    await settle(tester, 30);
    await tester.tap(find.text('Detalhes e tempos'));
    await settle(tester, 40);
    expect(find.text('Jeveration · 512 px · Instantâneo'), findsOneWidget);
    expect(find.text('Passadas'), findsOneWidget);
    await tester.tap(find.text('Rever o processo'));
    await settle(tester);
    expect(find.byType(RunView), findsOneWidget);
    expect(find.text('Pronta · Jeveration'), findsOneWidget);

    harness.dispose();
  });
}
