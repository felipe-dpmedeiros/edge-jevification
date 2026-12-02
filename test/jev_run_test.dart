import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/engine/run_prefs.dart';
import 'package:edge_jevification/core/engine/run_session.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:edge_jevification/features/create/image/create_controls.dart';
import 'package:edge_jevification/features/run/live/jev_stage.dart';
import 'package:edge_jevification/features/run/live/run_view.dart';
import 'package:edge_jevification/theme/app_theme.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';
import 'support/run_view_fixture.dart';

/// Jeveration: uma passada só, e a tela de run mostra o modelo por dentro (camadas, códigos,
/// pintura) a partir dos eventos `jev*` do worker.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List frame;
  late File finalImage;

  setUpAll(() async {
    await loadRunViewFonts();
    frame = await scenePng(size: 128, noise: 0.1);
    finalImage = File(
      '${Directory.systemTemp.createTempSync('lumen-jev').path}/final.png',
    )..writeAsBytesSync(await scenePng(size: 256));
  });

  tearDownAll(() {
    try {
      if (finalImage.parent.existsSync()) {
        finalImage.parent.deleteSync(recursive: true);
      }
    } on FileSystemException {
      // No Windows o decodificador pode segurar o arquivo.
    }
  });

  group('eventos', () {
    test('o canal entrega FloatArray como Float64List e a grade lê', () {
      final event = RunEvent.parse({
        'type': 'jevLayer',
        't': 1200,
        'stage': 'backbone',
        'layer': 5,
        'layers': 32,
        'seconds': 1.15,
        'w': 16,
        'h': 8,
        'rgb': Float64List.fromList(List.filled(384, 0.5)),
        'activity': Float64List.fromList(List.filled(128, 0.25)),
      });
      expect(event, isA<JevLayerEvent>());
      final layer = event! as JevLayerEvent;
      expect(layer.layer, 5);
      expect(layer.layers, 32);
      expect(layer.grid.width, 16);
      expect(layer.grid.height, 8);
      expect(layer.grid.rgb, isA<Float32List>());
      expect(layer.grid.meanValue, closeTo(0.25, 1e-6));
    });

    test('etapa, códigos, quadro e conversão', () {
      expect(
        RunEvent.parse({
          'type': 'jevStage',
          't': 10,
          'stage': 'decode',
          'state': 'begin',
          'seconds': 7.1,
        }),
        isA<JevStageEvent>()
            .having((e) => e.stage, 'stage', 'decode')
            .having((e) => e.begins, 'begins', isTrue),
      );
      expect(
        RunEvent.parse({
          'type': 'jevCodes',
          't': 10,
          'w': 16,
          'h': 8,
          'rgb': Float64List(384),
          'confidence': Float64List.fromList(List.filled(128, 0.9)),
        }),
        isA<JevCodesEvent>(),
      );
      expect(
        RunEvent.parse({
          'type': 'jevFrame',
          't': 10,
          'layer': 2,
          'layers': 24,
          'seconds': 7.5,
          'jpeg': Uint8List.fromList([1, 2, 3]),
        }),
        isA<JevFrameEvent>().having((e) => e.layer, 'layer', 2),
      );
      expect(
        RunEvent.parse({
          'type': 'jevConvert',
          't': 10,
          'file': 'decoder512.gguf',
          'done': 50,
          'total': 200,
        }),
        isA<JevConvertEvent>().having((e) => e.fraction, 'fraction', 0.25),
      );
    });

    test('um mapa torto vira nulo em vez de derrubar a geração', () {
      // Cores a menos que as células.
      expect(
        RunEvent.parse({
          'type': 'jevLayer',
          'w': 16,
          'h': 8,
          'rgb': Float64List(10),
          'activity': Float64List(128),
        }),
        isNull,
      );
      expect(RunEvent.parse({'type': 'jevFrame', 'layer': 2}), isNull);
      expect(RunEvent.parse({'type': 'jevCodes', 'w': 16}), isNull);
    });
  });

  group('sessão', () {
    test('guarda camadas, códigos e quadros na linha do tempo da trilha', () {
      final session = jevSession(
        layers: 32,
        codes: true,
        frames: 3,
        frame: frame,
      );
      expect(session.isJev, isTrue);
      expect(session.jevLayers, hasLength(32));
      expect(session.jevFrameStride, 2);
      expect(session.jevFrameSlots, 12);
      expect(session.jevTimelineLength, 32 + 1 + 12);
      expect(session.jevMomentsDone, 32 + 1 + 3);
      expect(session.jevMomentAt(5), isA<JevLayerMoment>());
      expect(session.jevMomentAt(33), isA<JevCodesMoment>());
      expect(
        session.jevMomentAt(35),
        isA<JevFrameMoment>().having((m) => m.index, 'index', 2),
      );
      // O que ainda não aconteceu não dá para rever.
      expect(session.jevMomentAt(40), isNull);
      expect(session.jevLatestPosition, 36);
      // As etapas de sempre acompanham: pensar é a "amostragem", pintar é decodificar.
      expect(session.currentStage, RunStageId.decode);
      expect(session.jevCurrentStage, JevStageId.decode);
      expect(
        session.jevStage(JevStageId.backbone).seconds,
        closeTo(32 * 0.19, 1e-6),
      );
    });

    test('a família chega no evento de início e avisa a tela', () {
      final session = RunSession(
        prompt: 'x',
        modelId: '',
        modelName: '',
        width: 512,
        height: 512,
      );
      var notified = 0;
      session.statusChanged.addListener(() => notified++);
      expect(session.isJev, isFalse);
      session.apply(
        const RunStarted(
          0,
          kind: 'generate',
          modelId: 'jeveration-512',
          modelName: 'Jeveration',
          family: 'jeveration',
          width: 512,
          height: 512,
          seed: 1,
          simulated: true,
        ),
      );
      expect(session.isJev, isTrue);
      expect(session.simulated, isTrue);
      expect(notified, greaterThan(0));
    });
  });

  group('tela de run', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    Future<void> pumpRun(WidgetTester tester, RunSession session) async {
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        final context = tester.binding.rootElement!;
        await precacheImage(MemoryImage(frame), context);
        await precacheImage(FileImage(finalImage), context);
      });
      final theme = buildLumenTheme();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'Roboto'),
          ),
          home: Scaffold(
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(LumenSpace.gutter),
                child: RunView(
                  session: session,
                  prefs: RunPrefs.memory(),
                  onCancel: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets(
      'pensando: o mosaico das camadas no lugar do latente e dos passos',
      (tester) async {
        final session = jevSession(layers: 5);
        await pumpRun(tester, session);
        expect(find.byType(JevStage), findsOneWidget);
        expect(find.text('PENSANDO · CAMADA 5/32'), findsOneWidget);
        expect(find.text('camada 5 de 32'), findsOneWidget);
        expect(find.text('PENSAR'), findsOneWidget);
        expect(find.text('DECIDIR'), findsOneWidget);
        expect(find.text('PINTAR'), findsOneWidget);
        expect(find.text('CAMADA'), findsOneWidget);
        expect(find.text('5/32'), findsOneWidget);
        expect(find.textContaining('tokens de decisão'), findsOneWidget);
        // Entre um evento e outro nada anima: a passada usa os núcleos.
        expect(tester.hasRunningAnimations, isFalse);

        // Uma camada nova repinta com uma transição curta, que termina sozinha.
        session.apply(
          JevLayerEvent(
            5000,
            stage: 'backbone',
            layer: 6,
            layers: 32,
            seconds: 1.34,
            grid: jevLayerGrid(6),
          ),
        );
        await tester.pump();
        expect(find.text('PENSANDO · CAMADA 6/32'), findsOneWidget);
        var elapsed = 0;
        while (tester.hasRunningAnimations && elapsed < 2000) {
          await tester.pump(const Duration(milliseconds: 16));
          elapsed += 16;
        }
        // Cada transição termina (140 ms; o primeiro quadro de uma simulação tem tempo zero)
        // nunca vira um laço.
        expect(elapsed, lessThanOrEqualTo(260));
        expect(tester.hasRunningAnimations, isFalse);
      },
    );

    testWidgets(
      'decidindo e pintando: códigos com confiança, quadros e trilha',
      (tester) async {
        final session = jevSession(
          layers: 32,
          codes: true,
          frames: 4,
          frame: frame,
        );
        await pumpRun(tester, session);
        expect(find.text('PINTANDO · CAMADA 8/24'), findsOneWidget);
        expect(find.text('quadro 4 de 12'), findsOneWidget);
        expect(find.text('CONFIANÇA'), findsOneWidget);
        expect(find.text('4/12'), findsOneWidget);
        expect(tester.hasRunningAnimations, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('arrastar pela trilha revê camadas e códigos já calculados', (
      tester,
    ) async {
      final session = jevSession(
        layers: 32,
        codes: true,
        frames: 2,
        frame: frame,
      );
      await pumpRun(tester, session);
      final rail = tester.getRect(
        find
            .descendant(
              of: find.byType(JevLayerRail),
              matching: find.byType(GestureDetector),
            )
            .first,
      );
      // A camada 3: a trilha tem 32 + 2 + 12 unidades e 16 px de folga entre trechos.
      final unit = (rail.width - 16) / 46;
      await tester.tapAt(Offset(rail.left + unit * 2.5, rail.center.dy));
      await tester.pump();
      expect(find.text('voltar ao vivo'), findsOneWidget);
      expect(find.text('CAMADA 3/32'), findsOneWidget);
      // Os códigos.
      await tester.tapAt(Offset(rail.left + unit * 33 + 8, rail.center.dy));
      await tester.pump();
      expect(find.textContaining('CÓDIGOS · CONFIANÇA'), findsOneWidget);
      // Um quadro que ainda não chegou não responde.
      await tester.tapAt(Offset(rail.right - unit * 0.5, rail.center.dy));
      await tester.pump();
      expect(find.textContaining('CÓDIGOS · CONFIANÇA'), findsOneWidget);
      await tester.tap(find.text('voltar ao vivo'));
      await settle(tester);
      expect(find.text('PINTANDO · CAMADA 4/24'), findsOneWidget);
    });

    testWidgets(
      'pronta: a imagem entra, as etapas viram barra e as leituras resumo',
      (tester) async {
        final session = jevSession(
          layers: 32,
          codes: true,
          frames: 12,
          frame: frame,
        );
        await pumpRun(tester, session);
        completeJevSession(session, finalImage.path);
        await tester.pump();
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.text('Pronta · Jeveration'), findsOneWidget);
        expect(find.text('IMAGEM · 512×512'), findsOneWidget);
        expect(find.textContaining('pensar 6,1 s'), findsOneWidget);
        expect(find.textContaining('pintar'), findsWidgets);
        expect(find.text('PENSAR'), findsWidgets);
        expect(find.text('TOTAL'), findsOneWidget);
        expect(find.text('11,9 s'), findsOneWidget);
        // A leitura de pensar é a mesma da legenda: o backbone, sem a cabeça.
        expect(find.text('6,1 s'), findsOneWidget);
        expect(tester.hasRunningAnimations, isFalse);
      },
    );

    testWidgets('simulação aparece no palco', (tester) async {
      final session = jevSession(layers: 2, simulated: true);
      await pumpRun(tester, session);
      expect(find.text('SIMULAÇÃO'), findsOneWidget);
    });
  });

  testWidgets(
    'Criar com o Jeveration: sem passos, sem ajustes, 512×512 em inglês, '
    'e a run pelo canal de eventos',
    (tester) async {
      const channel = MethodChannel(
        'io.github.felipedpmedeiros.edgejevification/ai_host',
      );
      final finished = Completer<Map<Object?, Object?>>();
      final events = StreamController<RunEvent>.broadcast();
      final requests = <Map<Object?, Object?>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'imageCatalogV2':
            return catalogFixture(installed: {jevPack});
          case 'generateImage':
            requests.add(call.arguments as Map<Object?, Object?>);
            return finished.future;
          case 'imageEngineStatus':
            return {
              'modelId': jevPack,
              'family': 'jeveration',
              'shortName': 'Jeveration',
              'installed': true,
              'phase': 'ready',
              'generationActive': !finished.isCompleted,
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
      await harness.generation.refreshStatus();
      await tester.pump();

      // Os controles seguem a família: formato fixo, sem "Ajustes da geração".
      expect(find.text('512×512 · EN'), findsOneWidget);
      expect(find.text('Ajustes da geração'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(RecipeRow),
          matching: find.textContaining('passos'),
        ),
        findsNothing,
      );

      final pending = harness.generation.generate(
        'a glass greenhouse at sunrise',
      );
      expect(harness.generation.run?.isJev, isTrue);
      events.add(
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
      );
      events.add(
        const JevStageEvent(200, stage: 'text', state: 'begin', seconds: 0),
      );
      for (var layer = 1; layer <= 12; layer++) {
        events.add(
          JevLayerEvent(
            200 + layer * 190,
            stage: 'backbone',
            layer: layer,
            layers: 32,
            seconds: 0.2 + layer * 0.19,
            grid: jevLayerGrid(layer),
          ),
        );
      }
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(JevStage), findsOneWidget);
      expect(find.text('PENSANDO · CAMADA 12/32'), findsOneWidget);
      expect(harness.generation.run!.jevLayers, hasLength(12));
      expect(requests.single['modelId'], jevPack);

      finished.complete({
        'path': finalImage.path,
        'width': 512,
        'height': 512,
        'elapsedMs': 11900,
        'backend': 'CPU',
        'seed': 42,
        'steps': 1,
        'modelId': jevPack,
      });
      await tester.pump();
      await pending;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(harness.generation.isRunning, isFalse);
      harness.dispose();
    },
  );
}
