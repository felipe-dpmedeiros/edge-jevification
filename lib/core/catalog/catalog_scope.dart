import 'package:flutter/widgets.dart';

import 'catalog_controller.dart';

/// Expõe o [CatalogController] da sessão. Quem lê com [of] reconstrói quando o catálogo muda
/// (download andou, escolha trocou); quem só chama métodos usa [read].
class CatalogScope extends InheritedNotifier<CatalogController> {
  const CatalogScope({
    super.key,
    required CatalogController controller,
    required super.child,
  }) : super(notifier: controller);

  static CatalogController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<CatalogScope>();
    assert(scope != null, 'CatalogScope não encontrado na árvore de widgets.');
    return scope!.notifier!;
  }

  static CatalogController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<CatalogScope>();
    assert(scope != null, 'CatalogScope não encontrado na árvore de widgets.');
    return scope!.notifier!;
  }

  static CatalogController? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CatalogScope>()?.notifier;
}
