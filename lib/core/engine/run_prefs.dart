import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Efeitos durante a geração": quanto a tela de run se mexe enquanto o modelo trabalha.
enum RunEffects {
  /// Tudo: o mosaico das camadas animado, as entradas escalonadas, telemetria a cada segundo.
  full,

  /// Palco e trilha sem onda nem escalonamento, telemetria a cada dois segundos.
  economy,
}

/// O que a pessoa escolheu na tela de run e vale para as próximas gerações: a altura da tela e o
/// modo de efeitos.
class RunPrefs extends ChangeNotifier {
  RunPrefs.memory() : _persist = false;

  RunPrefs._() : _persist = true;

  static const storageKey = 'ej.v1.run';

  static RunPrefs? _shared;

  /// A instância do app. Nasce com os padrões e lê o disco em seguida: a tela de run não espera
  /// por isso para abrir.
  static RunPrefs get shared => _shared ??= RunPrefs._().._load();

  final bool _persist;

  RunEffects effects = RunEffects.full;

  /// Altura compacta: palco, trilha e uma linha de resumo, com o resto recolhido.
  bool compact = false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final text = prefs.getString(storageKey);
      if (text == null || text.isEmpty) return;
      final json = jsonDecode(text);
      if (json is! Map) return;
      effects = json['effects'] == 'economy'
          ? RunEffects.economy
          : RunEffects.full;
      compact = json['compact'] == true;
      notifyListeners();
    } catch (_) {
      // Sem o plugin (testes, prévia de desktop) ficam os padrões.
    }
  }

  void update({RunEffects? effects, bool? compact}) {
    this.effects = effects ?? this.effects;
    this.compact = compact ?? this.compact;
    notifyListeners();
    if (_persist) unawaited(_save());
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        storageKey,
        jsonEncode({
          'effects': effects == RunEffects.economy ? 'economy' : 'full',
          'compact': compact,
        }),
      );
    } catch (_) {
      // Uma preferência que não gravou não pode atrapalhar a geração.
    }
  }
}
