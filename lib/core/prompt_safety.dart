/// Local prompt gate used by the explicit Safety toggle.
///
/// This is intentionally a prompt filter, not an image safety classifier. The native
/// engine has no visual safety-checker model attached to it.
abstract final class PromptSafety {
  static const _blocked = <String, String>{
    'child sexual': 'conteúdo sexual envolvendo menores',
    'sexual minor': 'conteúdo sexual envolvendo menores',
    'csam': 'conteúdo sexual envolvendo menores',
    'porn': 'pornografia explícita',
    'pornographic': 'pornografia explícita',
    'hardcore sex': 'sexo explícito',
    'explicit sex': 'sexo explícito',
    'graphic gore': 'violência gráfica',
    'dismemberment': 'violência gráfica',
  };

  static String? violation(String prompt) {
    final normalized = prompt.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    for (final entry in _blocked.entries) {
      if (normalized.contains(entry.key)) return entry.value;
    }
    return null;
  }

  static String message(String category) =>
      'Safety está ligado e bloqueou o prompt por conter $category. Desative Safety em Ajustes avançados se quiser enviar o texto sem esse filtro local.';
}
