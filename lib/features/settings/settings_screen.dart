import 'package:flutter/material.dart';

import '../../core/engine/run_prefs.dart';
import '../../design/kit/design.dart';
import '../../main.dart' show StudioScope, LanguageScope;
import '../../theme/app_theme.dart';
import '../../l10n/localization.dart';
import 'device_section.dart';

/// Ajustes: os poucos que valem para o Jeveration (efeitos da tela ao vivo, filtro de conteúdo),
/// o aparelho e as licenças.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const _languageNames = {
    'pt': 'Português (Brasil)',
    'en': 'English',
    'es': 'Español',
  };

  static Route<void> route() =>
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen());

  @override
  Widget build(BuildContext context) {
    final language = LanguageScope.of(context);
    final l10n = context.l10n;
    final generation = StudioScope.of(context);
    final settings = generation.settings;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: ListView(
        padding: const EdgeInsets.only(
          top: LumenSpace.x2,
          bottom: LumenSpace.x8,
        ),
        children: [
          AppListSection(
            header: l10n.language,
            children: [
              AppListTile(
                icon: Icons.language,
                title: l10n.appLanguage,
                subtitle: _languageNames[language.language],
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  builder: (sheetContext) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final locale in AppLocalizations.supportedLocales)
                          ListTile(
                            title: Text(_languageNames[locale.languageCode]!),
                            selected: language.language == locale.languageCode,
                            trailing: language.language == locale.languageCode
                                ? const Icon(Icons.check)
                                : null,
                            onTap: () {
                              language.onChanged(locale.languageCode);
                              Navigator.pop(sheetContext);
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          AppListSection(
            header: l10n.generation,
            children: [
              // Quanto a tela ao vivo se mexe enquanto o modelo trabalha.
              ListenableBuilder(
                listenable: RunPrefs.shared,
                builder: (context, _) {
                  final full = RunPrefs.shared.effects == RunEffects.full;
                  return AppSwitchTile(
                    icon: Icons.animation_rounded,
                    title: l10n.generationEffects,
                    subtitle: full ? l10n.fullEffects : l10n.economyEffects,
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
            header: l10n.privacy,
            children: [
              AppSwitchTile(
                icon: Icons.shield_outlined,
                title: settings.safetyEnabled ? l10n.filterOn : l10n.filterOff,
                subtitle: settings.safetyEnabled
                    ? l10n.filterOnDescription
                    : l10n.filterOffDescription,
                value: settings.safetyEnabled,
                onChanged: (value) =>
                    generation.update(settings.copyWith(safetyEnabled: value)),
              ),
              AppListTile(
                icon: Icons.cloud_off_rounded,
                title: l10n.privateProcessing,
                subtitle: l10n.privateProcessingDescription,
              ),
            ],
          ),
          const DeviceSection(),
          AppListSection(
            header: l10n.about,
            children: [
              AppListTile(
                icon: Icons.info_outline_rounded,
                title: 'Edge Jevification',
                subtitle: l10n.aboutApp,
              ),
              AppListTile(
                icon: Icons.gavel_rounded,
                title: l10n.licenses,
                subtitle: l10n.licensesDescription,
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
              l10n.licensesSummary,
              style: text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
