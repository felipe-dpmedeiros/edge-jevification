import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/core/generation_timings.dart';

/// O tempo por etapa diz para onde foi o tempo de uma imagem. Estes testes fixam o texto que a
/// pessoa lê e copia, com o resultado que o host manda para uma passada do Jeveration a 512 px.
void main() {
  const measured = NativeImageResult(
    path: '/generated/jev-1.png',
    width: 512,
    height: 512,
    elapsedMs: 11900,
    backend: 'CPU',
    model: 'Jeveration · 512 px · uma passada',
    modelId: 'jeveration-512',
    seed: 42,
    steps: 1,
    loadMs: 700,
    peakMemoryMb: 4260,
    conditioningMs: 200,
    samplingMs: 6680,
    decodeMs: 3960,
    saveMs: 60,
  );

  test('a linha do cartão mostra as três etapas', () {
    expect(
      timingSummaryLine(measured),
      'texto 0,2 s · pensar e decidir 6,7 s · pintar 4,0 s',
    );
  });

  test('carga demorada do modelo entra na linha', () {
    const cold = NativeImageResult(
      path: '/x.png',
      width: 512,
      height: 512,
      elapsedMs: 15400,
      backend: 'CPU',
      loadMs: 4200,
      conditioningMs: 200,
      samplingMs: 6680,
      decodeMs: 3960,
    );
    expect(timingSummaryLine(cold), startsWith('carregar 4,2 s · texto 0,2 s'));
  });

  test('o relatório copiável traz cada etapa', () {
    final report = describeGenerationTimings(measured, prompt: '  a cat  ');
    expect(
      report,
      contains('Jeveration · 512 px · uma passada (jeveration-512)'),
    );
    expect(report, contains('512×512'));
    expect(report, contains('semente 42 · CPU'));
    expect(report, contains('total 11,9 s'));
    expect(report, contains('carregar 0,7 s'));
    expect(report, contains('texto 0,2 s'));
    expect(report, contains('pensar e decidir 6,7 s'));
    expect(report, contains('pintar 4,0 s'));
    expect(report, contains('salvar 0,1 s'));
    expect(report, contains('pico de memória do worker 4,2 GB'));
    expect(report, endsWith('prompt: a cat'));
  });

  test('imagem de uma versão sem medição por etapa não inventa números', () {
    const old = NativeImageResult(
      path: '/x.png',
      width: 512,
      height: 512,
      elapsedMs: 54000,
      backend: 'CPU',
      generateMs: 52000,
    );
    expect(timingSummaryLine(old), isNull);
    final report = describeGenerationTimings(old);
    expect(report, contains('gerar 52,0 s (etapas não medidas)'));
    expect(report, isNot(contains('pensar e decidir')));
  });

  test('tempos longos usam minutos', () {
    // A primeira passada depois do download, que ainda prepara os arquivos do motor.
    const first = NativeImageResult(
      path: '/x.png',
      width: 512,
      height: 512,
      elapsedMs: 107000,
      backend: 'CPU',
      loadMs: 95000,
      conditioningMs: 200,
      samplingMs: 6680,
      decodeMs: 3960,
    );
    expect(timingSummaryLine(first), startsWith('carregar 1 min 35 s'));
    expect(describeGenerationTimings(first), contains('total 1 min 47 s'));
  });

  test('o mapa do host vira o resultado', () {
    final result = NativeImageResult.fromMap(<Object?, Object?>{
      'path': '/x.png',
      'width': 512,
      'height': 512,
      'elapsedMs': 11900,
      'backend': 'CPU',
      'model': 'Jeveration · 512 px · uma passada',
      'modelId': 'jeveration-512',
      'steps': 1,
      'conditioningMs': 200,
      'samplingMs': 6680,
      'decodeMs': 3960,
      'saveMs': 0,
      'peakMemoryMb': 4260,
    });
    expect(result.modelId, 'jeveration-512');
    expect(result.steps, 1);
    expect(result.decodeMs, 3960);
    expect(result.peakMemoryMb, 4260);
    expect(NativeImageResult.fromMap(const {'path': '/y.png'}).decodeMs, isNull);
  });

  test('etapa que o motor não registrou chega como -1 e fica de fora', () {
    final result = NativeImageResult.fromMap(<Object?, Object?>{
      'path': '/x.png',
      'width': 512,
      'height': 512,
      'elapsedMs': 11900,
      'backend': 'CPU',
      'conditioningMs': -1,
      'samplingMs': 6680,
      'decodeMs': -1,
    });
    expect(result.conditioningMs, isNull);
    expect(result.decodeMs, isNull);
    expect(timingSummaryLine(result), 'pensar e decidir 6,7 s');
    final report = describeGenerationTimings(result);
    expect(report, isNot(contains('texto')));
  });
}
