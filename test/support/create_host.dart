import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/catalog_controller.dart';
import 'package:edge_jevification/core/catalog/catalog_scope.dart';
import 'package:edge_jevification/core/generation_controller.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:edge_jevification/features/create/create_draft.dart';
import 'package:edge_jevification/features/create/create_screen.dart';
import 'package:edge_jevification/main.dart';
import 'package:edge_jevification/theme/app_theme.dart';

/// O que um teste de Criar precisa: geração, catálogo e rascunho ligados como no app.
class CreateHarness {
  CreateHarness({
    GenerationSettings settings = const GenerationSettings(),
    SettingsStore? store,
    String prompt = 'A glass greenhouse in an alpine valley at sunrise.',
  }) : store = store ?? SettingsStore.memory() {
    generation = GenerationController(settings: settings, store: this.store);
    catalog = CatalogController(store: this.store, generation: generation);
    draft = CreateDraft(store: this.store, initialPrompt: prompt);
  }

  final SettingsStore store;
  late final GenerationController generation;
  late final CatalogController catalog;
  late final CreateDraft draft;

  /// Chamadas dos callbacks de navegação, para os testes conferirem.
  final opened = <String>[];

  bool _disposed = false;

  /// Pode ser chamado no fim do teste (para não deixar a consulta de download pendente) e de novo
  /// no tearDown.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    catalog.dispose();
    draft.dispose();
    generation.dispose();
  }

  /// Os escopos ficam acima do Navigator, como no app: folhas e rotas também os enxergam.
  Widget wrap(Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildLumenTheme(),
    builder: (context, navigator) => StudioScope(
      controller: generation,
      child: CatalogScope(controller: catalog, child: navigator!),
    ),
    home: child,
  );

  Widget screen() => wrap(
    CreateScreen(
      draft: draft,
      onOpenEditor: (_) => opened.add('editor'),
      onOpenModels: () => opened.add('models'),
      onOpenSettings: () => opened.add('settings'),
      onGenerated: (_) {},
    ),
  );

  /// Monta a tela e lê o catálogo, como o shell faz na abertura.
  Future<void> pump(
    WidgetTester tester, {
    Size? size,
    double textScale = 1,
  }) => pumpScreen(tester, screen(), size: size, textScale: textScale);

  /// O mesmo, para qualquer tela já embrulhada por [wrap] (editor, Editar, Modelos).
  Future<void> pumpScreen(
    WidgetTester tester,
    Widget app, {
    Size? size,
    double textScale = 1,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(app);
    await catalog.refresh();
    await tester.pumpAndSettle();
  }
}

/// O Gerar da barra fixa, qualquer que seja o rótulo ("Gerar · ~26 s", "Baixar e gerar").
Finder generateButton() => find.descendant(
  of: find.byWidgetPredicate((widget) => widget is FilledButton),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Text && (widget.data ?? '').toLowerCase().contains('gerar'),
  ),
);
