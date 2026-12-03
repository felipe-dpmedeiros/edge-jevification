import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/engine/run_prefs.dart';
import 'package:edge_jevification/core/engine/run_session.dart';
import 'package:edge_jevification/core/generation_timings.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:edge_jevification/features/create/create_draft.dart';
import 'package:edge_jevification/features/create/image/create_controls.dart';
import 'package:edge_jevification/features/edit/jev_edit_screen.dart';
import 'package:edge_jevification/features/gallery/gallery_screen.dart';
import 'package:edge_jevification/features/gallery/image_viewer.dart';
import 'package:edge_jevification/features/run/live/jev_stage.dart';
import 'package:edge_jevification/features/run/live/jev_words.dart';
import 'package:edge_jevification/features/run/live/run_view.dart';
import 'package:edge_jevification/theme/app_theme.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';
import 'support/run_view_fixture.dart';

/// Os GIFs das cabeças densas (Foto 3D, Foco, Luz): o pedido, a run com as 432 consultas e os
/// quadros do GIF, o resultado e a Galeria.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );
  late Directory temp;
  late File gif;
  late Uint8List frame;

  setUpAll(() async {
    await loadRunViewFonts();
    frame = await scenePng(size: 128, noise: 0.1);
  });

  setUp(() {
    temp = Directory.systemTemp.createTempSync('jev-gif-');
    gif = File('${temp.path}/jeveration-giffocus-1-7.gif')
      ..writeAsBytesSync(_twoFrameGif);
  });

  tearDown(() {
    try {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    } on FileSystemException {
      // No Windows o decodificador pode segurar o arquivo.
    }
  });

  group('pedido e sessão', () {
    test('o início da run traz a tarefa', () {
      final event = RunEvent.parse({
        'type': 'start',
        't': 0,
        'kind': 'reference',
        'family': 'jeveration',
        'width': 512,
        'height': 512,
        'task': 'giffocus',
      });
      expect(
        event,
        isA<RunStarted>().having((e) => e.task, 'task', 'giffocus'),
      );
    });

    test('dos 60 quadros do GIF chegam 11: um a cada décimo e o último', () {
      expect(RunSession.shownAnimationFrames(60), 11);
      expect(RunSession.shownAnimationFrames(20), 11);
      expect(RunSession.shownAnimationFrames(8), 8);
      expect(RunSession.shownAnimationFrames(1), 1);
    });

    test(
      'um efeito animado reserva os quadros do GIF; uma edição, os da pintura',
      () {
        final animated = gifSession(task: 'gif3d', jpeg: frame);
        expect(animated.animates, isTrue);
        expect(animated.jevDecoderLayers, 60);
        expect(animated.jevFrameSlots, 11);

        // Sem a tarefa no pedido, o evento de início confirma.
        final late = RunSession(
          prompt: '',
          modelId: jevEditPack,
          modelName: 'Jeveration',
          width: 512,
          height: 512,
        )..apply(_started('giflight'));
        expect(late.animates, isTrue);
        expect(JevWords(late).relief, isTrue);
        expect(JevWords(late).decidingStatus, 'lendo o relevo');
        expect(JevWords(animated).decidingStatus, 'lendo a profundidade');

        final edit = RunSession(
          prompt: '',
          modelId: jevEditPack,
          modelName: 'Jeveration',
          width: 512,
          height: 512,
          task: 'anime',
        );
        expect(edit.animates, isFalse);
        expect(edit.jevFrameSlots, 12);
      },
    );

    test('resultado e item da galeria sabem que são GIF', () {
      final result = NativeImageResult.fromMap({
        'path': gif.path,
        'width': 512,
        'height': 512,
        'elapsedMs': 61000,
        'backend': 'CPU',
        'jevTask': 'giffocus',
        'format': 'gif',
        'conditioningMs': 2100,
        'samplingMs': 9000,
        'decodeMs': 30000,
      });
      expect(result.isAnimated, isTrue);
      expect(result.jevTask, 'giffocus');
      final line = timingSummaryLine(result)!;
      expect(line, contains('foto 2,1 s'));
      expect(line, contains('animar 30,0 s'));
      expect(line, isNot(contains('pintar')));

      expect(
        GalleryItem.fromMap({
          'path': '/x/jeveration-gif3d-1-1.gif',
          'createdAtMs': 1,
        }).isAnimated,
        isTrue,
      );
      expect(
        GalleryItem.fromMap({
          'path': '/x/jeveration-anime-1-1.png',
          'createdAtMs': 1,
          'jevTask': 'anime',
        }).isAnimated,
        isFalse,
      );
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
        await precacheImage(MemoryImage(frame), tester.binding.rootElement!);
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

    testWidgets('lendo a foto: as palavras do GIF desde o começo', (
      tester,
    ) async {
      await pumpRun(tester, gifSession(task: 'gif3d', jpeg: frame));
      expect(find.text('Animando a foto · Jeveration'), findsOneWidget);
      expect(find.text('Foto 3D · GIF'), findsOneWidget);
      expect(find.text('LENDO A FOTO'), findsOneWidget);
      expect(find.text('lendo a foto'), findsOneWidget);
      expect(find.text('ANIMAR'), findsOneWidget);
      expect(find.text('PINTAR'), findsNothing);
      expect(
        find.textContaining(
          'Foto  ›  Pensar  ›  Decidir  ›  Animar',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.textContaining('432 consultas'), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('pensando: o mosaico das 432 consultas, em 24 × 18', (
      tester,
    ) async {
      await pumpRun(tester, gifSession(task: 'gif3d', layers: 5, jpeg: frame));
      expect(find.text('PENSANDO · CAMADA 5/32'), findsOneWidget);
      expect(find.textContaining('consultas densas'), findsOneWidget);
      final mosaic = tester.widget<JevMosaicView>(find.byType(JevMosaicView));
      expect(mosaic.grid!.width, 24);
      expect(mosaic.grid!.height, 18);
      expect(find.text('CONSULTAS'), findsOneWidget);
      expect(find.text('432'), findsOneWidget);
      expect(find.text('CONFIANÇA'), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('animando: a profundidade no canto e os quadros do GIF', (
      tester,
    ) async {
      await pumpRun(
        tester,
        gifSession(
          task: 'giffocus',
          layers: 32,
          codes: true,
          frames: 3,
          jpeg: frame,
        ),
      );
      expect(find.text('ANIMANDO · QUADRO 13/60'), findsOneWidget);
      expect(find.text('quadro 13 de 60'), findsOneWidget);
      expect(find.text('QUADROS'), findsOneWidget);
      expect(find.text('3/11'), findsOneWidget);
      expect(find.textContaining('confiança'), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pronta: o GIF no lugar da imagem e os quadros no resumo', (
      tester,
    ) async {
      final session = gifSession(
        task: 'giffocus',
        layers: 32,
        codes: true,
        frames: 11,
        jpeg: frame,
      );
      await pumpRun(tester, session);
      session
        ..apply(
          const JevStageEvent(
            41000,
            stage: 'decode',
            state: 'end',
            seconds: 40,
          ),
        )
        ..apply(const RunEnded(41100, ok: true))
        ..complete(
          NativeImageResult(
            path: gif.path,
            width: 512,
            height: 512,
            elapsedMs: 41900,
            backend: 'CPU',
            steps: 1,
            loadMs: 700,
            conditioningMs: 2000,
            samplingMs: 9000,
            decodeMs: 29000,
            jevTask: 'giffocus',
            format: 'gif',
          ),
        );
      await settle(tester);
      expect(find.text('Pronta · Jeveration'), findsOneWidget);
      expect(find.text('GIF · 512×512'), findsOneWidget);
      expect(find.text('32 camadas · 60 quadros'), findsOneWidget);
      expect(find.text('60'), findsOneWidget);
      expect(find.text('ANIMAR'), findsWidgets);
    });

    testWidgets(
      'outro efeito na mesma foto: direto aos quadros, sem camadas nem cabeça',
      (tester) async {
        // Antes do primeiro quadro: o mosaico vazio diz por que não há leitura nova.
        await pumpRun(
          tester,
          gifSession(task: 'gif3d', reused: true, jpeg: frame),
        );
        expect(find.textContaining('já passou pelo modelo'), findsOneWidget);
        expect(find.text('animando'), findsOneWidget);

        final session = gifSession(
          task: 'gif3d',
          reused: true,
          frames: 2,
          jpeg: frame,
        );
        await pumpRun(tester, session);
        expect(find.text('ANIMANDO · QUADRO 7/60'), findsOneWidget);
        // Nada foi decidido nesta passada: o canto fica sem mosaico.
        expect(find.byType(JevMosaicView), findsNothing);
        expect(find.text('2/11'), findsOneWidget);

        session
          ..apply(
            const JevStageEvent(
              9000,
              stage: 'decode',
              state: 'end',
              seconds: 8,
            ),
          )
          ..apply(const RunEnded(9100, ok: true))
          ..complete(
            NativeImageResult(
              path: gif.path,
              width: 512,
              height: 512,
              elapsedMs: 9800,
              backend: 'CPU',
              steps: 1,
              conditioningMs: 40,
              decodeMs: 6000,
              jevTask: 'gif3d',
              format: 'gif',
            ),
          );
        await settle(tester);
        expect(find.text('GIF · 512×512'), findsOneWidget);
        expect(find.text('profundidade já lida · 60 quadros'), findsOneWidget);
        expect(find.textContaining('32 camadas'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Galeria', () {
    late List<String> events;

    Future<void> openGallery(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => null);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      events = [];
      final items = [
        GalleryItem(
          path: gif.path,
          createdAtMs: 2,
          kind: 'edited',
          prompt: 'Foco (GIF)',
          seed: 7,
          modelName: 'Jeveration',
          width: 512,
          height: 512,
          elapsedMs: 61000,
          photoMode: 'edit',
          jevTask: 'giffocus',
          format: 'gif',
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildLumenTheme(),
          home: GalleryScreen(
            items: items,
            onEdit: (item) => events.add('edit'),
            onVariation: (item) => events.add('variation'),
            onRecreate: (item) => events.add('recreate ${item.jevTask}'),
            onUseAsReference: (item) => events.add('reference'),
            onRefresh: () async {},
            onCreate: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a grade marca o GIF, e o visualizador só recria ou exporta', (
      tester,
    ) async {
      await openGallery(tester);
      expect(find.text('GIF'), findsOneWidget);
      expect(find.text('EDIÇÃO'), findsNothing);
      expect(find.textContaining('Animação'), findsOneWidget);

      await tester.tap(find.text('Foco (GIF)'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewer), findsOneWidget);
      expect(find.text('Recriar'), findsOneWidget);
      expect(find.text('Exportar'), findsOneWidget);
      for (final label in ['Editar', 'Variação', 'Referência', 'Mais']) {
        expect(find.text(label), findsNothing, reason: label);
      }
      await tester.tap(find.text('Recriar'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewer), findsNothing);
      expect(events, ['recreate giffocus']);
    });

    testWidgets('os detalhes falam de animação, sem semente nem prompt', (
      tester,
    ) async {
      await openGallery(tester);
      await tester.longPress(find.text('Foco (GIF)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver detalhes'));
      await tester.pumpAndSettle();
      expect(find.text('Detalhes da animação'), findsOneWidget);
      expect(find.text('Efeito'), findsOneWidget);
      expect(find.text('GIF em laço'), findsOneWidget);
      expect(find.text('Seed'), findsNothing);
      expect(find.text('Copiar prompt'), findsNothing);
      expect(find.text('Editar'), findsNothing);
      await tester.ensureVisible(find.text('Recriar'));
      await tester.tap(find.text('Recriar'));
      await tester.pumpAndSettle();
      expect(events, ['recreate giffocus']);
    });

    testWidgets('parado enquanto o motor gera', (tester) async {
      final idle = ValueNotifier(false);
      addTearDown(idle.dispose);
      tester.view.physicalSize = const Size(360, 800) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLumenTheme(),
          home: GalleryScreen(
            items: [GalleryItem(path: gif.path, createdAtMs: 1, format: 'gif')],
            animate: idle,
            onEdit: (_) {},
            onVariation: (_) {},
            onRecreate: (_) {},
            onUseAsReference: (_) {},
            onRefresh: () async {},
            onCreate: () {},
          ),
        ),
      );
      bool ticking() => TickerMode.of(tester.element(find.byType(Image).first));
      expect(ticking(), isFalse);
      idle.value = true;
      await tester.pump();
      expect(ticking(), isTrue);
    });
  });

  group('Editar e Criar', () {
    const plain = ModelSelection(cardId: 'jeveration', recipeId: 'instant');
    final withEdit = plain.withAddOn('vision', true);
    late List<Map<Object?, Object?>> requests;
    late Completer<Map<Object?, Object?>> finished;
    late StreamController<RunEvent> events;

    void mockHost() {
      requests = [];
      finished = Completer();
      events = StreamController<RunEvent>.broadcast();
      addTearDown(events.close);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'imageCatalogV2':
            return catalogFixture(installed: {jevEditPack});
          case 'generateImage':
            requests.add(call.arguments as Map<Object?, Object?>);
            return finished.future;
          case 'imageEngineStatus':
            return {
              'modelId': jevEditPack,
              'family': 'jeveration',
              'shortName': 'Jeveration',
              'installed': true,
              'phase': 'ready',
              'generationActive': false,
              'memoryAvailableMb': 6000,
            };
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    testWidgets(
      'Editar: os três efeitos num grupo próprio, e o botão diz Animar',
      (tester) async {
        mockHost();
        final store = SettingsStore.memory()..saveSelection(withEdit);
        final harness = CreateHarness(store: store);
        addTearDown(harness.dispose);
        var started = 0;
        await harness.pumpScreen(
          tester,
          harness.wrap(
            JevEditScreen(draft: harness.draft, onStart: () => started++),
          ),
          size: const Size(384, 854),
        );
        expect(find.text('ANIMAR (GIF)'), findsOneWidget);
        for (final label in ['Foto 3D', 'Foco', 'Luz']) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        expect(find.text('Escolha uma foto'), findsOneWidget);
        // Os blocos dos efeitos têm a altura dos das tarefas.
        Size tile(String label) => tester.getSize(
          find
              .ancestor(of: find.text(label), matching: find.byType(Material))
              .first,
        );
        expect(tile('Foco').height, closeTo(tile('Anime').height, 0.5));

        await tester.tap(find.text('Foco'));
        await tester.pump();
        expect(harness.draft.jevTask, JevTask.gifFocus);
        expect(find.textContaining('Sai um GIF de 512 × 512'), findsOneWidget);

        harness.draft.setPhotos([
          ImageSourceRef.file(gif.path),
        ], mode: PhotoMode.edit);
        await tester.pump();
        final button = find.text('Animar · Foco');
        await tester.scrollUntilVisible(
          button,
          200,
          scrollable: find
              .descendant(
                of: find.byType(JevEditScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(button);
        expect(started, 1);
      },
    );

    testWidgets(
      'Criar: Animar pede o GIF sem texto, e o resultado tem as ações de um GIF',
      (tester) async {
        mockHost();
        final store = SettingsStore.memory()..saveSelection(withEdit);
        final harness = CreateHarness(store: store);
        harness.generation.runEventSource = (() => events.stream);
        addTearDown(harness.dispose);
        harness.draft
          ..setPhotos([ImageSourceRef.file(gif.path)], mode: PhotoMode.edit)
          ..setJevTask(JevTask.gif3d);
        await harness.pump(tester, size: const Size(384, 854));
        await harness.generation.refreshStatus();
        await tester.pump();
        expect(find.text('Animar · ~1 min'), findsOneWidget);

        await tester.tap(find.text('Animar · ~1 min'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(requests.single['jevTask'], 'gif3d');
        expect(requests.single['prompt'], '');
        final run = harness.generation.run!;
        expect(run.animates, isTrue);
        expect(run.prompt, 'Foto 3D · GIF');
        events.add(_started('gif3d'));
        await tester.pump();
        expect(find.text('Animando a foto · Jeveration'), findsOneWidget);

        finished.complete({
          'path': gif.path,
          'width': 512,
          'height': 512,
          'elapsedMs': 61000,
          'backend': 'CPU',
          'seed': 7,
          'steps': 1,
          'modelId': jevEditPack,
          'prompt': 'Foto 3D (GIF)',
          'jevTask': 'gif3d',
          'format': 'gif',
        });
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(harness.generation.isRunning, isFalse);
        expect(harness.generation.lastImage!.prompt, 'Foto 3D (GIF)');
        // O resumo da run fica no palco, e as ações do resultado logo abaixo.
        final actions = find.byType(ResultActions);
        await tester.scrollUntilVisible(
          actions,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const PageStorageKey('create-image-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(actions, findsOneWidget);
        expect(
          find.descendant(of: actions, matching: find.text('Outro efeito')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: actions, matching: find.text('Variação')),
          findsNothing,
        );
        final other = find.descendant(
          of: actions,
          matching: find.text('Outro efeito'),
        );
        await tester.ensureVisible(other);
        await tester.pump();
        await tester.tap(other);
        expect(harness.opened, ['editor']);
        harness.dispose();
      },
    );
  });
}

RunStarted _started(String task) => RunStarted(
  0,
  kind: 'reference',
  modelId: jevEditPack,
  modelName: 'Jeveration',
  family: 'jeveration',
  width: 512,
  height: 512,
  seed: 7,
  task: task,
);

/// As 432 consultas densas (24 × 18) de uma camada, ou a leitura da cabeça: a profundidade na
/// rampa do motor, perto embaixo.
JevGrid denseGrid({double value = 0.3}) {
  const width = 24, height = 18;
  final rgb = Float32List(width * height * 3);
  final values = Float32List(width * height);
  for (var cell = 0; cell < width * height; cell++) {
    final near = (cell ~/ width) / (height - 1);
    rgb[cell * 3] = near;
    rgb[cell * 3 + 1] = 0.2 + 0.3 * near;
    rgb[cell * 3 + 2] = 1 - near;
    values[cell] = value;
  }
  return JevGrid(width, height, rgb, values);
}

/// Uma passada de um efeito animado parada num ponto: a foto lida, [layers] camadas, a leitura
/// da cabeça com [codes] e [frames] quadros do GIF de 60 (o 1, o 7, o 13…). Com [reused], outro
/// efeito na mesma foto: o motor já tinha o mapa e vai da foto direto aos quadros.
RunSession gifSession({
  required String task,
  int layers = 0,
  bool codes = false,
  int frames = 0,
  bool reused = false,
  required Uint8List jpeg,
}) {
  final session = RunSession(
    prompt:
        '${switch (task) {
          'gif3d' => 'Foto 3D',
          'giffocus' => 'Foco',
          _ => 'Luz',
        }} · GIF',
    modelId: jevEditPack,
    modelName: 'Jeveration',
    width: 512,
    height: 512,
    family: 'jeveration',
    task: task,
    startedAt: DateTime(2026, 12, 2, 10),
    clock: () => DateTime(2026, 12, 2, 10, 0, 5 + frames),
  )..noteMemory(6500);
  var t = 900;
  session
    ..apply(_started(task))
    ..apply(const RunPhaseChanged(300, 'loading'))
    ..apply(JevStageEvent(t, stage: 'text', state: 'begin', seconds: 0));
  if (layers == 0 && !reused) return session;
  session
    ..apply(JevStageEvent(t += 2000, stage: 'text', state: 'end', seconds: 2))
    ..apply(
      JevStageEvent(
        t,
        stage: reused ? 'decode' : 'backbone',
        state: 'begin',
        seconds: 2,
      ),
    );
  var seconds = 2.0;
  for (var layer = 1; layer <= layers; layer++) {
    seconds += 0.25;
    session.apply(
      JevLayerEvent(
        t += 250,
        stage: 'backbone',
        layer: layer,
        layers: 32,
        seconds: seconds,
        grid: denseGrid(value: 0.5 / layer),
      ),
    );
  }
  if (layers >= 32) {
    session
      ..apply(
        JevStageEvent(t, stage: 'backbone', state: 'end', seconds: seconds),
      )
      ..apply(
        JevStageEvent(t, stage: 'head', state: 'begin', seconds: seconds),
      );
  }
  if (codes) {
    seconds += 0.4;
    session
      ..apply(JevCodesEvent(t += 400, grid: denseGrid(value: 1)))
      ..apply(JevStageEvent(t, stage: 'head', state: 'end', seconds: seconds))
      ..apply(
        JevStageEvent(t, stage: 'decode', state: 'begin', seconds: seconds),
      );
  }
  for (var index = 0; index < frames; index++) {
    seconds += 2.5;
    session.apply(
      JevFrameEvent(
        t += 2500,
        layer: index == 10 ? 60 : 1 + index * 6,
        layers: 60,
        seconds: seconds,
        jpeg: jpeg,
      ),
    );
  }
  return session;
}

/// Um GIF de 1 × 1 com dois quadros em laço (preto e branco, 10 cs cada).
final _twoFrameGif = Uint8List.fromList([
  ...'GIF89a'.codeUnits,
  1, 0, 1, 0, 0x80, 0, 0, // tela 1 × 1, tabela global de 2 cores
  0, 0, 0, 255, 255, 255,
  0x21, 0xFF, 11, ...'NETSCAPE2.0'.codeUnits, 3, 1, 0, 0, 0, // laço infinito
  for (final pixel in [0x44, 0x4C]) ...[
    0x21, 0xF9, 4, 0, 10, 0, 0, 0, // 10 cs
    0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0,
    2, 2, pixel, 1, 0, // LZW: limpa, o índice 0 (ou 1), fim
  ],
  0x3B,
]);
