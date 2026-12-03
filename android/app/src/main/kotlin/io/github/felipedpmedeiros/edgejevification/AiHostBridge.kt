package io.github.felipedpmedeiros.edgejevification

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.WindowManager
import io.github.felipedpmedeiros.edgejevification.engine.HardwareMonitor
import io.github.felipedpmedeiros.edgejevification.engine.ImageEngine
import io.github.felipedpmedeiros.edgejevification.engine.ModelCatalog
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger

/** The Flutter side's door to the engine: one method channel for requests and one event channel for run events. */
internal class AiHostBridge(
    private val activity: MainActivity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, AutoCloseable {
    companion object {
        private const val CHANNEL = "io.github.felipedpmedeiros.edgejevification/ai_host"
        private const val RUN_EVENTS_CHANNEL = "io.github.felipedpmedeiros.edgejevification/run_events"
        private const val PICK_IMAGE_REQUEST = 0x4C46
        private const val NOTIFICATION_PERMISSION_REQUEST = 0x4C4E
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val runEvents = EventChannel(messenger, RUN_EVENTS_CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "Jeveration-Host").apply { priority = Thread.NORM_PRIORITY }
    }
    private val generationExecutor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "Jeveration-Generation").apply { priority = Thread.NORM_PRIORITY }
    }
    private val sourceLoader = SourceLoader(activity.applicationContext)
    private val hardwareMonitor = HardwareMonitor(activity.applicationContext)
    private val imageEngine = ImageEngine.get(activity.applicationContext)
    private var pendingPickerResult: MethodChannel.Result? = null
    private val screenOnHolders = AtomicInteger(0)
    @Volatile private var closed = false

    init {
        channel.setMethodCallHandler(this)
        // What a generation is doing, pushed as it happens: stages, the token mosaic of each backbone layer, the chosen
        // codes, decoder previews and one telemetry sample a second (RunEvents). The engine calls the listener on binder
        // threads; the channel wants the platform thread.
        runEvents.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                imageEngine.runListener = { event -> mainHandler.post { if (!closed) events.success(event) } }
            }

            override fun onCancel(arguments: Any?) {
                imageEngine.runListener = null
            }
        })
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probeDevice" -> dispatch(result) { probeDevice() }
            "stackSnapshot" -> dispatch(result) { hardwareMonitor.snapshot() }
            "generationModelStatus" -> dispatch(result) { imageEngine.status(ModelCatalog.FAST_ID) }
            "imageEngineStatus" -> dispatch(result) { imageEngine.status(optionalModelId(call)) }
            "imageEngineCatalog" -> dispatch(result) { imageEngine.catalog() }
            "imageCatalogV2" -> dispatch(result) { imageEngine.catalogV2() }
            "deleteCardFiles" -> dispatch(result) {
                val arguments = call.arguments as? Map<*, *>
                imageEngine.deleteCardFiles(
                    arguments?.get("cardId") as? String,
                    (arguments?.get("files") as? List<*>)?.filterIsInstance<String>(),
                )
            }
            "storagePaths" -> dispatch(result) {
                mapOf(
                    "filesDir" to activity.filesDir.absolutePath,
                    "cacheDir" to activity.cacheDir.absolutePath,
                )
            }
            "installGenerationModel" -> dispatch(result) { imageEngine.install(ModelCatalog.FAST_ID) }
            "installImageEngine" -> dispatch(result) { imageEngine.install(optionalModelId(call)) }
            "cancelImageInstall" -> dispatch(result) { imageEngine.cancelInstall() }
            "deleteImageEngine" -> dispatch(result) { imageEngine.delete(optionalModelId(call)) }
            "deleteOrphanModels" -> dispatch(result) { imageEngine.deleteOrphans() }
            "generateImage" -> dispatchOn(generationExecutor, result) {
                withScreenOn { imageEngine.generate(requireArguments(call)) }
            }
            "engineDiagnostics" -> dispatch(result) { imageEngine.diagnostics() }
            "clearEngineDiagnostics" -> dispatch(result) { imageEngine.clearDiagnostics() }
            "cancelImageGeneration" -> dispatch(result) { imageEngine.cancel() }
            "listGallery" -> dispatch(result) { imageEngine.gallery() }
            "deleteGalleryItem" -> dispatch(result) {
                imageEngine.deleteGalleryItem((call.arguments as? Map<*, *>)?.get("path") as? String)
            }
            "exportToGallery" -> dispatch(result) {
                imageEngine.exportToGallery((call.arguments as? Map<*, *>)?.get("path") as? String)
            }
            "shareImage" -> dispatch(result) {
                val arguments = requireArguments(call)
                val intent = imageEngine.shareIntent(arguments["path"] as? String, arguments["text"] as? String)
                mainHandler.post {
                    runCatching { activity.startActivity(Intent.createChooser(intent, activity.appLanguageContext().getString(R.string.share_image))) }
                }
                mapOf("shared" to true)
            }
            "requestNotificationPermission" -> requestNotificationPermission(result)
            "pickImage" -> launchImagePicker(result)
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_IMAGE_REQUEST) return false
        val pending = pendingPickerResult ?: return true
        pendingPickerResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
            return true
        }
        dispatch(pending) {
            val cached = sourceLoader.copyContentUriToCache(uri)
            val bitmap = try {
                sourceLoader.decodeOriented(SourceSpec("file", cached.absolutePath))
            } catch (error: Throwable) {
                cached.delete()
                throw error
            }
            try {
                mapOf(
                    "kind" to "file",
                    "value" to cached.absolutePath,
                    "path" to cached.absolutePath,
                    "width" to bitmap.width,
                    "height" to bitmap.height,
                )
            } finally {
                bitmap.recycle()
            }
        }
        return true
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(mapOf("granted" to true))
            return
        }
        val granted = activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            runCatching {
                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_PERMISSION_REQUEST)
            }
        }
        result.success(mapOf("granted" to granted, "requested" to !granted))
    }

    private fun launchImagePicker(result: MethodChannel.Result) {
        if (pendingPickerResult != null) {
            result.error("PICK_IN_PROGRESS", "Já existe uma seleção de imagem em andamento.", null)
            return
        }
        pendingPickerResult = result
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Intent(MediaStore.ACTION_PICK_IMAGES).apply { type = "image/*" }
            } else {
                documentPickerIntent()
            }
            activity.startActivityForResult(intent, PICK_IMAGE_REQUEST)
        } catch (firstError: Exception) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                try {
                    activity.startActivityForResult(documentPickerIntent(), PICK_IMAGE_REQUEST)
                    return
                } catch (_: Exception) {
                    // Report the original platform-picker failure below.
                }
            }
            pendingPickerResult = null
            result.error(
                "PICK_UNAVAILABLE",
                "Este aparelho não oferece um seletor de imagens compatível.",
                firstError.javaClass.simpleName,
            )
        }
    }

    private fun documentPickerIntent() = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
        addCategory(Intent.CATEGORY_OPENABLE)
        type = "image/*"
    }

    private fun probeDevice(): Map<String, Any> {
        val memoryInfo = ActivityManager.MemoryInfo()
        val activityManager = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        activityManager.getMemoryInfo(memoryInfo)
        val emulator = Build.FINGERPRINT.startsWith("generic") ||
            Build.FINGERPRINT.contains("emulator") ||
            Build.MODEL.contains("Emulator") ||
            Build.MODEL.contains("sdk_gphone")
        val manufacturer = Build.MANUFACTURER
            .replaceFirstChar { if (it.isLowerCase()) it.titlecase(Locale.getDefault()) else it.toString() }
        return mutableMapOf(
            "model" to "$manufacturer ${Build.MODEL}".trim(),
            "androidVersion" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "soc" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) "${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else Build.HARDWARE,
            "memoryGb" to memoryInfo.totalMem.toDouble() / (1024.0 * 1024.0 * 1024.0),
            "isPhysical" to !emulator,
        )
    }

    private fun requireArguments(call: MethodCall): Map<*, *> = call.arguments as? Map<*, *>
        ?: throw AiHostException("INVALID_ARGUMENTS", "${call.method} exige um mapa de argumentos.")

    private fun optionalModelId(call: MethodCall): String =
        (call.arguments as? Map<*, *>)?.get("modelId") as? String ?: ModelCatalog.FAST_ID

    /**
     * Keeps the screen on while a picture is being made: the system timeout would turn it off in the middle of the live
     * run. The worker holds the CPU on its own, so turning the screen off by hand stays safe.
     */
    private fun <T> withScreenOn(block: () -> T): T {
        setScreenOn(screenOnHolders.incrementAndGet() > 0)
        return try {
            block()
        } finally {
            setScreenOn(screenOnHolders.decrementAndGet() > 0)
        }
    }

    private fun setScreenOn(keep: Boolean) {
        mainHandler.post {
            runCatching {
                val window = activity.window ?: return@runCatching
                if (keep) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            }
        }
    }

    private fun dispatch(result: MethodChannel.Result, block: () -> Any?) {
        dispatchOn(executor, result, block)
    }

    private fun dispatchOn(
        targetExecutor: ExecutorService,
        result: MethodChannel.Result,
        block: () -> Any?,
    ) {
        if (closed) {
            result.error("HOST_CLOSED", "O host Android já foi encerrado.", null)
            return
        }
        try {
            targetExecutor.execute {
                try {
                    val value = block()
                    mainHandler.post { result.success(value) }
                } catch (error: OutOfMemoryError) {
                    mainHandler.post {
                        result.error("OUT_OF_MEMORY", "O aparelho ficou sem memória para concluir a imagem.", error.javaClass.simpleName)
                    }
                } catch (error: AiHostException) {
                    mainHandler.post { result.error(error.code, error.message, error.cause?.javaClass?.simpleName) }
                } catch (error: Throwable) {
                    android.util.Log.e("JevHost", "host operation failed", error)
                    mainHandler.post {
                        result.error("NATIVE_FAILURE", error.message ?: "A operação nativa falhou.", error.javaClass.simpleName)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error("HOST_CLOSED", "O host Android já foi encerrado.", null)
        }
    }

    override fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        imageEngine.runListener = null
        runEvents.setStreamHandler(null)
        screenOnHolders.set(0)
        setScreenOn(false)
        pendingPickerResult?.error("HOST_CLOSED", "A seleção foi encerrada com a tela.", null)
        pendingPickerResult = null
        executor.shutdown()
        generationExecutor.shutdown()
    }
}
