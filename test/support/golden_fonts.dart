import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Carrega Roboto (regular, médio e negrito) e a fonte dos ícones do Material para os goldens:
/// sem isto o texto e os ícones viram caixas e a comparação mede o nada. As fontes vêm do próprio
/// SDK do Flutter, nada é baixado.
Future<void> loadGoldenFonts() async {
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
