import 'package:flutter/material.dart';

import '../../core/engine/run_prefs.dart';
import '../../design/kit/design.dart';
import '../../main.dart' show StudioScope;
import '../../theme/app_theme.dart';
import 'device_section.dart';

/// Ajustes: os poucos que valem para o Jeveration (efeitos da tela ao vivo, filtro de conteúdo),
/// o aparelho e as licenças.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen());

  @override
  Widget build(BuildContext context) {
    final generation = StudioScope.of(context);
    final settings = generation.settings;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListView(
        padding: const EdgeInsets.only(
          top: LumenSpace.x2,
          bottom: LumenSpace.x8,
        ),
        children: [
          AppListSection(
            header: 'Geração',
            children: [
              // Quanto a tela ao vivo se mexe enquanto o modelo trabalha.
              ListenableBuilder(
                listenable: RunPrefs.shared,
                builder: (context, _) {
                  final full = RunPrefs.shared.effects == RunEffects.full;
                  return AppSwitchTile(
                    icon: Icons.animation_rounded,
                    title: 'Efeitos durante a geração',
                    subtitle: full
                        ? 'Completo: o mosaico dos 128 tokens acende camada por camada.'
                        : 'Econômico: o palco troca seco, leituras a cada 2 s.',
                    value: full,
                    onChanged: (value) => RunPrefs.shared.update(
                      effects: value ? RunEffects.full : RunEffects.economy,
                    ),
                  );
                },
              ),
            ],
          ),
          AppListSection(
            header: 'Privacidade',
            children: [
              AppSwitchTile(
                icon: Icons.shield_outlined,
                title: settings.safetyEnabled
                    ? 'Filtro de conteúdo ligado'
                    : 'Filtro de conteúdo desligado',
                subtitle: settings.safetyEnabled
                    ? 'Barra termos explícitos, exploração de menores e violência gráfica no texto.'
                    : 'A descrição segue para o motor local sem esse filtro.',
                value: settings.safetyEnabled,
                onChanged: (value) =>
                    generation.update(settings.copyWith(safetyEnabled: value)),
              ),
              const AppListTile(
                icon: Icons.cloud_off_rounded,
                title: 'Tudo no aparelho',
                subtitle:
                    'Nada é enviado para servidores: a internet só baixa os modelos.',
              ),
            ],
          ),
          const DeviceSection(),
          AppListSection(
            header: 'Sobre',
            children: [
              const AppListTile(
                icon: Icons.info_outline_rounded,
                title: 'Edge Jevification',
                subtitle:
                    'Imagens numa passada só, com o Jeveration, no próprio celular. Código aberto (Apache-2.0).',
              ),
              AppListTile(
                icon: Icons.gavel_rounded,
                title: 'Licenças',
                subtitle: 'Bibliotecas do app e dos modelos.',
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Edge Jevification',
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LumenSpace.gutter * 2,
            ),
            child: Text(
              'Jeveration (Liu et al., arXiv 2611.24738), Qwen3.5-4B, TA-TiTok e o texto do CLIP: Apache-2.0. '
              'O motor usa o llama.cpp (MIT). A lista completa está em Licenças.',
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
