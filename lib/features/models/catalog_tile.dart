import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../widgets/studio_widgets.dart';

/// A ação que cabe agora num cartão do catálogo (Usar, Baixar, Cancelar).
class TileAction {
  const TileAction(this.label, this.onPressed, {this.icon});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
}

/// O cartão compacto da aba Modelos. Imagem, voz, música e edição leem do mesmo jeito: o tipo, o
/// nome, o papel e o tamanho, as capacidades, o estado e a ação que cabe agora. Tocar no cartão
/// abre os detalhes; a ação é tonal, porque a tela não tem um único primário.
class CatalogTile extends StatelessWidget {
  const CatalogTile({
    super.key,
    required this.icon,
    required this.accent,
    required this.title,
    required this.meta,
    this.capabilities,
    this.detail,
    this.badges = const [],
    this.state,
    this.stateColor,
    this.progress,
    this.action,
    this.secondary,
    this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final Color accent;
  final String title;

  /// "Equilibrado · 2,59 GB", "Voz · 3 vozes · 190 MB · Apache-2.0".
  final String meta;
  final Widget? capabilities;

  /// A linha que decide a escolha: o tempo neste aparelho, ou o que o complemento faz.
  final String? detail;
  final List<Widget> badges;

  /// "No aparelho", "Baixando 42 %", "Falhou". Nulo quando não há o que dizer.
  final String? state;
  final Color? stateColor;

  /// Progresso do download, de 0 a 1, quando está baixando.
  final double? progress;
  final TileAction? action;

  /// Ação ao lado da principal (o seletor de acelerador do assistente, por exemplo).
  final Widget? secondary;
  final VoidCallback? onTap;

  /// O modelo em uso em Criar: o cartão ganha o tom de seleção.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final action = this.action;
    return LumenCard(
      onTap: onTap,
      color: selected ? LumenColors.selected : null,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: LumenRadius.smAll,
                ),
                child: Icon(icon, size: 22, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: text.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      style: text.bodySmall?.copyWith(
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4, top: 8),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          if (capabilities != null) ...[
            const SizedBox(height: 10),
            capabilities!,
          ],
          if (detail != null) ...[
            const SizedBox(height: 8),
            Text(
              detail!,
              style: text.bodySmall?.copyWith(fontFeatures: tabularFigures),
            ),
          ],
          if (badges.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: badges),
          ],
          if (progress != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: LumenRadius.pillAll,
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: LumenColors.line,
              ),
            ),
          ],
          if (secondary != null) ...[
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerRight, child: secondary!),
          ],
          if (state != null || action != null) ...[
            const SizedBox(height: 8),
            // O estado à esquerda (quebra em duas linhas se precisar) e a ação à direita: com
            // texto grande o botão nunca é empurrado para fora nem para a linha de baixo.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: LumenSpace.touch),
              child: Row(
                children: [
                  Expanded(
                    child: state == null
                        ? const SizedBox.shrink()
                        : Text(
                            state!,
                            maxLines: 2,
                            style: text.labelLarge?.copyWith(
                              color: stateColor ?? scheme.onSurfaceVariant,
                              fontFeatures: tabularFigures,
                            ),
                          ),
                  ),
                  if (action != null) ...[
                    const SizedBox(width: 8),
                    // No cartão em uso o tom do botão tonal some no fundo selecionado: lá ele
                    // vira contornado.
                    selected
                        ? OutlinedButton.icon(
                            onPressed: action.onPressed,
                            icon: Icon(
                              action.icon ?? Icons.arrow_forward_rounded,
                            ),
                            label: Text(action.label),
                          )
                        : FilledButton.tonalIcon(
                            onPressed: action.onPressed,
                            icon: Icon(
                              action.icon ?? Icons.arrow_forward_rounded,
                            ),
                            label: Text(action.label),
                          ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Selo pequeno de um cartão ("Clona voz", "Pede letra", "Experimental").
class TileBadge extends StatelessWidget {
  const TileBadge(this.label, {super.key, this.icon, this.color});

  final String label;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) => StatusPill(
    label: label,
    icon: icon,
    color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
  );
}
