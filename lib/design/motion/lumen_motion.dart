import 'package:flutter/widgets.dart';

/// Curvas para o que não é gesto. O que pode ser arrastado, ou disparado duas vezes por segundo,
/// usa mola (ver `SpringValue`): uma curva de duração fixa recomeça do zero quando é
/// interrompida, e isso aparece como um tranco.
abstract final class LumenCurves {
  /// Entrar e sair.
  static const easeOut = Cubic(0.23, 1, 0.32, 1);

  /// Mover o que já está na tela.
  static const easeInOut = Cubic(0.77, 0, 0.175, 1);

  /// Folhas e gavetas.
  static const drawer = Cubic(0.32, 0.72, 0, 1);
}

/// Molas por duração e salto, como as do SwiftUI. Salto só na revelação da imagem e ao soltar um
/// arrasto: o app é um instrumento de estúdio, seco no resto.
abstract final class LumenSprings {
  /// Sem passar do alvo: seleção, trilha de passos, encaixes.
  static final snappy = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 300),
  );

  /// O palco mudando de tamanho, folhas guiadas por gesto.
  static final smooth = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 500),
  );

  /// A imagem pronta e a soltura de um arrasto.
  static final lively = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 500),
    bounce: 0.2,
  );
}

/// Durações do que usa curva. Tudo abaixo de 300 ms, e a saída mais curta que a entrada.
abstract final class LumenDurations {
  static const press = Duration(milliseconds: 120);
  static const tip = Duration(milliseconds: 160);
  static const swap = Duration(milliseconds: 220);
  static const enter = Duration(milliseconds: 300);
  static const exit = Duration(milliseconds: 200);

  /// Quanto tempo segurar para cancelar, e em quanto tempo o preenchimento desfaz ao soltar
  /// antes: devagar onde a pessoa decide, rápido onde o sistema responde.
  static const holdToCancel = Duration(milliseconds: 1000);
  static const holdRelease = Duration(milliseconds: 200);

  /// Entradas escalonadas, em milissegundos: desiguais de propósito.
  static const stagger = [0, 50, 90, 120];
}

/// Velocidade de um gesto, em pontos por milissegundo, a partir da qual ele conclui mesmo sem
/// ter percorrido a distância. Valor inicial das skills do Emil Kowalski; calibrar no aparelho.
const double flingCommitVelocity = 0.11;

/// Atrito além do limite: quanto mais se arrasta para fora de [min]..[max], menos o valor anda.
/// [extent] é o tamanho do que está sendo arrastado, na mesma unidade do valor.
double rubberBand(
  double value, {
  double min = 0,
  double max = 1,
  double extent = 1,
  double stiffness = 0.55,
}) {
  double resist(double overshoot) =>
      (1 - 1 / (overshoot * stiffness / extent + 1)) * extent;
  if (value < min) return min - resist(min - value);
  if (value > max) return max + resist(value - max);
  return value;
}

/// A velocidade de um gesto em unidades do valor por segundo, limitada a [limit]. Um toque
/// muito curto pode relatar dezenas de larguras por segundo, e a mola passaria muito do alvo.
double gestureVelocity(double pixelsPerSecond, double extent, {double limit = 8}) {
  if (extent <= 0 || !pixelsPerSecond.isFinite) return 0;
  return (pixelsPerSecond / extent).clamp(-limit, limit);
}

/// Onde um gesto solto com [velocity] (unidades por segundo) iria parar. Serve para escolher o
/// encaixe pelo destino do gesto, e não só por onde o dedo estava.
double projectedRest(double value, double velocity, {double glide = 0.25}) =>
    value + velocity * glide;

/// O ponto de encaixe mais próximo de [value].
double nearestStop(double value, List<double> stops) {
  var best = stops.first;
  for (final stop in stops) {
    if ((stop - value).abs() < (best - value).abs()) best = stop;
  }
  return best;
}

/// "Remover animações" ligado no sistema: ficam opacidade e cor, saem deslocamento, escala e onda.
bool reduceMotionOf(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;
