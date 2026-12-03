import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../kit/design.dart' show showAppSheet;
import '../../l10n/localization.dart';

/// Abre uma folha do app: alça, cantos de 28 e 190 ms, como o kit de Material 3 mede.
Future<T?> showLumenSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) => showAppSheet<T>(context, builder: builder);

/// O corpo padrão de uma folha: título, linha de apoio e o conteúdo, rolável quando não cabe.
class SheetBody extends StatelessWidget {
  const SheetBody({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(
      LumenSpace.gutter,
      0,
      LumenSpace.gutter,
      LumenSpace.x4,
    ),
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SingleChildScrollView(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: text.titleLarge),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: LumenSpace.x1),
              Text(subtitle!, style: text.bodyMedium),
            ],
            const SizedBox(height: LumenSpace.x4),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Uma saída oferecida por [showChoiceSheet].
class SheetChoice<T> {
  const SheetChoice({
    required this.value,
    required this.label,
    required this.icon,
    this.primary = false,
    this.detail,
  });

  final T value;
  final String label;
  final IconData icon;
  final String? detail;

  /// A saída recomendada: é a única preenchida.
  final bool primary;
}

/// Folha de decisão: diz o que impediu a ação e oferece as saídas, com a recomendada preenchida.
/// É o lugar das decisões que o app antes tomava sozinho.
Future<T?> showChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required String body,
  required List<SheetChoice<T>> choices,
}) => showLumenSheet<T>(
  context,
  builder: (sheet) => SheetBody(
    title: title,
    subtitle: body,
    children: [
      for (final choice in choices) ...[
        if (choice.primary)
          FilledButton.icon(
            onPressed: () => Navigator.pop(sheet, choice.value),
            icon: Icon(choice.icon, size: 20),
            label: Text(choice.label),
          )
        else
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(sheet, choice.value),
            icon: Icon(choice.icon, size: 20),
            label: Text(choice.label),
          ),
        if (choice.detail != null)
          Padding(
            padding: const EdgeInsets.only(
              top: LumenSpace.x1,
              left: LumenSpace.x2,
            ),
            child: Text(
              choice.detail!,
              style: Theme.of(sheet).textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: LumenSpace.x2),
      ],
      TextButton(
        onPressed: () => Navigator.pop(sheet),
        child: Text(context.l10n.cancel),
      ),
    ],
  ),
);
