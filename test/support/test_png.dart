import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Um PNG RGBA de verdade, sem depender do motor gráfico: céu em degradê, areia, um sol e uma
/// boia vermelha (o "objeto" que os testes apagam). Determinístico, para os goldens.
Uint8List beachPng(int width, int height) {
  final rows = BytesBuilder();
  for (var y = 0; y < height; y++) {
    rows.addByte(0); // filtro "nenhum"
    for (var x = 0; x < width; x++) {
      final (r, g, b) = _beach(x / width, y / height, width / height);
      rows
        ..addByte(r)
        ..addByte(g)
        ..addByte(b)
        ..addByte(255);
    }
  }
  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8) // bits por canal
    ..setUint8(9, 6) // RGBA
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  return (BytesBuilder()
        ..add(const [137, 80, 78, 71, 13, 10, 26, 10])
        ..add(_chunk('IHDR', header.buffer.asUint8List()))
        ..add(_chunk('IDAT', Uint8List.fromList(zlib.encode(rows.takeBytes()))))
        ..add(_chunk('IEND', Uint8List(0))))
      .takeBytes();
}

(int, int, int) _beach(double u, double v, double aspect) {
  int mix(int a, int b, double t) => (a + (b - a) * t.clamp(0.0, 1.0)).round();
  // A boia: um disco vermelho com faixa branca na areia.
  final dx = (u - 0.62) * aspect, dy = v - 0.72;
  final ring = math.sqrt(dx * dx + dy * dy);
  if (ring < 0.075) {
    final stripe = (math.atan2(dy, dx) * 2 / math.pi).floor().isEven;
    return stripe ? (226, 58, 52) : (244, 240, 232);
  }
  // O sol.
  final sx = (u - 0.28) * aspect, sy = v - 0.24;
  if (sx * sx + sy * sy < 0.006) return (255, 214, 120);
  if (v < 0.55) {
    final t = v / 0.55;
    return (mix(64, 247, t), mix(118, 186, t), mix(196, 150, t));
  }
  if (v < 0.6) return (52, 132, 170); // o mar
  final t = (v - 0.6) / 0.4;
  return (mix(232, 204, t), mix(204, 170, t), mix(160, 120, t));
}

Uint8List _chunk(String type, Uint8List data) {
  final name = Uint8List.fromList(type.codeUnits);
  final crc = _crc32([...name, ...data]);
  final out = ByteData(12 + data.length)..setUint32(0, data.length);
  final bytes = out.buffer.asUint8List()
    ..setRange(4, 8, name)
    ..setRange(8, 8 + data.length, data);
  out.setUint32(8 + data.length, crc);
  return bytes;
}

final _table = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final byte in bytes) {
    c = _table[(c ^ byte) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}
