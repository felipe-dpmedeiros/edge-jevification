import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../catalog/model_card.dart';

/// Quanto uma geração deve levar, e de onde veio o número.
class PerfEstimate {
  const PerfEstimate({
    required this.seconds,
    required this.measured,
    this.samples = 0,
    this.peakMb,
  });

  final int seconds;

  /// Mediana de gerações feitas neste aparelho com o mesmo modelo, receita, tamanho e passos.
  /// Falso quando o número vem da referência do catálogo, ajustada por área e passos.
  final bool measured;
  final int samples;
  final int? peakMb;

  /// "~54 s", "~4 min 30 s": o que vai no botão Gerar e no seletor.
  String get short => formatEstimate(seconds);

  /// "~54 s neste aparelho" ou "~1 min · estimativa".
  String get label =>
      measured ? '$short neste aparelho' : '$short · estimativa';
}

String formatEstimate(int seconds) {
  if (seconds < 60) return '~${math.max(1, seconds)} s';
  final rounded = (seconds / 10).round() * 10;
  final minutes = rounded ~/ 60;
  final rest = rounded % 60;
  return rest == 0 ? '~$minutes min' : '~$minutes min $rest s';
}

/// Tempos medidos por aparelho, em `files/perf/image.json`. Cada geração concluída grava o tempo
/// total e o pico de memória sob a chave (cartão, receita, largura × altura, passos); o seletor e o
/// botão Gerar mostram a mediana das últimas. Sem medição, o número é a referência do catálogo.
class PerfStore {
  PerfStore._(this._file, this._records);

  /// Sem disco: testes e a prévia de desktop.
  PerfStore.memory() : _file = null, _records = {};

  static const keep = 9;

  final File? _file;
  final Map<String, List<Map<String, int>>> _records;
  Future<void> _writing = Future.value();

  static Future<PerfStore> load(String? filesDir) async {
    if (filesDir == null) return PerfStore.memory();
    final file = File(
      '$filesDir${Platform.pathSeparator}perf${Platform.pathSeparator}image.json',
    );
    final records = <String, List<Map<String, int>>>{};
    try {
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        final raw = json is Map ? json['records'] : null;
        if (raw is Map) {
          for (final entry in raw.entries) {
            final samples = entry.value;
            if (entry.key is! String || samples is! List) continue;
            records[entry.key as String] = [
              for (final sample in samples)
                if (sample is Map && sample['ms'] is num)
                  {
                    'ms': (sample['ms'] as num).toInt(),
                    if (sample['peakMb'] is num)
                      'peakMb': (sample['peakMb'] as num).toInt(),
                  },
            ];
          }
        }
      }
    } catch (_) {
      // Um arquivo corrompido só perde as medições: o app volta às estimativas.
    }
    return PerfStore._(file, records);
  }

  static String key({
    required String cardId,
    required String recipeId,
    required int width,
    required int height,
    required int steps,
    bool photo = false,
  }) => '$cardId|$recipeId|${width}x$height|$steps${photo ? '|photo' : ''}';

  void record({
    required String cardId,
    required String recipeId,
    required int width,
    required int height,
    required int steps,
    required int totalMs,
    int? peakMb,
    bool photo = false,
  }) {
    if (totalMs <= 0) return;
    final samples = _records.putIfAbsent(
      key(
        cardId: cardId,
        recipeId: recipeId,
        width: width,
        height: height,
        steps: steps,
        photo: photo,
      ),
      () => [],
    );
    samples.add({
      'ms': totalMs,
      if (peakMb != null && peakMb > 0) 'peakMb': peakMb,
    });
    while (samples.length > keep) {
      samples.removeAt(0);
    }
    _persist();
  }

  int sampleCount(String key) => _records[key]?.length ?? 0;

  void _persist() {
    final file = _file;
    if (file == null) return;
    final snapshot = jsonEncode({'version': 1, 'records': _records});
    _writing = _writing.then((_) async {
      try {
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(snapshot, flush: true);
        await temp.rename(file.path);
      } catch (_) {
        // Medição é conforto: falhar ao gravar não pode atrapalhar a geração.
      }
    });
  }

  /// Aguarda a gravação pendente (testes e saída do app).
  Future<void> flush() => _writing;

  /// A melhor estimativa para uma geração: medida aqui quando existe, senão a referência.
  PerfEstimate? estimate({
    required ModelCard card,
    required Recipe recipe,
    required int width,
    required int height,
    required int steps,
    bool photo = false,
  }) {
    final exact =
        _records[key(
          cardId: card.id,
          recipeId: recipe.id,
          width: width,
          height: height,
          steps: steps,
          photo: photo,
        )];
    if (exact != null && exact.isNotEmpty) {
      final times = exact.map((sample) => sample['ms']!).toList()..sort();
      final peaks =
          exact.map((sample) => sample['peakMb']).whereType<int>().toList()
            ..sort();
      return PerfEstimate(
        seconds: (_median(times) / 1000).round(),
        measured: true,
        samples: exact.length,
        peakMb: peaks.isEmpty ? null : _median(peaks),
      );
    }
    final reference = referenceSeconds(
      recipe: recipe,
      width: width,
      height: height,
      steps: steps,
      photo: photo,
    );
    return reference == null
        ? null
        : PerfEstimate(seconds: reference, measured: false);
  }

  /// A referência do catálogo (medida no aparelho de teste a um lado de quadrado) levada para
  /// outra área. Uma foto passa pela torre de visão e põe 256 tokens a mais no backbone: a
  /// primeira edição de uma foto mediu 35 a 37 s no aparelho de teste, contra 12 s do texto para
  /// imagem (outra versão da mesma foto sai em ~16 s, e a medida daqui passa a valer).
  static int? referenceSeconds({
    required Recipe recipe,
    required int width,
    required int height,
    required int steps,
    bool photo = false,
  }) {
    if (recipe.referenceSeconds.isEmpty) return null;
    final area = width * height.toDouble();
    int? bestSide;
    var bestError = double.infinity;
    for (final side in recipe.referenceSeconds.keys) {
      final error = (math.log(area / (side * side))).abs();
      if (error < bestError) {
        bestError = error;
        bestSide = side;
      }
    }
    final side = bestSide!;
    var seconds =
        recipe.referenceSeconds[side]! * math.pow(area / (side * side), 1.1);
    if (steps != recipe.steps && recipe.steps > 0) {
      seconds *= 0.3 + 0.7 * steps / recipe.steps;
    }
    if (photo) seconds *= 3;
    return seconds.round();
  }

  static int _median(List<int> sorted) => sorted.length.isOdd
      ? sorted[sorted.length ~/ 2]
      : ((sorted[sorted.length ~/ 2 - 1] + sorted[sorted.length ~/ 2]) / 2)
            .round();
}
