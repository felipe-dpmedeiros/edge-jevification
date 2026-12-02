import 'package:flutter/material.dart';

/// Fades the start and end of a horizontally scrolling [child] while more
/// content lies beyond that edge, so a row of tools that does not fit the
/// screen shows that it scrolls instead of looking cut off.
class ScrollEdgeFade extends StatefulWidget {
  const ScrollEdgeFade({
    super.key,
    required this.child,
    this.extent = 28,
    this.edgeOpacity = 0.2,
  });

  final Widget child;

  /// Width of each fade, in logical pixels.
  final double extent;

  /// Opacity left at the very edge: the next item stays faintly visible,
  /// which is what tells the row continues.
  final double edgeOpacity;

  @override
  State<ScrollEdgeFade> createState() => _ScrollEdgeFadeState();
}

class _ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  bool _fadeStart = false;
  bool _fadeEnd = false;

  bool _update(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return false;
    final fadeStart = metrics.extentBefore > 0.5;
    final fadeEnd = metrics.extentAfter > 0.5;
    if (fadeStart != _fadeStart || fadeEnd != _fadeEnd) {
      setState(() {
        _fadeStart = fadeStart;
        _fadeEnd = fadeEnd;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // Metrics notifications arrive after layout, so the first frame already
    // knows whether the row overflows.
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) => _update(notification.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) => _update(notification.metrics),
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            final stop = bounds.width <= 0
                ? 0.0
                : (widget.extent / bounds.width).clamp(0.0, 0.5);
            final edge = Colors.black.withValues(alpha: widget.edgeOpacity);
            return LinearGradient(
              colors: [
                _fadeStart ? edge : Colors.black,
                Colors.black,
                Colors.black,
                _fadeEnd ? edge : Colors.black,
              ],
              stops: [0, stop, 1 - stop, 1],
            ).createShader(bounds);
          },
          child: widget.child,
        ),
      ),
    );
  }
}
