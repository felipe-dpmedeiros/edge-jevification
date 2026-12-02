@echo off
rem Command-line tools of the engine (jev_cli, jev_probe, jev_test) on a Windows x64 PC (CPU, AVX2), to check the
rem engine against the PyTorch reference before going to the phone. Needs Visual Studio 2022 (C++ workload),
rem CMake and Ninja. On Linux and macOS use the plain cmake commands in docs/BUILDING.md.
rem Usage: native\build-jev-host.cmd [target]   (default: jev_cli)
setlocal
set ROOT=%~dp0
set TARGET=%1
if "%TARGET%"=="" set TARGET=jev_cli
set BUILD=%ROOT%build-jev-host
set LLAMA_ARG=
if not "%JEV_LLAMA_DIR%"=="" set LLAMA_ARG=-DLLAMA_DIR=%JEV_LLAMA_DIR%
set VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe
for /f "usebackq tokens=*" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set VSDIR=%%i
if "%VSDIR%"=="" (echo Visual Studio with the C++ tools not found & exit /b 1)
call "%VSDIR%\VC\Auxiliary\Build\vcvars64.bat" >nul 2>&1
cmake -S "%ROOT%lumenjev" -B "%BUILD%" -G Ninja -DCMAKE_BUILD_TYPE=Release %LLAMA_ARG% ^
  -DGGML_NATIVE=OFF -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_OPENMP=ON
if errorlevel 1 exit /b 1
cmake --build "%BUILD%" --target %TARGET% -j %NUMBER_OF_PROCESSORS%
