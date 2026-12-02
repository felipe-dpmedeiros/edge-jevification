/// Formatação de tamanhos e durações no texto do app.
/// Tamanho em português: vírgula decimal ("1,67 GB"), como no resto do texto do app.
String formatBytes(int bytes) {
  if (bytes >= 1000000000) {
    return '${(bytes / 1e9).toStringAsFixed(2).replaceAll('.', ',')} GB';
  }
  if (bytes >= 1000000) return '${(bytes / 1e6).toStringAsFixed(0)} MB';
  if (bytes >= 1000) return '${(bytes / 1e3).toStringAsFixed(0)} kB';
  return '$bytes B';
}

String formatDuration(int milliseconds) {
  if (milliseconds < 1000) return '$milliseconds ms';
  final seconds = milliseconds / 1000;
  if (seconds < 90) {
    return '${seconds.toStringAsFixed(seconds < 10 ? 1 : 0).replaceAll('.', ',')} s';
  }
  final minutes = (seconds / 60).floor();
  final rest = (seconds - minutes * 60).round();
  return '$minutes min ${rest.toString().padLeft(2, '0')} s';
}
