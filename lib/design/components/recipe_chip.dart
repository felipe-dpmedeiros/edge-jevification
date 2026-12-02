import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Chip de escolha que abre uma folha: modelo, formato, receita. Tonal, alvo de 48 dp, com a
/// seta de "abre opções". [warning] pinta de âmbar o que precisa de atenção (modelo não baixado).
class RecipeChip extends StatelessWidget {
  const RecipeChip({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.warning = false,
    this.semanticsLabel,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool warning;
  final String? semanticsLabel;

  /// Ocupa o espaço que sobra na linha (o chip do modelo).
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final foreground = warning ? LumenColors.amber : scheme.onSurface;
    final background = warning
        ? LumenColors.amber.withValues(alpha: 0.14)
        : scheme.surfaceContainerHigh;
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 18, color: foreground),
          const SizedBox(width: 6),
        ],
        Flexible(
          fit: expand ? FlexFit.tight : FlexFit.loose,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.labelLarge?.copyWith(color: foreground),
          ),
        ),
        const SizedBox(width: 2),
        Icon(
          Icons.expand_more_rounded,
          size: 18,
          color: foreground.withValues(alpha: 0.8),
        ),
      ],
    );
    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: semanticsLabel != null,
      child: Material(
        color: background,
        borderRadius: LumenRadius.smAll,
        child: InkWell(
          onTap: onTap,
          borderRadius: LumenRadius.smAll,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: LumenSpace.touch),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: LumenSpace.x3),
              child: Center(widthFactor: 1, child: content),
            ),
          ),
        ),
      ),
    );
  }
}
