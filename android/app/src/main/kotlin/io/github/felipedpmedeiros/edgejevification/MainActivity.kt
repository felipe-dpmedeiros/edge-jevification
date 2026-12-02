package io.github.felipedpmedeiros.edgejevification

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private companion object {
        private const val STARTUP_CHANNEL = "io.github.felipedpmedeiros.edgejevification/startup"

        /**
         * Rede de segurança: se o Flutter nunca avisar que desenhou, o splash não pode ficar
         * preso para sempre na frente do app.
         */
        private const val SPLASH_RELEASE_TIMEOUT_MS = 5000L
    }

    private var aiHostBridge: AiHostBridge? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    // Estado do splash do sistema. No Android 12+ o sistema oferece a saída do splash depois da
    // animação do ícone; se o Flutter ainda não desenhou, a atividade segura essa view em vez de
    // deixar o sistema removê-la — sem isso ficam alguns quadros de fundo chapado entre o ícone
    // do Android e o primeiro quadro do Flutter, e a marca "some e volta menor".
    private var heldSplash: android.window.SplashScreenView? = null
    @Volatile private var flutterUiShown = false
    private var startupChannel: MethodChannel? = null
    private var splashAnnounced = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 31) {
            splashScreen.setOnExitAnimationListener { view ->
                if (flutterUiShown) {
                    view.remove()
                    announceSplashRemoved()
                } else {
                    heldSplash = view
                }
            }
            mainHandler.postDelayed({ releaseSplash() }, SPLASH_RELEASE_TIMEOUT_MS)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        aiHostBridge = AiHostBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        startupChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STARTUP_CHANNEL)
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        flutterUiShown = true
        if (heldSplash != null) {
            releaseSplash()
        } else if (Build.VERSION.SDK_INT < 31) {
            // Sem splash do sistema para segurar: o primeiro quadro já é o começo da abertura.
            announceSplashRemoved()
        }
        // No Android 12+ com o splash ainda não oferecido, quem avisa é o releaseSplash.
    }

    private fun releaseSplash() {
        val view = heldSplash ?: return
        heldSplash = null
        runCatching { view.remove() }
        announceSplashRemoved()
    }

    /**
     * Diz ao Dart o instante exato em que a tela ficou livre. A abertura conta o tempo dali, e não
     * da primeira construção do widget: num arranque frio o assentamento da marca aconteceria
     * inteiro por baixo do splash e ninguém veria.
     */
    private fun announceSplashRemoved() {
        if (splashAnnounced) return
        splashAnnounced = true
        runCatching { startupChannel?.invokeMethod("splashRemoved", null) }
    }

    @Deprecated("Deprecated in Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (aiHostBridge?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        releaseSplash()
        startupChannel = null
        aiHostBridge?.close()
        aiHostBridge = null
        super.onDestroy()
    }
}
