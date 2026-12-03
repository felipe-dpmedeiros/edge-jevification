import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/catalog/catalog_scope.dart';
import '../../../core/catalog/image_format.dart';
import '../../../core/generation_controller.dart';
import '../../../core/resolution_limits.dart';
import '../../../design/components/sheets.dart';
import '../../../main.dart' show StudioScope;
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../../../l10n/domain_copy.dart';
import '../../../l10n/localization.dart';

Future<void> showFormatSheet(BuildContext context) =>
    showLumenSheet<void>(context, builder: (_) => const FormatSheet());

/// "Retrato · Padrão" e afins, para o chip de formato.
String formatLabel(
  GenerationSettings settings,
  List<int> sizes, [
  AppLocalizations? translations,
]) {
  final l10n = translations ?? portugueseCopy;
  if (settings.customSize) return '${settings.width} × ${settings.height}';
  final aspect = ImageAspect.parse(settings.aspect);
  final tier = ImageFormats.tierOf(settings.resolution, sizes);
  return '${aspect.localizedLabel(l10n)} · ${tier?.localizedLabel(l10n) ?? '${settings.resolution} px'}';
}

IconData aspectIcon(ImageAspect aspect) => switch (aspect) {
  ImageAspect.square => Icons.crop_square_rounded,
  ImageAspect.portrait => Icons.crop_portrait_rounded,
  ImageAspect.landscape => Icons.crop_landscape_rounded,
};

/// Formato por intenção: proporção e tamanho, cada tamanho com o tempo e a faixa de memória. Os
/// pixels exatos ficam em "Tamanho exato".
class FormatSheet extends StatefulWidget {
  const FormatSheet({super.key});

  @override
  State<FormatSheet> createState() => _FormatSheetState();
}

class _FormatSheetState extends State<FormatSheet> {
  late final TextEditingController _width;
  late final TextEditingController _height;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = StudioScope.of(context).settings;
    _widthInit(settings);
  }

  bool _seeded = false;

  void _widthInit(GenerationSettings settings) {
    if (_seeded) return;
    _seeded = true;
    _width = TextEditingController(text: '${settings.customWidth}');
    _height = TextEditingController(text: '${settings.customHeight}');
  }

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  void _applyCustom(GenerationController controller) {
    final width = ResolutionRules.parse(_width.text);
    final height = ResolutionRules.parse(_height.text);
    if (width == null || height == null) return;
    controller.update(
      controller.settings.copyWith(
        customSize: true,
        customWidth: width,
        customHeight: height,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = StudioScope.of(context);
    final catalog = CatalogScope.of(context);
    final settings = controller.settings;
    final card = catalog.selectedCard;
    final sizes = card == null || card.sizes.isEmpty
        ? const [256, 384, 512]
        : card.sizes;
    final aspect = ImageAspect.parse(settings.aspect);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    if (card != null && card.isJeveration) {
      // O decodificador do Jeveration pinta uma grade fixa de 128 códigos: não há proporção nem
      // tamanho para escolher, e o backbone só foi treinado com prompts em inglês.
      return SheetBody(
        title: context.l10n.format,
        subtitle: card.name,
        children: [NoticeBox(context.l10n.fixedFormatExplanation)],
      );
    }
    return SheetBody(
      title: context.l10n.format,
      subtitle: card == null ? null : context.l10n.sizesForModel(card.name),
      children: [
        SectionLabel(context.l10n.aspectRatio),
        const SizedBox(height: LumenSpace.x2),
        Row(
          children: [
            for (final option in ImageAspect.values) ...[
              Expanded(
                child: _AspectTile(
                  aspect: option,
                  selected: !settings.customSize && option == aspect,
                  onTap: () => controller.update(
                    settings.copyWith(aspect: option.name, customSize: false),
                  ),
                ),
              ),
              if (option != ImageAspect.values.last)
                const SizedBox(width: LumenSpace.x2),
            ],
          ],
        ),
        const SizedBox(height: LumenSpace.x5),
        SectionLabel(context.l10n.size),
        const SizedBox(height: LumenSpace.x2),
        for (final entry in ImageFormats.tiers(sizes).entries) ...[
          _TierRow(
            tier: entry.key,
            side: entry.value,
            aspect: aspect,
            selected:
                !settings.customSize && settings.resolution == entry.value,
            onTap: () => controller.update(
              settings.copyWith(resolution: entry.value, customSize: false),
            ),
          ),
          const SizedBox(height: LumenSpace.x2),
        ],
        const SizedBox(height: LumenSpace.x2),
        Material(
          color: settings.customSize
              ? scheme.secondaryContainer
              : scheme.surfaceContainer,
          borderRadius: LumenRadius.mdAll,
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            initiallyExpanded: settings.customSize,
            shape: const Border(),
            collapsedShape: const Border(),
            leading: const Icon(Icons.straighten_rounded),
            title: Text(context.l10n.exactSize, style: text.titleSmall),
            subtitle: Text(
              settings.customSize
                  ? '${settings.width} × ${settings.height} px'
                  : context.l10n.pixelDimensions,
              style: text.bodySmall,
            ),
            // O rótulo flutuante sobe meia altura acima do campo: sem folga, o bloco o corta.
            childrenPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _SizeField(
                      controller: _width,
                      label: context.l10n.width,
                      onChanged: () => _applyCustom(controller),
                    ),
                  ),
                  const SizedBox(width: LumenSpace.x2),
                  Expanded(
                    child: _SizeField(
                      controller: _height,
                      label: context.l10n.height,
                      onChanged: () => _applyCustom(controller),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: LumenSpace.x2),
              Text(
                context.l10n.sizeLimits(
                  ResolutionRules.step,
                  ResolutionRules.min,
                  ResolutionRules.max,
                  settings.width,
                  settings.height,
                ),
                style: text.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AspectTile extends StatelessWidget {
  const _AspectTile({
    required this.aspect,
    required this.selected,
    required this.onTap,
  });

  final ImageAspect aspect;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
            padding: const EdgeInsets.symmetric(vertical: LumenSpace.x3),
            child: Column(
              children: [
                Icon(aspectIcon(aspect), color: foreground, size: 26),
                const SizedBox(height: LumenSpace.x1),
                Text(
                  aspect.localizedLabel(context.l10n),
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(color: foreground),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TierRow extends StatelessWidget {
  const _TierRow({
    required this.tier,
    required this.side,
    required this.aspect,
    required this.selected,
    required this.onTap,
  });

  final SizeTier tier;
  final int side;
  final ImageAspect aspect;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final controller = StudioScope.of(context);
    final catalog = CatalogScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final (width, height) = ImageFormats.dimensions(side, aspect);
    final card = catalog.selectedCard;
    final recipe = catalog.selectedRecipe;
    final estimate = card == null || recipe == null
        ? null
        : catalog.perf.estimate(
            card: card,
            recipe: recipe,
            width: width,
            height: height,
            steps: catalog.selection == null
                ? recipe.steps
                : catalog.stepsFor(catalog.selection!),
          );
    final forecast = MemoryForecast.estimate(
      pack: controller.engineStatus,
      width: width,
      height: height,
    );
    final memory = switch (forecast.risk) {
      MemoryRisk.safe => null,
      MemoryRisk.tight => context.l10n.tightMemory,
      MemoryRisk.over => context.l10n.unlikelyToFit,
    };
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
                      Text(
                        tier.localizedLabel(context.l10n),
                        style: text.titleSmall?.copyWith(color: foreground),
                      ),
                      Text(
                        '$width × $height px',
                        style: text.bodySmall?.copyWith(
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      estimate?.short ?? '—',
                      style: text.labelLarge?.copyWith(
                        color: foreground,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                    if (memory != null)
                      Text(
                        memory,
                        style: text.bodySmall?.copyWith(
                          color: forecast.risk == MemoryRisk.over
                              ? LumenColors.coral
                              : LumenColors.amber,
                        ),
                      ),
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

class _SizeField extends StatelessWidget {
  const _SizeField({
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(4),
    ],
    onChanged: (_) => onChanged(),
    decoration: InputDecoration(labelText: label, suffixText: 'px'),
  );
}
