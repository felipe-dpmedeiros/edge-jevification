import 'dart:async';

import 'package:flutter/services.dart';

/// Sinais do arranque que só o lado nativo conhece.
///
/// No Android 12+ o sistema mostra o ícone do app (animado) enquanto o processo sobe, e a
/// atividade segura essa tela até o Flutter desenhar o primeiro quadro. Quando ela some, o nativo
/// avisa por aqui — é nesse instante, e não na primeira construção do widget, que a abertura em
/// Dart deve começar. Contar antes faria a marca assentar no lugar enquanto ainda está coberta.
abstract final class StartupSignals {
  static const MethodChannel _channel = MethodChannel('io.github.felipedpmedeiros.edgejevification/startup');
  static final Completer<void> _splashRemoved = Completer<void>();
  static bool _installed = false;

  /// Completa quando o splash do sistema saiu da frente do app. Em sistemas sem esse splash,
  /// completa assim que o primeiro quadro é mostrado.
  static Future<void> get splashRemoved => _splashRemoved.future;

  /// Liga o ouvinte. Chamar antes de `runApp`, senão o aviso se perde.
  static void install() {
    if (_installed) return;
    _installed = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'splashRemoved' && !_splashRemoved.isCompleted) {
        _splashRemoved.complete();
      }
    });
  }

  /// Para testes: força o sinal.
  static void markSplashRemoved() {
    if (!_splashRemoved.isCompleted) _splashRemoved.complete();
  }
}
