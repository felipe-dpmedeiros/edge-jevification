package io.github.felipedpmedeiros.edgejevification

import android.content.Context
import android.content.res.Configuration
import java.util.Locale

/** Apply the saved Flutter choice to Android-owned UI without changing the device language. */
internal fun Context.appLanguageContext(): Context {
    // SettingsStore uses the legacy shared_preferences plugin and its default Flutter prefix.
    val stored = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        .getString("flutter.ej.v1.language", null)
    val code = when (stored) {
        "en", "es" -> stored
        else -> "pt-BR"
    }
    val configuration = Configuration(resources.configuration)
    configuration.setLocale(Locale.forLanguageTag(code))
    return createConfigurationContext(configuration)
}
