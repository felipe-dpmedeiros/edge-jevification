import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/ai_host.dart';
import '../../design/kit/design.dart';
import '../../l10n/localization.dart';

/// O aparelho: modelo, Android, SoC e memória. O Jeveration roda só na CPU (os núcleos rápidos).
class DeviceSection extends StatefulWidget {
  const DeviceSection({super.key});

  @override
  State<DeviceSection> createState() => _DeviceSectionState();
}

class _DeviceSectionState extends State<DeviceSection> {
  DeviceProfile? _device;
  GenerationModelStatus? _memory;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final device = await AiHost.probeDevice();
      final packs = await AiHost.imageEngineCatalog();
      if (!mounted) return;
      setState(() {
        _device = device;
        _memory = packs.firstOrNull;
      });
    } catch (_) {
      // Sem o host (testes), a seção mostra o perfil padrão.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final profile = _device ?? DeviceProfile.fallback();
    final memory = _memory;
    final decimal = NumberFormat('0.0', l10n.localeName);
    String gb(int mb) => decimal.format(mb / 1024);
    return AppListSection(
      header: l10n.device,
      children: [
        AppListTile(
          icon: Icons.smartphone_rounded,
          title: profile.model,
          subtitle: profile.isPhysical
              ? profile.androidVersion
              : l10n.deviceEmulator(profile.androidVersion),
        ),
        AppListTile(
          icon: Icons.memory_rounded,
          title: l10n.memory,
          subtitle: memory == null || memory.memoryTotalMb <= 0
              ? '${decimal.format(profile.memoryGb)} GB'
              : l10n.deviceMemory(
                  gb(memory.memoryTotalMb),
                  gb(memory.memoryAvailableMb),
                ),
        ),
        if (profile.soc != null)
          AppListTile(
            icon: Icons.developer_board_rounded,
            title: 'SoC',
            subtitle: l10n.deviceSoc(profile.soc!),
          ),
      ],
    );
  }
}
