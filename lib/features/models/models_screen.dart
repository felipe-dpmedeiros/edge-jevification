import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/catalog/catalog_controller.dart';
import '../../core/catalog/catalog_scope.dart';
import '../../core/catalog/model_card.dart';
import '../../core/formatting.dart' show formatBytes;
import '../../design/components/model_row.dart';
import '../../theme/app_theme.dart';
import '../../widgets/studio_widgets.dart';
import 'catalog_tile.dart';
import 'model_details_page.dart';

/// A aba Modelos como catálogo: o armazenamento no topo, um tipo por vez, cartões compactos com
/// a ação que cabe (Usar, Baixar, Cancelar) e uma página de detalhes. Desempenho, motor e
/// manutenção ficaram em Ajustes; importar por manifesto foi para o menu.
class ModelsScreen extends StatefulWidget {
  const ModelsScreen({
    super.key,
    required this.onUseImage,
    this.onOpenSettings,
    this.active = true,
  });

  /// O cartão já foi escolhido no catálogo: o shell abre Criar.
  final VoidCallback onUseImage;

  final VoidCallback? onOpenSettings;

  /// A aba está na frente: relê o catálogo e acompanha downloads de outras abas.
  final bool active;

  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  bool _installedOnly = false;

  @override
  void didUpdateWidget(covariant ModelsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) unawaited(_refreshAll());
  }

  Future<void> _refreshAll() => CatalogScope.read(context).refresh();

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // --- Armazenamento -----------------------------------------------------------------------

  /// O que os modelos ocupam: cada arquivo uma vez só.
  int _usedBytes(CatalogController catalog) {
    final files = <String, int>{};
    for (final card in catalog.snapshot.cards) {
      for (final component in card.components) {
        if (component.ready) files[component.file] = component.bytes;
      }
    }
    return files.values.fold<int>(0, (sum, bytes) => sum + bytes);
  }

  // --- Ações -------------------------------------------------------------------------------

  Future<void> _installCard(CatalogController catalog, ModelCard card) async {
    final failure = await catalog.install(card.defaultSelection);
    _toast(
      failure ??
          'Baixando ${card.name}. O progresso aparece aqui e na notificação.',
    );
  }

  void _useCard(CatalogController catalog, ModelCard card) {
    catalog.selectCard(card.id);
    widget.onUseImage();
  }

  void _openCard(ModelCard card) {
    Navigator.of(
      context,
    ).push(ModelDetailsPage.route(cardId: card.id, onUse: widget.onUseImage));
  }

  // --- Tela --------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.of(context);
    return Scaffold(
      body: Builder(
        builder: (context) {
          final free = catalog.snapshot.freeStorageBytes;
          return Column(
            children: [
              LumenHeader(
                title: 'Modelos',
                subtitle:
                    '${formatBytes(_usedBytes(catalog))} em modelos'
                    '${free > 0 ? ' · ${formatBytes(free)} livres' : ''}',
                action: PopupMenuButton<String>(
                  tooltip: 'Mais opções',
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (value) => switch (value) {
                    'refresh' => _refreshAll(),
                    _ => widget.onOpenSettings?.call(),
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'refresh',
                      child: Text('Atualizar'),
                    ),
                    if (widget.onOpenSettings != null)
                      const PopupMenuItem(
                        value: 'settings',
                        child: Text('Ajustes'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _refreshAll,
                  child: ListView(
                    key: const PageStorageKey('models-list'),
                    padding: const EdgeInsets.fromLTRB(
                      LumenSpace.gutter,
                      4,
                      LumenSpace.gutter,
                      LumenSpace.x8,
                    ),
                    children: [
                      _InstalledToggle(
                        value: _installedOnly,
                        onChanged: (value) =>
                            setState(() => _installedOnly = value),
                      ),
                      const SizedBox(height: 8),
                      ..._imageSection(catalog),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _imageSection(CatalogController catalog) {
    if (catalog.snapshot.cards.isEmpty) {
      return [
        if (catalog.loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LinearProgressIndicator(minHeight: 2),
          )
        else
          EmptyState(
            icon: Icons.cloud_off_rounded,
            title: 'O catálogo não respondeu',
            message: catalog.error ?? 'Tente atualizar em instantes.',
            actions: [
              FilledButton.tonal(
                onPressed: catalog.refresh,
                child: const Text('Tentar de novo'),
              ),
            ],
          ),
      ];
    }
    final installed = catalog.installedCards;
    final others = _installedOnly
        ? const <ModelCard>[]
        : catalog.downloadableCards;
    final hidden = catalog.snapshot.cards.length - catalog.visibleCards.length;
    return [
      if (catalog.error != null) ...[
        NoticeBox(
          catalog.error!,
          tone: NoticeTone.error,
          actionLabel: 'Tentar de novo',
          onAction: catalog.refresh,
        ),
        const SizedBox(height: 12),
      ],
      const SectionLabel('No aparelho'),
      const SizedBox(height: 8),
      if (installed.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            'Nenhum modelo de imagem ainda. Comece pelo recomendado abaixo.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      for (final card in installed) ...[
        _imageTile(catalog, card),
        const SizedBox(height: 12),
      ],
      if (others.isNotEmpty) ...[
        const SizedBox(height: 4),
        const SectionLabel('Para baixar'),
        const SizedBox(height: 8),
        for (final card in others) ...[
          _imageTile(catalog, card),
          const SizedBox(height: 12),
        ],
      ],
      if (hidden > 0 && widget.onOpenSettings != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onOpenSettings,
            icon: const Icon(Icons.science_outlined),
            label: Text(
              hidden == 1
                  ? '1 experimental escondido · Ajustes'
                  : '$hidden experimentais escondidos · Ajustes',
            ),
          ),
        ),
    ];
  }

  Widget _imageTile(CatalogController catalog, ModelCard card) {
    final download = catalog.snapshot.download;
    final installing = card.installing;
    final variant = card.variants.where((v) => v.installing).firstOrNull;
    final estimate = catalog.estimate(selection: card.defaultSelection);
    final inUse = catalog.selectedCard?.id == card.id;
    final failed =
        download != null &&
        download.error != null &&
        card.variants.any((v) => v.packId == download.packId);
    return CatalogTile(
      icon: roleIcon(card.role),
      accent: LumenColors.acid,
      title: card.name,
      meta: [
        card.role.label,
        formatBytes(card.installed ? card.installedBytes : card.downloadBytes),
        if (card.status == CatalogStatus.experimental) 'experimental',
      ].join(' · '),
      capabilities: CapabilityIcons(card: card),
      detail: estimate == null
          ? null
          : '${estimate.measured ? 'Medido aqui' : 'Estimativa'}: ${estimate.short} no formato atual',
      selected: inUse,
      progress: installing ? (variant?.progress ?? 0) : null,
      state: card.installed
          ? (inUse ? 'Em uso em Criar' : 'No aparelho')
          : installing
          ? 'Baixando ${((variant?.progress ?? 0) * 100).round()} %'
          : failed
          ? 'Falhou: ${download.error}'
          : null,
      stateColor: card.installed
          ? LumenColors.acid
          : (installing ? LumenColors.amber : LumenColors.coral),
      action: card.installed
          ? TileAction(
              'Usar',
              () => _useCard(catalog, card),
              icon: Icons.auto_awesome_rounded,
            )
          : installing
          ? TileAction(
              'Cancelar',
              catalog.cancelInstall,
              icon: Icons.close_rounded,
            )
          : TileAction(
              'Baixar ${formatBytes(card.downloadBytes)}',
              download != null ? null : () => _installCard(catalog, card),
              icon: Icons.download_rounded,
            ),
      onTap: () => _openCard(card),
    );
  }
}

/// "Só os do aparelho": a chave do filtro, numa linha de 48 dp.
class _InstalledToggle extends StatelessWidget {
  const _InstalledToggle({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      borderRadius: LumenRadius.smAll,
      onTap: () => onChanged(!value),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: LumenSpace.touch),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Só os do aparelho',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    ),
  );
}
