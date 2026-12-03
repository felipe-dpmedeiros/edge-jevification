import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ai_host.dart';
import '../../core/formatting.dart' show formatDuration;
import '../../design/components/sheets.dart';
import '../../theme/app_theme.dart';
import '../../l10n/localization.dart';

/// O que o visualizador pode fazer com uma imagem. Quem fornece é a Galeria (exportar, detalhes,
/// excluir) e o shell (editar, variação, recriar, usar como referência).
class GalleryActions {
  const GalleryActions({
    required this.edit,
    required this.variation,
    required this.recreate,
    required this.useAsReference,
    required this.share,
    required this.export,
    required this.details,
    required this.delete,
  });

  final void Function(GalleryItem item) edit;
  final void Function(GalleryItem item) variation;
  final void Function(GalleryItem item) recreate;
  final void Function(GalleryItem item) useAsReference;
  final Future<void> Function(BuildContext context, GalleryItem item) share;
  final Future<void> Function(BuildContext context, GalleryItem item) export;
  final Future<void> Function(BuildContext context, GalleryItem item) details;

  /// Pede confirmação e exclui; verdadeiro se excluiu.
  final Future<bool> Function(BuildContext context, GalleryItem item) delete;
}

/// O visualizador da Galeria: rota própria, fundo preto, deslizar entre as imagens e pinça para
/// ampliar. As ações ficam no chrome sobre mídia: Compartilhar, Detalhes e Excluir em cima;
/// Editar, Variação, Referência e Mais embaixo. Um GIF anima no lugar e embaixo tem só Recriar
/// (o mesmo efeito em Editar) e Exportar: ele não vira foto de edição nem tem variação.
class ImageViewer extends StatefulWidget {
  const ImageViewer({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.actions,
  });

  final List<GalleryItem> items;
  final int initialIndex;
  final GalleryActions actions;

  /// A rota devolve o filho e só o fundo escurece (sem esmaecer a tela inteira, regra medida no
  /// celular de teste); a foto entra com um deslize curto.
  static Route<void> route({
    required List<GalleryItem> items,
    required int initialIndex,
    required GalleryActions actions,
  }) => PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, _, _) =>
        ImageViewer(items: items, initialIndex: initialIndex, actions: actions),
    transitionsBuilder: (context, animation, _, child) => Stack(
      children: [
        Positioned.fill(
          child: FadeTransition(
            opacity: animation,
            child: const ColoredBox(color: Colors.black),
          ),
        ),
        SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.03),
            end: Offset.zero,
          ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
          child: child,
        ),
      ],
    ),
  );

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> {
  late final List<GalleryItem> _items = [...widget.items];
  late final PageController _pages = PageController(
    initialPage: widget.initialIndex.clamp(0, math.max(0, _items.length - 1)),
  );
  late int _index = widget.initialIndex.clamp(
    0,
    math.max(0, _items.length - 1),
  );
  bool _zoomed = false;

  GalleryItem? get _current =>
      _items.isEmpty ? null : _items[_index.clamp(0, _items.length - 1)];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final item = _current;
    if (item == null) return;
    final deleted = await widget.actions.delete(context, item);
    if (!deleted || !mounted) return;
    _removeCurrent();
  }

  void _removeCurrent() {
    setState(() {
      _items.removeAt(_index);
      if (_index >= _items.length) _index = _items.length - 1;
    });
    if (_items.isEmpty) Navigator.of(context).pop();
  }

  void _leaveWith(void Function(GalleryItem item) action) {
    final item = _current;
    if (item == null) return;
    Navigator.of(context).pop();
    action(item);
  }

  Future<void> _more() async {
    final item = _current;
    if (item == null) return;
    final hasPrompt = item.prompt?.trim().isNotEmpty == true;
    final choice = await showChoiceSheet<String>(
      context,
      title: context.l10n.more,
      body: context.l10n.imageActions,
      choices: [
        SheetChoice(
          value: 'export',
          label: context.l10n.exportToPhotos,
          icon: Icons.save_alt_rounded,
          detail: context.l10n.copyToPictures,
        ),
        if (hasPrompt)
          SheetChoice(
            value: 'recreate',
            label: context.l10n.recreate,
            icon: Icons.replay_rounded,
            detail: context.l10n.recreateDescription,
          ),
        if (hasPrompt)
          SheetChoice(
            value: 'copy',
            label: context.l10n.copyDescription,
            icon: Icons.copy_rounded,
          ),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'export':
        await widget.actions.export(context, item);
      case 'recreate':
        _leaveWith(widget.actions.recreate);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: item.prompt!.trim()));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.descriptionCopied)),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _current;
    final text = Theme.of(context).textTheme;
    final hasPrompt = item?.prompt?.trim().isNotEmpty == true;
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Decodifica no tamanho da tela (720 a 1800 px), não no da foto inteira.
    final decodeWidth = (size.width * dpr).round().clamp(720, 1800);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Column(
          children: [
            SafeArea(
              bottom: false,
              child: SizedBox(
                height: 56,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: context.l10n.back,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        item == null
                            ? ''
                            : _items.length > 1
                            ? context.l10n.imagePosition(
                                _index + 1,
                                _items.length,
                              )
                            : _title(context, item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium?.copyWith(
                          color: Colors.white,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.share,
                      onPressed: item == null
                          ? null
                          : () => widget.actions.share(context, item),
                      icon: const Icon(
                        Icons.ios_share_rounded,
                        color: Colors.white,
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.details,
                      onPressed: item == null
                          ? null
                          : () => widget.actions.details(context, item),
                      icon: const Icon(
                        Icons.info_outline_rounded,
                        color: Colors.white,
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.delete,
                      onPressed: item == null ? null : _delete,
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: LumenColors.mediaDestructive,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _items.isEmpty
                  ? const SizedBox.shrink()
                  : PageView.builder(
                      controller: _pages,
                      physics: _zoomed
                          ? const NeverScrollableScrollPhysics()
                          : const PageScrollPhysics(),
                      itemCount: _items.length,
                      onPageChanged: (index) => setState(() {
                        _index = index;
                        _zoomed = false;
                      }),
                      itemBuilder: (context, index) => _ZoomablePhoto(
                        key: ValueKey(_items[index].path),
                        item: _items[index],
                        decodeWidth: decodeWidth,
                        onZoomChanged: (zoomed) {
                          if (zoomed != _zoomed) {
                            setState(() => _zoomed = zoomed);
                          }
                        },
                      ),
                    ),
            ),
            if (item != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  _caption(context, item),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(
                    color: Colors.white70,
                    fontFeatures: tabularFigures,
                  ),
                ),
              ),
            ColoredBox(
              color: LumenColors.mediaChrome,
              child: SafeArea(
                top: false,
                child: _ActionBar(
                  actions: item != null && item.isAnimated
                      ? [
                          _ViewerAction(
                            icon: Icons.replay_rounded,
                            label: context.l10n.recreate,
                            semantics: context.l10n.recreateEffect,
                            onTap: () => _leaveWith(widget.actions.recreate),
                          ),
                          _ViewerAction(
                            icon: Icons.save_alt_rounded,
                            label: context.l10n.export,
                            semantics: context.l10n.exportToPhotos,
                            onTap: () => widget.actions.export(context, item),
                          ),
                        ]
                      : [
                          _ViewerAction(
                            icon: Icons.auto_fix_high_rounded,
                            label: context.l10n.edit,
                            semantics: context.l10n.editThisImage,
                            onTap: item == null
                                ? null
                                : () => _leaveWith(widget.actions.edit),
                          ),
                          _ViewerAction(
                            icon: Icons.shuffle_rounded,
                            label: context.l10n.variation,
                            semantics: context.l10n.variationDescription,
                            onTap: hasPrompt
                                ? () => _leaveWith(widget.actions.variation)
                                : null,
                          ),
                          _ViewerAction(
                            icon: Icons.add_photo_alternate_outlined,
                            label: context.l10n.reference,
                            semantics: context.l10n.referenceInCreate,
                            onTap: item == null
                                ? null
                                : () =>
                                      _leaveWith(widget.actions.useAsReference),
                          ),
                          _ViewerAction(
                            icon: Icons.more_horiz_rounded,
                            label: context.l10n.more,
                            semantics: context.l10n.moreImageActions,
                            onTap: item == null ? null : _more,
                          ),
                        ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _title(BuildContext context, GalleryItem item) {
    if (item.title?.trim().isNotEmpty == true) return item.title!.trim();
    if (item.prompt?.trim().isNotEmpty == true) return item.prompt!.trim();
    return item.kind == 'edited' ? context.l10n.imageEdit : context.l10n.image;
  }

  static String _caption(BuildContext context, GalleryItem item) {
    final parts = <String>[
      if (item.kind == 'edited' && item.operations.isNotEmpty)
        item.operations.join(' → ')
      else if (item.prompt?.trim().isNotEmpty == true)
        item.prompt!.trim(),
      if (item.modelName != null) item.modelName!,
      if (item.width != null && item.height != null)
        '${item.width}×${item.height}',
      if (item.elapsedMs != null && item.elapsedMs! > 0)
        formatDuration(item.elapsedMs!),
    ];
    return parts.join(' · ');
  }
}

/// A barra de baixo: as ações dividem a largura quando os nomes cabem inteiros; com texto grande
/// ela rola, com todas montadas (o leitor de tela acha cada uma).
class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.actions});

  final List<_ViewerAction> actions;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium;
    final scaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: 72,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slot = constraints.maxWidth / actions.length;
          final fits = actions.every((action) {
            final painter = TextPainter(
              text: TextSpan(text: action.label, style: style),
              textScaler: scaler,
              maxLines: 1,
              textDirection: TextDirection.ltr,
            )..layout();
            return painter.width + 16 <= slot;
          });
          if (fits) {
            return Row(
              children: [for (final action in actions) Expanded(child: action)],
            );
          }
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: actions),
          );
        },
      ),
    );
  }
}

/// Uma ação da barra de baixo: ícone e nome curto, com o nome completo para o leitor de tela.
class _ViewerAction extends StatelessWidget {
  const _ViewerAction({
    required this.icon,
    required this.label,
    required this.semantics,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semantics;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null ? Colors.white30 : Colors.white;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: semantics,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: LumenRadius.smAll,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 68),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Uma foto com pinça para ampliar; avisa quando está ampliada para o deslizar entre fotos não
/// brigar com o arrastar da foto. Duplo toque alterna entre inteira e 2,5×.
class _ZoomablePhoto extends StatefulWidget {
  const _ZoomablePhoto({
    super.key,
    required this.item,
    required this.decodeWidth,
    required this.onZoomChanged,
  });

  final GalleryItem item;
  final int decodeWidth;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto> {
  final _transform = TransformationController();
  TapDownDetails? _doubleTap;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_report);
  }

  @override
  void dispose() {
    _transform.removeListener(_report);
    _transform.dispose();
    super.dispose();
  }

  void _report() =>
      widget.onZoomChanged(_transform.value.getMaxScaleOnAxis() > 1.01);

  void _toggleZoom() {
    if (_transform.value.getMaxScaleOnAxis() > 1.01) {
      _transform.value = Matrix4.identity();
      return;
    }
    final focus = _doubleTap?.localPosition ?? Offset.zero;
    const scale = 2.5;
    _transform.value = Matrix4.identity()
      ..translate(-focus.dx * (scale - 1), -focus.dy * (scale - 1))
      ..scale(scale);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: (details) => _doubleTap = details,
    onDoubleTap: _toggleZoom,
    child: InteractiveViewer(
      transformationController: _transform,
      minScale: 1,
      maxScale: 6,
      child: Center(
        child: Image.file(
          File(widget.item.path),
          fit: BoxFit.contain,
          cacheWidth: widget.decodeWidth,
          gaplessPlayback: true,
          semanticLabel: widget.item.prompt ?? context.l10n.galleryImage,
          errorBuilder: (_, _, _) => const Icon(
            Icons.broken_image_outlined,
            color: Colors.white54,
            size: 48,
          ),
        ),
      ),
    ),
  );
}
