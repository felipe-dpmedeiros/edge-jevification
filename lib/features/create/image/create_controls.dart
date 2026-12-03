import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/catalog/catalog_controller.dart';
import '../../../core/catalog/image_format.dart';
import '../../../core/generation_controller.dart';
import '../../../design/components/model_row.dart';
import '../../../design/components/recipe_chip.dart';
import '../../run/live/hold_to_cancel.dart';
import '../../../theme/app_theme.dart';
import 'format_sheet.dart';
import '../../../l10n/domain_copy.dart';
import '../../../l10n/localization.dart';

/// As três escolhas da receita: o modelo numa linha inteira e, embaixo, o formato e o modo.
class RecipeRow extends StatelessWidget {
  const RecipeRow({
    super.key,
    required this.catalog,
    required this.settings,
    required this.enabled,
    required this.onModel,
    required this.onFormat,
    required this.onRecipe,
  });

  final CatalogController catalog;
  final GenerationSettings settings;
  final bool enabled;
  final VoidCallback onModel;
  final VoidCallback onFormat;
  final VoidCallback onRecipe;

  @override
  Widget build(BuildContext context) {
    final card = catalog.selectedCard;
    final variant = catalog.selectedVariant;
    final recipe = catalog.selectedRecipe;
    final missing = variant != null && !variant.installed;
    // O encoder que não é o padrão aparece no nome: é ele que decide o que o modelo aceita.
    final encoder = card?.encoders
        .where(
          (item) =>
              item.id == catalog.selection?.encoderId && item.id != 'default',
        )
        .firstOrNull;
    // A precisão que não é a preferida da receita também.
    final precision = catalog.selection?.precisionId;
    final otherPrecision =
        recipe != null &&
            precision != null &&
            recipe.precisions.length > 1 &&
            precision != recipe.precisions.first
        ? precision.toUpperCase()
        : null;
    final cardName = card == null
        ? ''
        : [
            card.name,
            if (encoder != null) encoder.label,
            if (otherPrecision != null) otherPrecision,
          ].join(' · ');
    final modelLabel = card == null
        ? (catalog.loading ? context.l10n.loading : context.l10n.chooseModel)
        : variant != null && variant.installing
        ? '$cardName · ${(variant.progress * 100).round()}%'
        : cardName;
    final sizes = card == null || card.sizes.isEmpty
        ? const [256, 384, 512]
        : card.sizes;
    final aspect = ImageAspect.parse(settings.aspect);
    final tier = ImageFormats.tierOf(settings.resolution, sizes);
    // Jeveration: 512 × 512 sempre, e só entende inglês. O chip diz isso e abre a explicação.
    final jeveration = card?.isJeveration ?? false;
    final formatText = jeveration
        ? '512×512 · EN'
        : settings.customSize
        ? '${settings.width}×${settings.height}'
        : tier?.localizedLabel(context.l10n) ?? '${settings.resolution} px';
    // O modelo numa linha inteira (o nome não pode virar reticências); formato e modo embaixo.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RecipeChip(
          expand: true,
          icon: card == null
              ? Icons.memory_rounded
              : (missing ? Icons.download_rounded : roleIcon(card.role)),
          label: modelLabel,
          warning: missing,
          semanticsLabel: missing
              ? context.l10n.modelNotDownloaded(modelLabel)
              : context.l10n.changeModelLabel(modelLabel),
          onTap: enabled ? onModel : null,
        ),
        const SizedBox(height: LumenSpace.x2),
        Row(
          children: [
            Expanded(
              child: RecipeChip(
                expand: true,
                icon: jeveration
                    ? Icons.crop_square_rounded
                    : settings.customSize
                    ? Icons.straighten_rounded
                    : aspectIcon(aspect),
                label: formatText,
                semanticsLabel: jeveration
                    ? context.l10n.fixedFormatLabel
                    : context.l10n.changeFormatLabel(
                        formatLabel(settings, sizes, context.l10n),
                      ),
                onTap: enabled ? onFormat : null,
              ),
            ),
            if (recipe != null) ...[
              const SizedBox(width: LumenSpace.x2),
              Expanded(
                child: RecipeChip(
                  expand: true,
                  icon: Icons.speed_rounded,
                  label: recipe.localizedLabel(context.l10n),
                  semanticsLabel: context.l10n.changeModeLabel(
                    recipe.localizedLabel(context.l10n),
                    card?.localizedStepsLabel(context.l10n, settings.steps) ??
                        context.l10n.stepCount(settings.steps),
                  ),
                  onTap: enabled ? onRecipe : null,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// A barra fixa acima do teclado e da navegação: a semente e o Gerar com o tempo estimado.
class CreateActionBar extends StatelessWidget {
  const CreateActionBar({
    super.key,
    required this.seedLocked,
    required this.seed,
    required this.onSeed,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.detail,
    this.busy = false,
    this.still = false,
    this.onCancel,
  });

  final bool seedLocked;
  final int seed;
  final VoidCallback onSeed;
  final String label;

  /// O tempo estimado ("~1 min"), a consequência visível de cada escolha.
  final String? detail;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool busy;

  /// Ocupado com o motor gerando: o ícone fica parado em vez do indicador.
  final bool still;

  /// Com o motor gerando, o botão vira o cancelar de segurar: a tela de run ocupa o palco e o
  /// cancelar dela ficaria abaixo da dobra.
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LumenSpace.gutter,
          LumenSpace.x2,
          LumenSpace.gutter,
          LumenSpace.x3,
        ),
        child: Row(
          children: [
            Tooltip(
              message: seedLocked
                  ? context.l10n.fixedSeedValue(seed)
                  : context.l10n.randomSeedEachImage,
              child: Material(
                color: seedLocked
                    ? scheme.secondaryContainer
                    : scheme.surfaceContainerHigh,
                borderRadius: LumenRadius.mdAll,
                child: InkWell(
                  onTap: onSeed,
                  borderRadius: LumenRadius.mdAll,
                  child: Semantics(
                    button: true,
                    label: seedLocked
                        ? context.l10n.changeFixedSeed(seed)
                        : context.l10n.changeRandomSeed,
                    excludeSemantics: true,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 56,
                        minHeight: 56,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: LumenSpace.x3,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              seedLocked
                                  ? Icons.lock_outline_rounded
                                  : Icons.casino_outlined,
                              color: seedLocked
                                  ? scheme.onSecondaryContainer
                                  : scheme.onSurfaceVariant,
                            ),
                            if (seedLocked) ...[
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 72),
                                child: Text(
                                  '$seed',
                                  overflow: TextOverflow.ellipsis,
                                  style: text.labelLarge?.copyWith(
                                    color: scheme.onSecondaryContainer,
                                    fontFeatures: tabularFigures,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: LumenSpace.x2),
            if (still && onCancel != null)
              Expanded(
                child: HoldToCancel(
                  onCancel: onCancel!,
                  height: 56,
                  borderRadius: LumenRadius.pillAll,
                ),
              )
            else
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: FilledButton(
                    onPressed: onPressed,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Gerando, ícone parado: girando, custava 16-19% da geração no celular de teste.
                        if (busy && !still)
                          SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.onSurfaceVariant,
                            ),
                          )
                        else
                          Icon(icon, size: 20),
                        const SizedBox(width: LumenSpace.x2),
                        Flexible(
                          child: Text(
                            detail == null ? label : '$label · $detail',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFeatures: tabularFigures,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// As ações do resultado, na linha logo abaixo do palco. Um GIF não vira foto de edição nem tem
/// variação: as ações dele são outro efeito na mesma foto, compartilhar, exportar e os detalhes.
class ResultActions extends StatelessWidget {
  const ResultActions({
    super.key,
    required this.onEdit,
    required this.onVariation,
    required this.onUseAsReference,
    required this.onShare,
    required this.onExport,
    required this.onDetails,
    this.animated = false,
  });

  /// Numa imagem, abre Editar com ela como foto. Num GIF ([animated]), volta a Editar com a foto
  /// de onde ele saiu, para outro efeito (nulo quando a foto já saiu do rascunho).
  final VoidCallback? onEdit;
  final VoidCallback? onVariation;
  final VoidCallback onUseAsReference;
  final VoidCallback onShare;
  final VoidCallback onExport;
  final VoidCallback onDetails;

  /// O resultado é um GIF de um efeito animado.
  final bool animated;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget action(IconData icon, String label, VoidCallback? onTap) => Expanded(
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: scheme.onSurface,
          padding: const EdgeInsets.symmetric(vertical: LumenSpace.x1),
          minimumSize: const Size(48, 56),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            const SizedBox(height: 2),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
    if (animated) {
      return Row(
        children: [
          action(Icons.gif_box_outlined, context.l10n.anotherEffect, onEdit),
          action(Icons.ios_share_rounded, context.l10n.share, onShare),
          action(Icons.save_alt_rounded, context.l10n.export, onExport),
          action(Icons.info_outline_rounded, context.l10n.details, onDetails),
        ],
      );
    }
    return Row(
      children: [
        action(Icons.auto_fix_high_rounded, context.l10n.edit, onEdit),
        action(Icons.shuffle_rounded, context.l10n.variation, onVariation),
        action(Icons.ios_share_rounded, context.l10n.share, onShare),
        Expanded(
          child: PopupMenuButton<String>(
            tooltip: context.l10n.moreActions,
            onSelected: (value) => switch (value) {
              'reference' => onUseAsReference(),
              'share' => onShare(),
              'export' => onExport(),
              _ => onDetails(),
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'reference',
                child: Text(context.l10n.editWithJeveration),
              ),
              PopupMenuItem(value: 'share', child: Text(context.l10n.share)),
              PopupMenuItem(
                value: 'export',
                child: Text(context.l10n.exportToPhotos),
              ),
              PopupMenuItem(
                value: 'details',
                child: Text(context.l10n.detailsAndTimings),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: LumenSpace.x2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.more_horiz_rounded, size: 22),
                  const SizedBox(height: 2),
                  Text(
                    context.l10n.more,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Os resultados desta sessão, em miniaturas; tocar põe a imagem no palco.
class SessionStrip extends StatelessWidget {
  const SessionStrip({
    super.key,
    required this.images,
    required this.shown,
    required this.onSelect,
  });

  final List<GeneratedImage> images;
  final GeneratedImage? shown;
  final ValueChanged<GeneratedImage> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return SizedBox(
      height: 56,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: images.length,
        separatorBuilder: (_, _) => const SizedBox(width: LumenSpace.x2),
        itemBuilder: (context, index) {
          final image = images[index];
          final selected = identical(image, shown);
          return Semantics(
            button: true,
            selected: selected,
            label: context.l10n.sessionResult(images.length - index),
            child: GestureDetector(
              onTap: () => onSelect(image),
              child: Container(
                width: 56,
                height: 56,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  borderRadius: LumenRadius.smAll,
                  color: selected ? scheme.primary : Colors.transparent,
                ),
                child: ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                  child: RepaintBoundary(
                    child: Image.file(
                      File(image.result.path),
                      fit: BoxFit.cover,
                      cacheWidth: (52 * dpr).round(),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
