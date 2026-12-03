package io.github.felipedpmedeiros.edgejevification.engine

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/**
 * The fake engine's GIF must be a real one: the JDK's decoder reads every frame, and a strict reader checks the loop,
 * the delay and each frame's LZW stream down to the end-of-information code ([StrictGif]).
 */
class GifEncoderTest {
    private fun paletteColor(index: Int): Int {
        val p = GifEncoder.palette
        return (0xFF shl 24) or ((p[index * 3].toInt() and 255) shl 16) or ((p[index * 3 + 1].toInt() and 255) shl 8) or
            (p[index * 3 + 2].toInt() and 255)
    }

    private fun indices(frame: IntArray, width: Int, height: Int): ByteArray =
        ByteArray(width * height).also { GifEncoder.quantize(frame, width, height, it) }

    /** What a decoder must show for [frame]: the palette color of each quantized pixel. */
    private fun expected(frame: IntArray, width: Int, height: Int): IntArray {
        val quantized = indices(frame, width, height)
        return IntArray(quantized.size) { paletteColor(quantized[it].toInt() and 255) }
    }

    @Test fun theJdkReadsEveryFrameAndTheStreamLoopsWithItsDelay() {
        val width = 64
        val height = 48
        val red = IntArray(width * height) { 0xFFFF0000.toInt() }
        val gradient = IntArray(width * height) { i -> (0xFF shl 24) or ((i % width) * 4 shl 16) or ((i / width) * 5 shl 8) or 128 }
        val random = Random(1)
        val noise = IntArray(width * height) { random.nextInt() or (0xFF shl 24) }
        val frames = listOf(red, gradient, noise)
        val gif = GifEncoder.encode(frames, width, height, delayCs = 12)

        val decoded = JdkGif.read(gif)
        assertEquals(3, decoded.size)
        for ((i, frame) in frames.withIndex()) {
            assertEquals(width, decoded[i].width)
            assertEquals(height, decoded[i].height)
            assertArrayEquals("frame $i", expected(frame, width, height), decoded[i].argb)
        }
        // A pure palette color comes back exact.
        assertEquals(0xFFFF0000.toInt(), decoded[0].argb[5 * width + 5])

        val parsed = StrictGif.parse(gif)
        assertTrue("loops", parsed.loops)
        assertEquals(listOf(12, 12, 12), parsed.delays)
        for ((i, frame) in frames.withIndex()) assertArrayEquals(indices(frame, width, height), parsed.frames[i])
    }

    @Test fun everyCodeWidthChangeAndTableResetDecodesStrictly() {
        // One row of random colors per width: almost every step adds a table entry, so the widths sweep the moments the
        // code size grows (also on the very last code) and, past 4096 entries, the table resets.
        val random = Random(7)
        for (width in (1..700) + listOf(3839, 3840, 3841, 3842, 4000, 8000)) {
            val frame = IntArray(width) { random.nextInt() or (0xFF shl 24) }
            val gif = GifEncoder.encode(listOf(frame), width, 1, delayCs = 4)
            assertArrayEquals("width $width", indices(frame, width, 1), StrictGif.parse(gif).frames.single())
        }
    }

    @Test fun aLargeFrameOfFlatAreasAndNoiseRoundTrips() {
        val size = 256
        val random = Random(3)
        val frame = IntArray(size * size) { i ->
            val x = i % size
            val y = i / size
            when {
                y < 100 -> 0xFF2040A0.toInt()
                x < 128 -> (0xFF shl 24) or (x * 2 shl 16) or (y shl 8) or 64
                else -> random.nextInt() or (0xFF shl 24)
            }
        }
        val gif = GifEncoder.encode(listOf(frame, frame), size, size, delayCs = 10)
        for (decoded in StrictGif.parse(gif).frames) assertArrayEquals(indices(frame, size, size), decoded)
        for (decoded in JdkGif.read(gif)) assertArrayEquals(expected(frame, size, size), decoded.argb)
    }
}
