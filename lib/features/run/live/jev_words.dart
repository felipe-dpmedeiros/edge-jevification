import '../../../core/engine/run_events.dart';
import '../../../core/engine/run_session.dart';
import '../../../l10n/localization.dart';

/// As palavras do palco do Jeveration para uma passada.
///
/// Numa geração ou edição, o backbone pensa nos 128 tokens de decisão, a cabeça escolhe 128
/// códigos e o decodificador pinta. Num efeito animado (Foto 3D, Foco, Luz) o que passa pelo
/// backbone são as 432 consultas densas (24 × 18, uma por pedaço da foto), a cabeça lê a
/// profundidade da foto (o relevo, na Luz) e o motor anima a foto quadro a quadro num GIF.
class JevWords {
  JevWords(RunSession session, [AppLocalizations? translations])
    : l10n = translations ?? portugueseCopy,
      animated = session.animates,
      relief = session.task == 'giflight',
      reused =
          session.animates &&
          (session.jevStage(JevStageId.decode).started ||
              session.jevFrames.isNotEmpty) &&
          !session.jevStage(JevStageId.backbone).started;

  /// O pedido é um efeito animado: sai um GIF.
  final bool animated;
  final AppLocalizations l10n;

  /// A Luz lê as normais da superfície (o relevo); a Foto 3D e o Foco, a profundidade.
  final bool relief;

  /// Outro efeito na mesma foto: o motor guardou o que a cabeça já tinha lido nela e foi direto
  /// aos quadros, sem camadas nem cabeça nesta passada.
  final bool reused;

  /// O que a cabeça lê num efeito animado, sem e com o artigo.
  String get _map => relief ? l10n.relief : l10n.depth;
  String get _theMap => relief ? l10n.theRelief : l10n.theDepth;

  /// A grade do mosaico antes do primeiro evento: os 128 tokens em 16 × 8, ou as 432 consultas
  /// densas em 24 × 18.
  int get columns => animated ? 24 : 16;
  int get rows => animated ? 18 : 8;

  // --- Etiquetas do palco --------------------------------------------------------------------

  String get readingTag =>
      animated ? l10n.readingPhotoTag : l10n.readingPromptTag;

  String get deciding => animated
      ? l10n.decidingMapTag(_map.toUpperCase())
      : l10n.decidingCodesTag;

  /// Os códigos de uma passada ([name]: "CÓDIGOS", ou "1ª ESCOLHA" e "REVISÃO" no modo "Refinado").
  String decided(JevGrid grid, {String? name}) => animated
      ? '${_map.toUpperCase()} · ${grid.width}×${grid.height}'
      : l10n.codesConfidenceTag(
          name ?? l10n.codesTag,
          (grid.meanValue * 100).round(),
        );

  String finished(int width, int height) => animated
      ? 'GIF · $width×$height'
      : l10n.imageDimensionsTag(width, height);

  /// O quadro do decodificador, ou o do GIF, em [index] de [count].
  String frameTag(int index, int count, {required bool live}) => animated
      ? l10n.frameTag(live ? l10n.animatingTagPrefix : '', index, count)
      : l10n.layerProgressTag(live ? l10n.paintingTagPrefix : '', index, count);

  // --- Legendas do mosaico -------------------------------------------------------------------

  String get layersCaption =>
      animated ? l10n.denseQueriesCaption : l10n.decisionTokensCaption;

  String get codesCaption => !animated
      ? l10n.chosenCodesCaption
      : relief
      ? l10n.reliefCaption
      : l10n.depthCaption;

  String get waitingCaption => !animated
      ? l10n.promptEntersModel
      : reused
      ? l10n.reusedPhotoCaption(_theMap)
      : l10n.photoEntersModel;

  /// Antes do primeiro evento, embaixo de "Carregando o modelo".
  String get outline =>
      animated ? l10n.animateOutline(_theMap) : l10n.singlePassOutline;

  // --- Trilha e etapas -----------------------------------------------------------------------

  /// O último trecho da trilha e da linha de etapas.
  String get paintSegment => animated ? l10n.animateTag : l10n.paintTag;
  String get paintStage => animated ? l10n.animate : l10n.paint;
  String get textStage => animated ? l10n.photo : l10n.textStage;

  String get readingStatus => animated ? l10n.readingPhoto : l10n.readingPrompt;
  String get decidingStatus =>
      animated ? l10n.readingMap(_theMap) : l10n.choosingCodes;
  String get reviewingCodes =>
      animated ? l10n.reviewingMap(_theMap) : l10n.reviewingCodes;

  String codesLegend(JevGrid grid) => !animated
      ? l10n.averageConfidence((grid.meanValue * 100).round())
      : relief
      ? l10n.surfaceQueryLegend(grid.width, grid.height)
      : l10n.depthQueryLegend(grid.width, grid.height);

  String frameLegend(int index, int count) => animated
      ? l10n.gifFrameLegend(index, count)
      : l10n.decoderLayerLegend(index);

  String get heightLegend =>
      animated ? l10n.heightReadLegend : l10n.heightConfidenceLegend;

  /// O começo do resumo da passada pronta: as camadas que pensaram, ou o mapa guardado.
  String layersDone(int layers) => !reused
      ? l10n.layerCount(layers)
      : relief
      ? l10n.reliefAlreadyRead
      : l10n.depthAlreadyRead;

  // --- Leituras ------------------------------------------------------------------------------

  /// O rótulo dos quadros nas leituras ao vivo e na linha compacta.
  String get framesLabel => animated ? l10n.framesLower : l10n.paintingLower;
  String get paintReading => animated ? 'animar' : 'pintar';

  /// A linha compacta depois que a cabeça decidiu.
  String codesLine(JevGrid grid) =>
      animated ? '$_map ${grid.width}×${grid.height}' : l10n.codes128;
}
