package io.github.felipedpmedeiros.edgejevification.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** The fake engine's animated effects: the dense queries' story, the loop of each effect and a GIF of the photo. */
class JevSynthDenseTest {
    private val cells = JevSynth.DENSE_COLUMNS * JevSynth.DENSE_ROWS

    /** A photo with detail everywhere: 4 × 4 cells of random colors, so blur and motion show in every region. */
    private fun texture(size: Int, seed: Int): IntArray {
        val random = kotlin.random.Random(seed)
        val colors = IntArray((size / 4 + 1) * (size / 4 + 1)) { random.nextInt() or (0xFF shl 24) }
        return IntArray(size * size) { i -> colors[(i / size / 4) * (size / 4 + 1) + (i % size) / 4] }
    }

    private fun meanDifference(a: IntArray, b: IntArray, from: Int = 0, to: Int = a.size): Double =
        (from until to).sumOf { i ->
            val p = a[i]
            val q = b[i]
            (abs((p shr 16 and 255) - (q shr 16 and 255)) + abs((p shr 8 and 255) - (q shr 8 and 255)) +
                abs((p and 255) - (q and 255))).toDouble()
        } / (to - from)

    @Test fun theDenseQueriesAre24By18AndSettleIntoTheHeadsReading() {
        assertEquals(432, cells)
        val synth = JevSynth(seed = 11)
        val size = 96
        val photo = synth.picture(size)
        val near = synth.nearness(photo, size)
        assertTrue(near.all { it in 0f..1f })
        val grid = synth.denseCells(near, size)
        assertEquals(cells, grid.size)
        // The ground comes closer toward the bottom.
        assertTrue(grid.takeLast(JevSynth.DENSE_COLUMNS).average() > grid.take(JevSynth.DENSE_COLUMNS).average() + 0.2)
        for (normals in listOf(false, true)) {
            val layers = (1..JevSynth.BACKBONE_LAYERS).map { synth.denseLayer(it, grid, normals) }
            for ((rgb, activity) in layers) {
                assertEquals(cells * 3, rgb.size)
                assertEquals(cells, activity.size)
                assertTrue(rgb.all { it in 0f..1f } && activity.all { it in 0f..1f })
            }
            val activity = layers.map { it.second.average() }
            assertTrue(activity.takeLast(4).average() < activity.subList(4, 12).average() * 0.5)
            val (codes, confidence) = synth.denseCodes(grid, normals)
            assertEquals(cells * 3, codes.size)
            // Continuous maps: no class to be unsure of, like the engine.
            assertTrue(confidence.all { it == 1f })
            val last = layers.last().first
            assertTrue(codes.indices.sumOf { abs(codes[it] - last[it]).toDouble() } / codes.size < 0.1)
        }
    }

    @Test fun aboutOneFrameInTenReachesTheScreenAndTheLastOne() {
        val engine = JevSynth.shownFrames(60)
        assertEquals(listOf(0, 6, 12, 18, 24, 30, 36, 42, 48, 54, 59), engine)
        val fake = JevSynth.shownFrames(JevSynth.GIF_FRAMES)
        assertEquals(11, fake.size)
        assertEquals(JevSynth.GIF_FRAMES - 1, fake.last())
        assertEquals((0 until 8).toList(), JevSynth.shownFrames(8))
    }

    @Test fun eachEffectMovesAndLoopsBackToItsFirstFrame() {
        val synth = JevSynth(seed = 5)
        val size = 128
        val photo = texture(size, seed = 5)
        val near = synth.nearness(photo, size)
        val count = JevSynth.GIF_FRAMES
        for (effect in JevTasks.ANIMATED) {
            val input = synth.animationInput(effect, photo, size, near)
            val first = synth.animationFrame(effect, input, 0, count)
            val middle = synth.animationFrame(effect, input, count / 2, count)
            val closing = synth.animationFrame(effect, input, count, count)
            assertEquals(size * size, first.size)
            assertTrue("$effect moves", meanDifference(first, middle) > 4.0)
            assertTrue("$effect loops", meanDifference(first, closing) < 1.0)
        }
    }

    @Test fun theFocusStartsNearAndTravelsFar() {
        val synth = JevSynth(seed = 9)
        val size = 128
        val photo = texture(size, seed = 9)
        val near = synth.nearness(photo, size)
        val input = synth.animationInput("giffocus", photo, size, near)
        val count = JevSynth.GIF_FRAMES
        val atNear = synth.animationFrame("giffocus", input, 0, count)
        val atFar = synth.animationFrame("giffocus", input, count / 2, count)
        val top = 0 to size * size / 4
        val bottom = size * size * 3 / 4 to size * size
        // Near (the bottom) is sharper at the start than half a loop later, and the far top the other way around.
        assertTrue(meanDifference(atNear, photo, bottom.first, bottom.second) < meanDifference(atFar, photo, bottom.first, bottom.second))
        assertTrue(meanDifference(atFar, photo, top.first, top.second) < meanDifference(atNear, photo, top.first, top.second))
    }

    @Test fun theFakeEnginesLoopIsARealGifOfThePhoto() {
        val synth = JevSynth(seed = 2)
        val size = JevSynth.IMAGE_SIZE
        val photo = synth.picture(size)
        val near = synth.nearness(photo, size)
        val input = synth.animationInput("gif3d", photo, size, near)
        val frames = (0 until JevSynth.GIF_FRAMES).map { synth.animationFrame("gif3d", input, it, JevSynth.GIF_FRAMES) }
        val gif = GifEncoder.encode(frames, size, size, JevSynth.GIF_DELAY_CS)
        println("GIF do simulador: ${gif.size / 1024} KB, ${frames.size} quadros de ${size}x$size")
        assertTrue("GIF de ${gif.size} bytes", gif.size < 8 * 1024 * 1024)
        val decoded = JdkGif.read(gif)
        assertEquals(JevSynth.GIF_FRAMES, decoded.size)
        assertTrue(decoded.all { it.width == size && it.height == size })
        val parsed = StrictGif.parse(gif)
        assertTrue(parsed.loops)
        assertEquals(List(JevSynth.GIF_FRAMES) { JevSynth.GIF_DELAY_CS }, parsed.delays)
    }
}
