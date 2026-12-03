import 'package:flutter/material.dart';

import '../../core/ai_host.dart';
import '../../core/catalog/catalog_scope.dart';
import '../../core/generation_controller.dart';
import '../../widgets/studio_widgets.dart';
import 'create_draft.dart';
import 'image/image_create_pane.dart';
import '../../l10n/localization.dart';

/// A aba Criar: descrição, a passada do Jeveration ao vivo e a imagem pronta.
class CreateScreen extends StatefulWidget {
  const CreateScreen({
    super.key,
    required this.draft,
    required this.onOpenEditor,
    required this.onOpenModels,
    required this.onGenerated,
    this.onOpenSettings,
    this.generateSignal,
    this.active = true,
  });

  /// Esta aba é a que está na frente: ao voltar a ela, o catálogo é relido.
  final bool active;
  final CreateDraft draft;

  /// "Editar" numa imagem pronta: abre a aba de edição com ela como foto.
  final ValueChanged<ImageSourceRef> onOpenEditor;
  final VoidCallback onOpenModels;
  final ValueChanged<GeneratedImage> onGenerated;
  final VoidCallback? onOpenSettings;

  /// A aba Editar pede a geração por aqui.
  final Listenable? generateSignal;

  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends State<CreateScreen> {
  @override
  void didUpdateWidget(covariant CreateScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      CatalogScope.maybeRead(context)?.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          LumenHeader(
            title: context.l10n.create,
            action: widget.onOpenSettings == null
                ? null
                : IconButton(
                    tooltip: context.l10n.settings,
                    onPressed: widget.onOpenSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
          ),
          Expanded(
            child: ImageCreatePane(
              draft: widget.draft,
              onOpenEditor: widget.onOpenEditor,
              onOpenModels: widget.onOpenModels,
              onGenerated: widget.onGenerated,
              generateSignal: widget.generateSignal,
            ),
          ),
        ],
      ),
    );
  }
}
