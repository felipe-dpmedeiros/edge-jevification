import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:edge_jevification/features/create/create_draft.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';

/// Criar na tela: gerar sem o modelo pergunta antes de baixar, a foto diz o que falta antes do
/// motor recusar, e o Gerar continua à vista com o teclado aberto.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );
  final calls = <MethodCall>[];
  late Map<Object?, Object?> catalog;

  const plain = ModelSelection(cardId: 'jeveration', recipeId: 'instant');
  final withEdit = plain.withAddOn('vision', true);

  setUp(() {
    calls.clear();
    catalog = catalogFixture();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'imageCatalogV2':
              return catalog;
            case 'imageEngineStatus':
              final id = (call.arguments as Map?)?['modelId'];
              return {
                'modelId': id,
                'modelName': '$id',
                'memoryAvailableMb': 4200,
              };
            case 'installImageEngine':
              return {
                'modelId': (call.arguments as Map?)?['modelId'],
                'modelName': 'x',
                'installing': true,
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

  Iterable<String> methods() => calls.map((call) => call.method);

  Map<Object?, Object?> installRequest() =>
      calls
              .where((call) => call.method == 'installImageEngine')
              .single
              .arguments
          as Map;

  testWidgets(
    'gerar sem o Jeveration no aparelho pergunta em vez de baixar sozinho',
    (tester) async {
      final harness = CreateHarness();
      addTearDown(harness.dispose);
      await harness.pump(tester, size: const Size(360, 800));

      // O botão diz o que vai acontecer, com o tamanho.
      expect(harness.generation.settings.modelId, jevPack);
      expect(find.text('Baixar e gerar · 4,28 GB'), findsOneWidget);

      await tester.tap(generateButton());
      await tester.pumpAndSettle();
      expect(
        find.text('Jeveration (instantâneo) não está neste aparelho'),
        findsOneWidget,
      );
      expect(
        find.text('Nada foi gerado. Baixe o modelo para usá-lo.'),
        findsOneWidget,
      );
      expect(find.text('Baixar 4,28 GB e gerar'), findsOneWidget);
      // Não há outro modelo para onde trocar.
      expect(find.textContaining('Trocar para'), findsNothing);
      expect(methods(), isNot(contains('generateImage')));

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(methods(), isNot(contains('installImageEngine')));
      expect(methods(), isNot(contains('generateImage')));
    },
  );

  testWidgets(
    '"Baixar e gerar" começa o download do Jeveration, e a imagem espera por ele',
    (tester) async {
      final harness = CreateHarness();
      addTearDown(harness.dispose);
      await harness.pump(tester, size: const Size(360, 800));

      await tester.tap(generateButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Baixar 4,28 GB e gerar'));
      await tester.pumpAndSettle();
      expect(installRequest()['modelId'], jevPack);
      expect(
        find.text(
          'Baixando Jeveration (instantâneo). A imagem sai quando o download terminar.',
        ),
        findsOneWidget,
      );
      expect(methods(), isNot(contains('generateImage')));
    },
  );

  testWidgets(
    'foto sem "Editar fotos": oferece só o complemento, no mesmo cartão',
    (tester) async {
      catalog = catalogFixture(installed: {jevPack});
      final store = SettingsStore.memory()..saveSelection(plain);
      final harness = CreateHarness(store: store);
      addTearDown(harness.dispose);
      harness.draft.setPhotos([
        const ImageSourceRef.file('/tmp/foto.png'),
      ], mode: PhotoMode.edit);
      await harness.pump(tester, size: const Size(360, 800));

      await tester.tap(generateButton());
      await tester.pumpAndSettle();
      expect(
        find.text('Jeveration (instantâneo) não vai usar a foto assim'),
        findsOneWidget,
      );
      expect(
        find.text('Falta "Editar fotos" neste aparelho (385 MB).'),
        findsOneWidget,
      );
      expect(find.text('Baixar 385 MB e gerar'), findsOneWidget);
      expect(find.text('Gerar sem a foto'), findsOneWidget);
      expect(find.textContaining('Trocar para'), findsNothing);

      await tester.tap(find.text('Baixar 385 MB e gerar'));
      await tester.pumpAndSettle();
      expect(installRequest()['modelId'], jevEditPack);
      // Mesmo cartão e mesma receita: só o complemento entrou.
      expect(harness.catalog.selection, withEdit);
      expect(methods(), isNot(contains('generateImage')));
    },
  );

  testWidgets(
    'foto como base: o Jeveration não parte de uma foto, e "Gerar sem a foto" gera só com o texto',
    (tester) async {
      catalog = catalogFixture(installed: {jevEditPack});
      final store = SettingsStore.memory()..saveSelection(withEdit);
      final harness = CreateHarness(store: store);
      addTearDown(harness.dispose);
      harness.draft.setPhotos([
        const ImageSourceRef.file('/tmp/foto.png'),
      ], mode: PhotoMode.base);
      await harness.pump(tester, size: const Size(360, 800));

      await tester.tap(generateButton());
      await tester.pumpAndSettle();
      expect(
        find.text('Jeveration (instantâneo) não vai usar a foto assim'),
        findsOneWidget,
      );
      expect(
        find.text('Jeveration (instantâneo) não parte de uma foto.'),
        findsOneWidget,
      );
      expect(find.textContaining('Baixar'), findsNothing);
      expect(find.textContaining('Trocar para'), findsNothing);
      expect(methods(), isNot(contains('generateImage')));

      await tester.tap(find.text('Gerar sem a foto'));
      await tester.pumpAndSettle();
      final args =
          calls.where((call) => call.method == 'generateImage').single.arguments
              as Map;
      expect(args['modelId'], jevEditPack);
      expect(args['sources'], isNull);
      expect(args['photoMode'], isNull);
      expect(harness.draft.hasPhoto, isFalse);
    },
  );

  testWidgets(
    'seletor de modelo sem nada no aparelho: o Jeveration para baixar, com o tamanho',
    (tester) async {
      final harness = CreateHarness();
      addTearDown(harness.dispose);
      await harness.pump(tester, size: const Size(360, 800));

      await tester.tap(find.text('Jeveration (instantâneo)'));
      await tester.pumpAndSettle();
      expect(find.text('Nenhum modelo neste aparelho ainda.'), findsOneWidget);
      expect(find.text('NESTE APARELHO'), findsNothing);
      expect(find.text('PARA BAIXAR'), findsOneWidget);
      expect(find.text('Rápido · Baixar 4,28 GB'), findsOneWidget);
      // O texto antigo que contava os não baixados como "disponíveis" não volta.
      expect(find.textContaining('disponíveis'), findsNothing);

      await tester.tap(find.text('Baixar'));
      await tester.pumpAndSettle();
      expect(installRequest()['modelId'], jevPack);
    },
  );

  testWidgets(
    'com o teclado aberto o Gerar continua visível e o palco vira faixa',
    (tester) async {
      catalog = catalogFixture(installed: {jevPack});
      final harness = CreateHarness();
      addTearDown(harness.dispose);
      await harness.pump(tester, size: const Size(360, 800));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      final button = generateButton();
      expect(button, findsOneWidget);
      final rect = tester.getRect(button);
      expect(rect.bottom, lessThanOrEqualTo(800 - 300));
      expect(
        find.text('Pronto para gerar com Jeveration (instantâneo)'),
        findsOneWidget,
      );
    },
  );
}
