package io.github.felipedpmedeiros.edgejevification.engine

import android.util.Log

/**
 * JNI surface of liblumenjev.so: the Jeveration engine (arXiv 2611.24738). A Qwen3.5-4B backbone
 * run by a static llama.cpp reads the prompt and 128 decision tokens, a small head picks 128
 * image codes and a 24-layer ViT decoder paints 512 × 512 in one forward pass: no diffusion steps.
 *
 * Only the `:lumenjev` worker loads it. Every call is synchronous; [nativeGenerate] blocks for the
 * whole pass and reports what the model is doing through [JevListener] on the calling thread.
 *
 * Parameters travel as parallel key/value arrays, like the sd worker's:
 *  - create: `backbone_path`, `source_pt_path`, `decoder_pt_path`, `derived_dir`, `n_threads`.
 *  - generate: `prompt`, `seed`, `out_path` (PNG the engine writes), `n_threads`.
 */
internal object LumenJevNative {
    const val LIBRARY = "lumenjev"
    private const val TAG = "LumenJevNative"

    @Volatile private var loaded: Boolean? = null

    /**
     * Loads the library once. Fails soft: false when the build does not ship it (the x86_64
     * emulator, a build made before the native engine existed) or the loader refuses it.
     */
    @Synchronized
    fun ensureLoaded(): Boolean {
        loaded?.let { return it }
        val ok = try {
            System.loadLibrary(LIBRARY)
            true
        } catch (error: Throwable) {
            Log.w(TAG, "liblumenjev.so indisponível: ${error.message}")
            false
        }
        loaded = ok
        return ok
    }

    /** Context with the three weight files loaded; 0 on failure (see [nativeLastError]). */
    @JvmStatic external fun nativeCreate(keys: Array<String>, values: Array<String>): Long

    @JvmStatic external fun nativeLastError(): String

    /** Runs one generation and writes the PNG to `out_path`. "" when it worked, the error otherwise. */
    @JvmStatic external fun nativeGenerate(handle: Long, keys: Array<String>, values: Array<String>, listener: JevListener): String

    /** Asks the running pass to stop at the next layer boundary. */
    @JvmStatic external fun nativeCancel(handle: Long)

    @JvmStatic external fun nativeDestroy(handle: Long)

    /** Pins every thread of the process to [mask]; returns how many threads took it. */
    @JvmStatic external fun nativeSetAffinityAll(mask: Long): Int

    /** Thread count for the stages that have not started yet (the engine applies it at each stage and decoder layer). */
    @JvmStatic external fun nativeSetThreads(handle: Long, threads: Int)
}

/**
 * What the Jeveration pass tells while it runs. The engine finds these methods by name
 * (GetMethodID), so R8 must keep them (android/app/proguard-rules.pro, checked by
 * tools/check_jni_callbacks.py). Called synchronously on the generating thread: keep them short.
 */
internal interface JevListener {
    /** [stage] is `text`, `backbone`, `head` or `decode`; [state] `begin` or `end`; [seconds] since the pass started. */
    fun onStage(stage: String, state: String, seconds: Float)

    /**
     * One backbone layer finished ([layers] = 32): the 128 decision tokens laid out [w] × [h]
     * (16 × 8), colored by the first three principal components of each token's hidden state
     * ([rgb], 3 per cell, 0..1), and how much each cell changed since the previous layer
     * ([activity], 0..1).
     */
    fun onLayer(stage: String, layer: Int, layers: Int, seconds: Float, w: Int, h: Int, rgb: FloatArray, activity: FloatArray)

    /** The 128 chosen codes, same layout, colored by the PCA of their codebook vectors, with the head's confidence (0..1). */
    fun onCodes(w: Int, h: Int, rgb: FloatArray, confidence: FloatArray)

    /**
     * A decoder layer finished ([layers] = 24; the engine reports every second layer, 12 frames):
     * the image it would paint now, [w] × [h] (128 × 128) raw RGB888, row-major. The worker turns
     * it into a JPEG before it crosses to the app.
     */
    fun onFrame(layer: Int, layers: Int, seconds: Float, w: Int, h: Int, rgb: ByteArray)

    /** First run only: the engine converts or fetches weights into `derived_dir` ([done] of [total] bytes of [file]). */
    fun onConvert(file: String, done: Long, total: Long)
}
