import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/engine/run_events.dart';
import '../../../core/engine/run_prefs.dart';
import '../../../core/engine/run_session.dart';
import '../../../design/motion/lumen_motion.dart';
import '../../../design/motion/spring_value.dart';
import '../../../theme/app_theme.dart';
import 'jev_words.dart';
import 'run_format.dart';
import '../../../l10n/localization.dart';

/// Transições por evento do Jeveration. Curvas de duração fixa, e não molas: uma mola "de 250 ms"
/// só assenta na tolerância depois de ~500 ms, e com uma camada a cada ~190 ms ela nunca pararia
/// durante as 32 camadas, o que vira um laço disfarçado. Cada transição termina antes do evento
/// seguinte, e entre um e outro a tela fica parada.
const _layerTransition = Duration(milliseconds: 140);
const _dockTransition = Duration(milliseconds: 250);

/// Cores das etapas da passada, as mesmas na trilha, na linha de etapas e nas etiquetas.
const _thinkColor = LumenColors.acid;
const _decideColor = LumenColors.cyan;
const _paintColor = LumenColors.amber;

/// O palco do Jeveration: o modelo por dentro, numa passada (ou em duas, no modo "Refinado").
///
/// Os 128 tokens de decisão aparecem como um mosaico de 16 × 8 cuja cor é a projeção do estado
/// oculto de cada token nas três componentes principais. A cada camada do backbone (32, uma a
/// cada ~190 ms) as cores assumem o valor novo e o contorno de cada célula acende na medida do
/// quanto ela mudou: no começo tudo se mexe, no fim as regiões assentam. A cabeça então escolhe
/// os 128 códigos, que encaixam no lugar com o brilho da confiança, e o mosaico vai para o canto:
/// o decodificador pinta, quadro a quadro, até a imagem final.
///
/// No "Refinado" há uma segunda passada antes da pintura: o backbone pensa de novo (o motor só
/// manda o mosaico das camadas na primeira, então o palco fica nos códigos da primeira escolha e
/// diz que o modelo está revendo) e a cabeça decide outra vez a metade de que tinha menos
/// certeza. A trilha guarda as duas escolhas, lado a lado.
///
/// Num efeito animado (Foto 3D, Foco, Luz) o mosaico são as 432 consultas densas (24 × 18, uma
/// por pedaço da foto), a cabeça lê a profundidade (ou o relevo) de cada pedaço e os quadros são
/// os do GIF, que no fim anima no lugar da imagem. As palavras vêm de [JevWords].
///
/// Nada se move entre um evento e outro (a regra medida: um indicador girando custava 16-19% da
/// geração). Cada evento dispara uma transição de até 250 ms. Arrastar o dedo pela trilha revê
/// as camadas, os códigos e os quadros guardados.
class JevStage extends StatefulWidget {
  const JevStage({
    super.key,
    required this.session,
    required this.prefs,
    required this.position,
    this.maxHeight = 360,
  });

  final RunSession session;
  final RunPrefs prefs;

  /// O ponto da linha do tempo em exibição (ver [RunSession.jevMomentAt]); nulo acompanha ao vivo.
  final ValueNotifier<int?> position;
  final double maxHeight;

  @override
  State<JevStage> createState() => _JevStageState();
}

class _JevStageState extends State<JevStage> with TickerProviderStateMixin {
  /// 0: o mosaico no centro do palco; 1: recolhido no canto, enquanto o decodificador pinta.
  late final AnimationController _dock;
  late final SpringValue _finalScale;
  late final AnimationController _finalFade;
  bool _revealed = false;

  RunSession get _session => widget.session;

  bool get _reduce => reduceMotionOf(context);

  @override
  void initState() {
    super.initState();
    // Criados aqui, e não na primeira leitura: um palco que sai da tela antes da pintura (a geração
    // cancelada carregando) chegaria ao dispose criando o controlador, com a árvore já desmontada.
    _dock = AnimationController(
      vsync: this,
      duration: _dockTransition,
      value: _dockTarget,
    );
    _finalScale = SpringValue(this, initial: 1);
    _finalFade = AnimationController(
      vsync: this,
      duration: LumenDurations.swap,
      value: widget.session.status == RunStatus.done ? 1 : 0,
    );
    _attach(_session);
    widget.position.addListener(_onPosition);
    _revealed = _session.status == RunStatus.done;
    _dockGoal = _dockTarget;
  }

  @override
  void didUpdateWidget(JevStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.position, widget.position)) {
      oldWidget.position.removeListener(_onPosition);
      widget.position.addListener(_onPosition);
    }
    if (identical(oldWidget.session, _session)) return;
    _detach(oldWidget.session);
    _attach(_session);
    _revealed = _session.status == RunStatus.done;
    _finalFade.value = _revealed ? 1 : 0;
    _dockGoal = _dockTarget;
    _dock.value = _dockGoal;
  }

  void _attach(RunSession session) {
    session.jevChanged.addListener(_onEvent);
    session.statusChanged.addListener(_onStatus);
  }

  void _detach(RunSession session) {
    session.jevChanged.removeListener(_onEvent);
    session.statusChanged.removeListener(_onStatus);
  }

  @override
  void dispose() {
    _detach(_session);
    widget.position.removeListener(_onPosition);
    _dock.dispose();
    _finalScale.dispose();
    _finalFade.dispose();
    super.dispose();
  }

  /// O que o palco mostra: o ponto escolhido na trilha, ou o mais recente.
  JevMoment? get _moment {
    final replay = widget.position.value;
    return replay == null ? _session.jevLatest : _session.jevMomentAt(replay);
  }

  double get _dockTarget => _moment is JevFrameMoment ? 1 : 0;

  void _onEvent() {
    if (!mounted) return;
    if (widget.position.value == null) {
      final target = _dockTarget;
      if (_dockGoal != target) {
        // O primeiro quadro: o mosaico de códigos sai do centro e vai para o canto.
        if (target == 1) HapticFeedback.selectionClick();
        _moveDock(target);
      }
    }
    setState(() {});
  }

  void _onPosition() {
    if (!mounted) return;
    // No replay o dedo já é o movimento: o mosaico vai seco para onde o ponto pede.
    _dockGoal = _dockTarget;
    _dock.value = _dockGoal;
    setState(() {});
  }

  void _onStatus() {
    if (!mounted) return;
    if (_session.status == RunStatus.done && !_revealed) {
      _revealed = true;
      HapticFeedback.mediumImpact();
      // A passada acabou: a mola com salto da revelação não disputa mais o processador.
      if (_reduce) {
        _finalScale.track(1);
      } else {
        _finalScale.track(0.97);
        _finalScale.animateTo(1, LumenSprings.lively);
      }
      _finalFade.forward(from: 0);
      if (widget.position.value == null) _moveDock(1);
    }
    setState(() {});
  }

  double _dockGoal = 0;

  void _moveDock(double target) {
    _dockGoal = target;
    if (_reduce) {
      _dock.value = target;
    } else {
      _dock.animateTo(target, curve: LumenCurves.easeInOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final live = widget.position.value == null;
    final moment = _moment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final side = math.min(width, widget.maxHeight);
            return SizedBox(
              height: side,
              child: ClipRRect(
                borderRadius: LumenRadius.mdAll,
                child: ColoredBox(
                  color: LumenColors.surface,
                  child: Center(
                    child: SizedBox.square(
                      dimension: side,
                      child: _square(session, moment, live, side),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: LumenSpace.x3),
        JevLayerRail(session: session, position: widget.position),
        const SizedBox(height: LumenSpace.x2),
        JevStageTimeline(session: session),
      ],
    );
  }

  Widget _square(
    RunSession session,
    JevMoment? moment,
    bool live,
    double side,
  ) {
    final result = session.result;
    final showFinal = live && result != null;
    final frame = switch (moment) {
      JevFrameMoment(:final snapshot) => snapshot.jpeg,
      _ => null,
    };
    final frameIndex = switch (moment) {
      JevFrameMoment(:final index) => index,
      _ => 0,
    };
    final previousFrame = switch (moment) {
      JevFrameMoment(:final index) when index >= 2 =>
        session.jevFrames[index - 2].jpeg,
      _ => null,
    };
    // O mosaico mostra os códigos depois que a cabeça decidiu; antes, a camada da vez.
    final (JevGrid? grid, JevMosaicMode mode) = switch (moment) {
      JevLayerMoment(:final snapshot) => (
        snapshot.grid,
        JevMosaicMode.activity,
      ),
      JevCodesMoment(:final grid) => (grid, JevMosaicMode.confidence),
      JevFrameMoment() => (session.jevCodes, JevMosaicMode.confidence),
      null => (null, JevMosaicMode.placeholder),
    };
    // No "Refinado" a legenda diz se o modelo está revendo ou se os códigos já são os revistos.
    final revising = live && session.jevRevising;
    final revised = switch (moment) {
      JevCodesMoment(:final pass) => pass > 1,
      JevFrameMoment() => session.jevCodesByPass.length > 1,
      _ => false,
    };
    final started = session.jevCurrentStage != null || moment != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // A pintura: os quadros do decodificador, um sobre o outro, e a imagem final por cima.
        // O quadro anterior fica embaixo, parado, e o novo entra por cima quando estiver
        // decodificado: sem isso, entre um quadro e outro o palco piscava vazio.
        if (previousFrame != null)
          Image.memory(
            previousFrame,
            // Chave pelo número do quadro: o que era o novo vira o de baixo sem decodificar de novo.
            key: ValueKey('jev-frame-${frameIndex - 1}'),
            gaplessPlayback: true,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        if (frame != null)
          Image.memory(
            frame,
            key: ValueKey('jev-frame-$frameIndex'),
            gaplessPlayback: true,
            fit: BoxFit.cover,
            // 128 px ampliados: o filtro suave mostra o borrão do começo como borrão, não
            // como blocos.
            filterQuality: FilterQuality.medium,
            frameBuilder: (context, child, decoded, synchronous) =>
                synchronous || !live || _reduce
                ? child
                : AnimatedOpacity(
                    opacity: decoded == null ? 0 : 1,
                    duration: LumenDurations.swap,
                    curve: LumenCurves.easeOut,
                    child: child,
                  ),
          ),
        if (showFinal)
          AnimatedBuilder(
            animation: Listenable.merge([_finalFade, _finalScale.animation]),
            builder: (context, child) => Opacity(
              opacity: LumenCurves.easeOut.transform(_finalFade.value),
              child: Transform.scale(scale: _finalScale.value, child: child),
            ),
            child: Image.file(
              File(result.path),
              key: ValueKey(result.path),
              gaplessPlayback: true,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          ),
        if (!started)
          _Waiting(session: session)
        else if (session.jevConvert != null && moment == null)
          _Converting(event: session.jevConvert!)
        // Outro efeito na mesma foto chega aos quadros sem leitura nova: não há o que pôr no canto.
        else if (moment is! JevFrameMoment || session.jevCodes != null)
          _mosaicLayer(
            grid,
            mode,
            side,
            live,
            showFinal,
            revising: revising,
            revised: revised,
          ),
        _tags(session, moment, live),
      ],
    );
  }

  /// O mosaico, entre o centro do palco e o canto, com a legenda embaixo quando está no centro.
  Widget _mosaicLayer(
    JevGrid? grid,
    JevMosaicMode mode,
    double side,
    bool live,
    bool showFinal, {
    bool revising = false,
    bool revised = false,
  }) {
    const pad = LumenSpace.x3;
    final words = JevWords(_session, context.l10n);
    final columns = grid?.width ?? words.columns;
    final rows = grid?.height ?? words.rows;
    final aspect = columns / rows;
    final centerWidth = side - pad * 2;
    final centerHeight = centerWidth / aspect;
    final center = Rect.fromLTWH(
      pad,
      (side - centerHeight) / 2 - side * 0.06,
      centerWidth,
      centerHeight,
    );
    final dockWidth = side * 0.32;
    final dockHeight = dockWidth / aspect;
    final dock = Rect.fromLTWH(
      LumenSpace.x2,
      side - dockHeight - LumenSpace.x2,
      dockWidth,
      dockHeight,
    );
    final caption = switch (mode) {
      JevMosaicMode.activity => words.layersCaption,
      JevMosaicMode.confidence when revising =>
        context.l10n.revisionExplanation,
      JevMosaicMode.confidence when revised => context.l10n.revisedCodes,
      JevMosaicMode.confidence => words.codesCaption,
      JevMosaicMode.placeholder => words.waitingCaption,
    };
    return AnimatedBuilder(
      animation: Listenable.merge([_dock, _finalFade]),
      builder: (context, _) {
        final docked = _dock.value.clamp(0.0, 1.0);
        final rect = Rect.lerp(center, dock, _dock.value)!;
        // Com a imagem pronta o canto sai de cena; no replay ele volta.
        final fade = showFinal ? 1 - _finalFade.value : 1.0;
        return Stack(
          children: [
            if (docked < 0.6)
              Positioned(
                left: pad,
                right: pad,
                top: center.bottom + LumenSpace.x3,
                child: Opacity(
                  opacity: (1 - docked / 0.6).clamp(0.0, 1.0),
                  child: Text(
                    caption,
                    textAlign: TextAlign.center,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: LumenColors.faint),
                  ),
                ),
              ),
            Positioned.fromRect(
              rect: rect,
              child: Opacity(
                opacity: fade.clamp(0.0, 1.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: LumenColors.ink.withValues(
                      alpha: 0.35 + 0.5 * docked,
                    ),
                    borderRadius: BorderRadius.circular(6 + 4 * docked),
                    border: Border.all(
                      color: LumenColors.paper.withValues(
                        alpha: 0.12 + 0.5 * docked,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(2 + 1 * docked),
                    child: RepaintBoundary(
                      child: JevMosaicView(
                        grid: grid,
                        mode: mode,
                        columns: columns,
                        rows: rows,
                        animate:
                            live &&
                            !_reduce &&
                            widget.prefs.effects == RunEffects.full,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tags(RunSession session, JevMoment? moment, bool live) {
    final done = session.status == RunStatus.done;
    final headDone = session.jevStage(JevStageId.head).done;
    // No "Refinado", entre a primeira escolha e a revisão o backbone pensa de novo.
    final revising = live && session.jevRevising;
    final words = JevWords(session, context.l10n);
    final left = switch (moment) {
      JevLayerMoment(:final snapshot) =>
        context.l10n
            .layerTag(
              live ? words.l10n.thinkingTagPrefix : '',
              snapshot.layer,
              session.jevBackboneLayers,
            )
            .toUpperCase(),
      JevCodesMoment() when revising => context.l10n.reviewPassTag(
        session.jevPass,
      ),
      JevCodesMoment(:final grid, :final pass) =>
        live && !headDone
            ? words.deciding
            : words.decided(
                grid,
                name: jevCodesName(session, pass, context.l10n),
              ),
      JevFrameMoment(:final snapshot) =>
        live && done
            ? words.finished(
                session.result?.width ?? session.width,
                session.result?.height ?? session.height,
              )
            : words.frameTag(
                snapshot.layer,
                session.jevDecoderLayers,
                live: live,
              ),
      null => switch (session.jevCurrentStage) {
        JevStageId.text => words.readingTag,
        _ => null,
      },
    };
    final color = switch (moment) {
      JevLayerMoment() => _thinkColor,
      JevCodesMoment() => revising ? _thinkColor : _decideColor,
      JevFrameMoment() => _paintColor,
      null => LumenColors.cyan,
    };
    return Stack(
      children: [
        if (left != null)
          Positioned(
            left: LumenSpace.x2,
            top: LumenSpace.x2,
            child: _StageTag(left, dot: color),
          ),
        if (session.simulated)
          Positioned(
            right: LumenSpace.x2,
            top: LumenSpace.x2,
            child: _StageTag(context.l10n.simulation),
          ),
      ],
    );
  }
}

/// Como a tela chama os códigos de uma passada: "CÓDIGOS" quando a geração tem uma só; no
/// "Refinado", "1ª ESCOLHA" e "REVISÃO".
String jevCodesName(
  RunSession session,
  int pass, [
  AppLocalizations? translations,
]) {
  final l10n = translations ?? portugueseCopy;
  return session.jevPasses < 2
      ? l10n.codesTag
      : (pass < 2 ? l10n.firstPickTag : l10n.revisionTag);
}

/// Como o mosaico lê os valores de cada célula: mudança (camadas), confiança (códigos) ou nada.
enum JevMosaicMode { activity, confidence, placeholder }

/// O mosaico 16 × 8 (24 × 18 num efeito animado). Cada evento novo dispara uma transição curta
/// (até 240 ms) do mosaico anterior para o novo: cores e contornos no backbone; nos códigos, as
/// células encaixam no lugar em onda da esquerda para a direita. Parado entre um evento e outro.
class JevMosaicView extends StatefulWidget {
  const JevMosaicView({
    super.key,
    required this.grid,
    this.mode = JevMosaicMode.activity,
    this.animate = true,
    this.columns = 16,
    this.rows = 8,
  });

  final JevGrid? grid;
  final JevMosaicMode mode;
  final bool animate;

  /// A grade enquanto não há [grid]: a do primeiro evento que vai chegar.
  final int columns;
  final int rows;

  @override
  State<JevMosaicView> createState() => _JevMosaicViewState();
}

class _JevMosaicViewState extends State<JevMosaicView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: _layerTransition,
    value: 1,
  );
  JevGrid? _from;
  JevMosaicMode _fromMode = JevMosaicMode.placeholder;

  @override
  void didUpdateWidget(JevMosaicView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.grid, oldWidget.grid) &&
        widget.mode == oldWidget.mode) {
      return;
    }
    if (!widget.animate) {
      _from = null;
      _t.value = 1;
      return;
    }
    _from = oldWidget.grid;
    _fromMode = oldWidget.mode;
    // Os códigos encaixam em onda: um pouco mais longo que a troca de camada.
    _t.duration = Duration(
      milliseconds:
          widget.mode == JevMosaicMode.confidence &&
              oldWidget.mode != JevMosaicMode.confidence
          ? 240
          : _layerTransition.inMilliseconds,
    );
    _t.forward(from: 0);
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.infinite,
    painter: _MosaicPainter(
      grid: widget.grid,
      mode: widget.mode,
      from: _from,
      fromMode: _fromMode,
      t: _t,
      emptyColumns: widget.columns,
      emptyRows: widget.rows,
    ),
  );
}

class _MosaicPainter extends CustomPainter {
  _MosaicPainter({
    required this.grid,
    required this.mode,
    required this.from,
    required this.fromMode,
    required this.t,
    this.emptyColumns = 16,
    this.emptyRows = 8,
  }) : super(repaint: t);

  final JevGrid? grid;
  final JevMosaicMode mode;
  final JevGrid? from;
  final JevMosaicMode fromMode;
  final Animation<double> t;
  final int emptyColumns;
  final int emptyRows;

  static const _placeholder = LumenColors.raised;

  @override
  void paint(Canvas canvas, Size size) {
    final columns = grid?.width ?? emptyColumns;
    final rows = grid?.height ?? emptyRows;
    if (size.isEmpty || columns <= 0 || rows <= 0) return;
    final cellW = size.width / columns;
    final cellH = size.height / rows;
    final gap = math.max(1.0, math.min(cellW, cellH) * 0.1);
    final radius = Radius.circular(math.min(cellW, cellH) * 0.2);
    final progress = t.value;
    final source = from;
    final sameShape =
        source != null && source.width == columns && source.height == rows;
    final fill = Paint()..isAntiAlias = true;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, gap * 0.9);
    final snapping =
        mode == JevMosaicMode.confidence &&
        fromMode != JevMosaicMode.confidence;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final cell = row * columns + column;
        // Onda da esquerda para a direita nos códigos; troca simultânea nas camadas.
        final delay = snapping ? column / math.max(1, columns - 1) * 0.45 : 0.0;
        final local = ((progress - delay) / (1 - delay)).clamp(0.0, 1.0);
        final e = LumenCurves.easeOut.transform(local);
        final to = _cellColor(grid, cell, mode);
        final before = sameShape
            ? _cellColor(source, cell, fromMode)
            : _placeholder;
        final color = progress >= 1 ? to : Color.lerp(before, to, e)!;
        final scale = snapping ? 0.55 + 0.45 * e : 1.0;
        final rect = Rect.fromLTWH(
          column * cellW + gap / 2,
          row * cellH + gap / 2,
          cellW - gap,
          cellH - gap,
        );
        final shown = scale == 1.0
            ? rect
            : Rect.fromCenter(
                center: rect.center,
                width: rect.width * scale,
                height: rect.height * scale,
              );
        canvas.drawRRect(
          RRect.fromRectAndRadius(shown, radius),
          fill..color = color,
        );
        // O contorno das camadas: aceso na medida do quanto a célula mudou.
        if (mode == JevMosaicMode.activity && grid != null) {
          final now = grid!.values[cell];
          final was = sameShape && fromMode == JevMosaicMode.activity
              ? source.values[cell]
              : now;
          final activity = (was + (now - was) * e).clamp(0.0, 1.0);
          if (activity > 0.04) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                shown.deflate(ring.strokeWidth / 2),
                radius,
              ),
              ring..color = LumenColors.paper.withValues(alpha: 0.9 * activity),
            );
          }
        }
      }
    }
  }

  static Color _cellColor(JevGrid? grid, int cell, JevMosaicMode mode) {
    if (grid == null || mode == JevMosaicMode.placeholder) return _placeholder;
    final r = grid.rgb[cell * 3].clamp(0.0, 1.0);
    final g = grid.rgb[cell * 3 + 1].clamp(0.0, 1.0);
    final b = grid.rgb[cell * 3 + 2].clamp(0.0, 1.0);
    final color = Color.fromARGB(
      255,
      (r * 255).round(),
      (g * 255).round(),
      (b * 255).round(),
    );
    if (mode != JevMosaicMode.confidence) return color;
    // Confiança baixa apaga a célula em direção ao fundo; alta, cor cheia.
    final confidence = grid.values[cell].clamp(0.0, 1.0);
    return Color.lerp(LumenColors.ink, color, 0.25 + 0.75 * confidence)!;
  }

  @override
  bool shouldRepaint(_MosaicPainter oldDelegate) =>
      !identical(oldDelegate.grid, grid) ||
      !identical(oldDelegate.from, from) ||
      oldDelegate.mode != mode ||
      oldDelegate.emptyColumns != emptyColumns ||
      oldDelegate.emptyRows != emptyRows;
}

/// A trilha da passada: 32 marcas do backbone, uma dos códigos (duas no "Refinado": a primeira
/// escolha e a revisão), uma por quadro do decodificador.
///
/// A altura de cada marca do backbone é o quanto aquela camada mudou o mosaico (a média do
/// contorno): alta no meio, baixa quando os tokens assentam. A dos códigos é a confiança média, e
/// a de cada quadro, o detalhe que ele já tem (o tamanho do JPEG). Arrastar o dedo revê o ponto
/// sob ele, com um clique háptico a cada marca; durante a geração só o que já aconteceu responde.
class JevLayerRail extends StatefulWidget {
  const JevLayerRail({
    super.key,
    required this.session,
    required this.position,
  });

  final RunSession session;
  final ValueNotifier<int?> position;

  @override
  State<JevLayerRail> createState() => _JevLayerRailState();
}

class _JevLayerRailState extends State<JevLayerRail>
    with SingleTickerProviderStateMixin {
  // Criado no initState pelo mesmo motivo do palco: lido só no layout, ele podia nascer no dispose.
  late final AnimationController _fill;
  late final Animation<double> _fillCurve;
  int _filled = 0;

  @override
  void initState() {
    super.initState();
    _fill = AnimationController(
      vsync: this,
      duration: _layerTransition,
      value: 1,
    );
    _fillCurve = CurvedAnimation(parent: _fill, curve: LumenCurves.easeOut);
    _filled = widget.session.jevLatestPosition;
    widget.session.jevChanged.addListener(_onEvent);
    widget.session.statusChanged.addListener(_onEvent);
    widget.position.addListener(_onEvent);
  }

  @override
  void didUpdateWidget(JevLayerRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session.jevChanged.removeListener(_onEvent);
      oldWidget.session.statusChanged.removeListener(_onEvent);
      widget.session.jevChanged.addListener(_onEvent);
      widget.session.statusChanged.addListener(_onEvent);
      _filled = widget.session.jevLatestPosition;
      _fill.value = 1;
    }
    if (!identical(oldWidget.position, widget.position)) {
      oldWidget.position.removeListener(_onEvent);
      widget.position.addListener(_onEvent);
    }
  }

  @override
  void dispose() {
    widget.session.jevChanged.removeListener(_onEvent);
    widget.session.statusChanged.removeListener(_onEvent);
    widget.position.removeListener(_onEvent);
    _fill.dispose();
    super.dispose();
  }

  void _onEvent() {
    if (!mounted) return;
    final latest = widget.session.jevLatestPosition;
    if (latest > _filled) {
      _filled = latest;
      if (reduceMotionOf(context)) {
        _fill.value = 1;
      } else {
        _fill.forward(from: 0);
      }
    }
    setState(() {});
  }

  void _scrub(double x, double width) {
    final position = _JevRailLayout(widget.session, width).positionAt(x);
    // Só dá para rever o que já aconteceu.
    final reachable =
        position != null && widget.session.jevMomentAt(position) != null;
    if (!reachable || position == widget.position.value) return;
    widget.position.value = position;
    HapticFeedback.selectionClick();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final viewing = widget.position.value;
    final text = Theme.of(context).textTheme;
    final label = _status(context, session, viewing);
    final words = JevWords(session, context.l10n);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: context.l10n.runTimeline(label),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final layout = _JevRailLayout(session, width);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) =>
                        _scrub(details.localPosition.dx, width),
                    onHorizontalDragStart: (details) =>
                        _scrub(details.localPosition.dx, width),
                    onHorizontalDragUpdate: (details) =>
                        _scrub(details.localPosition.dx, width),
                    child: RepaintBoundary(
                      child: SizedBox(
                        height: 34,
                        child: CustomPaint(
                          painter: _JevRailPainter(
                            session: session,
                            viewing: viewing,
                            fill: _fillCurve,
                            filled: _filled,
                            width: width,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 14,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: 0,
                          child: _SegmentLabel(
                            context.l10n.thinkTag,
                            _thinkColor,
                          ),
                        ),
                        Positioned(
                          right: width - layout.headRight,
                          child: _SegmentLabel(
                            context.l10n.decideTag,
                            _decideColor,
                          ),
                        ),
                        Positioned(
                          left: layout.decodeLeft,
                          child: _SegmentLabel(words.paintSegment, _paintColor),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: LumenSpace.x1),
        Row(
          children: [
            Expanded(
              child: Text(
                _legend(context, session, viewing),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(
                  color: LumenColors.faint,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            if (viewing != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  widget.position.value = null;
                  HapticFeedback.selectionClick();
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: LumenSpace.x2),
                  child: Text(
                    session.isRunning
                        ? context.l10n.backToLive
                        : context.l10n.backToEnd,
                    style: text.labelSmall?.copyWith(
                      color: LumenColors.acid,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              )
            else
              Text(
                label,
                style: text.labelSmall?.copyWith(
                  color: LumenColors.muted,
                  letterSpacing: 0.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ],
    );
  }

  static String _status(
    BuildContext context,
    RunSession session,
    int? viewing,
  ) {
    final words = JevWords(session, context.l10n);
    if (viewing != null) {
      return switch (session.jevMomentAt(viewing)) {
        JevLayerMoment(:final snapshot) => context.l10n.reviewLayer(
          snapshot.layer,
          session.jevBackboneLayers,
        ),
        JevCodesMoment(:final pass) =>
          words.animated || session.jevPasses < 2
              ? words.reviewingCodes
              : context.l10n.reviewPick(pass),
        // No GIF, o número do quadro no laço inteiro (o motor manda um a cada décimo).
        JevFrameMoment(:final index, :final snapshot) =>
          words.animated
              ? context.l10n.reviewFrame(
                  snapshot.layer,
                  session.jevDecoderLayers,
                )
              : context.l10n.reviewFrameIndex(index, session.jevFrameSlots),
        null => '',
      };
    }
    if (!session.isRunning) {
      // Curto de propósito: divide a linha com a legenda das alturas, que não pode ser cortada
      // (a 384 dp cabem uns 23 caracteres aqui). No "Refinado" as passadas entram no lugar das
      // camadas, que a trilha já mostra.
      final frames = words.animated
          ? session.jevDecoderLayers
          : session.jevFrames.length;
      return session.status == RunStatus.done
          ? [
              session.jevCodesByPass.length > 1
                  ? context.l10n.passCount(session.jevCodesByPass.length)
                  : words.layersDone(session.jevBackboneLayers),
              context.l10n.frameCount(frames),
            ].join(' · ')
          : context.l10n.layerCountProgress(
              session.jevLayers.length,
              session.jevBackboneLayers,
            );
    }
    if (session.jevRevising) {
      // A passada de revisão não manda camadas: o que há para dizer é que o modelo pensa de novo
      // (a etiqueta do palco diz qual passada é).
      return session.jevCurrentStage == JevStageId.head
          ? context.l10n.choosingAgain
          : context.l10n.thinkingAgain;
    }
    return switch (session.jevCurrentStage) {
      null => context.l10n.waitingForModel,
      JevStageId.text => words.readingStatus,
      JevStageId.backbone => context.l10n.layerNumber(
        session.jevLayers.length,
        session.jevBackboneLayers,
      ),
      JevStageId.head => words.decidingStatus,
      JevStageId.decode when words.animated =>
        session.jevFrames.isEmpty
            ? context.l10n.animatingLower
            : context.l10n.lastFrameNumber(
                session.jevFrames.last.layer,
                session.jevDecoderLayers,
              ),
      JevStageId.decode => context.l10n.frameNumber(
        session.jevFrames.length,
        session.jevFrameSlots,
      ),
    };
  }

  /// O que a marca sob o dedo diz, ou a legenda das alturas.
  static String _legend(
    BuildContext context,
    RunSession session,
    int? viewing,
  ) {
    final words = JevWords(session, context.l10n);
    if (viewing != null) {
      return switch (session.jevMomentAt(viewing)) {
        JevLayerMoment(:final snapshot) => context.l10n.frameChange(
          formatSeconds(snapshot.seconds * 1000),
          (snapshot.grid.meanValue * 100).round(),
        ),
        JevCodesMoment(:final grid, :final pass) => [
          words.codesLegend(grid),
          // A revisão: quantos dos códigos da primeira escolha ela trocou.
          if (session.jevChangedIn(pass) case final int changed)
            context.l10n.codesChanged(changed, grid.cells),
        ].join(' · '),
        JevFrameMoment(:final snapshot) =>
          '${formatSeconds(snapshot.seconds * 1000)} · ${words.frameLegend(snapshot.layer, session.jevDecoderLayers)}',
        null => '',
      };
    }
    return words.heightLegend;
  }
}

class _SegmentLabel extends StatelessWidget {
  const _SegmentLabel(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      color: color.withValues(alpha: 0.8),
      fontSize: 9,
      letterSpacing: 0.6,
      height: 1.2,
    ),
  );
}

/// Onde cada marca fica na largura da trilha: as do backbone, as dos códigos (largura dupla, uma
/// por passada) e as dos quadros, com uma folga entre os três trechos. A pintura e o toque usam a
/// mesma conta.
class _JevRailLayout {
  _JevRailLayout(RunSession session, this.width)
    : layers = session.jevBackboneLayers,
      passes = session.jevPasses,
      frames = session.jevFrameSlots {
    unit = (width - _gap * 2) / (layers + 2 * passes + frames);
  }

  static const _gap = 8.0;
  final double width;
  final int layers;
  final int passes;
  final int frames;
  late final double unit;

  double get headLeft => layers * unit + _gap;
  double get headRight => headLeft + unit * 2 * passes;
  double get decodeLeft => headRight + _gap;

  /// Retângulo horizontal (esquerda, largura) da posição [position], a partir de 1.
  (double, double) slot(int position) {
    if (position <= layers) return ((position - 1) * unit, unit);
    if (position <= layers + passes) {
      return (headLeft + (position - layers - 1) * unit * 2, unit * 2);
    }
    return (decodeLeft + (position - layers - passes - 1) * unit, unit);
  }

  int? positionAt(double x) {
    if (width <= 0 || unit <= 0) return null;
    if (x < headLeft - _gap / 2) {
      return (x / unit).floor().clamp(0, layers - 1) + 1;
    }
    if (x < decodeLeft - _gap / 2) {
      return ((x - headLeft) / (unit * 2)).floor().clamp(0, passes - 1) +
          layers +
          1;
    }
    return ((x - decodeLeft) / unit).floor().clamp(0, frames - 1) +
        layers +
        passes +
        1;
  }
}

class _JevRailPainter extends CustomPainter {
  _JevRailPainter({
    required this.session,
    required this.viewing,
    required this.fill,
    required this.filled,
    required this.width,
  }) : super(repaint: fill);

  final RunSession session;
  final int? viewing;
  final Animation<double> fill;
  final int filled;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final layout = _JevRailLayout(session, size.width);
    if (layout.unit <= 0) return;
    const minHeight = 5.0;
    final track = size.height;
    final barInset = math.min(1.5, layout.unit * 0.25);
    final pending = Paint()..color = LumenColors.line;
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    // A escala vem das camadas depois da primeira: a primeira compara os tokens com o
    // embedding de onde partiram e pode mudar tudo de uma vez, achatando o resto da curva. Ela
    // fica cortada no topo.
    var maxActivity = 0.0;
    for (final layer in session.jevLayers) {
      if (layer.layer == 1 && session.jevLayers.length > 1) continue;
      maxActivity = math.max(maxActivity, layer.grid.meanValue);
    }
    var maxFrame = 0;
    for (final frame in session.jevFrames) {
      maxFrame = math.max(maxFrame, frame.jpeg.length);
    }
    final next = session.isRunning ? session.jevLatestPosition + 1 : -1;

    void bar(int position, double ratio, Color color, bool done) {
      final (left, slotWidth) = layout.slot(position);
      final grow = done && position == filled
          ? fill.value.clamp(0.0, 1.2)
          : 1.0;
      final target = minHeight + (track - minHeight) * ratio.clamp(0.0, 1.0);
      final height = done ? minHeight + (target - minHeight) * grow : minHeight;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          left + barInset / 2,
          track - height,
          math.max(1.0, slotWidth - barInset),
          height,
        ),
        const Radius.circular(1.5),
      );
      canvas.drawRRect(rect, done ? (Paint()..color = color) : pending);
      if (!done && position == next) {
        canvas.drawRRect(rect, outline..color = color);
      }
      if (position == viewing) {
        canvas.drawRRect(rect.inflate(2), outline..color = LumenColors.paper);
      }
    }

    final byLayer = {for (final layer in session.jevLayers) layer.layer: layer};
    for (var layer = 1; layer <= layout.layers; layer++) {
      final snapshot = byLayer[layer];
      bar(
        layer,
        snapshot == null || maxActivity <= 0
            ? 0
            : snapshot.grid.meanValue / maxActivity,
        _thinkColor,
        snapshot != null,
      );
    }
    // Uma marca por passada de decisão: a primeira escolha e, no "Refinado", a revisão.
    for (var pass = 1; pass <= layout.passes; pass++) {
      final codes = pass <= session.jevCodesByPass.length
          ? session.jevCodesByPass[pass - 1]
          : null;
      bar(
        layout.layers + pass,
        codes?.meanValue ?? 0,
        _decideColor,
        codes != null,
      );
    }
    for (var index = 1; index <= layout.frames; index++) {
      final frame = index <= session.jevFrames.length
          ? session.jevFrames[index - 1]
          : null;
      bar(
        layout.layers + layout.passes + index,
        frame == null || maxFrame <= 0 ? 0 : frame.jpeg.length / maxFrame,
        _paintColor,
        frame != null,
      );
    }
  }

  @override
  bool shouldRepaint(_JevRailPainter oldDelegate) => true;
}

/// A linha de etapas da passada: Carregar › Texto › Pensar › Decidir › Pintar › Salvar (num
/// efeito animado, Foto no lugar de Texto e Animar no de Pintar), com os segundos que o motor
/// mediu em cada uma. Pronta, vira a barra empilhada com a legenda.
class JevStageTimeline extends StatelessWidget {
  const JevStageTimeline({super.key, required this.session});

  final RunSession session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        session.stagesChanged,
        session.statusChanged,
      ]),
      builder: (context, _) {
        final parts = _parts(context, session);
        final summary = session.status == RunStatus.done;
        return AnimatedSwitcher(
          duration: reduceMotionOf(context)
              ? Duration.zero
              : LumenDurations.enter,
          switchInCurve: LumenCurves.easeOut,
          switchOutCurve: LumenCurves.easeOut,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.centerLeft,
            children: [...previous, if (current != null) current],
          ),
          child: summary
              ? _JevStageBar(key: const ValueKey('bar'), parts: parts)
              : _JevStageRow(
                  key: const ValueKey('row'),
                  parts: parts,
                  running: session.isRunning,
                ),
        );
      },
    );
  }

  static List<_Part> _parts(BuildContext context, RunSession session) {
    final load = session.stage(RunStageId.load);
    final save = session.stage(RunStageId.save);
    final current = session.jevCurrentStage;
    final words = JevWords(session, context.l10n);
    _Part jev(JevStageId id, String label, Color color) {
      final span = session.jevStage(id);
      final seconds = span.seconds;
      return _Part(
        label,
        color,
        ms: seconds == null ? null : (seconds * 1000).round(),
        started: span.started,
        done: span.done,
        active: span.started && !span.done && current == id,
      );
    }

    final loadMs = load.durationMs;
    final saveMs = save.durationMs;
    return [
      _Part(
        context.l10n.load,
        LumenColors.faint,
        ms: loadMs,
        started: load.started,
        done: load.done || current != null,
        active: current == null && session.isRunning,
      ),
      jev(JevStageId.text, words.textStage, LumenColors.cyan),
      jev(JevStageId.backbone, context.l10n.think, _thinkColor),
      jev(JevStageId.head, context.l10n.decide, _decideColor),
      jev(JevStageId.decode, words.paintStage, _paintColor),
      _Part(
        context.l10n.save,
        LumenColors.muted,
        ms: saveMs,
        started: save.started,
        done: save.done,
        active: save.started && !save.done && session.isRunning,
      ),
    ];
  }
}

class _Part {
  const _Part(
    this.label,
    this.color, {
    required this.ms,
    required this.started,
    required this.done,
    required this.active,
  });

  final String label;
  final Color color;
  final int? ms;
  final bool started;
  final bool done;
  final bool active;
}

class _JevStageRow extends StatelessWidget {
  const _JevStageRow({super.key, required this.parts, required this.running});

  final List<_Part> parts;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    for (final part in parts) {
      if (spans.isNotEmpty) {
        spans.add(
          const TextSpan(
            text: '  ›  ',
            style: TextStyle(color: LumenColors.line),
          ),
        );
      }
      final active = running && part.active;
      final ms = part.ms;
      spans.add(
        TextSpan(
          text: !active && part.done && ms != null && ms >= 50
              ? '${part.label} ${formatSeconds(ms)}'
              : part.label,
          style: TextStyle(
            color: active
                ? part.color
                : part.done
                ? LumenColors.muted
                : LumenColors.faint,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      );
    }
    return SizedBox(
      height: 20,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text.rich(
          TextSpan(children: spans),
          maxLines: 1,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _JevStageBar extends StatelessWidget {
  const _JevStageBar({super.key, required this.parts});

  final List<_Part> parts;

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final part in parts)
        if ((part.ms ?? 0) >= 50) part,
    ];
    final total = shown.fold<int>(0, (sum, part) => sum + part.ms!);
    if (total <= 0) return const SizedBox(height: 20);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: LumenRadius.pillAll,
          child: SizedBox(
            height: 6,
            child: Row(
              children: [
                for (final part in shown)
                  Expanded(
                    flex: part.ms!.clamp(total ~/ 60 + 1, total),
                    child: ColoredBox(
                      color: part.color,
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: LumenSpace.x2),
        Wrap(
          spacing: LumenSpace.x3,
          runSpacing: LumenSpace.x1,
          children: [
            for (final part in shown)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: part.color,
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox(width: 6, height: 6),
                  ),
                  const SizedBox(width: LumenSpace.x1),
                  Text(
                    '${part.label.toLowerCase()} ${formatSeconds(part.ms!)}',
                    style: text.labelSmall?.copyWith(
                      color: LumenColors.muted,
                      letterSpacing: 0.2,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// As leituras do Jeveration: onde a passada está, quanto o mosaico ainda muda, quão segura a
/// cabeça ficou, e o aparelho (CPU e memória). Pronta, viram o resumo. Trocam secas, a cada
/// evento.
class JevReadings extends StatelessWidget {
  const JevReadings({super.key, required this.session});

  final RunSession session;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        session.jevChanged,
        session.telemetryChanged,
        session.statusChanged,
      ]),
      builder: (context, _) {
        final readings = _readings(context, session);
        return LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 300 ? 3 : 2;
            const gap = LumenSpace.x2;
            final width =
                ((constraints.maxWidth - gap * (columns - 1)) / columns)
                    .floorToDouble();
            return Wrap(
              spacing: gap,
              runSpacing: LumenSpace.x3,
              children: [
                for (final (label, value) in readings)
                  SizedBox(
                    width: width,
                    child: _ReadingTile(label: label, value: value),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  static List<(String, String)> _readings(
    BuildContext context,
    RunSession session,
  ) {
    final telemetry = session.lastTelemetry;
    final cpuTotal = telemetry?.cpuCoresTotal ?? 0;
    final byPass = session.jevCodesByPass;
    final lastLayer = session.jevLayers.isEmpty ? null : session.jevLayers.last;
    // No "Refinado", a confiança de antes e a de depois da revisão.
    final confidence = byPass.isEmpty
        ? '—'
        : [
            for (final grid in byPass) '${(grid.meanValue * 100).round()}%',
          ].join(' → ');
    // Num efeito animado não há confiança (a leitura densa é contínua): no lugar dela, as
    // consultas ao vivo e os quadros do GIF no fim.
    final words = JevWords(session, context.l10n);
    if (session.status == RunStatus.done) {
      // Os mesmos números da legenda das etapas logo acima: pensar é o backbone, sem a cabeça.
      final think = session.jevStage(JevStageId.backbone).seconds;
      final paint = session.jevStage(JevStageId.decode).seconds;
      final used = session.memoryUsedMb;
      final peak = session.result?.peakMemoryMb ?? telemetry?.peakPssMb ?? 0;
      return [
        (
          'total',
          session.result == null
              ? '—'
              : formatSeconds(session.result!.elapsedMs),
        ),
        (
          context.l10n.thinkLower,
          think == null ? '—' : formatSeconds(think * 1000),
        ),
        (words.paintReading, paint == null ? '—' : formatSeconds(paint * 1000)),
        if (words.animated)
          (context.l10n.framesLower, '${session.jevDecoderLayers}')
        else
          (context.l10n.confidenceLower, confidence),
        (
          context.l10n.cpuPeak,
          cpuTotal > 0
              ? '${formatDecimal(telemetry!.cpuPeakCores)}/$cpuTotal'
              : '—',
        ),
        (
          used != null ? context.l10n.ramUsed : context.l10n.enginePeak,
          used != null
              ? formatMegabytes(used)
              : (peak > 0 ? formatMegabytes(peak) : '—'),
        ),
      ];
    }
    return [
      (
        context.l10n.layer,
        '${session.jevLayers.length}/${session.jevBackboneLayers}',
      ),
      // Com mais de uma passada, em qual ela está vale mais que o quanto a última camada mudou.
      if (session.jevPasses > 1)
        (
          context.l10n.pass,
          '${session.jevPass.clamp(1, session.jevPasses)}/${session.jevPasses}',
        )
      else
        (
          context.l10n.change,
          lastLayer == null
              ? '—'
              : '${(lastLayer.grid.meanValue * 100).round()}%',
        ),
      if (words.animated)
        (context.l10n.queries, '${words.columns * words.rows}')
      else
        (context.l10n.confidenceLower, confidence),
      (
        words.framesLabel,
        '${session.jevFrames.length}/${session.jevFrameSlots}',
      ),
      (
        'CPU',
        cpuTotal > 0 ? '${formatDecimal(telemetry!.cpuCores)}/$cpuTotal' : '—',
      ),
      (
        context.l10n.freeRam,
        (telemetry?.memoryAvailableMb ?? 0) > 0
            ? formatMegabytes(telemetry!.memoryAvailableMb)
            : '—',
      ),
    ];
  }
}

class _ReadingTile extends StatelessWidget {
  const _ReadingTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label: $value',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label.toUpperCase(),
                maxLines: 1,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: LumenColors.faint,
                ),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: LumenColors.paper,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StageTag extends StatelessWidget {
  const _StageTag(this.text, {this.dot});

  final String text;
  final Color? dot;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: LumenColors.ink.withValues(alpha: 0.78),
      borderRadius: LumenRadius.pillAll,
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: LumenSpace.x2,
        vertical: 3,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null) ...[
            DecoratedBox(
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              child: const SizedBox(width: 5, height: 5),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            text,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: LumenColors.paper,
              fontSize: 9.5,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Antes do primeiro evento: o que está acontecendo, parado. O relógio do cabeçalho é o sinal de
/// vida.
class _Waiting extends StatelessWidget {
  const _Waiting({required this.session});

  final RunSession session;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(LumenSpace.x6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.grid_view_rounded,
              color: LumenColors.line,
              size: 34,
            ),
            const SizedBox(height: LumenSpace.x2),
            Text(
              session.isRunning
                  ? context.l10n.loadingModel
                  : context.l10n.noRunData,
              style: text.bodySmall,
            ),
            const SizedBox(height: LumenSpace.x1),
            Text(
              session.jevPasses > 1
                  ? context.l10n.twoPassExplanation
                  : JevWords(session, context.l10n).outline,
              textAlign: TextAlign.center,
              style: text.bodySmall?.copyWith(color: LumenColors.faint),
            ),
          ],
        ),
      ),
    );
  }
}

/// A primeira geração prepara arquivos derivados dos pesos: pode levar minutos, e a tela diz
/// quanto falta a cada evento (a barra é determinada e não anima sozinha).
class _Converting extends StatelessWidget {
  const _Converting({required this.event});

  final JevConvertEvent event;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final percent = (event.fraction * 100).round();
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(LumenSpace.x6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.l10n.preparingWeights, style: text.bodyMedium),
            const SizedBox(height: LumenSpace.x1),
            Text(
              '${event.file} · $percent%',
              style: text.bodySmall?.copyWith(
                color: LumenColors.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: LumenSpace.x3),
            ClipRRect(
              borderRadius: LumenRadius.pillAll,
              child: SizedBox(
                height: 4,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: event.fraction,
                    child: const ColoredBox(
                      color: LumenColors.acid,
                      child: SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: LumenSpace.x2),
            Text(
              context.l10n.prepareOnce,
              textAlign: TextAlign.center,
              style: text.bodySmall?.copyWith(color: LumenColors.faint),
            ),
          ],
        ),
      ),
    );
  }
}
