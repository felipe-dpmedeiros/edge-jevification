import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_design.dart';

/// What a glass surface sits on, which decides its tint.
enum GlassTone {
  /// Chrome over app content (lists, grids, sheets).
  regular,

  /// Chrome over photos or the camera feed: always dark, whatever the theme.
  media,

  /// A prominent control filled with the accent color.
  accent,
}

/// Liquid Glass material: a blurred backdrop under a thin gradient tint,
/// with a specular rim that catches light on the top-left edge.
///
/// The blur uses [BackdropFilter.grouped] under the app-wide [BackdropGroup]
/// (installed once in `MaterialApp.builder`), so every glass control on
/// screen shares a single
/// backdrop read on Impeller instead of paying for one each.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.tone = GlassTone.regular,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.circle = false,
    this.padding,
    this.shadow = true,
    this.accentColor,
  });

  final Widget child;
  final GlassTone tone;

  /// Defaults to a capsule: the radius clamps to half the shortest side.
  final BorderRadius borderRadius;
  final bool circle;
  final EdgeInsetsGeometry? padding;
  final bool shadow;

  /// Overrides the accent for [GlassTone.accent].
  final Color? accentColor;

  // A plain blur: composing a saturation matrix on top costs a full extra
  // GPU pass per frame for a barely visible gain.
  static final Map<double, ui.ImageFilter> _filters = {};

  static ui.ImageFilter _filter(double sigma) => _filters.putIfAbsent(
    sigma,
    () => ui.ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.mirror,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final colors = _GlassColors.resolve(
      design,
      tone,
      accentColor ?? design.accent,
    );
    final radius = circle ? null : borderRadius;

    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.tintTop, colors.tintBottom],
        ),
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );

    content = CustomPaint(
      foregroundPainter: _GlassRimPainter(
        borderRadius: radius,
        circle: circle,
        light: colors.rimLight,
        dark: colors.rimDark,
      ),
      child: content,
    );

    if (design.blurEnabled) {
      content = BackdropFilter.grouped(
        filter: _filter(design.blurSigma),
        child: content,
      );
    }

    content = circle
        ? ClipOval(child: content)
        : ClipRRect(borderRadius: borderRadius, child: content);

    if (!shadow) return content;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: colors.shadow,
            blurRadius: 22,
            spreadRadius: -4,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: content,
    );
  }
}

class _GlassColors {
  const _GlassColors({
    required this.tintTop,
    required this.tintBottom,
    required this.rimLight,
    required this.rimDark,
    required this.shadow,
  });

  final Color tintTop;
  final Color tintBottom;
  final Color rimLight;
  final Color rimDark;
  final Color shadow;

  static _GlassColors resolve(AppDesign design, GlassTone tone, Color accent) {
    final blur = design.blurEnabled;
    switch (tone) {
      case GlassTone.regular:
        final tint = design.glassTint;
        final a = tint.a;
        // Without blur the tint must carry the surface on its own.
        final top = blur ? (a + 0.08).clamp(0.0, 1.0) : 0.94;
        final bottom = blur ? a : 0.9;
        final base = blur
            ? tint
            : (design.isDark
                  ? const Color(0xFF2C2C2E)
                  : const Color(0xFFF9F9FB));
        return _GlassColors(
          tintTop: base.withValues(alpha: top),
          tintBottom: base.withValues(alpha: bottom),
          rimLight: design.glassRimLight,
          rimDark: design.glassRimDark,
          shadow: design.glassShadow,
        );
      case GlassTone.media:
        return _GlassColors(
          tintTop: Colors.black.withValues(alpha: blur ? 0.22 : 0.62),
          tintBottom: Colors.black.withValues(alpha: blur ? 0.34 : 0.7),
          rimLight: Colors.white.withValues(alpha: 0.42),
          rimDark: Colors.white.withValues(alpha: 0.08),
          shadow: Colors.black.withValues(alpha: 0.22),
        );
      case GlassTone.accent:
        return _GlassColors(
          tintTop: accent.withValues(alpha: blur ? 0.86 : 1),
          tintBottom: accent.withValues(alpha: blur ? 0.74 : 0.94),
          rimLight: Colors.white.withValues(alpha: 0.55),
          rimDark: Colors.white.withValues(alpha: 0.12),
          shadow: accent.withValues(alpha: 0.32),
        );
    }
  }
}

/// Thin gradient stroke: bright where light enters the glass (top), fading
/// along the sides and picking up again faintly at the bottom edge.
class _GlassRimPainter extends CustomPainter {
  const _GlassRimPainter({
    required this.borderRadius,
    required this.circle,
    required this.light,
    required this.dark,
  });

  final BorderRadius? borderRadius;
  final bool circle;
  final Color light;
  final Color dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const stroke = 1.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          light,
          dark,
          dark,
          light.withValues(alpha: light.a * 0.45),
        ],
        stops: const [0, 0.38, 0.7, 1],
      ).createShader(rect);
    if (circle) {
      canvas.drawOval(rect, paint);
    } else {
      canvas.drawRRect(
        (borderRadius ?? BorderRadius.zero).toRRect(rect),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GlassRimPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.circle != circle ||
        oldDelegate.light != light ||
        oldDelegate.dark != dark;
  }
}
