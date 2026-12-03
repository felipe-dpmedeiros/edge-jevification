import 'package:flutter/material.dart';

import '../../../core/ai_host.dart';
import '../../../core/catalog/catalog_scope.dart';
import '../../../core/engine/run_session.dart';
import '../../../core/generation_controller.dart';
import '../../../core/formatting.dart' show formatBytes;
import '../../../main.dart' show StudioScope;
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../create_draft.dart';
import 'composer.dart';
import 'create_controls.dart';
import 'create_stage.dart';
import 'format_sheet.dart';
import 'image_create_flows.dart';
import 'model_picker_sheet.dart';
import 'photo_sheet.dart';
import 'prompt_sheets.dart';
import 'recipe_sheet.dart';
import 'result_details_sheet.dart';
import '../../../l10n/domain_copy.dart';
import '../../../l10n/localization.dart';

/// Criar imagem: palco em cima, compositor embaixo e o Gerar fixo acima do teclado. Três
/// decisões (o quê, formato, modelo); o resto é consequência exibida ou fica um nível abaixo.
class ImageCreatePane extends StatefulWidget {
  const ImageCreatePane({
    super.key,
    required this.draft,
    required this.onOpenEditor,
    required this.onOpenModels,
    required this.onGenerated,
    this.generateSignal,
  });

  final CreateDraft draft;
  final ValueChanged<ImageSourceRef> onOpenEditor;
  final VoidCallback onOpenModels;
  final ValueChanged<GeneratedImage> onGenerated;

  /// Pedido de gerar vindo de fora: a aba Editar prepara o rascunho e pede a geração aqui, onde a
  /// passada aparece ao vivo.
  final Listenable? generateSignal;

  @override
  State<ImageCreatePane> createState() => _ImageCreatePaneState();
}

class _ImageCreatePaneState extends State<ImageCreatePane>
    with ImageCreateFlows, WidgetsBindingObserver {
  final _focus = FocusNode();
  GeneratedImage? _shown;

  /// A geração cujo resumo a pessoa recolheu: a imagem dela volta ao palco comum. "Rever o
  /// processo", nos detalhes, traz o resumo de volta enquanto a sessão existir.
  RunSession? _dismissedRun;
  RunSession? _lastRun;

  /// Teclado aberto: o palco vira uma faixa de 56 dp. Lido das métricas da janela, porque o
  /// Scaffold de fora tira o recuo do teclado do MediaQuery desta tela.
  bool _keyboardOpen = false;
  String? _lastNoticePack;

  @override
  CreateDraft get draft => widget.draft;

  @override
  ValueChanged<GeneratedImage> get onGenerated => (image) {
    setState(() => _shown = image);
    widget.onGenerated(image);
  };

  @override
  VoidCallback get onOpenModels => widget.onOpenModels;

  @override
  void focusPrompt() => _focus.requestFocus();

  @override
  void initState() {
    super.initState();
    widget.draft.addListener(_onDraft);
    widget.generateSignal?.addListener(_onGenerateSignal);
    WidgetsBinding.instance.addObserver(this);
  }

  void _onGenerateSignal() {
    if (mounted) generate();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final open = View.of(context).viewInsets.bottom > 0;
    if (open == _keyboardOpen) return;
    setState(() {
      _keyboardOpen = open;
      // Quem abre o teclado vai escrever a próxima: o resumo da anterior sai do caminho.
      if (open) _dismissedRun = _lastRun;
    });
  }

  @override
  void didUpdateWidget(covariant ImageCreatePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft != widget.draft) {
      oldWidget.draft.removeListener(_onDraft);
      widget.draft.addListener(_onDraft);
    }
    if (oldWidget.generateSignal != widget.generateSignal) {
      oldWidget.generateSignal?.removeListener(_onGenerateSignal);
      widget.generateSignal?.addListener(_onGenerateSignal);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Um download que termina vira aviso; o que a pessoa mandou baixar com "Baixar e gerar" gera.
    final catalog = CatalogScope.of(context);
    final installed = catalog.lastInstalledPackId;
    if (installed == null || installed == _lastNoticePack) return;
    _lastNoticePack = installed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final found = catalog.snapshot.findPack(installed);
      catalog.clearInstalledNotice();
      if (found != null) toast(context.l10n.modelReady(found.$1.name));
      if (pendingPackId == installed &&
          catalog.selectedVariant?.packId == installed) {
        pendingPackId = null;
        generate();
      }
    });
  }

  @override
  void dispose() {
    widget.draft.removeListener(_onDraft);
    widget.generateSignal?.removeListener(_onGenerateSignal);
    WidgetsBinding.instance.removeObserver(this);
    _focus.dispose();
    super.dispose();
  }

  void _onDraft() {
    if (mounted) setState(() {});
  }

  GeneratedImage? _shownImage(GenerationController controller) {
    final shown = _shown;
    if (shown != null && controller.gallery.contains(shown)) return shown;
    return controller.lastImage;
  }

  /// A sessão que gerou [shown], se ela ainda existe e terminou bem.
  RunSession? _runOf(GenerationController controller, GeneratedImage? shown) {
    final run = controller.run;
    if (run == null || shown == null || run.status != RunStatus.done) {
      return null;
    }
    final path = run.result?.path;
    return path != null && path == shown.result.path ? run : null;
  }

  Future<void> _export(GeneratedImage image) async {
    final l10n = context.l10n;
    try {
      final uri = await AiHostEditing.exportToGallery(image.result.path);
      toast(uri == null ? l10n.exportFailed : l10n.exportedToPhotos);
    } catch (_) {
      toast(l10n.exportFailed);
    }
  }

  /// Depois de um GIF: Editar com a mesma foto, para escolher outro efeito.
  void _otherEffect() {
    if (draft.hasPhoto) widget.onOpenEditor(draft.photos.first);
  }

  Future<void> _share(GeneratedImage image) async {
    final l10n = context.l10n;
    try {
      await AiHostEditing.shareImage(image.result.path, text: image.prompt);
    } catch (_) {
      toast(l10n.shareFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = StudioScope.of(context);
    final catalog = CatalogScope.of(context);
    final settings = controller.settings;
    final running = controller.isRunning;
    final busy = running || improving || checking;
    final keyboardOpen = _keyboardOpen;
    final shown = _shownImage(controller);
    final variant = catalog.selectedVariant;
    final photo = photoState(catalog, draft);
    final estimate = catalog.estimate(photo: draft.hasPhoto);
    // Um efeito animado sai como GIF: o botão diz "Animar", e o tempo é a estimativa de referência.
    final animating = jevEditing(catalog, draft) && draft.jevTask.animated;
    final run = controller.run;
    _lastRun = run;
    final shownRun = _runOf(controller, shown);
    final summary = identical(shownRun, _dismissedRun) ? null : shownRun;
    // Gerando e, depois, no resumo, o palco é a mesma tela de run: a chave não muda quando a
    // imagem chega, e a revelação acontece no lugar.
    final stageKey =
        (running && run != null) || (summary != null && !keyboardOpen)
        ? 'run_${identityHashCode(run)}'
        : '${running}_${keyboardOpen}_${shown?.result.path}';

    // O botão diz o que vai acontecer: gerar com o tempo estimado, baixar e gerar com o tamanho,
    // ou o que o app está fazendo agora.
    String label;
    String? detail;
    IconData icon;
    VoidCallback? action;
    if (running) {
      // Gerando, a barra troca o botão pelo segurar para cancelar; a etapa e o relógio estão no
      // cabeçalho da run.
      label = context.l10n.generating;
      icon = Icons.hourglass_top_rounded;
    } else if (improving) {
      label = context.l10n.improvingPrompt;
      icon = Icons.auto_awesome_rounded;
    } else if (checking) {
      label = context.l10n.checkingModel;
      icon = Icons.sync_rounded;
    } else if (variant == null) {
      label = context.l10n.chooseModel;
      icon = Icons.memory_rounded;
      action = () =>
          showModelPicker(context, onOpenModels: widget.onOpenModels);
    } else if (variant.installing) {
      label = context.l10n.downloadingPercent((variant.progress * 100).round());
      icon = Icons.downloading_rounded;
      action = widget.onOpenModels;
    } else if (!variant.installed) {
      label = context.l10n.downloadAndGenerate;
      detail = formatBytes(variant.missingBytes);
      icon = Icons.download_rounded;
      action = generate;
    } else if (animating) {
      label = context.l10n.animate;
      // O tempo de um GIF ainda não foi medido no aparelho, e o das imagens não serve: cerca de
      // um minuto, estimado.
      detail = '~1 min';
      icon = Icons.gif_box_outlined;
      action = generate;
    } else {
      label = context.l10n.generate;
      detail = estimate?.short;
      icon = Icons.auto_awesome_rounded;
      // Os estilos e o colorir do Jeveration não pedem texto: a foto basta.
      action = draft.hasText || promptOptional(catalog, draft)
          ? generate
          : null;
    }

    return Column(
      children: [
        Expanded(
          child: ListView(
            key: const PageStorageKey('create-image-scroll'),
            padding: const EdgeInsets.fromLTRB(
              LumenSpace.gutter,
              LumenSpace.x2,
              LumenSpace.gutter,
              LumenSpace.x4,
            ),
            children: [
              AnimatedSwitcher(
                duration: LumenMotion.base,
                child: KeyedSubtree(
                  key: ValueKey(stageKey),
                  child: CreateStage(
                    controller: controller,
                    catalog: catalog,
                    shown: shown,
                    keyboardOpen: keyboardOpen,
                    onCancel: controller.cancel,
                    onSuggestion: (prompt) => draft.prompt.text = prompt,
                    onOpenModels: widget.onOpenModels,
                    // Tocar num GIF volta à foto dele em Editar, como "Outro efeito".
                    onOpenImage: (image) => image.result.isAnimated
                        ? _otherEffect()
                        : widget.onOpenEditor(image.source),
                    summary: summary,
                    onCloseSummary: () =>
                        setState(() => _dismissedRun = shownRun),
                  ),
                ),
              ),
              if (shown != null && !running && !keyboardOpen) ...[
                const SizedBox(height: LumenSpace.x1),
                ResultActions(
                  animated: shown.result.isAnimated,
                  onEdit: !shown.result.isAnimated
                      ? () => widget.onOpenEditor(shown.source)
                      : draft.hasPhoto
                      ? _otherEffect
                      : null,
                  onVariation: busy
                      ? null
                      : () {
                          draft.setSeedLocked(false);
                          generate();
                        },
                  onUseAsReference: () =>
                      draft.setPhotos([shown.source], mode: PhotoMode.edit),
                  onShare: () => _share(shown),
                  onExport: () => _export(shown),
                  onDetails: () => showResultDetails(
                    context,
                    result: shown.result,
                    prompt: shown.prompt,
                    // O modo que fez esta imagem, e não o que está escolhido agora.
                    recipeLabel: catalog
                        .recipeOf(shown.result)
                        ?.localizedLabel(context.l10n),
                    onUseSeed: () => draft.setLockedSeed(shown.result.seed!),
                    // O processo fica em memória até a próxima geração: dá para revê-lo
                    // enquanto a sessão desta imagem existir e o resumo estiver recolhido.
                    onReplay: shownRun != null && summary == null
                        ? () => setState(() => _dismissedRun = null)
                        : null,
                  ),
                ),
              ],
              if (controller.gallery.length > 1 &&
                  !running &&
                  !keyboardOpen) ...[
                const SizedBox(height: LumenSpace.x2),
                SessionStrip(
                  images: controller.gallery,
                  shown: shown,
                  onSelect: (image) => setState(() => _shown = image),
                ),
              ],
              if (!running && controller.message != null) ...[
                const SizedBox(height: LumenSpace.x3),
                NoticeBox(
                  localizedGenerationMessage(
                    context.l10n,
                    controller.errorCode,
                    controller.message!,
                  ),
                  tone: controller.stage == GenerationStage.failed
                      ? NoticeTone.error
                      : NoticeTone.info,
                  actionLabel: controller.errorCode == 'MODEL_NOT_INSTALLED'
                      ? (catalog.hasModelChoice
                            ? context.l10n.openModels
                            : context.l10n.modelDetails)
                      : null,
                  onAction: widget.onOpenModels,
                ),
              ],
              const SizedBox(height: LumenSpace.x3),
              Composer(
                // O campo de texto mora aqui, e as ações da imagem, a faixa da sessão e os avisos
                // vêm e vão antes dele (o teclado aberto tira as duas primeiras). Sem a chave, a
                // lista o reconheceria só pela posição: ele seria refeito quando o teclado sobe,
                // perderia o foco e o teclado desceria logo depois de aparecer.
                key: const ValueKey('create-composer'),
                draft: draft,
                focusNode: _focus,
                enabled: !busy,
                collapsed: running,
                improving: improving,
                photoState: photo,
                photoLabel: draft.hasPhoto
                    ? photoChipLabel(
                        translations: context.l10n,
                        draft,
                        jeveration: catalog.selectedCard?.isJeveration ?? false,
                      )
                    : null,
                onPhoto: () => showPhotoSheet(context, draft),
                onStyle: () => showStyleSheet(context, draft),
              ),
              if (!running) ...[
                const SizedBox(height: LumenSpace.x3),
                RecipeRow(
                  catalog: catalog,
                  settings: settings,
                  enabled: !busy,
                  onModel: () => showModelPicker(
                    context,
                    onOpenModels: widget.onOpenModels,
                  ),
                  onFormat: () => showFormatSheet(context),
                  onRecipe: () =>
                      showRecipeSheet(context, hasPhoto: draft.hasPhoto),
                ),
              ],
            ],
          ),
        ),
        CreateActionBar(
          seedLocked: draft.seedLocked,
          seed: draft.lockedSeed,
          onSeed: () => showSeedSheet(
            context,
            draft,
            lastSeed: controller.lastImage?.result.seed,
          ),
          label: label,
          detail: detail,
          icon: icon,
          busy: busy,
          still: running,
          onPressed: action,
          onCancel: running ? controller.cancel : null,
        ),
      ],
    );
  }
}
