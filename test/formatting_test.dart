import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/formatting.dart';

void main() {
  test('tamanhos e durações no formato do app', () {
    expect(formatBytes(1_625_041_920), '1,63 GB');
    expect(formatBytes(366_894_560), '367 MB');
    expect(formatDuration(950), '950 ms');
    expect(formatDuration(4_500), '4,5 s');
    expect(formatDuration(125_000), '2 min 05 s');
  });
}
