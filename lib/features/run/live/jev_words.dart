import '../../../core/engine/run_events.dart';
import '../../../core/engine/run_session.dart';

/// As palavras do palco do Jeveration para uma passada.
///
/// Numa geração ou edição, o backbone pensa nos 128 tokens de decisão, a cabeça escolhe 128
/// códigos e o decodificador pinta. Num efeito animado (Foto 3D, Foco, Luz) o que passa pelo
/// backbone são as 432 consultas densas (24 × 18, uma por pedaço da foto), a cabeça lê a
/// profundidade da foto (o relevo, na Luz) e o motor anima a foto quadro a quadro num GIF.
class JevWords {
  JevWords(RunSession session)
    : animated = session.animates,
      relief = session.task == 'giflight',
      reused =
          session.animates &&
          (session.jevStage(JevStageId.decode).started ||
              session.jevFrames.isNotEmpty) &&
          !session.jevStage(JevStageId.backbone).started;

  /// O pedido é um efeito animado: sai um GIF.
  final bool animated;

  /// A Luz lê as normais da superfície (o relevo); a Foto 3D e o Foco, a profundidade.
  final bool relief;

  /// Outro efeito na mesma foto: o motor guardou o que a cabeça já tinha lido nela e foi direto
  /// aos quadros, sem camadas nem cabeça nesta passada.
  final bool reused;

  /// O que a cabeça lê num efeito animado, sem e com o artigo.
  String get _map => relief ? 'relevo' : 'profundidade';
  String get _theMap => relief ? 'o relevo' : 'a profundidade';

  /// A grade do mosaico antes do primeiro evento: os 128 tokens em 16 × 8, ou as 432 consultas
  /// densas em 24 × 18.
  int get columns => animated ? 24 : 16;
  int get rows => animated ? 18 : 8;

  // --- Etiquetas do palco --------------------------------------------------------------------

  String get readingTag => animated ? 'LENDO A FOTO' : 'LENDO O PROMPT';

  String get deciding => animated
      ? 'DECIDINDO · ${_map.toUpperCase()}'
      : 'DECIDINDO · 128 CÓDIGOS';

  /// Os códigos de uma passada ([name]: "CÓDIGOS", ou "1ª ESCOLHA" e "REVISÃO" no modo "Refinado").
  String decided(JevGrid grid, {String name = 'CÓDIGOS'}) => animated
      ? '${_map.toUpperCase()} · ${grid.width}×${grid.height}'
      : '$name · CONFIANÇA ${(grid.meanValue * 100).round()}%';

  String finished(int width, int height) =>
      animated ? 'GIF · $width×$height' : 'IMAGEM · $width×$height';

  /// O quadro do decodificador, ou o do GIF, em [index] de [count].
  String frameTag(int index, int count, {required bool live}) => animated
      ? '${live ? 'ANIMANDO · ' : ''}QUADRO $index/$count'
      : '${live ? 'PINTANDO · ' : ''}CAMADA $index/$count';

  // --- Legendas do mosaico -------------------------------------------------------------------

  String get layersCaption => animated
      ? 'As 432 consultas densas, uma por pedaço da foto (24 × 18). Cor: o estado oculto de cada '
            'uma em 3 componentes principais. Contorno aceso: o quanto mudou nesta camada.'
      : 'Os 128 tokens de decisão, em 16 × 8. Cor: o estado oculto de cada um em 3 componentes '
            'principais. Contorno aceso: o quanto mudou nesta camada.';

  String get codesCaption => !animated
      ? 'Os 128 códigos que a cabeça escolheu no codebook. Brilho: a confiança em cada um.'
      : relief
      ? 'O relevo que a cabeça leu em cada pedaço da foto: a cor diz para onde a superfície olha.'
      : 'A profundidade que a cabeça leu em cada pedaço da foto: claro e quente é perto, escuro é longe.';

  String get waitingCaption => !animated
      ? 'O prompt entra no modelo junto com 128 tokens de decisão, ainda todos iguais.'
      : reused
      ? 'Esta foto já passou pelo modelo: o motor usa $_theMap que leu nela e vai direto aos quadros.'
      : 'A foto entra no modelo junto com 432 consultas, uma por pedaço dela.';

  /// Antes do primeiro evento, embaixo de "Carregando o modelo".
  String get outline => animated
      ? 'A foto entra com 432 consultas: 32 camadas pensam, a cabeça lê $_theMap e o motor anima a foto.'
      : 'Uma passada só: 32 camadas pensam, a cabeça escolhe 128 códigos, 24 camadas pintam.';

  // --- Trilha e etapas -----------------------------------------------------------------------

  /// O último trecho da trilha e da linha de etapas.
  String get paintSegment => animated ? 'ANIMAR' : 'PINTAR';
  String get paintStage => animated ? 'Animar' : 'Pintar';
  String get textStage => animated ? 'Foto' : 'Texto';

  String get readingStatus => animated ? 'lendo a foto' : 'lendo o prompt';
  String get decidingStatus =>
      animated ? 'lendo $_theMap' : 'escolhendo os códigos';
  String get reviewingCodes =>
      animated ? 'revendo $_theMap' : 'revendo os códigos';

  String codesLegend(JevGrid grid) => !animated
      ? 'confiança média ${(grid.meanValue * 100).round()}%'
      : relief
      ? '${grid.width} × ${grid.height} consultas · cor é a direção da superfície'
      : '${grid.width} × ${grid.height} consultas · claro é perto';

  String frameLegend(int index, int count) => animated
      ? 'quadro $index de $count do GIF'
      : 'camada $index do decodificador';

  String get heightLegend => animated
      ? 'altura: mudança · leitura · detalhe'
      : 'altura: mudança · confiança · detalhe';

  /// O começo do resumo da passada pronta: as camadas que pensaram, ou o mapa guardado.
  String layersDone(int layers) => !reused
      ? '$layers camadas'
      : relief
      ? 'relevo já lido'
      : 'profundidade já lida';

  // --- Leituras ------------------------------------------------------------------------------

  /// O rótulo dos quadros nas leituras ao vivo e na linha compacta.
  String get framesLabel => animated ? 'quadros' : 'pintura';
  String get paintReading => animated ? 'animar' : 'pintar';

  /// A linha compacta depois que a cabeça decidiu.
  String codesLine(JevGrid grid) =>
      animated ? '$_map ${grid.width}×${grid.height}' : '128 códigos';
}
