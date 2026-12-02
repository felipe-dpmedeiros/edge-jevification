import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/widgets/brand_geometry.dart';
import 'package:edge_jevification/widgets/lumen_logo.dart';
import 'package:edge_jevification/widgets/startup_reveal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // O golden precisa de uma fonte real; sem isto o texto vira caixas e a comparação passa a
    // medir o nada.
    final config =
        jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
            as Map<String, dynamic>;
    final flutterPackage = (config['packages'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((package) => package['name'] == 'flutter');
    final packageRoot = File(
      '.dart_tool/package_config.json',
    ).absolute.uri.resolve("${flutterPackage['rootUri']}/");
    final font = File.fromUri(
      packageRoot.resolve(
        '../../bin/cache/artifacts/material_fonts/roboto-medium.ttf',
      ),
    );
    await (FontLoader('Roboto')..addFont(
          Future.value(ByteData.sublistView(await font.readAsBytes())),
        ))
        .load();
  });

  test(
    'os 16 ladrilhos cabem no viewport de 108: o brilho ciano primeiro, a faísca coral por último',
    () {
      expect(brandTiles, hasLength(16));
      for (final (index, tile) in brandTiles.indexed) {
        final reason = 'ladrilho $index';
        expect(tile.x, greaterThanOrEqualTo(0), reason: reason);
        expect(tile.y, greaterThanOrEqualTo(0), reason: reason);
        expect(tile.x + tile.size, lessThanOrEqualTo(108), reason: reason);
        expect(tile.y + tile.size, lessThanOrEqualTo(108), reason: reason);
        expect(tile.radius, greaterThan(0), reason: reason);
        expect(tile.radius, lessThanOrEqualTo(tile.size / 2), reason: reason);
        // O splash do Android 12 recorta o ícone num círculo de 2/3 do viewport (72 de 108):
        // nenhum canto arredondado pode ficar de fora.
        final reach = [
          for (final x in [
            tile.x + tile.radius,
            tile.x + tile.size - tile.radius,
          ])
            for (final y in [
              tile.y + tile.radius,
              tile.y + tile.size - tile.radius,
            ])
              (Offset(x, y) - const Offset(54, 54)).distance + tile.radius,
        ].reduce(math.max);
        expect(reach, lessThanOrEqualTo(36), reason: reason);
        for (final other in brandTiles.skip(index + 1)) {
          expect(
            Rect.fromLTWH(
              tile.x,
              tile.y,
              tile.size,
              tile.size,
            ).overlaps(Rect.fromLTWH(other.x, other.y, other.size, other.size)),
            isFalse,
            reason: reason,
          );
        }
      }
      const glint = 0xFF61D4D0;
      const spark = 0xFFFF735F;
      const body = 0xFFD9FF63;
      expect(brandTiles.first.color, glint);
      expect(brandTiles.last.color, spark);
      expect(
        brandTiles.sublist(1, brandTiles.length - 1).map((tile) => tile.color),
        everyElement(body),
      );
      // Do ponto ao ladrilho: o brilho é o menor (um círculo), a faísca o maior.
      final sizes = brandTiles.map((tile) => tile.size);
      expect(brandTiles.first.size, sizes.reduce(math.min));
      expect(brandTiles.first.radius, brandTiles.first.size / 2);
      expect(brandTiles.last.size, sizes.reduce(math.max));
    },
  );

  test('o ícone do splash nativo tem os mesmos ladrilhos e cores do logo', () {
    String attribute(String tag, String name) => RegExp(
      '\\s${RegExp.escape(name)}="([^"]+)"',
    ).firstMatch(tag)!.group(1)!;
    final paths = [
      for (final match in RegExp(r'<path\b[^>]+>', dotAll: true).allMatches(
        File(
          'android/app/src/main/res/drawable/brand_mark.xml',
        ).readAsStringSync(),
      ))
        match.group(0)!,
    ];
    expect(paths, hasLength(brandTiles.length));
    expect(attribute(paths.first, 'android:name'), 'glint-path');
    expect(attribute(paths.last, 'android:name'), 'spark-path');
    for (final (index, tag) in paths.indexed) {
      final tile = brandTiles[index];
      final reason = 'ladrilho $index';
      final hex = attribute(tag, 'android:fillColor').substring(1);
      expect(
        int.parse(hex.length == 6 ? 'FF$hex' : hex, radix: 16),
        tile.color,
        reason: reason,
      );
      // "M{x + r},{y} h{lado - 2r} a{r},{r} ...": começa no fim do canto de cima à esquerda.
      final start = RegExp(
        r'^M([\d.]+),([\d.]+) h([\d.]+) a([\d.]+),',
      ).firstMatch(attribute(tag, 'android:pathData'))!;
      final [left, top, edge, radius] = [
        for (var group = 1; group <= 4; group++)
          double.parse(start.group(group)!),
      ];
      expect(radius, closeTo(tile.radius, 0.001), reason: reason);
      expect(left - radius, closeTo(tile.x, 0.002), reason: reason);
      expect(top, closeTo(tile.y, 0.001), reason: reason);
      expect(edge + 2 * radius, closeTo(tile.size, 0.002), reason: reason);
    }
  });

  testWidgets(
    'o leitor de tela ouve o nome do app, e não a home escondida atrás',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        const MaterialApp(home: StartupReveal(child: Text('Home'))),
      );
      expect(find.bySemanticsLabel(RegExp('Edge Jevification')), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('Home')), findsNothing);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('Edge Jevification')), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Home')), findsWidgets);
      semantics.dispose();
    },
  );

  testWidgets('a abertura bloqueia toques e preserva a home montada', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: StartupReveal(
          child: Center(
            child: TextButton(
              onPressed: () => taps++,
              child: const Text('Home'),
            ),
          ),
        ),
      ),
    );
    final homeElement = tester.element(find.text('Home'));
    expect(find.text('Edge Jevification'), findsOneWidget);
    await tester.tap(find.text('Home'), warnIfMissed: false);
    expect(taps, 0);
    await tester.pumpAndSettle();
    expect(find.text('Edge Jevification'), findsNothing);
    expect(tester.element(find.text('Home')), same(homeElement));
    await tester.tap(find.text('Home'));
    expect(taps, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('Edge Jevification'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('espera o carregamento real e sai quando o app fica pronto', (
    tester,
  ) async {
    final ready = ValueNotifier(false);
    addTearDown(ready.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: ready,
          builder: (context, value, child) =>
              StartupReveal(ready: value, child: child!),
          child: const Text('Home'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1700));
    expect(find.byType(LumenLogo), findsOneWidget);
    expect(find.text('Edge Jevification'), findsOneWidget);
    ready.value = true;
    await tester.pumpAndSettle();
    expect(find.byType(LumenLogo), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('um carregamento que não responde não prende a abertura', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: StartupReveal(
          ready: false,
          maxWait: Duration(milliseconds: 1800),
          child: Text('Home'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.text('Edge Jevification'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Edge Jevification'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a entrada começa quando o splash nativo sai', (tester) async {
    final splash = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: StartupReveal(start: splash.future, child: const Text('Home')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final titleOpacity = find.ancestor(
      of: find.text('Edge Jevification'),
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(titleOpacity.first).opacity, 0);
    splash.complete();
    await tester.pumpAndSettle();
    expect(find.text('Edge Jevification'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a ausência do sinal nativo também tem limite de espera', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StartupReveal(
          start: Completer<void>().future,
          child: const Text('Home'),
        ),
      ),
    );
    await tester.pump(StartupReveal.startTimeout);
    await tester.pumpAndSettle();
    expect(find.text('Edge Jevification'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('o sinal nativo com erro não impede a entrada', (tester) async {
    final splash = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: StartupReveal(start: splash.future, child: const Text('Home')),
      ),
    );
    splash.completeError(StateError('splash unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('Edge Jevification'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduzir animações vai direto ao app', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: StartupReveal(child: Text('Home')),
        ),
      ),
    );
    expect(find.text('Edge Jevification'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Edge Jevification'), findsNothing);
  });

  testWidgets('reduzir animações durante a espera libera a home', (
    tester,
  ) async {
    final reduceMotion = ValueNotifier(false);
    addTearDown(reduceMotion.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: reduceMotion,
          builder: (context, value, child) => MediaQuery(
            data: MediaQueryData(disableAnimations: value),
            child: child!,
          ),
          child: const StartupReveal(ready: false, child: Text('Home')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1700));
    reduceMotion.value = true;
    await tester.pumpAndSettle();
    expect(find.text('Edge Jevification'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a composição cabe em um celular compacto com texto ampliado', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: StartupReveal(child: Text('Home')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a abertura desenha limpa no tamanho de um celular', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: RepaintBoundary(
          key: ValueKey('startup'),
          child: StartupReveal(child: ColoredBox(color: Colors.white)),
        ),
      ),
    );
    // O primeiro pump dispara o postFrameCallback e arma o ticker; sem ele o golden congelaria
    // no quadro zero, antes de a animação existir.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await expectLater(
      find.byKey(const ValueKey('startup')),
      matchesGoldenFile('goldens/startup.png'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
