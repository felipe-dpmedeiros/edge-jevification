import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// Um valor animado por mola que aceita um alvo novo, ou o dedo, a qualquer instante.
///
/// Trocar o alvo no meio do caminho parte do valor e da velocidade atuais, então nada salta nem
/// recomeça do zero. Com o dedo na tela o valor é a posição do dedo ([track]); ao soltar,
/// [animateTo] continua a partir da velocidade do gesto.
class SpringValue {
  SpringValue(TickerProvider vsync, {double initial = 0})
    : _controller = AnimationController.unbounded(vsync: vsync, value: initial),
      _target = initial;

  final AnimationController _controller;
  double _target;

  /// Para `AnimatedBuilder` e pintores: avisa a cada quadro em que o valor muda.
  Animation<double> get animation => _controller;

  double get value => _controller.value;

  /// Para onde o valor está indo; igual a [value] quando parado.
  double get target => _target;

  /// Unidades por segundo.
  double get velocity => _controller.velocity;

  bool get isAnimating => _controller.isAnimating;

  /// Novo alvo a partir do valor e da velocidade atuais. [velocity] substitui a velocidade atual:
  /// é a do gesto que acabou de soltar. Com [immediate] (movimento reduzido) o valor vai direto.
  void animateTo(
    double target,
    SpringDescription spring, {
    double? velocity,
    bool immediate = false,
  }) {
    _target = target;
    if (immediate) {
      _controller.value = target;
      return;
    }
    final from = _controller.value;
    final requested = velocity ?? _controller.velocity;
    // Um gesto de duração zero devolve velocidade infinita: sem isto a mola iria embora.
    final speed = requested.isFinite ? requested : 0.0;
    if (from == target && speed == 0) {
      _controller.stop();
      return;
    }
    _controller.animateWith(SpringSimulation(spring, from, target, speed));
  }

  /// O dedo assumiu: a simulação para e o valor segue 1:1.
  void track(double value) {
    _target = value;
    _controller.value = value;
  }

  /// Para onde está, sem animar.
  void stop() {
    _controller.stop();
    _target = _controller.value;
  }

  void dispose() => _controller.dispose();
}
