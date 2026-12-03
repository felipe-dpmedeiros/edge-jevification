import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/ai_host.dart';
import '../../../core/catalog/capabilities.dart';
import '../../../core/catalog/catalog_controller.dart';
import '../../../core/catalog/catalog_scope.dart';
import '../../../core/catalog/model_card.dart';
import '../../../design/components/sheets.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../create_draft.dart';
import 'photo_modes.dart';

/// A capacidade de que cada modo de foto precisa no modelo.
Capability capabilityFor(PhotoMode mode) => switch (mode) {
  PhotoMode.edit => Capability.referenceEdit,
  PhotoMode.base => Capability.img2img,
  PhotoMode.combine => Capability.multiReference,
};

/// Abre a galeria, se ainda não há foto, e a folha dos modos.
Future<void> showPhotoSheet(BuildContext context, CreateDraft draft) async {
  if (!draft.hasPhoto) {
    final picked = await AiHost.pickImage();
    if (picked == null || !context.mounted) return;
    final catalog = CatalogScope.read(context);
    final selection = catalog.selection;
    // O modo padrão é o que o modelo atual faz: editar quando ele lê fotos, senão usar como base.
    final edit = selection == null
        ? null
        : Capabilities.stateOf(
            catalog.snapshot,
            selection,
            Capability.referenceEdit,
          );
    draft.setPhotos(
      [picked],
      mode: edit == null || edit.readiness == Readiness.unavailable
          ? PhotoMode.base
          : PhotoMode.edit,
    );
  }
  if (!context.mounted) return;
  await showLumenSheet<void>(context, builder: (_) => PhotoSheet(draft: draft));
}

/// "Usar uma foto": os três modos e o estado de cada um no modelo atual. Pronto, precisa baixar
/// (com o tamanho do complemento) ou indisponível (com o atalho para um modelo que faz).
class PhotoSheet extends StatelessWidget {
  const PhotoSheet({super.key, required this.draft});

  final CreateDraft draft;

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.of(context);
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) {
        final selection = catalog.selection;
        final mode = draft.photoMode;
        final state = selection == null
            ? null
            : Capabilities.stateOf(
                catalog.snapshot,
                selection,
                capabilityFor(mode),
              );
        return SheetBody(
          title: 'Usar uma foto',
          subtitle: catalog.selectedCard == null
              ? null
              : 'Com ${catalog.selectedCard!.name}.',
          children: [
            _PhotoStrip(draft: draft),
            const SizedBox(height: LumenSpace.x5),
            const SectionLabel('Como usar'),
            const SizedBox(height: LumenSpace.x2),
            for (final option in PhotoMode.values) ...[
              PhotoModeRow(
                mode: option,
                // O Jeveration não segue instrução: refaz a foto numa das seis tarefas.
                summary:
                    option == PhotoMode.edit &&
                        (catalog.selectedCard?.isJeveration ?? false)
                    ? 'Refaz a foto numa das tarefas abaixo.'
                    : null,
                selected: option == mode,
                state: selection == null
                    ? null
                    : Capabilities.stateOf(
                        catalog.snapshot,
                        selection,
                        capabilityFor(option),
                      ),
                needsMorePhotos:
                    option == PhotoMode.combine && draft.photos.length < 2,
                onTap: () => _choose(catalog, option),
              ),
              const SizedBox(height: LumenSpace.x2),
            ],
            if (mode == PhotoMode.edit &&
                (catalog.selectedCard?.isJeveration ?? false)) ...[
              const SizedBox(height: LumenSpace.x3),
              const SectionLabel('O que fazer com a foto'),
              const SizedBox(height: LumenSpace.x2),
              _JevTasks(draft: draft),
            ],
            if (mode == PhotoMode.base) ...[
              const SizedBox(height: LumenSpace.x2),
              SliderField(
                label: 'Quanto mudar',
                valueLabel: '${(draft.strength * 100).round()}%',
                value: draft.strength,
                min: 0.25,
                max: 0.95,
                divisions: 14,
                onChanged: draft.setStrength,
                help:
                    'Pouco mantém a foto; muito usa só as cores e a composição.',
              ),
            ],
            if (state != null) ...[
              const SizedBox(height: LumenSpace.x3),
              PhotoStateAction(catalog: catalog, state: state),
            ],
            const SizedBox(height: LumenSpace.x4),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () {
                    draft.clearPhotos();
                    Navigator.pop(context);
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: LumenColors.coral,
                  ),
                  icon: const Icon(Icons.hide_image_outlined, size: 20),
                  label: const Text('Tirar a foto'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Pronto'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// Escolher um modo pronto que só precisa de um complemento já baixado liga o complemento.
  void _choose(CatalogController catalog, PhotoMode mode) {
    draft.setPhotoMode(mode);
    final selection = catalog.selection;
    if (selection == null) return;
    final state = Capabilities.stateOf(
      catalog.snapshot,
      selection,
      capabilityFor(mode),
    );
    if (state.needsToggle && state.target != null) {
      catalog.select(state.target!);
    }
  }
}

/// As tarefas do Jeveration em chips (as seis edições e, à parte, os três efeitos animados) e o
/// que a escolhida faz.
class _JevTasks extends StatelessWidget {
  const _JevTasks({required this.draft});

  final CreateDraft draft;

  @override
  Widget build(BuildContext context) {
    final task = draft.jevTask;
    Widget chips(List<JevTask> options) => Wrap(
      spacing: LumenSpace.x2,
      runSpacing: LumenSpace.x2,
      children: [
        for (final option in options)
          ChoiceChip(
            label: Text(option.label),
            selected: option == task,
            onSelected: (_) => draft.setJevTask(option),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        chips(JevTask.edits),
        const SizedBox(height: LumenSpace.x3),
        const SectionLabel('Animar (GIF)'),
        const SizedBox(height: LumenSpace.x2),
        chips(JevTask.animations),
        const SizedBox(height: LumenSpace.x2),
        Text(
          task.needsCaption
              ? '${task.summary} Escreva a descrição em inglês.'
              : task.animated
              ? '${task.summary} Sai um GIF; a descrição não é usada.'
              : '${task.summary} A descrição não é usada.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _PhotoStrip extends StatelessWidget {
  const _PhotoStrip({required this.draft});

  final CreateDraft draft;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 88,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (var index = 0; index < draft.photos.length; index++) ...[
            Stack(
              children: [
                ClipRRect(
                  borderRadius: LumenRadius.mdAll,
                  child: SizedBox.square(
                    dimension: 88,
                    child: _thumb(draft.photos[index]),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: IconButton(
                    tooltip: 'Tirar esta foto',
                    style: IconButton.styleFrom(
                      backgroundColor: LumenColors.mediaChrome,
                    ),
                    onPressed: () =>
                        draft.setPhotos([...draft.photos]..removeAt(index)),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: LumenSpace.x2),
          ],
          if (draft.photos.length < 3)
            Material(
              color: scheme.surfaceContainer,
              borderRadius: LumenRadius.mdAll,
              child: InkWell(
                borderRadius: LumenRadius.mdAll,
                onTap: () async {
                  final picked = await AiHost.pickImage();
                  if (picked != null) {
                    draft.setPhotos([...draft.photos, picked]);
                  }
                },
                child: SizedBox.square(
                  dimension: 88,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.add_photo_alternate_outlined),
                      const SizedBox(height: LumenSpace.x1),
                      Text(
                        draft.photos.isEmpty ? 'Escolher' : 'Adicionar',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _thumb(ImageSourceRef source) => source.kind == 'asset'
      ? Image.asset(source.value, fit: BoxFit.cover)
      : Image.file(File(source.value), fit: BoxFit.cover, cacheWidth: 264);
}

/// Rótulo do chip de foto no compositor: "Editar esta foto", "Usar como base · 65%", "Combinar 2".
/// No Jeveration ([jeveration]) a edição mostra a tarefa: "Anime", "Colorir".
String photoChipLabel(CreateDraft draft, {bool jeveration = false}) =>
    switch (draft.photoMode) {
      PhotoMode.edit when jeveration => draft.jevTask.label,
      PhotoMode.edit => 'Editar esta foto',
      PhotoMode.base => 'Base · ${(draft.strength * 100).round()}%',
      PhotoMode.combine => 'Combinar ${draft.photos.length}',
    };

/// O estado da foto no modelo atual, para o compositor avisar antes do Gerar.
CapabilityState? photoState(CatalogController catalog, CreateDraft draft) {
  final selection = catalog.selection;
  if (!draft.hasPhoto || selection == null) return null;
  return Capabilities.stateOf(
    catalog.snapshot,
    selection,
    capabilityFor(draft.photoMode),
  );
}

/// O Jeveration está editando a foto: a tarefa vai no pedido.
bool jevEditing(CatalogController catalog, CreateDraft draft) =>
    (catalog.selectedCard?.isJeveration ?? false) &&
    draft.hasPhoto &&
    draft.photoMode == PhotoMode.edit;

/// Gerar sem texto: as tarefas do Jeveration que não pedem legenda (estilos, colorir e os efeitos
/// animados).
bool promptOptional(CatalogController catalog, CreateDraft draft) =>
    jevEditing(catalog, draft) && !draft.jevTask.needsCaption;

/// Variante de [ModelSelection] usada pelo gerador quando a foto pede um complemento já baixado.
ModelSelection? photoTarget(CatalogController catalog, CreateDraft draft) =>
    photoState(catalog, draft)?.target;
