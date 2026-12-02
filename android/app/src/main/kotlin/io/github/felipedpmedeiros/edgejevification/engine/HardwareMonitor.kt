package io.github.felipedpmedeiros.edgejevification.engine

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import java.io.File

/**
 * Telemetria de hardware para a tela de stack.
 *
 * O que este aparelho **não** entrega: temperatura por núcleo. As `thermal_zone` do Android são
 * bloqueadas por SELinux para apps (o `type` e o `temp` voltam vazios até pelo shell), e não há
 * API pública equivalente. Em vez de inventar um número por núcleo, a tela mostra frequência e
 * uso reais por núcleo, e o calor aparece onde ele é mensurável de verdade: temperatura da
 * bateria e o headroom térmico do sistema.
 */
internal class HardwareMonitor(private val appContext: Context) {
    private companion object {
        private const val HISTORY_SIZE = 180
        /** `/proc/stat` conta em jiffies; o kernel do Android usa 100 Hz. */
        private const val MIN_DELTA_JIFFIES = 1L

        /** Quantas `thermal_zone` vale a pena varrer antes de desistir. */
        private const val THERMAL_ZONE_LIMIT = 40

        /** Nomes de zona que costumam corresponder ao silício, e não à bateria ou à carcaça. */
        private val CPU_ZONE_HINTS = listOf("cpu", "tsens", "soc", "big", "little", "mtktscpu", "apu", "ap_ntc")

        /** Faixa plausível em °C; fora disso o valor é lixo ou está em outra unidade. */
        private const val MIN_PLAUSIBLE_C = -20.0
        private const val MAX_PLAUSIBLE_C = 150.0
    }

    private data class CpuTicks(val busy: Long, val total: Long)

    private val previous = HashMap<Int, CpuTicks>()
    private val history = ArrayDeque<Int>()
    @Volatile private var lastAggregate = 0

    @Synchronized
    fun snapshot(): Map<String, Any?> {
        val topology = ProcessingStack.topology()
        val allowed = ProcessingStack.allowedCpus()
        val usage = sampleUsage()
        val cores = topology.map { core ->
            val khz = currentKhz(core.index)
            mapOf(
                "index" to core.index,
                "performance" to core.performance,
                "maxKhz" to core.maxKhz,
                "currentKhz" to khz,
                "usage" to (usage[core.index] ?: -1),
                // Fração da frequência máxima. É o indicador que sempre existe: o governador sobe o
                // clock em resposta à carga, então `atual/máx` mede esforço de verdade — e, ao
                // contrário de /proc/stat, o sysfs de cpufreq é legível por apps neste Android.
                "freqLoad" to if (core.maxKhz > 0 && khz > 0) ((khz * 100) / core.maxKhz).toInt().coerceIn(0, 100) else -1,
                "online" to isOnline(core.index),
                "allowed" to (core.index in allowed),
            )
        }
        val byUsage = usage.values.filter { it >= 0 }
        val byFreq = cores.mapNotNull { (it["freqLoad"] as? Int)?.takeIf { load -> load >= 0 } }
        val aggregate = when {
            byUsage.isNotEmpty() -> byUsage.average().toInt()
            byFreq.isNotEmpty() -> byFreq.average().toInt()
            else -> lastAggregate
        }
        lastAggregate = aggregate
        history.addLast(aggregate)
        while (history.size > HISTORY_SIZE) history.removeFirst()

        return mapOf(
            "cores" to cores,
            "allowedCpus" to allowed.sorted(),
            "cpuUsage" to aggregate,
            // Diz à interface o que o número realmente significa, para ela não rotular frequência
            // como ocupação. Em Android recente `/proc/stat` é negado a apps sem sequer registrar
            // denial (regra `dontaudit`), então "freq" é o caso comum.
            "cpuUsageSource" to if (byUsage.isNotEmpty()) "stat" else "freq",
            "cpuHistory" to history.toList(),
            "memory" to memory(),
            "battery" to battery(),
            "thermal" to thermal(),
        )
    }

    /**
     * Uso por núcleo entre duas leituras. A primeira chamada não tem base de comparação e devolve
     * -1, que a interface mostra como "—" em vez de fingir 0%.
     */
    private fun sampleUsage(): Map<Int, Int> = runCatching {
        val out = HashMap<Int, Int>()
        File("/proc/stat").useLines { lines ->
            for (line in lines) {
                if (!line.startsWith("cpu") || line.startsWith("cpu ")) continue
                val parts = line.split(' ').filter { it.isNotEmpty() }
                val index = parts.firstOrNull()?.removePrefix("cpu")?.toIntOrNull() ?: continue
                val values = parts.drop(1).mapNotNull(String::toLongOrNull)
                if (values.size < 4) continue
                val idle = values[3] + (values.getOrNull(4) ?: 0L)
                val total = values.sum()
                val busy = total - idle
                val prev = previous.put(index, CpuTicks(busy, total))
                if (prev == null) {
                    out[index] = -1
                    continue
                }
                val deltaTotal = total - prev.total
                val deltaBusy = busy - prev.busy
                out[index] = if (deltaTotal < MIN_DELTA_JIFFIES) {
                    // Núcleo parado ou offline desde a última leitura: sem trabalho é 0%, não erro.
                    0
                } else {
                    ((deltaBusy * 100.0) / deltaTotal).toInt().coerceIn(0, 100)
                }
            }
        }
        out
    }.getOrDefault(emptyMap())

    private fun currentKhz(index: Int): Long = runCatching {
        File("/sys/devices/system/cpu/cpu$index/cpufreq/scaling_cur_freq").readText().trim().toLong()
    }.getOrDefault(0L)

    private fun isOnline(index: Int): Boolean = runCatching {
        // cpu0 nunca expõe `online` porque não pode ser desligado.
        val file = File("/sys/devices/system/cpu/cpu$index/online")
        if (!file.exists()) true else file.readText().trim() == "1"
    }.getOrDefault(true)

    private fun memory(): Map<String, Any?> {
        val info = ActivityManager.MemoryInfo()
        runCatching {
            (appContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(info)
        }
        val meminfo = runCatching {
            File("/proc/meminfo").useLines { lines ->
                lines.mapNotNull { line ->
                    val label = line.substringBefore(':', "")
                    val kb = line.substringAfter(':', "").trim().removeSuffix(" kB").trim().toLongOrNull()
                    if (label.isEmpty() || kb == null) null else label to kb
                }.toMap()
            }
        }.getOrDefault(emptyMap())
        val totalKb = meminfo["MemTotal"] ?: (info.totalMem / 1024)
        val availableKb = meminfo["MemAvailable"] ?: (info.availMem / 1024)
        return mapOf(
            "totalBytes" to totalKb * 1024,
            "availableBytes" to availableKb * 1024,
            "usedBytes" to (totalKb - availableKb).coerceAtLeast(0) * 1024,
            "lowMemory" to info.lowMemory,
            "thresholdBytes" to info.threshold,
            "swapFreeBytes" to (meminfo["SwapFree"] ?: 0L) * 1024,
        )
    }

    private fun battery(): Map<String, Any?> {
        val status: Intent? = runCatching {
            appContext.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        }.getOrNull()
        // EXTRA_TEMPERATURE vem em décimos de grau Celsius.
        val tenths = status?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
        val level = status?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = status?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        return mapOf(
            "temperatureC" to if (tenths == Int.MIN_VALUE) null else tenths / 10.0,
            "percent" to if (level >= 0 && scale > 0) (level * 100) / scale else null,
        )
    }

    /**
     * `getThermalHeadroom` devolve 0..1 (1 = no limite de throttling) e é a medida térmica que o
     * Android expõe de fato a um app. Pode devolver NaN quando o sistema ainda não tem previsão.
     */
    private fun thermal(): Map<String, Any?> {
        val power = runCatching { appContext.getSystemService(Context.POWER_SERVICE) as PowerManager }.getOrNull()
            ?: return mapOf("headroom" to null, "status" to null, "statusLabel" to null)
        val headroom = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            runCatching { power.getThermalHeadroom(60) }.getOrNull()?.takeIf { !it.isNaN() && it.isFinite() }
        } else {
            null
        }
        val status = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runCatching { power.currentThermalStatus }.getOrNull()
        } else {
            null
        }
        val cpu = cpuTemperature()
        return mapOf(
            "headroom" to headroom?.toDouble(),
            "status" to status,
            "statusLabel" to status?.let(::thermalLabel),
            "cpuC" to cpu?.first,
            "cpuSource" to cpu?.second,
        )
    }

    /**
     * Tenta ler a temperatura do silício direto do sysfs, do jeito que CPU-Z e afins fazem: varre as
     * `thermal_zone`, casa pelo campo `type` e descarta em silêncio o que for negado.
     *
     * Em muitos aparelhos isso funciona. Neste celular de teste **não**: o SELinux nega `sysfs_thermal` ao
     * domínio `untrusted_app` — e nega até ao `shell`, o que prova que nenhum código do lado do app
     * contorna. O sensor existe (o `dumpsys thermalservice` mostra CPU, GPU, NPU e SOC), mas o único
     * caminho oficial até ele, `HardwarePropertiesManager.getDeviceTemperatures`, é restrito a
     * device owner. Então isto é um bônus best-effort, não a fonte principal: quando volta nulo, a
     * interface mostra a temperatura da bateria, que o [battery] entrega por API pública.
     *
     * Devolve o par (graus Celsius, nome da zona) da zona mais quente que casou.
     */
    private fun cpuTemperature(): Pair<Double, String>? {
        var hottest: Pair<Double, String>? = null
        for (zone in 0 until THERMAL_ZONE_LIMIT) {
            val dir = File("/sys/class/thermal/thermal_zone$zone")
            // Uma zona ausente encerra a varredura; uma negada só pula, porque a numeração tem furos.
            if (!runCatching { dir.exists() }.getOrDefault(false)) {
                if (zone > 0 && hottest == null) continue else break
            }
            val type = runCatching { File(dir, "type").readText().trim().lowercase() }.getOrNull() ?: continue
            if (CPU_ZONE_HINTS.none { hint -> type.contains(hint) }) continue
            val raw = runCatching { File(dir, "temp").readText().trim().toDouble() }.getOrNull() ?: continue
            // Milésimos de grau na maioria dos kernels, décimos em alguns, graus em poucos.
            val celsius = when {
                raw > 10_000 -> raw / 1000.0
                raw > 1_000 -> raw / 100.0
                raw > 200 -> raw / 10.0
                else -> raw
            }
            if (celsius < MIN_PLAUSIBLE_C || celsius > MAX_PLAUSIBLE_C) continue
            if (hottest == null || celsius > hottest.first) hottest = celsius to type
        }
        return hottest
    }

    private fun thermalLabel(status: Int): String = when (status) {
        PowerManager.THERMAL_STATUS_NONE -> "Normal"
        PowerManager.THERMAL_STATUS_LIGHT -> "Leve"
        PowerManager.THERMAL_STATUS_MODERATE -> "Moderado"
        PowerManager.THERMAL_STATUS_SEVERE -> "Severo"
        PowerManager.THERMAL_STATUS_CRITICAL -> "Crítico"
        PowerManager.THERMAL_STATUS_EMERGENCY -> "Emergência"
        PowerManager.THERMAL_STATUS_SHUTDOWN -> "Desligando"
        else -> "Desconhecido"
    }
}
