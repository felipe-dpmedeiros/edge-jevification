import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/prompt_safety.dart';

void main() {
  test('permite prompts comuns', () {
    expect(PromptSafety.violation('a glass greenhouse at sunrise'), isNull);
  });

  test('bloqueia categorias de alto risco quando o safety está ligado', () {
    expect(PromptSafety.violation('graphic gore scene'), 'violência gráfica');
    expect(
      PromptSafety.violation('child sexual content'),
      'conteúdo sexual envolvendo menores',
    );
  });
}
