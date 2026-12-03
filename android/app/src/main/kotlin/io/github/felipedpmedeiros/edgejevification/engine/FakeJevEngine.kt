package io.github.felipedpmedeiros.edgejevification.engine

import android.graphics.Bitmap
import android.os.SystemClock
import java.io.File
import java.io.FileOutputStream

/**
 * Stand-in for liblumenjev.so in debug builds that do not ship it (the x86_64 emulator, any build
 * made before the native engine exists). It follows the real engine's timeline and callbacks with
 * [JevSynth] data, so the run screen, the events and the replay can be exercised end to end.
 *
 * Timeline, as measured for the real engine on the test phone (4x Cortex-A78): text ~0.2 s, 32 backbone layers
 * ~190 ms apart, head ~0.6 s, a frame every second decoder layer (12 of 24) ~330 ms apart. With `rounds` above 1
 * ("Refinado") each extra pass is ~5 s of backbone without layer mosaics and the head choosing again. A debug file
 * `files/jev-fake-pace` holding a number stretches it (2 = twice as slow), for screenshots.
 */
internal class FakeJevEngine(private val filesDir: File) {
    @Volatile private var cancelled = false

    fun cancel() {
        cancelled = true
    }

    private val pace: Float
        get() = runCatching { File(filesDir, "jev-fake-pace").readText().trim().toFloat() }
            .getOrNull()?.coerceIn(0.1f, 20f) ?: 1f

    /** Same contract as [LumenJevNative.nativeGenerate]: "" when it worked, the error otherwise. */
    fun generate(params: Map<String, String>, derivedDir: File?, listener: JevListener): String {
        cancelled = false
        val out = params["out_path"]?.takeIf { it.isNotBlank() } ?: return "out_path ausente"
        val seed = params["seed"]?.toLongOrNull() ?: 0L
        val rounds = (params["rounds"]?.toIntOrNull() ?: 1).coerceIn(1, 3)
        val factor = pace
        val started = SystemClock.elapsedRealtime()
        fun seconds() = (SystemClock.elapsedRealtime() - started) / 1000f
        fun wait(ms: Long): Boolean {
            val until = SystemClock.elapsedRealtime() + (ms * factor).toLong()
            while (SystemClock.elapsedRealtime() < until) {
                if (cancelled) return false
                Thread.sleep(10)
            }
            return !cancelled
        }

        // First run of the real engine converts weights into derived_dir; the fake shows it once.
        if (derivedDir != null) {
            val marker = File(derivedDir, "fake-converted")
            if (!marker.isFile) {
                val total = 812L * 1024 * 1024
                for (part in 1..8) {
                    listener.onConvert("decoder512.gguf", total * part / 8, total)
                    if (!wait(150)) return "cancelado"
                }
                runCatching { derivedDir.mkdirs(); marker.writeText("1") }
            }
        }

        val synth = JevSynth(seed)
        listener.onStage("text", "begin", seconds())
        if (!wait(200)) return "cancelado"
        listener.onStage("text", "end", seconds())

        listener.onStage("backbone", "begin", seconds())
        for (layer in 1..JevSynth.BACKBONE_LAYERS) {
            if (!wait(190)) return "cancelado"
            val (rgb, activity) = synth.layer(layer)
            listener.onLayer("backbone", layer, JevSynth.BACKBONE_LAYERS, seconds(), JevSynth.COLUMNS, JevSynth.ROWS, rgb, activity)
        }
        listener.onStage("backbone", "end", seconds())

        listener.onStage("head", "begin", seconds())
        if (!wait(600)) return "cancelado"
        var choice = synth.codes()
        listener.onCodes(JevSynth.COLUMNS, JevSynth.ROWS, choice.first, choice.second)
        listener.onStage("head", "end", seconds())

        // "Refinado": like the engine, the next passes run the backbone again without the per-layer mosaics and the
        // head decides again the codes it was least sure of.
        for (round in 2..rounds) {
            listener.onStage("backbone", "begin", seconds())
            if (!wait(5000)) return "cancelado"
            listener.onStage("backbone", "end", seconds())
            listener.onStage("head", "begin", seconds())
            if (!wait(450)) return "cancelado"
            choice = synth.revised(choice)
            listener.onCodes(JevSynth.COLUMNS, JevSynth.ROWS, choice.first, choice.second)
            listener.onStage("head", "end", seconds())
        }

        listener.onStage("decode", "begin", seconds())
        val sharp = synth.picture(JevSynth.FRAME_SIZE)
        // Like the engine: a frame every second decoder layer (12 of 24), ~330 ms apart, raw RGB888.
        for (layer in 2..JevSynth.DECODER_LAYERS step 2) {
            if (!wait(330)) return "cancelado"
            val size = JevSynth.FRAME_SIZE
            listener.onFrame(layer, JevSynth.DECODER_LAYERS, seconds(), size, size, rgb(synth.frame(layer, sharp)))
        }
        listener.onStage("decode", "end", seconds())

        val size = JevSynth.IMAGE_SIZE
        val bitmap = Bitmap.createBitmap(synth.picture(size), size, size, Bitmap.Config.ARGB_8888)
        return try {
            File(out).parentFile?.mkdirs()
            FileOutputStream(out).use { stream ->
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)) return "falha ao codificar o PNG"
            }
            ""
        } catch (error: Throwable) {
            "falha ao gravar o PNG: ${error.message}"
        } finally {
            bitmap.recycle()
        }
    }

    private fun rgb(pixels: IntArray): ByteArray = ByteArray(pixels.size * 3) { i ->
        val p = pixels[i / 3]
        when (i % 3) {
            0 -> (p shr 16 and 255).toByte()
            1 -> (p shr 8 and 255).toByte()
            else -> (p and 255).toByte()
        }
    }
}
