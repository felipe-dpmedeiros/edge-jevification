import 'package:flutter/material.dart';

import '../../../core/catalog/capabilities.dart';
import '../../../core/catalog/catalog_controller.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../create_draft.dart';

class PhotoModeRow extends StatelessWidget {
  const PhotoModeRow({
    super.key,
    required this.mode,
    required this.selected,
    required this.state,
    required this.needsMorePhotos,
    required this.onTap,
    this.summary,
  });

  final PhotoMode mode;
  final bool selected;
  final CapabilityState? state;
  final bool needsMorePhotos;
  final VoidCallback onTap;

  /// O que o modo faz neste modelo, quando difere do texto padrão.
  final String? summary;

  String get _summary =>
      summary ??
      switch (mode) {
        PhotoMode.edit => 'O modelo lê a foto e segue a sua instrução.',
        PhotoMode.base => 'A imagem parte da foto; você decide quanto muda.',
        PhotoMode.combine => 'Duas ou três fotos numa instrução só.',
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final foreground = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    final badge = switch (state?.readiness) {
      Readiness.ready => null,
      Readiness.needsDownload => const StatusPill(
        label: 'baixar',
        color: LumenColors.amber,
        icon: Icons.download_rounded,
      ),
      Readiness.unavailable => const StatusPill(
        label: 'indisponível',
        color: LumenColors.muted,
      ),
      null => null,
    };
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? scheme.secondaryContainer : scheme.surfaceContainer,
        borderRadius: LumenRadius.mdAll,
        child: InkWell(
          onTap: onTap,
          borderRadius: LumenRadius.mdAll,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LumenSpace.x4,
              vertical: LumenSpace.x3,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        mode.label,
                        style: text.titleSmall?.copyWith(color: foreground),
                      ),
                      Text(
                        needsMorePhotos
                            ? 'Adicione outra foto para combinar.'
                            : _summary,
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (badge != null) badge,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// O que fazer quando o modo escolhido não está pronto no modelo atual.
class PhotoStateAction extends StatelessWidget {
  const PhotoStateAction({
    super.key,
    required this.catalog,
    required this.state,
  });

  final CatalogController catalog;
  final CapabilityState state;

  @override
  Widget build(BuildContext context) {
    switch (state.readiness) {
      case Readiness.ready:
        return const SizedBox.shrink();
      case Readiness.needsDownload:
        final target = state.target!;
        final variant = catalog.snapshot
            .card(target.cardId)
            ?.variantFor(target);
        if (variant?.installing ?? false) {
          return NoticeBox(
            'Baixando: ${(variant!.progress * 100).round()}%. A foto funciona quando terminar.',
          );
        }
        final what =
            state.addOn?.label ?? catalog.selectedCard?.name ?? 'o modelo';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Falta baixar "$what" neste aparelho.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: LumenSpace.x2),
            OutlinedButton.icon(
              onPressed: () async {
                catalog.select(target);
                final error = await catalog.install(target);
                if (error != null && context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(error)));
                }
              },
              icon: const Icon(Icons.download_rounded, size: 20),
              label: Text(state.downloadLabel('usar foto')),
            ),
          ],
        );
      case Readiness.unavailable:
        final alternative = state.alternative;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NoticeBox(
              state.reason ?? 'Este modelo não usa foto assim.',
              tone: NoticeTone.warn,
            ),
            if (alternative != null) ...[
              const SizedBox(height: LumenSpace.x2),
              OutlinedButton.icon(
                onPressed: () => catalog.selectCard(alternative.id),
                icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                label: Text('Trocar para ${alternative.name}'),
              ),
            ],
          ],
        );
    }
  }
}
