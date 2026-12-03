import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/catalog/capabilities.dart';
import '../../../theme/app_theme.dart';
import '../create_draft.dart';
import 'photo_sheet.dart';
import '../../../l10n/domain_copy.dart';
import '../../../l10n/localization.dart';

/// O compositor: a descrição e, logo abaixo, Melhorar, Usar foto e Estilo. Durante a geração ele
/// recolhe para uma linha, e o palco fica com a run.
class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.draft,
    required this.enabled,
    required this.collapsed,
    required this.improving,
    required this.photoState,
    this.onImprove,
    required this.onPhoto,
    required this.onStyle,
    this.focusNode,
    this.photoLabel,
  });

  final CreateDraft draft;
  final bool enabled;
  final bool collapsed;
  final bool improving;

  /// Estado da foto no modelo atual (nulo sem foto): o chip fica âmbar se ela não vai funcionar.
  final CapabilityState? photoState;

  /// "Melhorar" a descrição; sem assistente neste app, o chip some quando é nulo.
  final VoidCallback? onImprove;
  final VoidCallback onPhoto;
  final VoidCallback onStyle;
  final FocusNode? focusNode;

  /// Rótulo do chip da foto, quando o modelo dá outro nome ao modo (a tarefa do Jeveration).
  final String? photoLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    if (collapsed) {
      return Material(
        color: scheme.surfaceContainer,
        borderRadius: LumenRadius.mdAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: LumenSpace.x4,
            vertical: LumenSpace.x3,
          ),
          child: Row(
            children: [
              Icon(
                Icons.notes_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: LumenSpace.x3),
              Expanded(
                child: Text(
                  draft.finalPrompt.isEmpty
                      ? context.l10n.noPrompt
                      : draft.finalPrompt,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: LumenRadius.mdAll,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LumenSpace.x4,
          LumenSpace.x1,
          LumenSpace.x3,
          LumenSpace.x2,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: draft.prompt,
              focusNode: focusNode,
              enabled: enabled,
              minLines: 2,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              style: text.bodyLarge,
              decoration: InputDecoration(
                hintText: context.l10n.promptHint,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: LumenSpace.x2),
              ),
            ),
            const SizedBox(height: LumenSpace.x1),
            // Uma linha só: com foto e estilo escolhidos ela rola de lado, em vez de empurrar os
            // chips de receita para fora da tela.
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.hardEdge,
              child: Row(
                spacing: LumenSpace.x2,
                children: [
                  if (onImprove != null)
                    _ComposerChip(
                      icon: Icons.auto_awesome_rounded,
                      label: improving
                          ? context.l10n.improving
                          : context.l10n.improve,
                      busy: improving,
                      onTap: enabled && draft.hasText && !improving
                          ? onImprove
                          : null,
                    ),
                  if (draft.hasPhoto)
                    _PhotoChip(
                      draft: draft,
                      state: photoState,
                      label: photoLabel,
                      onTap: enabled ? onPhoto : null,
                    )
                  else
                    _ComposerChip(
                      icon: Icons.add_photo_alternate_outlined,
                      label: context.l10n.usePhoto,
                      tooltip: context.l10n.useAPhoto,
                      onTap: enabled ? onPhoto : null,
                    ),
                  if (draft.style == null)
                    _ComposerChip(
                      icon: Icons.palette_outlined,
                      label: context.l10n.style,
                      onTap: enabled ? onStyle : null,
                    )
                  else
                    InputChip(
                      avatar: Icon(
                        Icons.palette_outlined,
                        size: 18,
                        color: scheme.onSecondaryContainer,
                      ),
                      label: Text(localizedStyle(draft.style!, context.l10n)),
                      selected: true,
                      showCheckmark: false,
                      onPressed: enabled ? onStyle : null,
                      onDeleted: enabled ? () => draft.setStyle(null) : null,
                      deleteButtonTooltipMessage: context.l10n.removeStyle,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ComposerChip extends StatelessWidget {
  const _ComposerChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final String? tooltip;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ActionChip(
      avatar: busy
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, size: 18, color: scheme.primary),
      label: Text(label),
      tooltip: tooltip,
      backgroundColor: scheme.surfaceContainerHigh,
      // Compacto: as três ações cabem numa linha a 360 dp sem perder o alvo de 48 dp.
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      labelPadding: const EdgeInsets.only(left: 2, right: 6),
      onPressed: onTap,
    );
  }
}

/// A foto anexada: miniatura, o modo e, se o modelo não vai usá-la assim, o âmbar de "atenção".
class _PhotoChip extends StatelessWidget {
  const _PhotoChip({
    required this.draft,
    required this.state,
    required this.onTap,
    this.label,
  });

  final CreateDraft draft;
  final CapabilityState? state;
  final VoidCallback? onTap;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final warning = state != null && !state!.ready;
    final photo = draft.photos.first;
    return InputChip(
      avatar: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: photo.kind == 'file'
            ? Image.file(
                File(photo.value),
                width: 24,
                height: 24,
                fit: BoxFit.cover,
                cacheWidth: 72,
              )
            : const Icon(Icons.image_outlined, size: 18),
      ),
      label: Text(label ?? photoChipLabel(draft, translations: context.l10n)),
      selected: !warning,
      showCheckmark: false,
      backgroundColor: LumenColors.amber.withValues(alpha: 0.14),
      selectedColor: scheme.secondaryContainer,
      labelStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: warning ? LumenColors.amber : scheme.onSecondaryContainer,
      ),
      onPressed: onTap,
      onDeleted: draft.clearPhotos,
      deleteButtonTooltipMessage: context.l10n.removePhoto,
      tooltip: warning
          ? state!.readiness == Readiness.needsDownload
                ? context.l10n.photoComponentMissing
                : context.l10n.localeName == 'pt'
                ? state!.reason ?? context.l10n.modelDoesNotUsePhoto
                : context.l10n.modelDoesNotUsePhoto
          : null,
    );
  }
}
