import 'package:flutter/widgets.dart';

import '../../core/ai_host.dart';
import '../../core/settings_store.dart';

/// Os três modos de foto do catálogo v2.
enum PhotoMode {
  /// A foto entra como referência e o modelo pinta a imagem nova a partir dela.
  edit('edit', 'Editar esta foto'),

  /// A foto é a imagem inicial e a força diz quanto muda.
  base('base', 'Usar como base'),

  /// Duas ou três fotos numa instrução.
  combine('combine', 'Combinar fotos');

  const PhotoMode(this.wire, this.label);

  /// O valor que o host entende em `photoMode`.
  final String wire;
  final String label;

  static PhotoMode? parse(Object? value) =>
      PhotoMode.values.where((mode) => mode.wire == value).firstOrNull;
}

/// O que o Jeveration faz com uma foto: as seis tarefas do checkpoint (ele não segue instrução
/// livre) e os três efeitos animados das cabeças densas, que saem como GIF.
enum JevTask {
  anime(
    'anime',
    'Anime',
    'A foto vira ilustração de anime, com a mesma composição.',
  ),
  ghibli(
    'ghibli',
    'Ghibli',
    'No estilo dos filmes do Studio Ghibli, com a mesma cena.',
  ),
  watercolor(
    'watercolor',
    'Aquarela',
    'Pintura em aquarela no papel; pessoas e objetos no mesmo lugar.',
  ),
  colorize(
    'colorize',
    'Colorir',
    'Uma foto em preto e branco ganha cores naturais.',
  ),
  hed(
    'hed',
    'Desenho → imagem',
    'Traços brancos num fundo preto viram a imagem que você descrever.',
    needsCaption: true,
  ),
  depth(
    'depth',
    'Profundidade → imagem',
    'Uma foto comum ou um mapa de profundidade vira a imagem que você descrever.',
    needsCaption: true,
  ),
  gif3d(
    'gif3d',
    'Foto 3D',
    'A câmera passeia pela foto: o que está perto se move mais que o fundo.',
    animated: true,
  ),
  gifFocus(
    'giffocus',
    'Foco',
    'O foco vai do perto ao longe e volta, como numa lente de verdade.',
    animated: true,
  ),
  gifLight(
    'giflight',
    'Luz',
    'Uma luz atravessa a cena e acompanha o relevo da foto.',
    animated: true,
  );

  const JevTask(
    this.wire,
    this.label,
    this.summary, {
    this.needsCaption = false,
    this.animated = false,
  });

  /// O valor que o host entende em `jevTask`.
  final String wire;
  final String label;
  final String summary;

  /// Desenho e profundidade pedem a legenda da imagem desejada (em inglês); as outras dispensam texto.
  final bool needsCaption;

  /// Sai um GIF em laço (512 × 512, 2,4 s) feito da profundidade ou do relevo que o modelo lê
  /// na foto, e não uma imagem nova. Dispensa texto.
  final bool animated;

  /// As seis tarefas que refazem a foto numa imagem nova.
  static List<JevTask> get edits =>
      values.where((task) => !task.animated).toList(growable: false);

  /// Os efeitos animados (Foto 3D, Foco, Luz).
  static List<JevTask> get animations =>
      values.where((task) => task.animated).toList(growable: false);

  static JevTask? parse(Object? wire) =>
      values.where((task) => task.wire == wire).firstOrNull;
}

/// Estilos visíveis: o sufixo em inglês que entra na descrição aparece como chip removível.
abstract final class CreateStyles {
  static const all = <String, String>{
    'Fotografia':
        'realistic photograph, natural light, 50mm lens, highly detailed',
    'Cinema': 'cinematic still, dramatic lighting, color graded',
    'Ilustração': 'digital illustration, clean lines, vibrant colors',
    'Aquarela': 'watercolor painting, textured paper, soft brushstrokes',
    '3D': '3D render, realistic materials, studio lighting',
    'Minimal': 'minimalist composition, clean background, reduced palette',
  };

  /// A descrição com o sufixo do estilo, sem repetir o que já está no texto.
  static String apply(String prompt, String? style) {
    final suffix = style == null ? null : all[style];
    if (suffix == null) return prompt;
    if (prompt.toLowerCase().contains(suffix.split(',').first)) return prompt;
    return '$prompt, $suffix';
  }
}

/// O rascunho da tela Criar: descrição, estilo, semente e fotos. Mora no shell, e não na tela,
/// para a Galeria poder mandar "Recriar" e "Usar como referência" para cá.
class CreateDraft extends ChangeNotifier {
  CreateDraft({SettingsStore? store, String initialPrompt = ''})
    : _store = store,
      prompt = TextEditingController(text: initialPrompt) {
    final prefs = store?.create ?? const CreatePrefs();
    _style = CreateStyles.all.containsKey(prefs.style) ? prefs.style : null;
    _seedLocked = prefs.seedLocked;
    _lockedSeed = prefs.lockedSeed;
    _strength = prefs.imageStrength;
    _alwaysImprove = prefs.assistantEnabled;
    _webSources = prefs.webEnabled;
    _hasText = prompt.text.trim().isNotEmpty;
    prompt.addListener(_onPrompt);
  }

  final SettingsStore? _store;
  final TextEditingController prompt;

  String? _style;
  bool _seedLocked = false;
  int _lockedSeed = 42;
  double _strength = 0.65;
  bool _alwaysImprove = false;
  bool _webSources = false;
  List<ImageSourceRef> _photos = const [];
  PhotoMode _photoMode = PhotoMode.edit;
  JevTask _jevTask = JevTask.anime;
  bool _hasText = false;

  /// O texto que o assistente devolveu na última vez, para os detalhes da imagem.
  String? refinedPrompt;

  String? get style => _style;
  bool get seedLocked => _seedLocked;
  int get lockedSeed => _lockedSeed;

  /// "Quanto mudar" no modo "Usar como base".
  double get strength => _strength;

  /// Ajustes › Criar: melhorar sempre a descrição antes de gerar.
  bool get alwaysImprove => _alwaysImprove;

  /// Ajustes › Privacidade: consultar fontes da web (Wikimedia Commons) ao melhorar.
  bool get webSources => _webSources;
  List<ImageSourceRef> get photos => _photos;
  PhotoMode get photoMode => _photoMode;

  /// A tarefa de edição (ou o efeito animado) quando o modelo é o Jeveration (vale com foto em
  /// "Editar esta foto").
  JevTask get jevTask => _jevTask;
  bool get hasPhoto => _photos.isNotEmpty;
  bool get hasText => _hasText;

  /// A descrição que vai ao motor: o texto e o sufixo do estilo.
  String get finalPrompt => CreateStyles.apply(prompt.text.trim(), _style);

  void _onPrompt() {
    final has = prompt.text.trim().isNotEmpty;
    if (has != _hasText) {
      _hasText = has;
      notifyListeners();
    }
  }

  void setStyle(String? style) {
    _style = style;
    _save();
  }

  void setSeedLocked(bool locked) {
    _seedLocked = locked;
    _save();
  }

  void setLockedSeed(int seed) {
    _lockedSeed = seed;
    _seedLocked = true;
    _save();
  }

  /// A semente da última imagem passa a ser a fixada, sem travar.
  void rememberSeed(int seed) {
    _lockedSeed = seed;
    _save();
  }

  void setStrength(double value) {
    _strength = value.clamp(0.25, 0.95);
    _save();
  }

  void setAlwaysImprove(bool value) {
    _alwaysImprove = value;
    if (!value) _webSources = false;
    _save();
  }

  void setWebSources(bool value) {
    _webSources = value && _alwaysImprove;
    _save();
  }

  void setPhotos(List<ImageSourceRef> photos, {PhotoMode? mode}) {
    _photos = List.unmodifiable(photos.take(3));
    if (mode != null) _photoMode = mode;
    if (_photos.length < 2 && _photoMode == PhotoMode.combine) {
      _photoMode = PhotoMode.edit;
    }
    notifyListeners();
  }

  void setPhotoMode(PhotoMode mode) {
    _photoMode = mode;
    notifyListeners();
  }

  void setJevTask(JevTask task) {
    _jevTask = task;
    notifyListeners();
  }

  void clearPhotos() => setPhotos(const []);

  /// "Recriar" a partir da Galeria: a descrição e a semente daquela imagem.
  void recreate({required String prompt, int? seed}) {
    this.prompt.text = prompt;
    if (seed != null) {
      _lockedSeed = seed;
      _seedLocked = true;
    }
    refinedPrompt = null;
    _save();
  }

  void _save() {
    _store?.saveCreate(
      CreatePrefs(
        assistantEnabled: _alwaysImprove,
        webEnabled: _webSources,
        seedLocked: _seedLocked,
        lockedSeed: _lockedSeed,
        style: _style,
        imageStrength: _strength,
      ),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    prompt.removeListener(_onPrompt);
    prompt.dispose();
    super.dispose();
  }
}
