import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/components/sheets.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../create_draft.dart';

/// O que fazer com o texto que o assistente devolveu.
enum ImproveChoice { use, edit, discard }

/// "Melhorar": o texto refinado aparece antes de gerar, com Usar, Editar e Descartar. Antes ele
/// aparecia embaixo do resultado, depois de a imagem já ter saído com ele.
Future<ImproveChoice?> showImproveSheet(
  BuildContext context, {
  required String original,
  required String improved,
  required int elapsedMs,
}) => showLumenSheet<ImproveChoice>(
  context,
  builder: (sheet) {
    final text = Theme.of(sheet).textTheme;
    return SheetBody(
      title: 'Descrição melhorada',
      subtitle:
          'Feita no aparelho em ${(elapsedMs / 1000).toStringAsFixed(1).replaceAll('.', ',')} s.',
      children: [
        LumenCard(
          color: Theme.of(sheet).colorScheme.surfaceContainerHighest,
          child: SelectableText(improved, style: text.bodyLarge),
        ),
        const SizedBox(height: LumenSpace.x3),
        Text(
          'Antes: $original',
          style: text.bodySmall,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: LumenSpace.x5),
        FilledButton.icon(
          onPressed: () => Navigator.pop(sheet, ImproveChoice.use),
          icon: const Icon(Icons.check_rounded, size: 20),
          label: const Text('Usar'),
        ),
        const SizedBox(height: LumenSpace.x2),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(sheet, ImproveChoice.edit),
                child: const Text('Editar'),
              ),
            ),
            const SizedBox(width: LumenSpace.x2),
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(sheet, ImproveChoice.discard),
                child: const Text('Descartar'),
              ),
            ),
          ],
        ),
      ],
    );
  },
);

/// Estilo visível: escolher aqui põe um chip removível ao lado do texto.
Future<void> showStyleSheet(BuildContext context, CreateDraft draft) =>
    showLumenSheet<void>(
      context,
      builder: (sheet) => ListenableBuilder(
        listenable: draft,
        builder: (sheet, _) {
          final scheme = Theme.of(sheet).colorScheme;
          final text = Theme.of(sheet).textTheme;
          return SheetBody(
            title: 'Estilo',
            subtitle: 'Acrescenta uma descrição em inglês ao fim do texto.',
            children: [
              for (final entry in CreateStyles.all.entries) ...[
                Material(
                  color: draft.style == entry.key
                      ? scheme.secondaryContainer
                      : scheme.surfaceContainer,
                  borderRadius: LumenRadius.mdAll,
                  child: InkWell(
                    borderRadius: LumenRadius.mdAll,
                    onTap: () {
                      draft.setStyle(
                        draft.style == entry.key ? null : entry.key,
                      );
                      Navigator.pop(sheet);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: LumenSpace.x4,
                        vertical: LumenSpace.x3,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.key,
                            style: text.titleSmall?.copyWith(
                              color: draft.style == entry.key
                                  ? scheme.onSecondaryContainer
                                  : null,
                            ),
                          ),
                          Text(
                            entry.value,
                            style: text.bodySmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: LumenSpace.x2),
              ],
              if (draft.style != null)
                TextButton(
                  onPressed: () {
                    draft.setStyle(null);
                    Navigator.pop(sheet);
                  },
                  child: const Text('Sem estilo'),
                ),
            ],
          );
        },
      ),
    );

/// Semente: sortear a cada imagem ou fixar um número, que fica visível e editável.
Future<void> showSeedSheet(
  BuildContext context,
  CreateDraft draft, {
  int? lastSeed,
}) => showLumenSheet<void>(
  context,
  builder: (_) => _SeedSheet(draft: draft, lastSeed: lastSeed),
);

class _SeedSheet extends StatefulWidget {
  const _SeedSheet({required this.draft, this.lastSeed});

  final CreateDraft draft;
  final int? lastSeed;

  @override
  State<_SeedSheet> createState() => _SeedSheetState();
}

class _SeedSheetState extends State<_SeedSheet> {
  late final _field = TextEditingController(text: '${widget.draft.lockedSeed}');

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _fix() {
    final value = int.tryParse(_field.text.trim());
    if (value != null) widget.draft.setLockedSeed(value);
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) => SheetBody(
        title: 'Semente',
        subtitle: 'A mesma semente com o mesmo texto e modelo repete a imagem.',
        children: [
          LumenSegmented<bool>(
            options: const [
              SegmentOption(
                value: false,
                label: 'Sortear',
                icon: Icons.casino_outlined,
              ),
              SegmentOption(
                value: true,
                label: 'Fixar',
                icon: Icons.lock_outline_rounded,
              ),
            ],
            selected: draft.seedLocked,
            onSelect: (locked) => locked ? _fix() : draft.setSeedLocked(false),
          ),
          const SizedBox(height: LumenSpace.x4),
          TextField(
            controller: _field,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(10),
            ],
            onChanged: (_) => _fix(),
            style: text.titleMedium?.copyWith(fontFeatures: tabularFigures),
            decoration: const InputDecoration(labelText: 'Semente fixa'),
          ),
          if (widget.lastSeed != null) ...[
            const SizedBox(height: LumenSpace.x2),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  _field.text = '${widget.lastSeed}';
                  _fix();
                },
                icon: const Icon(Icons.history_rounded, size: 20),
                label: Text('Usar a da última imagem (${widget.lastSeed})'),
              ),
            ),
          ],
          const SizedBox(height: LumenSpace.x3),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Pronto'),
          ),
        ],
      ),
    );
  }
}
