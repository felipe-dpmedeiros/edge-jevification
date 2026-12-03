package io.github.felipedpmedeiros.edgejevification.engine

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StatFs
import android.os.SystemClock
import android.provider.MediaStore
import android.util.Log
import io.github.felipedpmedeiros.edgejevification.AiHostException
import io.github.felipedpmedeiros.edgejevification.SourceLoader
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.random.Random

/**
 * App-process facade over the Jeveration worker (`:lumenjev`), the model store and the download service.
 *
 * One instance per process ([get]); the Flutter bridge uses it.
 */
internal class ImageEngine private constructor(context: Context) {
    companion object {
        const val RUNTIME = "llama.cpp · lumenjev"
        private const val TAG = "JevImageEngine"
        private const val WORKER_PROCESS_SUFFIX = ":lumenjev"
        const val GALLERY_FOLDER = "EdgeJevification"

        /**
         * The photo tasks: the six edits of the Jeveration checkpoint (jeveration/config.py) and the three animated
         * effects of its dense heads ([JevTasks]), and the ones that need no caption.
         */
        private val JEV_TASKS = JevTasks.ALL
        private val JEV_CAPTIONLESS_TASKS = JevTasks.CAPTIONLESS

        @Volatile private var instance: ImageEngine? = null

        fun get(context: Context): ImageEngine =
            instance ?: synchronized(this) {
                instance ?: ImageEngine(context.applicationContext).also { instance = it }
            }
    }

    private data class FailureRecord(
        val code: String,
        val message: String,
        val timestampMs: Long,
        val exitReason: String?,
        val exitStatus: Int?,
        val exitRssMb: Long?,
        val exitPssMb: Long?,
        val exitDescription: String?,
        val nativeLog: String?,
    )

    /** One request for the worker: text to image, or one of the photo edits. */
    private data class Job(
        val pack: ImagePack,
        val prompt: String,
        val seed: Long,
        val threads: Int,
        val outputPrefix: String,
        /** 512 × 512 PNG of an edit. */
        val initImagePath: String? = null,
        /** anime, ghibli, watercolor, colorize, hed, depth or an animated effect (gif3d, giffocus, giflight); null = text to image. */
        val jevTask: String? = null,
        /** Refinement passes after the first (0 = the paper's single pass). */
        val refine: Int = 0,
        /** JSON the worker writes next to the image before reporting. */
        val sidecar: String? = null,
    )

    private val appContext = context.applicationContext
    val store = ModelStore(appContext)
    private val client = JevWorkerClient(appContext)

    /**
     * Debug builds without liblumenjev.so (the x86_64 emulator) run the worker's fake engine, so the card counts as
     * installed there and the run screen can be exercised end to end. Release builds never simulate.
     */
    private val jevSimulated: Boolean by lazy {
        // nativeLibraryDir is no use: with useLegacyPackaging=false the libraries stay inside the APK.
        io.github.felipedpmedeiros.edgejevification.BuildConfig.DEBUG && !LumenJevNative.ensureLoaded()
    }

    private fun simulatedArtifact(artifact: ModelArtifact): Boolean =
        jevSimulated && ModelCatalog.jeverationEdit.artifacts.any { it.cacheKey == artifact.cacheKey }

    private fun installed(pack: ImagePack): Boolean = store.isInstalled(pack) || jevSimulated

    private val prefs = appContext.getSharedPreferences("jeveration_engine", Context.MODE_PRIVATE)
    private val generating = AtomicBoolean(false)
    private val sourceLoader = SourceLoader(appContext)

    @Volatile private var generationPhase = "idle"
    @Volatile private var generationStartedAt = 0L
    @Volatile private var generationModelId: String? = null

    /** Last thermal headroom read and when: the API answers once per second. */
    @Volatile private var lastHeadroom: Double? = null
    @Volatile private var lastHeadroomAt = 0L

    /**
     * Receives every event of a run as it happens (see [RunEvents]), on a binder thread or on the thread that started
     * the job. The bridge forwards them to Dart; null while nothing listens.
     */
    @Volatile var runListener: ((Map<String, Any?>) -> Unit)? = null
    @Volatile private var lastFailure: FailureRecord? = loadFailure()

    // ------------------------------------------------------------------------------------------
    // Status
    // ------------------------------------------------------------------------------------------

    fun status(modelId: String?): Map<String, Any?> {
        val pack = ModelCatalog.require(modelId ?: ModelCatalog.FAST_ID)
        val installed = installed(pack)
        val downloadingThis = DownloadState.active && DownloadState.packId == pack.id
        val downloaded = when {
            installed -> pack.totalBytes
            downloadingThis -> maxOf(DownloadState.downloadedBytes, store.presentBytes(pack))
            else -> store.presentBytes(pack)
        }
        val memory = memorySnapshot()
        val failure = lastFailure
        val workerStatus = if (generating.get()) client.status() else null
        return linkedMapOf(
            "modelId" to pack.id,
            "modelName" to pack.name,
            "shortName" to pack.shortName,
            "description" to pack.description,
            "tier" to pack.tier,
            "custom" to false,
            "family" to pack.family.name.lowercase(),
            "license" to pack.license,
            "sizes" to pack.sizes,
            "defaultResolution" to pack.defaultResolution,
            "supportsEditing" to pack.supportsEditing,
            "simulated" to jevSimulated,
            "runtime" to RUNTIME,
            "installed" to installed,
            "installing" to downloadingThis,
            "phase" to when {
                installed -> "ready"
                downloadingThis -> DownloadState.phase
                DownloadState.packId == pack.id && DownloadState.phase == "failed" -> "failed"
                else -> "idle"
            },
            "downloadedBytes" to downloaded,
            "totalBytes" to pack.totalBytes,
            "progress" to (downloaded.toDouble() / pack.totalBytes).coerceIn(0.0, 1.0),
            "bytesPerSecond" to if (downloadingThis) DownloadState.bytesPerSecond else 0L,
            "error" to if (DownloadState.packId == pack.id) DownloadState.error else null,
            "generationActive" to generating.get(),
            "generationModelId" to generationModelId,
            "generationPhase" to generationPhase,
            // RAM and CPU of the worker process (:lumenjev), measured there; zero while nothing runs.
            "workerPssMb" to (workerStatus?.getLong("pssMb") ?: 0L),
            "workerPeakPssMb" to (workerStatus?.getLong("peakPssMb") ?: 0L),
            "workerCpuCores" to (workerStatus?.getDouble("cpuCoresBusy") ?: 0.0),
            "workerCpuPeakCores" to (workerStatus?.getDouble("cpuPeakCoresBusy") ?: 0.0),
            "cpuCoresTotal" to (workerStatus?.getInt("cpuCoresTotal") ?: Runtime.getRuntime().availableProcessors()),
            "appliedPlan" to workerStatus?.getString("appliedPlan"),
            "thermalHeadroom" to thermalHeadroom(),
            "generationElapsedMs" to if (generationStartedAt == 0L) 0L else SystemClock.elapsedRealtime() - generationStartedAt,
            "freeStorageBytes" to StatFs(appContext.filesDir.absolutePath).availableBytes,
            "memoryTotalMb" to memory.first,
            "memoryAvailableMb" to memory.second,
            "lastFailureCode" to failure?.code,
            "lastFailureMessage" to failure?.message,
            "lastFailureTimestampMs" to failure?.timestampMs,
            "lastFailureExitReason" to failure?.exitReason,
            "lastFailureExitStatus" to failure?.exitStatus,
            "lastFailureRssMb" to failure?.exitRssMb,
            "artifacts" to pack.artifacts.map { artifact ->
                linkedMapOf(
                    "kind" to artifact.kind.name,
                    "repo" to artifact.repoId,
                    "file" to artifact.cacheFilename,
                    "revision" to artifact.revision,
                    "bytes" to artifact.bytes,
                    "sha256" to artifact.sha256,
                    "ready" to (store.isValidated(artifact) || simulatedArtifact(artifact)),
                    "partialBytes" to store.partFileFor(artifact).takeIf { it.isFile }?.length(),
                )
            },
        )
    }

    fun catalog(): List<Map<String, Any?>> = ModelCatalog.packs.map { status(it.id) }

    /** The card with its options and the state of each combination and file. */
    fun catalogV2(): Map<String, Any?> = io.github.felipedpmedeiros.edgejevification.engine.catalog.CatalogV2.payload(
        object : io.github.felipedpmedeiros.edgejevification.engine.catalog.InstallState {
            override fun isValidated(artifact: ModelArtifact): Boolean = store.isValidated(artifact) || simulatedArtifact(artifact)
            override fun partialBytes(artifact: ModelArtifact): Long =
                store.partFileFor(artifact).takeIf { it.isFile }?.length() ?: 0L
            override val downloadingPackId: String? = DownloadState.packId?.takeIf { DownloadState.active }
            override val downloadPhase: String? = DownloadState.phase
            override val downloadError: String? = DownloadState.error
            override val downloadedBytes: Long = DownloadState.downloadedBytes
            override val bytesPerSecond: Long = DownloadState.bytesPerSecond
            override val freeStorageBytes: Long = StatFs(appContext.filesDir.absolutePath).availableBytes
        },
    )

    // ------------------------------------------------------------------------------------------
    // Install / delete
    // ------------------------------------------------------------------------------------------

    fun install(modelId: String?): Map<String, Any?> {
        val pack = ModelCatalog.require(modelId ?: ModelCatalog.FAST_ID)
        if (store.isInstalled(pack)) return status(pack.id)
        if (DownloadState.active) {
            if (DownloadState.packId == pack.id) return status(pack.id)
            throw AiHostException(
                "INSTALL_BUSY",
                "Termine o download de ${ModelCatalog.find(DownloadState.packId)?.shortName ?: "outro pacote"} antes de iniciar este.",
            )
        }
        val missing = (pack.totalBytes - store.presentBytes(pack)).coerceAtLeast(0L)
        val free = StatFs(appContext.filesDir.absolutePath).availableBytes
        val margin = 512L * 1024L * 1024L
        if (free < missing + margin) {
            throw AiHostException(
                "INSUFFICIENT_STORAGE",
                "Espaço insuficiente: faltam ${String.format(Locale.getDefault(), "%.2f", (missing + margin - free) / 1e9)} GB livres, incluindo margem.",
            )
        }
        try {
            ModelDownloadService.start(appContext, pack.id)
        } catch (error: Exception) {
            // Android 12+ refuses foreground-service starts from the background; surface it instead of crashing.
            throw AiHostException(
                "BACKGROUND_RESTRICTED",
                "Abra o app na tela para iniciar o download (${error.javaClass.simpleName}).",
                error,
            )
        }
        DownloadState.reset(pack.id, pack.totalBytes)
        DownloadState.phase = "downloading"
        return status(pack.id)
    }

    fun cancelInstall(): Map<String, Any?> {
        ModelDownloadService.cancel(appContext)
        return mapOf("cancelRequested" to DownloadState.active)
    }

    fun delete(modelId: String?): Map<String, Any?> {
        val pack = ModelCatalog.require(modelId)
        if (generating.get()) throw AiHostException("GENERATION_BUSY", "Aguarde a geração terminar antes de remover modelos.")
        if (DownloadState.active && DownloadState.packId == pack.id) throw AiHostException("INSTALL_BUSY", "Cancele o download antes de remover.")
        client.releaseContext()
        val freed = store.delete(pack)
        return mapOf("freedBytes" to freed) + status(pack.id)
    }

    /** Removes the card's files, or only some of them (the edit add-on). */
    fun deleteCardFiles(cardId: String?, files: List<String>?): Map<String, Any?> {
        val catalog = io.github.felipedpmedeiros.edgejevification.engine.catalog.ImageCards
        val card = catalog.card(cardId) ?: throw AiHostException("UNKNOWN_MODEL", "Modelo desconhecido: $cardId")
        if (generating.get()) throw AiHostException("GENERATION_BUSY", "Aguarde a geração terminar antes de remover modelos.")
        val variants = catalog.variantsOf(card.id)
        if (DownloadState.active && variants.any { it.pack.id == DownloadState.packId }) {
            throw AiHostException("INSTALL_BUSY", "Cancele o download antes de remover.")
        }
        val own = (variants.flatMap { it.pack.artifacts } + card.addOns.flatMap { it.artifacts })
            .distinctBy { it.cacheKey }
            .filter { files == null || it.cacheFilename in files }
        client.releaseContext()
        val freed = store.deleteArtifacts(own)
        return mapOf("freedBytes" to freed)
    }

    fun deleteOrphans(): Map<String, Any?> {
        var freed = 0L
        for (file in store.orphanFiles()) {
            freed += file.length()
            file.delete()
            File(file.parentFile, "${file.name}.validated").delete()
        }
        return mapOf("freedBytes" to freed)
    }

    // ------------------------------------------------------------------------------------------
    // Text to image and photo edits
    // ------------------------------------------------------------------------------------------

    fun generate(arguments: Map<*, *>): Map<String, Any?> {
        val pack = ModelCatalog.require(arguments["modelId"] as? String ?: ModelCatalog.FAST_ID)
        val prompt = (arguments["prompt"] as? String).orEmpty().trim()
        val hasPhoto = (arguments["sources"] as? List<*>)?.isNotEmpty() == true || arguments["source"] != null
        // Photo edits: six fixed tasks; the styles and colorize need no text, the drawing and the depth map take the
        // caption of the wanted image (in English, like the rest of the model). The animated effects take no text and
        // write a looping GIF instead of a PNG.
        val jevTask = if (hasPhoto) jevTaskFrom(arguments, prompt) else null
        if (prompt.isEmpty() && jevTask !in JEV_CAPTIONLESS_TASKS) throw AiHostException("EMPTY_PROMPT", "Descreva a imagem antes de gerar.")
        val animated = JevTasks.isAnimated(jevTask)
        val format = JevTasks.extension(jevTask)
        val photo = preparePhotoInput(pack, arguments)
        // What the gallery shows when an edit has no text (an animation never has): the task's name.
        val shownPrompt = if ((prompt.isEmpty() || animated) && jevTask != null) jevTaskLabel(jevTask) else prompt
        val requestedSeed = (arguments["seed"] as? Number)?.toLong() ?: -1L
        val seed = if (requestedSeed < 0) Random.nextLong(0, Int.MAX_VALUE.toLong()) else requestedSeed
        // The mode's passes: 1 is the paper's single pass, 2 is "Refinado" (one more pass over the codes the head was
        // least sure of). The screen sends them as the recipe's `steps`. Refinement decides the image codes again, and
        // an animation has none.
        val refine = if (animated) 0 else io.github.felipedpmedeiros.edgejevification.engine.catalog.ImageCards.refinePassesFor(
            pack.id,
            steps = (arguments["steps"] as? Number)?.toInt(),
            refine = (arguments["refine"] as? Number)?.toInt(),
        )
        val job = Job(
            pack = pack,
            prompt = if (animated) "" else prompt,
            seed = seed,
            threads = (arguments["threads"] as? Number)?.toInt() ?: 0,
            outputPrefix = if (jevTask == null) "jeveration" else "jeveration-$jevTask",
            initImagePath = photo?.absolutePath,
            jevTask = jevTask,
            refine = refine,
            // The worker writes this before reporting: if this process dies with the app in the background, the image
            // still shows in the gallery on the next start.
            sidecar = JSONObject().apply {
                put("kind", if (jevTask == null) "generated" else "edited")
                put("prompt", shownPrompt)
                put("seed", seed)
                put("modelId", pack.id)
                put("modelName", pack.name)
                put("backend", "CPU")
                put("steps", 1 + refine)
                jevTask?.let { put("photoMode", "edit"); put("jevTask", it) }
                if (animated) put("format", format)
            }.toString(),
        )
        val started = SystemClock.elapsedRealtime()
        val result = try { runJob(job) } finally { photo?.delete() }
        val elapsed = SystemClock.elapsedRealtime() - started
        val path = result.getString("path") ?: throw AiHostException("EMPTY_OUTPUT", "O motor terminou sem devolver uma imagem.")
        writeSidecar(
            File(path),
            mapOf(
                "kind" to if (jevTask == null) "generated" else "edited",
                "prompt" to shownPrompt,
                "seed" to job.seed,
                "modelId" to pack.id,
                "modelName" to pack.name,
                "width" to result.getInt("width"),
                "height" to result.getInt("height"),
                "elapsedMs" to elapsed,
                "backend" to "CPU",
                "steps" to 1 + refine,
                "timings" to stageTimings(result),
                "photoMode" to if (jevTask != null) "edit" else null,
                "jevTask" to jevTask,
                "format" to format,
            ),
        )
        prefs.edit()
            .putLong("lastSuccessMs", System.currentTimeMillis())
            .putLong("lastElapsedMs", elapsed)
            .putLong("lastPeakPssMb", result.getLong("peakPssMb"))
            .apply()
        return linkedMapOf(
            "path" to path,
            "width" to result.getInt("width"),
            "height" to result.getInt("height"),
            "elapsedMs" to elapsed.toInt(),
            "loadMs" to result.getLong("loadMs"),
            "generateMs" to result.getLong("generateMs"),
            "backend" to "CPU",
            "peakMemoryMb" to result.getLong("peakPssMb"),
            "model" to pack.name,
            "modelId" to pack.id,
            "seed" to job.seed,
            "steps" to 1 + refine,
            "prompt" to shownPrompt,
            "contextReused" to result.getBoolean("contextReused"),
            "conditioningMs" to result.getLong("conditioningMs", -1L),
            "samplingMs" to result.getLong("samplingMs", -1L),
            "decodeMs" to result.getLong("decodeMs", -1L),
            "saveMs" to 0L,
            "cpuPlan" to result.getString("cpuPlan"),
            "threads" to result.getInt("threads"),
            "cpuset" to result.getString("cpuset"),
            "engine" to "lumenjev",
            "jevTask" to jevTask,
            "format" to format,
        )
    }

    /** The photo task the screen asked for; the drawing and the depth map need the caption. */
    private fun jevTaskFrom(arguments: Map<*, *>, prompt: String): String {
        val task = (arguments["jevTask"] as? String)?.trim()?.lowercase().orEmpty().ifEmpty { "anime" }
        if (task !in JEV_TASKS) throw AiHostException("EDIT_UNSUPPORTED", "Tarefa de edição desconhecida: $task.")
        if (task !in JEV_CAPTIONLESS_TASKS && prompt.isEmpty()) {
            val what = if (task == "hed") "o desenho" else "o mapa de profundidade"
            throw AiHostException("EMPTY_PROMPT", "Descreva, em inglês, a imagem que $what deve virar.")
        }
        return task
    }

    private fun jevTaskLabel(task: String): String = JevTasks.label(task)

    /** The photo of an edit, cropped to the square the model reads (512 × 512, shorter side to 512, centre crop). */
    private fun preparePhotoInput(pack: ImagePack, arguments: Map<*, *>): File? {
        val sources = (arguments["sources"] as? List<*>)?.filterIsInstance<Map<*, *>>().orEmpty()
            .ifEmpty { listOfNotNull(arguments["source"] as? Map<*, *>) }
        if (sources.isEmpty()) return null
        if (!pack.supportsEditing) throw AiHostException("EDIT_UNSUPPORTED", "Baixe \"Editar fotos\" nos detalhes do modelo para usar uma foto.")
        val mode = (arguments["photoMode"] as? String) ?: "edit"
        if (mode != "edit") {
            throw AiHostException("EDIT_UNSUPPORTED", "O Jeveration só edita ou anima a foto (anime, Ghibli, aquarela, colorir, desenho, profundidade ou GIF).")
        }
        val bitmap = sourceLoader.decodeOriented(sourceLoader.parseSourceMap(sources.first()))
        try {
            val square = coverCrop(bitmap, 512, 512)
            try {
                val file = File(appContext.cacheDir, "jev-input-${System.currentTimeMillis()}.png")
                file.outputStream().use { square.compress(Bitmap.CompressFormat.PNG, 100, it) }
                return file
            } finally {
                if (square !== bitmap) square.recycle()
            }
        } finally {
            bitmap.recycle()
        }
    }

    /** Centre crop that covers the requested size. */
    private fun coverCrop(source: Bitmap, width: Int, height: Int): Bitmap {
        val scale = maxOf(width.toFloat() / source.width, height.toFloat() / source.height)
        val scaled = Bitmap.createScaledBitmap(source,
            kotlin.math.ceil(source.width * scale).toInt(), kotlin.math.ceil(source.height * scale).toInt(), true)
        val cropped = Bitmap.createBitmap(scaled, (scaled.width - width) / 2, (scaled.height - height) / 2, width, height)
        if (cropped !== scaled && scaled !== source) scaled.recycle()
        return cropped
    }

    /** Time per stage, as kept in the sidecar next to the PNG. */
    private fun stageTimings(result: Bundle): JSONObject = JSONObject().apply {
        put("contextReused", result.getBoolean("contextReused"))
        put("loadMs", result.getLong("loadMs"))
        put("conditioningMs", result.getLong("conditioningMs", -1L))
        put("samplingMs", result.getLong("samplingMs", -1L))
        put("decodeMs", result.getLong("decodeMs", -1L))
        put("cpuPlan", result.getString("cpuPlan"))
        put("threads", result.getInt("threads"))
    }

    /** Sends one run event to whoever listens; never lets a listener failure reach the job. */
    private fun emit(type: String, startedAt: Long, fields: Map<String, Any?> = emptyMap()) {
        val listener = runListener ?: return
        val event = LinkedHashMap<String, Any?>(fields.size + 2)
        event[RunEvents.TYPE] = type
        event["t"] = (SystemClock.elapsedRealtime() - startedAt).coerceAtLeast(0L)
        event.putAll(fields)
        runCatching { listener(event) }
    }

    private fun runJob(job: Job): Bundle {
        val pack = job.pack
        if (DownloadState.active && DownloadState.packId == pack.id) throw AiHostException("MODEL_INSTALLING", "Aguarde o download deste modelo terminar antes de gerar.")
        if (!installed(pack)) throw AiHostException("MODEL_NOT_INSTALLED", "Baixe ${pack.name} antes de gerar.")
        if (!generating.compareAndSet(false, true)) throw AiHostException("GENERATION_BUSY", "Já existe uma imagem sendo gerada.")
        val stack = ProcessingStack.load(appContext)
        val request = Bundle().apply {
            // Simulated in debug without the library: the files may not exist, the fake does not read them.
            putString(LumenJevWorkerService.KEY_BACKBONE_PATH, store.fileFor(pack.artifact(ArtifactKind.TEXT_ENCODER)!!).absolutePath)
            putString(LumenJevWorkerService.KEY_LORA_PATH, store.fileFor(pack.artifact(ArtifactKind.LORA)!!).absolutePath)
            putString(LumenJevWorkerService.KEY_HEADS_PATH, store.fileFor(pack.artifact(ArtifactKind.CHECKPOINT)!!).absolutePath)
            putBoolean(LumenJevWorkerService.KEY_SIMULATE, jevSimulated)
            // Edits: the task, the vision tower, the decoder's source branch and the dense heads (edit pack only); the
            // photo goes in KEY_INIT_IMAGE_PATH. The worker hands the dense heads only to the tasks that read them.
            job.jevTask?.let { putString(LumenJevWorkerService.KEY_TASK, it) }
            pack.artifact(ArtifactKind.TEXT_ENCODER_VISION)?.let { putString(LumenJevWorkerService.KEY_VISION_PATH, store.fileFor(it).absolutePath) }
            pack.artifact(ArtifactKind.DECODER_SOURCE)?.let { putString(LumenJevWorkerService.KEY_SOURCE_GGUF_PATH, store.fileFor(it).absolutePath) }
            pack.artifact(ArtifactKind.DENSE_HEADS)?.let { putString(LumenJevWorkerService.KEY_DENSE_GGUF_PATH, store.fileFor(it).absolutePath) }
            putInt(LumenJevWorkerService.KEY_REFINE, job.refine)
            putString(WorkerProtocol.KEY_PROMPT, job.prompt)
            putLong(WorkerProtocol.KEY_SEED, job.seed)
            putInt(WorkerProtocol.KEY_THREADS, job.threads)
            // The processing-stack choice travels with the request: the worker is another process.
            putLong(WorkerProtocol.KEY_CPU_MASK, ProcessingStack.effectiveMask(stack))
            putBoolean(WorkerProtocol.KEY_CPU_MASK_STRICT, stack.preset == StackPreset.MANUAL)
            putInt(WorkerProtocol.KEY_THREAD_PRIORITY, ProcessingStack.threadPriority(stack))
            putString(WorkerProtocol.KEY_OUTPUT_DIR, store.outputDir.absolutePath)
            putString(WorkerProtocol.KEY_OUTPUT_PREFIX, job.outputPrefix)
            job.initImagePath?.let { putString(WorkerProtocol.KEY_INIT_IMAGE_PATH, it) }
            job.sidecar?.let { putString(WorkerProtocol.KEY_SIDECAR, it) }
        }

        val started = SystemClock.elapsedRealtime()
        val startedEpoch = System.currentTimeMillis()
        generationPhase = "starting"
        generationStartedAt = started
        generationModelId = pack.id
        var succeeded = false
        var failureCode: String? = null
        emit(
            RunEvents.START,
            started,
            mapOf(
                "kind" to if (job.initImagePath == null) "generate" else "reference",
                "modelId" to pack.id,
                "modelName" to pack.shortName,
                "family" to pack.family.name.lowercase(),
                "width" to 512,
                "height" to 512,
                "seed" to job.seed,
                "simulated" to jevSimulated,
                // The photo task (null = text to image): the run screen knows from the start that an animated effect
                // ends in a GIF.
                "task" to job.jevTask,
                // How many times the backbone and the head will run: the run screen reserves a mark for each choice.
                "passes" to 1 + job.refine,
            ),
        )
        try {
            client.requestForeground()
            val result = try {
                client.generate(
                    request,
                    onPhase = { phase ->
                        generationPhase = phase
                        emit(RunEvents.PHASE, started, mapOf("phase" to phase))
                    },
                    onEvent = { event ->
                        if (runListener != null) {
                            val fields = RunEvents.toMap(event)
                            val type = fields.remove(RunEvents.TYPE) as? String
                            if (type == RunEvents.TELEMETRY) {
                                // What only this process can read: free system memory and thermal headroom.
                                fields["memoryAvailableMb"] = memorySnapshot().second
                                fields["thermalHeadroom"] = thermalHeadroom()
                            }
                            if (type != null) emit(type, started, fields)
                        }
                    },
                )
            } catch (error: WorkerFailedException) {
                val code = error.code
                if (code != WorkerProtocol.CODE_CANCELLED) {
                    recordFailure(FailureRecord(code, error.message ?: "Falha no worker.", System.currentTimeMillis(), null, null, null, null, null, error.nativeLog.takeLast(12_000)))
                }
                failureCode = code
                throw AiHostException(code, friendlyWorkerMessage(code, error.message ?: "Falha no worker."), error)
            } catch (error: WorkerDiedException) {
                val record = recordWorkerDeath("WORKER_DIED", error.message ?: "O processo de IA morreu.", startedEpoch)
                failureCode = "WORKER_DIED"
                throw AiHostException("WORKER_DIED", deathMessage(record), error)
            }
            clearFailure()
            succeeded = true
            return result
        } finally {
            emit(RunEvents.END, started, mapOf("ok" to succeeded, "code" to failureCode))
            generating.set(false)
            generationPhase = "idle"
            generationStartedAt = 0L
            generationModelId = null
        }
    }

    fun cancel(): Map<String, Any?> {
        client.cancel()
        return mapOf("cancelRequested" to generating.get())
    }

    // ------------------------------------------------------------------------------------------
    // Gallery, export and share
    // ------------------------------------------------------------------------------------------

    fun gallery(): List<Map<String, Any?>> {
        // PNG images and edits, GIF animations.
        val files = store.outputDir.listFiles { file -> file.isFile && JevTasks.isGalleryFile(file.name) } ?: return emptyList()
        return files.sortedByDescending { it.lastModified() }.map { file ->
            val sidecar = readSidecar(file)
            linkedMapOf(
                "path" to file.absolutePath,
                "createdAtMs" to file.lastModified(),
                "kind" to (sidecar?.optString("kind")?.takeIf { it.isNotBlank() } ?: "generated"),
                "prompt" to sidecar?.optString("prompt")?.takeIf { it.isNotBlank() },
                "seed" to sidecar?.optLong("seed", -1L)?.takeIf { it >= 0 },
                "modelId" to sidecar?.optString("modelId")?.takeIf { it.isNotBlank() },
                "modelName" to sidecar?.optString("modelName")?.takeIf { it.isNotBlank() },
                "width" to sidecar?.optInt("width", 0)?.takeIf { it > 0 },
                "height" to sidecar?.optInt("height", 0)?.takeIf { it > 0 },
                "elapsedMs" to sidecar?.optLong("elapsedMs", 0L)?.takeIf { it > 0 },
                "backend" to sidecar?.optString("backend")?.takeIf { it.isNotBlank() },
                "steps" to sidecar?.optInt("steps", 0)?.takeIf { it > 0 },
                "photoMode" to sidecar?.optString("photoMode")?.takeIf { it.isNotBlank() && it != "null" },
                "jevTask" to sidecar?.optString("jevTask")?.takeIf { it.isNotBlank() && it != "null" },
                // What the file is, from its name: the sidecar may be missing.
                "format" to if (JevTasks.isGif(file.name)) "gif" else "png",
                "timings" to sidecar?.optJSONObject("timings")?.let { timings ->
                    timings.keys().asSequence().associateWith { key ->
                        when (val value = timings.opt(key)) {
                            is org.json.JSONArray -> (0 until value.length()).map { value.optLong(it) }
                            JSONObject.NULL -> null
                            else -> value
                        }
                    }
                },
            )
        }
    }

    fun deleteGalleryItem(path: String?): Map<String, Any?> {
        val file = File(path ?: throw AiHostException("INVALID_PATH", "Caminho inválido."))
        if (file.canonicalFile.parentFile != store.outputDir.canonicalFile) {
            throw AiHostException("INVALID_PATH", "Só é possível excluir imagens da galeria do app.")
        }
        val deleted = file.delete()
        File(file.parentFile, "${file.nameWithoutExtension}.json").delete()
        return mapOf("deleted" to deleted)
    }

    /** Copies a PNG or a GIF into MediaStore (Pictures/EdgeJevification) and returns its content URI. */
    fun exportToGallery(path: String?): Map<String, Any?> {
        val file = File(path ?: throw AiHostException("INVALID_PATH", "Caminho inválido."))
        if (!file.isFile) throw AiHostException("INVALID_PATH", "Arquivo não encontrado.")
        val uri = insertIntoMediaStore(file)
        return mapOf("uri" to uri.toString())
    }

    fun shareIntent(path: String?, text: String?): Intent {
        val file = File(path ?: throw AiHostException("INVALID_PATH", "Caminho inválido."))
        if (!file.isFile) throw AiHostException("INVALID_PATH", "Arquivo não encontrado.")
        val uri = insertIntoMediaStore(file)
        return Intent(Intent.ACTION_SEND).apply {
            type = JevTasks.mimeType(file.name)
            putExtra(Intent.EXTRA_STREAM, uri)
            text?.takeIf { it.isNotBlank() }?.let { putExtra(Intent.EXTRA_TEXT, it) }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    private fun insertIntoMediaStore(file: File): Uri {
        val resolver = appContext.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, JevTasks.exportName(GALLERY_FOLDER, file.name))
            put(MediaStore.Images.Media.MIME_TYPE, JevTasks.mimeType(file.name))
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$GALLERY_FOLDER")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw AiHostException("EXPORT_FAILED", "O sistema recusou a criação da imagem na galeria.")
        try {
            resolver.openOutputStream(uri)?.use { output -> file.inputStream().use { it.copyTo(output) } }
                ?: throw AiHostException("EXPORT_FAILED", "Não foi possível escrever na galeria.")
            resolver.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
        } catch (error: Throwable) {
            resolver.delete(uri, null, null)
            throw error
        }
        return uri
    }

    private fun writeSidecar(file: File, values: Map<String, Any?>) {
        runCatching {
            val json = JSONObject()
            for ((key, value) in values) json.put(key, value ?: JSONObject.NULL)
            File(file.parentFile, "${file.nameWithoutExtension}.json").writeText(json.toString())
        }.onFailure { Log.w(TAG, "sidecar write failed: ${it.message}") }
    }

    private fun readSidecar(file: File): JSONObject? {
        val sidecar = File(file.parentFile, "${file.nameWithoutExtension}.json")
        if (!sidecar.isFile) return null
        return runCatching { JSONObject(sidecar.readText()) }.getOrNull()
    }

    // ------------------------------------------------------------------------------------------
    // Diagnostics
    // ------------------------------------------------------------------------------------------

    fun diagnostics(): Map<String, Any?> {
        val failure = lastFailure
        val memory = memorySnapshot()
        return linkedMapOf(
            "runtime" to RUNTIME,
            "device" to "${Build.MANUFACTURER} ${Build.MODEL} · ${Build.HARDWARE} · Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "soc" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else Build.BOARD,
            "memoryTotalMb" to memory.first,
            "memoryAvailableMb" to memory.second,
            "lastFailureCode" to failure?.code,
            "lastFailureMessage" to failure?.message,
            "lastFailureTimestampMs" to failure?.timestampMs,
            "lastFailureExitReason" to failure?.exitReason,
            "lastFailureExitStatus" to failure?.exitStatus,
            "lastFailureRssMb" to failure?.exitRssMb,
            "lastFailurePssMb" to failure?.exitPssMb,
            "lastFailureExitDescription" to failure?.exitDescription,
            "nativeLogTail" to failure?.nativeLog,
            "lastSuccessMs" to prefs.getLong("lastSuccessMs", 0L).takeIf { it > 0 },
            "lastElapsedMs" to prefs.getLong("lastElapsedMs", 0L).takeIf { it > 0 },
            "lastPeakPssMb" to prefs.getLong("lastPeakPssMb", 0L).takeIf { it > 0 },
        )
    }

    fun clearDiagnostics(): Map<String, Any?> {
        clearFailure()
        return mapOf("cleared" to true)
    }

    // ------------------------------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------------------------------

    /**
     * How far the system is from throttling: 0 comfortable, 1 at the limit. Null when the device does not implement
     * the forecast. The API answers NaN when asked more than once per second, so the value is cached for a second.
     */
    private fun thermalHeadroom(): Double? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val now = SystemClock.elapsedRealtime()
        if (now - lastHeadroomAt < 1_000L) return lastHeadroom
        val power = appContext.getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager ?: return null
        lastHeadroomAt = now
        lastHeadroom = runCatching { power.getThermalHeadroom(60) }
            .getOrNull()
            ?.takeIf { !it.isNaN() && it.isFinite() }
            ?.toDouble()
            ?: lastHeadroom
        return lastHeadroom
    }

    private fun memorySnapshot(): Pair<Long, Long> {
        val manager = appContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val info = ActivityManager.MemoryInfo()
        manager.getMemoryInfo(info)
        val mib = 1024L * 1024L
        return (info.totalMem / mib) to (info.availMem / mib)
    }

    // A missing photo-edit file reads the same whatever the code: download the add-on again.
    private fun friendlyWorkerMessage(code: String, message: String): String = JevTasks.missingFileMessage(message) ?: when (code) {
        WorkerProtocol.CODE_LOAD_FAILED -> "Não foi possível carregar o modelo: $message"
        WorkerProtocol.CODE_GENERATION_FAILED -> "O motor falhou durante a geração: $message"
        WorkerProtocol.CODE_CANCELLED -> "Geração cancelada."
        WorkerProtocol.CODE_BUSY -> "O processo de IA ainda está ocupado com a geração anterior."
        LumenJevWorkerService.CODE_ENGINE_MISSING -> "Este build do app não traz o motor do Jeveration. $message"
        else -> message
    }

    private fun deathMessage(record: FailureRecord): String {
        val reason = record.exitReason
        val rss = record.exitRssMb?.takeIf { it > 0 }?.let { " (RSS ${it} MB)" }.orEmpty()
        return when {
            reason == "LOW_MEMORY" || (reason == "SIGNALED" && record.exitStatus == 9) ->
                "O Android encerrou o processo de IA por falta de memória$rss. Feche outros apps e tente de novo."
            reason == "NATIVE_CRASH" -> "O motor nativo travou (sinal ${record.exitStatus})$rss."
            reason != null -> "O processo de IA terminou: $reason (status ${record.exitStatus})$rss."
            else -> record.message
        }
    }

    private fun recordWorkerDeath(code: String, message: String, sinceEpochMs: Long): FailureRecord {
        val exit = findWorkerExit(sinceEpochMs)
        val record = FailureRecord(
            code = code,
            message = message,
            timestampMs = System.currentTimeMillis(),
            exitReason = exit?.let { exitReasonName(it.reason) },
            exitStatus = exit?.status,
            exitRssMb = exit?.rss?.div(1024L),
            exitPssMb = exit?.pss?.div(1024L),
            exitDescription = exit?.description,
            nativeLog = null,
        )
        recordFailure(record)
        return record
    }

    /** ApplicationExitInfo can lag binder death by a few hundred milliseconds; poll briefly. */
    private fun findWorkerExit(sinceEpochMs: Long): ApplicationExitInfo? {
        val manager = appContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val processName = appContext.packageName + WORKER_PROCESS_SUFFIX
        repeat(10) { attempt ->
            val exit = runCatching {
                manager.getHistoricalProcessExitReasons(appContext.packageName, 0, 32)
                    .asSequence()
                    .filter { it.processName == processName }
                    .filter { it.timestamp >= sinceEpochMs - 5_000L }
                    .maxByOrNull(ApplicationExitInfo::getTimestamp)
            }.getOrNull()
            if (exit != null) return exit
            if (attempt < 9) Thread.sleep(200L)
        }
        return null
    }

    private fun exitReasonName(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_EXIT_SELF -> "EXIT_SELF"
        ApplicationExitInfo.REASON_SIGNALED -> "SIGNALED"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
        ApplicationExitInfo.REASON_CRASH -> "JAVA_CRASH"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "NATIVE_CRASH"
        ApplicationExitInfo.REASON_ANR -> "ANR"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "USER_REQUESTED"
        ApplicationExitInfo.REASON_USER_STOPPED -> "USER_STOPPED"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
        ApplicationExitInfo.REASON_OTHER -> "OTHER"
        else -> "UNKNOWN_$reason"
    }

    private fun recordFailure(record: FailureRecord) {
        lastFailure = record
        Log.w(TAG, "failure recorded: ${record.code} ${record.message} exit=${record.exitReason}/${record.exitStatus}")
        prefs.edit()
            .putString("failure.code", record.code)
            .putString("failure.message", record.message)
            .putLong("failure.timestampMs", record.timestampMs)
            .putString("failure.exitReason", record.exitReason)
            .putInt("failure.exitStatus", record.exitStatus ?: -1)
            .putLong("failure.exitRssMb", record.exitRssMb ?: -1L)
            .putLong("failure.exitPssMb", record.exitPssMb ?: -1L)
            .putString("failure.exitDescription", record.exitDescription)
            .putString("failure.nativeLog", record.nativeLog)
            .apply()
    }

    private fun loadFailure(): FailureRecord? {
        if (!prefs.contains("failure.code")) return null
        return FailureRecord(
            code = prefs.getString("failure.code", null) ?: return null,
            message = prefs.getString("failure.message", null).orEmpty(),
            timestampMs = prefs.getLong("failure.timestampMs", 0L),
            exitReason = prefs.getString("failure.exitReason", null),
            exitStatus = prefs.getInt("failure.exitStatus", -1).takeIf { it >= 0 },
            exitRssMb = prefs.getLong("failure.exitRssMb", -1L).takeIf { it >= 0 },
            exitPssMb = prefs.getLong("failure.exitPssMb", -1L).takeIf { it >= 0 },
            exitDescription = prefs.getString("failure.exitDescription", null),
            nativeLog = prefs.getString("failure.nativeLog", null),
        )
    }

    private fun clearFailure() {
        lastFailure = null
        prefs.edit().apply {
            for (key in prefs.all.keys) if (key.startsWith("failure.")) remove(key)
        }.apply()
    }
}
