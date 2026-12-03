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

/// A aba Editar: uma foto e uma das seis tarefas do Jeveration (anime, Ghibli, aquarela, colorir,
/// desenho ou profundidade virando imagem). O pedido vai pelo mesmo rascunho do Criar, onde a
/// passada aparece ao vivo e a imagem pronta entra na galeria.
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
  };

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
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Column(
        children: [
          LumenHeader(
            title: 'Editar',
            subtitle: 'Uma foto, seis jeitos de refazer.',
            action: onOpenSettings == null
                ? null
                : IconButton(
                    tooltip: 'Ajustes',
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
                    const SectionLabel('O que fazer com a foto'),
                    const SizedBox(height: LumenSpace.x2),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: LumenSpace.x2,
                      crossAxisSpacing: LumenSpace.x2,
                      childAspectRatio: 2.6,
                      children: [
                        for (final option in JevTask.values)
                          Semantics(
                            selected: option == task,
                            button: true,
                            child: Material(
                              color: option == task
                                  ? scheme.secondaryContainer
                                  : scheme.surfaceContainer,
                              borderRadius: LumenRadius.mdAll,
                              child: InkWell(
                                borderRadius: LumenRadius.mdAll,
                                onTap: () => draft.setJevTask(option),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: LumenSpace.x3,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(_icon(option), size: 22),
                                      const SizedBox(width: LumenSpace.x2),
                                      Expanded(
                                        child: Text(
                                          option.label,
                                          style: text.titleSmall,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: LumenSpace.x2),
                    Text(task.summary, style: text.bodyMedium),
                    if (task.needsCaption) ...[
                      const SizedBox(height: LumenSpace.x4),
                      TextField(
                        controller: draft.prompt,
                        minLines: 2,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'O que a imagem deve mostrar',
                          hintText:
                              'Em inglês: a white puppy in a field of yellow flowers',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: LumenSpace.x1),
                      Text(
                        task == JevTask.hed
                            ? 'A foto deve ser um desenho: traços brancos num fundo preto.'
                            : 'A foto deve ser um mapa de profundidade: claro é perto, escuro é longe.',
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
                      icon: const Icon(Icons.auto_fix_high_rounded),
                      label: Text(
                        photo == null
                            ? 'Escolha uma foto'
                            : needsCaption
                            ? 'Descreva a imagem'
                            : 'Editar · ${task.label}',
                      ),
                    ),
                    const SizedBox(height: LumenSpace.x2),
                    Text(
                      'A primeira edição de uma foto leva ~30 s num celular com 4 núcleos rápidos; '
                      'outra versão da mesma foto e tarefa, ~12 s. A passada aparece ao vivo em Criar.',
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
                      'Escolher uma foto',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: LumenSpace.x1),
                    Text(
                      'Ela é recortada no quadrado do centro (512 × 512).',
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
                        label: const Text('Trocar foto'),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
