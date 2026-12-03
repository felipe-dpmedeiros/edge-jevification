# Building Edge Jevification

## What you need

- Flutter 3.32 or newer (Dart 3.8).
- The Android SDK with platform 36, **NDK 27.0.12077973** and **CMake 3.22.1** (Android Studio › SDK Manager ›
  SDK Tools, "Show package details").
- **JDK 17** for Gradle 8.12. Newer JDKs (Android Studio sometimes bundles one) fail with an error that only
  prints the Java version. Point Flutter at a JDK 17 with `flutter config --jdk-dir <path>`, or run Gradle
  yourself with `JAVA_HOME` set to it.
- git: the build applies a patch to llama.cpp with `git apply`.

## Get the code

```sh
git clone --recursive https://github.com/felipe-dpmedeiros/edge-jevification.git
```

Cloned without `--recursive`? Run `git submodule update --init` to fetch llama.cpp v1.1.0 into
`native/third_party/llama.cpp`.

## The app

```sh
flutter pub get
flutter build apk --release --target-platform android-arm64
```

or, with Gradle directly:

```sh
cd android
./gradlew :app:assembleRelease -Ptarget-platform=android-arm64
```

The APK lands in `build/app/outputs/flutter-apk/`. Gradle compiles the engine (`liblumenjev.so`) from
`native/lumenjev` with CMake; the first build also compiles llama.cpp and takes a few minutes. The engine is
always built with release optimizations, debug builds included: a debug ggml would be many times slower.

Without a release key the release build is signed with the debug key, so that it installs right away. To sign
with your own key, point `EJ_SIGNING_PROPERTIES` at a properties file with `storeFile`, `storePassword`,
`keyAlias` and `keyPassword` before building; [RELEASING.md](RELEASING.md) shows how the published releases are
signed.

After a release build, check that R8 kept the methods the engine calls back by name (the live view of a run
goes blank without them):

```sh
python tools/check_jni_callbacks.py build/app/outputs/flutter-apk/app-release.apk
```

### On the emulator

The engine is arm64 only. An x86_64 build leaves it out, and the worker then simulates a run with synthetic
images, which is enough to work on the interface:

```sh
cd android
./gradlew :app:assembleDebug -Ptarget-platform=android-x64 -Pjev.abi=x86_64
adb install -r ../build/app/outputs/flutter-apk/app-debug.apk
```

## Tests

```sh
flutter test
cd android && ./gradlew :app:testDebugUnitTest
```

The engine has parity tests against the paper's PyTorch code, on random weights: export a reference with
`python tools/jev_ref_export.py ref.gguf` (needs `torch` and `open_clip`), build `jev_test` (below) and run
`jev_test ref.gguf`.

## Command-line tools

`jev_cli` runs the whole pipeline without the app, on a PC or on the phone; `jev_probe` times the backbone
alone; `jev_test` runs the parity tests.

On Windows, `native\build-jev-host.cmd jev_cli` builds for the PC (Visual Studio 2022 with the C++ tools) and
`native\build-jev-android.cmd jev_cli` for an arm64 phone (the NDK above). Elsewhere, the same with CMake:

```sh
# PC (CPU)
cmake -S native/lumenjev -B native/build-jev-host -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build native/build-jev-host --target jev_cli

# arm64 phone
cmake -S native/lumenjev -B native/build-jev-android -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-30 -DANDROID_STL=c++_static \
  -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 -DGGML_OPENMP=OFF -DGGML_CPU_KLEIDIAI=OFF
cmake --build native/build-jev-android --target jev_cli
```

The ARM flags matter: without `GGML_CPU_ARM_ARCH` ggml leaves out dotprod and fp16 and runs about 1.8 times
slower. Add `+i8mm` or `+sve` only if your phone's CPU has them; a Cortex-A78, for one, has neither and the
binary would die with SIGILL. (The engine was built and tested with MSVC on Windows and with the NDK's clang.)

```sh
jev_cli --backbone Qwen3.5-4B-Q4_K_M.gguf --heads jev-heads.gguf --lora jev-lora.gguf \
  -p "A lone pine tree on a small island in a calm lake at dawn." --seed 0 -t 4 -o pine.png

# a photo edit (the photo must be 512 x 512)
jev_cli --backbone Qwen3.5-4B-Q4_K_M.gguf --heads jev-heads.gguf --lora jev-lora.gguf \
  --mmproj mmproj-Qwen3.5-4B-Q8_0.gguf --source jev-source.gguf --task ghibli --image photo.png -o ghibli.png

# a looping GIF from the depth (gif3d, giffocus) or the normals (giflight) of a photo of any size
jev_cli --backbone Qwen3.5-4B-Q4_K_M.gguf --heads jev-heads.gguf --lora jev-lora.gguf \
  --mmproj mmproj-Qwen3.5-4B-Q8_0.gguf --dense-gguf jev-dense.gguf --image photo.jpg --anim gif3d -o photo3d.gif
```

`jev_cli` without arguments lists the rest: sampling options, refinement rounds (`--rounds`), decoder previews
(`--frames`), batches. `tools/jev_run_phone.sh` pushes the binary and the models to an arm64 phone over adb and
runs it there; it refuses to start with less than 5 GB of free memory.

## The weights

The app downloads six files from Hugging Face, each at a pinned revision, and checks each one's SHA-256 (see
`engine/ModelCatalog.kt`):

- the backbone as published: `Qwen3.5-4B-Q4_K_M.gguf` (unsloth) and, for photo edits,
  `mmproj-Qwen3.5-4B-Q8_0.gguf` (ggml-org);
- from [felipedpm/Jeveration-GGUF](https://huggingface.co/felipedpm/Jeveration-GGUF): `jev-heads.gguf`,
  `jev-lora.gguf` and, for photo edits and GIFs, `jev-source.gguf` and `jev-dense.gguf`.

The last four are the official Jeveration weights converted for ggml; the model card of that repository credits
the original authors. To convert them yourself (Python 3.10+
with numpy; the `gguf` package comes from the llama.cpp submodule): the converter reads the sources over HTTP
range requests, so the original 5.7 GB are never written to disk, and it reads the PyTorch files with a
restricted reader that does not run pickle code.

```sh
python tools/jev_convert.py \
  --pt https://huggingface.co/linlinlinlinsdada/Jeveration/resolve/main/jeveration.pt \
  --decoder-pt https://huggingface.co/linlinlinlinsdada/Jeveration/resolve/main/decoder512.pt \
  --codebook https://huggingface.co/turkeyju/tokenizer_tatitok_bl128_vq/resolve/main/model.safetensors \
  --clip https://huggingface.co/timm/vit_large_patch14_clip_336.openai/resolve/main/open_clip_model.safetensors \
  --out-dir models --lora-dtype q8_0

python tools/jev_convert.py \
  --source-pt https://huggingface.co/linlinlinlinsdada/Jeveration/resolve/main/source_decoder512.pt \
  --out-dir models
```

These are the options the release files were made with. Every input can also be a local file.

`jev-dense.gguf` (the dense heads: depth, surface normals and segmentation, with the 432 spatial queries) comes from
the same `jeveration.pt`. The main conversion leaves it out; `--dense-pt` writes it, reading only that part of the
checkpoint (about 80 MB of range requests):

```sh
python tools/jev_convert.py \
  --dense-pt https://huggingface.co/linlinlinlinsdada/Jeveration/resolve/main/jeveration.pt \
  --out-dir models
```
