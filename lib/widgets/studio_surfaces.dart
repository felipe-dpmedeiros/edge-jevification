import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'lumen_logo.dart';
import '../l10n/localization.dart';

/// Cabeçalho de aba: título, ação à direita e, quando faz falta, uma linha de apoio e um controle
/// preso embaixo. Sem linha divisória: a separação vem do tom das superfícies.
class LumenHeader extends StatelessWidget {
  const LumenHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
    this.showMark = true,
    this.onBack,
    this.bottom,
  });

  final String title;
  final String? subtitle;
  final Widget? action;

  /// A marca do app. Fica nas abas; sai nas telas empilhadas, onde o lugar é da seta de voltar.
  final bool showMark;
  final VoidCallback? onBack;

  /// Conteúdo preso abaixo do título (um seletor de modo, um filtro).
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SafeArea(
      bottom: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              LumenSpace.gutter,
              LumenSpace.x2,
              LumenSpace.x1,
              LumenSpace.x2,
            ),
            child: Row(
              children: [
                if (onBack != null) ...[
                  IconButton(
                    onPressed: onBack,
                    tooltip: context.l10n.back,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const SizedBox(width: LumenSpace.x1),
                ] else if (showMark) ...[
                  const LumenMark(),
                  const SizedBox(width: LumenSpace.x3),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: text.titleLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: text.bodySmall,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (action != null) ...[
                  const SizedBox(width: LumenSpace.x2),
                  action!,
                ],
              ],
            ),
          ),
          if (bottom != null)
            Padding(
              padding: const EdgeInsets.only(bottom: LumenSpace.x2),
              child: bottom,
            ),
        ],
      ),
    );
  }
}

/// A mesma marca da abertura, com altura visível de 24 dp no cabeçalho.
class LumenMark extends StatelessWidget {
  const LumenMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Edge Jevification',
    image: true,
    child: SizedBox.square(
      dimension: size,
      // A grade ocupa 51,5 das 108 unidades do viewport (o resto é o respiro do ícone adaptativo).
      child: Transform.scale(scale: 108 / 51.5, child: const LumenLogo()),
    ),
  );
}

/// Rótulo de seção, em versalete. O `trailing` é para o dado que resume a seção (contagem,
/// espaço livre), não para uma ação.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Row(
      children: [
        Expanded(
          child: Text(
            text.toUpperCase(),
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.solid = false,
  });

  final String label;
  final Color color;
  final IconData? icon;

  /// Preenchida: para o estado que a tela quer que seja lido primeiro.
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final foreground = solid ? LumenColors.ink : color;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? color : color.withValues(alpha: 0.14),
        borderRadius: LumenRadius.pillAll,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: foreground),
              const SizedBox(width: LumenSpace.x1),
            ],
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: foreground,
                fontFeatures: tabularFigures,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bloco tonal: a superfície do cartão, sem borda. [accent] tinge a borda do bloco que está ativo
/// ou rodando; [tone] escolhe o nível da superfície.
class LumenCard extends StatelessWidget {
  const LumenCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(LumenSpace.x4),
    this.onTap,
    this.accent,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? accent;

  /// Nível da superfície; padrão `surfaceContainer`.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = Padding(padding: padding, child: child);
    return Material(
      color: color ?? scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: LumenRadius.mdAll,
        side: accent == null
            ? BorderSide.none
            : BorderSide(color: accent!.withValues(alpha: 0.55)),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

enum NoticeTone { info, warn, error, good }

/// Aviso em bloco tonal; a cor sai do tom.
class NoticeBox extends StatelessWidget {
  const NoticeBox(
    this.message, {
    super.key,
    this.tone = NoticeTone.info,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final NoticeTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  Color get _color => switch (tone) {
    NoticeTone.info => LumenColors.cyan,
    NoticeTone.warn => LumenColors.amber,
    NoticeTone.error => LumenColors.coral,
    NoticeTone.good => LumenColors.acid,
  };

  IconData get _icon => switch (tone) {
    NoticeTone.info => Icons.info_outline_rounded,
    NoticeTone.warn => Icons.warning_amber_rounded,
    NoticeTone.error => Icons.error_outline_rounded,
    NoticeTone.good => Icons.check_circle_outline_rounded,
  };

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: _color.withValues(alpha: 0.10),
        borderRadius: LumenRadius.mdAll,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LumenSpace.x3,
          LumenSpace.x3,
          LumenSpace.x3,
          LumenSpace.x3,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_icon, color: _color, size: 20),
            const SizedBox(width: LumenSpace.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: LumenColors.paper),
                  ),
                  if (actionLabel != null && onAction != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: onAction,
                        style: TextButton.styleFrom(
                          foregroundColor: _color,
                          padding: EdgeInsets.zero,
                        ),
                        child: Text(actionLabel!),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Estado vazio de uma tela inteira: ícone, o que está faltando e o que fazer a respeito.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: LumenSpace.x8,
          vertical: LumenSpace.x6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: LumenRadius.mdAll,
              ),
              child: Icon(icon, size: 28, color: scheme.onSecondaryContainer),
            ),
            const SizedBox(height: LumenSpace.x5),
            Text(title, style: text.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: LumenSpace.x2),
            Text(message, style: text.bodyMedium, textAlign: TextAlign.center),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: LumenSpace.x6),
              Wrap(
                spacing: LumenSpace.x2,
                runSpacing: LumenSpace.x2,
                alignment: WrapAlignment.center,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
