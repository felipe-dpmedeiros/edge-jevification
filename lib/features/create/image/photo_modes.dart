import 'package:flutter/material.dart';

import '../../../core/catalog/capabilities.dart';
import '../../../core/catalog/catalog_controller.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../create_draft.dart';
import '../../../core/formatting.dart';
import '../../../l10n/domain_copy.dart';
import '../../../l10n/localization.dart';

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

  String _summary(BuildContext context) =>
      summary ??
      switch (mode) {
        PhotoMode.edit => context.l10n.editPhotoDescription,
        PhotoMode.base => context.l10n.basePhotoDescription,
        PhotoMode.combine => context.l10n.combinePhotosDescription,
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
      Readiness.needsDownload => StatusPill(
        label: context.l10n.downloadStatus,
        color: LumenColors.amber,
        icon: Icons.download_rounded,
      ),
      Readiness.unavailable => StatusPill(
        label: context.l10n.unavailable,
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
                        mode.localizedLabel(context.l10n),
                        style: text.titleSmall?.copyWith(color: foreground),
                      ),
                      Text(
                        needsMorePhotos
                            ? context.l10n.addPhotoToCombine
                            : _summary(context),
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
            context.l10n.photoAddonDownloading(
              (variant!.progress * 100).round(),
            ),
          );
        }
        final what =
            state.addOn?.localizedLabel(context.l10n) ??
            catalog.selectedCard?.name ??
            context.l10n.theModel;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.l10n.downloadPhotoDependency(what),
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
              label: Text(
                context.l10n.downloadFor(
                  formatBytes(state.bytes),
                  context.l10n.usePhotoPurpose,
                ),
              ),
            ),
          ],
        );
      case Readiness.unavailable:
        final alternative = state.alternative;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NoticeBox(
              localizedPhotoIssue(context.l10n, state, catalog.selectedCard),
              tone: NoticeTone.warn,
            ),
            if (alternative != null) ...[
              const SizedBox(height: LumenSpace.x2),
              OutlinedButton.icon(
                onPressed: () => catalog.selectCard(alternative.id),
                icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                label: Text(context.l10n.switchToPhotoModel(alternative.name)),
              ),
            ],
          ],
        );
    }
  }
}
