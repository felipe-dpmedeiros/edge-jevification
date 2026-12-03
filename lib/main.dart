import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/ai_host.dart';
import 'core/catalog/catalog_controller.dart';
import 'core/catalog/catalog_scope.dart';
import 'core/generation_controller.dart';
import 'core/licenses.dart';
import 'core/perf/perf_store.dart';
import 'core/settings_store.dart';
import 'core/startup_signals.dart';
import 'design/kit/design.dart' show AppTheme;
import 'features/create/create_draft.dart';
import 'features/create/create_screen.dart';
import 'features/edit/jev_edit_screen.dart';
import 'features/gallery/gallery_screen.dart';
import 'features/models/model_details_page.dart';
import 'features/models/models_screen.dart';
import 'features/settings/settings_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/lumen_logo.dart';
import 'widgets/startup_reveal.dart';
import 'l10n/domain_copy.dart';
import 'l10n/localization.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Antes do runApp: o nativo pode avisar que o splash saiu já no primeiro quadro, e um ouvinte
  // instalado depois perderia o aviso.
  StartupSignals.install();
  registerThirdPartyLicenses();
  // A ondulação do Material 3 (InkSparkle) é um shader: compilar agora, com a GPU ociosa.
  unawaited(AppTheme.warmUpInkSparkle());
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  await LumenLogo.preload();
  // Antes do primeiro quadro: Criar já abre nos ajustes da última sessão.
  final store = await SettingsStore.load();
  runApp(EdgeJevificationApp(store: store));
}

/// Verdadeiro enquanto nenhuma geração está rodando. Avisa só quando isso muda, e não a cada
/// leitura de CPU e memória do controlador.
class _GenerationIdle extends ChangeNotifier implements ValueListenable<bool> {
  _GenerationIdle({required GenerationController controller})
    : _controller = controller {
    _controller.addListener(_check);
  }

  final GenerationController _controller;
  late bool _value = !_controller.isRunning;

  @override
  bool get value => _value;

  void _check() {
    final next = !_controller.isRunning;
    if (next == _value) return;
    _value = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _controller.removeListener(_check);
    super.dispose();
  }
}

/// Estado da sessão compartilhado por todas as abas.
class StudioScope extends InheritedNotifier<GenerationController> {
  const StudioScope({
    super.key,
    required GenerationController controller,
    required super.child,
  }) : super(notifier: controller);

  static GenerationController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<StudioScope>();
    assert(scope != null, 'StudioScope não encontrado na árvore de widgets.');
    return scope!.notifier!;
  }
}

class LanguageScope extends InheritedWidget {
  const LanguageScope({
    super.key,
    required this.language,
    required this.onChanged,
    required super.child,
  });
  final String language;
  final ValueChanged<String> onChanged;
  static LanguageScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LanguageScope>();
  static LanguageScope of(BuildContext context) => maybeOf(context)!;
  @override
  bool updateShouldNotify(LanguageScope oldWidget) =>
      language != oldWidget.language;
}

class EdgeJevificationApp extends StatefulWidget {
  const EdgeJevificationApp({super.key, this.store});

  /// Seleção e ajustes da última sessão. Ausente nos testes: aí nada vai para o disco.
  final SettingsStore? store;

  @override
  State<EdgeJevificationApp> createState() => _EdgeJevificationAppState();
}

class _EdgeJevificationAppState extends State<EdgeJevificationApp> {
  /// A home terminou de montar o inventário inicial. A abertura fica no ar até aqui (com teto).
  bool _ready = false;
  late String _language = _initialLanguage(widget.store);

  /// O que a pessoa escolheu; sem escolha, o idioma do celular (português, inglês ou espanhol), e inglês
  /// para qualquer outro. Escolher nos ajustes grava e passa a valer sobre o do celular.
  static String _initialLanguage(SettingsStore? store) {
    final supported = AppLocalizations.supportedLocales
        .map((locale) => locale.languageCode)
        .toList();
    final saved = store?.savedLanguage;
    if (saved != null && supported.contains(saved)) return saved;
    final device =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return supported.contains(device) ? device : 'en';
  }

  void _setLanguage(String language) {
    if (_language == language) return;
    setState(() => _language = language);
    _controller.store.saveLanguage(language);
    unawaited(_controller.store.flush());
  }

  /// A geração e o catálogo valem para o app inteiro: moram acima do Navigator.
  late final GenerationController _controller = GenerationController(
    settings: widget.store?.generation,
    store: widget.store,
  );

  late final CatalogController _catalog = CatalogController(
    store: _controller.store,
    generation: _controller,
  );

  @override
  void dispose() {
    _controller.store.flush();
    _catalog.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Edge Jevification',
    debugShowCheckedModeBanner: false,
    locale: Locale(_language),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: buildLumenTheme(),
    // Texto grande do sistema vale até 1,35: acima disso os controles de 48 dp deixam de caber.
    builder: (context, child) => MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: LanguageScope(
        language: _language,
        onChanged: _setLanguage,
        child: StudioScope(
          controller: _controller,
          child: CatalogScope(controller: _catalog, child: child!),
        ),
      ),
    ),
    home: StartupReveal(
      ready: _ready,
      start: StartupSignals.splashRemoved,
      child: StudioShell(
        controller: _controller,
        catalog: _catalog,
        onReady: () {
          if (!_ready && mounted) setState(() => _ready = true);
        },
      ),
    ),
  );
}

class StudioShell extends StatefulWidget {
  const StudioShell({
    super.key,
    required this.controller,
    required this.catalog,
    this.onReady,
  });

  /// Chamado uma vez, quando o inventário inicial terminou.
  final VoidCallback? onReady;
  final GenerationController controller;
  final CatalogController catalog;

  @override
  State<StudioShell> createState() => _StudioShellState();
}

class _StudioShellState extends State<StudioShell> {
  GenerationController get _controller => widget.controller;
  CatalogController get _catalog => widget.catalog;

  /// Um ajuste mexido segundos antes de o app sair da frente ainda está esperando para ir ao
  /// disco; sem isto ele se perderia se o Android encerrasse o processo em segundo plano.
  late final AppLifecycleListener _lifecycle;

  /// O rascunho é um só: Criar e Editar escrevem nele, e a Galeria manda "Recriar" e "Editar".
  late final CreateDraft _draft = CreateDraft(
    store: _controller.store,
    initialPrompt: 'A lone pine tree on a small island in a calm lake at dawn.',
  );

  /// A aba Editar pede a geração em Criar, onde a passada aparece ao vivo.
  final _generateSignal = ValueNotifier<int>(0);

  /// Nenhuma geração rodando: só assim os GIFs da Galeria animam.
  late final _idle = _GenerationIdle(controller: _controller);

  int _index = 0;
  List<GalleryItem> _gallery = const [];

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => _controller.store.flush(),
      onPause: () => _controller.store.flush(),
    );
    _boot();
  }

  /// Status do motor, catálogo e galeria em paralelo. Um erro aqui não pode prender a abertura.
  Future<void> _boot() async {
    try {
      await Future.wait<void>([
        _controller.refreshStatus(),
        _catalog.refresh(),
        _loadGallery(),
        _loadPerf(),
      ]);
    } finally {
      if (mounted) widget.onReady?.call();
    }
  }

  /// Tempos medidos neste aparelho (files/perf). Sem o host (testes), ficam só na memória.
  Future<void> _loadPerf() async {
    final paths = await AiHost.storagePaths();
    final perf = await PerfStore.load(paths?['filesDir']);
    if (mounted) _catalog.perf = perf;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _draft.dispose();
    _generateSignal.dispose();
    _idle.dispose();
    super.dispose();
  }

  Future<void> _loadGallery() async {
    final items = await AiHostEditing.listGallery();
    if (!mounted) return;
    setState(() => _gallery = items);
  }

  /// "Editar" de qualquer lugar (resultado de Criar, Galeria): a imagem vira a foto da aba Editar.
  void _openEditor(ImageSourceRef source) {
    if (source.kind == 'file' && !File(source.value).existsSync()) {
      _toast(context.l10n.imageMissing);
      return;
    }
    _draft.setPhotos([source], mode: PhotoMode.edit);
    setState(() => _index = 1);
  }

  /// Editar › "Editar": volta a Criar e gera lá, com a passada ao vivo.
  void _startEdit() {
    setState(() => _index = 0);
    // Depois do quadro: a aba Criar já está na frente quando a geração começa.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _generateSignal.value++;
    });
  }

  /// "Variação" e "Recriar" da Galeria: a descrição daquela imagem em Criar; Recriar também fixa
  /// a semente. A foto de uma edição não fica guardada, então ela é pedida de novo. "Recriar" num
  /// GIF escolhe o mesmo efeito em Editar.
  void _fromGallery(GalleryItem item, {required bool keepSeed}) {
    final effect = item.isAnimated ? JevTask.parse(item.jevTask) : null;
    if (effect != null) {
      _draft.setJevTask(effect);
      setState(() => _index = 1);
      _toast(
        _draft.hasPhoto
            ? context.l10n.effectSelectedWithPhoto(
                effect.localizedLabel(context.l10n),
              )
            : context.l10n.effectSelectedWithoutPhoto(
                effect.localizedLabel(context.l10n),
              ),
      );
      return;
    }
    final prompt = item.prompt?.trim();
    if (prompt == null || prompt.isEmpty) return;
    _draft.recreate(prompt: prompt, seed: keepSeed ? item.seed : null);
    if (!keepSeed) _draft.setSeedLocked(false);
    if (item.photoMode == null) _draft.clearPhotos();
    setState(() => _index = 0);
    _toast(
      item.photoMode != null
          ? context.l10n.promptReadyPickPhoto
          : keepSeed
          ? context.l10n.samePromptAndSeed
          : context.l10n.samePromptNewSeed,
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openSettings() => Navigator.of(context).push(SettingsScreen.route());

  /// "Ver modelos" e os atalhos parecidos de Criar. Com um modelo só não há aba Modelos: eles
  /// abrem a página do modelo, onde ficam baixar, cancelar e remover.
  void _openModels() {
    if (_catalog.hasModelChoice) {
      setState(() => _index = 3);
      return;
    }
    final card = _catalog.selectedCard ?? _catalog.snapshot.cards.firstOrNull;
    if (card == null) return;
    Navigator.of(context).push(
      ModelDetailsPage.route(
        cardId: card.id,
        onUse: () => setState(() => _index = 0),
      ),
    );
  }

  void _onGenerated(GeneratedImage image) {
    // O tempo de um GIF não serve de estimativa para as imagens: ele fica fora das medições.
    if (!image.result.isAnimated) {
      _catalog.recordGeneration(image.result, photo: image.photoMode != null);
    }
    _loadGallery();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _catalog,
    builder: (context, _) => _scaffold(),
  );

  Widget _scaffold() {
    // A aba Modelos só existe quando há o que escolher: com um modelo só (o Jeveration) ela
    // listaria uma linha. Com o segundo no catálogo ela volta sozinha.
    final modelsTab = _catalog.hasModelChoice;
    // A aba da vez pode ter saído (o catálogo voltou a ter um modelo só): volta para Criar.
    final index = _index < (modelsTab ? 4 : 3) ? _index : 0;
    final pages = [
      CreateScreen(
        active: index == 0,
        draft: _draft,
        onOpenSettings: _openSettings,
        onOpenEditor: _openEditor,
        onOpenModels: _openModels,
        onGenerated: _onGenerated,
        generateSignal: _generateSignal,
      ),
      JevEditScreen(
        draft: _draft,
        onStart: _startEdit,
        onOpenSettings: _openSettings,
      ),
      GalleryScreen(
        items: _gallery,
        // Os GIFs da grade param enquanto o motor gera (nada se move em laço durante a geração).
        animate: _idle,
        onEdit: (item) => _openEditor(item.source),
        onVariation: (item) => _fromGallery(item, keepSeed: false),
        onRecreate: (item) => _fromGallery(item, keepSeed: true),
        onUseAsReference: (item) => _openEditor(item.source),
        onRefresh: _loadGallery,
        onCreate: () => setState(() => _index = 0),
      ),
      if (modelsTab)
        ModelsScreen(
          active: index == 3,
          onUseImage: () => setState(() => _index = 0),
          onOpenSettings: _openSettings,
        ),
    ];
    return Scaffold(
      // O IndexedStack mantém as abas escondidas com os tickers ligados: sem isto, um GIF da
      // Galeria seguiria animando atrás de Criar.
      body: IndexedStack(
        index: index,
        children: [
          for (final (position, page) in pages.indexed)
            TickerMode(enabled: position == index, child: page),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome_rounded),
            label: context.l10n.create,
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_fix_high_outlined),
            selectedIcon: Icon(Icons.auto_fix_high_rounded),
            label: context.l10n.edit,
          ),
          NavigationDestination(
            icon: Icon(Icons.photo_library_outlined),
            selectedIcon: Icon(Icons.photo_library_rounded),
            label: context.l10n.gallery,
          ),
          if (modelsTab)
            NavigationDestination(
              icon: Icon(Icons.memory_outlined),
              selectedIcon: Icon(Icons.memory_rounded),
              label: context.l10n.models,
            ),
        ],
      ),
    );
  }
}
