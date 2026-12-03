package io.github.felipedpmedeiros.edgejevification.engine

import android.os.Bundle

/**
 * The events a generation emits while it runs, as flat maps. The worker builds them in `:lumenjev`,
 * the callback carries them as bundles, [ImageEngine] stamps the time and adds what only the app
 * process can read (free memory, thermal headroom), and the bridge hands them to Dart.
 *
 * They replace the status poll for everything that changes during a run: each poll rebuilt the
 * whole Create screen.
 */
internal object RunEvents {
    const val TYPE = "type"

    /** App process: a job was accepted. `kind`, `modelId`, `modelName`, `family`, `width`, `height`, `seed`, `simulated`, `passes`. */
    const val START = "start"

    /** App process: pipeline phase changed. `phase`. */
    const val PHASE = "phase"

    /** Worker, about once a second: `cpuCores`, `cpuPeakCores`, `cpuCoresTotal`, `pssMb`, `peakPssMb`, `appliedPlan`. */
    const val TELEMETRY = "telemetry"

    /** App process: the job is over. `ok`, and `code` when it failed. */
    const val END = "end"

    /**
     * App process: something the person should know about this run. `code` is `LOW_MEMORY`, with
     * `expectedMb` (the peak this pack reached before), `availableMb` and `reclaimedMb`.
     */
    const val NOTICE = "notice"

    fun telemetry(
        cpuCores: Double,
        cpuPeakCores: Double,
        cpuCoresTotal: Int,
        pssMb: Long,
        peakPssMb: Long,
        appliedPlan: String,
    ): Bundle = Bundle().apply {
        putString(TYPE, TELEMETRY)
        putDouble("cpuCores", cpuCores)
        putDouble("cpuPeakCores", cpuPeakCores)
        putInt("cpuCoresTotal", cpuCoresTotal)
        putLong("pssMb", pssMb)
        putLong("peakPssMb", peakPssMb)
        putString("appliedPlan", appliedPlan)
    }

    // ------------------------------------------------------------------------------------------
    // Jeveration: one forward pass, or two in the "Refinado" mode (`backbone` and `head` then begin and end twice, and
    // `jevCodes` comes once per pass; only the first pass sends `jevLayer`). The run screen shows the model's internals.
    // ------------------------------------------------------------------------------------------

    /** Worker: a stage of the pass began or ended. `stage` (text|backbone|head|decode), `state` (begin|end), `seconds`. */
    const val JEV_STAGE = "jevStage"

    /**
     * Worker: a backbone layer finished. `stage`, `layer` (1-based), `layers`, `seconds`, `w`, `h`,
     * `rgb` (FloatArray, 3 per cell, 0..1: PCA of the decision tokens' hidden states) and
     * `activity` (FloatArray, 1 per cell, 0..1: change since the previous layer).
     */
    const val JEV_LAYER = "jevLayer"

    /** Worker: the head chose its codes. `w`, `h`, `rgb` (PCA of the codebook vectors), `confidence`. */
    const val JEV_CODES = "jevCodes"

    /** Worker: a decoder layer finished. `layer` (1-based), `layers`, `seconds`, `jpeg` (128 × 128). */
    const val JEV_FRAME = "jevFrame"

    /** Worker, first run only: weights converted on the device. `file`, `done`, `total` (bytes). */
    const val JEV_CONVERT = "jevConvert"

    fun jevStage(stage: String, state: String, seconds: Float): Bundle = Bundle().apply {
        putString(TYPE, JEV_STAGE)
        putString("stage", stage)
        putString("state", state)
        putFloat("seconds", seconds)
    }

    fun jevLayer(stage: String, layer: Int, layers: Int, seconds: Float, w: Int, h: Int, rgb: FloatArray, activity: FloatArray): Bundle =
        Bundle().apply {
            putString(TYPE, JEV_LAYER)
            putString("stage", stage)
            putInt("layer", layer)
            putInt("layers", layers)
            putFloat("seconds", seconds)
            putInt("w", w)
            putInt("h", h)
            putFloatArray("rgb", rgb)
            putFloatArray("activity", activity)
        }

    fun jevCodes(w: Int, h: Int, rgb: FloatArray, confidence: FloatArray): Bundle = Bundle().apply {
        putString(TYPE, JEV_CODES)
        putInt("w", w)
        putInt("h", h)
        putFloatArray("rgb", rgb)
        putFloatArray("confidence", confidence)
    }

    fun jevFrame(layer: Int, layers: Int, seconds: Float, jpeg: ByteArray): Bundle = Bundle().apply {
        putString(TYPE, JEV_FRAME)
        putInt("layer", layer)
        putInt("layers", layers)
        putFloat("seconds", seconds)
        putByteArray("jpeg", jpeg)
    }

    fun jevConvert(file: String, done: Long, total: Long): Bundle = Bundle().apply {
        putString(TYPE, JEV_CONVERT)
        putString("file", file)
        putLong("done", done)
        putLong("total", total)
    }

    /** The event types a run may carry; [toMap] copies only the value types these use. */
    val JEV_TYPES = setOf(JEV_STAGE, JEV_LAYER, JEV_CODES, JEV_FRAME, JEV_CONVERT)

    /**
     * A bundle as the map the platform channel sends. Only the value types the events use are
     * copied: the standard codec has no encoding for anything else, and a stray one would make
     * the whole event fail to send.
     */
    fun toMap(event: Bundle): MutableMap<String, Any?> {
        val map = LinkedHashMap<String, Any?>()
        for (key in event.keySet()) {
            @Suppress("DEPRECATION")
            when (val value = event.get(key)) {
                is String, is Int, is Long, is Double, is Boolean, is ByteArray -> map[key] = value
                is Float -> map[key] = value.toDouble()
                // The Jeveration mosaics (384 + 128 values per layer) arrive as FloatArray too.
                is FloatArray -> map[key] = DoubleArray(value.size) { value[it].toDouble() }
            }
        }
        return map
    }
}
