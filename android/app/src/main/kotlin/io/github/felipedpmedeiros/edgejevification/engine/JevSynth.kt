package io.github.felipedpmedeiros.edgejevification.engine

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Synthetic but plausible Jeveration internals, for [FakeJevEngine]: no Android types, so the unit
 * tests check the same numbers the emulator draws.
 *
 * The story it tells is the paper's: the 128 decision tokens enter the backbone as copies of one
 * embedding (one flat color), the middle layers stir them (colors scatter, activity high), and the
 * last layers sort them into regions that will become sky, sun, ridge, water and ground (colors
 * settle, activity falls). The head snaps each token to a codebook entry, less sure on region
 * borders. The decoder paints coarse to fine: a blurry, noisy rough first, the picture at the end.
 *
 * The animated effects tell the dense heads' story instead: 432 queries (24 × 18 over the photo) go through the same
 * backbone and settle into near and far, a head reads the depth (or the surface normals) of each cell, and the photo
 * moves with it: the camera drifts ([animationFrame] "gif3d"), the focus travels ("giffocus"), a light sweeps
 * ("giflight").
 */
internal class JevSynth(seed: Long) {
    companion object {
        const val COLUMNS = 16
        const val ROWS = 8
        const val BACKBONE_LAYERS = 32
        const val DECODER_LAYERS = 24
        const val FRAME_SIZE = 128
        const val IMAGE_SIZE = 512

        /** The dense queries: one per vision token of the photo, 24 × 18. */
        const val DENSE_COLUMNS = 24
        const val DENSE_ROWS = 18

        /** The engine's depth ramp on screen (jev_pipeline.cpp, heat): far dark and cold, near bright and warm. */
        private val HEAT = arrayOf(
            floatArrayOf(0.05f, 0.03f, 0.12f),
            floatArrayOf(0.36f, 0.07f, 0.43f),
            floatArrayOf(0.80f, 0.24f, 0.27f),
            floatArrayOf(0.98f, 0.62f, 0.20f),
            floatArrayOf(0.99f, 0.96f, 0.75f),
        )

        /** The fake's loop: 20 frames of 12 cs, 2.4 s like the engine's 60 of 4 cs, and a lighter GIF. */
        const val GIF_FRAMES = 20
        const val GIF_DELAY_CS = 12

        /** Like the engine: about one frame in ten goes to the run screen, and the last. */
        fun shownFrames(count: Int): List<Int> {
            val every = max(1, count / 10)
            return (0 until count).filter { it % every == 0 || it == count - 1 }
        }

        /** "PCA" colors of the regions: arbitrary, like real principal components, but distinct. */
        private val REGION_COLORS = arrayOf(
            floatArrayOf(0.18f, 0.32f, 0.86f), // upper sky
            floatArrayOf(0.93f, 0.50f, 0.32f), // glow
            floatArrayOf(1.00f, 0.88f, 0.36f), // sun
            floatArrayOf(0.58f, 0.26f, 0.70f), // ridge
            floatArrayOf(0.14f, 0.76f, 0.74f), // water
            floatArrayOf(0.30f, 0.66f, 0.26f), // ground
        )

        private fun smoothstep(x: Float): Float {
            val t = x.coerceIn(0f, 1f)
            return t * t * (3f - 2f * t)
        }
    }

    private val random = Random(seed)
    private val hue = random.nextFloat()
    private val sunX = 0.3f + random.nextFloat() * 0.4f
    private val ridgePhase = random.nextFloat() * 6.28f

    /** One flat color for the token embedding the decision tokens start from. */
    private val start = floatArrayOf(0.42f, 0.46f, 0.50f)
    private val target: FloatArray = FloatArray(COLUMNS * ROWS * 3).also { out ->
        for (row in 0 until ROWS) for (column in 0 until COLUMNS) {
            val region = regionOf((column + 0.5f) / COLUMNS, (row + 0.5f) / ROWS)
            val base = REGION_COLORS[region]
            // Tokens of one region are close, not identical: a small smooth drift across the row.
            val drift = 0.06f * sin(column * 0.7f + row * 1.3f + hue * 6f)
            for (c in 0 until 3) out[(row * COLUMNS + column) * 3 + c] = (base[c] + drift).coerceIn(0f, 1f)
        }
    }
    private var chaos = FloatArray(COLUMNS * ROWS * 3) { 0.5f }
    private var previous: FloatArray? = null
    private var denseChaos = FloatArray(DENSE_COLUMNS * DENSE_ROWS * 3) { 0.5f }
    private var densePrevious: FloatArray? = null

    /** Region of a point in the picture (0 upper sky, 1 glow, 2 sun, 3 ridge, 4 water, 5 ground). */
    fun regionOf(x: Float, y: Float): Int {
        val ridge = ridgeAt(x)
        val dx = x - sunX
        val dy = (y - 0.40f) * 2f
        return when {
            y < ridge && sqrt(dx * dx + dy * dy) < 0.11f -> 2
            y < 0.30f -> 0
            y < ridge -> 1
            y < 0.62f -> 3
            y < 0.80f -> 4
            else -> 5
        }
    }

    private fun ridgeAt(x: Float): Float = 0.47f + 0.05f * sin(x * 9f + ridgePhase) + 0.025f * sin(x * 23f + ridgePhase * 2f)

    /**
     * The mosaic after backbone layer [layer] (1-based): rgb (3 per cell) and activity (1 per
     * cell, 0..1). Call in order: activity is the change since the previous call.
     */
    fun layer(layer: Int): Pair<FloatArray, FloatArray> {
        val t = layer.toFloat() / BACKBONE_LAYERS
        val stir = smoothstep(t / 0.25f)               // leave the shared embedding
        val settle = smoothstep((t - 0.35f) / 0.55f)    // sort into regions
        // The stirring is a random walk, so consecutive layers stay related.
        chaos = FloatArray(chaos.size) { i -> (0.62f * chaos[i] + 0.38f * random.nextFloat()).coerceIn(0f, 1f) }
        val rgb = FloatArray(COLUMNS * ROWS * 3) { i ->
            val c = i % 3
            val wild = start[c] * (1f - stir) + chaos[i] * stir
            (wild * (1f - settle) + target[i] * settle).coerceIn(0f, 1f)
        }
        // The first layer is compared with the shared embedding the tokens started from.
        val before = previous ?: FloatArray(rgb.size) { start[it % 3] }
        val activity = FloatArray(COLUMNS * ROWS) { cell ->
            var sum = 0f
            for (c in 0 until 3) sum += abs(rgb[cell * 3 + c] - before[cell * 3 + c])
            (sum * 2.2f).coerceIn(0f, 1f)
        }
        previous = rgb
        return rgb to activity
    }

    /** The head's choice: every token snapped to its region's codebook color, and how sure it was. */
    fun codes(): Pair<FloatArray, FloatArray> {
        val rgb = FloatArray(COLUMNS * ROWS * 3)
        val confidence = FloatArray(COLUMNS * ROWS)
        for (row in 0 until ROWS) for (column in 0 until COLUMNS) {
            val cell = row * COLUMNS + column
            val region = regionOf((column + 0.5f) / COLUMNS, (row + 0.5f) / ROWS)
            REGION_COLORS[region].copyInto(rgb, cell * 3)
            var border = 0
            for ((dc, dr) in listOf(-1 to 0, 1 to 0, 0 to -1, 0 to 1)) {
                val c = column + dc
                val r = row + dr
                if (c in 0 until COLUMNS && r in 0 until ROWS && regionOf((c + 0.5f) / COLUMNS, (r + 0.5f) / ROWS) != region) border++
            }
            confidence[cell] = ((if (border == 0) 0.93f else 0.72f - 0.08f * border) + (random.nextFloat() - 0.5f) * 0.08f).coerceIn(0.2f, 1f)
        }
        return rgb to confidence
    }

    /**
     * The refinement pass ("Refinado"): the half of the cells the head was least sure of is decided again with the
     * other half fixed. Some of them change code (here: a cell takes the color of a neighbouring region) and, with
     * half the picture known, the head is surer everywhere. [first] is what [codes] returned.
     */
    fun revised(first: Pair<FloatArray, FloatArray>): Pair<FloatArray, FloatArray> {
        val (firstRgb, firstConfidence) = first
        val rgb = firstRgb.copyOf()
        val revisit = firstConfidence.indices.sortedBy { firstConfidence[it] }.take(firstConfidence.size / 2).toSet()
        val confidence = FloatArray(firstConfidence.size) { cell ->
            val gain = if (cell in revisit) 0.45f else 0.25f
            (firstConfidence[cell] + (1f - firstConfidence[cell]) * gain).coerceIn(0.2f, 1f)
        }
        for (cell in revisit) {
            if (random.nextFloat() >= 0.45f) continue
            val column = cell % COLUMNS
            val row = cell / COLUMNS
            val region = regionOf((column + 0.5f) / COLUMNS, (row + 0.5f) / ROWS)
            val other = listOf(-1 to 0, 1 to 0, 0 to -1, 0 to 1)
                .map { (dc, dr) -> column + dc to row + dr }
                .filter { (c, r) -> c in 0 until COLUMNS && r in 0 until ROWS }
                .map { (c, r) -> regionOf((c + 0.5f) / COLUMNS, (r + 0.5f) / ROWS) }
                .firstOrNull { it != region }
            if (other != null) REGION_COLORS[other].copyInto(rgb, cell * 3)
        }
        return rgb to confidence
    }

    /** The picture itself, in real colors, at a point (0..1). */
    fun scene(x: Float, y: Float): Int {
        val ridge = ridgeAt(x)
        val warm = 0.5f + 0.5f * sin(hue * 6.28f)
        var r: Float
        var g: Float
        var b: Float
        if (y < ridge) {
            val k = (y / ridge).coerceIn(0f, 1f)
            r = 0.10f + 0.85f * k.pow(1.6f) * (0.7f + 0.3f * warm)
            g = 0.14f + 0.45f * k.pow(2.0f)
            b = 0.38f - 0.12f * k
            val dx = x - sunX
            val dy = (y - 0.40f) * 2f
            val d = sqrt(dx * dx + dy * dy)
            val sun = exp(-d * d * 90f) + 0.35f * exp(-d * d * 8f)
            r += sun * 0.9f
            g += sun * 0.75f
            b += sun * 0.35f
        } else if (y < 0.62f) {
            val k = (y - ridge) / (0.62f - ridge).coerceAtLeast(0.01f)
            r = 0.20f - 0.08f * k
            g = 0.12f + 0.04f * k
            b = 0.30f - 0.05f * k
        } else if (y < 0.80f) {
            // Water mirrors the sky above the ridge, darker, with ripples.
            val mirror = (0.62f - (y - 0.62f) * 1.4f).coerceIn(0.05f, 0.6f)
            val ripple = 0.04f * sin(y * 180f + x * 7f)
            val sky = scene(x, mirror)
            r = ((sky shr 16 and 255) / 255f) * 0.62f + ripple
            g = ((sky shr 8 and 255) / 255f) * 0.66f + ripple
            b = ((sky and 255) / 255f) * 0.78f + ripple
        } else {
            val k = (y - 0.80f) / 0.2f
            val grass = 0.5f + 0.5f * sin(x * 40f + y * 13f)
            r = 0.10f + 0.06f * grass - 0.03f * k
            g = 0.20f + 0.10f * grass - 0.05f * k
            b = 0.08f + 0.02f * grass
        }
        fun byte(v: Float) = (v.coerceIn(0f, 1f) * 255f).toInt()
        return (0xFF shl 24) or (byte(r) shl 16) or (byte(g) shl 8) or byte(b)
    }

    /** ARGB pixels of the full picture at [size] × [size]. */
    fun picture(size: Int): IntArray = IntArray(size * size) { i ->
        scene((i % size + 0.5f) / size, (i / size + 0.5f) / size)
    }

    // ------------------------------------------------------------------------------------------
    // Dense heads: the animated effects
    // ------------------------------------------------------------------------------------------

    /**
     * How near each pixel of a [size] × [size] photo is (0 far, 1 near): the ground comes closer toward the bottom, the
     * subject in the middle stands out, and the photo's own light and shade add relief. A plausible stand-in for the
     * depth head, not a measurement.
     */
    fun nearness(photo: IntArray, size: Int): FloatArray {
        val luma = FloatArray(size * size) { i ->
            val p = photo[i]
            (0.299f * (p shr 16 and 255) + 0.587f * (p shr 8 and 255) + 0.114f * (p and 255)) / 255f
        }
        val soft = boxBlur(luma, size, max(1, size / 64))
        return FloatArray(size * size) { i ->
            val x = (i % size + 0.5f) / size
            val y = (i / size + 0.5f) / size
            val ground = 0.12f + 0.62f * y.pow(1.3f)
            val dx = x - 0.5f
            val dy = y - 0.58f
            val subject = 0.30f * exp(-(dx * dx * 7f + dy * dy * 5f))
            (ground + subject + 0.16f * (soft[i] - 0.5f)).coerceIn(0f, 1f)
        }
    }

    /** The mean of [field] over each cell of the 24 × 18 grid of dense queries. */
    fun denseCells(field: FloatArray, size: Int): FloatArray {
        val cells = FloatArray(DENSE_COLUMNS * DENSE_ROWS)
        for (row in 0 until DENSE_ROWS) for (column in 0 until DENSE_COLUMNS) {
            val x0 = column * size / DENSE_COLUMNS
            val x1 = max(x0 + 1, (column + 1) * size / DENSE_COLUMNS)
            val y0 = row * size / DENSE_ROWS
            val y1 = max(y0 + 1, (row + 1) * size / DENSE_ROWS)
            var sum = 0f
            for (y in y0 until y1) for (x in x0 until x1) sum += field[y * size + x]
            cells[row * DENSE_COLUMNS + column] = sum / ((x1 - x0) * (y1 - y0))
        }
        return cells
    }

    /**
     * The color a cell settles into, as the engine paints it: depth on its heat ramp (far dark and cold, near bright and
     * warm), the normal as (n + 1) / 2.
     */
    private fun denseColor(cells: FloatArray, cell: Int, normals: Boolean, out: FloatArray, at: Int) {
        if (normals) {
            val column = cell % DENSE_COLUMNS
            val row = cell / DENSE_COLUMNS
            val left = cells[row * DENSE_COLUMNS + max(0, column - 1)]
            val right = cells[row * DENSE_COLUMNS + min(DENSE_COLUMNS - 1, column + 1)]
            val up = cells[max(0, row - 1) * DENSE_COLUMNS + column]
            val down = cells[min(DENSE_ROWS - 1, row + 1) * DENSE_COLUMNS + column]
            val nx = -(right - left) * 6f
            val ny = (down - up) * 6f
            val length = sqrt(nx * nx + ny * ny + 1f)
            out[at] = 0.5f + 0.5f * nx / length
            out[at + 1] = 0.5f + 0.5f * ny / length
            out[at + 2] = 0.5f + 0.5f / length
        } else {
            val t = cells[cell].coerceIn(0f, 1f) * 4f
            val i = min(3, t.toInt())
            val f = t - i
            for (k in 0 until 3) out[at + k] = HEAT[i][k] * (1f - f) + HEAT[i + 1][k] * f
        }
    }

    /**
     * The 24 × 18 mosaic of the dense queries after backbone layer [layer] (1-based): the same stir and settle as
     * [layer], toward the colors of [cells] (the nearness per cell). Call in order.
     */
    fun denseLayer(layer: Int, cells: FloatArray, normals: Boolean): Pair<FloatArray, FloatArray> {
        val count = DENSE_COLUMNS * DENSE_ROWS
        val t = layer.toFloat() / BACKBONE_LAYERS
        val stir = smoothstep(t / 0.25f)
        val settle = smoothstep((t - 0.35f) / 0.55f)
        denseChaos = FloatArray(denseChaos.size) { i -> (0.62f * denseChaos[i] + 0.38f * random.nextFloat()).coerceIn(0f, 1f) }
        val target = FloatArray(count * 3)
        for (cell in 0 until count) denseColor(cells, cell, normals, target, cell * 3)
        val rgb = FloatArray(count * 3) { i ->
            val wild = start[i % 3] * (1f - stir) + denseChaos[i] * stir
            (wild * (1f - settle) + target[i] * settle).coerceIn(0f, 1f)
        }
        val before = densePrevious ?: FloatArray(rgb.size) { start[it % 3] }
        val activity = FloatArray(count) { cell ->
            var sum = 0f
            for (c in 0 until 3) sum += abs(rgb[cell * 3 + c] - before[cell * 3 + c])
            (sum * 2.2f).coerceIn(0f, 1f)
        }
        densePrevious = rgb
        return rgb to activity
    }

    /**
     * The head's reading of each cell, in depth or normal colors. Like the engine, a continuous map has no class to be
     * sure of: the confidence is 1 everywhere.
     */
    fun denseCodes(cells: FloatArray, normals: Boolean): Pair<FloatArray, FloatArray> {
        val count = DENSE_COLUMNS * DENSE_ROWS
        val rgb = FloatArray(count * 3)
        for (cell in 0 until count) denseColor(cells, cell, normals, rgb, cell * 3)
        return rgb to FloatArray(count) { 1f }
    }

    /** What one effect needs from the photo, computed once for all its frames. */
    class AnimationInput internal constructor(
        val photo: IntArray,
        val size: Int,
        val near: FloatArray,
        internal val softBlur: IntArray?,
        internal val strongBlur: IntArray?,
        internal val normals: FloatArray?,
    )

    fun animationInput(effect: String, photo: IntArray, size: Int, near: FloatArray): AnimationInput = when (effect) {
        "giffocus" -> AnimationInput(photo, size, near, boxBlurArgb(photo, size, max(1, size / 170)), boxBlurArgb(photo, size, max(2, size / 70)), null)
        "giflight" -> AnimationInput(photo, size, near, null, null, surfaceNormals(boxBlur(near, size, max(1, size / 100)), size))
        else -> AnimationInput(photo, size, near, null, null, null)
    }

    /** Frame [k] of [count] of an effect: the loop closes on itself (frame [count] would be frame 0). */
    fun animationFrame(effect: String, input: AnimationInput, k: Int, count: Int): IntArray {
        val theta = 2.0 * PI * k / count
        return when (effect) {
            "gif3d" -> parallax(input, cos(theta).toFloat(), sin(theta).toFloat())
            "giffocus" -> focus(input, (0.5 + 0.5 * cos(theta)).toFloat())
            "giflight" -> light(input, cos(theta).toFloat(), sin(theta).toFloat())
            else -> throw IllegalArgumentException("efeito desconhecido: $effect")
        }
    }

    /** The camera drifts in a small ellipse: near things slide more than far ones, the photo zooms in a little. */
    private fun parallax(input: AnimationInput, cx: Float, cy: Float): IntArray {
        val size = input.size
        val half = size / 2f
        val zoom = 1f / 1.06f
        val dx = 0.030f * size * cx
        val dy = 0.018f * size * cy
        return IntArray(size * size) { i ->
            val shift = input.near[i] - 0.4f
            val x = half + ((i % size) + 0.5f - half) * zoom - dx * shift - 0.5f
            val y = half + ((i / size) + 0.5f - half) * zoom - dy * shift - 0.5f
            bilinear(input.photo, size, x, y)
        }
    }

    /** The plane in focus: sharp where the photo is that near, softer the farther from it. */
    private fun focus(input: AnimationInput, focusNear: Float): IntArray {
        val soft = input.softBlur!!
        val strong = input.strongBlur!!
        return IntArray(input.size * input.size) { i ->
            val blur = (abs(input.near[i] - focusNear) * 2.2f).coerceIn(0f, 1f)
            if (blur < 0.5f) mix(input.photo[i], soft[i], blur * 2f) else mix(soft[i], strong[i], blur * 2f - 1f)
        }
    }

    /** A warm light that circles the scene: lit where the surface faces it, in shadow where it turns away. */
    private fun light(input: AnimationInput, cx: Float, cy: Float): IntArray {
        val normals = input.normals!!
        val lx = 0.75f * cx
        val ly = 0.75f * cy
        val lz = 0.65f
        val length = sqrt(lx * lx + ly * ly + lz * lz)
        return IntArray(input.size * input.size) { i ->
            val facing = (normals[i * 3] * lx + normals[i * 3 + 1] * ly + normals[i * 3 + 2] * lz) / length
            val shade = 0.42f + 0.78f * max(0f, facing)
            val p = input.photo[i]
            fun byte(v: Float) = (v.coerceIn(0f, 255f)).toInt()
            (0xFF shl 24) or (byte((p shr 16 and 255) * shade * 1.06f) shl 16) or
                (byte((p shr 8 and 255) * shade) shl 8) or byte((p and 255) * shade * 0.90f)
        }
    }

    /** Normals of a nearness field (x right, y down on the screen, z toward the viewer), three per pixel. */
    private fun surfaceNormals(near: FloatArray, size: Int): FloatArray {
        val gain = size * 0.9f
        val out = FloatArray(size * size * 3)
        for (y in 0 until size) for (x in 0 until size) {
            val left = near[y * size + max(0, x - 1)]
            val right = near[y * size + min(size - 1, x + 1)]
            val up = near[max(0, y - 1) * size + x]
            val down = near[min(size - 1, y + 1) * size + x]
            val nx = -(right - left) * 0.5f * gain
            val ny = -(down - up) * 0.5f * gain
            val length = sqrt(nx * nx + ny * ny + 1f)
            val i = (y * size + x) * 3
            out[i] = nx / length
            out[i + 1] = ny / length
            out[i + 2] = 1f / length
        }
        return out
    }

    private fun bilinear(pixels: IntArray, size: Int, fx: Float, fy: Float): Int {
        val x = fx.coerceIn(0f, size - 1f)
        val y = fy.coerceIn(0f, size - 1f)
        val x0 = x.toInt()
        val y0 = y.toInt()
        val x1 = min(x0 + 1, size - 1)
        val y1 = min(y0 + 1, size - 1)
        val ax = x - x0
        val ay = y - y0
        return mix(mix(pixels[y0 * size + x0], pixels[y0 * size + x1], ax), mix(pixels[y1 * size + x0], pixels[y1 * size + x1], ax), ay)
    }

    private fun mix(a: Int, b: Int, t: Float): Int {
        fun channel(shift: Int): Int {
            val va = a shr shift and 255
            val vb = b shr shift and 255
            return (va + (vb - va) * t + 0.5f).toInt().coerceIn(0, 255)
        }
        return (0xFF shl 24) or (channel(16) shl 16) or (channel(8) shl 8) or channel(0)
    }

    /** Separable box blur of a single-channel field. */
    private fun boxBlur(field: FloatArray, size: Int, radius: Int): FloatArray {
        val window = (2 * radius + 1).toFloat()
        val across = FloatArray(field.size)
        for (y in 0 until size) {
            var sum = 0f
            for (x in -radius..radius) sum += field[y * size + x.coerceIn(0, size - 1)]
            for (x in 0 until size) {
                across[y * size + x] = sum / window
                sum += field[y * size + min(size - 1, x + radius + 1)] - field[y * size + max(0, x - radius)]
            }
        }
        val out = FloatArray(field.size)
        for (x in 0 until size) {
            var sum = 0f
            for (y in -radius..radius) sum += across[y.coerceIn(0, size - 1) * size + x]
            for (y in 0 until size) {
                out[y * size + x] = sum / window
                sum += across[min(size - 1, y + radius + 1) * size + x] - across[max(0, y - radius) * size + x]
            }
        }
        return out
    }

    /** The same box blur on each channel of ARGB pixels. */
    private fun boxBlurArgb(pixels: IntArray, size: Int, radius: Int): IntArray {
        val channels = Array(3) { c -> FloatArray(pixels.size) { i -> (pixels[i] shr (16 - 8 * c) and 255).toFloat() } }
        val blurred = Array(3) { c -> boxBlur(channels[c], size, radius) }
        return IntArray(pixels.size) { i ->
            fun byte(c: Int) = (blurred[c][i] + 0.5f).toInt().coerceIn(0, 255)
            (0xFF shl 24) or (byte(0) shl 16) or (byte(1) shl 8) or byte(2)
        }
    }

    /**
     * The decoder's view after layer [layer] (1-based) of [DECODER_LAYERS], at [FRAME_SIZE]: the
     * picture rendered at a resolution that grows with depth (coarse to fine), upscaled smoothly,
     * with noise that fades and a contrast that comes up.
     */
    fun frame(layer: Int, sharp: IntArray): IntArray {
        val size = FRAME_SIZE
        val t = (layer.toFloat() / DECODER_LAYERS).coerceIn(0f, 1f)
        val detail = smoothstep(t)
        val coarse = max(2, (2 + detail * detail * (size - 2)).toInt())
        // Downsample by box average: each coarse cell is the mean of the sharp pixels under it.
        val cells = FloatArray(coarse * coarse * 3)
        for (cy in 0 until coarse) for (cx in 0 until coarse) {
            val x0 = cx * size / coarse
            val x1 = max(x0 + 1, (cx + 1) * size / coarse)
            val y0 = cy * size / coarse
            val y1 = max(y0 + 1, (cy + 1) * size / coarse)
            var r = 0f
            var g = 0f
            var b = 0f
            for (y in y0 until y1) for (x in x0 until x1) {
                val p = sharp[y * size + x]
                r += (p shr 16 and 255)
                g += (p shr 8 and 255)
                b += (p and 255)
            }
            val n = ((x1 - x0) * (y1 - y0)).toFloat()
            val i = (cy * coarse + cx) * 3
            cells[i] = r / n / 255f
            cells[i + 1] = g / n / 255f
            cells[i + 2] = b / n / 255f
        }
        val noise = 0.30f * (1f - detail).pow(1.4f)
        val contrast = 0.55f + 0.45f * detail
        return IntArray(size * size) { i ->
            val fx = ((i % size) + 0.5f) / size * coarse - 0.5f
            val fy = ((i / size) + 0.5f) / size * coarse - 0.5f
            val x0 = fx.toInt().coerceIn(0, coarse - 1)
            val y0 = fy.toInt().coerceIn(0, coarse - 1)
            val x1 = min(x0 + 1, coarse - 1)
            val y1 = min(y0 + 1, coarse - 1)
            val ax = (fx - x0).coerceIn(0f, 1f)
            val ay = (fy - y0).coerceIn(0f, 1f)
            fun channel(c: Int): Float {
                val top = cells[(y0 * coarse + x0) * 3 + c] * (1 - ax) + cells[(y0 * coarse + x1) * 3 + c] * ax
                val bottom = cells[(y1 * coarse + x0) * 3 + c] * (1 - ax) + cells[(y1 * coarse + x1) * 3 + c] * ax
                val v = top * (1 - ay) + bottom * ay
                return 0.5f + (v - 0.5f) * contrast + (random.nextFloat() - 0.5f) * noise
            }
            fun byte(v: Float) = (v.coerceIn(0f, 1f) * 255f).toInt()
            (0xFF shl 24) or (byte(channel(0)) shl 16) or (byte(channel(1)) shl 8) or byte(channel(2))
        }
    }
}
