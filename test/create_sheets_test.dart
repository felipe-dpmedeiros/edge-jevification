import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/settings_store.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';

/// As folhas de Formato e de Modo no Jeveration: 512 × 512, prompts em inglês, e dois modos (uma
/// passada ou duas). Não há proporção, tamanho exato, passos nem "Mais ajustes" para mexer; as
/// folhas dizem isso.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    final catalog = catalogFixture(installed: {jevPack});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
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

  Future<CreateHarness> pumpJeveration(WidgetTester tester) async {
    final store = SettingsStore.memory()
      ..saveSelection(
        const ModelSelection(cardId: 'jeveration', recipeId: 'instant'),
      );
    final harness = CreateHarness(store: store);
    addTearDown(harness.dispose);
    await harness.pump(tester, size: const Size(384, 854));
    await harness.generation.refreshStatus();
    await tester.pumpAndSettle();
    return harness;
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
        'Prompts em inglês · 512×512. O Jeveration pinta sempre um quadrado de 512 px; '
        'proporção e tamanho não mudam.',
      ),
      findsOneWidget,
    );
    expect(find.text('Tamanho exato'), findsNothing);
    expect(find.widgetWithText(TextField, 'Largura'), findsNothing);
  });

  testWidgets(
    'Modo: uma passada ou duas, cada uma com o seu tempo, sem passos nem "Mais ajustes"',
    (tester) async {
      await pumpJeveration(tester);
      await open(tester, 'Instantâneo');
      expect(tester.takeException(), isNull);
      expect(find.text('Modo de geração'), findsOneWidget);
      expect(find.text('Refinado'), findsOneWidget);
      expect(find.text('~$jevInstantSeconds s'), findsOneWidget);
      expect(find.text('1 passada'), findsOneWidget);
      expect(find.text('~$jevRefinedSeconds s'), findsOneWidget);
      expect(find.text('2 passadas'), findsOneWidget);
      expect(
        find.text(
          'Sem passos de difusão, CFG nem prompt negativo. Prompts em inglês · 512×512.',
        ),
        findsOneWidget,
      );
      expect(find.text('Passos'), findsNothing);
      // As passadas não são contadas como passos de difusão ("2 passos").
      expect(find.textContaining(RegExp(r'\d passos')), findsNothing);
      expect(find.byTooltip('Mais passos'), findsNothing);
      expect(find.text('Mais ajustes'), findsNothing);
      expect(find.textContaining('Receita fixa'), findsNothing);
    },
  );

  testWidgets(
    'Modo: escolher o Refinado troca para duas passadas, e o Gerar pede as duas ao motor',
    (tester) async {
      final harness = await pumpJeveration(tester);
      expect(harness.generation.settings.steps, 1);
      expect(find.text('Gerar · ~$jevInstantSeconds s'), findsOneWidget);

      await open(tester, 'Instantâneo');
      await tester.tap(find.text('Refinado'));
      await tester.pumpAndSettle();
      expect(harness.catalog.selection!.recipeId, 'refined');
      // Os mesmos arquivos: nada para baixar, só as passadas mudam.
      expect(harness.generation.settings.modelId, jevPack);
      expect(harness.generation.settings.steps, 2);

      // Fora da folha, o controle e o botão acompanham o modo.
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('Modo de geração'), findsNothing);
      expect(find.text('Refinado'), findsOneWidget);
      expect(find.text('Gerar · ~$jevRefinedSeconds s'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Modo Refinado, 2 passadas')),
        findsOneWidget,
      );

      await tester.tap(generateButton());
      await tester.pumpAndSettle();
      final args =
          calls.where((call) => call.method == 'generateImage').single.arguments
              as Map;
      expect(args['modelId'], jevPack);
      expect(args['steps'], 2);
    },
  );
}
