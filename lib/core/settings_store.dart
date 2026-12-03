import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'catalog/model_card.dart';
import 'generation_controller.dart';

/// Preferências da tela Criar que não fazem parte do pedido ao motor.
class CreatePrefs {
  const CreatePrefs({
    this.assistantEnabled = false,
    this.webEnabled = false,
    this.seedLocked = false,
    this.lockedSeed = 42,
    this.style,
    this.imageStrength = 0.65,
  });

  final bool assistantEnabled;
  final bool webEnabled;
  final bool seedLocked;
  final int lockedSeed;
  final String? style;
  final double imageStrength;

  Map<String, Object?> toJson() => {
    'assistantEnabled': assistantEnabled,
    'webEnabled': webEnabled,
    'seedLocked': seedLocked,
    'lockedSeed': lockedSeed,
    'style': style,
    'imageStrength': imageStrength,
  };

  factory CreatePrefs.fromJson(Map<String, Object?> json) {
    const base = CreatePrefs();
    final assistant = json['assistantEnabled'];
    final web = json['webEnabled'];
    final locked = json['seedLocked'];
    final seed = json['lockedSeed'];
    final style = json['style'];
    final strength = json['imageStrength'];
    final assistantEnabled = assistant is bool
        ? assistant
        : base.assistantEnabled;
    return CreatePrefs(
      assistantEnabled: assistantEnabled,
      // As fontes da web só existem com o assistente ligado.
      webEnabled: assistantEnabled && web is bool ? web : false,
      seedLocked: locked is bool ? locked : base.seedLocked,
      lockedSeed: seed is num ? seed.toInt() : base.lockedSeed,
      style: style is String && style.isNotEmpty ? style : null,
      imageStrength: strength is num
          ? strength.toDouble().clamp(0.25, 1.0)
          : base.imageStrength,
    );
  }
}

/// Preferências do catálogo v2: o que a pessoa marcou e o que usou por último.
class CatalogPrefs {
  const CatalogPrefs({this.defaultCardId, this.recents = const []});

  /// A estrela "Padrão" de um cartão.
  final String? defaultCardId;

  /// Cartões usados por último, o mais recente primeiro: a ordem do seletor.
  final List<String> recents;

  static const maxRecents = 8;

  CatalogPrefs copyWith({
    String? Function()? defaultCardId,
    List<String>? recents,
  }) => CatalogPrefs(
    defaultCardId: defaultCardId == null ? this.defaultCardId : defaultCardId(),
    recents: recents ?? this.recents,
  );

  /// Põe o cartão na frente da lista de recentes.
  CatalogPrefs touch(String cardId) => copyWith(
    recents: [
      cardId,
      ...recents.where((id) => id != cardId),
    ].take(maxRecents).toList(growable: false),
  );

  Map<String, Object?> toJson() => {
    'default': defaultCardId,
    'recents': recents,
  };

  factory CatalogPrefs.fromJson(Map<String, Object?> json) {
    final defaultCard = json['default'];
    return CatalogPrefs(
      defaultCardId: defaultCard is String && defaultCard.isNotEmpty
          ? defaultCard
          : null,
      recents: (json['recents'] is List ? json['recents'] as List : const [])
          .whereType<String>()
          .take(maxRecents)
          .toList(growable: false),
    );
  }
}

/// Guarda entre aberturas o que a pessoa escolheu: o modelo, os ajustes de geração e as
/// preferências das telas. Antes disto tudo voltava ao padrão a cada abertura, e o "modelo padrão"
/// era o primeiro instalado na ordem do catálogo.
class SettingsStore {
  SettingsStore._(this._prefs);

  /// Sem disco: testes e a prévia de desktop, onde o plugin não existe.
  SettingsStore.memory() : _prefs = null;

  static const languageKey = 'ej.v1.language';

  String get language => _readString(languageKey) ?? 'pt';

  /// O idioma que a pessoa escolheu nos ajustes; nulo enquanto ela não escolheu (o app segue o do celular).
  String? get savedLanguage => _readString(languageKey);

  void saveLanguage(String language) => _writeString(languageKey, language);

  static const generationKey = 'ej.v1.generation';
  static const modelChosenKey = 'ej.v1.model.chosen';
  static const createKey = 'ej.v1.create';
  static const selectionKey = 'ej.v1.selection';
  static const catalogKey = 'ej.v1.catalog';

  /// Arrastar um controle deslizante atualiza os ajustes dezenas de vezes por segundo; só o
  /// último valor precisa chegar ao disco.
  static const _debounce = Duration(milliseconds: 400);

  final SharedPreferences? _prefs;
  final Map<String, Object> _memory = {};
  final Map<String, String> _pending = {};
  Timer? _timer;

  static Future<SettingsStore> load() async {
    try {
      return SettingsStore._(await SharedPreferences.getInstance());
    } catch (_) {
      return SettingsStore.memory();
    }
  }

  // --- Geração ----------------------------------------------------------------------------

  GenerationSettings get generation {
    final json = _readJson(generationKey);
    return json == null
        ? const GenerationSettings()
        : GenerationSettings.fromJson(json);
  }

  void saveGeneration(GenerationSettings settings) =>
      _writeString(generationKey, jsonEncode(settings.toJson()));

  /// O modelo selecionado foi uma escolha da pessoa, e não o padrão do app. Uma escolha vale
  /// mesmo quando o modelo ainda não foi baixado: a tela oferece o download, nunca troca sozinha.
  bool get modelChosenByUser {
    final prefs = _prefs;
    final value = prefs == null
        ? _memory[modelChosenKey]
        : prefs.getBool(modelChosenKey);
    return value == true;
  }

  void markModelChosen() {
    if (modelChosenByUser) return;
    final prefs = _prefs;
    if (prefs == null) {
      _memory[modelChosenKey] = true;
    } else {
      unawaited(prefs.setBool(modelChosenKey, true));
    }
  }

  // --- Catálogo v2 -------------------------------------------------------------------------

  /// A escolha de modelo no formato v2. Nula enquanto ninguém escolheu depois da atualização:
  /// aí vale o `modelId` de [generation], lido pelos apelidos do catálogo.
  ModelSelection? get selection =>
      ModelSelection.fromJson(_readJson(selectionKey));

  void saveSelection(ModelSelection selection) =>
      _writeString(selectionKey, jsonEncode(selection.toJson()));

  CatalogPrefs get catalog {
    final json = _readJson(catalogKey);
    return json == null ? const CatalogPrefs() : CatalogPrefs.fromJson(json);
  }

  void saveCatalog(CatalogPrefs prefs) =>
      _writeString(catalogKey, jsonEncode(prefs.toJson()));

  // --- Telas ------------------------------------------------------------------------------

  CreatePrefs get create {
    final json = _readJson(createKey);
    return json == null ? const CreatePrefs() : CreatePrefs.fromJson(json);
  }

  void saveCreate(CreatePrefs prefs) =>
      _writeString(createKey, jsonEncode(prefs.toJson()));

  // --- Leitura e gravação -----------------------------------------------------------------

  String? _readString(String key) {
    final pending = _pending[key];
    if (pending != null) return pending;
    final prefs = _prefs;
    if (prefs == null) return _memory[key] as String?;
    try {
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?>? _readJson(String key) {
    final text = _readString(key);
    if (text == null || text.isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  void _writeString(String key, String value) {
    if (_prefs == null) {
      _memory[key] = value;
      return;
    }
    _pending[key] = value;
    _timer?.cancel();
    _timer = Timer(_debounce, flush);
  }

  /// Grava agora o que estava esperando. Chamado pelo temporizador e quando o app sai da frente.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final prefs = _prefs;
    if (prefs == null || _pending.isEmpty) return;
    final writes = Map<String, String>.of(_pending);
    _pending.clear();
    for (final entry in writes.entries) {
      await prefs.setString(entry.key, entry.value);
    }
  }
}
