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

    buildTypes {
        release {
            // Signed with the debug key so `flutter build apk --release` works out of the box; set your own
            // signingConfig to publish.
            signingConfig = signingConfigs.getByName("debug")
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
