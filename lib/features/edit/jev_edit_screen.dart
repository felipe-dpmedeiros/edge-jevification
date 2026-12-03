import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/ai_host.dart';
import '../../core/catalog/capabilities.dart';
import '../../core/catalog/catalog_scope.dart';
import '../../core/catalog/model_card.dart' show Capability;
import '../../main.dart' show StudioScope;
import '../../theme/app_theme.dart';
import '../../widgets/studio_widgets.dart';
import '../create/create_draft.dart';
import '../create/image/photo_modes.dart';
import '../../l10n/domain_copy.dart';
import '../../l10n/localization.dart';

/// A aba Editar: uma foto e uma das seis tarefas do Jeveration (anime, Ghibli, aquarela, colorir,
/// desenho ou profundidade virando imagem) ou um dos três efeitos animados (Foto 3D, Foco, Luz),
/// que saem como GIF. O pedido vai pelo mesmo rascunho do Criar, onde a passada aparece ao vivo e
/// o resultado entra na galeria.
class JevEditScreen extends StatelessWidget {
  const JevEditScreen({
    super.key,
    required this.draft,
    required this.onStart,
    this.onOpenSettings,
  });

  final CreateDraft draft;

  /// Leva para Criar e começa a edição.
  final VoidCallback onStart;
  final VoidCallback? onOpenSettings;

  static IconData _icon(JevTask task) => switch (task) {
    JevTask.anime => Icons.animation_rounded,
    JevTask.ghibli => Icons.cottage_outlined,
    JevTask.watercolor => Icons.brush_outlined,
    JevTask.colorize => Icons.palette_outlined,
    JevTask.hed => Icons.gesture_rounded,
    JevTask.depth => Icons.layers_outlined,
    JevTask.gif3d => Icons.view_in_ar_rounded,
    JevTask.gifFocus => Icons.center_focus_strong_outlined,
    JevTask.gifLight => Icons.wb_sunny_outlined,
  };

  /// Os blocos têm a mesma altura nos dois grupos: a das seis tarefas, em duas colunas.
  static const _tileAspect = 2.6;

  Future<void> _pick() async {
    final picked = await AiHost.pickImage();
    if (picked == null) return;
    draft.setPhotos([picked], mode: PhotoMode.edit);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.of(context);
    final running = StudioScope.of(context).isRunning;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Column(
        children: [
          LumenHeader(
            title: context.l10n.edit,
            subtitle: context.l10n.editIntro,
            action: onOpenSettings == null
                ? null
                : IconButton(
                    tooltip: context.l10n.settings,
                    onPressed: onOpenSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: draft,
              builder: (context, _) {
                final task = draft.jevTask;
                final photo = draft.hasPhoto ? draft.photos.first : null;
                final selection = catalog.selection;
                final state = photo == null || selection == null
                    ? null
                    : Capabilities.stateOf(
                        catalog.snapshot,
                        selection,
                        Capability.referenceEdit,
                      );
                final needsCaption = task.needsCaption && !draft.hasText;
                final canStart =
                    photo != null &&
                    !running &&
                    !needsCaption &&
                    state?.readiness != Readiness.unavailable;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(
                    LumenSpace.gutter,
                    LumenSpace.x2,
                    LumenSpace.gutter,
                    LumenSpace.x6,
                  ),
                  children: [
                    _PhotoSlot(photo: photo, onPick: _pick),
                    const SizedBox(height: LumenSpace.x5),
                    SectionLabel(context.l10n.photoTask),
                    const SizedBox(height: LumenSpace.x2),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: LumenSpace.x2,
                      crossAxisSpacing: LumenSpace.x2,
                      childAspectRatio: _tileAspect,
                      children: [
                        for (final option in JevTask.edits)
                          _TaskTile(
                            icon: _icon(option),
                            label: option.localizedLabel(context.l10n),
                            selected: option == task,
                            onTap: () => draft.setJevTask(option),
                          ),
                      ],
                    ),
                    const SizedBox(height: LumenSpace.x4),
                    SectionLabel(context.l10n.animateGif),
                    const SizedBox(height: LumenSpace.x2),
                    // Três em uma linha, da altura das tarefas acima.
                    LayoutBuilder(
                      builder: (context, constraints) => SizedBox(
                        height:
                            (constraints.maxWidth - LumenSpace.x2) /
                            2 /
                            _tileAspect,
                        child: Row(
                          // Esticados: centralizados, os blocos encolhiam à altura do texto.
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (index, option)
                                in JevTask.animations.indexed) ...[
                              if (index > 0)
                                const SizedBox(width: LumenSpace.x2),
                              Expanded(
                                child: _TaskTile(
                                  icon: _icon(option),
                                  label: option.localizedLabel(context.l10n),
                                  selected: option == task,
                                  onTap: () => draft.setJevTask(option),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: LumenSpace.x2),
                    Text(
                      task.localizedSummary(context.l10n),
                      style: text.bodyMedium,
                    ),
                    if (task.animated) ...[
                      const SizedBox(height: LumenSpace.x1),
                      Text(
                        context.l10n.gifLoopDescription,
                        style: text.bodySmall,
                      ),
                    ],
                    if (task.needsCaption) ...[
                      const SizedBox(height: LumenSpace.x4),
                      TextField(
                        controller: draft.prompt,
                        minLines: 2,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          labelText: context.l10n.imageContents,
                          hintText: context.l10n.editPromptExample,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: LumenSpace.x1),
                      Text(
                        task == JevTask.hed
                            ? context.l10n.drawingHelp
                            : context.l10n.depthHelp,
                        style: text.bodySmall,
                      ),
                    ],
                    if (state != null && !state.ready) ...[
                      const SizedBox(height: LumenSpace.x4),
                      PhotoStateAction(catalog: catalog, state: state),
                    ],
                    const SizedBox(height: LumenSpace.x5),
                    FilledButton.icon(
                      onPressed: canStart ? onStart : null,
                      icon: Icon(
                        task.animated
                            ? Icons.gif_box_outlined
                            : Icons.auto_fix_high_rounded,
                      ),
                      label: Text(
                        photo == null
                            ? context.l10n.pickPhoto
                            : needsCaption
                            ? context.l10n.describeImage
                            : task.animated
                            ? context.l10n.animateWithTask(
                                task.localizedLabel(context.l10n),
                              )
                            : context.l10n.editWithTask(
                                task.localizedLabel(context.l10n),
                              ),
                      ),
                    ),
                    const SizedBox(height: LumenSpace.x2),
                    Text(
                      task.animated
                          // O primeiro efeito lê a foto e decide o mapa; o seguinte reaproveita os dois.
                          ? context.l10n.gifTimeEstimate
                          : context.l10n.editTimeEstimate,
                      style: text.bodySmall,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Um bloco de tarefa: o ícone e o nome, aceso quando escolhido.
class _TaskTile extends StatelessWidget {
  const _TaskTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? scheme.secondaryContainer : scheme.surfaceContainer,
        borderRadius: LumenRadius.mdAll,
        child: InkWell(
          borderRadius: LumenRadius.mdAll,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: LumenSpace.x3),
            child: Row(
              children: [
                Icon(icon, size: 22),
                const SizedBox(width: LumenSpace.x2),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoSlot extends StatelessWidget {
  const _PhotoSlot({required this.photo, required this.onPick});

  final ImageSourceRef? photo;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final source = photo;
    return AspectRatio(
      aspectRatio: 1,
      child: Material(
        color: scheme.surfaceContainer,
        borderRadius: LumenRadius.mdAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPick,
          child: source == null
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.add_photo_alternate_outlined, size: 48),
                    const SizedBox(height: LumenSpace.x2),
                    Text(
                      context.l10n.choosePhoto,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: LumenSpace.x1),
                    Text(
                      context.l10n.photoCropInfo,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                )
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    source.kind == 'asset'
                        ? Image.asset(source.value, fit: BoxFit.cover)
                        : Image.file(
                            File(source.value),
                            fit: BoxFit.cover,
                            cacheWidth: 1024,
                          ),
                    Positioned(
                      right: LumenSpace.x2,
                      bottom: LumenSpace.x2,
                      child: FilledButton.tonalIcon(
                        onPressed: onPick,
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: Text(context.l10n.changePhoto),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
