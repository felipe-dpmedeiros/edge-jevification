import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'pressable_scale.dart';
import 'scroll_edge_fade.dart';
import 'app_design.dart';
import 'glass.dart';

/// Floating chrome: Liquid Glass on Apple, a tonal Material surface on
/// Android. [GlassTone.media] keeps it dark over photos and the camera.
class ChromeSurface extends StatelessWidget {
  const ChromeSurface({
    super.key,
    required this.child,
    this.tone = GlassTone.regular,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.circle = false,
    this.padding,
    this.shadow = true,
  });

  final Widget child;
  final GlassTone tone;
  final BorderRadius borderRadius;
  final bool circle;
  final EdgeInsetsGeometry? padding;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (design.isGlass) {
      return GlassSurface(
        tone: tone,
        borderRadius: borderRadius,
        circle: circle,
        padding: padding,
        shadow: shadow,
        child: child,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final color = switch (tone) {
      GlassTone.regular => scheme.surfaceContainerHigh,
      // Dark grey rather than black, so controls still read on a black
      // canvas (editor, crop) as well as over the camera feed.
      GlassTone.media => const Color(0xCC2C2C2F),
      GlassTone.accent => scheme.primary,
    };
    return Material(
      color: color,
      elevation: tone == GlassTone.regular && shadow ? 3 : 0,
      shadowColor: scheme.shadow.withValues(alpha: 0.4),
      surfaceTintColor: Colors.transparent,
      shape: circle
          ? const CircleBorder()
          : RoundedRectangleBorder(borderRadius: borderRadius),
      clipBehavior: Clip.antiAlias,
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
  }
}

/// Foreground color that reads on a [ChromeSurface] of the given tone.
Color chromeForeground(BuildContext context, GlassTone tone) {
  final design = AppDesign.of(context);
  final scheme = Theme.of(context).colorScheme;
  switch (tone) {
    case GlassTone.media:
      return Colors.white;
    case GlassTone.accent:
      return design.isGlass ? design.onAccent : scheme.onPrimary;
    case GlassTone.regular:
      return design.isGlass ? design.label : scheme.onSurface;
  }
}

/// Destructive color that reads on a [ChromeSurface] of the given tone.
///
/// Media chrome stays dark whatever the theme, so it takes a light red: the
/// light Material theme's error color is too dark to read on it.
Color chromeDestructive(BuildContext context, GlassTone tone) {
  final design = AppDesign.of(context);
  if (tone != GlassTone.media || design.isDark) return design.destructive;
  return design.isGlass ? const Color(0xFFFF453A) : const Color(0xFFFFB4AB);
}

/// Round icon button for floating chrome (back, close, flash...).
class ChromeIconButton extends StatelessWidget {
  const ChromeIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.tone = GlassTone.regular,
    this.selected = false,
    this.size = 44,
    this.iconSize,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final GlassTone tone;
  final bool selected;
  final double size;
  final double? iconSize;

  /// Overrides the icon color (e.g. destructive actions).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final effectiveTone = selected ? GlassTone.accent : tone;
    final enabled = onPressed != null;
    final foreground = (color ?? chromeForeground(context, effectiveTone))
        .withValues(alpha: enabled ? 1 : 0.38);
    final glyph = AnimatedSwitcher(
      duration: AppMotion.fast,
      child: Icon(
        icon,
        key: ValueKey(icon),
        size: iconSize ?? (design.isGlass ? 21 : 22),
        color: foreground,
      ),
    );

    Widget button;
    if (design.isGlass) {
      button = PressableScale(
        enabled: enabled,
        pressedScale: 0.88,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled
              ? () {
                  HapticFeedback.selectionClick();
                  onPressed!();
                }
              : null,
          child: SizedBox.square(
            dimension: size,
            child: GlassSurface(
              tone: effectiveTone,
              circle: true,
              child: Center(child: glyph),
            ),
          ),
        ),
      );
    } else {
      button = SizedBox.square(
        dimension: size,
        child: ChromeSurface(
          tone: effectiveTone,
          circle: true,
          shadow: false,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: Center(child: glyph),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: tooltip,
      child: tooltip == null
          ? button
          : Tooltip(
              message: tooltip!,
              excludeFromSemantics: true,
              child: button,
            ),
    );
  }
}

/// Capsule text button for chrome (Done, Skip, a mode label...).
class ChromeTextButton extends StatelessWidget {
  const ChromeTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.prominent = false,
    this.tone = GlassTone.regular,
    this.height = 44,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// Fills the button with the accent color.
  final bool prominent;
  final GlassTone tone;
  final double height;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final effectiveTone = prominent ? GlassTone.accent : tone;
    final enabled = onPressed != null;
    final foreground = chromeForeground(
      context,
      effectiveTone,
    ).withValues(alpha: enabled ? 1 : 0.4);
    final content = Padding(
      padding: EdgeInsets.symmetric(horizontal: icon == null ? 18 : 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: foreground),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: foreground,
                fontSize: 15,
                fontWeight: prominent ? FontWeight.w700 : FontWeight.w600,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      ),
    );

    if (design.isGlass) {
      return PressableScale(
        enabled: enabled,
        pressedScale: 0.94,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled
              ? () {
                  HapticFeedback.selectionClick();
                  onPressed!();
                }
              : null,
          child: SizedBox(
            height: height,
            child: GlassSurface(
              tone: effectiveTone,
              child: Center(widthFactor: 1, child: content),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: height,
      child: ChromeSurface(
        tone: effectiveTone,
        shadow: false,
        child: InkWell(
          onTap: onPressed,
          child: Center(widthFactor: 1, child: content),
        ),
      ),
    );
  }
}

/// One action of an [AppToolbar].
class ToolbarAction {
  const ToolbarAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;
  final bool destructive;
}

/// Floating bottom toolbar: a glass capsule on Apple, a Material 3 floating
/// toolbar on Android. Scrolls horizontally when the actions do not fit.
class AppToolbar extends StatelessWidget {
  const AppToolbar({
    super.key,
    required this.actions,
    this.tone = GlassTone.regular,
    this.showLabels = true,
    this.itemWidth = 70,
  });

  final List<ToolbarAction> actions;
  final GlassTone tone;
  final bool showLabels;
  final double itemWidth;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final radius = BorderRadius.circular(showLabels ? 30 : 999);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth - 12;
        // Items shrink down to a compact width before the row scrolls.
        const compactWidth = 58.0;
        final fits = available >= actions.length * compactWidth;
        // When the row overflows, leave half an item at the edge so it
        // reads as scrollable.
        final width = fits
            ? (available / actions.length).clamp(compactWidth, itemWidth)
            : available / ((available / itemWidth).floor() + 0.5);
        final row = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions)
              SizedBox(
                width: width,
                child: _ToolbarItem(
                  action: action,
                  tone: tone,
                  showLabel: showLabels,
                ),
              ),
          ],
        );
        return ChromeSurface(
          tone: tone,
          borderRadius: radius,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: fits
              ? row
              : ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: available),
                  child: ScrollEdgeFade(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: design.isGlass
                          ? const BouncingScrollPhysics()
                          : const ClampingScrollPhysics(),
                      child: row,
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _ToolbarItem extends StatelessWidget {
  const _ToolbarItem({
    required this.action,
    required this.tone,
    required this.showLabel,
  });

  final ToolbarAction action;
  final GlassTone tone;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final scheme = Theme.of(context).colorScheme;
    final enabled = action.onPressed != null;
    final base = action.destructive
        ? chromeDestructive(context, tone)
        : chromeForeground(context, tone);
    final selectedColor = design.isGlass
        ? design.accent
        : scheme.onSecondaryContainer;
    final color = !enabled
        ? base.withValues(alpha: 0.32)
        : action.selected
        ? selectedColor
        : base.withValues(alpha: design.isGlass ? 0.92 : 0.86);
    final highlight = action.selected
        ? (design.isGlass
              ? design.accent.withValues(
                  alpha: tone == GlassTone.media ? 0.26 : 0.16,
                )
              : scheme.secondaryContainer)
        : Colors.transparent;

    final content = AnimatedContainer(
      duration: AppMotion.fast,
      curve: AppMotion.enter,
      padding: EdgeInsets.symmetric(vertical: showLabel ? 6 : 10),
      decoration: BoxDecoration(
        color: highlight,
        borderRadius: BorderRadius.circular(design.isGlass ? 22 : 16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(action.icon, size: design.isGlass ? 21 : 22, color: color),
          if (showLabel) ...[
            const SizedBox(height: 3),
            Text(
              action.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: color,
                fontSize: 10.5,
                height: 1.15,
                fontWeight: action.selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );

    final tappable = design.isGlass
        ? PressableScale(
            enabled: enabled,
            pressedScale: 0.9,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled
                  ? () {
                      HapticFeedback.selectionClick();
                      action.onPressed!();
                    }
                  : null,
              child: content,
            ),
          )
        : Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: action.onPressed,
              child: content,
            ),
          );

    // The node replaces the item's own semantics, so it carries the tap:
    // screen readers activate it through this action.
    return Semantics(
      button: true,
      enabled: enabled,
      selected: action.selected,
      label: action.label,
      onTap: action.onPressed,
      excludeSemantics: true,
      child: Tooltip(
        message: action.label,
        excludeFromSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: tappable,
        ),
      ),
    );
  }
}

/// Primary call to action inside content (empty states, sheets).
class AppPrimaryButton extends StatelessWidget {
  const AppPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.busy = false,
    this.expand = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final spinner = SizedBox.square(
      dimension: 18,
      child: AppProgressIndicator(color: design.onAccent, size: 18),
    );
    final leading = busy
        ? spinner
        : (icon == null ? null : Icon(icon, size: 20));
    if (design.isGlass) {
      final button = CupertinoButton.filled(
        onPressed: busy ? null : onPressed,
        borderRadius: BorderRadius.circular(999),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              IconTheme.merge(
                data: IconThemeData(color: design.onAccent),
                child: leading,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                color: design.onAccent,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
      return expand ? SizedBox(width: double.infinity, child: button) : button;
    }
    final button = leading == null
        ? FilledButton(onPressed: busy ? null : onPressed, child: Text(label))
        : FilledButton.icon(
            onPressed: busy ? null : onPressed,
            icon: leading,
            label: Text(label),
          );
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// Secondary action inside content.
class AppSecondaryButton extends StatelessWidget {
  const AppSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final leading = busy
        ? const AppProgressIndicator(size: 18)
        : (icon == null ? null : Icon(icon, size: 20));
    if (design.isGlass) {
      return CupertinoButton.tinted(
        onPressed: busy ? null : onPressed,
        borderRadius: BorderRadius.circular(999),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              IconTheme.merge(
                data: IconThemeData(color: design.accent),
                child: leading,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                color: design.accent,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }
    return leading == null
        ? FilledButton.tonal(
            onPressed: busy ? null : onPressed,
            child: Text(label),
          )
        : FilledButton.tonalIcon(
            onPressed: busy ? null : onPressed,
            icon: leading,
            label: Text(label),
          );
  }
}

/// Activity indicator: the Cupertino spinner on Apple, Material's ring
/// elsewhere.
class AppProgressIndicator extends StatelessWidget {
  const AppProgressIndicator({super.key, this.size, this.color, this.value});

  final double? size;
  final Color? color;

  /// Determinate progress; only Material draws it as a ring.
  final double? value;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (design.isGlass && value == null) {
      return CupertinoActivityIndicator(color: color, radius: (size ?? 20) / 2);
    }
    final indicator = CircularProgressIndicator(
      value: value,
      color: color ?? design.accent,
      strokeWidth: size != null && size! < 24 ? 2.4 : 4,
      strokeCap: StrokeCap.round,
    );
    return size == null
        ? indicator
        : SizedBox.square(dimension: size, child: indicator);
  }
}

/// On/off control: CupertinoSwitch on Apple, Material 3 switch elsewhere.
class AppSwitch extends StatelessWidget {
  const AppSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (design.isGlass) {
      return CupertinoSwitch(
        value: value,
        onChanged: onChanged,
        activeTrackColor: design.accent,
      );
    }
    return Switch(
      value: value,
      onChanged: onChanged,
      thumbIcon: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? const Icon(Icons.check_rounded)
            : null,
      ),
    );
  }
}

/// Choice between a few values.
class AppSegmentedControl<T extends Object> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  final Map<T, String> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (design.isGlass) {
      return CupertinoSlidingSegmentedControl<T>(
        groupValue: selected,
        onValueChanged: (value) {
          if (value != null) onChanged(value);
        },
        children: {
          for (final entry in segments.entries)
            entry.key: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Text(
                entry.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        },
      );
    }
    return SegmentedButton<T>(
      showSelectedIcon: false,
      segments: [
        for (final entry in segments.entries)
          ButtonSegment<T>(
            value: entry.key,
            label: Text(
              entry.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      selected: {selected},
      onSelectionChanged: (values) => onChanged(values.first),
    );
  }
}
