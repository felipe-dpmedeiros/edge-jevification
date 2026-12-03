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
            title: 'Editar',
            subtitle: 'Uma foto, seis jeitos de refazer e três de animar.',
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
                      childAspectRatio: _tileAspect,
                      children: [
                        for (final option in JevTask.edits)
                          _TaskTile(
                            icon: _icon(option),
                            label: option.label,
                            selected: option == task,
                            onTap: () => draft.setJevTask(option),
                          ),
                      ],
                    ),
                    const SizedBox(height: LumenSpace.x4),
                    const SectionLabel('Animar (GIF)'),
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
                                  label: option.label,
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
                    Text(task.summary, style: text.bodyMedium),
                    if (task.animated) ...[
                      const SizedBox(height: LumenSpace.x1),
                      Text(
                        'Sai um GIF de 512 × 512 que se repete a cada 2,4 s.',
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
                            : 'Vale uma foto comum: o modelo estima a profundidade antes. Um mapa de '
                                  'profundidade (claro é perto, escuro é longe) também serve.',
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
                            ? 'Escolha uma foto'
                            : needsCaption
                            ? 'Descreva a imagem'
                            : task.animated
                            ? 'Animar · ${task.label}'
                            : 'Editar · ${task.label}',
                      ),
                    ),
                    const SizedBox(height: LumenSpace.x2),
                    Text(
                      task.animated
                          // O primeiro efeito lê a foto e decide o mapa; o seguinte reaproveita os dois.
                          ? 'O primeiro GIF de uma foto leva ~1 min num celular com 4 núcleos rápidos; '
                                'outro efeito na mesma foto, de 1 a 25 s. A passada aparece ao vivo em Criar.'
                          : 'A primeira edição de uma foto leva ~30 s num celular com 4 núcleos rápidos; '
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
