import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ai_host.dart';
import '../../core/catalog/capabilities.dart';
import '../../core/catalog/catalog_controller.dart';
import '../../core/catalog/catalog_scope.dart';
import '../../core/catalog/image_format.dart';
import '../../core/catalog/model_card.dart';
import '../../core/formatting.dart' show formatBytes;
import '../../design/components/model_row.dart';
import '../../design/components/sheets.dart';
import '../../theme/app_theme.dart';
import '../../widgets/studio_widgets.dart';

/// Os detalhes de um modelo de imagem: o que faz bem, capacidades, tempo medido por formato
/// neste aparelho, memória, licença, as opções com download e remoção individuais, os
/// componentes (com "compartilhado com") e, no fim, os dados técnicos.
class ModelDetailsPage extends StatelessWidget {
  const ModelDetailsPage({
    super.key,
    required this.cardId,
    required this.onUse,
  });

  final String cardId;

  /// "Usar em Criar": o cartão já foi escolhido; o shell troca de aba.
  final VoidCallback onUse;

  static Route<void> route({
    required String cardId,
    required VoidCallback onUse,
  }) => MaterialPageRoute<void>(
    builder: (_) => ModelDetailsPage(cardId: cardId, onUse: onUse),
  );

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.of(context);
    final card = catalog.snapshot.card(cardId);
    if (card == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Modelo')),
        body: const EmptyState(
          icon: Icons.inventory_2_outlined,
          title: 'Modelo fora do catálogo',
          message: 'Ele saiu do catálogo deste aparelho.',
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final download = catalog.snapshot.download;
    final installingHere = card.installing;
    return Scaffold(
      appBar: AppBar(
        title: Text(card.name),
        actions: [
          if (card.custom)
            PopupMenuButton<String>(
              tooltip: 'Mais opções',
              onSelected: (_) => _forget(context, card),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'forget',
                  child: Text('Esquecer o manifesto'),
                ),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          LumenSpace.gutter,
          4,
          LumenSpace.gutter,
          LumenSpace.x8,
        ),
        children: [
          Row(
            children: [
              Icon(roleIcon(card.role), color: LumenColors.acid),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    card.role.label,
                    switch (card.status) {
                      CatalogStatus.recommended => 'Recomendado',
                      CatalogStatus.available => 'Disponível',
                      CatalogStatus.experimental => 'Experimental',
                    },
                    if (card.installed)
                      'No aparelho · ${formatBytes(card.installedBytes)}'
                    else
                      'Baixa ${formatBytes(card.downloadBytes)}',
                  ].join(' · '),
                  style: text.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: tabularFigures,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(card.summary, style: text.bodyLarge),
          const SizedBox(height: 24),
          const SectionLabel('Capacidades'),
          const SizedBox(height: 8),
          _Capabilities(card: card, catalog: catalog),
          const SizedBox(height: 24),
          const SectionLabel('Tempo neste aparelho'),
          const SizedBox(height: 8),
          _Timings(card: card, catalog: catalog),
          const SizedBox(height: 24),
          const SectionLabel('Licença'),
          const SizedBox(height: 8),
          LumenCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(card.license.name, style: text.titleSmall),
                const SizedBox(height: 4),
                Text(
                  card.license.commercial.label,
                  style: text.labelLarge?.copyWith(
                    color: switch (card.license.commercial) {
                      Commercial.yes => LumenColors.acid,
                      Commercial.no => LumenColors.coral,
                      Commercial.conditional => LumenColors.amber,
                    },
                  ),
                ),
                if (card.license.note != null) ...[
                  const SizedBox(height: 8),
                  Text(card.license.note!, style: text.bodySmall),
                ],
                if (card.license.attribution != null) ...[
                  const SizedBox(height: 8),
                  Text(card.license.attribution!, style: text.bodySmall),
                ],
              ],
            ),
          ),
          if (_options(card).isNotEmpty) ...[
            const SizedBox(height: 24),
            const SectionLabel('Opções'),
            const SizedBox(height: 8),
            for (final option in _options(card)) ...[
              _OptionRow(card: card, option: option, catalog: catalog),
              const SizedBox(height: 8),
            ],
          ],
          const SizedBox(height: 16),
          const SectionLabel('Componentes'),
          const SizedBox(height: 8),
          for (final component in card.components) ...[
            _ComponentRow(component: component, catalog: catalog),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 16),
          const SectionLabel('Dados técnicos'),
          const SizedBox(height: 8),
          _Technical(card: card),
          if (card.installed) ...[
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: installingHere
                  ? null
                  : () => _removeAll(context, card),
              style: OutlinedButton.styleFrom(
                foregroundColor: scheme.error,
                minimumSize: const Size.fromHeight(LumenSpace.touch),
              ),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Remover do aparelho'),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(
          LumenSpace.gutter,
          8,
          LumenSpace.gutter,
          12,
        ),
        child: SizedBox(
          height: 56,
          child: card.installed
              ? FilledButton.icon(
                  onPressed: () {
                    catalog.selectCard(card.id);
                    Navigator.of(context).pop();
                    onUse();
                  },
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text('Usar em Criar'),
                )
              : installingHere
              ? FilledButton.tonalIcon(
                  onPressed: catalog.cancelInstall,
                  icon: const Icon(Icons.close_rounded),
                  label: Text(
                    'Baixando ${((card.variants.where((v) => v.installing).firstOrNull?.progress ?? 0) * 100).round()} % · Cancelar',
                  ),
                )
              : FilledButton.icon(
                  onPressed: download != null
                      ? null
                      : () => _install(context, catalog, card.defaultSelection),
                  icon: const Icon(Icons.download_rounded),
                  label: Text(
                    download != null
                        ? 'Outro download em andamento'
                        : 'Baixar ${formatBytes(card.downloadBytes)}',
                  ),
                ),
        ),
      ),
    );
  }

  static Future<void> _install(
    BuildContext context,
    CatalogController catalog,
    ModelSelection selection,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final failure = await catalog.install(selection);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            failure ?? 'Baixando. O progresso aparece aqui e na notificação.',
          ),
        ),
      );
  }

  Future<void> _removeAll(BuildContext context, ModelCard card) async {
    final catalog = CatalogScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showChoiceSheet<bool>(
      context,
      title: 'Remover ${card.name}?',
      body:
          'Os arquivos que outro modelo instalado também usa ficam no aparelho. Dá para baixar de novo depois.',
      choices: const [
        SheetChoice(
          value: true,
          label: 'Remover do aparelho',
          icon: Icons.delete_outline_rounded,
          primary: true,
        ),
      ],
    );
    if (confirmed != true) return;
    try {
      final freed = await catalog.deleteCard(card.id);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${card.name} removido; ${formatBytes(freed)} liberados.',
          ),
        ),
      );
    } on PlatformException catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(error.message ?? error.code)),
      );
    }
  }

  Future<void> _forget(BuildContext context, ModelCard card) async {
    final catalog = CatalogScope.read(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showChoiceSheet<bool>(
      context,
      title: 'Esquecer ${card.name}?',
      body: 'O manifesto e os arquivos que só este pacote usa são apagados.',
      choices: const [
        SheetChoice(
          value: true,
          label: 'Esquecer o pacote',
          icon: Icons.delete_forever_outlined,
          primary: true,
        ),
      ],
    );
    if (confirmed != true) return;
    try {
      final freed = await AiHost.deleteCardFiles(card.id);
      await catalog.refresh();
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            freed == 0
                ? 'Pacote esquecido.'
                : 'Pacote esquecido; ${formatBytes(freed)} liberados.',
          ),
        ),
      );
    } on PlatformException catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(error.message ?? error.code)),
      );
    }
  }

  /// As opções além da combinação padrão, cada uma com o papel dos arquivos que só ela usa.
  static List<_Option> _options(ModelCard card) {
    final base = card.defaultSelection;
    final basePack = card.variantFor(base)?.packId;
    final roles = {for (final c in card.components) ...c.roles};
    return [
      for (final recipe in card.recipes)
        if (recipe.id != card.defaultRecipe.id) ...[
          _Option(
            label: recipe.label,
            summary: recipe.summary,
            role: 'recipe:${recipe.id}',
            experimental: recipe.experimental,
            selection: base.copyWith(
              recipeId: recipe.id,
              precisionId: recipe.precisions.first,
            ),
          ),
          // As outras precisões da receita têm arquivo próprio: baixar e apagar à parte.
          for (final precision in recipe.precisions.skip(1))
            _Option(
              label: '${recipe.label} · ${precision.toUpperCase()}',
              summary: [
                'Os mesmos pesos em ${precision.toUpperCase()}',
                if (recipe.precisionNotes[precision] case final note?) note,
              ].join(': '),
              role: 'recipe:${recipe.id}:$precision',
              experimental: recipe.experimental,
              selection: base.copyWith(
                recipeId: recipe.id,
                precisionId: precision,
              ),
            ),
        ],
      for (final encoder in card.encoders)
        if (encoder.id != 'default')
          _Option(
            label: encoder.label,
            summary: encoder.summary,
            role: 'encoder:${encoder.id}',
            selection: base.copyWith(encoderId: encoder.id),
          ),
      for (final addOn in card.addOns)
        _Option(
          label: addOn.label,
          summary: addOn.summary,
          role: 'addOn:${addOn.id}',
          selection: base.withAddOn(addOn.id, true),
        ),
      for (final role in roles)
        if (role.startsWith('precision:'))
          _Option(
            label: 'Precisão ${role.substring(10).toUpperCase()}',
            summary:
                'Pesos em ${role.substring(10).toUpperCase()}: mais fiéis e maiores que os padrão.',
            role: role,
            selection: base.copyWith(precisionId: role.substring(10)),
          ),
    ].where((option) {
      final variant = card.variantFor(option.selection);
      if (variant == null) return false;
      // Um modo que roda com os mesmos arquivos do padrão (o "Refinado" do Jeveration) não tem o
      // que baixar nem apagar: ele se escolhe em Criar, e os tempos dele estão no cartão acima.
      return !(option.role.startsWith('recipe:') && variant.packId == basePack);
    }).toList();
  }
}

class _Option {
  const _Option({
    required this.label,
    required this.summary,
    required this.role,
    required this.selection,
    this.experimental = false,
  });

  final String label;
  final String summary;

  /// Como o catálogo marca os arquivos desta opção (`addOn:vision`, `recipe:…`).
  final String role;
  final ModelSelection selection;
  final bool experimental;
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.card,
    required this.option,
    required this.catalog,
  });

  final ModelCard card;
  final _Option option;
  final CatalogController catalog;

  /// Os arquivos que só esta opção usa: é o que "Remover" apaga.
  List<String> get _ownFiles => [
    for (final component in card.components)
      if (component.roles.isNotEmpty &&
          component.roles.every((role) => role == option.role) &&
          component.ready)
        component.file,
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final variant = card.variantFor(option.selection)!;
    final own = _ownFiles;
    final busy = catalog.snapshot.download != null;
    Widget action;
    if (variant.installing) {
      action = Text(
        'Baixando ${(variant.progress * 100).round()} %',
        style: text.labelLarge?.copyWith(color: LumenColors.amber),
      );
    } else if (variant.installed) {
      action = own.isEmpty
          ? Text(
              'No aparelho',
              style: text.labelLarge?.copyWith(color: LumenColors.acid),
            )
          : TextButton.icon(
              onPressed: () => _remove(context, own),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Remover'),
            );
    } else {
      action = FilledButton.tonalIcon(
        onPressed: busy
            ? null
            : () =>
                  ModelDetailsPage._install(context, catalog, option.selection),
        icon: const Icon(Icons.download_rounded),
        label: Text(formatBytes(variant.missingBytes)),
      );
    }
    return LumenCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(option.label, style: text.titleSmall),
          const SizedBox(height: 2),
          Text(option.summary, style: text.bodySmall),
          if (option.experimental) ...[
            const SizedBox(height: 6),
            const StatusPill(
              label: 'Experimental',
              icon: Icons.science_outlined,
              color: LumenColors.amber,
            ),
          ],
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerRight, child: action),
        ],
      ),
    );
  }

  Future<void> _remove(BuildContext context, List<String> files) async {
    final messenger = ScaffoldMessenger.of(context);
    final bytes = card.components
        .where((component) => files.contains(component.file))
        .fold<int>(0, (sum, component) => sum + component.bytes);
    final confirmed = await showChoiceSheet<bool>(
      context,
      title: 'Remover ${option.label}?',
      body:
          'Sai só o que esta opção usa (${formatBytes(bytes)}). O resto de ${card.name} continua.',
      choices: const [
        SheetChoice(
          value: true,
          label: 'Remover a opção',
          icon: Icons.delete_outline_rounded,
          primary: true,
        ),
      ],
    );
    if (confirmed != true) return;
    try {
      final freed = await catalog.deleteCard(card.id, files: files);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${option.label} removida; ${formatBytes(freed)} liberados.',
          ),
        ),
      );
    } on PlatformException catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(error.message ?? error.code)),
      );
    }
  }
}

class _Capabilities extends StatelessWidget {
  const _Capabilities({required this.card, required this.catalog});

  final ModelCard card;
  final CatalogController catalog;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final reachable = Capabilities.reachable(card);
    final rows = <Widget>[];
    for (final capability in Capability.values) {
      if (!reachable.contains(capability)) continue;
      final addOn = card.capabilities.contains(capability)
          ? null
          : card.addOns
                .where((a) => a.unlocks.contains(capability))
                .firstOrNull;
      final state = Capabilities.stateOf(
        catalog.snapshot,
        addOn == null
            ? card.defaultSelection
            : card.defaultSelection.withAddOn(addOn.id, true),
        capability,
      );
      final note = switch (state.readiness) {
        Readiness.ready => 'pronto',
        Readiness.needsDownload =>
          addOn != null
              ? 'com ${addOn.label} (+${formatBytes(state.bytes)})'
              : 'depois de baixar',
        Readiness.unavailable => state.reason ?? 'indisponível',
      };
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Icon(
                capabilityIcon(capability),
                size: 20,
                color: state.ready ? LumenColors.acid : LumenColors.muted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: Capabilities.label(capability),
                        style: text.bodyMedium,
                      ),
                      TextSpan(text: '  $note', style: text.bodySmall),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return LumenCard(child: Column(children: rows));
  }
}

class _Timings extends StatelessWidget {
  const _Timings({required this.card, required this.catalog});

  final ModelCard card;
  final CatalogController catalog;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Os modos que rodam com os arquivos do padrão aparecem aqui, cada um com o seu tempo (o
    // "Instantâneo" e o "Refinado" do Jeveration). Os que têm arquivos próprios ficam nas opções.
    final basePack = card.variantFor(card.defaultSelection)?.packId;
    final recipes = [
      for (final recipe in catalog.recipesOf(card))
        if (recipe.id == card.defaultRecipe.id ||
            card
                    .variantFor(
                      card.defaultSelection.copyWith(
                        recipeId: recipe.id,
                        precisionId: recipe.precisions.first,
                      ),
                    )
                    ?.packId ==
                basePack)
          recipe,
    ];
    final recipe = card.defaultRecipe;
    final tiers = ImageFormats.tiers(card.sizes);
    final rows = <Widget>[];
    int? peak;
    var anyMeasured = false;
    for (final mode in recipes) {
      for (final entry in tiers.entries) {
        final side = entry.value;
        final estimate = catalog.perf.estimate(
          card: card,
          recipe: mode,
          width: side,
          height: side,
          steps: mode.steps,
        );
        if (estimate == null) continue;
        anyMeasured |= estimate.measured;
        if (estimate.peakMb != null &&
            (peak == null || estimate.peakMb! > peak)) {
          peak = estimate.peakMb;
        }
        rows.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    recipes.length > 1
                        ? [
                            mode.label,
                            card.stepsLabel(mode.steps),
                            if (tiers.length > 1) '$side px',
                          ].join(' · ')
                        : '${entry.key.label} · $side px',
                    style: text.bodyMedium,
                  ),
                ),
                Text(
                  estimate.measured
                      ? '${estimate.short} · medido (${estimate.samples})'
                      : '${estimate.short} · estimativa',
                  style: text.labelLarge?.copyWith(
                    color: estimate.measured ? LumenColors.acid : null,
                    fontFeatures: tabularFigures,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }
    return LumenCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (rows.isEmpty)
            Text(
              'Sem tempo de referência para este modelo.',
              style: text.bodySmall,
            )
          else
            ...rows,
          const SizedBox(height: 6),
          Text(
            [
              if (recipes.length < 2)
                '${recipe.label}, ${card.stepsLabel(recipe.steps)}',
              if (peak != null)
                'pico de memória ${formatBytes(peak * 1024 * 1024)}',
              if (!anyMeasured)
                'o tempo de verdade aparece depois da primeira geração',
            ].join(' · '),
            style: text.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _ComponentRow extends StatelessWidget {
  const _ComponentRow({required this.component, required this.catalog});

  final CardComponent component;
  final CatalogController catalog;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shared = component.sharedWith
        .map((id) => catalog.snapshot.card(id)?.name ?? id)
        .toList(growable: false);
    return LumenCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              component.ready
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: component.ready ? LumenColors.acid : LumenColors.muted,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(component.label, style: text.titleSmall),
                Text(
                  [
                    formatBytes(component.bytes),
                    component.ready ? 'no aparelho' : 'falta baixar',
                  ].join(' · '),
                  style: text.bodySmall?.copyWith(fontFeatures: tabularFigures),
                ),
                if (shared.isNotEmpty)
                  Text(
                    'Compartilhado com ${shared.join(', ')}',
                    style: text.bodySmall?.copyWith(color: LumenColors.cyan),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Technical extends StatelessWidget {
  const _Technical({required this.card});

  final ModelCard card;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final precisions = {
      for (final recipe in card.recipes) ...recipe.precisions,
    }.map((p) => p.toUpperCase()).join(', ');
    final facts = <(String, String)>[
      ('Família', card.family),
      ('Identificador', card.id),
      ('Quantização', precisions),
      ('Lados aceitos', card.sizes.map((s) => '$s').join(', ')),
      ('Padrão', '${card.defaultResolution} px'),
      for (final component in card.components)
        (
          component.label,
          '${component.repo}\n${component.file} @ ${component.revision.length > 10 ? component.revision.substring(0, 10) : component.revision}',
        ),
    ];
    return LumenCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value) in facts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: text.labelMedium),
                  SelectableText(
                    value,
                    style: text.bodySmall?.copyWith(
                      fontFeatures: tabularFigures,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
