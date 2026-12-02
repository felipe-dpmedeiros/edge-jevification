import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/settings_store.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';

/// As folhas de Formato e de Modo no Jeveration: uma passada só, 512 × 512, prompts em inglês.
/// Não há proporção, tamanho exato, passos nem "Mais ajustes" para mexer; as folhas dizem isso.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  setUp(() {
    final catalog = catalogFixture(installed: {jevPack});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'imageCatalogV2':
              return catalog;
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

  Future<void> pumpJeveration(WidgetTester tester) async {
    final store = SettingsStore.memory()
      ..saveSelection(
        const ModelSelection(cardId: 'jeveration', recipeId: 'instant'),
      );
    final harness = CreateHarness(store: store);
    addTearDown(harness.dispose);
    await harness.pump(tester, size: const Size(384, 854));
    await harness.generation.refreshStatus();
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String chip) async {
    await tester.ensureVisible(find.text(chip));
    await tester.pumpAndSettle();
    await tester.tap(find.text(chip));
    await tester.pumpAndSettle();
  }

  testWidgets('Formato: o quadrado de 512 px é fixo, e a folha diz por quê', (
    tester,
  ) async {
    await pumpJeveration(tester);
    await open(tester, '512×512 · EN');
    expect(tester.takeException(), isNull);
    expect(find.text('Formato'), findsOneWidget);
    expect(
      find.text(
        'Prompts em inglês · 512×512. O Jeveration pinta sempre um quadrado de 512 px, '
        'numa passada só; proporção e tamanho não mudam.',
      ),
      findsOneWidget,
    );
    expect(find.text('Tamanho exato'), findsNothing);
    expect(find.widgetWithText(TextField, 'Largura'), findsNothing);
  });

  testWidgets(
    'Modo: uma passada, com o tempo estimado, sem passos nem "Mais ajustes"',
    (tester) async {
      await pumpJeveration(tester);
      await open(tester, 'Instantâneo');
      expect(tester.takeException(), isNull);
      expect(find.text('Modo de geração'), findsOneWidget);
      expect(find.text('~12 s'), findsOneWidget);
      expect(find.text('1 passada'), findsOneWidget);
      expect(
        find.text(
          'Uma passada só: sem passos, CFG nem prompt negativo. Prompts em inglês · 512×512.',
        ),
        findsOneWidget,
      );
      expect(find.text('Passos'), findsNothing);
      expect(find.byTooltip('Mais passos'), findsNothing);
      expect(find.text('Mais ajustes'), findsNothing);
      expect(find.textContaining('Receita fixa'), findsNothing);
    },
  );
}
