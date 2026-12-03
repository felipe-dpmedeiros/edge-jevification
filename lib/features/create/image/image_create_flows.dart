import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/catalog/capabilities.dart';
import '../../../core/catalog/catalog_controller.dart';
import '../../../core/catalog/catalog_scope.dart';
import '../../../core/generation_controller.dart';
import '../../../core/formatting.dart' show formatBytes;
import '../../../core/resolution_limits.dart';
import '../../../design/components/sheets.dart';
import '../../../main.dart' show StudioScope;
import '../create_draft.dart';
import 'photo_sheet.dart';

/// As decisões em volta do Gerar: modelo que falta, foto que o modelo não usa, memória, melhorar.
/// Nunca há troca silenciosa: quando algo falta, uma folha oferece as saídas.
mixin ImageCreateFlows<T extends StatefulWidget> on State<T> {
  CreateDraft get draft;
  ValueChanged<GeneratedImage> get onGenerated;
  VoidCallback get onOpenModels;

  bool improving = false;
  bool checking = false;

  /// O pacote que a pessoa mandou baixar com "Baixar e gerar": quando ele termina, a geração sai.
  String? pendingPackId;

  void toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> generate() async {
    FocusScope.of(context).unfocus();
    final controller = StudioScope.of(context);
    final catalog = CatalogScope.read(context);
    if (checking || improving || controller.isRunning) return;
    if (!draft.hasText && !promptOptional(catalog, draft)) {
      toast(
        jevEditing(catalog, draft)
            ? 'Descreva, em inglês, a imagem que deve sair.'
            : 'Descreva a imagem antes de gerar.',
      );
      return;
    }
    setState(() => checking = true);
    try {
      // A tela fica viva na pilha de abas: relê o catálogo no momento do toque, para um download
      // que acabou de terminar valer sem reabrir nada.
      await catalog.refresh();
    } finally {
      if (mounted) setState(() => checking = false);
    }
    if (!mounted) return;
    if (!await _ensureModel(catalog)) return;
    if (!mounted || !await _ensurePhoto(catalog)) return;
    if (!mounted || !await _confirmMemoryRisk(controller)) return;
    if (!mounted) return;

    // Edição do Jeveration sem legenda (estilos, colorir): o modelo não lê texto nessas tarefas, então o pedido vai
    // sem a descrição que estiver na caixa (senão ela apareceria como legenda da imagem na galeria).
    final jevTask = jevEditing(catalog, draft) ? draft.jevTask : null;
    final prompt = jevTask != null && !jevTask.needsCaption
        ? ''
        : draft.finalPrompt;
    draft.refinedPrompt = null;

    controller.update(
      controller.settings.copyWith(
        seed: () => draft.seedLocked ? draft.lockedSeed : null,
      ),
    );
    final photos = draft.photos;
    final image = await controller.generate(
      prompt,
      sources: photos,
      photoMode: photos.isEmpty ? null : draft.photoMode.wire,
      strength: draft.strength,
      jevTask: jevTask?.wire,
      // Num GIF, a run diz qual efeito está saindo.
      runLabel: jevTask != null && jevTask.animated
          ? '${jevTask.label} · GIF'
          : null,
    );
    if (!mounted || image == null) return;
    HapticFeedback.mediumImpact();
    onGenerated(image);
    final seed = image.result.seed;
    if (seed != null) draft.rememberSeed(seed);
  }

  /// O modelo escolhido precisa estar no aparelho. Sem ele: baixar e gerar quando terminar, ou
  /// trocar, explicitamente, para um que já está aqui.
  Future<bool> _ensureModel(CatalogController catalog) async {
    final card = catalog.selectedCard;
    final variant = catalog.selectedVariant;
    if (card == null || variant == null) {
      toast('Escolha um modelo primeiro.');
      return false;
    }
    if (variant.installed) return true;
    final installed = catalog.installedCards
        .where((other) => other.id != card.id)
        .take(3)
        .toList();
    final choice = await showChoiceSheet<String>(
      context,
      title: variant.installing
          ? '${card.name} ainda está baixando'
          : '${card.name} não está neste aparelho',
      body: installed.isEmpty
          ? 'Nada foi gerado. Baixe o modelo para usá-lo.'
          : 'Nada foi gerado. Baixe o modelo, ou troque para um que já está aqui.',
      choices: [
        SheetChoice(
          value: '',
          label: variant.installing
              ? 'Ver o download (${(variant.progress * 100).round()}%)'
              : 'Baixar ${formatBytes(variant.missingBytes)} e gerar',
          icon: Icons.download_rounded,
          primary: true,
        ),
        for (final other in installed)
          SheetChoice(
            value: other.id,
            label: 'Trocar para ${other.name}',
            icon: Icons.swap_horiz_rounded,
          ),
      ],
    );
    if (!mounted || choice == null) return false;
    if (choice.isNotEmpty) {
      catalog.selectCard(choice);
      return catalog.selectedVariant?.installed ?? false;
    }
    if (variant.installing) {
      onOpenModels();
      return false;
    }
    final error = await catalog.install(catalog.selection!);
    if (!mounted) return false;
    if (error != null) {
      toast(error);
    } else {
      pendingPackId = variant.packId;
      toast('Baixando ${card.name}. A imagem sai quando o download terminar.');
    }
    return false;
  }

  /// Com foto anexada, o modelo precisa fazer o que o modo pede. O complemento que já está no
  /// aparelho é ligado; o que falta é oferecido; sem como, a pessoa decide.
  Future<bool> _ensurePhoto(CatalogController catalog) async {
    if (!draft.hasPhoto) return true;
    final state = photoState(catalog, draft);
    if (state == null || (state.ready && !state.needsToggle)) return true;
    if (state.needsToggle) {
      catalog.select(state.target!);
      return true;
    }
    final card = catalog.selectedCard!;
    final choice = await showChoiceSheet<String>(
      context,
      title: '${card.name} não vai usar a foto assim',
      body: state.readiness == Readiness.needsDownload
          ? 'Falta "${state.addOn?.label ?? card.name}" neste aparelho (${formatBytes(state.bytes)}).'
          : state.reason ?? 'Este modelo não usa a foto neste modo.',
      choices: [
        if (state.readiness == Readiness.needsDownload)
          SheetChoice(
            value: 'download',
            label: 'Baixar ${formatBytes(state.bytes)} e gerar',
            icon: Icons.download_rounded,
            primary: true,
          ),
        if (state.alternative != null)
          SheetChoice(
            value: 'switch',
            label: 'Trocar para ${state.alternative!.name}',
            icon: Icons.swap_horiz_rounded,
            primary: state.readiness != Readiness.needsDownload,
          ),
        const SheetChoice(
          value: 'drop',
          label: 'Gerar sem a foto',
          icon: Icons.hide_image_outlined,
        ),
      ],
    );
    if (!mounted || choice == null) return false;
    switch (choice) {
      case 'drop':
        draft.clearPhotos();
        return true;
      case 'switch':
        catalog.selectCard(state.alternative!.id);
        return _ensureModel(catalog);
      default:
        catalog.select(state.target!);
        final target = catalog.selectedVariant;
        final error = await catalog.install(state.target!);
        if (!mounted) return false;
        if (error != null) {
          toast(error);
        } else {
          pendingPackId = target?.packId;
          toast('Baixando o que falta. A imagem sai quando terminar.');
        }
        return false;
    }
  }

  /// Só interrompe quando o tamanho exato passa da memória livre.
  Future<bool> _confirmMemoryRisk(GenerationController controller) async {
    final settings = controller.settings;
    if (!settings.customSize) return true;
    final forecast = MemoryForecast.estimate(
      pack: controller.engineStatus,
      width: settings.width,
      height: settings.height,
    );
    if (forecast.risk != MemoryRisk.over) return true;
    String gb(int mb) =>
        '${(mb / 1024).toStringAsFixed(1).replaceAll('.', ',')} GB';
    final proceed = await showChoiceSheet<bool>(
      context,
      title: 'Esse tamanho não deve caber',
      body:
          '${settings.width} × ${settings.height} tem pico estimado de ${gb(forecast.peakMb)} e o '
          'sistema tem ${gb(forecast.availableMb)} livres. O Android costuma encerrar o processo de '
          'IA nessa situação, depois do tempo de carregamento.',
      choices: const [
        SheetChoice(
          value: false,
          label: 'Escolher outro tamanho',
          icon: Icons.photo_size_select_large_rounded,
          primary: true,
        ),
        SheetChoice(
          value: true,
          label: 'Tentar assim mesmo',
          icon: Icons.warning_amber_rounded,
        ),
      ],
    );
    return proceed ?? false;
  }

  void focusPrompt() {}
}
