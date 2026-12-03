import 'dart:io';
import 'package:flutter/material.dart';

import '../../../core/catalog/catalog_controller.dart';
import '../../../core/catalog/model_card.dart';
import '../../../core/engine/run_session.dart';
import '../../../core/generation_controller.dart';
import '../../../core/formatting.dart' show formatBytes;
import '../../../theme/app_theme.dart';
import '../../run/run_slot.dart';
import 'stage_tint.dart';
import '../../../l10n/domain_copy.dart';
import '../../../l10n/localization.dart';

/// O palco de Criar: o resultado, a primeira vez sem modelo, ideias para começar, a faixa
/// compacta com o teclado aberto e, enquanto o motor trabalha, o encaixe da run.
class CreateStage extends StatelessWidget {
  const CreateStage({
    super.key,
    required this.controller,
    required this.catalog,
    required this.shown,
    required this.keyboardOpen,
    required this.onCancel,
    required this.onSuggestion,
    required this.onOpenModels,
    required this.onOpenImage,
    this.summary,
    this.onCloseSummary,
  });

  final GenerationController controller;
  final CatalogController catalog;
  final GeneratedImage? shown;
  final bool keyboardOpen;
  final VoidCallback onCancel;

  /// A sessão da geração que fez a imagem em tela, enquanto o resumo dela está aberto: a tela de
  /// run continua no palco depois de pronta, com o replay do processo.
  final RunSession? summary;
  final VoidCallback? onCloseSummary;
  final ValueChanged<String> onSuggestion;
  final VoidCallback onOpenModels;
  final ValueChanged<GeneratedImage> onOpenImage;

  @override
  Widget build(BuildContext context) {
    final run = controller.run;
    if (controller.isRunning && run != null) {
      // O cancelar fica na barra de ação, que não rola.
      return RunSlot(session: run, onCancel: onCancel, showCancel: false);
    }
    if (keyboardOpen) return _CompactStrip(image: shown, catalog: catalog);
    final summary = this.summary;
    if (summary != null) {
      // O mesmo encaixe de quando gerava: a tela de run não é recriada, e a revelação da imagem
      // acontece nela.
      return RunSlot(
        session: summary,
        onCancel: onCancel,
        onClose: onCloseSummary,
        showCancel: false,
      );
    }
    final image = shown;
    if (image != null) {
      return _ResultStage(image: image, onTap: () => onOpenImage(image));
    }
    if (catalog.loading) {
      return const _StageFrame(
        child: SizedBox(
          height: 240,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (catalog.snapshot.cards.isNotEmpty && catalog.installedCards.isEmpty) {
      return _FirstRun(catalog: catalog, onOpenModels: onOpenModels);
    }
    return _Ideas(card: catalog.selectedCard, onSuggestion: onSuggestion);
  }
}

/// A caixa do palco vazio: tom de cartão, cantos de 16, altura fixa para a tela não pular.
/// Altura do palco com resultado: o que sobra em 360 × 800 dp depois do cabeçalho, do
/// compositor, dos chips de receita, da barra do Gerar e da navegação.
const double stageHeight = 232;

/// Altura dos palcos vazios (ideias, primeira vez): um pouco menor que a do resultado, para os
/// chips de receita ficarem acima da dobra no celular de teste.
const double emptyStageHeight = 208;

class _StageFrame extends StatelessWidget {
  const _StageFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(
      minHeight: emptyStageHeight,
      minWidth: double.infinity,
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: LumenRadius.mdAll,
      ),
      child: child,
    ),
  );
}

class _ResultStage extends StatelessWidget {
  const _ResultStage({required this.image, required this.onTap});

  final GeneratedImage image;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final result = image.result;
    final aspect = result.width <= 0 || result.height <= 0
        ? 1.0
        : result.width / result.height;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // O palco nunca empurra o compositor para fora da tela: retrato fica contido.
        // O palco tem altura de sobra para o compositor e os três chips caberem sem rolar em
        // 360 × 800 dp; tocar abre a imagem inteira.
        final height = (width / aspect).clamp(200.0, stageHeight);
        final dpr = MediaQuery.devicePixelRatioOf(context);
        return Semantics(
          image: true,
          label: context.l10n.resultWithPrompt(image.prompt),
          button: true,
          child: GestureDetector(
            onTap: onTap,
            child: StageTint(
              path: result.path,
              height: height,
              child: RepaintBoundary(
                child: Image.file(
                  File(result.path),
                  key: ValueKey(result.path),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  cacheWidth: (width * dpr).round(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Com o teclado aberto o palco vira uma faixa de 56 dp: miniatura e estado.
class _CompactStrip extends StatelessWidget {
  const _CompactStrip({required this.image, required this.catalog});

  final GeneratedImage? image;
  final CatalogController catalog;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final card = catalog.selectedCard;
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          ClipRRect(
            borderRadius: LumenRadius.smAll,
            child: SizedBox.square(
              dimension: 56,
              child: image == null
                  ? ColoredBox(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      child: const Icon(Icons.auto_awesome_outlined),
                    )
                  : Image.file(
                      File(image!.result.path),
                      fit: BoxFit.cover,
                      cacheWidth: 168,
                    ),
            ),
          ),
          const SizedBox(width: LumenSpace.x3),
          Expanded(
            child: Text(
              image == null
                  ? context.l10n.readyToGenerate(
                      card == null
                          ? ''
                          : context.l10n.withModelSuffix(card.name),
                    )
                  : image!.result.isAnimated
                  ? context.l10n.latestGif(
                      image!.result.width,
                      image!.result.height,
                    )
                  : context.l10n.latestImage(
                      image!.result.width,
                      image!.result.height,
                    ),
              style: text.bodyMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Primeira vez, sem modelo nenhum: a sugestão para este aparelho e o download ali mesmo.
class _FirstRun extends StatelessWidget {
  const _FirstRun({required this.catalog, required this.onOpenModels});

  final CatalogController catalog;
  final VoidCallback onOpenModels;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final card = catalog.selectedCard ?? catalog.suggestedCard;
    final variant =
        card?.variantFor(catalog.selection ?? card.defaultSelection) ??
        card?.baseVariant;
    return _StageFrame(
      child: Padding(
        padding: const EdgeInsets.all(LumenSpace.x5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.download_for_offline_outlined,
              color: scheme.primary,
              size: 28,
            ),
            const SizedBox(height: LumenSpace.x2),
            Text(context.l10n.startWithModel, style: text.titleLarge),
            const SizedBox(height: LumenSpace.x1),
            Text(
              card == null
                  ? context.l10n.offlineModels
                  : '${card.name}. ${card.localizedSummary(context.l10n)}',
              style: text.bodyMedium,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: LumenSpace.x5),
            Wrap(
              spacing: LumenSpace.x2,
              runSpacing: LumenSpace.x2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (card != null && variant != null)
                  FilledButton.tonalIcon(
                    onPressed: variant.installing
                        ? null
                        : () => catalog.install(
                            catalog.selection ?? card.defaultSelection,
                          ),
                    icon: const Icon(Icons.download_rounded, size: 20),
                    label: Text(
                      variant.installing
                          ? context.l10n.downloadingPercent(
                              (variant.progress * 100).round(),
                            )
                          : context.l10n.downloadSize(
                              formatBytes(variant.missingBytes),
                            ),
                    ),
                  ),
                TextButton(
                  onPressed: onOpenModels,
                  child: Text(
                    catalog.hasModelChoice
                        ? context.l10n.viewModels
                        : context.l10n.modelDetails,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Palco vazio com modelo pronto: três ideias que já funcionam com o modelo escolhido.
class _Ideas extends StatelessWidget {
  const _Ideas({required this.card, required this.onSuggestion});

  final ModelCard? card;
  final ValueChanged<String> onSuggestion;

  List<(String, String)> _ideas(BuildContext context) {
    final writesText =
        card?.capabilities.contains(Capability.legibleText) ?? false;
    return [
      (
        context.l10n.exampleGreenhouse,
        'A glass greenhouse in an alpine valley at sunrise, natural photography.',
      ),
      (
        context.l10n.examplePortrait,
        'Portrait of an elderly fisherman by a window, soft natural light, 85mm photograph.',
      ),
      writesText
          ? (
              context.l10n.examplePoster,
              'A minimalist concert poster with the words "NOITE DE JAZZ" in bold letters, warm colors.',
            )
          : (
              context.l10n.exampleNeon,
              'A rainy neon-lit street at night, reflections on wet asphalt, cinematic.',
            ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return _StageFrame(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LumenSpace.x5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: LumenSpace.x5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.auto_awesome_outlined,
                    color: scheme.primary,
                    size: 28,
                  ),
                  const SizedBox(height: LumenSpace.x3),
                  Text(context.l10n.whatToSee, style: text.titleLarge),
                  const SizedBox(height: LumenSpace.x1),
                  Text(context.l10n.describeOrExample, style: text.bodyMedium),
                ],
              ),
            ),
            const SizedBox(height: LumenSpace.x5),
            SizedBox(
              height: LumenSpace.touch,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: LumenSpace.x5),
                itemCount: _ideas(context).length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: LumenSpace.x2),
                itemBuilder: (context, index) {
                  final (label, prompt) = _ideas(context)[index];
                  return ActionChip(
                    label: Text(label),
                    backgroundColor: scheme.surfaceContainerHigh,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    onPressed: () => onSuggestion(prompt),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
