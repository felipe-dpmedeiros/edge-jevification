import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The engine (liblumenjev.so) is arm64-only and Gradle builds it from native/lumenjev with CMake: llama.cpp comes
// from the git submodule in native/third_party (run `git submodule update --init` after cloning).
// `-Pjev.abi=x86_64` packages the x86_64 ABI instead and skips the engine, so a debug build opens on the emulator: the
// worker then runs its simulated engine, which is enough to see the interface.
val jevAbi = (project.findProperty("jev.abi") as String?) ?: "arm64-v8a"
val buildEngine = jevAbi == "arm64-v8a"

// Release signing. The release workflow passes the key in environment variables (secrets of the GitHub
// environment "release"); a local build can instead point EJ_SIGNING_PROPERTIES at a properties file with
// storeFile, storePassword, keyAlias and keyPassword. The key itself never goes in the repository. Without
// either, release builds fall back to the debug key, so `flutter build apk --release` still works on any machine.
val signingProps = Properties().apply {
    System.getenv("EJ_SIGNING_PROPERTIES")?.let { path ->
        val f = file(path)
        if (f.isFile) f.inputStream().use { load(it) }
    }
}
fun signingValue(env: String, prop: String): String? =
    System.getenv(env)?.takeIf { it.isNotBlank() } ?: signingProps.getProperty(prop)?.takeIf { it.isNotBlank() }
val releaseStoreFile = signingValue("EJ_KEYSTORE_FILE", "storeFile")

android {
    namespace = "io.github.felipedpmedeiros.edgejevification"
    compileSdk = 36
    ndkVersion = "27.0.12077973"

    buildFeatures {
        buildConfig = true
        // IJevWorker / IJevCallback: IPC with the isolated Jeveration worker process.
        aidl = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.felipedpmedeiros.edgejevification"
        // The worker process and the native engine need Android 11+; arm64 only.
        minSdk = 30
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            abiFilters += listOf(jevAbi)
        }

        if (buildEngine) {
            externalNativeBuild {
                cmake {
                    targets += "lumenjev"
                    arguments += listOf(
                        // Release code in debug builds too: a Debug ggml is many times slower and useless on a phone.
                        "-DCMAKE_BUILD_TYPE=Release",
                        "-DANDROID_STL=c++_shared",
                        "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON",
                        // Without an explicit ARM arch ggml leaves out dotprod and fp16 and runs ~1.8x slower.
                        // Never add +i8mm or +sve here: the Cortex-A78 has neither and would die with SIGILL.
                        "-DGGML_NATIVE=OFF",
                        "-DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16",
                        "-DGGML_OPENMP=OFF",
                        "-DGGML_CPU_KLEIDIAI=OFF",
                        "-DGGML_VULKAN=OFF",
                    )
                }
            }
        }
    }

    if (buildEngine) {
        externalNativeBuild {
            cmake {
                path = file("../../native/lumenjev/CMakeLists.txt")
                version = "3.22.1"
            }
        }
    }

    signingConfigs {
        if (releaseStoreFile != null) {
            create("release") {
                storeFile = file(releaseStoreFile)
                storePassword = signingValue("EJ_KEYSTORE_PASSWORD", "storePassword")
                keyAlias = signingValue("EJ_KEY_ALIAS", "keyAlias")
                // PKCS12 keystores (what keytool makes by default) use the store password for the key too
                keyPassword = signingValue("EJ_KEY_PASSWORD", "keyPassword")
                    ?: signingValue("EJ_KEYSTORE_PASSWORD", "storePassword")
            }
        }
    }

    buildTypes {
        release {
            // The release key when one is configured (see signingProps above), else the debug key so that
            // `flutter build apk --release` works out of the box.
            signingConfig = signingConfigs.getByName(if (releaseStoreFile != null) "release" else "debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    packaging {
        jniLibs {
            // Keep native libraries page-aligned and uncompressed so they are mmapped straight from the APK.
            useLegacyPackaging = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.exifinterface:exifinterface:1.4.1")
    testImplementation("junit:junit:4.13.2")
}
