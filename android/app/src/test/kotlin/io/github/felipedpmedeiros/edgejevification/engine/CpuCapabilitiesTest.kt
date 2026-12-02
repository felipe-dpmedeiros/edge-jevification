package io.github.felipedpmedeiros.edgejevification.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class CpuCapabilitiesTest {
    private val dotprod = setOf("fp", "asimd", "fphp", "asimdhp", "asimddp")

    @Test fun selectsOnlyInstructionsAvailableOnEveryCore() {
        assertEquals(CpuKernelVariant.PORTABLE, CpuCapabilities.select(emptySet()))
        assertEquals(CpuKernelVariant.PORTABLE, CpuCapabilities.select(dotprod - "asimdhp"))
        assertEquals(CpuKernelVariant.DOTPROD, CpuCapabilities.select(dotprod))
        assertEquals(CpuKernelVariant.I8MM, CpuCapabilities.select(dotprod + "i8mm"))
        val info = "processor : 0\nFeatures : ${dotprod.joinToString(" ")} i8mm\n" +
            "processor : 1\nFeatures : ${dotprod.joinToString(" ")}\n"
        val features = CpuCapabilities.parseFeatures(info)
        assertFalse("i8mm" in features)
        assertEquals(CpuKernelVariant.DOTPROD, CpuCapabilities.select(features))
    }

    @Test fun unknownOrUnavailableFeaturesUsePortableRuntime() {
        assertEquals(CpuKernelVariant.PORTABLE, CpuCapabilities.select(CpuCapabilities.parseFeatures("Permission denied")))
        assertEquals(CpuKernelVariant.PORTABLE, CpuCapabilities.select(setOf("i8mm")))
    }

    @Test fun clustersUseCapacityOrCoreTypeBeforeFrequencyAlone() {
        val moto = (0..7).associateWith { if (it < 4) 2_000_000L else 2_600_000L }
        val kinds = (0..7).associateWith { if (it < 4) "0x41:0xd05" else "0x41:0xd41" }
        assertEquals(setOf(4, 5, 6, 7), CpuCapabilities.performanceCores(moto, emptyMap(), kinds))
        val elite = (0..7).associateWith { if (it < 6) 3_532_800L else 4_473_600L }
        assertEquals((0..7).toSet(), CpuCapabilities.performanceCores(elite, emptyMap(), (0..7).associateWith { "0x51:0x001" }))
        assertEquals(setOf(4, 5, 6, 7), CpuCapabilities.performanceCores(moto, (0..7).associateWith { if (it < 4) 400L else 1024L }, emptyMap()))
        assertEquals((0..7).toSet(), CpuCapabilities.performanceCores((0..7).associateWith { 0L }, emptyMap(), emptyMap()))
    }

    @Test fun parsesCoreIdentityWithoutDependingOnCpuNumbering() {
        val text = "processor : 0\nCPU implementer : 0x41\nCPU part : 0xd41\n\n" +
            "processor : 4\nCPU implementer : 0x41\nCPU part : 0xd05\n"
        assertEquals(mapOf(0 to "0x41:0xd41", 4 to "0x41:0xd05"), CpuCapabilities.parseCoreKinds(text))
    }
}
