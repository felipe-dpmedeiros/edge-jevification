import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';

/// O fundo do palco empresta um tom da imagem: a média de uma miniatura de 8 px, calculada uma vez
/// por imagem e desenhada como gradiente. Sem desfoque ao vivo.
class StageTint extends StatefulWidget {
  const StageTint({
    super.key,
    required this.path,
    required this.height,
    required this.child,
  });

  final String path;
  final double height;
  final Widget child;

  static final _cache = <String, Color>{};

  @override
  State<StageTint> createState() => _StageTintState();
}

class _StageTintState extends State<StageTint> {
  Color? _tint;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant StageTint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) _resolve();
  }

  Future<void> _resolve() async {
    final cached = StageTint._cache[widget.path];
    if (cached != null) {
      setState(() => _tint = cached);
      return;
    }
    try {
      final bytes = await File(widget.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 8,
        targetHeight: 8,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      codec.dispose();
      if (data == null) return;
      var r = 0, g = 0, b = 0, n = 0;
      for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
        if (data.getUint8(i + 3) < 16) continue;
        r += data.getUint8(i);
        g += data.getUint8(i + 1);
        b += data.getUint8(i + 2);
        n++;
      }
      if (n == 0) return;
      final color = Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n);
      StageTint._cache[widget.path] = color;
      if (mounted) setState(() => _tint = color);
    } catch (_) {
      // Sem tom: o palco fica na cor do cartão.
    }
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainer;
    final tint = _tint;
    return AnimatedContainer(
      duration: LumenMotion.base,
      height: widget.height,
      decoration: BoxDecoration(
        borderRadius: LumenRadius.mdAll,
        color: base,
        gradient: tint == null
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.alphaBlend(tint.withValues(alpha: 0.34), base),
                  Color.alphaBlend(tint.withValues(alpha: 0.12), base),
                ],
              ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(LumenSpace.x2),
        child: widget.child,
      ),
    );
  }
}
