import 'package:flutter/material.dart';

import 'lumen_motion.dart';
import 'spring_value.dart';

/// Um alvo de toque que responde no instante em que o dedo encosta: encolhe para 0,97 e volta
/// com mola ao soltar.
///
/// A resposta sai de `Listener.onPointerDown`, e não de `onTapDown`: dentro de uma área rolável o
/// `onTapDown` espera o desempate de gestos e chega atrasado. O toque em si continua sendo do
/// `GestureDetector`, então rolar a lista com o dedo em cima não dispara nada.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final String? semanticLabel;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  late final SpringValue _scale = SpringValue(this, initial: 1);

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _press(bool down) {
    if (!_enabled) return;
    final reduce = reduceMotionOf(context);
    _scale.animateTo(
      down ? widget.pressedScale : 1,
      down ? LumenSprings.snappy : LumenSprings.lively,
      immediate: reduce,
    );
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      child: Listener(
        onPointerDown: (_) => _press(true),
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: AnimatedBuilder(
            animation: _scale.animation,
            builder: (context, child) =>
                Transform.scale(scale: _scale.value, child: child),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
