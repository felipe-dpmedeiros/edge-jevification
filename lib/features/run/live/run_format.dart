// Formatação dos números da tela de run, em português: vírgula decimal e unidades separadas.

/// `0:38`, `12:05`: relógio do tempo decorrido.
String formatClock(int milliseconds) {
  final total = (milliseconds / 1000).floor().clamp(0, 359999);
  final minutes = total ~/ 60;
  final seconds = total % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

/// `8,1 s` até um minuto e meio, relógio depois disso.
String formatSeconds(num milliseconds) {
  if (milliseconds >= 90000) return formatClock(milliseconds.round());
  final seconds = milliseconds / 1000;
  final digits = seconds >= 100 ? 0 : 1;
  return '${seconds.toStringAsFixed(digits).replaceAll('.', ',')} s';
}

/// `4,2 GB` ou `512 MB`.
String formatMegabytes(int megabytes) => megabytes >= 1024
    ? '${(megabytes / 1024).toStringAsFixed(1).replaceAll('.', ',')} GB'
    : '$megabytes MB';

/// `3,9`: um decimal com vírgula.
String formatDecimal(double value, {int digits = 1}) =>
    value.toStringAsFixed(digits).replaceAll('.', ',');
