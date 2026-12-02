package io.github.felipedpmedeiros.edgejevification.engine

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.DeadObjectException
import android.os.IBinder
import android.os.RemoteException
import android.util.Log
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** Raised when the worker reported a failure through [IJevCallback.onFailed]. */
internal class WorkerFailedException(val code: String, message: String, val nativeLog: String) : RuntimeException(message)

/** Raised when the worker process died (native crash, LMK, signal) before answering. */
internal class WorkerDiedException(message: String) : RuntimeException(message)

/**
 * App-process client of the Jeveration worker ([LumenJevWorkerService], process `:lumenjev`). Binding is lazy and
 * survives across generations; a binder death is surfaced as [WorkerDiedException] so the engine can read
 * ApplicationExitInfo and explain the real cause instead of guessing.
 */
internal class JevWorkerClient(context: Context) {
    companion object {
        private const val TAG = "JevWorkerClient"
        private const val BIND_TIMEOUT_MS = 20_000L
        /** A cold app start can keep the main thread busy (the ServiceConnection callback needs it); wait longer once. */
        private const val BIND_RETRY_TIMEOUT_MS = 40_000L
    }

    private val appContext = context.applicationContext
    private val serviceClass = LumenJevWorkerService::class.java
    private val lock = Any()
    private var worker: IJevWorker? = null
    private var connection: ServiceConnection? = null
    private var deathLatch: CountDownLatch? = null
    @Volatile var lastDeathAtMs: Long = 0L
        private set

    val isBound: Boolean get() = synchronized(lock) { worker?.asBinder()?.isBinderAlive == true }

    fun ensureBound(): IJevWorker {
        return try {
            bindOnce(BIND_TIMEOUT_MS)
        } catch (timeout: WorkerDiedException) {
            Log.w(TAG, "bind timed out after ${BIND_TIMEOUT_MS / 1000} s; retrying once")
            unbind()
            bindOnce(BIND_RETRY_TIMEOUT_MS)
        }
    }

    private fun bindOnce(timeoutMs: Long): IJevWorker {
        synchronized(lock) {
            worker?.let { existing ->
                if (existing.asBinder().isBinderAlive) return existing
                worker = null
            }
        }
        val ready = CountDownLatch(1)
        val result = AtomicReference<IJevWorker?>()
        val serviceConnection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                val stub = service?.let { IJevWorker.Stub.asInterface(it) }
                if (service != null && stub != null) {
                    runCatching {
                        service.linkToDeath({
                            Log.w(TAG, "worker binder died")
                            lastDeathAtMs = System.currentTimeMillis()
                            synchronized(lock) {
                                if (worker === stub) worker = null
                            }
                            deathLatch?.countDown()
                        }, 0)
                    }
                }
                result.set(stub)
                synchronized(lock) { worker = stub }
                ready.countDown()
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                synchronized(lock) { worker = null }
            }

            override fun onBindingDied(name: ComponentName?) {
                synchronized(lock) { worker = null }
                ready.countDown()
            }

            override fun onNullBinding(name: ComponentName?) {
                ready.countDown()
            }
        }
        val intent = Intent(appContext, serviceClass)
        val bound = appContext.bindService(
            intent,
            serviceConnection,
            Context.BIND_AUTO_CREATE or Context.BIND_IMPORTANT,
        )
        if (!bound) {
            runCatching { appContext.unbindService(serviceConnection) }
            throw WorkerDiedException("O Android recusou iniciar o processo de IA (bindService devolveu false).")
        }
        synchronized(lock) {
            connection?.let { previous -> runCatching { appContext.unbindService(previous) } }
            connection = serviceConnection
        }
        if (!ready.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            throw WorkerDiedException("O processo de IA não respondeu ao bind em ${timeoutMs / 1000} s.")
        }
        return result.get() ?: throw WorkerDiedException("O processo de IA terminou antes de concluir o bind.")
    }

    fun unbind() {
        synchronized(lock) {
            connection?.let { runCatching { appContext.unbindService(it) } }
            connection = null
            worker = null
        }
    }

    fun status(): Bundle? = synchronized(lock) { worker }?.let { runCatching { it.status() }.getOrNull() }

    fun cancel() {
        synchronized(lock) { worker }?.let { runCatching { it.cancel() } }
    }

    fun releaseContext() {
        synchronized(lock) { worker }?.let { runCatching { it.releaseContext() } }
    }

    /** Requests foreground promotion so the worker survives app backgrounding while generating. */
    fun requestForeground() {
        val intent = Intent(appContext, serviceClass).setAction(LumenJevWorkerService.ACTION_FOREGROUND)
        try {
            appContext.startForegroundService(intent)
        } catch (error: Throwable) {
            Log.w(TAG, "foreground request refused: ${error.message}")
        }
    }

    /**
     * Runs a generation and blocks until the worker answers or dies. Phase and event callbacks are
     * delivered on binder threads.
     */
    fun generate(
        request: Bundle,
        onPhase: (String) -> Unit,
        onEvent: (Bundle) -> Unit = {},
    ): Bundle {
        val worker = ensureBound()
        val done = CountDownLatch(1)
        deathLatch = done
        val completed = AtomicReference<Bundle?>()
        val failure = AtomicReference<WorkerFailedException?>()
        val callback = object : IJevCallback.Stub() {
            override fun onPhase(phase: String?) {
                if (phase != null) onPhase(phase)
            }

            override fun onCompleted(result: Bundle?) {
                completed.set(result ?: Bundle())
                done.countDown()
            }

            override fun onFailed(code: String?, message: String?, nativeLog: String?) {
                failure.set(WorkerFailedException(code ?: "WORKER_FAILED", message ?: "Falha no worker.", nativeLog.orEmpty()))
                done.countDown()
            }

            override fun onEvent(event: Bundle?) {
                if (event != null) onEvent(event)
            }
        }
        try {
            worker.generate(request, callback)
        } catch (error: DeadObjectException) {
            throw WorkerDiedException("O processo de IA morreu ao receber a solicitação.")
        } catch (error: RemoteException) {
            throw WorkerDiedException("Falha de IPC ao iniciar a geração: ${error.message}")
        }
        done.await()
        deathLatch = null
        completed.get()?.let { return it }
        failure.get()?.let { throw it }
        throw WorkerDiedException("O processo de IA morreu durante a geração.")
    }
}
