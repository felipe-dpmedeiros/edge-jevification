import 'ai_host.dart';

/// Regras de dimensão dos ajustes de tamanho: múltiplos de 64, de 256 a 1024, com corte para
/// baixo (pedir 300 px vira 256). A tela mostra o valor já normalizado, e o que se lê nela é o
/// que vai nos ajustes.
///
/// O Jeveration gera sempre 512 × 512: o host não lê o tamanho do pedido, e a tela de formato do
/// cartão só explica isso.
abstract final class ResolutionRules {
  /// Passo do [snap].
  static const step = 64;

  /// A faixa aceita.
  static const min = 256;
  static const max = 1024;

  /// Corta para a faixa e desce até o múltiplo de 64.
  static int snap(int value) {
    final bounded = value < min
        ? min
        : value > max
        ? max
        : value;
    return (bounded ~/ step) * step;
  }

  /// Lê um campo de texto do usuário. `null` quando não dá para entender o que
  /// foi digitado — a tela precisa distinguir "vazio/inválido" de "fora da faixa".
  static int? parse(String text) {
    final digits = text.trim();
    if (digits.isEmpty) return null;
    return int.tryParse(digits);
  }
}

/// Quão perigoso é gerar num tamanho, para este aparelho e este pack.
enum MemoryRisk {
  /// Cabe com folga na RAM livre agora.
  safe,

  /// Cabe, mas encosta no que o sistema tem livre: outros apps podem morrer.
  tight,

  /// A estimativa passa do que existe livre; o Android tende a matar o worker.
  over,
}

/// Estimativa do pico de RAM de uma geração, em MiB (a mesma unidade que o host
/// usa em `memoryAvailableMb` e `peakMemoryMb`): o maior arquivo de pesos do pack,
/// na parte que vira buffer residente, mais as ativações, que crescem com a área.
///
/// É uma conta grosseira: serve para dizer "não cabe" antes de o low-memory killer
/// dizer. O pico de verdade de cada geração chega pela telemetria do worker.
class MemoryForecast {
  const MemoryForecast({
    required this.weightsMb,
    required this.activationsMb,
    required this.availableMb,
    required this.risk,
  });

  /// O maior arquivo de pesos do pack, na parte que fica residente.
  final int weightsMb;

  /// Ativações, proporcionais à área em pixels.
  final int activationsMb;

  /// RAM livre do sistema no último status; 0 quando o host não respondeu.
  final int availableMb;
  final MemoryRisk risk;

  int get peakMb => weightsMb + activationsMb;

  /// Ativações a 256x256, crescendo com a área daí em diante.
  static const _activationMibAt256 = 170;
  static const _referenceArea = 256 * 256;

  /// Fração do arquivo GGUF que vira buffer residente: o resto são metadados e
  /// tensores que não entram nesse buffer.
  static const _bufferShareOfFile = 0.94;

  static MemoryForecast estimate({
    required GenerationModelStatus? pack,
    required int width,
    required int height,
  }) {
    final weightsMb = pack == null ? 0 : _residentWeightsMb(pack);
    final activationsMb =
        (_activationMibAt256 * (width * height) / _referenceArea).round();
    final availableMb = pack?.memoryAvailableMb ?? 0;
    final peakMb = weightsMb + activationsMb;
    final risk = availableMb <= 0
        // Sem leitura de RAM não dá para prometer nada; trata como apertado
        // quando a área passa do dobro de 512x512, que é o maior preset do app.
        ? (width * height > 2 * 512 * 512 ? MemoryRisk.tight : MemoryRisk.safe)
        : peakMb > availableMb
        ? MemoryRisk.over
        : peakMb > availableMb * 0.75
        ? MemoryRisk.tight
        : MemoryRisk.safe;
    return MemoryForecast(
      weightsMb: weightsMb,
      activationsMb: activationsMb,
      availableMb: availableMb,
      risk: risk,
    );
  }

  /// O maior artefato de pesos do pack. O LoRA fica de fora; o backbone, que o
  /// catálogo marca como encoder de texto, entra.
  static int _residentWeightsMb(GenerationModelStatus pack) {
    var largest = 0;
    for (final artifact in pack.artifacts) {
      if (artifact.kind == 'LORA') continue;
      if (artifact.bytes > largest) largest = artifact.bytes;
    }
    return (largest / (1024 * 1024) * _bufferShareOfFile).round();
  }
}
