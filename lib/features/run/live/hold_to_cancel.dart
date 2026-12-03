import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/motion/lumen_motion.dart';
import '../../../theme/app_theme.dart';
import '../../../l10n/localization.dart';

/// Cancelar segurando por um segundo, com o preenchimento avançando sob o dedo.
///
/// Uma geração leva minutos e um toque por engano a jogava fora. O tempo é assimétrico de
/// propósito: o preenchimento avança devagar e linear, que é onde a pessoa decide, e desfaz em
/// 200 ms ao soltar antes, que é só o sistema respondendo.
class HoldToCancel extends StatefulWidget {
  const HoldToCancel({
    super.key,
    required this.onCancel,
    this.enabled = true,
    this.height = 46,
    this.borderRadius = LumenRadius.smAll,
  });

  final VoidCallback onCancel;
  final bool enabled;

  /// Na barra de ação de Criar o botão tem a altura e os cantos do Gerar, que ele substitui.
  final double height;
  final BorderRadius borderRadius;

  @override
  State<HoldToCancel> createState() => _HoldToCancelState();
}

class _HoldToCancelState extends State<HoldToCancel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: LumenDurations.holdToCancel,
    reverseDuration: LumenDurations.holdRelease,
  )..addStatusListener(_onStatus);
  bool _fired = false;
  Offset? _downAt;

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _fired) return;
    _fired = true;
    HapticFeedback.heavyImpact();
    widget.onCancel();
  }

  void _down() {
    if (!widget.enabled || _fired) return;
    HapticFeedback.selectionClick();
    _hold.forward();
  }

  void _up() {
    if (_fired) return;
    _hold.reverse();
  }

  @override
  void didUpdateWidget(HoldToCancel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) _hold.value = 0;
  }

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: context.l10n.cancelGeneration,
      hint: context.l10n.holdOneSecond,
      // Quem usa leitor de tela não segura por um segundo: a ação de ativar cancela direto.
      onTap: widget.enabled && !_fired
          ? () {
              _fired = true;
              widget.onCancel();
            }
          : null,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: (event) {
            _downAt = event.position;
            _down();
          },
          // Um dedo que começou aqui e saiu rolando a lista não está segurando para cancelar.
          onPointerMove: (event) {
            final start = _downAt;
            if (start != null && (event.position - start).distance > 18) {
              _downAt = null;
              _up();
            }
          },
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => _up(),
          child: ClipRRect(
            borderRadius: widget.borderRadius,
            child: SizedBox(
              height: widget.height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: widget.borderRadius,
                      border: Border.all(color: LumenColors.line),
                    ),
                  ),
                  // Só um recorte avança: nada é relayoutado enquanto o dedo segura.
                  AnimatedBuilder(
                    animation: _hold,
                    builder: (context, child) => ClipRect(
                      clipper: _FillClipper(_hold.value),
                      child: child,
                    ),
                    child: ColoredBox(
                      color: LumenColors.coral.withValues(alpha: 0.26),
                    ),
                  ),
                  Center(
                    child: AnimatedBuilder(
                      animation: _hold,
                      builder: (context, _) => Text(
                        _fired
                            ? 'Cancelando…'
                            : _hold.value > 0
                            ? context.l10n.keepHolding
                            : context.l10n.holdToCancel,
                        style: text.labelLarge?.copyWith(
                          color: widget.enabled
                              ? LumenColors.coral
                              : LumenColors.faint,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FillClipper extends CustomClipper<Rect> {
  const _FillClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_FillClipper oldClipper) => oldClipper.fraction != fraction;
}
