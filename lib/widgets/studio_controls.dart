import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'studio_surfaces.dart';

/// Linha que leva a outra tela, num bloco tonal.
class EntryRow extends StatelessWidget {
  const EntryRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.accent = LumenColors.acid,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color accent;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LumenCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: LumenSpace.x4,
        vertical: LumenSpace.x3,
      ),
      child: Row(
        children: [
          Icon(icon, size: 24, color: accent),
          const SizedBox(width: LumenSpace.x4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                Text(
                  subtitle,
                  style: text.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: LumenSpace.x2),
          trailing ??
              const Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: LumenColors.muted,
              ),
        ],
      ),
    );
  }
}

/// Liga/desliga com título e o efeito embaixo. A linha inteira é o alvo de toque.
class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.accent = LumenColors.acid,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final enabled = onChanged != null;
    return MergeSemantics(
      child: InkWell(
        onTap: enabled ? () => onChanged!(!value) : null,
        borderRadius: LumenRadius.smAll,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: LumenSpace.x2),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 22,
                  color: enabled ? accent : LumenColors.faint,
                ),
                const SizedBox(width: LumenSpace.x4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: text.titleSmall?.copyWith(
                          color: enabled
                              ? LumenColors.paper
                              : LumenColors.faint,
                        ),
                      ),
                      Text(subtitle, style: text.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: LumenSpace.x2),
                Switch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Uma opção de [LumenSegmented].
class SegmentOption<T> {
  const SegmentOption({required this.value, required this.label, this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// Alternador de larguras iguais para dois a quatro modos excludentes. Seleção tonal (o ácido a
/// 16%), alvo de 48 dp.
class LumenSegmented<T> extends StatelessWidget {
  const LumenSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.enabled = true,
  });

  final List<SegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final strip = Container(
      height: LumenSpace.touch,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: LumenRadius.pillAll,
      ),
      child: Row(
        children: [
          for (final option in options)
            Expanded(
              child: Semantics(
                selected: option.value == selected,
                button: true,
                enabled: enabled,
                child: Material(
                  color: option.value == selected
                      ? scheme.secondaryContainer
                      : Colors.transparent,
                  borderRadius: LumenRadius.pillAll,
                  child: InkWell(
                    onTap: enabled ? () => onSelect(option.value) : null,
                    borderRadius: LumenRadius.pillAll,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (option.icon != null) ...[
                          Icon(
                            option.icon,
                            size: 18,
                            color: option.value == selected
                                ? scheme.onSecondaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            option.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelLarge?.copyWith(
                              color: option.value == selected
                                  ? scheme.onSecondaryContainer
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return enabled ? strip : Opacity(opacity: 0.5, child: strip);
  }
}

/// Slider com rótulo e valor na mesma linha.
class SliderField extends StatelessWidget {
  const SliderField({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.help,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double>? onChanged;
  final String? help;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: text.titleSmall)),
            Text(
              valueLabel,
              style: text.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontFeatures: tabularFigures,
              ),
            ),
          ],
        ),
        SizedBox(
          height: LumenSpace.touch,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        if (help != null) Text(help!, style: text.bodySmall),
      ],
    );
  }
}
