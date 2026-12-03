package io.github.felipedpmedeiros.edgejevification

import android.content.Context
import android.content.res.Configuration
import java.util.Locale

/** Apply the saved Flutter choice to Android-owned UI without changing the device language. */
internal fun Context.appLanguageContext(): Context {
    // SettingsStore uses the legacy shared_preferences plugin and its default Flutter prefix.
    val stored = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        .getString("flutter.ej.v1.language", null)
    // Sem escolha salva, o idioma do celular (pt, es ou en; qualquer outro vira inglês), como no Flutter.
    val code = when (stored ?: resources.configuration.locales[0].language) {
        "pt" -> "pt-BR"
        "es" -> "es"
        else -> "en"
    }
    val configuration = Configuration(resources.configuration)
    configuration.setLocale(Locale.forLanguageTag(code))
    return createConfigurationContext(configuration)
}
