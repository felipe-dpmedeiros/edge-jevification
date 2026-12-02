package io.github.felipedpmedeiros.edgejevification.engine

import java.io.File

/** Which ggml CPU kernels every core of this device can run: portable, dotprod with fp16, or those plus i8mm. */
internal enum class CpuKernelVariant { PORTABLE, DOTPROD, I8MM }

internal object CpuCapabilities {
    val features: Set<String> by lazy {
        runCatching { parseFeatures(File("/proc/cpuinfo").readText()) }.getOrDefault(emptySet())
    }

    val variant: CpuKernelVariant get() = select(features)

    fun parseFeatures(cpuInfo: String): Set<String> {
        val sets = cpuInfo.lineSequence().filter { it.substringBefore(':').trim() == "Features" }
            .map { it.substringAfter(':').trim().split(Regex("\\s+")).filter(String::isNotEmpty).toSet() }
            .toList()
        return sets.reduceOrNull { common, next -> common intersect next }.orEmpty()
    }

    fun select(features: Set<String>): CpuKernelVariant {
        if (!features.containsAll(setOf("asimd", "fphp", "asimdhp", "asimddp"))) return CpuKernelVariant.PORTABLE
        return if ("i8mm" in features) CpuKernelVariant.I8MM else CpuKernelVariant.DOTPROD
    }

    fun parseCoreKinds(cpuInfo: String): Map<Int, String> = buildMap {
        cpuInfo.split(Regex("\\r?\\n\\s*\\r?\\n")).forEach { block ->
            val fields = block.lineSequence().filter { ':' in it }
                .associate { it.substringBefore(':').trim() to it.substringAfter(':').trim() }
            val index = fields["processor"]?.toIntOrNull() ?: return@forEach
            val implementer = fields["CPU implementer"] ?: return@forEach
            val part = fields["CPU part"] ?: return@forEach
            put(index, "$implementer:$part")
        }
    }

    fun performanceCores(
        frequencies: Map<Int, Long>, capacities: Map<Int, Long>, kinds: Map<Int, String>,
    ): Set<Int> {
        val fastest = frequencies.maxByOrNull { it.value } ?: return emptySet()
        val maxCapacity = capacities.values.maxOrNull() ?: 0L
        val completeCapacity = maxCapacity > 0 && frequencies.keys.all { (capacities[it] ?: 0L) > 0 }
        return frequencies.keys.filter { cpu ->
            if (completeCapacity) capacities.getValue(cpu) >= maxCapacity * 0.75
            else fastest.value <= 0L || frequencies.getValue(cpu) >= fastest.value * 0.85 ||
                (kinds[fastest.key] != null && kinds[cpu] == kinds[fastest.key])
        }.toSet()
    }
}
