import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/design/components/model_row.dart';
import 'package:edge_jevification/theme/app_theme.dart';

import 'support/catalog_fixture.dart';

/// O ícone de "Editar fotos" no seletor mostra só o tamanho do complemento: a base que falta é
/// do cartão, e não da edição.
void main() {
  const plain = ModelSelection(cardId: 'jeveration', recipeId: 'instant');

  Future<void> pumpIcons(WidgetTester tester, Set<String> installed) {
    final card = CatalogSnapshot.fromMap(
      catalogFixture(installed: installed),
    ).card('jeveration')!;
    return tester.pumpWidget(
      MaterialApp(
        theme: buildLumenTheme(),
        home: Scaffold(
          body: CapabilityIcons(card: card, selection: plain),
        ),
      ),
    );
  }

  testWidgets(
    'nada baixado: o complemento custa 385 MB, não o pacote inteiro',
    (tester) async {
      await pumpIcons(tester, const {});
      expect(find.text('+385 MB'), findsOneWidget);
      expect(find.textContaining('4,67 GB'), findsNothing);
    },
  );

  testWidgets('com a base no aparelho: os mesmos 385 MB', (tester) async {
    await pumpIcons(tester, const {jevPack});
    expect(find.text('+385 MB'), findsOneWidget);
  });

  testWidgets('com a edição baixada: só o ícone, sem tamanho', (tester) async {
    await pumpIcons(tester, const {jevEditPack});
    expect(find.byIcon(Icons.add_photo_alternate_outlined), findsOneWidget);
    expect(find.textContaining('MB'), findsNothing);
  });
}
