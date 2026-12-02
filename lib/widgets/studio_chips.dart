import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Uma opção de [LumenChipStrip].
class ChipOption<T> {
  const ChipOption({
    required this.value,
    required this.label,
    this.detail,
    this.count,
    this.icon,
    this.iconColor,
  });

  final T value;
  final String label;

  /// Segunda linha, para o dado que decide a escolha (tamanho do pacote, por exemplo).
  final String? detail;
  final int? count;
  final IconData? icon;
  final Color? iconColor;
}

/// Faixa horizontal de escolhas tonais, com alvo de 48 dp.
class LumenChipStrip<T> extends StatefulWidget {
  const LumenChipStrip({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.enabled = true,
    this.padding = const EdgeInsets.symmetric(horizontal: LumenSpace.gutter),
  });

  final List<ChipOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;

  /// Desligada, a faixa esmaece e não responde ao toque.
  final bool enabled;
  final EdgeInsetsGeometry padding;

  @override
  State<LumenChipStrip<T>> createState() => _LumenChipStripState<T>();
}

class _LumenChipStripState<T> extends State<LumenChipStrip<T>> {
  // Fora do PageStorage: lá a posição dividiria a chave com quem está acima (o "aberto" de um
  // ExpansionTile, a rolagem da tela) e a faixa leria um bool no lugar de um número.
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strip = _strip(context);
    if (widget.enabled) return strip;
    return Semantics(
      enabled: false,
      child: IgnorePointer(child: Opacity(opacity: 0.45, child: strip)),
    );
  }

  Widget _strip(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final options = widget.options;
    final tall = options.any((option) => option.detail != null);
    return SizedBox(
      height: tall ? 56 : LumenSpace.touch,
      child: ListView.separated(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: widget.padding,
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: LumenSpace.x2),
        itemBuilder: (context, index) {
          final option = options[index];
          final active = option.value == widget.selected;
          return Semantics(
            selected: active,
            button: true,
            child: Material(
              color: active
                  ? scheme.secondaryContainer
                  : scheme.surfaceContainer,
              borderRadius: LumenRadius.smAll,
              child: InkWell(
                onTap: () => widget.onSelect(option.value),
                borderRadius: LumenRadius.smAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: LumenSpace.x3,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (option.icon != null) ...[
                            Icon(
                              option.icon,
                              size: 16,
                              color:
                                  option.iconColor ??
                                  (active
                                      ? scheme.onSecondaryContainer
                                      : scheme.onSurfaceVariant),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            option.label,
                            style: text.labelLarge?.copyWith(
                              color: active
                                  ? scheme.onSecondaryContainer
                                  : scheme.onSurface,
                            ),
                          ),
                          if (option.count != null) ...[
                            const SizedBox(width: 6),
                            Text(
                              '${option.count}',
                              style: text.labelMedium?.copyWith(
                                color: active
                                    ? scheme.onSecondaryContainer
                                    : LumenColors.faint,
                                fontFeatures: tabularFigures,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (option.detail != null)
                        Text(
                          option.detail!,
                          style: text.bodySmall?.copyWith(
                            color: active
                                ? scheme.onSecondaryContainer.withValues(
                                    alpha: 0.8,
                                  )
                                : LumenColors.faint,
                          ),
                        ),
                    ],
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
