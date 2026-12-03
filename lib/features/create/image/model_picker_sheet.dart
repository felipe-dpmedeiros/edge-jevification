import 'package:flutter/material.dart';

import '../../../core/catalog/catalog_controller.dart';
import '../../../core/catalog/catalog_scope.dart';
import '../../../core/catalog/model_card.dart';
import '../../../core/formatting.dart' show formatBytes;
import '../../../design/components/model_row.dart';
import '../../../design/components/sheets.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../../../l10n/domain_copy.dart';
import '../../../l10n/localization.dart';

Future<void> showModelPicker(
  BuildContext context, {
  required VoidCallback onOpenModels,
}) => showLumenSheet<void>(
  context,
  builder: (_) => ModelPickerSheet(onOpenModels: onOpenModels),
);

/// O seletor de modelo: instalados primeiro, na ordem de uso; capacidades em ícones; o tempo
/// para o formato atual; download na própria linha. Escolher não fecha a folha: a linha escolhida
/// abre os modos dela.
class ModelPickerSheet extends StatelessWidget {
  const ModelPickerSheet({super.key, required this.onOpenModels});

  final VoidCallback onOpenModels;

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.of(context);
    final selection = catalog.selection;
    final installed = catalog.installedCards;
    final downloadable = catalog.downloadableCards;
    return SheetBody(
      title: context.l10n.selectModelTitle,
      subtitle: installed.isEmpty
          ? context.l10n.noModelOnDevice
          : context.l10n.modelStorageSummary(
              installed.length,
              formatBytes(catalog.snapshot.freeStorageBytes),
            ),
      children: [
        if (installed.isNotEmpty) ...[
          SectionLabel(context.l10n.onThisDevice),
          const SizedBox(height: LumenSpace.x2),
          for (final card in installed) ...[
            _row(context, catalog, card, selection),
            const SizedBox(height: LumenSpace.x2),
          ],
          const SizedBox(height: LumenSpace.x2),
        ],
        if (downloadable.isNotEmpty) ...[
          SectionLabel(context.l10n.availableToDownload),
          const SizedBox(height: LumenSpace.x2),
          for (final card in downloadable) ...[
            _row(context, catalog, card, selection),
            const SizedBox(height: LumenSpace.x2),
          ],
        ],
        const SizedBox(height: LumenSpace.x2),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () {
              Navigator.pop(context);
              onOpenModels();
            },
            // Com um modelo só não há lista para ver: o atalho abre a página dele.
            icon: Icon(
              catalog.hasModelChoice
                  ? Icons.grid_view_rounded
                  : Icons.info_outline_rounded,
              size: 20,
            ),
            label: Text(
              catalog.hasModelChoice
                  ? context.l10n.seeAllModels
                  : context.l10n.modelDetails,
            ),
          ),
        ),
        const SizedBox(height: LumenSpace.x2),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.done),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    CatalogController catalog,
    ModelCard card,
    ModelSelection? selection,
  ) {
    final selected = card.id == selection?.cardId;
    // O que a linha anuncia é o que o toque escolhe: a combinação instalada, quando a padrão
    // não está no aparelho.
    final target = selected ? selection! : catalog.selectionFor(card);
    final variant = card.variantFor(target) ?? card.baseVariant;
    final estimate = catalog.estimate(selection: target);
    final status = variant.installed
        ? (estimate?.short ?? context.l10n.timeNotMeasured)
        : variant.installing
        ? context.l10n.downloadingPercent((variant.progress * 100).round())
        : context.l10n.downloadSize(formatBytes(variant.missingBytes));
    final recipes = catalog.recipesOf(card);
    final precisions = selected
        ? card.recipe(selection!.recipeId)?.precisions ?? const <String>[]
        : const <String>[];
    return ModelRow(
      card: card,
      selection: target,
      selected: selected,
      subtitle: '${card.role.localizedLabel(context.l10n)} · $status',
      starred: catalog.prefs.defaultCardId == card.id,
      onStar: card.installed ? () => catalog.toggleDefault(card.id) : null,
      onTap: () => catalog.selectCard(card.id),
      trailing: card.installed
          ? null
          : _DownloadAction(
              installing: variant.installing,
              progress: variant.progress,
              onDownload: () async {
                catalog.selectCard(card.id);
                final error = await catalog.install(card.defaultSelection);
                if (error != null && context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(error)));
                }
              },
            ),
      footer:
          selected &&
              (recipes.length > 1 ||
                  card.encoders.length > 1 ||
                  precisions.length > 1)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (recipes.length > 1)
                  _RecipeStrip(
                    catalog: catalog,
                    recipes: recipes,
                    selected: selection!.recipeId,
                  ),
                if (card.encoders.length > 1) ...[
                  if (recipes.length > 1) const SizedBox(height: LumenSpace.x1),
                  _EncoderStrip(
                    catalog: catalog,
                    card: card,
                    selection: selection!,
                  ),
                ],
                if (precisions.length > 1) ...[
                  const SizedBox(height: LumenSpace.x1),
                  _PrecisionStrip(
                    catalog: catalog,
                    card: card,
                    selection: selection!,
                  ),
                ],
              ],
            )
          : null,
    );
  }
}

/// O encoder de texto do cartão escolhido: o padrão ou o sem filtro. A opção que ainda não está
/// no aparelho mostra o que falta baixar, e o Gerar passa a dizer "Baixar e gerar".
class _EncoderStrip extends StatelessWidget {
  const _EncoderStrip({
    required this.catalog,
    required this.card,
    required this.selection,
  });

  final CatalogController catalog;
  final ModelCard card;
  final ModelSelection selection;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 34, right: LumenSpace.x2),
      child: Wrap(
        spacing: LumenSpace.x2,
        runSpacing: LumenSpace.x1,
        children: [
          for (final encoder in card.encoders)
            Builder(
              builder: (context) {
                final variant = card.variantFor(
                  selection.copyWith(encoderId: encoder.id),
                );
                if (variant == null) return const SizedBox.shrink();
                final name = encoder.id == 'default'
                    ? context.l10n.defaultEncoder
                    : encoder.label;
                return ChoiceChip(
                  label: Text(
                    variant.installed
                        ? name
                        : '$name · ${formatBytes(variant.missingBytes)}',
                  ),
                  selected: encoder.id == selection.encoderId,
                  backgroundColor: scheme.surfaceContainerHigh,
                  selectedColor: scheme.primary.withValues(alpha: 0.22),
                  onSelected: (_) => catalog.setEncoder(encoder.id),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// A quantização dos pesos, quando a receita escolhida tem mais de uma. A preferida vem primeiro;
/// a nota diz o que se troca.
class _PrecisionStrip extends StatelessWidget {
  const _PrecisionStrip({
    required this.catalog,
    required this.card,
    required this.selection,
  });

  final CatalogController catalog;
  final ModelCard card;
  final ModelSelection selection;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final recipe = card.recipe(selection.recipeId);
    if (recipe == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 34, right: LumenSpace.x2),
      child: Wrap(
        spacing: LumenSpace.x2,
        runSpacing: LumenSpace.x1,
        children: [
          for (final precision in recipe.precisions)
            Builder(
              builder: (context) {
                final variant = card.variantFor(
                  selection.copyWith(precisionId: precision),
                );
                if (variant == null) return const SizedBox.shrink();
                final note = recipe.precisionNotes[precision];
                final name = note == null || note.isEmpty
                    ? precision.toUpperCase()
                    : '${precision.toUpperCase()} · $note';
                return ChoiceChip(
                  label: Text(
                    variant.installed
                        ? name
                        : '$name · ${formatBytes(variant.missingBytes)}',
                  ),
                  selected: precision == selection.precisionId,
                  backgroundColor: scheme.surfaceContainerHigh,
                  selectedColor: scheme.primary.withValues(alpha: 0.22),
                  onSelected: (_) => catalog.setPrecision(precision),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _RecipeStrip extends StatelessWidget {
  const _RecipeStrip({
    required this.catalog,
    required this.recipes,
    required this.selected,
  });

  final CatalogController catalog;
  final List<Recipe> recipes;
  final String selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 34, right: LumenSpace.x2),
      child: Wrap(
        spacing: LumenSpace.x2,
        runSpacing: LumenSpace.x1,
        children: [
          for (final recipe in recipes)
            ChoiceChip(
              label: Text(recipe.localizedLabel(context.l10n)),
              selected: recipe.id == selected,
              backgroundColor: scheme.surfaceContainerHigh,
              selectedColor: scheme.primary.withValues(alpha: 0.22),
              onSelected: (_) => catalog.selectRecipe(recipe.id),
            ),
        ],
      ),
    );
  }
}

class _DownloadAction extends StatelessWidget {
  const _DownloadAction({
    required this.installing,
    required this.progress,
    required this.onDownload,
  });

  final bool installing;
  final double progress;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    if (installing) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: LumenSpace.x3),
        child: SizedBox.square(
          dimension: 28,
          child: CircularProgressIndicator(
            value: progress <= 0 ? null : progress,
            strokeWidth: 3,
          ),
        ),
      );
    }
    return TextButton.icon(
      onPressed: onDownload,
      icon: const Icon(Icons.download_rounded, size: 20),
      label: Text(context.l10n.download),
    );
  }
}
