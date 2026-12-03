import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/settings_store.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';
import 'support/golden_fonts.dart';

/// Goldens de Criar e do seletor de modelo com o Jeveration instalado, em 360 × 800 dp (o pior
/// caso; o celular de teste mede 384 × 854), com texto em 1,0 e em 1,35. Qualquer estouro de layout falha o
/// teste antes da comparação.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  setUpAll(loadGoldenFonts);

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'imageCatalogV2':
              return catalogFixture(installed: {jevPack});
            case 'imageEngineStatus':
              return {
                'modelId': jevPack,
                'modelName': 'Jeveration',
                'family': 'jeveration',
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

  Future<CreateHarness> pumpCreate(WidgetTester tester, double scale) async {
    final store = SettingsStore.memory()
      ..saveSelection(
        const ModelSelection(cardId: 'jeveration', recipeId: 'instant'),
      );
    final harness = CreateHarness(store: store);
    addTearDown(harness.dispose);
    await harness.pump(tester, size: const Size(360, 800), textScale: scale);
    return harness;
  }

  for (final scale in [1.0, 1.35]) {
    final tag = scale == 1.0 ? '1_00' : '1_35';

    testWidgets('Criar, texto $scale', (tester) async {
      final harness = await pumpCreate(tester, scale);
      expect(find.text('Gerar · ~$jevInstantSeconds s'), findsOneWidget);
      expect(find.text('512×512 · EN'), findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/create_$tag.png'),
      );
      harness.dispose();
    });

    testWidgets('seletor de modelo, texto $scale', (tester) async {
      final harness = await pumpCreate(tester, scale);
      await tester.tap(find.text('Jeveration'));
      await tester.pumpAndSettle();
      expect(find.text('NESTE APARELHO'), findsOneWidget);
      expect(find.text('PARA BAIXAR'), findsNothing);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/model_picker_$tag.png'),
      );
      harness.dispose();
    });
  }
}
