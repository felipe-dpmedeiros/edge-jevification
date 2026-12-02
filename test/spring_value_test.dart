import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/design/motion/lumen_motion.dart';
import 'package:edge_jevification/design/motion/spring_value.dart';

void main() {
  const frame = Duration(milliseconds: 11);

  /// Maior salto entre dois quadros seguidos enquanto [body] roda.
  Future<double> largestJump(
    WidgetTester tester,
    SpringValue spring,
    int frames,
  ) async {
    var worst = 0.0;
    var previous = spring.value;
    for (var index = 0; index < frames; index++) {
      await tester.pump(frame);
      final jump = (spring.value - previous).abs();
      if (jump > worst) worst = jump;
      previous = spring.value;
    }
    return worst;
  }

  testWidgets('trocar o alvo no meio da mola não dá tranco', (tester) async {
    final spring = SpringValue(tester);
    addTearDown(spring.dispose);
    spring.animateTo(1, LumenSprings.lively);
    await tester.pump();
    final before = await largestJump(tester, spring, 10);
    expect(spring.value, greaterThan(0.1));
    expect(spring.value, lessThan(1));
    final speed = spring.velocity;
    expect(speed, greaterThan(0));

    // Alvo novo no meio do caminho: o primeiro quadro continua de onde estava, na velocidade
    // que tinha. Um salto maior que o da própria mola seria o tranco.
    final value = spring.value;
    spring.animateTo(0.25, LumenSprings.lively);
    // O primeiro quadro de uma simulação nova tem tempo zero: o valor fica onde estava.
    await tester.pump();
    expect(spring.value, closeTo(value, 1e-9));
    await tester.pump(frame);
    final step = (spring.value - value).abs();
    expect(step, lessThanOrEqualTo(before * 1.05));
    // E segue no mesmo sentido antes de voltar: a velocidade foi herdada.
    expect(spring.value, greaterThan(value));

    await tester.pump(const Duration(seconds: 2));
    expect(spring.value, closeTo(0.25, 0.002));
  });

  testWidgets('o dedo assume e a soltura continua da velocidade do gesto', (
    tester,
  ) async {
    final spring = SpringValue(tester);
    addTearDown(spring.dispose);
    spring.animateTo(1, LumenSprings.smooth);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    // O dedo pega o valor onde ele está.
    final grabbed = spring.value;
    spring.track(grabbed);
    await tester.pump(frame);
    expect(spring.value, grabbed);
    expect(spring.isAnimating, isFalse);

    // Segue o dedo 1:1, sem suavização.
    spring.track(grabbed + 0.2);
    expect(spring.value, closeTo(grabbed + 0.2, 1e-9));

    // Solta com velocidade: o primeiro quadro anda o que essa velocidade explica.
    const velocity = 3.0;
    final released = spring.value;
    spring.animateTo(1, LumenSprings.lively, velocity: velocity);
    await tester.pump();
    await tester.pump(frame);
    final moved = spring.value - released;
    expect(moved, greaterThan(0));
    expect(moved, lessThan(velocity * 0.011 * 1.6));

    await tester.pump(const Duration(seconds: 2));
    expect(spring.value, closeTo(1, 0.002));
  });

  testWidgets('movimento reduzido vai direto ao alvo', (tester) async {
    final spring = SpringValue(tester);
    addTearDown(spring.dispose);
    spring.animateTo(1, LumenSprings.lively, immediate: true);
    expect(spring.value, 1);
    expect(spring.isAnimating, isFalse);
  });

  test('o atrito cresce além do limite e não existe dentro dele', () {
    expect(rubberBand(0.3), 0.3);
    expect(rubberBand(1), 1);
    final near = rubberBand(1.1) - 1;
    final far = rubberBand(1.6) - 1;
    expect(near, greaterThan(0));
    expect(near, lessThan(0.1));
    expect(far, greaterThan(near));
    // Seis vezes mais longe não anda seis vezes mais.
    expect(far, lessThan(near * 6));
    expect(rubberBand(-0.4), lessThan(0));
    expect(rubberBand(-0.4), greaterThan(-0.4));
  });

  test('o encaixe é escolhido pelo destino do gesto', () {
    const stops = [0.0, 0.5, 1.0];
    // Parado em 0,3 fica no meio.
    expect(nearestStop(projectedRest(0.3, 0), stops), 0.5);
    // Um movimento rápido para a esquerda, do mesmo lugar, vai até o fim.
    expect(nearestStop(projectedRest(0.3, -1.5).clamp(0.0, 1.0), stops), 0);
    // E um para a direita atravessa o meio.
    expect(nearestStop(projectedRest(0.3, 2.4).clamp(0.0, 1.0), stops), 1);
  });

  testWidgets('uma mola sem salto nunca passa do alvo', (tester) async {
    final spring = SpringValue(tester);
    addTearDown(spring.dispose);
    spring.animateTo(1, LumenSprings.snappy);
    await tester.pump();
    var highest = 0.0;
    for (var index = 0; index < 80; index++) {
      await tester.pump(frame);
      if (spring.value > highest) highest = spring.value;
    }
    expect(highest, lessThanOrEqualTo(1.0005));
    expect(spring.value, closeTo(1, 0.001));
  });
}
