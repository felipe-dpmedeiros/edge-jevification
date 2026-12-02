import 'package:flutter/material.dart';

import '../../core/engine/run_session.dart';
import 'live/run_view.dart';

/// O encaixe da run: o que o palco de Criar mostra enquanto o motor trabalha, e o resumo quando
/// a imagem fica pronta.
///
/// A interface é estreita de propósito: a sessão da geração, o cancelar e, no resumo, o recolher.
/// O conteúdo é a tela de run: o palco com o modelo por dentro, a trilha da passada, as etapas e
/// as leituras. Quem usa o encaixe mantém o mesmo widget na árvore enquanto a sessão
/// for a mesma, para a revelação da imagem acontecer no lugar.
class RunSlot extends StatelessWidget {
  const RunSlot({
    super.key,
    required this.session,
    required this.onCancel,
    this.onClose,
    this.maxStageHeight = 360,
    this.showCancel = true,
  });

  final RunSession session;
  final VoidCallback onCancel;

  /// Com a geração pronta, recolhe o resumo. Nulo deixa o resumo sem esse botão.
  final VoidCallback? onClose;

  /// Altura máxima do palco.
  final double maxStageHeight;

  /// Criar põe o cancelar na barra de ação, sempre à vista, e dispensa o da tela de run.
  final bool showCancel;

  @override
  Widget build(BuildContext context) => RunView(
    session: session,
    onCancel: onCancel,
    onClose: onClose,
    maxStageHeight: maxStageHeight,
    showCancel: showCancel,
  );
}
