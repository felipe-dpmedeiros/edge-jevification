import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ai_host.dart';
import '../../core/formatting.dart';
import '../../theme/app_theme.dart';
import '../../widgets/studio_widgets.dart';
import 'image_viewer.dart';
import '../../l10n/domain_copy.dart';
import '../../l10n/localization.dart';

/// A Galeria: imagens em grade com o título fora da miniatura. Tocar numa imagem abre o
/// visualizador; segurar abre o menu curto. Tudo fica no aparelho. Os GIFs dos efeitos animados
/// animam na grade, com a marca "GIF".
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({
    super.key,
    required this.items,
    required this.onEdit,
    required this.onVariation,
    required this.onRecreate,
    required this.onUseAsReference,
    required this.onRefresh,
    required this.onCreate,
    this.animate,
  });

  final List<GalleryItem> items;

  /// Falso enquanto os GIFs da grade devem ficar parados (o motor gerando). Nulo: sempre animam.
  final ValueListenable<bool>? animate;

  /// Abre o editor com esta imagem.
  final ValueChanged<GalleryItem> onEdit;

  /// Criar com a mesma descrição e o mesmo modelo, outra semente.
  final ValueChanged<GalleryItem> onVariation;

  /// Criar com a descrição, a semente e o modelo do sidecar; num GIF, o mesmo efeito em Editar.
  final ValueChanged<GalleryItem> onRecreate;

  /// Criar com esta imagem como foto de referência.
  final ValueChanged<GalleryItem> onUseAsReference;
  final Future<void> Function() onRefresh;
  final VoidCallback onCreate;

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  @override
  Widget build(BuildContext context) {
    final images = widget.items;
    return Scaffold(
      body: Column(
        children: [
          LumenHeader(
            title: context.l10n.gallery,
            subtitle: _subtitle(images.length),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: widget.onRefresh,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (images.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyState(
                        icon: Icons.photo_library_outlined,
                        title: context.l10n.emptyGallery,
                        message: context.l10n.galleryIntro,
                        actions: [
                          FilledButton.icon(
                            onPressed: widget.onCreate,
                            icon: const Icon(
                              Icons.auto_awesome_rounded,
                              size: 18,
                            ),
                            label: Text(context.l10n.create),
                          ),
                        ],
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        LumenSpace.gutter,
                        LumenSpace.x3,
                        LumenSpace.gutter,
                        LumenSpace.x8,
                      ),
                      sliver: _Animating(
                        animate: widget.animate,
                        child: SliverGrid.builder(
                          itemCount: images.length,
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: LumenSpace.x4,
                            crossAxisSpacing: LumenSpace.x3,
                            // A miniatura quadrada e, embaixo, duas linhas de título e uma de dados,
                            // que crescem com o tamanho do texto do sistema.
                            mainAxisExtent: _tileExtent(context),
                          ),
                          itemBuilder: (context, index) {
                            final item = images[index];
                            return _GalleryTile(
                              item: item,
                              onTap: () => _openViewer(images, index),
                              onLongPress: () => _imageMenu(context, item),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Altura de cada célula da grade: o quadrado da foto mais o texto embaixo.
  double _tileExtent(BuildContext context) {
    final width =
        (MediaQuery.sizeOf(context).width -
            LumenSpace.gutter * 2 -
            LumenSpace.x3) /
        2;
    final scaler = MediaQuery.textScalerOf(context);
    final text = Theme.of(context).textTheme;
    // A altura de linha de cada estilo (20/14 e 16/11 no Material 3), com folga de arredondamento.
    double line(TextStyle? style, double size, double height) =>
        scaler.scale(style?.fontSize ?? size) * (style?.height ?? height);
    final title = line(text.labelLarge, 14, 1.43) * 2;
    final meta = line(text.labelSmall, 11, 1.45);
    return (width + 8 + title + 2 + meta + 6).ceilToDouble();
  }

  GalleryActions get _actions => GalleryActions(
    edit: widget.onEdit,
    variation: widget.onVariation,
    recreate: widget.onRecreate,
    useAsReference: widget.onUseAsReference,
    share: _shareImage,
    export: _saveImage,
    details: _showDetails,
    delete: _confirmDelete,
  );

  void _openViewer(List<GalleryItem> images, int index) {
    Navigator.of(context).push(
      ImageViewer.route(items: images, initialIndex: index, actions: _actions),
    );
  }

  String _subtitle(int images) => images == 0
      ? context.l10n.everythingOnDevice
      : context.l10n.galleryCount(images);

  // --- Menus de item ----------------------------------------------------------------------

  Future<void> _imageMenu(BuildContext context, GalleryItem item) async {
    final action = await showModalBottomSheet<_ImageAction>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.save_alt_rounded),
                title: Text(context.l10n.exportToPhotos),
                onTap: () => Navigator.pop(sheetContext, _ImageAction.save),
              ),
              ListTile(
                leading: const Icon(Icons.ios_share_rounded),
                title: Text(context.l10n.share),
                onTap: () => Navigator.pop(sheetContext, _ImageAction.share),
              ),
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: Text(context.l10n.viewDetails),
                onTap: () => Navigator.pop(sheetContext, _ImageAction.details),
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: LumenColors.coral,
                ),
                title: Text(context.l10n.deleteImage),
                onTap: () => Navigator.pop(sheetContext, _ImageAction.delete),
              ),
              const SizedBox(height: LumenSpace.x2),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    switch (action) {
      case _ImageAction.save:
        await _saveImage(context, item);
      case _ImageAction.share:
        await _shareImage(context, item);
      case _ImageAction.details:
        await _showDetails(context, item);
      case _ImageAction.delete:
        await _confirmDelete(context, item);
      case null:
        break;
    }
  }

  Future<void> _saveImage(BuildContext context, GalleryItem item) async {
    try {
      final uri = await AiHostEditing.exportToGallery(item.path);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uri == null
                ? context.l10n.couldNotSave
                : context.l10n.savedToPhotos,
          ),
        ),
      );
    } on PlatformException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            localizedHostError(context.l10n, error.code, error.message),
          ),
        ),
      );
    }
  }

  Future<void> _shareImage(BuildContext context, GalleryItem item) async {
    try {
      await AiHostEditing.shareImage(item.path, text: item.prompt);
    } on PlatformException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            localizedHostError(context.l10n, error.code, error.message),
          ),
        ),
      );
    }
  }

  Future<bool> _confirmDelete(BuildContext context, GalleryItem item) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.deleteImageQuestion),
        content: Text(context.l10n.deleteImageExplanation),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton.tonalIcon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: Text(context.l10n.delete),
            style: FilledButton.styleFrom(foregroundColor: LumenColors.coral),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;

    final messenger = ScaffoldMessenger.of(context);
    try {
      final deleted = await AiHostEditing.deleteGalleryItem(item.path);
      if (deleted) {
        await widget.onRefresh();
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.deletedFromGallery)),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.couldNotDeleteImage)),
        );
      }
      return deleted;
    } on PlatformException catch (error) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(localizedHostError(l10n, error.code, error.message)),
        ),
      );
      return false;
    }
  }

  Future<void> _showDetails(BuildContext context, GalleryItem item) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final hasPrompt = item.prompt?.trim().isNotEmpty == true;
    // Um GIF não vem de uma descrição nem de uma semente: o texto é o nome do efeito.
    final animated = item.isAnimated;
    final details = <(String, String)>[
      if (item.title != null) (context.l10n.session, item.title!),
      if (item.operations.isNotEmpty)
        (context.l10n.operations, item.operations.join(' → ')),
      if (item.modelName != null) (context.l10n.model, item.modelName!),
      if (item.width != null && item.height != null)
        (context.l10n.resolution, '${item.width}×${item.height}'),
      if (animated) (context.l10n.format, context.l10n.loopingGif),
      if (item.elapsedMs != null)
        (context.l10n.generationTime, formatDuration(item.elapsedMs!)),
      if (item.seed != null && !animated) (context.l10n.seed, '${item.seed}'),
      if (item.backend != null) (context.l10n.processing, item.backend!),
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .9,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              LumenSpace.gutter,
              0,
              LumenSpace.gutter,
              LumenSpace.x5,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        animated
                            ? context.l10n.animationDetails
                            : context.l10n.imageDetails,
                        style: Theme.of(sheet).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.close,
                      onPressed: () => Navigator.pop(sheet),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: LumenSpace.x2),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: LumenRadius.mdAll,
                          child: SizedBox(
                            width: double.infinity,
                            height: (MediaQuery.sizeOf(sheet).height * .28)
                                .clamp(140.0, 260.0),
                            child: Image.file(
                              File(item.path),
                              fit: BoxFit.contain,
                              semanticLabel: context.l10n.imagePreview,
                              errorBuilder: (_, __, ___) => const ColoredBox(
                                color: LumenColors.raised,
                                child: Center(
                                  child: Icon(Icons.broken_image_outlined),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: LumenSpace.x3),
                        if (hasPrompt) ...[
                          Text(
                            animated
                                ? context.l10n.effect
                                : context.l10n.prompt,
                            style: Theme.of(sheet).textTheme.labelLarge,
                          ),
                          const SizedBox(height: LumenSpace.x1),
                          SelectableText(
                            item.prompt!,
                            style: Theme.of(sheet).textTheme.bodyLarge,
                          ),
                          const SizedBox(height: LumenSpace.x4),
                        ],
                        for (final (label, value) in details)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: LumenSpace.x2,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 96,
                                  child: Text(
                                    label,
                                    style: Theme.of(sheet).textTheme.bodySmall,
                                  ),
                                ),
                                const SizedBox(width: LumenSpace.x3),
                                Expanded(
                                  child: SelectableText(
                                    value,
                                    style: Theme.of(sheet).textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: LumenSpace.x4),
                        Wrap(
                          spacing: LumenSpace.x2,
                          runSpacing: LumenSpace.x2,
                          children: [
                            if (animated)
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  Navigator.pop(sheet);
                                  widget.onRecreate(item);
                                },
                                icon: const Icon(
                                  Icons.replay_rounded,
                                  size: 18,
                                ),
                                label: Text(context.l10n.recreate),
                              )
                            else
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  Navigator.pop(sheet);
                                  widget.onEdit(item);
                                },
                                icon: const Icon(
                                  Icons.auto_fix_high_rounded,
                                  size: 18,
                                ),
                                label: Text(context.l10n.edit),
                              ),
                            if (hasPrompt && !animated)
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: item.prompt!),
                                  );
                                  messenger.showSnackBar(
                                    SnackBar(content: Text(l10n.promptCopied)),
                                  );
                                },
                                icon: const Icon(Icons.copy_rounded, size: 18),
                                label: Text(context.l10n.copyPrompt),
                              ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                try {
                                  final uri =
                                      await AiHostEditing.exportToGallery(
                                        item.path,
                                      );
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        uri == null
                                            ? l10n.couldNotSave
                                            : l10n.savedToPhotos,
                                      ),
                                    ),
                                  );
                                } on PlatformException catch (error) {
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        localizedHostError(
                                          l10n,
                                          error.code,
                                          error.message,
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(
                                Icons.save_alt_rounded,
                                size: 18,
                              ),
                              label: Text(context.l10n.save),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => AiHostEditing.shareImage(
                                item.path,
                                text: item.prompt,
                              ),
                              icon: const Icon(
                                Icons.ios_share_rounded,
                                size: 18,
                              ),
                              label: Text(context.l10n.share),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final deleted = await _confirmDelete(
                                  sheet,
                                  item,
                                );
                                if (deleted && sheet.mounted) {
                                  Navigator.pop(sheet);
                                }
                              },
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 18,
                                color: LumenColors.coral,
                              ),
                              label: Text(context.l10n.delete),
                            ),
                          ],
                        ),
                      ],
                    ),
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

enum _ImageAction { save, share, details, delete }

/// Liga e desliga a animação dos GIFs da grade: com [animate] falso, as miniaturas ficam no
/// quadro em que estavam.
class _Animating extends StatelessWidget {
  const _Animating({required this.animate, required this.child});

  final ValueListenable<bool>? animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animate = this.animate;
    if (animate == null) return child;
    return ValueListenableBuilder<bool>(
      valueListenable: animate,
      builder: (context, value, child) =>
          TickerMode(enabled: value, child: child!),
      child: child,
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.item,
    required this.onTap,
    required this.onLongPress,
  });

  final GalleryItem item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final edited = item.kind == 'edited';
    final animated = item.isAnimated;
    final label = item.title?.trim().isNotEmpty == true && edited
        ? item.title!.trim()
        : item.prompt?.trim().isNotEmpty == true
        ? item.prompt!.trim()
        : animated
        ? context.l10n.animation
        : (edited ? context.l10n.imageEdit : context.l10n.generatedImage);
    final meta = [
      if (animated)
        context.l10n.animation
      else if (edited)
        item.operations.isEmpty ? context.l10n.imageEdit : item.operations.last
      else if (item.modelName != null)
        item.modelName!,
      if (item.width != null) '${item.width}×${item.height}',
    ].join(' · ');
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final width = MediaQuery.sizeOf(context).width / 2;
    return Semantics(
      button: true,
      label: context.l10n.openGalleryItem(label),
      excludeSemantics: true,
      child: InkWell(
        borderRadius: LumenRadius.mdAll,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: LumenRadius.mdAll,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: LumenColors.raised,
                      child: Image.file(
                        File(item.path),
                        fit: BoxFit.cover,
                        cacheWidth: (width * dpr).round().clamp(200, 640),
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const Center(
                          child: Icon(Icons.broken_image_outlined),
                        ),
                      ),
                    ),
                    if (animated)
                      const Positioned(
                        top: LumenSpace.x2,
                        right: LumenSpace.x2,
                        child: StatusPill(
                          label: 'GIF',
                          color: LumenColors.amber,
                          solid: true,
                        ),
                      )
                    else if (edited)
                      Positioned(
                        top: LumenSpace.x2,
                        right: LumenSpace.x2,
                        // Sólida: sobre uma foto clara a versão translúcida sumia.
                        child: StatusPill(
                          label: context.l10n.editBadge,
                          color: LumenColors.cyan,
                          solid: true,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.labelLarge,
            ),
            const SizedBox(height: 2),
            Text(
              meta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(
                color: LumenColors.faint,
                fontFeatures: tabularFigures,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
