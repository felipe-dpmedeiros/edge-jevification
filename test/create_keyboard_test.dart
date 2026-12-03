import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/features/create/image/composer.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';
import 'support/run_view_fixture.dart';

/// Escrever a descrição em Criar com uma imagem já na tela: o teclado sobe, o palco vira faixa e
/// as ações da imagem saem do caminho. O campo não pode ser refeito no meio disso: refeito, ele
/// perde o foco, e o teclado que acabou de subir é pedido de volta para baixo.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  late File image;

  setUpAll(() async {
    image = File(
      '${Directory.systemTemp.createTempSync('lumen-create-keyboard').path}/final.png',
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

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'imageCatalogV2':
              return catalogFixture(installed: {jevPack});
            case 'generateImage':
              return {
                'path': image.path,
                'width': 512,
                'height': 512,
                'elapsedMs': 11000,
                'backend': 'CPU',
                'seed': 42,
                'steps': 1,
                'modelId': jevPack,
                'model': 'Jeveration · 512 px',
              };
            case 'imageEngineStatus':
              return {
                'modelId': jevPack,
                'family': 'jeveration',
                'shortName': 'Jeveration',
                'installed': true,
                'phase': 'ready',
                'memoryAvailableMb': 6000,
              };
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// Cria a tela com [images] imagens geradas (com duas ou mais, a faixa da sessão aparece).
  Future<CreateHarness> pumpWithImages(WidgetTester tester, int images) async {
    final harness = CreateHarness();
    addTearDown(harness.dispose);
    await harness.pump(tester, size: const Size(384, 854));
    await tester.runAsync(
      () => precacheImage(FileImage(image), tester.binding.rootElement!),
    );
    for (var index = 0; index < images; index++) {
      await harness.generation.generate('a glass greenhouse at sunrise $index');
    }
    await tester.pumpAndSettle();
    // Depois da geração o resumo da run ocupa o palco; recolhido, voltam a imagem, as ações e a
    // faixa da sessão, como na tela de quem vai escrever a próxima descrição.
    await tester.tap(find.byTooltip('Recolher o processo'));
    await tester.pumpAndSettle();
    return harness;
  }

  /// O teclado do Android subindo: o recuo inferior da janela cresce.
  Future<void> openKeyboard(WidgetTester tester) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
  }

  for (final images in [1, 2]) {
    testWidgets(
      'com ${images == 1 ? 'uma imagem' : 'a faixa da sessão'} na tela, o teclado que sobe '
      'não derruba o foco da descrição',
      (tester) async {
        await pumpWithImages(tester, images);
        // Antes do teclado: as ações da imagem estão à vista.
        expect(find.text('Variação'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);

        await tester.tap(find.byType(TextField));
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);

        await openKeyboard(tester);

        // O layout mudou de verdade: as ações saíram para dar lugar ao teclado...
        expect(find.text('Variação'), findsNothing);
        // ...e o campo continua o mesmo, com o foco e o teclado que a pessoa pediu.
        expect(find.byType(TextField), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
          isTrue,
          reason: 'o campo perdeu o foco quando o teclado subiu',
        );
        expect(
          tester.testTextInput.isVisible,
          isTrue,
          reason: 'o teclado foi escondido logo depois de subir',
        );
      },
    );
  }

  testWidgets(
    'a mesma descrição, o mesmo campo: o estado do compositor sobrevive',
    (tester) async {
      await pumpWithImages(tester, 1);
      final before = tester.state(find.byType(EditableText));
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await openKeyboard(tester);
      expect(
        identical(tester.state(find.byType(EditableText)), before),
        isTrue,
        reason: 'o campo foi refeito',
      );
      expect(find.byType(Composer), findsOneWidget);
    },
  );
}
