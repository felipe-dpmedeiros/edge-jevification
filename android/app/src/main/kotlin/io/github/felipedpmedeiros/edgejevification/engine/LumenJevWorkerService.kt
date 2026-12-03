package io.github.felipedpmedeiros.edgejevification.engine

import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.IBinder
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Worker of the Jeveration engine, in its own `:lumenjev` process: a native fault or an
 * out-of-memory kill (the pass peaks at ~4.2 GB) never takes the Flutter UI down. The app process
 * talks to it over [IJevWorker] / [IJevCallback], with the request keys of [WorkerProtocol] and
 * the Jeveration ones below.
 *
 * Without liblumenjev.so a debug build runs [FakeJevEngine], which tells the same story with
 * synthetic data; a release build fails with a clear message instead.
 */
class LumenJevWorkerService : Service() {
    companion object {
        private const val TAG = "LumenJevWorker"
        const val ACTION_FOREGROUND = "io.github.felipedpmedeiros.edgejevification.engine.action.JEV_FOREGROUND"
        private const val CHANNEL_ID = WorkerProtocol.CHANNEL_ID
        private const val NOTIFICATION_ID = 0x4C4A
        private const val DONE_NOTIFICATION_ID = 0x4C4B

        const val KEY_BACKBONE_PATH = "jevBackbonePath"     // Qwen3.5-4B-Q4_K_M.gguf
        const val KEY_LORA_PATH = "jevLoraPath"             // jev-lora.gguf
        const val KEY_HEADS_PATH = "jevHeadsPath"           // jev-heads.gguf
        /** Refinement passes after the first (0 = the paper's single pass): re-mask the least confident codes and decide again. */
        const val KEY_REFINE = "jevRefine"
        /** Debug builds without the library: run [FakeJevEngine] instead of failing. */
        const val KEY_SIMULATE = "jevSimulate"
        /** Edição: a tarefa (anime, ghibli, watercolor, colorize, hed, depth, ou um efeito animado: gif3d, giffocus,
         *  giflight) e a torre de visão (mmproj). A foto, já quadrada em 512 × 512, vem em
         *  [WorkerProtocol.KEY_INIT_IMAGE_PATH]; o prompt é a legenda (hed, depth). Os efeitos animados gravam um GIF. */
        const val KEY_TASK = "jevTask"
        const val KEY_VISION_PATH = "jevVisionPath"
        const val KEY_SOURCE_GGUF_PATH = "jevSourceGgufPath"  // jev-source.gguf
        /** As cabeças densas (profundidade e normais): só os efeitos animados e a profundidade as recebem ([JevTasks.DENSE]). */
        const val KEY_DENSE_GGUF_PATH = "jevDenseGgufPath"    // jev-dense.gguf

        const val CODE_ENGINE_MISSING = "JEV_ENGINE_MISSING"

        private const val WAKE_LOCK_TIMEOUT_MS = 30L * 60L * 1000L
        private const val WAKE_LOCK_TAG = "EdgeJevification:generation"
        private const val JIFFY_MS = 10L
    }

    /** A tarefa de edição do pedido em curso (null = texto para imagem): só muda o rótulo da notificação. */
    @Volatile private var editTask: String? = null

    private val executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "lumenjev-generate").apply { priority = Thread.MAX_PRIORITY - 1 }
    }
    private val scheduler = Executors.newSingleThreadScheduledExecutor { task ->
        Thread(task, "lumenjev-monitor").apply { isDaemon = true }
    }

    private val busy = AtomicBoolean(false)
    @Volatile private var contextHandle = 0L
    @Volatile private var contextKey: String? = null
    @Volatile private var cancelRequested = false
    @Volatile private var fake: FakeJevEngine? = null
    @Volatile private var phase = "idle"
    @Volatile private var startedAt = 0L
    @Volatile private var peakPssKb = 0L
    @Volatile private var lastPssKb = 0L
    @Volatile private var cpuCoresBusy = 0.0
    @Volatile private var cpuPeakCoresBusy = 0.0
    private var cpuLastJiffies = -1L
    private var cpuLastSampleMs = 0L
    @Volatile private var appliedPlan = ""
    @Volatile private var plannedCpuset = ""
    @Volatile private var requestedThreads = 0
    @Volatile private var requestedMask = 0L
    @Volatile private var requestedMaskStrict = false
    @Volatile private var appliedNice = 0
    @Volatile private var nativeEngine = false
    @Volatile private var foregroundActive = false
    @Volatile private var wakeLock: PowerManager.WakeLock? = null

    private val binder = object : IJevWorker.Stub() {
        override fun generate(request: Bundle?, callback: IJevCallback?) {
            if (request == null || callback == null) return
            if (!busy.compareAndSet(false, true)) {
                runCatching { callback.onFailed(WorkerProtocol.CODE_BUSY, "O worker já está gerando uma imagem.", "") }
                return
            }
            cancelRequested = false
            executor.execute { runGeneration(request, callback) }
        }

        override fun cancel() {
            cancelRequested = true
            fake?.cancel()
            val handle = contextHandle
            if (handle != 0L && nativeEngine) runCatching { LumenJevNative.nativeCancel(handle) }
        }

        override fun status(): Bundle = Bundle().apply {
            putBoolean("busy", busy.get())
            putString("phase", phase)
            putLong("elapsedMs", if (startedAt == 0L) 0L else SystemClock.elapsedRealtime() - startedAt)
            putLong("pssMb", lastPssKb / 1024L)
            putLong("peakPssMb", peakPssKb / 1024L)
            putDouble("cpuCoresBusy", cpuCoresBusy)
            putDouble("cpuPeakCoresBusy", cpuPeakCoresBusy)
            putInt("cpuCoresTotal", Runtime.getRuntime().availableProcessors())
            putString("appliedPlan", appliedPlan)
            putBoolean("contextLoaded", contextHandle != 0L)
            putString("contextKey", contextKey)
            putInt("pid", Process.myPid())
            putString("cpuset", allowedCpus())
        }

        override fun releaseContext() {
            executor.execute { destroyContext() }
        }
    }

    override fun onCreate() {
        super.onCreate()
        createChannel()
        Log.i(TAG, "jeveration worker started pid=${Process.myPid()}")
    }

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Imediatamente: o Android dá poucos segundos entre startForegroundService e startForeground.
        if (intent?.action == ACTION_FOREGROUND) promoteToForeground("Preparando o Jeveration…")
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseCpuWakeLock()
        executor.execute { destroyContext() }
        executor.shutdown()
        scheduler.shutdownNow()
        super.onDestroy()
    }

    // ------------------------------------------------------------------------------------------
    // Generation
    // ------------------------------------------------------------------------------------------

    private fun runGeneration(request: Bundle, callback: IJevCallback) {
        val started = SystemClock.elapsedRealtime()
        startedAt = started
        peakPssKb = 0L
        cpuPeakCoresBusy = 0.0
        cpuCoresBusy = 0.0
        cpuLastJiffies = -1L
        phase = "starting"
        var monitor: ScheduledFuture<*>? = null
        var contextReused = false
        acquireCpuWakeLock()
        try {
            val simulate = request.getBoolean(KEY_SIMULATE, false)
            val native = !simulate && LumenJevNative.ensureLoaded()
            nativeEngine = native
            if (!simulate && !native) {
                callback.onFailed(
                    CODE_ENGINE_MISSING,
                    "Este build não inclui o motor Jeveration (liblumenjev.so).",
                    "",
                )
                return
            }

            requestedThreads = request.getInt(WorkerProtocol.KEY_THREADS, 0)
            requestedMask = request.getLong(WorkerProtocol.KEY_CPU_MASK, 0L)
            requestedMaskStrict = request.getBoolean(WorkerProtocol.KEY_CPU_MASK_STRICT, false)
            plannedCpuset = allowedCpus()
            val cpuPlan = planCpu(requestedThreads, requestedMask, requestedMaskStrict)
            // Antes de criar o contexto: as threads que o llama.cpp e o ggml abrem herdam a
            // afinidade e o *nice* de quem as criou (só os núcleos rápidos; uma thread num núcleo
            // pequeno segura a barreira de cada operação).
            val pinned = if (native) runCatching { LumenJevNative.nativeSetAffinityAll(cpuPlan.mask) }.getOrDefault(0) else 0
            appliedNice = applyThreadPriority(request.getInt(WorkerProtocol.KEY_THREAD_PRIORITY, 0))
            appliedPlan = describeApplied(cpuPlan, if (native) cpuPlan.mask else 0L, appliedNice, plannedCpuset) +
                if (simulate) " · simulação (sem liblumenjev.so)" else ""
            Log.i(TAG, "generation start pid=${Process.myPid()} ${cpuPlan.description} threads=${cpuPlan.threads} pinned=$pinned nice=$appliedNice simulate=$simulate")
            if (foregroundActive) updateNotification("Carregando o Jeveration…", indeterminate = true)

            var ticks = 0
            monitor = scheduler.scheduleWithFixedDelay({
                val pss = if (ticks++ % 8 == 0) Debug.getPss() else readRssKb()
                lastPssKb = pss
                if (pss > peakPssKb) peakPssKb = pss
                sampleCpu()
                followCpuset()
                if (ticks % 3 == 0) {
                    runCatching {
                        callback.onEvent(
                            RunEvents.telemetry(
                                cpuCoresBusy,
                                cpuPeakCoresBusy,
                                Runtime.getRuntime().availableProcessors(),
                                lastPssKb / 1024L,
                                peakPssKb / 1024L,
                                appliedPlan,
                            ),
                        )
                    }
                }
            }, 100, 350, TimeUnit.MILLISECONDS)

            val loadStarted = SystemClock.elapsedRealtime()
            if (native) {
                val contextKv = linkedMapOf(
                    "backbone_path" to requireNotNull(request.getString(KEY_BACKBONE_PATH)) { "backbone_path" },
                    "lora_path" to requireNotNull(request.getString(KEY_LORA_PATH)) { "lora_path" },
                    "heads_path" to requireNotNull(request.getString(KEY_HEADS_PATH)) { "heads_path" },
                    "n_threads" to cpuPlan.threads.toString(),
                )
                val key = contextKv.entries.filter { it.key != "n_threads" }.joinToString("|") { "${it.key}=${it.value}" }
                if (contextHandle != 0L && contextKey == key) {
                    contextReused = true
                } else {
                    destroyContext()
                    phase = "loading"
                    runCatching { callback.onPhase("loading") }
                    val handle = LumenJevNative.nativeCreate(contextKv.keys.toTypedArray(), contextKv.values.toTypedArray())
                    if (handle == 0L) {
                        callback.onFailed(
                            WorkerProtocol.CODE_LOAD_FAILED,
                            LumenJevNative.nativeLastError().ifBlank { "Falha ao carregar o Jeveration." },
                            "",
                        )
                        return
                    }
                    contextHandle = handle
                    contextKey = key
                }
            } else {
                phase = "loading"
                runCatching { callback.onPhase("loading") }
                fake = FakeJevEngine(filesDir)
            }
            val loadMs = SystemClock.elapsedRealtime() - loadStarted
            if (cancelRequested) {
                callback.onFailed(WorkerProtocol.CODE_CANCELLED, "Geração cancelada antes de começar.", "")
                return
            }

            val outputDir = File(request.getString(WorkerProtocol.KEY_OUTPUT_DIR) ?: filesDir.resolve("generated").path).apply { mkdirs() }
            val seed = request.getLong(WorkerProtocol.KEY_SEED, -1L)
            val prefix = request.getString(WorkerProtocol.KEY_OUTPUT_PREFIX) ?: "jeveration"
            editTask = request.getString(KEY_TASK)?.takeIf { it.isNotBlank() }
            // A PNG, or the looping GIF of an animated effect.
            val destination = File(outputDir, "$prefix-${System.currentTimeMillis()}-$seed.${JevTasks.extension(editTask)}")
            val generationKv = linkedMapOf(
                "prompt" to request.getString(WorkerProtocol.KEY_PROMPT).orEmpty(),
                "seed" to seed.toString(),
                "out_path" to destination.absolutePath,
                "n_threads" to cpuPlan.threads.toString(),
                "rounds" to (1 + request.getInt(KEY_REFINE, 0).coerceIn(0, 2)).toString(),
            )
            // Edits: the engine loads the vision tower and the decoder's source branch on the first one and keeps the
            // photo's tokens for the next variations. The animated effects and depth also read the dense heads (depth
            // estimates an ordinary photo's depth first); without them the engine answers JEV_DENSE_MISSING.
            editTask?.let { task ->
                generationKv["task"] = task
                request.getString(WorkerProtocol.KEY_INIT_IMAGE_PATH)?.let { generationKv["source_path"] = it }
                request.getString(KEY_VISION_PATH)?.let { generationKv["mmproj_path"] = it }
                request.getString(KEY_SOURCE_GGUF_PATH)?.let { generationKv["source_gguf"] = it }
                if (task in JevTasks.DENSE) request.getString(KEY_DENSE_GGUF_PATH)?.let { generationKv["dense_gguf"] = it }
            }

            // Each stage's time, in the engine's own seconds. "Refinado" runs the backbone and the head twice, so a
            // stage adds up every time it runs.
            val stageBegin = HashMap<String, Float>()
            val stageSeconds = HashMap<String, Float>()
            var backbonePasses = 0
            var lastConvertPercent = -1
            val listener = object : JevListener {
                override fun onStage(stage: String, state: String, seconds: Float) {
                    if (state == "begin") {
                        stageBegin[stage] = seconds
                        if (stage == "backbone") backbonePasses += 1
                    } else {
                        stageBegin.remove(stage)?.let { begin ->
                            stageSeconds[stage] = (stageSeconds[stage] ?: 0f) + (seconds - begin).coerceAtLeast(0f)
                        }
                    }
                    runCatching { callback.onEvent(RunEvents.jevStage(stage, state, seconds)) }
                    if (state != "begin") return
                    val next = when (stage) {
                        "text" -> "conditioning"
                        "backbone", "head" -> "sampling"
                        "decode" -> "decoding"
                        else -> phase
                    }
                    if (next != phase) {
                        phase = next
                        runCatching { callback.onPhase(next) }
                    }
                    // The second pass sends no layers: its notification has no bar to fill.
                    val revising = backbonePasses > 1 && (stage == "backbone" || stage == "head")
                    if (foregroundActive) {
                        updateNotification(
                            if (revising) "Revendo os códigos…" else stageLabel(stage),
                            indeterminate = revising || stage == "text" || stage == "head",
                        )
                    }
                }

                override fun onLayer(stage: String, layer: Int, layers: Int, seconds: Float, w: Int, h: Int, rgb: FloatArray, activity: FloatArray) {
                    runCatching { callback.onEvent(RunEvents.jevLayer(stage, layer, layers, seconds, w, h, rgb, activity)) }
                    if (foregroundActive && layer % 4 == 0) updateNotification("Pensando · camada $layer de $layers", progress = layer, max = layers)
                }

                override fun onCodes(w: Int, h: Int, rgb: FloatArray, confidence: FloatArray) {
                    runCatching { callback.onEvent(RunEvents.jevCodes(w, h, rgb, confidence)) }
                }

                override fun onFrame(layer: Int, layers: Int, seconds: Float, w: Int, h: Int, rgb: ByteArray) {
                    if (w <= 0 || h <= 0 || rgb.size < w * h * 3) return
                    // 48 KB of RGB become ~5 KB of JPEG: the binder and the platform channel carry
                    // every frame, and the run screen keeps all twelve for the replay. An animation sends
                    // ~11 of its 512 × 512 frames (layer = frame, layers = frames), ~50 KB each.
                    val jpeg = jpegFromRgb(rgb, w, h)
                    runCatching { callback.onEvent(RunEvents.jevFrame(layer, layers, seconds, jpeg)) }
                    if (foregroundActive && JevTasks.isAnimated(editTask)) {
                        updateNotification("Animando · quadro $layer de $layers", progress = layer, max = layers)
                    } else if (foregroundActive && layer % 4 == 0) {
                        updateNotification("Pintando · camada $layer de $layers", progress = layer, max = layers)
                    }
                }

                override fun onConvert(file: String, done: Long, total: Long) {
                    // A conversão pode reportar a cada bloco; um evento por ponto percentual basta.
                    val percent = if (total > 0) (done * 100 / total).toInt() else 0
                    if (percent == lastConvertPercent && done < total) return
                    lastConvertPercent = percent
                    if (phase != "loading") {
                        phase = "loading"
                        runCatching { callback.onPhase("loading") }
                    }
                    runCatching { callback.onEvent(RunEvents.jevConvert(file, done, total)) }
                    if (foregroundActive) updateNotification("Preparando os pesos (só na primeira vez) · $percent%", progress = percent, max = 100)
                }
            }

            val generateStarted = SystemClock.elapsedRealtime()
            val error = if (native) {
                LumenJevNative.nativeGenerate(contextHandle, generationKv.keys.toTypedArray(), generationKv.values.toTypedArray(), listener)
            } else {
                fake!!.generate(generationKv, null, listener)
            }
            val generateMs = SystemClock.elapsedRealtime() - generateStarted
            if (error.isNotEmpty() || !destination.isFile) {
                if (cancelRequested) {
                    callback.onFailed(WorkerProtocol.CODE_CANCELLED, "Geração cancelada.", "")
                } else {
                    callback.onFailed(
                        WorkerProtocol.CODE_GENERATION_FAILED,
                        error.ifBlank { "O Jeveration terminou sem gravar a imagem." },
                        "",
                    )
                }
                return
            }

            phase = "saving"
            runCatching { callback.onPhase("saving") }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(destination.absolutePath, bounds)
            val width = bounds.outWidth.takeIf { it > 0 } ?: JevSynth.IMAGE_SIZE
            val height = bounds.outHeight.takeIf { it > 0 } ?: JevSynth.IMAGE_SIZE
            fun span(stage: String): Long = stageSeconds[stage]?.let { (it * 1000f).toLong().coerceAtLeast(0L) } ?: -1L
            val textMs = span("text")
            val thinkMs = listOf(span("backbone"), span("head")).filter { it >= 0 }.takeIf { it.isNotEmpty() }?.sum() ?: -1L
            val decodeMs = span("decode")
            val timings = org.json.JSONObject().apply {
                put("contextReused", contextReused)
                put("loadMs", loadMs)
                put("conditioningMs", textMs)
                put("samplingMs", thinkMs)
                put("decodeMs", decodeMs)
                put("backboneMs", span("backbone"))
                put("headMs", span("head"))
            }
            writeSidecar(request, destination, width, height, SystemClock.elapsedRealtime() - started, timings)

            val result = Bundle().apply {
                putString("path", destination.absolutePath)
                putInt("width", width)
                putInt("height", height)
                putLong("seed", seed)
                putLong("elapsedMs", SystemClock.elapsedRealtime() - started)
                putLong("loadMs", loadMs)
                putLong("generateMs", generateMs)
                putLong("conditioningMs", textMs)
                putLong("samplingMs", thinkMs)
                putLong("decodeMs", decodeMs)
                putBoolean("contextReused", contextReused)
                putLong("peakPssMb", peakPssKb / 1024L)
                putString("cpuset", allowedCpus())
                putString("cpuPlan", cpuPlan.description)
                putInt("threads", cpuPlan.threads)
                putString("engineInfo", if (native) "lumenjev" else "lumenjev-simulado")
            }
            phase = "done"
            runCatching { callback.onCompleted(result) }
                .onFailure { Log.w(TAG, "resultado gravado em ${destination.name}, mas o cliente já não existe: ${it.message}") }
        } catch (error: Throwable) {
            Log.e(TAG, "generation failed", error)
            runCatching { callback.onFailed(WorkerProtocol.CODE_GENERATION_FAILED, "${error.javaClass.simpleName}: ${error.message}", "") }
        } finally {
            val succeeded = phase == "done"
            monitor?.cancel(false)
            phase = "idle"
            startedAt = 0L
            cpuCoresBusy = 0.0
            fake = null
            busy.set(false)
            releaseCpuWakeLock()
            if (!cancelRequested) notifyFinished(succeeded)
            demoteFromForeground()
        }
    }

    private fun jpegFromRgb(rgb: ByteArray, w: Int, h: Int): ByteArray {
        val colors = IntArray(w * h) { i ->
            (0xFF shl 24) or ((rgb[i * 3].toInt() and 255) shl 16) or ((rgb[i * 3 + 1].toInt() and 255) shl 8) or (rgb[i * 3 + 2].toInt() and 255)
        }
        val bitmap = android.graphics.Bitmap.createBitmap(colors, w, h, android.graphics.Bitmap.Config.ARGB_8888)
        return try {
            java.io.ByteArrayOutputStream().also { bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 85, it) }.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    private fun stageLabel(stage: String): String {
        val task = editTask
        return when (stage) {
            "text" -> if (task != null) "Lendo a foto…" else "Lendo o prompt…"
            "backbone" -> "Pensando…"
            // An animated effect decides the depth (3D photo, focus) or the normals (light) of the photo, not codes.
            "head" -> when (task) {
                "giflight" -> "Decidindo o relevo da foto…"
                in JevTasks.ANIMATED -> "Decidindo a profundidade…"
                else -> "Escolhendo os códigos…"
            }
            "decode" -> if (JevTasks.isAnimated(task)) "Animando…" else "Pintando…"
            else -> "Gerando…"
        }
    }

    private fun destroyContext() {
        val handle = contextHandle
        if (handle != 0L) {
            contextHandle = 0L
            contextKey = null
            runCatching { LumenJevNative.nativeDestroy(handle) }.onFailure { Log.e(TAG, "nativeDestroy failed", it) }
        }
    }

    /** The JSON next to the image, written before reporting: the gallery finds it even if the UI process died. */
    private fun writeSidecar(request: Bundle, image: File, width: Int, height: Int, elapsedMs: Long, timings: org.json.JSONObject) {
        val template = request.getString(WorkerProtocol.KEY_SIDECAR)?.takeIf { it.isNotBlank() } ?: return
        runCatching {
            val json = org.json.JSONObject(template)
            json.put("width", width)
            json.put("height", height)
            json.put("elapsedMs", elapsedMs)
            json.put("timings", timings)
            File(image.parentFile, "${image.nameWithoutExtension}.json").writeText(json.toString())
        }.onFailure { Log.w(TAG, "sidecar falhou: ${it.message}") }
    }

    // ------------------------------------------------------------------------------------------
    // CPU: fast cores
    // only, threads sized to them, re-pinned when Android changes the process cpuset mid-run.
    // ------------------------------------------------------------------------------------------

    private data class CpuPlan(val threads: Int, val mask: Long, val description: String, val fastOnly: Boolean = false)

    private fun allowedCpus(): String = runCatching {
        File("/proc/self/status").readLines().firstOrNull { it.startsWith("Cpus_allowed_list") }
            ?.substringAfter(':')?.trim()
    }.getOrNull() ?: "?"

    private fun parseCpuList(list: String): List<Int> = list.split(',').flatMap { part ->
        val range = part.trim().split('-')
        when (range.size) {
            2 -> ((range[0].toIntOrNull() ?: return@flatMap emptyList())..(range[1].toIntOrNull() ?: return@flatMap emptyList())).toList()
            1 -> listOfNotNull(range[0].toIntOrNull())
            else -> emptyList()
        }
    }

    private fun planCpu(requestedThreads: Int, requestedMask: Long, strictMask: Boolean): CpuPlan {
        val allowed = parseCpuList(allowedCpus()).ifEmpty { (0 until Runtime.getRuntime().availableProcessors()).toList() }
        val perf = ProcessingStack.topology().filter(CpuCore::performance).map(CpuCore::index)
        val big = perf.filter { it in allowed }
        val requested = allowed.filter { requestedMask and (1L shl it) != 0L }
        // O Jeveration roda sempre com tantas threads quanto há núcleos rápidos (4 no celular de teste), mesmo que o Android restrinja a
        // cpuset agora (app fora da frente, tela apagada): dimensionadas pela cpuset do momento, com só a cpu 3 liberada, o
        // Jeveration abria UMA thread num núcleo pequeno e levava minutos. O followCpuset prende as threads de novo nos rápidos
        // quando a cpuset se alarga.
        val fastOnly = !strictMask && big.size >= 2
        val chosen = when {
            strictMask && requested.isNotEmpty() -> requested
            big.size >= 2 -> big
            else -> allowed
        }
        val mask = chosen.fold(0L) { acc, cpu -> acc or (1L shl cpu) }
        // Nunca mais threads do que núcleos liberados agora: com 4 threads em 3 núcleos a barreira do ggml trava (o backbone
        // levou 86 s contra ~8 s). followCpuset repassa a contagem ao motor quando a cpuset muda no meio da geração.
        val target = if (perf.size >= 2) perf.size else allowed.size
        val wanted = if (requestedThreads > 0) requestedThreads else target
        val threads = minOf(wanted, chosen.size)
        val source = if (strictMask && requested.isNotEmpty()) "manual" else "auto"
        return CpuPlan(maxOf(1, threads), mask, "cpus=${chosen.joinToString(",")} fonte=$source allowed=${allowed.joinToString(",")}", fastOnly)
    }

    private fun applyThreadPriority(requested: Int): Int {
        runCatching { Process.setThreadPriority(requested.coerceAtLeast(-19)) }
            .onFailure { Log.w(TAG, "prioridade $requested recusada: ${it.message}") }
        return runCatching { Process.getThreadPriority(Process.myTid()) }.getOrDefault(0)
    }

    private fun describeApplied(plan: CpuPlan, affinity: Long, nice: Int, cpuset: String): String {
        val cores = if (affinity != 0L) (0 until 64).count { affinity and (1L shl it) != 0L } else plan.threads
        val priority = when {
            nice <= -10 -> "prioridade máxima"
            nice < 0 -> "prioridade alta (nice $nice)"
            else -> "prioridade normal"
        }
        val total = Runtime.getRuntime().availableProcessors()
        val allowed = parseCpuList(cpuset)
        val perf = ProcessingStack.topology().filter(CpuCore::performance).map(CpuCore::index)
        // As threads ficam presas nos núcleos rápidos, então numa run normal a lista liberada já é só a deles. O aviso só vale
        // quando falta algum núcleo rápido: aí foi o Android que recolheu (app fora da frente, tela bloqueada).
        val restricted = allowed.isNotEmpty() && if (perf.size >= 2) perf.any { it !in allowed } else allowed.size < total
        val note = if (restricted) " · Android liberou só as cpus $cpuset (app fora da frente ou tela bloqueada)" else ""
        val kind = if (plan.fastOnly) "núcleos rápidos" else "núcleos"
        return "$cores $kind · ${plan.threads} threads · $priority$note"
    }

    private fun followCpuset() {
        val cpuset = allowedCpus()
        if (cpuset == "?" || cpuset == plannedCpuset) return
        plannedCpuset = cpuset
        val plan = planCpu(requestedThreads, requestedMask, requestedMaskStrict)
        val pinned = if (nativeEngine) runCatching { LumenJevNative.nativeSetAffinityAll(plan.mask) }.getOrDefault(0) else 0
        // O motor aplica a contagem no começo de cada etapa e a cada camada do decodificador.
        if (nativeEngine && contextHandle != 0L) runCatching { LumenJevNative.nativeSetThreads(contextHandle, plan.threads) }
        appliedPlan = describeApplied(plan, if (nativeEngine) plan.mask else 0L, appliedNice, cpuset)
        Log.i(TAG, "cpuset mudou para $cpuset: ${plan.description} (threads presas: $pinned)")
    }

    private fun readRssKb(): Long = runCatching {
        File("/proc/self/statm").readText().trim().split(' ').getOrNull(1)?.toLongOrNull()?.times(4L)
    }.getOrNull() ?: lastPssKb

    private fun sampleCpu() {
        val now = SystemClock.elapsedRealtime()
        val jiffies = runCatching {
            val stat = File("/proc/self/stat").readText()
            val fields = stat.substring(stat.lastIndexOf(')') + 1).trim().split(' ')
            fields[11].toLong() + fields[12].toLong()
        }.getOrNull() ?: return
        val previous = cpuLastJiffies
        val elapsed = now - cpuLastSampleMs
        cpuLastJiffies = jiffies
        cpuLastSampleMs = now
        if (previous < 0 || elapsed <= 0) return
        val cores = ((jiffies - previous) * JIFFY_MS).toDouble() / elapsed
        cpuCoresBusy = cores.coerceAtLeast(0.0)
        if (cores > cpuPeakCoresBusy) cpuPeakCoresBusy = cores
    }

    // ------------------------------------------------------------------------------------------
    // Wake lock and notifications
    // ------------------------------------------------------------------------------------------

    private fun acquireCpuWakeLock() {
        if (wakeLock?.isHeld == true) return
        runCatching {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
                setReferenceCounted(false)
                acquire(WAKE_LOCK_TIMEOUT_MS)
                wakeLock = this
            }
        }.onFailure { Log.w(TAG, "wake lock refused: ${it.message}") }
    }

    private fun releaseCpuWakeLock() {
        val lock = wakeLock ?: return
        wakeLock = null
        runCatching { if (lock.isHeld) lock.release() }
    }

    private fun createChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Geração de imagem", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Progresso da geração local de imagens"
                setShowBadge(false)
            },
        )
    }

    private fun openAppIntent(): PendingIntent? = runCatching {
        val launch = packageManager.getLaunchIntentForPackage(packageName)?.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP) ?: return null
        PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }.getOrNull()

    private fun buildNotification(text: String, progress: Int = 0, max: Int = 0, indeterminate: Boolean = false): Notification {
        val builder = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_gallery)
            .setContentTitle("Edge Jevification")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentIntent(openAppIntent())
        if (indeterminate) builder.setProgress(0, 0, true) else if (max > 0) builder.setProgress(max, progress, false)
        return builder.build()
    }

    private fun promoteToForeground(text: String) {
        try {
            val notification = buildNotification(text, indeterminate = true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            foregroundActive = true
        } catch (error: Throwable) {
            Log.w(TAG, "foreground promotion refused: ${error.message}")
            foregroundActive = false
        }
    }

    private fun updateNotification(text: String, progress: Int = 0, max: Int = 0, indeterminate: Boolean = false) {
        runCatching {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIFICATION_ID, buildNotification(text, progress, max, indeterminate))
        }
    }

    private fun demoteFromForeground() {
        if (!foregroundActive) return
        foregroundActive = false
        runCatching { stopForeground(STOP_FOREGROUND_REMOVE) }
        runCatching { stopSelf() }
    }

    private fun notifyFinished(succeeded: Boolean) {
        if (userIsWatching()) return
        runCatching {
            val notification = Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_menu_gallery)
                .setContentTitle("Edge Jevification")
                .setContentText(
                    when {
                        !succeeded -> "A geração falhou; abra o app para ver o motivo."
                        JevTasks.isAnimated(editTask) -> "Animação pronta."
                        else -> "Imagem pronta."
                    },
                )
                .setAutoCancel(true)
                .setContentIntent(openAppIntent())
                .build()
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(DONE_NOTIFICATION_ID, notification)
        }
    }

    private fun userIsWatching(): Boolean = runCatching {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        if (!power.isInteractive) return false
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (keyguard.isKeyguardLocked) return false
        val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        activityManager.runningAppProcesses.orEmpty().any {
            it.processName == packageName && it.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        }
    }.getOrDefault(false)
}
