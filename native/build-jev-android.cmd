@echo off
rem Command-line tools of the engine (jev_cli, jev_probe, jev_test) for an arm64 phone, built with the NDK.
rem The app does not need this: Gradle builds liblumenjev.so by itself. See docs/BUILDING.md.
rem Usage: native\build-jev-android.cmd [target]   (default: jev_cli)
rem Without an explicit ARM arch ggml leaves out dotprod and fp16 and runs ~1.8x slower; never add +i8mm/+sve
rem (the Cortex-A78 has neither: SIGILL).
setlocal
set ROOT=%~dp0
set TARGET=%1
if "%TARGET%"=="" set TARGET=jev_cli
if "%ANDROID_HOME%"=="" set ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk
set NDK=%ANDROID_HOME%\ndk\27.0.12077973
set CMAKE_DIR=%ANDROID_HOME%\cmake\3.22.1\bin
set BUILD=%ROOT%build-jev-android
set LLAMA_ARG=
if not "%JEV_LLAMA_DIR%"=="" set LLAMA_ARG=-DLLAMA_DIR=%JEV_LLAMA_DIR%
"%CMAKE_DIR%\cmake.exe" -S "%ROOT%lumenjev" -B "%BUILD%" -G Ninja ^
  -DCMAKE_MAKE_PROGRAM="%CMAKE_DIR%\ninja.exe" -DCMAKE_BUILD_TYPE=Release ^
  -DCMAKE_TOOLCHAIN_FILE="%NDK%\build\cmake\android.toolchain.cmake" ^
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-30 -DANDROID_STL=c++_static %LLAMA_ARG% ^
  -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 -DGGML_OPENMP=OFF -DGGML_CPU_KLEIDIAI=OFF
if errorlevel 1 exit /b 1
"%CMAKE_DIR%\cmake.exe" --build "%BUILD%" --target %TARGET% -j %NUMBER_OF_PROCESSORS%
