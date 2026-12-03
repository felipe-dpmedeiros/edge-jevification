import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/ai_host.dart';
import '../../../core/generation_timings.dart';
import '../../../core/formatting.dart' show formatDuration;
import '../../../design/components/sheets.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/studio_widgets.dart';
import '../../../l10n/localization.dart';

/// Os detalhes de uma imagem: o texto de fato usado, semente, modelo, tamanho, passos e o tempo de
/// cada etapa, com "Copiar tempos" e, enquanto a sessão da geração existir, "Rever o processo".
/// Serve ao resultado de Criar e ao visualizador da Galeria. Num GIF não há semente nem passos a
/// mostrar: no lugar, o formato.
Future<void> showResultDetails(
  BuildContext context, {
  required NativeImageResult result,
  required String prompt,
  String? recipeLabel,
  VoidCallback? onUseSeed,
  VoidCallback? onReplay,
}) => showLumenSheet<void>(
  context,
  builder: (sheet) {
    final text = Theme.of(sheet).textTheme;
    final timings = timingSummaryLine(result);
    Widget fact(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: LumenSpace.x2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 112, child: Text(label, style: text.bodySmall)),
          Expanded(
            child: Text(
              value,
              style: text.bodyMedium?.copyWith(
                color: LumenColors.paper,
                fontFeatures: tabularFigures,
              ),
            ),
          ),
        ],
      ),
    );
    return SheetBody(
      title: context.l10n.details,
      children: [
        LumenCard(
          color: Theme.of(sheet).colorScheme.surfaceContainerHighest,
          child: SelectableText(
            prompt,
            style: text.bodyMedium?.copyWith(color: LumenColors.paper),
          ),
        ),
        const SizedBox(height: LumenSpace.x4),
        fact(
          context.l10n.model,
          [
            result.model ?? result.modelId ?? '—',
            if (recipeLabel != null) recipeLabel,
          ].join(' · '),
        ),
        if (result.seed != null && !result.isAnimated)
          fact(context.l10n.seed, '${result.seed}'),
        fact(context.l10n.size, '${result.width} × ${result.height} px'),
        if (result.isAnimated)
          fact(context.l10n.format, context.l10n.loopingGif),
        if (result.steps != null && !result.isAnimated)
          fact(context.l10n.passes, '${result.steps}'),
        fact(context.l10n.totalTime, formatDuration(result.elapsedMs)),
        if (timings != null) fact(context.l10n.timeByStage, timings),
        fact(context.l10n.ranOn, result.backend),
        if (result.peakMemoryMb != null && result.peakMemoryMb! > 0)
          fact(
            context.l10n.peakMemory,
            '${(result.peakMemoryMb! / 1024).toStringAsFixed(1).replaceAll('.', ',')} GB',
          ),
        const SizedBox(height: LumenSpace.x3),
        Wrap(
          spacing: LumenSpace.x2,
          runSpacing: LumenSpace.x2,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(
                    text: describeGenerationTimings(result, prompt: prompt),
                  ),
                );
                if (sheet.mounted) {
                  ScaffoldMessenger.of(sheet).showSnackBar(
                    SnackBar(content: Text(context.l10n.timingsCopied)),
                  );
                }
              },
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              label: Text(context.l10n.copyTimings),
            ),
            if (onReplay != null)
              OutlinedButton.icon(
                onPressed: () {
                  onReplay();
                  Navigator.pop(sheet);
                },
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: Text(context.l10n.revisitRun),
              ),
            if (onUseSeed != null && result.seed != null && !result.isAnimated)
              OutlinedButton.icon(
                onPressed: () {
                  onUseSeed();
                  Navigator.pop(sheet);
                },
                icon: const Icon(Icons.lock_outline_rounded, size: 18),
                label: Text(context.l10n.lockThisSeed),
              ),
          ],
        ),
      ],
    );
  },
);
