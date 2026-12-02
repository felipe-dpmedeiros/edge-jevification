import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adaptive_controls.dart';
import 'app_design.dart';
import 'app_icons.dart';
import 'glass.dart';

/// An icon action of a top bar.
class AppBarAction {
  const AppBarAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool destructive;
}

enum AppBarLeading { none, back, close }

/// Navigation bar for pushed screens.
///
/// Liquid Glass: a transparent bar whose controls are glass buttons, with a
/// soft blur where content scrolls underneath (use it with
/// `extendBodyBehindAppBar`). Material 3: a standard small top app bar.
///
/// [tone] `media` keeps the bar dark for photo viewers and the editor.
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTopBar({
    super.key,
    this.title,
    this.titleWidget,
    this.leading = AppBarLeading.back,
    this.onLeading,
    this.actions = const [],
    this.trailing,
    this.tone = GlassTone.regular,
    this.centerTitle,
  });

  final String? title;
  final Widget? titleWidget;
  final AppBarLeading leading;

  /// Defaults to [Navigator.maybePop].
  final VoidCallback? onLeading;
  final List<AppBarAction> actions;

  /// Extra widget after [actions], e.g. a prominent "Done" button.
  final Widget? trailing;
  final GlassTone tone;
  final bool? centerTitle;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 4);

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final icons = AppIcons.of(context);
    final media = tone == GlassTone.media;
    final overlay = media || design.isDark
        ? SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
          )
        : SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
          );
    void leadingTap() =>
        onLeading != null ? onLeading!() : Navigator.maybePop(context);
    final leadingIcon = switch (leading) {
      AppBarLeading.back => icons.back,
      AppBarLeading.close => icons.close,
      AppBarLeading.none => null,
    };
    final localizations = MaterialLocalizations.of(context);
    final leadingTooltip = leading == AppBarLeading.close
        ? localizations.closeButtonTooltip
        : localizations.backButtonTooltip;

    if (design.isGlass) {
      final foreground = media ? Colors.white : design.label;
      return AppBar(
        systemOverlayStyle: overlay,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: kToolbarHeight + 4,
        automaticallyImplyLeading: false,
        centerTitle: centerTitle ?? true,
        flexibleSpace: media ? null : const _ScrollEdgeBlur(),
        leadingWidth: leadingIcon == null ? 0 : 64,
        leading: leadingIcon == null
            ? null
            : Center(
                child: ChromeIconButton(
                  icon: leadingIcon,
                  tooltip: leadingTooltip,
                  tone: tone,
                  onPressed: leadingTap,
                ),
              ),
        title:
            titleWidget ??
            (title == null
                ? null
                : Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.4,
                    ),
                  )),
        actions: [
          if (actions.isNotEmpty)
            Center(
              child: ChromeActionGroup(actions: actions, tone: tone),
            ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Center(child: trailing!),
          ],
          const SizedBox(width: 12),
        ],
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final background = media ? Colors.black : null;
    final foreground = media ? Colors.white : scheme.onSurface;
    return AppBar(
      systemOverlayStyle: overlay,
      backgroundColor: background,
      foregroundColor: foreground,
      surfaceTintColor: media ? Colors.transparent : null,
      scrolledUnderElevation: media ? 0 : null,
      automaticallyImplyLeading: false,
      centerTitle: centerTitle ?? false,
      leading: leadingIcon == null
          ? null
          : IconButton(
              icon: Icon(leadingIcon),
              tooltip: leadingTooltip,
              onPressed: leadingTap,
            ),
      title:
          titleWidget ??
          (title == null
              ? null
              : Text(title!, maxLines: 1, overflow: TextOverflow.ellipsis)),
      actions: [
        for (final action in actions)
          IconButton(
            icon: Icon(action.icon),
            tooltip: action.tooltip,
            color: action.destructive ? chromeDestructive(context, tone) : null,
            onPressed: action.onPressed,
          ),
        if (trailing != null) ...[
          const SizedBox(width: 4),
          Center(
            child: media ? _onMediaButtons(context, trailing!) : trailing!,
          ),
        ],
        const SizedBox(width: 8),
      ],
    );
  }

  /// The light theme's disabled fill vanishes on the black media canvas.
  static Widget _onMediaButtons(BuildContext context, Widget child) {
    final theme = Theme.of(context);
    final style = mediaFilledButtonStyle.merge(theme.filledButtonTheme.style);
    return FilledButtonTheme(
      data: FilledButtonThemeData(style: style),
      child: child,
    );
  }
}

/// Disabled colors that stay visible on a black canvas (editor, crop).
final ButtonStyle mediaFilledButtonStyle = FilledButton.styleFrom(
  disabledBackgroundColor: Colors.white.withValues(alpha: 0.14),
  disabledForegroundColor: Colors.white.withValues(alpha: 0.42),
);

/// Several bar actions grouped in one glass capsule, as Liquid Glass groups
/// trailing toolbar buttons.
class ChromeActionGroup extends StatelessWidget {
  const ChromeActionGroup({
    super.key,
    required this.actions,
    this.tone = GlassTone.regular,
  });

  final List<AppBarAction> actions;
  final GlassTone tone;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (actions.length == 1 || !design.isGlass) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            ChromeIconButton(
              icon: actions[i].icon,
              tooltip: actions[i].tooltip,
              tone: tone,
              color: actions[i].destructive
                  ? chromeDestructive(context, tone)
                  : null,
              onPressed: actions[i].onPressed,
            ),
          ],
        ],
      );
    }
    final foreground = chromeForeground(context, tone);
    return SizedBox(
      height: 44,
      child: GlassSurface(
        tone: tone,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions)
              _GroupedGlyph(
                action: action,
                color: action.destructive
                    ? chromeDestructive(context, tone)
                    : foreground,
              ),
          ],
        ),
      ),
    );
  }
}

class _GroupedGlyph extends StatelessWidget {
  const _GroupedGlyph({required this.action, required this.color});

  final AppBarAction action;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final enabled = action.onPressed != null;
    return Tooltip(
      message: action.tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: action.tooltip,
        onTap: action.onPressed,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled
              ? () {
                  HapticFeedback.selectionClick();
                  action.onPressed!();
                }
              : null,
          child: SizedBox(
            width: 40,
            height: 44,
            child: Icon(
              action.icon,
              size: 20,
              color: color.withValues(alpha: enabled ? 1 : 0.35),
            ),
          ),
        ),
      ),
    );
  }
}

/// Edge behind a transparent glass bar, so content that scrolls under it
/// stays legible beneath the controls: a blur fading into the canvas, as on
/// iOS, or a near-opaque canvas where the theme turns blur off (performance
/// mode, and platforms where blur is expensive; see AppTheme).
class _ScrollEdgeBlur extends StatelessWidget {
  const _ScrollEdgeBlur();

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final canvas = design.canvas;
    if (!design.blurEnabled) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              canvas.withValues(alpha: 0.98),
              canvas.withValues(alpha: 0.94),
            ],
          ),
        ),
      );
    }
    // Shares the app-wide backdrop read with the glass controls on top.
    return ClipRect(
      child: BackdropFilter.grouped(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                canvas.withValues(alpha: 0.78),
                canvas.withValues(alpha: 0.42),
                canvas.withValues(alpha: 0),
              ],
              stops: const [0, 0.72, 1],
            ),
          ),
        ),
      ),
    );
  }
}

/// Collapsing header of a root screen: an iOS large title over glass on
/// Apple, a Material 3 large top app bar elsewhere.
class AppLargeTitleBar extends StatelessWidget {
  const AppLargeTitleBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.leading = AppBarLeading.none,
    this.onLeading,
    this.leadingWidget,
    this.bottom,
    this.bottomHeight = 0,
  });

  final String title;
  final List<AppBarAction> actions;
  final AppBarLeading leading;

  /// Defaults to [Navigator.maybePop].
  final VoidCallback? onLeading;

  /// Replaces the leading button entirely.
  final Widget? leadingWidget;

  /// Pinned widget below the title, e.g. a search field.
  final Widget? bottom;
  final double bottomHeight;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final scheme = Theme.of(context).colorScheme;
    final overlay = design.isDark
        ? SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
          )
        : SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
          );
    final preferredBottom = bottom == null
        ? null
        : PreferredSize(
            preferredSize: Size.fromHeight(bottomHeight),
            child: bottom!,
          );
    final icons = AppIcons.of(context);
    final localizations = MaterialLocalizations.of(context);
    final leadingIcon = switch (leading) {
      AppBarLeading.back => icons.back,
      AppBarLeading.close => icons.close,
      AppBarLeading.none => null,
    };
    final leadingTooltip = leading == AppBarLeading.close
        ? localizations.closeButtonTooltip
        : localizations.backButtonTooltip;
    void leadingTap() =>
        onLeading != null ? onLeading!() : Navigator.maybePop(context);
    final Widget? leadingButton =
        leadingWidget ??
        (leadingIcon == null
            ? null
            : design.isGlass
            ? ChromeIconButton(
                icon: leadingIcon,
                tooltip: leadingTooltip,
                onPressed: leadingTap,
              )
            : IconButton(
                icon: Icon(leadingIcon),
                tooltip: leadingTooltip,
                onPressed: leadingTap,
              ));

    if (!design.isGlass) {
      return SliverAppBar.large(
        systemOverlayStyle: overlay,
        pinned: true,
        automaticallyImplyLeading: false,
        leading: leadingButton,
        title: Text(title),
        bottom: preferredBottom,
        actions: [
          for (final action in actions)
            IconButton(
              icon: Icon(action.icon),
              tooltip: action.tooltip,
              color: action.destructive ? scheme.error : null,
              onPressed: action.onPressed,
            ),
          const SizedBox(width: 8),
        ],
      );
    }

    const toolbar = kToolbarHeight + 4;
    const largeTitle = 52.0;
    return SliverAppBar(
      systemOverlayStyle: overlay,
      pinned: true,
      automaticallyImplyLeading: false,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: toolbar,
      expandedHeight: toolbar + largeTitle + bottomHeight,
      collapsedHeight: toolbar,
      leadingWidth: leadingButton == null ? 0 : 64,
      leading: leadingButton == null ? null : Center(child: leadingButton),
      bottom: preferredBottom,
      actions: [
        if (actions.isNotEmpty)
          Center(child: ChromeActionGroup(actions: actions)),
        const SizedBox(width: 12),
      ],
      flexibleSpace: LayoutBuilder(
        builder: (context, constraints) {
          final top = MediaQuery.paddingOf(context).top;
          final collapsedExtent = toolbar + top + bottomHeight;
          final expandedExtent = collapsedExtent + largeTitle;
          final t =
              ((constraints.maxHeight - collapsedExtent) /
                      (expandedExtent - collapsedExtent))
                  .clamp(0.0, 1.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              const _ScrollEdgeBlur(),
              // Small centered title once the large one scrolled away.
              Positioned(
                top: top,
                left: 72,
                right: 72,
                height: toolbar,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: (1 - t * 3).clamp(0.0, 1.0),
                    child: Center(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: design.label,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 20,
                right: 20,
                bottom: bottomHeight + 6,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: t,
                    child: Transform.scale(
                      alignment: Alignment.bottomLeft,
                      scale: 0.92 + 0.08 * t,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: design.label,
                          fontSize: 34,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.9,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
