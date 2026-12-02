import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'brand_geometry.dart';

/// The launcher mark: sixteen image tokens settling from dots (top left) into tiles (bottom right).
/// Drawn from [brandTiles], the same geometry as the Android splash icon (res/drawable/brand_mark.xml),
/// so the hand-off from the system splash to Flutter does not move a pixel at rest.
class LumenLogo extends StatelessWidget {
  const LumenLogo({
    super.key,
    this.aperture = 0,
    this.ignition = 0,
    this.shimmer = -1,
    this.pulse = 0,
  });

  /// Kept for the startup sequence: the mark has nothing to decode any more.
  static Future<void> preload() async {}

  /// 0 is the exact resting icon; 1 spreads the tokens apart and turns the grid a little.
  final double aperture;

  /// A brief ignition of the coral spark and the cyan glint, back to the resting icon at 0.
  final double ignition;

  /// A light pass over the tiles; a negative value disables it.
  final double shimmer;

  /// Gentle breathing while startup is still waiting for real readiness.
  final double pulse;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _LogoPainter(
      aperture: aperture,
      ignition: ignition,
      shimmer: shimmer,
      pulse: pulse,
    ),
  );
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter({
    required this.aperture,
    required this.ignition,
    required this.shimmer,
    required this.pulse,
  });

  final double aperture;
  final double ignition;
  final double shimmer;
  final double pulse;

  static const _view = Rect.fromLTWH(0, 0, 108, 108);

  void _tile(Canvas canvas, BrandTile tile, {double scale = 1}) {
    // Spread from the grid's centre: the tokens drift apart as the aperture opens.
    final dx = (tile.cx - 54) * 0.22 * aperture;
    final dy = (tile.cy - 54) * 0.22 * aperture;
    final size = tile.size * scale;
    final rect = Rect.fromCenter(
      center: Offset(tile.cx + dx, tile.cy + dy),
      width: size,
      height: size,
    );
    final radius = math.min(tile.radius * scale, size / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      Paint()..color = Color(tile.color),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 108, size.height / 108);
    canvas.translate(54, 54);
    canvas.scale(1 + 0.012 * pulse);
    canvas.rotate(-0.10 * aperture);
    canvas.translate(-54, -54);

    final glint = brandTiles.first;
    final spark = brandTiles.last;
    final body = brandTiles.sublist(1, brandTiles.length - 1);

    // A clipped light pass uses the tiles' alpha, so it only lights the tokens themselves.
    final hasShimmer = shimmer > 0 && shimmer < 1;
    if (hasShimmer) canvas.saveLayer(_view, Paint());
    for (final tile in body) {
      _tile(canvas, tile);
    }
    if (hasShimmer) {
      final x = -40 + 168 * shimmer;
      canvas.drawRect(
        _view,
        Paint()
          ..blendMode = BlendMode.srcATop
          ..shader = LinearGradient(
            colors: [
              Colors.transparent,
              Colors.white.withValues(alpha: 0.32),
              Colors.transparent,
            ],
          ).createShader(Rect.fromLTWH(x, 0, 28, 108)),
      );
      canvas.restore();
    }

    _tile(canvas, spark, scale: 1 + 0.14 * ignition + 0.035 * pulse);
    _tile(canvas, glint, scale: 1 + 0.6 * ignition + 0.05 * pulse);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) =>
      oldDelegate.aperture != aperture ||
      oldDelegate.ignition != ignition ||
      oldDelegate.shimmer != shimmer ||
      oldDelegate.pulse != pulse;
}
