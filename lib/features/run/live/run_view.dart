import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/engine/run_events.dart';
import '../../../core/engine/run_prefs.dart';
import '../../../core/engine/run_session.dart';
import '../../../design/motion/lumen_motion.dart';
import '../../../design/motion/spring_value.dart';
import '../../../theme/app_theme.dart';
import 'hold_to_cancel.dart';
import 'jev_stage.dart';
import 'jev_words.dart';
import 'run_format.dart';
import '../../../l10n/localization.dart';

/// A tela de run: o que a geração está fazendo, do começo ao fim.
///
/// De cima para baixo: o cabeçalho com o relógio, o palco do Jeveration (as camadas do backbone,
/// os 128 códigos que a cabeça escolhe e a pintura do decodificador), as leituras com o rodapé e
/// o cancelar. Quando a imagem fica pronta, a mesma tela vira o resumo da geração e a trilha de
/// camadas passa a rever o processo.
///
/// Cada bloco ouve só o sinal que lhe diz respeito ([RunSession] tem um por assunto), então um
/// quadro novo repinta o palco e mais nada. Entre um evento e outro não há nada animando: quem
/// está usando os núcleos é o motor.
class RunView extends StatefulWidget {
  const RunView({
    super.key,
    required this.session,
    required this.onCancel,
    this.onClose,
    this.prefs,
    this.maxStageHeight = 360,
    this.showCancel = true,
  });

  final RunSession session;
  final VoidCallback onCancel;

  /// Com a geração terminada, um botão no cabeçalho recolhe o resumo. Nulo não mostra o botão.
  final VoidCallback? onClose;

  /// Preferências da tela; nulo usa as do app.
  final RunPrefs? prefs;
  final double maxStageHeight;

  /// Falso quando quem hospeda a tela já oferece o cancelar num lugar sempre visível (a barra de
  /// ação de Criar): aqui ele ficaria depois das leituras, fora da primeira dobra.
  final bool showCancel;

  @override
  State<RunView> createState() => _RunViewState();
}

class _RunViewState extends State<RunView> with TickerProviderStateMixin {
  final ValueNotifier<int?> _position = ValueNotifier(null);
  late final SpringValue _details = SpringValue(
    this,
    initial: _prefs.compact ? 0 : 1,
  );
  final GlobalKey _detailsKey = GlobalKey();
  bool _promptOpen = false;
  double _dragRaw = 1;

  RunPrefs get _prefs => widget.prefs ?? RunPrefs.shared;

  RunSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.statusChanged.addListener(_onStatus);
    _prefs.addListener(_onPrefs);
    if (_session.isRunning) HapticFeedback.lightImpact();
  }

  @override
  void didUpdateWidget(RunView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.session, _session)) return;
    oldWidget.session.statusChanged.removeListener(_onStatus);
    _session.statusChanged.addListener(_onStatus);
    // Outra geração: o replay da anterior não vale para esta.
    _position.value = null;
    if (_session.isRunning) HapticFeedback.lightImpact();
  }

  @override
  void dispose() {
    _session.statusChanged.removeListener(_onStatus);
    _prefs.removeListener(_onPrefs);
    _position.dispose();
    _details.dispose();
    super.dispose();
  }

  void _onStatus() {
    if (mounted) setState(() {});
  }

  void _onPrefs() {
    if (!mounted) return;
    final target = _prefs.compact ? 0.0 : 1.0;
    if (_details.target != target && !_details.isAnimating) {
      _details.animateTo(
        target,
        LumenSprings.smooth,
        immediate: reduceMotionOf(context),
      );
    }
    setState(() {});
  }

  // --- Alça: completa ou compacta -----------------------------------------------------------

  double get _detailsHeight {
    final box = _detailsKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.size.height ?? 180;
  }

  void _handleStart(DragStartDetails details) {
    _details.stop();
    _dragRaw = _details.value;
  }

  void _handleUpdate(DragUpdateDetails details) {
    _dragRaw += details.delta.dy / _detailsHeight;
    _details.track(rubberBand(_dragRaw, extent: 0.4));
  }

  void _handleEnd(DragEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond.dy;
    // Fecha ou abre por distância ou por impulso: um movimento curto e rápido basta.
    final open = (velocity / 1000).abs() > flingCommitVelocity
        ? velocity > 0
        : _details.value > 0.5;
    _details.animateTo(
      open ? 1 : 0,
      LumenSprings.smooth,
      velocity: gestureVelocity(velocity, _detailsHeight),
      immediate: reduceMotionOf(context),
    );
    HapticFeedback.selectionClick();
    _prefs.update(compact: !open);
  }

  void _toggleDetails() {
    final open = _details.target < 0.5;
    _details.animateTo(
      open ? 1 : 0,
      LumenSprings.smooth,
      immediate: reduceMotionOf(context),
    );
    HapticFeedback.selectionClick();
    _prefs.update(compact: !open);
  }

  // --- Construção --------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Header(
          session: session,
          promptOpen: _promptOpen,
          onPrompt: () => setState(() => _promptOpen = !_promptOpen),
          onClose: session.isRunning ? null : widget.onClose,
        ),
        const SizedBox(height: LumenSpace.x2),
        // Sem passos de difusão: o palco mostra o modelo por dentro (camadas, códigos,
        // pintura), com a trilha de camadas embaixo.
        JevStage(
          session: session,
          prefs: _prefs,
          position: _position,
          maxHeight: widget.maxStageHeight,
        ),
        _handle(),
        AnimatedBuilder(
          animation: _details.animation,
          builder: (context, child) {
            final open = _details.value.clamp(0.0, 1.2);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (open < 0.5)
                  Opacity(
                    opacity: (1 - open * 2).clamp(0.0, 1.0),
                    child: _CompactLine(session: session),
                  ),
                ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: open.clamp(0.0, 1.0),
                    child: Opacity(opacity: open.clamp(0.0, 1.0), child: child),
                  ),
                ),
              ],
            );
          },
          child: KeyedSubtree(key: _detailsKey, child: _detailsBox(session)),
        ),
        if (session.isRunning && widget.showCancel) ...[
          const SizedBox(height: LumenSpace.x3),
          HoldToCancel(onCancel: widget.onCancel),
        ],
      ],
    );
  }

  Widget _handle() => Semantics(
    button: true,
    label: context.l10n.toggleReadings,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleDetails,
      onVerticalDragStart: _handleStart,
      onVerticalDragUpdate: _handleUpdate,
      onVerticalDragEnd: _handleEnd,
      child: const SizedBox(
        height: 24,
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: LumenColors.line,
              borderRadius: LumenRadius.pillAll,
            ),
            child: SizedBox(width: 36, height: 4),
          ),
        ),
      ),
    ),
  );

  Widget _detailsBox(RunSession session) {
    final reduce = reduceMotionOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: LumenColors.ink.withValues(alpha: 0.45),
        borderRadius: LumenRadius.smAll,
        border: Border.all(color: LumenColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(LumenSpace.x3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // As leituras viram o resumo no lugar, sem empurrar o que está em volta.
            AnimatedSwitcher(
              duration: reduce ? Duration.zero : LumenDurations.enter,
              switchInCurve: LumenCurves.easeOut,
              switchOutCurve: LumenCurves.easeOut,
              child: KeyedSubtree(
                key: ValueKey(session.status == RunStatus.done),
                child: JevReadings(session: session),
              ),
            ),
            const SizedBox(height: LumenSpace.x3),
            _Footer(session: session),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.session,
    required this.promptOpen,
    required this.onPrompt,
    this.onClose,
  });

  final RunSession session;
  final bool promptOpen;
  final VoidCallback onPrompt;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final title = switch (session.status) {
      RunStatus.running when session.animates => 'Animando a foto',
      RunStatus.running => switch (session.kind) {
        'reference' => context.l10n.generatingWithPhoto,
        _ => context.l10n.generating,
      },
      RunStatus.done => context.l10n.runReady,
      RunStatus.failed => context.l10n.runFailed,
      RunStatus.cancelled => context.l10n.runCancelled,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          // Com o botão de recolher a linha é mais alta que o texto, e a linha de base deixa de
          // servir para alinhar os três.
          crossAxisAlignment: onClose == null
              ? CrossAxisAlignment.baseline
              : CrossAxisAlignment.center,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Text(
                session.modelName.isEmpty
                    ? title
                    : '$title · ${session.modelName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleSmall?.copyWith(
                  color: session.status == RunStatus.failed
                      ? LumenColors.coral
                      : LumenColors.paper,
                ),
              ),
            ),
            const SizedBox(width: LumenSpace.x2),
            _Clock(session: session),
            if (onClose != null)
              IconButton(
                onPressed: onClose,
                tooltip: context.l10n.collapseProcess,
                // O Android não lê a dica como nome do botão: o rótulo vai no ícone.
                icon: Icon(
                  Icons.unfold_less_rounded,
                  size: 20,
                  semanticLabel: context.l10n.collapseProcess,
                ),
                color: LumenColors.muted,
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        if (session.prompt.isNotEmpty) ...[
          const SizedBox(height: 2),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPrompt,
            child: Text(
              session.prompt,
              maxLines: promptOpen ? 6 : 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall,
            ),
          ),
        ],
        if (session.isRunning && session.lowMemory != null) ...[
          const SizedBox(height: LumenSpace.x1),
          Text(
            _lowMemoryText(context, session.lowMemory!),
            style: text.bodySmall?.copyWith(color: LumenColors.amber),
          ),
        ],
      ],
    );
  }

  static String _lowMemoryText(BuildContext context, RunNotice notice) {
    final freed = notice.reclaimedMb >= 64
        ? context.l10n.memoryFreedNotice(formatMegabytes(notice.reclaimedMb))
        : '';
    return context.l10n.lowMemoryRun(
      formatMegabytes(notice.availableMb),
      formatMegabytes(notice.expectedMb),
      freed,
    );
  }
}

/// O relógio da geração. Troca seco uma vez por segundo e é a única coisa que se move sozinha
/// na tela enquanto o modelo carrega: é o sinal de que o app continua vivo.
class _Clock extends StatefulWidget {
  const _Clock({required this.session});

  final RunSession session;

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.session.statusChanged.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(_Clock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.session, widget.session)) return;
    oldWidget.session.statusChanged.removeListener(_sync);
    widget.session.statusChanged.addListener(_sync);
    _sync();
  }

  void _sync() {
    final running = widget.session.isRunning;
    if (running && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!running) {
      _timer?.cancel();
      _timer = null;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.session.statusChanged.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final result = session.result;
    final elapsed = result != null
        ? result.elapsedMs
        : session.isRunning
        ? session.elapsedMs
        : session.stages.fold<int>(
            0,
            (latest, span) => (span.endMs ?? 0) > latest ? span.endMs! : latest,
          );
    return Text(
      formatClock(elapsed),
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: session.isRunning ? LumenColors.acid : LumenColors.muted,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// A altura compacta troca as leituras por esta linha.
class _CompactLine extends StatelessWidget {
  const _CompactLine({required this.session});

  final RunSession session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        session.telemetryChanged,
        session.statusChanged,
        session.jevChanged,
      ]),
      builder: (context, _) =>
          _jevLine(context, session, session.lastTelemetry),
    );
  }
}

Widget _jevLine(
  BuildContext context,
  RunSession session,
  RunTelemetry? telemetry,
) {
  final done = session.status == RunStatus.done;
  final used = session.memoryUsedMb;
  final words = JevWords(session, context.l10n);
  final parts = [
    if (done)
      words.animated
          ? context.l10n.gifLayerSummary(
              words.layersDone(session.jevBackboneLayers),
              session.jevDecoderLayers,
            )
          : context.l10n.layerFrameSummary(
              session.jevBackboneLayers,
              session.jevFrames.length,
            )
    // Outro efeito na mesma foto começa direto nos quadros.
    else if (session.jevFrames.isNotEmpty || words.reused)
      '${words.framesLabel} ${session.jevFrames.length}/${session.jevFrameSlots}'
    else if (session.jevRevising)
      context.l10n.passNumber(session.jevPass)
    else if (session.jevCodes != null)
      words.codesLine(session.jevCodes!)
    else
      context.l10n.layerFraction(
        session.jevLayers.length,
        session.jevBackboneLayers,
      ),
    // A leitura densa é contínua: num efeito animado não há confiança para mostrar.
    if (session.jevCodes != null && !words.animated)
      context.l10n.confidencePercent(
        (session.jevCodes!.meanValue * 100).round(),
      ),
    if (telemetry != null && telemetry.cpuCoresTotal > 0)
      done
          ? context.l10n.peakCpuFraction(
              formatDecimal(telemetry.cpuPeakCores),
              telemetry.cpuCoresTotal,
            )
          : 'CPU ${formatDecimal(telemetry.cpuCores)}/${telemetry.cpuCoresTotal}',
    if (done && used != null)
      context.l10n.memoryUsed(formatMegabytes(used))
    else if (telemetry != null && telemetry.memoryAvailableMb > 0)
      context.l10n.memoryFree(formatMegabytes(telemetry.memoryAvailableMb)),
  ];
  return Text(
    parts.join(' · '),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    textAlign: TextAlign.center,
    style: Theme.of(context).textTheme.labelMedium?.copyWith(
      color: LumenColors.muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// O rodapé de sempre: o plano que o worker de fato aplicou, o pico de núcleos e quanto a
/// geração tirou da memória do aparelho.
class _Footer extends StatelessWidget {
  const _Footer({required this.session});

  final RunSession session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        session.telemetryChanged,
        session.statusChanged,
      ]),
      builder: (context, _) {
        final telemetry = session.lastTelemetry;
        final parts = <String>[];
        final plan = telemetry?.appliedPlan;
        if (plan != null && plan.isNotEmpty) parts.add(plan);
        final peak = telemetry?.cpuPeakCores ?? 0;
        if (peak > 0) parts.add(context.l10n.peakCores(formatDecimal(peak)));
        final used = session.memoryUsedMb;
        if (used != null) {
          parts.add(
            used < 64
                ? context.l10n.lowAdditionalMemory
                : context.l10n.memoryUsedSinceStart(formatMegabytes(used)),
          );
        }
        final peakMb =
            session.result?.peakMemoryMb ?? telemetry?.peakPssMb ?? 0;
        if (peakMb > 0) {
          parts.add(context.l10n.enginePeakValue(formatMegabytes(peakMb)));
        }
        return Text(
          parts.isEmpty ? context.l10n.measuringUsage : parts.join(' · '),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: LumenColors.faint,
            letterSpacing: 0.2,
          ),
        );
      },
    );
  }
}
