import '../formatting.dart' show formatBytes;
import 'model_card.dart';

/// Três estados para cada capacidade, no lugar do `supportsEditing` booleano: pronta, precisa
/// baixar (um complemento ou o próprio modelo, com o tamanho) e indisponível (com o motivo).
enum Readiness { ready, needsDownload, unavailable }

class CapabilityState {
  const CapabilityState._({
    required this.capability,
    required this.readiness,
    this.bytes = 0,
    this.target,
    this.addOn,
    this.reason,
    this.alternative,
  });

  final Capability capability;
  final Readiness readiness;

  /// Quanto falta baixar para a capacidade funcionar.
  final int bytes;

  /// A escolha que tem a capacidade: a atual, ou ela com um complemento ligado.
  final ModelSelection? target;

  /// O complemento que destrava a capacidade, quando é ele que falta.
  final AddOn? addOn;

  /// Por que não há como, quando [readiness] é [Readiness.unavailable].
  final String? reason;

  /// Um cartão que tem a capacidade, para oferecer o atalho.
  final ModelCard? alternative;

  bool get ready => readiness == Readiness.ready;

  /// Pronta, mas só ligando um complemento que já está baixado.
  bool get needsToggle => ready && addOn != null;

  /// "Baixar 1,2 GB para usar foto" e afins.
  String downloadLabel(String purpose) =>
      'Baixar ${formatBytes(bytes)} para $purpose';
}

abstract final class Capabilities {
  /// Nome curto, para rótulo acessível e lista de capacidades.
  static String label(Capability capability) => switch (capability) {
    Capability.textToImage => 'Gera a partir do texto',
    Capability.referenceEdit => 'Edita uma foto',
    Capability.img2img => 'Parte de uma foto',
    Capability.multiReference => 'Combina fotos',
    Capability.maskedFill => 'Preenche uma área',
    Capability.objectRemove => 'Apaga objetos',
    Capability.outpaint => 'Expande a imagem',
    Capability.transparency => 'Fundo transparente',
    Capability.legibleText => 'Escreve texto legível',
    Capability.detailControl => 'Controle de detalhe',
    Capability.livePreview => 'Prévia ao vivo',
    Capability.fastFinalDecode => 'Imagem final rápida',
  };

  /// As capacidades que mudam a escolha de modelo, na ordem em que o seletor mostra os ícones.
  static const highlighted = [
    Capability.referenceEdit,
    Capability.legibleText,
    Capability.transparency,
    Capability.objectRemove,
  ];

  static String _missing(Capability capability) => switch (capability) {
    Capability.referenceEdit => 'não lê fotos como referência',
    Capability.img2img => 'não parte de uma foto',
    Capability.multiReference => 'edita uma foto por vez',
    Capability.transparency => 'não gera transparência',
    Capability.legibleText => 'não escreve texto legível',
    Capability.objectRemove => 'não apaga objetos',
    Capability.maskedFill => 'não preenche áreas',
    Capability.outpaint => 'não expande a imagem',
    _ => 'não tem esta função',
  };

  /// O estado de uma capacidade para a escolha atual.
  static CapabilityState stateOf(
    CatalogSnapshot catalog,
    ModelSelection selection,
    Capability capability,
  ) {
    final card = catalog.card(selection.cardId);
    final variant = card?.variantFor(selection);
    if (card != null &&
        variant != null &&
        variant.capabilities.contains(capability)) {
      return CapabilityState._(
        capability: capability,
        readiness: variant.installed
            ? Readiness.ready
            : Readiness.needsDownload,
        bytes: variant.missingBytes,
        target: selection,
      );
    }
    if (card != null) {
      for (final addOn in card.addOns) {
        if (!addOn.unlocks.contains(capability)) continue;
        final target = selection.withAddOn(addOn.id, true);
        final withAddOn = card.variantFor(target);
        if (withAddOn == null) continue;
        return CapabilityState._(
          capability: capability,
          readiness: withAddOn.installed
              ? Readiness.ready
              : Readiness.needsDownload,
          bytes: withAddOn.missingBytes,
          target: target,
          addOn: addOn,
        );
      }
    }
    final alternative = alternativeFor(
      catalog,
      capability,
      excluding: card?.id,
    );
    return CapabilityState._(
      capability: capability,
      readiness: Readiness.unavailable,
      reason: card == null
          ? 'Escolha um modelo primeiro.'
          : '${card.name} ${_missing(capability)}.',
      alternative: alternative,
    );
  }

  /// O cartão mais à mão com a capacidade: instalado primeiro, depois os recomendados.
  static ModelCard? alternativeFor(
    CatalogSnapshot catalog,
    Capability capability, {
    String? excluding,
  }) {
    final candidates = catalog.cards
        .where(
          (card) =>
              card.id != excluding && card.status != CatalogStatus.experimental,
        )
        .where(
          (card) =>
              card.capabilities.contains(capability) ||
              card.addOns.any((addOn) => addOn.unlocks.contains(capability)),
        )
        .toList();
    candidates.sort((a, b) {
      final installed = (b.installed ? 1 : 0) - (a.installed ? 1 : 0);
      if (installed != 0) return installed;
      return a.status.index - b.status.index;
    });
    return candidates.firstOrNull;
  }

  /// Capacidades que a combinação tem ou destrava com um complemento do cartão.
  static Set<Capability> reachable(ModelCard card) => {
    ...card.capabilities,
    for (final addOn in card.addOns) ...addOn.unlocks,
  };
}
