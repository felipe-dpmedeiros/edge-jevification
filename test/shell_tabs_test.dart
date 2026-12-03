import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:edge_jevification/features/models/model_details_page.dart';
import 'package:edge_jevification/features/models/models_screen.dart';
import 'package:edge_jevification/main.dart';

import 'support/catalog_fixture.dart';
import 'support/create_host.dart';

/// A barra de abas do app. Com um modelo só (o Jeveration) a aba Modelos listaria uma linha: ela
/// não aparece, e os atalhos que levavam a ela abrem a página do modelo. Com o segundo modelo no
/// catálogo a aba volta sozinha.
void main() {
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  late Map<Object?, Object?> catalog;

  setUp(() {
    catalog = catalogFixtureWithExtraCards(0, installed: {jevPack});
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

  Future<CreateHarness> pumpShell(WidgetTester tester) async {
    final harness = CreateHarness();
    addTearDown(harness.dispose);
    await harness.pumpScreen(
      tester,
      harness.wrap(
        StudioShell(controller: harness.generation, catalog: harness.catalog),
      ),
      size: const Size(384, 854),
    );
    return harness;
  }

  Finder tab(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(label),
  );

  /// Abre o seletor de modelo de Criar e toca no atalho do rodapé dele.
  Future<void> openPickerShortcut(WidgetTester tester, String label) async {
    await tester.tap(find.text('Jeveration'));
    await tester.pumpAndSettle();
    expect(find.text('Escolha o modelo'), findsOneWidget);
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'sem escolha, o app segue o idioma do celular e inglês é o resto',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      for (final (device, expected) in [
        (const Locale('pt', 'PT'), 'Criar'),
        (const Locale('es', 'MX'), 'Crear'),
        (const Locale('en', 'GB'), 'Create'),
        (const Locale('fr', 'FR'), 'Create'),
      ]) {
        tester.platformDispatcher.localeTestValue = device;
        final store = SettingsStore.memory();
        await tester.pumpWidget(EdgeJevificationApp(store: store));
        await tester.pumpAndSettle();
        expect(tab(expected), findsOneWidget, reason: '$device');
        // Seguir o celular não grava nada: só uma escolha nos ajustes grava.
        expect(store.savedLanguage, isNull, reason: '$device');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets('troca o idioma com as telas abertas e mantém ao reabrir', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.platformDispatcher.localeTestValue = const Locale('pt', 'BR');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    final store = SettingsStore.memory();
    await tester.pumpWidget(EdgeJevificationApp(store: store));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Ajustes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Idioma do app'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('App language'), findsOneWidget);
    expect(store.language, 'en');

    await tester.tap(find.text('App language'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Español'));
    await tester.pumpAndSettle();
    expect(find.text('Idioma de la aplicación'), findsOneWidget);
    expect(store.language, 'es');

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tab('Crear'), findsOneWidget);
    await tester.tap(tab('Galería'));
    await tester.pumpAndSettle();
    expect(find.text('Todavía no hay nada aquí.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(EdgeJevificationApp(store: store));
    await tester.pumpAndSettle();
    expect(tab('Crear'), findsOneWidget);
    expect(tab('Galería'), findsOneWidget);
  });

  testWidgets('com um modelo só a barra tem Criar, Editar e Galeria', (
    tester,
  ) async {
    await pumpShell(tester);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).destinations,
      hasLength(3),
    );
    for (final label in ['Criar', 'Editar', 'Galeria']) {
      expect(tab(label), findsOneWidget);
    }
    expect(tab('Modelos'), findsNothing);
    expect(find.byType(ModelsScreen, skipOffstage: false), findsNothing);
  });

  testWidgets(
    'com um modelo só, o atalho do seletor abre a página do modelo, com baixar e remover',
    (tester) async {
      await pumpShell(tester);
      // Sem lista para ver: o rodapé do seletor não promete "todos em Modelos".
      await tester.tap(find.text('Jeveration'));
      await tester.pumpAndSettle();
      expect(find.text('Ver todos em Modelos'), findsNothing);
      await tester.tap(find.text('Pronto'));
      await tester.pumpAndSettle();

      await openPickerShortcut(tester, 'Detalhes do modelo');
      expect(find.byType(ModelDetailsPage), findsOneWidget);
      // Remover fica no fim da lista, e baixar/usar na barra de baixo.
      await tester.scrollUntilVisible(
        find.text('Remover do aparelho'),
        300,
        // O primeiro Scrollable da página é o da lista dela (os outros são de campos de texto).
        scrollable: find
            .descendant(
              of: find.byType(ModelDetailsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Remover do aparelho'), findsOneWidget);

      // "Usar em Criar" volta para a primeira aba, sem a aba Modelos no caminho.
      await tester.tap(find.text('Usar em Criar'));
      await tester.pumpAndSettle();
      expect(find.byType(ModelDetailsPage), findsNothing);
      expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 0);
    },
  );

  testWidgets(
    'com mais de um modelo, a aba Modelos volta, e o atalho vai até ela',
    (tester) async {
      catalog = catalogFixtureWithExtraCards(1, installed: {jevPack});
      await pumpShell(tester);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).destinations,
        hasLength(4),
      );
      expect(tab('Modelos'), findsOneWidget);
      expect(find.byType(ModelsScreen, skipOffstage: false), findsOneWidget);

      await openPickerShortcut(tester, 'Ver todos em Modelos');
      expect(find.byType(ModelDetailsPage), findsNothing);
      expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 3);
    },
  );

  testWidgets(
    'o catálogo que cresce traz a aba, e o que volta a um modelo a tira',
    (tester) async {
      final harness = await pumpShell(tester);
      expect(tab('Modelos'), findsNothing);

      catalog = catalogFixtureWithExtraCards(1, installed: {jevPack});
      await harness.catalog.refresh();
      await tester.pumpAndSettle();
      expect(tab('Modelos'), findsOneWidget);

      // Na aba Modelos quando ela some: o app volta para Criar, sem índice fora da lista.
      await tester.tap(tab('Modelos'));
      await tester.pumpAndSettle();
      expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 3);
      catalog = catalogFixtureWithExtraCards(0, installed: {jevPack});
      await harness.catalog.refresh();
      await tester.pumpAndSettle();
      expect(tab('Modelos'), findsNothing);
      expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
