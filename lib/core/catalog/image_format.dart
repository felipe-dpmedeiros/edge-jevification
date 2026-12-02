import 'dart:math' as math;

import '../resolution_limits.dart';

/// Formato por intenção: a pessoa escolhe proporção e tamanho; os pixels saem dos tamanhos que o
/// modelo declara. Largura e altura exatas continuam existindo em "Personalizado".
enum ImageAspect {
  square('Quadrado', 1, 1),
  portrait('Retrato', 3, 4),
  landscape('Paisagem', 4, 3);

  const ImageAspect(this.label, this.w, this.h);

  final String label;
  final int w;
  final int h;

  double get ratio => w / h;

  static ImageAspect parse(Object? value) =>
      ImageAspect.values.where((item) => item.name == value).firstOrNull ??
      ImageAspect.square;
}

enum SizeTier {
  draft('Rascunho'),
  standard('Padrão'),
  detail('Detalhe');

  const SizeTier(this.label);

  final String label;
}

abstract final class ImageFormats {
  /// Os tamanhos de cada nível para os lados que o modelo aceita. Com dois tamanhos não há
  /// "Detalhe"; com quatro, o do meio que sobra fica em "Personalizado".
  static Map<SizeTier, int> tiers(List<int> sizes) {
    final sorted = [...sizes]..sort();
    if (sorted.isEmpty) return const {SizeTier.standard: 384};
    if (sorted.length == 1) return {SizeTier.standard: sorted.first};
    if (sorted.length == 2) {
      return {SizeTier.draft: sorted.first, SizeTier.standard: sorted.last};
    }
    return {
      SizeTier.draft: sorted.first,
      SizeTier.standard:
          sorted[sorted.length ~/ 2 - (sorted.length.isEven ? 1 : 0)],
      SizeTier.detail: sorted.last,
    };
  }

  /// O nível de um lado, ou nulo quando o lado não é de nenhum nível (só por "Personalizado").
  static SizeTier? tierOf(int side, List<int> sizes) {
    for (final entry in tiers(sizes).entries) {
      if (entry.value == side) return entry.key;
    }
    return null;
  }

  /// Largura e altura para um lado de referência e uma proporção, em múltiplos de 64 (o passo do
  /// motor) e sem sair de 256 a 1024. Procura o par de proporção mais próxima e área parecida com
  /// a do quadrado do mesmo nível, para o tempo e a memória mudarem pouco entre proporções.
  static (int, int) dimensions(int side, ImageAspect aspect) {
    if (aspect == ImageAspect.square) return (side, side);
    final step = ResolutionRules.step;
    final targetArea = side * side.toDouble();
    var best = (side, side);
    var bestScore = double.infinity;
    for (var w = ResolutionRules.min; w <= ResolutionRules.max; w += step) {
      for (var h = ResolutionRules.min; h <= ResolutionRules.max; h += step) {
        final ratioError = (math.log((w / h) / aspect.ratio)).abs();
        final areaError = (math.log((w * h) / targetArea)).abs();
        final score = ratioError * 2 + areaError;
        if (score < bestScore) {
          bestScore = score;
          best = (w, h);
        }
      }
    }
    return best;
  }
}
