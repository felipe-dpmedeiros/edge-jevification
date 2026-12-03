package io.github.felipedpmedeiros.edgejevification.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The fake Jeveration engine must tell the paper's story, or the run screen proves nothing. */
class JevSynthTest {
    private val cells = JevSynth.COLUMNS * JevSynth.ROWS

    @Test fun backboneMosaicStirsThenSettles() {
        val synth = JevSynth(seed = 42)
        val activity = (1..JevSynth.BACKBONE_LAYERS).map { layer ->
            val (rgb, act) = synth.layer(layer)
            assertEquals(cells * 3, rgb.size)
            assertEquals(cells, act.size)
            assertTrue(rgb.all { it in 0f..1f })
            assertTrue(act.all { it in 0f..1f })
            act.average()
        }
        val middle = activity.subList(4, 12).average()
        val end = activity.takeLast(4).average()
        // Mexe no meio e assenta no fim: a última camada muda bem menos que as do meio.
        assertTrue("middle=$middle end=$end", end < middle * 0.5)
    }

    @Test fun lastLayerIsSortedIntoRegionsCloseToTheCodes() {
        val synth = JevSynth(seed = 7)
        var last = FloatArray(0)
        for (layer in 1..JevSynth.BACKBONE_LAYERS) last = synth.layer(layer).first
        val (codes, confidence) = synth.codes()
        assertEquals(cells, confidence.size)
        assertTrue(confidence.all { it in 0.2f..1f })
        var distance = 0f
        for (i in codes.indices) distance += kotlin.math.abs(codes[i] - last[i])
        assertTrue("mean distance ${distance / codes.size}", distance / codes.size < 0.1f)
    }

    @Test fun refinementRevisitsTheLessConfidentHalfAndEndsSurer() {
        val synth = JevSynth(seed = 9)
        for (layer in 1..JevSynth.BACKBONE_LAYERS) synth.layer(layer)
        val first = synth.codes()
        val (rgb, confidence) = synth.revised(first)
        assertEquals(cells * 3, rgb.size)
        assertEquals(cells, confidence.size)
        assertTrue(confidence.all { it in 0.2f..1f })
        // Só a metade menos confiante é decidida de novo; a outra fica como estava.
        val revisit = first.second.indices.sortedBy { first.second[it] }.take(cells / 2).toSet()
        val changed = (0 until cells).filter { cell -> (0 until 3).any { c -> rgb[cell * 3 + c] != first.first[cell * 3 + c] } }
        assertTrue("changed=$changed", changed.isNotEmpty() && changed.all { it in revisit })
        assertTrue(confidence.average() > first.second.average())
        // A primeira escolha não é alterada: a tela mostra as duas.
        assertEquals(first.first.toList(), synth.codes().first.toList())
    }

    @Test fun decoderFramesConvergeToThePicture() {
        val synth = JevSynth(seed = 3)
        val sharp = synth.picture(JevSynth.FRAME_SIZE)
        fun error(frame: IntArray): Double = frame.indices.sumOf { i ->
            val a = frame[i]
            val b = sharp[i]
            (kotlin.math.abs((a shr 16 and 255) - (b shr 16 and 255)) +
                kotlin.math.abs((a shr 8 and 255) - (b shr 8 and 255)) +
                kotlin.math.abs((a and 255) - (b and 255))).toDouble()
        } / frame.size
        val early = error(synth.frame(2, sharp))
        val late = error(synth.frame(JevSynth.DECODER_LAYERS, sharp))
        assertTrue("early=$early late=$late", late < early * 0.35)
        assertEquals(JevSynth.FRAME_SIZE * JevSynth.FRAME_SIZE, sharp.size)
    }
}
