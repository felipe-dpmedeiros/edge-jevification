import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../ai_host.dart';
import '../generation_controller.dart';
import '../perf/perf_store.dart';
import '../settings_store.dart';
import 'model_card.dart';

/// Uma fonte de verdade para o catálogo de imagem: Criar, Editor e Modelos leem daqui, e um
/// download que termina aparece nas três telas ao mesmo tempo. Antes cada tela tinha a sua cópia
/// e a sua ordem, e Criar só relia o catálogo ao abrir e ao gerar.
class CatalogController extends ChangeNotifier {
  CatalogController({
    required this.store,
    required this.generation,
    PerfStore? perf,
  }) : perf = perf ?? PerfStore.memory(),
       prefs = store.catalog;

  final SettingsStore store;
  final GenerationController generation;
  PerfStore perf;
  CatalogPrefs prefs;

  CatalogSnapshot snapshot = CatalogSnapshot.empty;
  bool loading = true;
  String? error;

  ModelSelection? _selection;
  bool _initialized = false;
  Timer? _poller;
  bool _refreshing = false;
  bool _disposed = false;
  Set<String> _installedPacks = const {};

  /// Pacote que acabou de ficar completo nesta sessão. A tela mostra o aviso e limpa.
  String? lastInstalledPackId;

  /// Intervalo da consulta enquanto um download anda. O serviço não avisa a interface.
  static const pollInterval = Duration(milliseconds: 1000);

  ModelSelection? get selection => _selection;

  ModelCard? get selectedCard => snapshot.card(_selection?.cardId);

  CardVariant? get selectedVariant {
    final selection = _selection;
    return selection == null ? null : selectedCard?.variantFor(selection);
  }

  Recipe? get selectedRecipe => selectedCard?.recipe(_selection?.recipeId);

  bool get downloading => snapshot.download != null;

  /// Cartões que a lista mostra: os experimentais ficam de fora.
  List<ModelCard> get visibleCards => snapshot.cards
      .where((card) => card.status != CatalogStatus.experimental)
      .toList(growable: false);

  /// Há o que escolher entre modelos. Com um cartão só (o Jeveration) a aba Modelos listaria uma
  /// linha: o shell a esconde, e os atalhos para ela abrem a página do modelo, onde ficam baixar,
  /// cancelar e remover. Com o segundo cartão no catálogo a aba volta sozinha.
  bool get hasModelChoice => visibleCards.length > 1;

  /// Instalados primeiro, na ordem de uso recente; depois os que faltam baixar, na ordem do
  /// catálogo (recomendados antes de "Mais modelos").
  List<ModelCard> get installedCards {
    final cards = visibleCards.where((card) => card.installed).toList();
    int rank(ModelCard card) {
      final index = prefs.recents.indexOf(card.id);
      return index < 0 ? prefs.recents.length : index;
    }

    cards.sort((a, b) => rank(a).compareTo(rank(b)));
    return cards;
  }

  List<ModelCard> get downloadableCards =>
      visibleCards.where((card) => !card.installed).toList(growable: false);

  /// Receitas que o cartão mostra: as experimentais ficam de fora, menos a escolhida.
  List<Recipe> recipesOf(ModelCard card) => card.recipes
      .where(
        (recipe) =>
            !recipe.experimental ||
            (card.id == _selection?.cardId &&
                recipe.id == _selection?.recipeId),
      )
      .toList(growable: false);

  Future<void> refresh() async {
    if (_refreshing || _disposed) return;
    _refreshing = true;
    try {
      final next = CatalogSnapshot.fromMap(await AiHost.imageCatalogV2());
      if (_disposed) return;
      error = null;
      _applySnapshot(next);
    } on PlatformException catch (failure) {
      error = failure.message ?? failure.code;
    } on MissingPluginException {
      // Prévia de desktop: o catálogo fica vazio.
    } finally {
      _refreshing = false;
      if (!_disposed) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void _applySnapshot(CatalogSnapshot next) {
    final installed = {
      for (final card in next.cards)
        for (final variant in card.variants)
          if (variant.installed) variant.packId,
    };
    if (_initialized) {
      final fresh = installed.difference(_installedPacks);
      if (fresh.isNotEmpty) lastInstalledPackId = fresh.first;
    }
    _installedPacks = installed;
    snapshot = next;
    if (!_initialized && next.cards.isNotEmpty) {
      _initialized = true;
      _initializeSelection();
    } else {
      _repairSelection();
    }
    _syncPolling();
  }

  void _syncPolling() {
    if (downloading && _poller == null) {
      _poller = Timer.periodic(pollInterval, (_) => refresh());
    } else if (!downloading) {
      _poller?.cancel();
      _poller = null;
    }
  }

  // --- Escolha inicial --------------------------------------------------------------------

  /// A escolha da pessoa vale mesmo sem o download: a tela oferece baixar, nunca troca sozinha.
  /// Quem atualizou de uma versão antiga chega pelo `modelId` salvo, lido pelos apelidos. Sem
  /// escolha nenhuma, o padrão (estrela) ou o primeiro instalado; com nada instalado, a sugestão
  /// para este aparelho.
  void _initializeSelection() {
    final saved = store.selection;
    if (saved != null && snapshot.card(saved.cardId) != null) {
      _selection = _repaired(saved);
      _apply();
      return;
    }
    final legacy = selectionForPack(generation.settings.modelId);
    final legacyVariant = legacy == null
        ? null
        : snapshot.card(legacy.cardId)?.variantFor(legacy);
    if (legacy != null &&
        (store.modelChosenByUser || (legacyVariant?.installed ?? false))) {
      _selection = legacy;
      if (store.modelChosenByUser) store.saveSelection(legacy);
      _apply();
      return;
    }
    _selection = automaticSelection();
    _apply();
  }

  /// O que escolher quando ninguém escolheu: a estrela, o instalado mais recente, a sugestão.
  ModelSelection? automaticSelection() {
    final starred = snapshot.card(prefs.defaultCardId);
    if (starred != null && starred.installed) {
      return _installedSelectionOf(starred);
    }
    final installed = installedCards;
    if (installed.isNotEmpty) return _installedSelectionOf(installed.first);
    final suggested = suggestedCard;
    return suggested?.defaultSelection;
  }

  ModelSelection _installedSelectionOf(ModelCard card) {
    final preferred = card.defaultSelection;
    if (card.variantFor(preferred)?.installed ?? false) return preferred;
    final installed = card.variants
        .where((variant) => variant.installed)
        .firstOrNull;
    if (installed == null) return preferred;
    return ModelSelection(
      cardId: card.id,
      recipeId: installed.recipeId,
      encoderId: installed.encoderId,
      precisionId: installed.precisionId,
      addOns: installed.addOns,
    );
  }

  /// O primeiro modelo para quem ainda não baixou nenhum: o Jeveration, o único cartão do app.
  ModelCard? get suggestedCard =>
      snapshot.card('jeveration') ?? snapshot.cards.firstOrNull;

  /// O id de um pacote como escolha v2: a combinação do cartão que resolve para ele.
  ModelSelection? selectionForPack(String? packId) {
    final found = snapshot.findPack(packId);
    if (found == null) return snapshot.aliases[packId];
    final (card, variant) = found;
    return ModelSelection(
      cardId: card.id,
      recipeId: variant.recipeId,
      encoderId: variant.encoderId,
      precisionId: variant.precisionId,
      addOns: variant.addOns,
    );
  }

  /// Uma escolha que deixou de existir (receita removida, precisão que a receita não tem) volta
  /// para a mais próxima que existe, sem trocar de cartão.
  ModelSelection _repaired(ModelSelection selection) {
    final card = snapshot.card(selection.cardId);
    if (card == null || card.variantFor(selection) != null) return selection;
    final recipe = card.recipe(selection.recipeId) ?? card.defaultRecipe;
    final candidates = [
      selection.copyWith(
        recipeId: recipe.id,
        precisionId: recipe.precisions.first,
      ),
      selection.copyWith(
        recipeId: recipe.id,
        precisionId: recipe.precisions.first,
        encoderId: 'default',
      ),
      card.defaultSelection.copyWith(addOns: selection.addOns),
      card.defaultSelection,
    ];
    return candidates.firstWhere(
      (candidate) => card.variantFor(candidate) != null,
      orElse: () => card.defaultSelection,
    );
  }

  void _repairSelection() {
    final selection = _selection;
    if (selection == null) return;
    if (snapshot.card(selection.cardId) == null) {
      // Um pacote importado que foi esquecido: volta ao automático.
      _selection = automaticSelection();
      _apply();
      return;
    }
    final repaired = _repaired(selection);
    if (repaired != selection) {
      _selection = repaired;
      _apply();
    }
  }

  // --- Mudanças feitas pela pessoa --------------------------------------------------------

  void select(ModelSelection selection, {bool byUser = true}) {
    final card = snapshot.card(selection.cardId);
    if (card == null) return;
    final next = _repaired(selection);
    _selection = next;
    if (byUser) {
      store.markModelChosen();
      store.saveSelection(next);
      prefs = prefs.touch(next.cardId);
      store.saveCatalog(prefs);
    }
    _apply();
    notifyListeners();
  }

  /// Troca de cartão levando o que faz sentido levar: o encoder se o outro cartão tem o mesmo,
  /// e os complementos que ele também oferece. A receita é a padrão do cartão novo.
  void selectCard(String cardId) {
    final card = snapshot.card(cardId);
    if (card == null) return;
    select(selectionFor(card));
  }

  /// A escolha que [card] recebe ao ser tocado. Se a combinação que viria (receita padrão, o
  /// encoder em uso) não está no aparelho e outra do mesmo cartão está, vale a que está: quem só
  /// baixou o encoder sem filtro não precisa baixar o padrão para usar o modelo.
  ModelSelection selectionFor(ModelCard card) {
    final current = _selection;
    final keepEncoder =
        current != null &&
        card.encoders.any((encoder) => encoder.id == current.encoderId);
    final wanted = card.defaultSelection.copyWith(
      encoderId: keepEncoder ? current.encoderId : 'default',
      addOns:
          current?.addOns.where((id) => card.addOn(id) != null).toSet() ??
          const {},
    );
    final variant = card.variantFor(_repaired(wanted));
    if (variant == null || variant.installed || !card.installed) return wanted;
    final installed = card.variants.where((other) => other.installed);
    final closest =
        installed
            .where((other) => other.recipeId == wanted.recipeId)
            .firstOrNull ??
        installed.first;
    return ModelSelection(
      cardId: card.id,
      recipeId: closest.recipeId,
      encoderId: closest.encoderId,
      precisionId: closest.precisionId,
      addOns: closest.addOns,
    );
  }

  void selectRecipe(String recipeId) {
    final selection = _selection;
    final recipe = selectedCard?.recipe(recipeId);
    if (selection == null || recipe == null) return;
    select(
      selection.copyWith(
        recipeId: recipeId,
        precisionId: precisionFor(recipe, selection),
      ),
    );
  }

  /// A precisão ao chegar em [recipe]: a escolhida só vale dentro da mesma receita; trocar de
  /// receita começa na preferida dela.
  static String precisionFor(Recipe recipe, ModelSelection selection) =>
      recipe.id == selection.recipeId &&
          recipe.precisions.contains(selection.precisionId)
      ? selection.precisionId
      : recipe.precisions.first;

  void setEncoder(String encoderId) {
    final selection = _selection;
    if (selection == null) return;
    select(selection.copyWith(encoderId: encoderId));
  }

  void setPrecision(String precisionId) {
    final selection = _selection;
    if (selection == null) return;
    select(selection.copyWith(precisionId: precisionId));
  }

  void setAddOn(String addOnId, bool enabled) {
    final selection = _selection;
    if (selection == null) return;
    select(selection.withAddOn(addOnId, enabled));
  }

  /// Passos da escolha: os da receita.
  int stepsFor(ModelSelection selection) {
    final recipe = snapshot.card(selection.cardId)?.recipe(selection.recipeId);
    return recipe?.steps ?? generation.settings.steps;
  }

  /// A estrela "Padrão". Marcar de novo o mesmo cartão tira a estrela.
  void toggleDefault(String cardId) {
    final next = prefs.defaultCardId == cardId ? null : cardId;
    prefs = prefs.copyWith(defaultCardId: () => next);
    store.saveCatalog(prefs);
    notifyListeners();
  }

  /// Leva a escolha para os ajustes do pedido: o pacote, o tamanho e os passos da receita.
  void _apply() {
    final selection = _selection;
    final card = selectedCard;
    final variant = selectedVariant;
    final recipe = selectedRecipe;
    if (selection == null ||
        card == null ||
        variant == null ||
        recipe == null) {
      return;
    }
    final settings = generation.settings;
    final sizes = card.sizes.isEmpty ? const [256, 384, 512] : card.sizes;
    final resolution = sizes.contains(settings.resolution)
        ? settings.resolution
        : (sizes.contains(card.defaultResolution)
              ? card.defaultResolution
              : sizes.first);
    final next = settings.copyWith(
      modelId: variant.packId,
      resolution: resolution,
      steps: stepsFor(selection),
    );
    if (next.modelId != settings.modelId ||
        next.resolution != settings.resolution ||
        next.steps != settings.steps) {
      generation.update(next);
    }
  }

  // --- Download e remoção -----------------------------------------------------------------

  /// Começa o download de uma combinação. Devolve a mensagem de erro do host, ou nulo.
  Future<String?> install(ModelSelection selection) async {
    final variant = snapshot.card(selection.cardId)?.variantFor(selection);
    if (variant == null) return 'Combinação indisponível.';
    try {
      unawaited(AiHost.requestNotificationPermission());
      await AiHost.installImageEngine(variant.packId);
      await refresh();
      return null;
    } on PlatformException catch (failure) {
      return failure.message ?? 'Não foi possível iniciar o download.';
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> cancelInstall() async {
    try {
      await AiHost.cancelImageInstall();
    } on PlatformException {
      // O próximo refresh mostra o estado real.
    } on MissingPluginException {
      return;
    }
    await refresh();
  }

  /// Remove o cartão, ou só alguns componentes dele. Devolve os bytes liberados.
  Future<int> deleteCard(String cardId, {List<String>? files}) async {
    final freed = await AiHost.deleteCardFiles(cardId, files: files);
    await refresh();
    return freed;
  }

  // --- Tempo estimado ---------------------------------------------------------------------

  /// O tempo da próxima geração com a escolha e os ajustes de agora.
  PerfEstimate? estimate({bool photo = false, ModelSelection? selection}) {
    final target = selection ?? _selection;
    final card = snapshot.card(target?.cardId);
    final recipe = card?.recipe(target?.recipeId);
    if (target == null || card == null || recipe == null) return null;
    final settings = generation.settings;
    return perf.estimate(
      card: card,
      recipe: recipe,
      width: settings.width,
      height: settings.height,
      steps: stepsFor(target),
      photo: photo,
    );
  }

  /// O modo que fez uma imagem, quando dá para saber. O pacote diz o cartão; quando mais de um
  /// modo roda com os mesmos arquivos (o "Instantâneo" e o "Refinado" do Jeveration), o modo é o
  /// que tem as passadas da imagem, e não o que está escolhido agora.
  Recipe? recipeOf(NativeImageResult result) {
    final card = snapshot.findPack(result.modelId)?.$1;
    if (card == null) return null;
    final recipes = [
      for (final recipe in card.recipes)
        if (card.variants.any(
          (variant) =>
              variant.packId == result.modelId && variant.recipeId == recipe.id,
        ))
          recipe,
    ];
    if (recipes.length == 1) return recipes.single;
    final byPasses = recipes
        .where((recipe) => recipe.locked && recipe.steps == result.steps)
        .toList();
    return byPasses.length == 1 ? byPasses.single : null;
  }

  /// Grava o tempo de uma geração concluída sob a escolha que a produziu.
  void recordGeneration(NativeImageResult result, {bool photo = false}) {
    final selection =
        (_selection != null && selectedVariant?.packId == result.modelId)
        ? _selection
        : selectionForPack(result.modelId);
    if (selection == null) return;
    perf.record(
      cardId: selection.cardId,
      // O modo é o da imagem: a pessoa pode ter trocado de modo enquanto ela era gerada.
      recipeId: recipeOf(result)?.id ?? selection.recipeId,
      width: result.width,
      height: result.height,
      steps: result.steps ?? stepsFor(selection),
      totalMs: result.elapsedMs,
      peakMb: result.peakMemoryMb,
      photo: photo,
    );
    notifyListeners();
  }

  void clearInstalledNotice() => lastInstalledPackId = null;

  @override
  void dispose() {
    _disposed = true;
    _poller?.cancel();
    super.dispose();
  }
}
