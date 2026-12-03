/// Catálogo v2 do lado do Flutter: o que chega de `imageCatalogV2` e a escolha da pessoa.
///
/// Um modelo, um cartão. As opções (receita, encoder, precisão, complementos) resolvem para o
/// pacote que o motor entende, numa tabela que o próprio host manda: o Flutter só procura nela.
library;

enum Capability {
  textToImage,
  referenceEdit,
  img2img,
  multiReference,
  maskedFill,
  objectRemove,
  outpaint,
  transparency,
  legibleText,
  detailControl,
  livePreview,
  fastFinalDecode;

  static Capability? parse(Object? value) {
    if (value is! String) return null;
    final camel = value.replaceAllMapped(
      RegExp(r'_([a-z0-9])'),
      (match) => match.group(1)!.toUpperCase(),
    );
    return Capability.values.where((item) => item.name == camel).firstOrNull;
  }
}

enum CatalogStatus {
  recommended,
  available,
  experimental;

  static CatalogStatus parse(Object? value) =>
      CatalogStatus.values.where((item) => item.name == value).firstOrNull ??
      CatalogStatus.available;
}

enum CardRole {
  fast,
  balanced,
  quality;

  static CardRole parse(Object? value) =>
      CardRole.values.where((item) => item.name == value).firstOrNull ??
      CardRole.balanced;

  /// O papel em uma palavra, como o seletor mostra ("Rápido · ~26 s").
  String get label => switch (this) {
    CardRole.fast => 'Rápido',
    CardRole.balanced => 'Equilibrado',
    CardRole.quality => 'Qualidade',
  };
}

enum Commercial {
  yes,
  no,
  conditional;

  static Commercial parse(Object? value) =>
      Commercial.values.where((item) => item.name == value).firstOrNull ??
      Commercial.conditional;

  String get label => switch (this) {
    Commercial.yes => 'Uso comercial: sim',
    Commercial.no => 'Uso comercial: não',
    Commercial.conditional => 'Uso comercial: condicional',
  };
}

class LicenseInfo {
  const LicenseInfo({
    required this.name,
    required this.commercial,
    this.note,
    this.attribution,
  });

  final String name;
  final Commercial commercial;
  final String? note;
  final String? attribution;

  factory LicenseInfo.fromMap(Map<Object?, Object?> map) => LicenseInfo(
    name: map['name'] as String? ?? 'não informada',
    commercial: Commercial.parse(map['commercial']),
    note: map['note'] as String?,
    attribution: map['attribution'] as String?,
  );
}

class Recipe {
  const Recipe({
    required this.id,
    required this.label,
    required this.summary,
    required this.kind,
    required this.steps,
    required this.maxSteps,
    required this.locked,
    required this.status,
    this.precisions = const ['q4_0'],
    this.precisionNotes = const {},
    this.referenceSeconds = const {},
  });

  final String id;
  final String label;
  final String summary;

  /// `turbo`, `quality` ou `distilled`.
  final String kind;
  final int steps;
  final int maxSteps;

  /// Passos fixos: a pessoa não escolhe (no Jeveration cada modo tem as suas passadas).
  final bool locked;
  final CatalogStatus status;

  /// A primeira é a preferida: trocar para esta receita sempre começa nela.
  final List<String> precisions;

  /// O que muda em cada precisão, quando há mais de uma ("fiel", "~10% mais rápido").
  final Map<String, String> precisionNotes;

  /// Segundos medidos no aparelho de referência, por lado do quadrado. Vazio = nunca medido.
  final Map<int, int> referenceSeconds;

  bool get experimental => status == CatalogStatus.experimental;

  factory Recipe.fromMap(Map<Object?, Object?> map) {
    final reference = <int, int>{};
    final raw = map['referenceSeconds'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final side = int.tryParse('${entry.key}');
        final seconds = entry.value;
        if (side != null && seconds is num) reference[side] = seconds.round();
      }
    }
    return Recipe(
      id: map['id'] as String? ?? 'default',
      label: map['label'] as String? ?? 'Padrão',
      summary: map['summary'] as String? ?? '',
      kind: map['kind'] as String? ?? 'quality',
      steps: (map['steps'] as num?)?.toInt() ?? 4,
      maxSteps: (map['maxSteps'] as num?)?.toInt() ?? 12,
      locked: map['locked'] as bool? ?? false,
      status: CatalogStatus.parse(map['status']),
      precisions: (map['precisions'] as List<Object?>? ?? const ['q4_0'])
          .whereType<String>()
          .toList(growable: false),
      precisionNotes: {
        if (map['precisionNotes'] case final Map<Object?, Object?> notes)
          for (final entry in notes.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
      },
      referenceSeconds: reference,
    );
  }
}

class EncoderVariant {
  const EncoderVariant({
    required this.id,
    required this.label,
    required this.summary,
  });

  final String id;
  final String label;
  final String summary;

  factory EncoderVariant.fromMap(Map<Object?, Object?> map) => EncoderVariant(
    id: map['id'] as String? ?? 'default',
    label: map['label'] as String? ?? 'Padrão',
    summary: map['summary'] as String? ?? '',
  );
}

class AddOn {
  const AddOn({
    required this.id,
    required this.label,
    required this.summary,
    required this.bytes,
    required this.unlocks,
  });

  final String id;
  final String label;
  final String summary;
  final int bytes;
  final Set<Capability> unlocks;

  factory AddOn.fromMap(Map<Object?, Object?> map) => AddOn(
    id: map['id'] as String? ?? '',
    label: map['label'] as String? ?? '',
    summary: map['summary'] as String? ?? '',
    bytes: (map['bytes'] as num?)?.toInt() ?? 0,
    unlocks: _capabilities(map['unlocks']),
  );
}

/// Uma combinação de opções de um cartão e o estado do pacote dela no aparelho.
class CardVariant {
  const CardVariant({
    required this.recipeId,
    required this.encoderId,
    required this.precisionId,
    required this.addOns,
    required this.packId,
    required this.installed,
    required this.installing,
    required this.totalBytes,
    required this.missingBytes,
    required this.progress,
    required this.capabilities,
  });

  final String recipeId;
  final String encoderId;
  final String precisionId;
  final Set<String> addOns;
  final String packId;
  final bool installed;
  final bool installing;
  final int totalBytes;

  /// O que ainda falta baixar. Arquivos compartilhados com outro cartão já baixado não contam.
  final int missingBytes;
  final double progress;
  final Set<Capability> capabilities;

  bool matches(ModelSelection selection) =>
      recipeId == selection.recipeId &&
      encoderId == selection.encoderId &&
      precisionId == selection.precisionId &&
      _sameSet(addOns, selection.addOns);

  factory CardVariant.fromMap(Map<Object?, Object?> map) => CardVariant(
    recipeId: map['recipe'] as String? ?? 'default',
    encoderId: map['encoder'] as String? ?? 'default',
    precisionId: map['precision'] as String? ?? 'q4_0',
    addOns: (map['addOns'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toSet(),
    packId: map['packId'] as String? ?? '',
    installed: map['installed'] as bool? ?? false,
    installing: map['installing'] as bool? ?? false,
    totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
    missingBytes: (map['missingBytes'] as num?)?.toInt() ?? 0,
    progress: (map['progress'] as num?)?.toDouble() ?? 0,
    capabilities: _capabilities(map['capabilities']),
  );
}

/// Um arquivo do cartão, para a página de detalhes: quanto pesa, se já está aqui e quem mais usa.
class CardComponent {
  const CardComponent({
    required this.kind,
    required this.label,
    required this.repo,
    required this.file,
    required this.revision,
    required this.bytes,
    required this.ready,
    required this.roles,
    required this.sharedWith,
  });

  final String kind;
  final String label;
  final String repo;
  final String file;
  final String revision;
  final int bytes;
  final bool ready;

  /// Para que serve: `base` ou `addOn:vision` (e `encoder:…`, `recipe:…`, `precision:…` num
  /// cartão com essas opções).
  final List<String> roles;
  final List<String> sharedWith;

  factory CardComponent.fromMap(Map<Object?, Object?> map) => CardComponent(
    kind: map['kind'] as String? ?? '',
    label: map['label'] as String? ?? '',
    repo: map['repo'] as String? ?? '',
    file: map['file'] as String? ?? '',
    revision: map['revision'] as String? ?? '',
    bytes: (map['bytes'] as num?)?.toInt() ?? 0,
    ready: map['ready'] as bool? ?? false,
    roles: (map['roles'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toList(growable: false),
    sharedWith: (map['sharedWith'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toList(growable: false),
  );
}

class ModelCard {
  const ModelCard({
    required this.id,
    required this.name,
    required this.role,
    required this.status,
    required this.summary,
    required this.family,
    required this.license,
    required this.capabilities,
    required this.sizes,
    required this.defaultResolution,
    required this.recipes,
    required this.encoders,
    required this.addOns,
    required this.variants,
    required this.components,
    this.custom = false,
  });

  final String id;
  final String name;
  final CardRole role;
  final CatalogStatus status;
  final String summary;

  /// A família do motor, como o catálogo nativo a nomeia: `jeveration`.
  final String family;

  /// Jeveration: sem passos de difusão, 512 × 512, prompts em inglês. Os modos dele são
  /// passadas (uma, ou duas no "Refinado"); não há passos, CFG, prévia, proporção nem tamanho
  /// para escolher.
  bool get isJeveration => family == 'jeveration';

  /// Como dizer os [steps] de um modo deste cartão: passadas no Jeveration, passos nos de difusão.
  String stepsLabel(int steps) => isJeveration
      ? (steps == 1 ? '1 passada' : '$steps passadas')
      : (steps == 1 ? '1 passo' : '$steps passos');
  final LicenseInfo license;
  final Set<Capability> capabilities;
  final List<int> sizes;
  final int defaultResolution;
  final List<Recipe> recipes;
  final List<EncoderVariant> encoders;
  final List<AddOn> addOns;
  final List<CardVariant> variants;
  final List<CardComponent> components;
  final bool custom;

  Recipe get defaultRecipe => recipes.first;

  Recipe? recipe(String? id) =>
      recipes.where((item) => item.id == id).firstOrNull;

  AddOn? addOn(String id) => addOns.where((item) => item.id == id).firstOrNull;

  /// Alguma combinação deste cartão está completa no aparelho.
  bool get installed => variants.any((variant) => variant.installed);

  bool get installing => variants.any((variant) => variant.installing);

  /// A combinação padrão: receita padrão, encoder padrão, sem complementos.
  CardVariant get baseVariant =>
      variants
          .where(
            (variant) =>
                variant.recipeId == defaultRecipe.id &&
                variant.encoderId == 'default' &&
                variant.addOns.isEmpty,
          )
          .firstOrNull ??
      variants.first;

  CardVariant? variantFor(ModelSelection selection) => selection.cardId != id
      ? null
      : variants.where((variant) => variant.matches(selection)).firstOrNull;

  /// A escolha padrão deste cartão, ou a combinação já instalada se ela for a única.
  ModelSelection get defaultSelection => ModelSelection(
    cardId: id,
    recipeId: defaultRecipe.id,
    precisionId: defaultRecipe.precisions.first,
  );

  /// Bytes deste cartão que já estão no aparelho.
  int get installedBytes => components
      .where((component) => component.ready)
      .fold(0, (sum, component) => sum + component.bytes);

  /// Tamanho do download da combinação padrão, contando o que já está aqui.
  int get downloadBytes => baseVariant.missingBytes;

  factory ModelCard.fromMap(Map<Object?, Object?> map) => ModelCard(
    id: map['id'] as String? ?? '',
    name: map['name'] as String? ?? '',
    role: CardRole.parse(map['role']),
    status: CatalogStatus.parse(map['status']),
    summary: map['summary'] as String? ?? '',
    family: map['family'] as String? ?? '',
    license: LicenseInfo.fromMap(
      map['license'] as Map<Object?, Object?>? ?? const {},
    ),
    capabilities: _capabilities(map['capabilities']),
    sizes: (map['sizes'] as List<Object?>? ?? const [256, 384, 512])
        .whereType<num>()
        .map((value) => value.toInt())
        .toList(growable: false),
    defaultResolution: (map['defaultResolution'] as num?)?.toInt() ?? 256,
    recipes: _list(map['recipes'], Recipe.fromMap),
    encoders: _list(map['encoders'], EncoderVariant.fromMap),
    addOns: _list(map['addOns'], AddOn.fromMap),
    variants: _list(map['variants'], CardVariant.fromMap),
    components: _list(map['components'], CardComponent.fromMap),
    custom: map['custom'] as bool? ?? false,
  );
}

/// O que a pessoa escolheu. Substitui o `modelId` solto: é o que fica salvo entre aberturas.
class ModelSelection {
  const ModelSelection({
    required this.cardId,
    required this.recipeId,
    this.encoderId = 'default',
    this.precisionId = 'q4_0',
    this.addOns = const {},
  });

  final String cardId;
  final String recipeId;
  final String encoderId;
  final String precisionId;
  final Set<String> addOns;

  ModelSelection copyWith({
    String? cardId,
    String? recipeId,
    String? encoderId,
    String? precisionId,
    Set<String>? addOns,
  }) => ModelSelection(
    cardId: cardId ?? this.cardId,
    recipeId: recipeId ?? this.recipeId,
    encoderId: encoderId ?? this.encoderId,
    precisionId: precisionId ?? this.precisionId,
    addOns: addOns ?? this.addOns,
  );

  ModelSelection withAddOn(String id, bool enabled) =>
      copyWith(addOns: enabled ? {...addOns, id} : ({...addOns}..remove(id)));

  Map<String, Object?> toJson() => {
    'card': cardId,
    'recipe': recipeId,
    'encoder': encoderId,
    'precision': precisionId,
    'addOns': addOns.toList()..sort(),
  };

  static ModelSelection? fromJson(Object? json) {
    if (json is! Map) return null;
    final card = json['card'];
    final recipe = json['recipe'];
    if (card is! String || card.isEmpty || recipe is! String) return null;
    return ModelSelection(
      cardId: card,
      recipeId: recipe,
      encoderId: json['encoder'] is String
          ? json['encoder'] as String
          : 'default',
      precisionId: json['precision'] is String
          ? json['precision'] as String
          : 'q4_0',
      addOns: (json['addOns'] is List ? json['addOns'] as List : const [])
          .whereType<String>()
          .toSet(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ModelSelection &&
      other.cardId == cardId &&
      other.recipeId == recipeId &&
      other.encoderId == encoderId &&
      other.precisionId == precisionId &&
      _sameSet(other.addOns, addOns);

  @override
  int get hashCode => Object.hash(
    cardId,
    recipeId,
    encoderId,
    precisionId,
    Object.hashAllUnordered(addOns),
  );

  @override
  String toString() =>
      'ModelSelection($cardId/$recipeId/$encoderId/$precisionId/${addOns.join('+')})';
}

/// O download em curso, se houver: o serviço baixa um pacote por vez.
class CatalogDownload {
  const CatalogDownload({
    required this.packId,
    required this.phase,
    required this.downloadedBytes,
    required this.bytesPerSecond,
    this.error,
  });

  final String packId;
  final String phase;
  final int downloadedBytes;
  final int bytesPerSecond;
  final String? error;

  factory CatalogDownload.fromMap(Map<Object?, Object?> map) => CatalogDownload(
    packId: map['packId'] as String? ?? '',
    phase: map['phase'] as String? ?? 'idle',
    downloadedBytes: (map['downloadedBytes'] as num?)?.toInt() ?? 0,
    bytesPerSecond: (map['bytesPerSecond'] as num?)?.toInt() ?? 0,
    error: map['error'] as String?,
  );
}

class CatalogSnapshot {
  const CatalogSnapshot({
    required this.cards,
    required this.aliases,
    this.freeStorageBytes = 0,
    this.download,
  });

  static const empty = CatalogSnapshot(cards: [], aliases: {});

  final List<ModelCard> cards;

  /// Id antigo de pacote → escolha v2. Sidecars, ajustes salvos e manifestos continuam valendo.
  final Map<String, ModelSelection> aliases;
  final int freeStorageBytes;
  final CatalogDownload? download;

  ModelCard? card(String? id) =>
      cards.where((card) => card.id == id).firstOrNull;

  /// O cartão e a combinação de um pacote, pelo id antigo ou atual.
  (ModelCard, CardVariant)? findPack(String? packId) {
    for (final card in cards) {
      for (final variant in card.variants) {
        if (variant.packId == packId) return (card, variant);
      }
    }
    return null;
  }

  factory CatalogSnapshot.fromMap(Map<Object?, Object?> map) {
    final aliases = <String, ModelSelection>{};
    final raw = map['aliases'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final selection = ModelSelection.fromJson(entry.value);
        if (entry.key is String && selection != null) {
          aliases[entry.key as String] = selection;
        }
      }
    }
    final download = map['download'];
    return CatalogSnapshot(
      cards: _list(map['cards'], ModelCard.fromMap),
      aliases: aliases,
      freeStorageBytes: (map['freeStorageBytes'] as num?)?.toInt() ?? 0,
      download: download is Map<Object?, Object?>
          ? CatalogDownload.fromMap(download)
          : null,
    );
  }
}

List<T> _list<T>(Object? raw, T Function(Map<Object?, Object?>) parse) =>
    (raw as List<Object?>? ?? const [])
        .whereType<Map<Object?, Object?>>()
        .map(parse)
        .toList(growable: false);

Set<Capability> _capabilities(Object? raw) =>
    (raw as List<Object?>? ?? const [])
        .map(Capability.parse)
        .whereType<Capability>()
        .toSet();

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);
