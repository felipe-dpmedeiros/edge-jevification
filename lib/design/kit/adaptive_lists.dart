import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'adaptive_controls.dart';
import 'app_design.dart';
import 'app_icons.dart';

/// A titled group of rows.
///
/// Liquid Glass draws an inset grouped section with hairline separators.
/// Material 3 draws the Android 16 settings layout: rows as separate tonal
/// tiles with large outer and small inner corners.
class AppListSection extends StatelessWidget {
  const AppListSection({
    super.key,
    this.header,
    this.footer,
    required this.children,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 22),
  });

  final String? header;
  final String? footer;
  final List<Widget> children;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final theme = Theme.of(context);
    final rows = <Widget>[];
    if (design.isGlass) {
      for (var i = 0; i < children.length; i++) {
        if (i > 0) {
          rows.add(
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 58),
              child: Container(height: 0.5, color: design.separator),
            ),
          );
        }
        rows.add(children[i]);
      }
    } else {
      const outer = Radius.circular(24);
      const inner = Radius.circular(6);
      for (var i = 0; i < children.length; i++) {
        if (i > 0) rows.add(const SizedBox(height: 2));
        final first = i == 0;
        final last = i == children.length - 1;
        // A Material rather than a colored box: ink is painted on the nearest
        // Material beneath its children, so an opaque box over the row would
        // hide the ripple.
        rows.add(
          Material(
            color: design.groupedSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: first ? outer : inner,
                bottom: last ? outer : inner,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: children[i],
          ),
        );
      }
    }

    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (header != null)
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: design.isGlass ? 16 : 12,
                bottom: design.isGlass ? 7 : 10,
              ),
              child: Text(
                header!,
                style: design.isGlass
                    ? TextStyle(
                        color: design.secondaryLabel,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.1,
                      )
                    : theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
              ),
            ),
          if (design.isGlass)
            ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: ColoredBox(
                color: design.groupedSurface,
                child: Column(mainAxisSize: MainAxisSize.min, children: rows),
              ),
            )
          else
            Column(mainAxisSize: MainAxisSize.min, children: rows),
          if (footer != null)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
              child: Text(
                footer!,
                style: TextStyle(
                  color: design.secondaryLabel,
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One row of an [AppListSection].
class AppListTile extends StatelessWidget {
  const AppListTile({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.value,
    this.trailing,
    this.onTap,
    this.showChevron,
    this.destructive = false,
    this.selected = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;

  /// Fill of the Liquid Glass icon badge; defaults to the accent.
  final Color? iconColor;

  /// Current value shown at the trailing edge (e.g. "Dark").
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Defaults to true for tappable rows without a [trailing] widget.
  final bool? showChevron;
  final bool destructive;

  /// Marks the row as the chosen option of a picker.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final theme = Theme.of(context);
    final icons = AppIcons.of(context);
    final chevron = showChevron ?? (onTap != null && trailing == null);
    final titleColor = destructive ? design.destructive : design.label;

    if (design.isGlass) {
      final badgeColor = destructive
          ? design.destructive
          : (iconColor ?? design.accent);
      return _GlassPressable(
        onTap: onTap,
        selected: selected,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 9, 14, 9),
            child: Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 18, color: Colors.white),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: titleColor,
                          fontSize: 16.5,
                          letterSpacing: -0.3,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            color: design.secondaryLabel,
                            fontSize: 13,
                            height: 1.3,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (value != null) ...[
                  const SizedBox(width: 8),
                  // The title keeps priority; long values ellipsize.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.32,
                    ),
                    child: Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: design.secondaryLabel,
                        fontSize: 16,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                ],
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                if (selected) ...[
                  const SizedBox(width: 8),
                  Icon(icons.check, size: 20, color: design.accent),
                ],
                if (chevron && !selected) ...[
                  const SizedBox(width: 6),
                  Icon(
                    icons.chevron,
                    size: 16,
                    color: design.secondaryLabel.withValues(alpha: 0.6),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return ListTile(
      onTap: onTap,
      // Tells screen readers about the check; the colors below are explicit,
      // so the tile looks the same.
      selected: selected,
      minTileHeight: 64,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
      leading: icon == null
          ? null
          : Icon(
              icon,
              color: destructive
                  ? design.destructive
                  : (selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant),
            ),
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(color: titleColor),
      ),
      subtitle: subtitle == null && value == null
          ? null
          : Text(
              subtitle ?? value!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      trailing:
          trailing ??
          (selected
              ? Icon(
                  Icons.check_circle_rounded,
                  color: theme.colorScheme.primary,
                )
              : null),
    );
  }
}

/// Row with an [AppSwitch].
class AppSwitchTile extends StatelessWidget {
  const AppSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.icon,
    this.iconColor,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return AppListTile(
      title: title,
      subtitle: subtitle,
      icon: icon,
      iconColor: iconColor,
      onTap: () => onChanged(!value),
      showChevron: false,
      trailing: AppSwitch(value: value, onChanged: onChanged),
    );
  }
}

/// Row highlight that matches Cupertino lists: a quick tint on touch, no
/// ripple.
class _GlassPressable extends StatefulWidget {
  const _GlassPressable({
    required this.child,
    this.onTap,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;

  @override
  State<_GlassPressable> createState() => _GlassPressableState();
}

class _GlassPressableState extends State<_GlassPressable> {
  bool _pressed = false;

  void _set(bool value) {
    if (widget.onTap == null || value == _pressed) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    return Semantics(
      button: widget.onTap != null,
      selected: widget.selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapUp: (_) => _set(false),
        onTapCancel: () => _set(false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _pressed ? 0 : 220),
          color: _pressed
              ? design.label.withValues(alpha: design.isDark ? 0.12 : 0.08)
              : Colors.transparent,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Section title used above content that is not a list (e.g. a grid).
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    return Text(
      title,
      style: design.isGlass
          ? TextStyle(
              color: design.secondaryLabel,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            )
          : Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
    );
  }
}

/// Keeps Cupertino widgets (switches, spinners) in step with the app's
/// accent and brightness.
CupertinoThemeData cupertinoThemeFor(AppDesign design) {
  return CupertinoThemeData(
    brightness: design.brightness,
    primaryColor: design.accent,
    primaryContrastingColor: design.onAccent,
    scaffoldBackgroundColor: design.canvas,
    barBackgroundColor: design.glassTint,
  );
}
