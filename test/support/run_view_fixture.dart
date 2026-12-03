import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/core/engine/run_events.dart';
import 'package:edge_jevification/core/engine/run_session.dart';

/// Roboto e os ícones do Material, do próprio SDK: sem eles o texto de um golden vira caixas.
Future<void> loadRunViewFonts() async {
  final config =
      jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
          as Map<String, dynamic>;
  final flutterPackage = (config['packages'] as List)
      .cast<Map<String, dynamic>>()
      .singleWhere((package) => package['name'] == 'flutter');
  final packageRoot = File(
    '.dart_tool/package_config.json',
  ).absolute.uri.resolve("${flutterPackage['rootUri']}/");
  Future<ByteData> font(String name) async => ByteData.sublistView(
    await File.fromUri(
      packageRoot.resolve('../../bin/cache/artifacts/material_fonts/$name'),
    ).readAsBytes(),
  );
  await (FontLoader('Roboto')
        ..addFont(font('roboto-regular.ttf'))
        ..addFont(font('roboto-medium.ttf'))
        ..addFont(font('roboto-bold.ttf')))
      .load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(font('materialicons-regular.otf'))).load();
}

/// Uma cena de teste: céu, montanhas e uma estufa, calculada célula a célula. [noise] mistura
/// ruído, como os primeiros quadros do decodificador têm antes de a pintura assentar.
int _scene(double x, double y, int channel, double noise, math.Random random) {
  final sky = [0.56 - y * 0.3, 0.42 + y * 0.12, 0.62 - y * 0.25];
  final ground = [0.24, 0.42 - (y - 0.7) * 0.3, 0.22];
  final ridge = 0.52 + 0.1 * math.sin(x * 9) + 0.05 * math.sin(x * 23);
  final house = x > 0.3 && x < 0.72 && y > 0.5 && y < 0.78;
  final roof =
      (x - 0.51).abs() * 0.5 + 0.4 < y && y <= 0.5 && x > 0.3 && x < 0.72;
  var value = y < ridge ? sky[channel] : ground[channel];
  if (y >= ridge && y < 0.7) value = [0.3, 0.3, 0.42][channel];
  if (house || roof) value = [0.62, 0.72, 0.7][channel];
  // Um ruído acinzentado, e não um confete de cores puras.
  final speckle = 0.5 + (random.nextDouble() - 0.5) * 0.6;
  final mixed = value * (1 - noise) + speckle * noise;
  return (mixed.clamp(0.0, 1.0) * 255).round();
}

/// A cena em PNG, para fazer as vezes dos quadros do decodificador e da imagem final.
Future<Uint8List> scenePng({int size = 128, double noise = 0}) async {
  final random = math.Random(11);
  final rgba = Uint8List(size * size * 4);
  for (var row = 0; row < size; row++) {
    for (var column = 0; column < size; column++) {
      final index = row * size + column;
      for (var channel = 0; channel < 3; channel++) {
        rgba[index * 4 + channel] = _scene(
          (column + 0.5) / size,
          (row + 0.5) / size,
          channel,
          noise,
          random,
        );
      }
      rgba[index * 4 + 3] = 255;
    }
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: size,
    height: size,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

// --- Jeveration ---------------------------------------------------------------------------------

/// O mosaico de uma camada do backbone, como o motor manda: começa numa cor só (os tokens de
/// decisão são cópias de um embedding), se agita no meio e assenta em regiões no fim. Os valores
/// dizem o quanto cada célula mudou.
JevGrid jevLayerGrid(int layer, {int layers = 32, int seed = 5}) {
  const width = 16, height = 8;
  const palette = [
    [0.18, 0.32, 0.86],
    [0.58, 0.26, 0.70],
    [0.30, 0.66, 0.26],
  ];
  final random = math.Random(seed * 1000 + layer);
  final t = layer / layers;
  final settle = ((t - 0.35) / 0.55).clamp(0.0, 1.0);
  final rgb = Float32List(width * height * 3);
  final values = Float32List(width * height);
  for (var row = 0; row < height; row++) {
    for (var column = 0; column < width; column++) {
      final cell = row * width + column;
      final region = row < 3 ? 0 : (row < 5 ? 1 : 2);
      for (var c = 0; c < 3; c++) {
        final stir = (t * 4).clamp(0.0, 1.0);
        final wild = 0.45 + (random.nextDouble() - 0.5) * 0.8 * stir;
        rgb[cell * 3 + c] = (wild * (1 - settle) + palette[region][c] * settle)
            .clamp(0.0, 1.0);
      }
      values[cell] = ((1 - settle) * (0.5 + random.nextDouble() * 0.5)).clamp(
        0.0,
        1.0,
      );
    }
  }
  return JevGrid(width, height, rgb, values);
}

/// Os 128 códigos: as cores das regiões e a confiança, mais baixa nas faixas do meio.
JevGrid jevCodesGrid() {
  final last = jevLayerGrid(32);
  final confidence = Float32List(128);
  for (var cell = 0; cell < 128; cell++) {
    final row = cell ~/ 16;
    confidence[cell] = row >= 2 && row <= 5 ? 0.66 : 0.94;
  }
  return JevGrid(16, 8, last.rgb, confidence);
}

/// Os códigos depois da revisão do modo "Refinado": as faixas do meio, as de menor confiança
/// em [jevCodesGrid], são decididas de novo. A confiança delas sobe e dez células da quarta
/// linha trocam de código (passam para a cor da região de cima).
JevGrid jevRevisedCodesGrid() {
  final first = jevCodesGrid();
  final rgb = Float32List.fromList(first.rgb);
  final confidence = Float32List.fromList(first.values);
  for (var cell = 0; cell < 128; cell++) {
    final row = cell ~/ 16;
    if (row < 2 || row > 5) continue;
    confidence[cell] = 0.88;
    if (row == 3 && cell % 16 < 10) {
      for (var c = 0; c < 3; c++) {
        rgb[cell * 3 + c] = first.rgb[c];
      }
    }
  }
  return JevGrid(16, 8, rgb, confidence);
}

/// Uma sessão do Jeveration parada num ponto da passada: [layers] camadas do backbone, os
/// códigos com [codes], [frames] quadros do decodificador (um a cada duas camadas) com [frame]
/// como imagem. Os tempos seguem os do motor: 0,2 s de texto, ~190 ms por camada, 0,6 s de
/// cabeça, ~330 ms por quadro.
///
/// Com [passes] = 2 (o modo "Refinado"), [revision] diz até onde a segunda passada foi depois
/// dos primeiros códigos: 1, o backbone pensa de novo (5 s, sem mandar camadas); 2, a cabeça
/// decide de novo (0,5 s); 3, os códigos revistos chegaram. A pintura só começa aí, então os
/// [frames] pedem [revision] 3.
RunSession jevSession({
  int layers = 0,
  bool codes = false,
  int frames = 0,
  Uint8List? frame,
  bool simulated = false,
  int passes = 1,
  int revision = 0,
}) {
  final revised = passes > 1 && revision >= 3;
  assert(frames == 0 || passes == 1 || revised);
  final wall = 3 + layers ~/ 5 + frames + (passes > 1 && revision >= 2 ? 5 : 0);
  final session = RunSession(
    prompt: 'a glass greenhouse in an alpine valley at sunrise',
    modelId: 'jeveration-512',
    modelName: 'Jeveration',
    width: 512,
    height: 512,
    family: 'jeveration',
    passes: passes,
    startedAt: DateTime(2026, 12, 1, 10),
    clock: () => DateTime(2026, 12, 1, 10, 0, wall),
  )..noteMemory(6500);
  var t = 900;
  session
    ..apply(
      RunStarted(
        0,
        kind: 'generate',
        modelId: 'jeveration-512',
        modelName: 'Jeveration',
        family: 'jeveration',
        width: 512,
        height: 512,
        seed: 42,
        simulated: simulated,
        passes: passes,
      ),
    )
    ..apply(const RunPhaseChanged(300, 'loading'))
    ..apply(JevStageEvent(t, stage: 'text', state: 'begin', seconds: 0))
    ..apply(JevStageEvent(t += 200, stage: 'text', state: 'end', seconds: 0.2))
    ..apply(JevStageEvent(t, stage: 'backbone', state: 'begin', seconds: 0.2));
  var seconds = 0.2;
  for (var layer = 1; layer <= layers; layer++) {
    seconds += 0.19;
    session.apply(
      JevLayerEvent(
        t += 190,
        stage: 'backbone',
        layer: layer,
        layers: 32,
        seconds: seconds,
        grid: jevLayerGrid(layer),
      ),
    );
  }
  if (layers >= 32) {
    session
      ..apply(
        JevStageEvent(t, stage: 'backbone', state: 'end', seconds: seconds),
      )
      ..apply(
        JevStageEvent(t, stage: 'head', state: 'begin', seconds: seconds),
      );
  }
  if (codes) {
    seconds += 0.6;
    session
      ..apply(JevCodesEvent(t += 600, grid: jevCodesGrid()))
      ..apply(JevStageEvent(t, stage: 'head', state: 'end', seconds: seconds));
    // A segunda passada, como o motor a manda: o backbone abre de novo, sem camadas, e a cabeça
    // decide outra vez antes de a pintura começar.
    if (passes > 1 && revision >= 1) {
      session.apply(
        JevStageEvent(t, stage: 'backbone', state: 'begin', seconds: seconds),
      );
    }
    if (passes > 1 && revision >= 2) {
      seconds += 5.0;
      session
        ..apply(
          JevStageEvent(
            t += 5000,
            stage: 'backbone',
            state: 'end',
            seconds: seconds,
          ),
        )
        ..apply(
          JevStageEvent(t, stage: 'head', state: 'begin', seconds: seconds),
        );
    }
    if (revised) {
      seconds += 0.5;
      session
        ..apply(JevCodesEvent(t += 500, grid: jevRevisedCodesGrid()))
        ..apply(
          JevStageEvent(t, stage: 'head', state: 'end', seconds: seconds),
        );
    }
    if (passes == 1 || revised) {
      session.apply(
        JevStageEvent(t, stage: 'decode', state: 'begin', seconds: seconds),
      );
    }
  }
  for (var index = 1; index <= frames; index++) {
    seconds += 0.33;
    session.apply(
      JevFrameEvent(
        t += 330,
        layer: index * 2,
        layers: 24,
        seconds: seconds,
        jpeg: frame ?? Uint8List(0),
      ),
    );
  }
  for (var second = 1; second <= wall; second++) {
    session.apply(
      RunTelemetry(
        second * 1000,
        cpuCores: 3.8,
        cpuPeakCores: 4.2,
        cpuCoresTotal: 8,
        pssMb: 4100,
        peakPssMb: 4260,
        appliedPlan: '4 núcleos rápidos · 4 threads · prioridade normal',
        memoryAvailableMb: 6500 - math.min(second, 9) * 300,
        thermalHeadroom: 0.5,
      ),
    );
  }
  return session;
}

/// Fecha a sessão do Jeveration como pronta, com os tempos que o motor mediu. Com [refined], os
/// de uma sessão de duas passadas: 5,5 s a mais (pensar e decidir de novo).
void completeJevSession(
  RunSession session,
  String imagePath, {
  bool refined = false,
}) {
  final extra = refined ? 5500 : 0;
  session
    ..apply(
      JevStageEvent(
        11000 + extra,
        stage: 'decode',
        state: 'end',
        seconds: 10.8 + extra / 1000,
      ),
    )
    ..apply(RunPhaseChanged(11050 + extra, 'saving'))
    ..apply(RunEnded(11120 + extra, ok: true))
    ..complete(
      NativeImageResult(
        path: imagePath,
        width: 512,
        height: 512,
        elapsedMs: 11900 + extra,
        backend: 'CPU',
        seed: 42,
        steps: refined ? 2 : 1,
        loadMs: 700,
        conditioningMs: 200,
        samplingMs: 6680 + extra,
        decodeMs: 3960,
        saveMs: 60,
        peakMemoryMb: 4260,
      ),
    );
}
