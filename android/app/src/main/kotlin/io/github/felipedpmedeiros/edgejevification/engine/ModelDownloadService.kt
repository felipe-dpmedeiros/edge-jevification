package io.github.felipedpmedeiros.edgejevification.engine

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import android.util.Log
import io.github.felipedpmedeiros.edgejevification.R
import io.github.felipedpmedeiros.edgejevification.appLanguageContext
import java.io.FileOutputStream
import java.io.IOException
import java.io.InterruptedIOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean

/** Observable download state shared with the engine facade (same process). */
internal object DownloadState {
    @Volatile var packId: String? = null
    @Volatile var phase: String = "idle" // idle | downloading | validating | ready | failed | cancelled
    @Volatile var artifactKind: String? = null
    @Volatile var downloadedBytes: Long = 0L
    @Volatile var totalBytes: Long = 0L
    @Volatile var bytesPerSecond: Long = 0L
    @Volatile var error: String? = null
    @Volatile var updatedAtMs: Long = 0L

    val active: Boolean get() = phase == "downloading" || phase == "validating"

    fun reset(packId: String?, totalBytes: Long) {
        this.packId = packId
        this.totalBytes = totalBytes
        downloadedBytes = 0L
        bytesPerSecond = 0L
        error = null
        artifactKind = null
        phase = "idle"
        updatedAtMs = System.currentTimeMillis()
    }
}

/**
 * Foreground download service: resumable HTTPS downloads of the pinned Hugging Face artifacts
 * with streaming SHA-256 verification. Runs in the app process; the notification keeps the
 * multi-gigabyte transfer alive when the user leaves the app.
 */
class ModelDownloadService : Service() {
    companion object {
        private const val TAG = "LumenDownload"
        const val ACTION_START = "io.github.felipedpmedeiros.edgejevification.engine.action.DOWNLOAD"
        const val ACTION_CANCEL = "io.github.felipedpmedeiros.edgejevification.engine.action.CANCEL_DOWNLOAD"
        const val EXTRA_PACK_ID = "packId"
        const val CHANNEL_ID = "edgejev_downloads"
        const val NOTIFICATION_ID = 0x4C44
        private const val MAX_ATTEMPTS = 6

        private val cancelFlag = AtomicBoolean(false)
        @Volatile private var runningThread: Thread? = null

        fun start(context: Context, packId: String) {
            val intent = Intent(context, ModelDownloadService::class.java)
                .setAction(ACTION_START)
                .putExtra(EXTRA_PACK_ID, packId)
            context.startForegroundService(intent)
        }

        fun cancel(context: Context) {
            cancelFlag.set(true)
            runningThread?.interrupt()
            runCatching {
                context.startService(Intent(context, ModelDownloadService::class.java).setAction(ACTION_CANCEL))
            }
        }
    }

    private lateinit var store: ModelStore
    private var lastNotificationAt = 0L

    override fun onCreate() {
        super.onCreate()
        store = ModelStore(this)
        createChannel()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val pack = ModelCatalog.findDownloadable(intent.getStringExtra(EXTRA_PACK_ID))
                if (pack == null) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                if (runningThread?.isAlive == true) {
                    return START_NOT_STICKY
                }
                startForegroundCompat(buildNotification(appLanguageContext().getString(R.string.model_download_preparing, pack.shortName), indeterminate = true))
                cancelFlag.set(false)
                DownloadState.reset(pack.id, pack.totalBytes)
                DownloadState.phase = "downloading"
                runningThread = Thread({ run(pack) }, "edgejev-download").also { it.start() }
            }
            ACTION_CANCEL -> {
                cancelFlag.set(true)
                runningThread?.interrupt()
                if (runningThread?.isAlive != true) finish()
            }
            else -> if (runningThread?.isAlive != true) finish()
        }
        return START_NOT_STICKY
    }

    private fun run(pack: DownloadablePack) {
        try {
            for (artifact in pack.artifacts) {
                if (cancelFlag.get()) throw InterruptedException()
                if (store.isValidated(artifact)) continue
                DownloadState.artifactKind = artifact.kind.name
                downloadArtifact(pack, artifact)
            }
            check(store.isInstalled(pack.artifacts)) { "Os arquivos foram baixados, mas a validação final falhou." }
            DownloadState.downloadedBytes = pack.totalBytes
            DownloadState.phase = "ready"
            val message = if ((pack as? ImagePack)?.supportsEditing == true) {
                R.string.model_download_ready_edit
            } else {
                R.string.model_download_ready
            }
            notifyFinal(appLanguageContext().getString(message, pack.shortName))
        } catch (error: InterruptedException) {
            DownloadState.phase = "cancelled"
            DownloadState.error = null
            Log.i(TAG, "download cancelled")
        } catch (error: InterruptedIOException) {
            DownloadState.phase = "cancelled"
        } catch (error: Throwable) {
            Log.e(TAG, "download failed", error)
            DownloadState.phase = "failed"
            DownloadState.error = error.message ?: error.javaClass.simpleName
            notifyFinal(appLanguageContext().getString(R.string.model_download_failed))
        } finally {
            DownloadState.updatedAtMs = System.currentTimeMillis()
            DownloadState.bytesPerSecond = 0L
            runningThread = null
            finish()
        }
    }

    private fun downloadArtifact(pack: DownloadablePack, artifact: ModelArtifact) {
        val target = store.fileFor(artifact)
        val part = store.partFileFor(artifact)
        target.parentFile?.mkdirs()
        if (target.isFile && target.length() == artifact.bytes) {
            // File exists without marker (e.g. legacy or interrupted validation): verify instead of re-downloading.
            DownloadState.phase = "validating"
            if (store.revalidate(artifact) { cancelFlag.get() }) {
                DownloadState.phase = "downloading"
                return
            }
            target.delete()
        }
        val digest = MessageDigest.getInstance("SHA-256")
        var offset = 0L
        if (part.isFile) {
            offset = part.length()
            if (offset > artifact.bytes) {
                part.delete()
                offset = 0L
            } else if (offset > 0L) {
                DownloadState.phase = "validating"
                RandomAccessFile(part, "r").use { raf ->
                    val buffer = ByteArray(1 shl 20)
                    var remaining = offset
                    while (remaining > 0) {
                        if (cancelFlag.get()) throw InterruptedException()
                        val read = raf.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                        if (read <= 0) break
                        digest.update(buffer, 0, read)
                        remaining -= read
                    }
                }
                DownloadState.phase = "downloading"
            }
        }
        val completedBefore = store.installedBytes(pack.artifacts)
        var attempt = 0
        while (offset < artifact.bytes) {
            if (cancelFlag.get()) throw InterruptedException()
            attempt++
            try {
                offset = transfer(artifact, part, offset, digest) { downloaded, speed ->
                    DownloadState.downloadedBytes = (completedBefore + downloaded).coerceAtMost(pack.totalBytes)
                    DownloadState.bytesPerSecond = speed
                    DownloadState.updatedAtMs = System.currentTimeMillis()
                    maybeNotify(pack, artifact)
                }
                if (offset < artifact.bytes) throw IOException("Conexão encerrada antes do fim do arquivo.")
            } catch (error: IOException) {
                if (error is InterruptedIOException || cancelFlag.get()) throw InterruptedException()
                if (attempt >= MAX_ATTEMPTS) throw IOException("Rede instável: ${error.message}", error)
                Log.w(TAG, "attempt $attempt failed: ${error.message}")
                DownloadState.error = "Tentando novamente (${attempt}/$MAX_ATTEMPTS): ${error.message}"
                Thread.sleep(minOf(30_000L, 2_000L * attempt))
                // Resume from whatever landed on disk; the digest already covers those bytes.
                offset = part.length()
                if (offset == 0L) digest.reset()
            }
        }
        DownloadState.error = null
        DownloadState.phase = "validating"
        val hash = digest.digest().joinToString("") { "%02x".format(it) }
        if (!hash.equals(artifact.sha256, ignoreCase = true)) {
            part.delete()
            throw IOException("SHA-256 divergente para ${artifact.cacheFilename}; o arquivo foi descartado.")
        }
        if (target.exists()) target.delete()
        check(part.renameTo(target)) { "Não foi possível mover ${artifact.cacheFilename} para o cache." }
        store.writeMarker(artifact)
        DownloadState.phase = "downloading"
    }

    private fun transfer(
        artifact: ModelArtifact,
        part: java.io.File,
        startOffset: Long,
        digest: MessageDigest,
        onProgress: (Long, Long) -> Unit,
    ): Long {
        var offset = startOffset
        val connection = (URL(artifact.url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 20_000
            readTimeout = 45_000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", "EdgeJevification/1.0 (Android)")
            setRequestProperty("Accept-Encoding", "identity")
            if (offset > 0L) setRequestProperty("Range", "bytes=$offset-")
        }
        try {
            val code = connection.responseCode
            when {
                code == HttpURLConnection.HTTP_PARTIAL -> Unit
                code == HttpURLConnection.HTTP_OK -> {
                    if (offset > 0L) {
                        // Server ignored the range: restart from zero.
                        part.delete()
                        digest.reset()
                        offset = 0L
                    }
                }
                code == 416 -> {
                    part.delete()
                    digest.reset()
                    return 0L
                }
                else -> throw IOException("HTTP $code ao baixar ${artifact.cacheFilename}")
            }
            connection.inputStream.use { input ->
                FileOutputStream(part, offset > 0L).use { output ->
                    val buffer = ByteArray(1 shl 18)
                    var windowStart = SystemClock.elapsedRealtime()
                    var windowBytes = 0L
                    var speed = 0L
                    while (true) {
                        if (cancelFlag.get() || Thread.currentThread().isInterrupted) throw InterruptedIOException()
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                        digest.update(buffer, 0, read)
                        offset += read
                        windowBytes += read
                        val now = SystemClock.elapsedRealtime()
                        if (now - windowStart >= 1_000L) {
                            speed = windowBytes * 1_000L / (now - windowStart)
                            windowStart = now
                            windowBytes = 0L
                        }
                        onProgress(offset, speed)
                        if (offset >= artifact.bytes) break
                    }
                    output.fd.sync()
                }
            }
        } finally {
            connection.disconnect()
        }
        return offset
    }

    private fun maybeNotify(pack: DownloadablePack, artifact: ModelArtifact) {
        val now = SystemClock.elapsedRealtime()
        if (now - lastNotificationAt < 1_000L) return
        lastNotificationAt = now
        val percent = if (pack.totalBytes > 0) (DownloadState.downloadedBytes * 100 / pack.totalBytes).toInt() else 0
        val speedMb = DownloadState.bytesPerSecond / 1_000_000.0
        val copy = appLanguageContext()
        val label = when (artifact.kind) {
            ArtifactKind.TEXT_ENCODER -> "backbone"
            ArtifactKind.TEXT_ENCODER_VISION -> copy.getString(R.string.model_download_vision)
            ArtifactKind.LORA -> copy.getString(R.string.model_download_adapter)
            ArtifactKind.CHECKPOINT -> copy.getString(R.string.model_download_decoder)
            ArtifactKind.DECODER_SOURCE -> copy.getString(R.string.model_download_photo_branch)
            ArtifactKind.DENSE_HEADS -> copy.getString(R.string.model_download_depth_normals)
        }
        val text = "${pack.shortName} · $label · $percent%" + if (speedMb > 0) " · ${"%.1f".format(copy.resources.configuration.locales[0], speedMb)} MB/s" else ""
        notify(buildNotification(text, progress = percent, max = 100))
    }

    private fun notifyFinal(text: String) {
        notify(
            Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle("Edge Jevification")
                .setContentText(text)
                .setAutoCancel(true)
                .build(),
        )
    }

    private fun notify(notification: Notification) {
        runCatching {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(text: String, progress: Int = 0, max: Int = 0, indeterminate: Boolean = false): Notification {
        val cancelIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, ModelDownloadService::class.java).setAction(ACTION_CANCEL),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val copy = appLanguageContext()
        val builder = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(copy.getString(R.string.model_download_title))
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .addAction(Notification.Action.Builder(null, copy.getString(R.string.cancel_download), cancelIntent).build())
        if (indeterminate) builder.setProgress(0, 0, true) else if (max > 0) builder.setProgress(max, progress, false)
        return builder.build()
    }

    private fun startForegroundCompat(notification: Notification) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (error: Throwable) {
            Log.w(TAG, "foreground refused: ${error.message}")
        }
    }

    private fun createChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val copy = appLanguageContext()
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, copy.getString(R.string.model_download_channel), NotificationManager.IMPORTANCE_LOW).apply {
                description = copy.getString(R.string.model_download_channel_description)
                setShowBadge(false)
            },
        )
    }

    private fun finish() {
        runCatching { stopForeground(STOP_FOREGROUND_DETACH) }
        stopSelf()
    }
}
