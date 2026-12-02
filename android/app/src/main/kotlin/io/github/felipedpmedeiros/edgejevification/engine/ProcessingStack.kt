package io.github.felipedpmedeiros.edgejevification.engine

import android.content.Context
import java.io.File

/**
 * A capacidade do kernel e o tipo do núcleo distinguem clusters. Frequência isolada pode
 * confundir seis Oryon com núcleos pequenos só porque dois Oryon têm um clock maior.
 */
internal data class CpuCore(
    val index: Int,
    val performance: Boolean,
    val maxKhz: Long,
)

/**
 * Os presets da tela de stack. `Normal` mantém exatamente a heurística que o app já usava.
 * `Automatico` usaria o que uma calibração medisse neste aparelho; este app não mede, e ele vale o
 * mesmo que o Normal (ver [ProcessingStack.loadCalibration]).
 */
internal enum class StackPreset { ECONOMICO, NORMAL, PERFORMANCE, EXTREMO, AUTOMATICO, MANUAL }

/** O regime de CPU que domina uma carga: cálculo em lote ou banda de memória, um token por vez. */
internal enum class CpuRegime { COMPUTE, BANDWIDTH }

/**
 * Configuração escolhida pelo usuário. A máscara é intenção, não garantia: o Android confina cada
 * processo a um cpuset e `sched_setaffinity` não escapa dele, então a máscara efetiva é sempre a
 * interseção com [ProcessingStack.allowedCpus].
 */
internal data class StackConfig(
    val preset: StackPreset,
    val cores: Set<Int>,
) {
    val mask: Long get() = cores.fold(0L) { acc, cpu -> acc or (1L shl cpu) }
}

internal object ProcessingStack {
    private const val PREFS = "processing_stack"
    private const val KEY_PRESET = "preset"
    private const val KEY_CORES = "cores"
    private const val KEY_CALIBRATION = "calibration"

    /**
     * O *nice* que o preset Extremo pede para a thread de geração — e, por herança, para as threads
     * que o ggml abre a partir dela.
     *
     * -10 e não -19: sem `CAP_SYS_NICE` o kernel recusa qualquer pedido abaixo disso para um app
     * comum, e um pedido recusado não avisa, só não acontece. O worker lê o valor de volta depois
     * de aplicar, então o relatório mostra o que valeu, não o que foi pedido.
     */
    private const val EXTREME_NICE = -10

    /** Quantos núcleos de eficiência o preset Performance deixa livres para o sistema. */
    private const val PERFORMANCE_RESERVED_EFFICIENCY = 3

    private val hardwareTopology: List<CpuCore> by lazy {
        val cpus = runCatching { parseCpuList(File("/sys/devices/system/cpu/present").readText()) }
            .getOrDefault(emptySet()).filter { it in 0..63 }.toSet()
            .ifEmpty { (0 until Runtime.getRuntime().availableProcessors().coerceAtLeast(1)).toSet() }
        val freqs = cpus.associateWith(::maxKhz)
        val capacities = cpus.associateWith { cpu ->
            runCatching { File("/sys/devices/system/cpu/cpu$cpu/cpu_capacity").readText().trim().toLong() }.getOrDefault(0L)
        }
        val kinds = runCatching { CpuCapabilities.parseCoreKinds(File("/proc/cpuinfo").readText()) }.getOrDefault(emptyMap())
        val performance = CpuCapabilities.performanceCores(freqs, capacities, kinds)
        cpus.sorted().map { index ->
            val khz = freqs[index] ?: 0L
            CpuCore(
                index = index,
                performance = index in performance,
                maxKhz = khz,
            )
        }
    }

    fun topology(): List<CpuCore> = hardwareTopology

    /**
     * Os núcleos que este processo pode realmente usar agora. `Cpus_allowed_list` já é o resultado
     * do cpuset somado a qualquer afinidade herdada, que é exatamente o que importa.
     */
    fun allowedCpus(): Set<Int> = runCatching {
        File("/proc/self/status").useLines { lines ->
            lines.firstOrNull { it.startsWith("Cpus_allowed_list:") }
                ?.substringAfter(':')
                ?.let(::parseCpuList)
                .orEmpty()
        }
    }.getOrNull()?.takeIf { it.isNotEmpty() }
        ?: topology().map(CpuCore::index).toSet()

    fun coresFor(
        preset: StackPreset,
        topology: List<CpuCore> = topology(),
        calibration: CpuCalibration? = null,
    ): Set<Int> {
        val performance = topology.filter(CpuCore::performance).map(CpuCore::index)
        val efficiency = topology.filterNot(CpuCore::performance).map(CpuCore::index)
        return when (preset) {
            // Sem calibração guardada o Automático é o Normal — a tela avisa que falta medir.
            StackPreset.AUTOMATICO -> calibration?.computeCores?.takeIf { it.isNotEmpty() }
                ?: coresFor(StackPreset.NORMAL, topology)
            // Só os pequenos: mais lento, mas é o que menos esquenta e menos consome.
            StackPreset.ECONOMICO -> efficiency.ifEmpty { performance }.toSet()
            // A heurística histórica: os grandes, porque o ggml sincroniza os workers por barreira
            // e um único núcleo lento arrasta cada operação para a velocidade dele.
            StackPreset.NORMAL -> if (performance.size >= 2) performance.toSet() else topology.map(CpuCore::index).toSet()
            StackPreset.PERFORMANCE ->
                (performance + efficiency.drop(PERFORMANCE_RESERVED_EFFICIENCY)).toSet().ifEmpty { performance.toSet() }
            // Os rápidos com prioridade máxima — não "todos". Medido no celular de teste, com o app
            // na frente e um modelo de imagem anterior ao Jeveration sobre o mesmo ggml: com os 8
            // núcleos a geração levou ~19% mais tempo que com os 4 grandes. Os pequenos seguram a
            // barreira do ggml e ainda disputam com a interface; quem quiser os 8 de propósito tem
            // o Manual.
            StackPreset.EXTREMO -> coresFor(StackPreset.NORMAL, topology)
            StackPreset.MANUAL -> topology.map(CpuCore::index).toSet()
        }
    }

    fun load(context: Context): StackConfig {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val preset = runCatching { StackPreset.valueOf(prefs.getString(KEY_PRESET, null) ?: "") }
            .getOrDefault(StackPreset.NORMAL)
        val stored = prefs.getString(KEY_CORES, null)
            ?.split(',')
            ?.mapNotNull { it.trim().toIntOrNull() }
            ?.toSet()
            .orEmpty()
        val calibration = loadCalibration(context)
        val cores = if (preset == StackPreset.MANUAL && stored.isNotEmpty()) stored else coresFor(preset, topology(), calibration)
        return StackConfig(preset, cores)
    }

    /**
     * Measured core choice of the Automatic preset. This app does not ship the calibration benchmark, so there is none
     * and Automatic is the same as Normal (the fast cores).
     */
    fun loadCalibration(@Suppress("UNUSED_PARAMETER") context: Context): CpuCalibration? = null

    /**
     * O *nice* a pedir para a geração. Só o Extremo pede prioridade; nos outros presets o valor é 0
     * e o worker deixa o escalonador decidir, que é o comportamento que o app sempre teve.
     *
     * Prioridade alta importa aqui porque o processo `:lumenjev` é de segundo plano para o Android:
     * sem isso o escalonador o rebaixa junto com o resto, e a geração perde tempo de CPU para
     * qualquer coisa em primeiro plano.
     */
    fun threadPriority(config: StackConfig): Int =
        if (config.preset == StackPreset.EXTREMO) EXTREME_NICE else 0

    /**
     * A máscara que vale a pena mandar ao processo de geração. Devolve 0 — "decida você" — quando
     * a escolha do usuário coincide com o padrão ou quando sobraria nada depois da interseção,
     * para que o worker mantenha a heurística dele em vez de receber uma máscara impossível.
     */
    fun effectiveMask(config: StackConfig): Long {
        val allowed = allowedCpus()
        val usable = config.cores.filter { it in allowed }
        if (usable.isEmpty()) return 0L
        return usable.fold(0L) { acc, cpu -> acc or (1L shl cpu) }
    }

    fun parseCpuList(raw: String): Set<Int> {
        val out = sortedSetOf<Int>()
        raw.trim().split(',').forEach { part ->
            val chunk = part.trim()
            if (chunk.isEmpty()) return@forEach
            val dash = chunk.indexOf('-')
            if (dash > 0) {
                val from = chunk.substring(0, dash).trim().toIntOrNull()
                val to = chunk.substring(dash + 1).trim().toIntOrNull()
                if (from != null && to != null && to >= from) (from..to).forEach(out::add)
            } else {
                chunk.toIntOrNull()?.let(out::add)
            }
        }
        return out
    }

    private fun maxKhz(index: Int): Long = runCatching {
        File("/sys/devices/system/cpu/cpu$index/cpufreq/cpuinfo_max_freq").readText().trim().toLong()
    }.getOrDefault(0L)
}

/** A measured core choice (kept for the API; this app never measures one). */
internal data class CpuCalibration(val computeCores: Set<Int>, val bandwidthCores: Set<Int>)
