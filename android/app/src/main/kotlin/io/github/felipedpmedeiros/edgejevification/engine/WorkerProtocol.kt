package io.github.felipedpmedeiros.edgejevification.engine

/**
 * Keys and result codes shared by the app process ([ImageEngine], [JevWorkerClient]) and the Jeveration worker
 * ([LumenJevWorkerService]), which talk over the [IJevWorker] AIDL with Bundles.
 */
internal object WorkerProtocol {
    const val CHANNEL_ID = "jeveration_generation"

    const val KEY_PROMPT = "prompt"
    const val KEY_SEED = "seed"
    const val KEY_THREADS = "threads"
    /** CPU mask the request may use (0 = the fast cores the worker finds). */
    const val KEY_CPU_MASK = "cpuMask"
    /** The mask is a hard limit, core by core (Manual stack), instead of a preference. */
    const val KEY_CPU_MASK_STRICT = "cpuMaskStrict"
    const val KEY_THREAD_PRIORITY = "threadPriority"
    const val KEY_OUTPUT_DIR = "outputDir"
    const val KEY_OUTPUT_PREFIX = "outputPrefix"
    /** JSON the worker writes next to the PNG before reporting, so the gallery has it even if the app died. */
    const val KEY_SIDECAR = "sidecar"
    /** PNG, 512 x 512: the photo of an edit. */
    const val KEY_INIT_IMAGE_PATH = "initImagePath"

    const val CODE_BUSY = "WORKER_BUSY"
    const val CODE_LOAD_FAILED = "MODEL_LOAD_FAILED"
    const val CODE_GENERATION_FAILED = "GENERATION_FAILED"
    const val CODE_CANCELLED = "GENERATION_CANCELLED"
}
