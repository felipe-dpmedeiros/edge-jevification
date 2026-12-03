import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'lumen_logo.dart';
import '../l10n/localization.dart';

/// O ícone real em SVG abre como um obturador, acende e assenta antes de revelar a home.
/// A home já está montada por baixo; a saída não recria seu estado.
///
/// Começa exatamente como o splash do sistema deixa a tela (mesmo fundo, mesma marca, no mesmo
/// centro), então não há salto entre o Android e o Flutter. Com "reduzir animações" ligado no
/// sistema, vai direto ao app.
class StartupReveal extends StatefulWidget {
  const StartupReveal({
    super.key,
    required this.child,
    this.ready = true,
    this.start,
    this.maxWait = const Duration(milliseconds: 3500),
  });

  final Widget child;

  /// Quando começar a contar: o instante em que o splash do sistema saiu da frente do app. `null`
  /// começa no primeiro quadro desenhado. Um sinal que não chega em [startTimeout] não segura a
  /// abertura.
  final Future<void>? start;

  /// O app terminou de carregar o que a home precisa. Enquanto for falso a abertura espera (até
  /// [maxWait]) com a linha de carga em movimento.
  final bool ready;

  /// Teto de espera pelo [ready]: um inventário lento não pode prender a pessoa numa tela de
  /// abertura.
  final Duration maxWait;

  /// Teto de espera pelo sinal do splash depois do primeiro quadro.
  static const Duration startTimeout = Duration(milliseconds: 1500);

  @override
  State<StartupReveal> createState() => _StartupRevealState();
}

class _StartupRevealState extends State<StartupReveal>
    with TickerProviderStateMixin {
  late final AnimationController _intro =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1450),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) _maybeExit();
      });

  /// A linha de carga enquanto o app não respondeu.
  late final AnimationController _wait = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  late final AnimationController _exit =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 360),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _finished = true);
        }
      });

  bool _started = false;
  bool _finished = false;
  bool _exiting = false;
  bool _timedOut = false;
  Timer? _deadline;

  @override
  void initState() {
    super.initState();
    _deadline = Timer(widget.maxWait, () {
      _timedOut = true;
      _maybeExit();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.stop();
      _wait.stop();
      _exit.stop();
      _deadline?.cancel();
      _finished = true;
    }
    if (!_started) {
      _started = true;
      // A abertura conta o tempo a partir do primeiro quadro *desenhado*, não da primeira
      // construção: num arranque frio o Flutter leva centenas de milissegundos para mostrar o
      // primeiro quadro, e o assentamento da marca já teria acontecido no escuro.
      if (!_finished) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _beginAfterSplash(),
        );
      }
    }
  }

  /// O primeiro quadro já foi desenhado; espera o splash do sistema sair (ou o teto) e só então
  /// começa a contar.
  void _beginAfterSplash() {
    if (!mounted || _finished) return;
    final start = widget.start;
    if (start == null) {
      _begin();
      return;
    }
    Future.any<void>([
      start,
      Future<void>.delayed(StartupReveal.startTimeout),
    ]).then(
      (_) => _begin(),
      onError: (Object error, StackTrace stack) => _begin(),
    );
  }

  void _begin() {
    if (!mounted || _finished || _intro.isAnimating || _intro.isCompleted) {
      return;
    }
    _wait.repeat();
    _intro.forward();
  }

  @override
  void didUpdateWidget(StartupReveal old) {
    super.didUpdateWidget(old);
    if (widget.ready != old.ready) _maybeExit();
  }

  /// Sai quando a abertura terminou e o app está pronto (ou cansou de esperar).
  void _maybeExit() {
    if (!mounted || _exiting || _finished) return;
    if (!_intro.isCompleted) return;
    if (!widget.ready && !_timedOut) {
      if (!_wait.isAnimating) _wait.repeat();
      return;
    }
    _exiting = true;
    _deadline?.cancel();
    _wait.stop();
    _exit.forward();
  }

  @override
  void dispose() {
    _deadline?.cancel();
    _intro.dispose();
    _wait.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A home fica na mesma posição de elemento quando a sobreposição sai, para não remontar.
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: !_finished,
          child: IgnorePointer(ignoring: !_finished, child: widget.child),
        ),
        if (!_finished)
          Positioned.fill(
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: StartupPalette.background,
              ),
              child: Semantics(
                label: 'Edge Jevification',
                image: true,
                child: AbsorbPointer(
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_intro, _wait, _exit]),
                    builder: (context, _) => _Scene(
                      intro: _intro.value,
                      wait: _wait.value,
                      exit: _exit.value,
                      waiting: !widget.ready && !_timedOut,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// As cores da abertura: as mesmas do splash do sistema e do tema do app.
abstract final class StartupPalette {
  static const Color background = Color(0xFF10120F);
  static const Color acid = Color(0xFFD9FF63);
  static const Color cyan = Color(0xFF61D4D0);
  static const Color ink = Color(0xFFF3F4EE);
  static const Color soft = Color(0xFFAEB5A5);
}

class _Scene extends StatelessWidget {
  const _Scene({
    required this.intro,
    required this.wait,
    required this.exit,
    required this.waiting,
  });

  final double intro;
  final double wait;
  final double exit;
  final bool waiting;

  /// Lado da marca na composição final, em pixels lógicos.
  static const double _markSize = 208;

  /// Quanto maior o splash do Android 12+ desenha o ícone em relação à marca daqui. Medido no
  /// celular de teste quadro a quadro: a placa tem 552 px no splash do sistema e 364 px aqui depois de
  /// assentar. Outros aparelhos desviam um pouco e o assentamento absorve a diferença.
  static const double _splashSize = 176 * 552 / 364;

  @override
  Widget build(BuildContext context) {
    // O splash do sistema deixa a marca grande e no centro da tela; a abertura começa exatamente
    // ali e a marca assenta no lugar dela — uma animação só, sem salto entre o Android e o Flutter.
    final settle = const Interval(
      0.0,
      0.42,
      curve: Curves.easeOutCubic,
    ).transform(intro);
    final aperture = math.sin(
      const Interval(0.0, 0.58, curve: Curves.easeInOutCubic).transform(intro) *
          math.pi,
    );
    final ignition = math.sin(
      const Interval(0.12, 0.66, curve: Curves.easeInOut).transform(intro) *
          math.pi,
    );
    final shimmer = const Interval(
      0.28,
      0.74,
      curve: Curves.easeInOut,
    ).transform(intro);
    final pulse = waiting ? (1 - math.cos(wait * 2 * math.pi)) / 2 : 0.0;
    final title = const Interval(
      0.32,
      0.62,
      curve: Curves.easeOutCubic,
    ).transform(intro);
    final tagline = const Interval(
      0.48,
      0.76,
      curve: Curves.easeOut,
    ).transform(intro);
    final bar = const Interval(
      0.55,
      0.85,
      curve: Curves.easeOut,
    ).transform(intro);
    final leave = Curves.easeInOut.transform(exit);

    return Opacity(
      opacity: 1 - leave,
      child: ColoredBox(
        color: StartupPalette.background,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Onde a marca fica no fim (centro dela na coluna abaixo) e onde o splash do sistema
            // a deixou (centro da tela): a diferença é o caminho do assentamento.
            final padding = MediaQuery.paddingOf(context);
            final usable = constraints.maxHeight - padding.top - padding.bottom;
            final markSize = math.min(_markSize, usable * 0.30);
            final textScaler = MediaQuery.textScalerOf(context);
            final contentHeight =
                markSize +
                12 +
                textScaler.scale(32) * 1.15 +
                6 +
                textScaler.scale(13) * 1.4 +
                3;
            final spacer =
                (usable - contentHeight).clamp(0.0, double.infinity) / 11;
            final finalCenter = padding.top + spacer * 5 + markSize / 2;
            final splashCenter = constraints.maxHeight / 2;
            final lift = (splashCenter - finalCenter) * (1 - settle);
            final markScale = 1 + (_splashSize / markSize - 1) * (1 - settle);
            return SafeArea(
              child: Transform.scale(
                scale: 1 + 0.04 * leave,
                child: Column(
                  children: [
                    const Spacer(flex: 5),
                    Transform.translate(
                      offset: Offset(0, lift),
                      child: Transform.scale(
                        scale: markScale,
                        child: SizedBox.square(
                          dimension: markSize,
                          child: LumenLogo(
                            aperture: aperture,
                            ignition: ignition,
                            shimmer: shimmer,
                            pulse: pulse * (1 - leave),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Opacity(
                      opacity: title,
                      child: Transform.translate(
                        offset: Offset(0, 12 * (1 - title)),
                        child: const Text(
                          'Edge Jevification',
                          style: TextStyle(
                            decoration: TextDecoration.none,
                            fontSize: 32,
                            height: 1.15,
                            fontFamily: 'Roboto',
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0,
                            color: StartupPalette.ink,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Opacity(
                      opacity: tagline,
                      child: Transform.translate(
                        offset: Offset(0, 8 * (1 - tagline)),
                        child: Text(
                          context.l10n.startupTagline,
                          style: TextStyle(
                            decoration: TextDecoration.none,
                            fontSize: 13,
                            height: 1.4,
                            fontFamily: 'Roboto',
                            fontWeight: FontWeight.w500,
                            letterSpacing: 1.1,
                            color: StartupPalette.soft,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(flex: 4),
                    Opacity(
                      opacity: bar,
                      child: SizedBox(
                        width: 120,
                        height: 3,
                        child: CustomPaint(
                          painter: _LoadingLinePainter(
                            // Antes de esperar, a linha se enche com a abertura; esperando o
                            // inventário, a luz varre de um lado ao outro.
                            fill: waiting ? 0 : bar,
                            sweep: waiting ? wait : -1,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(flex: 2),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A linha de carga: trilho discreto, preenchimento e uma luz que varre.
class _LoadingLinePainter extends CustomPainter {
  const _LoadingLinePainter({required this.fill, required this.sweep});

  final double fill;
  final double sweep;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawRRect(
      track,
      Paint()..color = StartupPalette.ink.withValues(alpha: 0.10),
    );
    final filled = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width * fill.clamp(0.0, 1.0), size.height),
      radius,
    );
    canvas.drawRRect(
      filled,
      Paint()..color = StartupPalette.acid.withValues(alpha: 0.55),
    );
    if (sweep >= 0) {
      final width = size.width * 0.35;
      final x = -width + (size.width + width) * sweep;
      canvas.save();
      canvas.clipRRect(track);
      canvas.drawRect(
        Rect.fromLTWH(x, 0, width, size.height),
        Paint()
          ..shader = LinearGradient(
            colors: [
              StartupPalette.cyan.withValues(alpha: 0),
              StartupPalette.cyan,
              StartupPalette.cyan.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromLTWH(x, 0, width, size.height)),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_LoadingLinePainter old) =>
      old.fill != fill || old.sweep != sweep;
}
