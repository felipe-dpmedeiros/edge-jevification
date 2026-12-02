import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/features/gallery/gallery_screen.dart';
import 'package:edge_jevification/features/gallery/image_viewer.dart';
import 'package:edge_jevification/theme/app_theme.dart';

import 'support/golden_fonts.dart';
import 'support/test_png.dart';

/// A Galeria com visualizador próprio (fase 5): tocar abre a imagem em tela preta com as ações;
/// Excluir pede confirmação; Variação, Referência e Recriar voltam para o shell com a imagem.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );
  final calls = <MethodCall>[];
  late Directory temp;
  late List<GalleryItem> items;

  // Fontes de verdade: a barra mede os nomes para decidir se divide a largura ou rola.
  setUpAll(loadGoldenFonts);

  setUp(() {
    calls.clear();
    temp = Directory.systemTemp.createTempSync('lf-gallery-');
    items = [
      for (final (index, prompt) in [
        'a glass greenhouse at sunrise',
        'a lighthouse on a stone island',
      ].indexed)
        GalleryItem(
          path: (File(
            '${temp.path}/g$index.png',
          )..writeAsBytesSync(beachPng(96, 96))).path,
          createdAtMs: 1000 - index,
          prompt: prompt,
          seed: 42 + index,
          modelId: 'jeveration-512',
          modelName: 'Jeveration · 512 px · uma passada',
          width: 512,
          height: 512,
          elapsedMs: 11900,
        ),
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'deleteGalleryItem' => {'deleted': true},
            _ => null,
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Future<List<String>> open(WidgetTester tester, {double textScale = 1}) async {
    tester.view.physicalSize = const Size(360, 800) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildLumenTheme(),
        home: GalleryScreen(
          items: items,
          onEdit: (item) => events.add('edit ${item.seed}'),
          onVariation: (item) => events.add('variation ${item.seed}'),
          onRecreate: (item) => events.add('recreate ${item.seed}'),
          onUseAsReference: (item) => events.add('reference ${item.seed}'),
          onRefresh: () async => events.add('refresh'),
          onCreate: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    return events;
  }

  for (final scale in [1.0, 1.35]) {
    testWidgets('o visualizador mostra as ações sem cortar, texto $scale', (
      tester,
    ) async {
      await open(tester, textScale: scale);
      await tester.tap(find.text('a glass greenhouse at sunrise'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewer), findsOneWidget);
      expect(find.text('1 de 2'), findsOneWidget);
      for (final label in ['Editar', 'Variação', 'Referência', 'Mais']) {
        expect(find.text(label), findsOneWidget, reason: label);
        // Na tela, sem precisar rolar a barra.
        final center = tester.getCenter(find.text(label));
        if (scale == 1.0) expect(center.dx, lessThan(360), reason: label);
      }
      expect(find.byTooltip('Compartilhar'), findsOneWidget);
      expect(find.byTooltip('Detalhes'), findsOneWidget);
      expect(find.byTooltip('Excluir'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Excluir pede confirmação e só então apaga', (tester) async {
    final events = await open(tester);
    await tester.tap(find.text('a lighthouse on a stone island'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Excluir'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir imagem?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(calls.where((call) => call.method == 'deleteGalleryItem'), isEmpty);

    await tester.tap(find.byTooltip('Excluir'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Excluir'),
      ),
    );
    await tester.pumpAndSettle();
    final delete = calls.singleWhere(
      (call) => call.method == 'deleteGalleryItem',
    );
    expect((delete.arguments as Map)['path'], items[1].path);
    expect(events, contains('refresh'));
    // Sobrou uma imagem: o visualizador continua nela.
    expect(find.byType(ImageViewer), findsOneWidget);
  });

  testWidgets('Variação, Referência e Recriar voltam com a imagem', (
    tester,
  ) async {
    final events = await open(tester);
    await tester.tap(find.text('a glass greenhouse at sunrise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Variação'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewer), findsNothing);
    expect(events, ['variation 42']);

    await tester.tap(find.text('a lighthouse on a stone island'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Referência'));
    await tester.pumpAndSettle();
    expect(events.last, 'reference 43');

    await tester.tap(find.text('a lighthouse on a stone island'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recriar'));
    await tester.pumpAndSettle();
    expect(events.last, 'recreate 43');
  });
}
