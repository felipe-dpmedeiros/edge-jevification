import 'package:flutter/material.dart';

import '../../../core/catalog/catalog_controller.dart';
import '../../../core/catalog/catalog_scope.dart';
import '../../../core/catalog/model_card.dart';
import '../../../core/perf/perf_store.dart';
import '../../../design/components/sheets.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';

Future<void> showRecipeSheet(BuildContext context, {required bool hasPhoto}) =>
    showLumenSheet<void>(
      context,
      builder: (_) => RecipeSheet(hasPhoto: hasPhoto),
    );

/// Modo de geração do modelo escolhido: as receitas com o tempo de cada uma. O Jeveration tem
/// duas, "Instantâneo" (uma passada) e "Refinado" (duas), e nada para ajustar nelas.
class RecipeSheet extends StatelessWidget {
  const RecipeSheet({super.key, required this.hasPhoto});

  final bool hasPhoto;

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.of(context);
    final card = catalog.selectedCard;
    final recipe = catalog.selectedRecipe;
    final selection = catalog.selection;
    if (card == null || recipe == null || selection == null) {
      return const SheetBody(
        title: 'Modo de geração',
        children: [Text('Escolha um modelo primeiro.')],
      );
    }
    final recipes = catalog.recipesOf(card);
    return SheetBody(
      title: 'Modo de geração',
      subtitle: card.name,
      children: [
        for (final option in recipes) ...[
          _RecipeRow(
            recipe: option,
            selected: option.id == recipe.id,
            stepsLabel: card.stepsLabel(option.steps),
            estimate: catalog.estimate(
              photo: hasPhoto,
              selection: selection.copyWith(
                recipeId: option.id,
                precisionId: CatalogController.precisionFor(option, selection),
              ),
            ),
            onTap: () => catalog.selectRecipe(option.id),
          ),
          const SizedBox(height: LumenSpace.x2),
        ],
        const SizedBox(height: LumenSpace.x3),
        const NoticeBox(
          'Sem passos de difusão, CFG nem prompt negativo. Prompts em inglês · 512×512.',
        ),
      ],
    );
  }
}

class _RecipeRow extends StatelessWidget {
  const _RecipeRow({
    required this.recipe,
    required this.selected,
    required this.stepsLabel,
    required this.estimate,
    required this.onTap,
  });

  final Recipe recipe;
  final bool selected;

  /// "1 passada", "2 passadas": como o cartão conta os passos deste modo.
  final String stepsLabel;
  final PerfEstimate? estimate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final foreground = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? scheme.secondaryContainer : scheme.surfaceContainer,
        borderRadius: LumenRadius.mdAll,
        child: InkWell(
          onTap: onTap,
          borderRadius: LumenRadius.mdAll,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LumenSpace.x4,
              vertical: LumenSpace.x3,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              recipe.label,
                              style: text.titleSmall?.copyWith(
                                color: foreground,
                              ),
                            ),
                          ),
                          if (recipe.experimental) ...[
                            const SizedBox(width: LumenSpace.x2),
                            const StatusPill(
                              label: 'experimental',
                              color: LumenColors.amber,
                            ),
                          ],
                        ],
                      ),
                      Text(recipe.summary, style: text.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: LumenSpace.x3),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      estimate?.short ?? 'não medido',
                      style: text.labelLarge?.copyWith(
                        color: foreground,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                    Text(stepsLabel, style: text.bodySmall),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
