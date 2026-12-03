import 'package:flutter/material.dart';

import '../../core/ai_host.dart';
import '../../design/kit/design.dart';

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
    final profile = _device ?? DeviceProfile.fallback();
    final memory = _memory;
    String gb(int mb) => (mb / 1024).toStringAsFixed(1).replaceAll('.', ',');
    return AppListSection(
      header: 'Aparelho',
      children: [
        AppListTile(
          icon: Icons.smartphone_rounded,
          title: profile.model,
          subtitle: profile.isPhysical
              ? profile.androidVersion
              : '${profile.androidVersion} · emulador (motor simulado)',
        ),
        AppListTile(
          icon: Icons.memory_rounded,
          title: 'Memória',
          subtitle: memory == null || memory.memoryTotalMb <= 0
              ? '${profile.memoryGb.toStringAsFixed(1).replaceAll('.', ',')} GB'
              : '${gb(memory.memoryTotalMb)} GB · ${gb(memory.memoryAvailableMb)} GB livres agora · o Jeveration usa ~4 GB',
        ),
        if (profile.soc != null)
          AppListTile(
            icon: Icons.developer_board_rounded,
            title: 'SoC',
            subtitle: '${profile.soc} · CPU, núcleos rápidos',
          ),
      ],
    );
  }
}
