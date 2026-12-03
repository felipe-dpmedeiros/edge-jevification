import 'ai_host.dart';
import 'formatting.dart';

/// Tempo de cada etapa de uma geração, em texto. As etapas são as do Jeveration, medidas pelo worker
/// a partir dos eventos do motor: o texto, pensar e decidir (o backbone e a cabeça) e pintar (o
/// decodificador). Num efeito animado a primeira é ler a foto e a última, animar (fazer e gravar
/// os quadros do GIF).

String _seconds(int ms) => ms >= 90000
    ? formatDuration(ms)
    : '${(ms / 1000).toStringAsFixed(1).replaceAll('.', ',')} s';

String _gb(int megabytes) => megabytes >= 1024
    ? '${(megabytes / 1024).toStringAsFixed(1).replaceAll('.', ',')} GB'
    : '$megabytes MB';

/// Os nomes da primeira e da última etapa: ler o texto e pintar, ou ler a foto e animar.
(String, String) _ends(NativeImageResult result) =>
    result.isAnimated ? ('foto', 'animar') : ('texto', 'pintar');

bool _hasStages(NativeImageResult result) =>
    result.conditioningMs != null ||
    result.samplingMs != null ||
    result.decodeMs != null;

/// Uma linha para o cartão de resultado, ou `null` quando o motor não registrou as etapas (imagens
/// de uma versão anterior do app, por exemplo). Só entram as etapas que foram medidas.
String? timingSummaryLine(NativeImageResult result) {
  if (!_hasStages(result)) return null;
  final load = result.loadMs ?? 0;
  final conditioning = result.conditioningMs;
  final sampling = result.samplingMs;
  final decode = result.decodeMs;
  final (first, last) = _ends(result);
  return [
    // Contexto reaproveitado carrega em milissegundos: não merece espaço na linha.
    if (load >= 1000) 'carregar ${_seconds(load)}',
    if (conditioning != null) '$first ${_seconds(conditioning)}',
    if (sampling != null) 'pensar e decidir ${_seconds(sampling)}',
    if (decode != null) '$last ${_seconds(decode)}',
  ].join(' · ');
}

/// Relatório completo, para copiar e colar num diagnóstico.
String describeGenerationTimings(NativeImageResult result, {String? prompt}) {
  final lines = <String>[
    [
      result.model ?? result.modelId ?? 'modelo desconhecido',
      if (result.modelId != null && result.model != null) '(${result.modelId})',
    ].join(' '),
    [
      '${result.width}×${result.height}',
      if (result.isAnimated) 'GIF',
      if (result.steps != null)
        result.steps == 1 ? '1 passada' : '${result.steps} passadas',
      if (result.seed != null) 'semente ${result.seed}',
      result.backend,
    ].join(' · '),
    'total ${_seconds(result.elapsedMs)}',
  ];
  final load = result.loadMs;
  if (load != null) {
    final reused = result.contextReused == true
        ? ' (contexto reaproveitado)'
        : '';
    lines.add('  carregar ${_seconds(load)}$reused');
  }
  if (_hasStages(result)) {
    final conditioning = result.conditioningMs;
    final sampling = result.samplingMs;
    final decode = result.decodeMs;
    final (first, last) = _ends(result);
    if (conditioning != null) lines.add('  $first ${_seconds(conditioning)}');
    if (sampling != null) lines.add('  pensar e decidir ${_seconds(sampling)}');
    if (decode != null) lines.add('  $last ${_seconds(decode)}');
    final save = result.saveMs;
    if (save != null && save > 0) lines.add('  salvar ${_seconds(save)}');
  } else if (result.generateMs != null) {
    lines.add('  gerar ${_seconds(result.generateMs!)} (etapas não medidas)');
  }
  final peak = result.peakMemoryMb;
  if (peak != null && peak > 0) {
    lines.add('pico de memória do worker ${_gb(peak)}');
  }
  if (prompt != null && prompt.trim().isNotEmpty) {
    lines.add('prompt: ${prompt.trim()}');
  }
  return lines.join('\n');
}
