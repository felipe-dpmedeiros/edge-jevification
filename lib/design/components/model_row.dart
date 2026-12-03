import '../../l10n/domain_copy.dart';
import '../../l10n/localization.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/catalog/capabilities.dart';
import '../../core/catalog/model_card.dart';
import '../../core/formatting.dart' show formatBytes;
import '../../theme/app_theme.dart';

/// Ícone de cada capacidade que muda a escolha de modelo, com rótulo acessível.
IconData capabilityIcon(Capability capability) => switch (capability) {
  Capability.referenceEdit => Icons.add_photo_alternate_outlined,
  Capability.img2img => Icons.photo_outlined,
  Capability.multiReference => Icons.collections_outlined,
  Capability.legibleText => Icons.text_fields_rounded,
  Capability.transparency => Icons.opacity_rounded,
  Capability.objectRemove => Icons.auto_fix_high_rounded,
  Capability.detailControl => Icons.grain_rounded,
  _ => Icons.check_rounded,
};

IconData roleIcon(CardRole role) => switch (role) {
  CardRole.fast => Icons.bolt_rounded,
  CardRole.balanced => Icons.balance_rounded,
  CardRole.quality => Icons.diamond_outlined,
};

/// Os ícones de capacidade de um cartão. A capacidade que depende de um complemento ainda não
/// baixado mostra o tamanho dele ("+1,16 GB").
class CapabilityIcons extends StatelessWidget {
  const CapabilityIcons({
    super.key,
    required this.card,
    this.selection,
    this.color,
  });

  final ModelCard card;
  final ModelSelection? selection;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final tint = color ?? scheme.onSurfaceVariant;
    final reachable = Capabilities.reachable(card);
    final items = <Widget>[];
    for (final capability in Capabilities.highlighted) {
      if (!reachable.contains(capability)) continue;
      final intrinsic = card.capabilities.contains(capability);
      final addOn = intrinsic
          ? null
          : card.addOns
                .where((addOn) => addOn.unlocks.contains(capability))
                .firstOrNull;
      // Com a escolha conhecida, o tamanho só aparece se o complemento ainda falta, e é só o dele:
      // com nada baixado, a base falta nas duas variantes e não entra na conta.
      final current = selection;
      final missing = addOn == null
          ? 0
          : current == null
          ? addOn.bytes
          : math.max(
              0,
              (card
                          .variantFor(current.withAddOn(addOn.id, true))
                          ?.missingBytes ??
                      addOn.bytes) -
                  (card
                          .variantFor(current.withAddOn(addOn.id, false))
                          ?.missingBytes ??
                      0),
            );
      final label = capability.localizedLabel(context.l10n);
      items.add(
        Tooltip(
          message: missing > 0 ? '$label (+${formatBytes(missing)})' : label,
          child: Semantics(
            label: missing > 0
                ? context.l10n.downloadCapabilityHint(
                    label,
                    formatBytes(missing),
                  )
                : label,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(capabilityIcon(capability), size: 18, color: tint),
                if (missing > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 2),
                    child: Text(
                      '+${formatBytes(missing)}',
                      style: text.labelMedium?.copyWith(
                        color: LumenColors.amber,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 10, runSpacing: 4, children: items);
  }
}

/// Uma linha de modelo, a mesma no seletor de Criar, no editor e na aba Modelos.
class ModelRow extends StatelessWidget {
  const ModelRow({
    super.key,
    required this.card,
    required this.subtitle,
    this.selection,
    this.selected = false,
    this.starred = false,
    this.onTap,
    this.onStar,
    this.trailing,
    this.footer,
  });

  final ModelCard card;
  final String subtitle;
  final ModelSelection? selection;
  final bool selected;

  /// A estrela "Padrão". Com [onStar], vira botão.
  final bool starred;
  final VoidCallback? onTap;
  final VoidCallback? onStar;

  /// Ação à direita (Baixar, progresso). Sem ela, a estrela.
  final Widget? trailing;

  /// Conteúdo extra embaixo, dentro do mesmo bloco (as receitas da linha escolhida).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final foreground = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    return Material(
      color: selected ? scheme.secondaryContainer : scheme.surfaceContainer,
      borderRadius: LumenRadius.mdAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            LumenSpace.x4,
            LumenSpace.x3,
            LumenSpace.x2,
            LumenSpace.x3,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(roleIcon(card.role), size: 22, color: foreground),
                  const SizedBox(width: LumenSpace.x3),
                  Expanded(
                    child: Semantics(
                      selected: selected,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            card.name,
                            style: text.titleSmall?.copyWith(color: foreground),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            subtitle,
                            style: text.bodySmall?.copyWith(
                              color: selected
                                  ? scheme.onSecondaryContainer.withValues(
                                      alpha: 0.85,
                                    )
                                  : null,
                              fontFeatures: tabularFigures,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          CapabilityIcons(
                            card: card,
                            selection: selection,
                            color: selected
                                ? scheme.onSecondaryContainer
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                  trailing ??
                      (onStar == null && !starred
                          ? const SizedBox(width: LumenSpace.x2)
                          : IconButton(
                              tooltip: starred
                                  ? 'Padrão'
                                  : context.l10n.markAsDefault,
                              onPressed: onStar,
                              icon: Icon(
                                starred
                                    ? Icons.star_rounded
                                    : Icons.star_outline_rounded,
                                color: starred
                                    ? LumenColors.amber
                                    : scheme.onSurfaceVariant,
                              ),
                            )),
                ],
              ),
              if (footer != null) ...[
                const SizedBox(height: LumenSpace.x2),
                footer!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
