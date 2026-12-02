import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/engine/run_prefs.dart';
import 'package:edge_jevification/core/engine/run_session.dart';
import 'package:edge_jevification/features/run/live/hold_to_cancel.dart';
import 'package:edge_jevification/features/run/live/run_view.dart';
import 'package:edge_jevification/theme/app_theme.dart';

import 'support/run_view_fixture.dart';

/// A tela de run do Jeveration em 360 × 800 dp: os goldens da passada (pensando, pintando,
/// pronta) e o que vale em qualquer momento dela (cancelar, movimento reduzido, leituras).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Uint8List frame;
  late File finalImage;

  setUpAll(() async {
    await loadRunViewFonts();
    frame = await scenePng(size: 128, noise: 0.1);
    finalImage = File(
      '${Directory.systemTemp.createTempSync('lumen-run').path}/final.png',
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

  /// Deixa as molas chegarem: o primeiro quadro de uma simulação tem tempo zero, então um
  /// `pump` só, por longo que seja, não a move.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 90; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// 360 × 800 dp, o Android compacto mais comum e mais estreito que o celular de teste (384 × 854 dp com a
  /// densidade que ele usa): o que cabe aqui cabe lá. A 2× os goldens ficam com menos da metade
  /// do tamanho e o desenho é o mesmo.
  Future<void> pumpRun(
    WidgetTester tester,
    RunSession session, {
    RunPrefs? prefs,
    double textScale = 1,
    VoidCallback? onCancel,
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      // As imagens são decodificadas fora do relógio falso; o palco as acha no cache.
      final context = tester.binding.rootElement!;
      await precacheImage(MemoryImage(frame), context);
      await precacheImage(FileImage(finalImage), context);
    });
    final theme = buildLumenTheme();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        // A fonte do aparelho não existe no teste: sem nomear a Roboto o texto vira caixas.
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'Roboto'),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(LumenSpace.gutter),
              child: RunView(
                session: session,
                prefs: prefs ?? RunPrefs.memory(),
                onCancel: onCancel ?? () {},
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  RunSession painting() =>
      jevSession(layers: 32, codes: true, frames: 6, frame: frame);

  testWidgets('pensando: as camadas no palco e o cancelar à mão', (
    tester,
  ) async {
    await pumpRun(tester, jevSession(layers: 12));
    expect(find.text('Gerando · Jeveration'), findsOneWidget);
    expect(find.text('PENSANDO · CAMADA 12/32'), findsOneWidget);
    expect(find.text('camada 12 de 32'), findsOneWidget);
    expect(find.text('Segurar para cancelar'), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/run_thinking.png'),
    );
  });

  testWidgets('pintando: os códigos no canto e os quadros do decodificador', (
    tester,
  ) async {
    await pumpRun(tester, painting());
    expect(find.text('PINTANDO · CAMADA 12/24'), findsOneWidget);
    expect(find.text('quadro 6 de 12'), findsOneWidget);
    expect(find.text('CONFIANÇA'), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/run_painting.png'),
    );
  });

  testWidgets('pronta: vira o resumo, com a barra de etapas', (tester) async {
    final session = jevSession(
      layers: 32,
      codes: true,
      frames: 12,
      frame: frame,
    );
    completeJevSession(session, finalImage.path);
    await pumpRun(tester, session);
    expect(find.text('Pronta · Jeveration'), findsOneWidget);
    expect(find.text('IMAGEM · 512×512'), findsOneWidget);
    expect(find.text('TOTAL'), findsOneWidget);
    expect(find.textContaining('pensar 6,1 s'), findsOneWidget);
    expect(find.byType(HoldToCancel), findsNothing);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/run_done.png'),
    );
  });

  testWidgets('com o texto do sistema em 1,35 nada estoura', (tester) async {
    await pumpRun(tester, painting(), textScale: 1.35);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/run_painting_text_135.png'),
    );
  });

  testWidgets('cancelar exige segurar um segundo inteiro', (tester) async {
    var cancelled = 0;
    await pumpRun(tester, jevSession(layers: 12), onCancel: () => cancelled++);
    final button = tester.getCenter(find.byType(HoldToCancel));

    // Soltar antes desfaz.
    var gesture = await tester.startGesture(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Continue segurando'), findsOneWidget);
    expect(cancelled, 0);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(cancelled, 0);
    expect(find.text('Segurar para cancelar'), findsOneWidget);

    // Segurar até o fim cancela, uma vez só.
    gesture = await tester.startGesture(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(cancelled, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(cancelled, 1);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(cancelled, 1);
  });

  testWidgets('com movimento reduzido nada desliza nem escala', (tester) async {
    final session = jevSession(layers: 32, codes: true);
    await pumpRun(tester, session, reduceMotion: true);
    // O primeiro quadro do decodificador recolhe o mosaico para o canto: de uma vez.
    session.apply(
      JevFrameEvent(9000, layer: 2, layers: 24, seconds: 7.4, jpeg: frame),
    );
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);

    // A imagem pronta entra no tamanho final, sem a mola de 0,97 a 1.
    completeJevSession(session, finalImage.path);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final reveal = tester.widget<Transform>(
      find
          .ancestor(
            of: find.byKey(ValueKey(finalImage.path)),
            matching: find.byType(Transform),
          )
          .first,
    );
    expect(reveal.transform.getMaxScaleOnAxis(), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recolher as leituras deixa a linha de resumo', (tester) async {
    final session = painting();
    final prefs = RunPrefs.memory();
    await pumpRun(tester, session, prefs: prefs);
    expect(find.text('RAM LIVRE'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Mostrar ou recolher as leituras'));
    await settle(tester);
    expect(prefs.compact, isTrue);
    // O mesmo quadro que o palco anuncia: o sexto de doze.
    expect(find.text('quadro 6 de 12'), findsOneWidget);
    expect(find.textContaining('pintura 6/12'), findsOneWidget);
    expect(find.textContaining('CPU 3,8/8'), findsOneWidget);
    // A memória da linha é a livre, e a linha diz.
    expect(find.textContaining('GB livres'), findsOneWidget);
    completeJevSession(session, finalImage.path);
    await settle(tester);
    expect(find.textContaining('GB usados'), findsOneWidget);
    expect(find.textContaining('pico 4,2/8'), findsOneWidget);
  });
}
