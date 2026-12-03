cmake_minimum_required(VERSION 3.22)
project(lumenjev LANGUAGES C CXX)

# Jeveration engine (arXiv 2611.24738): text-to-image and photo edits in one forward pass.
#   backbone  Qwen3.5-4B + LoRA through llama.cpp (pinned at v1.1.0, git submodule in ../third_party/llama.cpp)
#   head, ViT-L decoder and CLIP text encoder in plain ggml (the same tensors llama.cpp links)
# The Android app builds liblumenjev.so through Gradle (android/app/build.gradle.kts). For the command-line
# tools on a PC or on the phone, see docs/BUILDING.md.

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(LLAMA_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../third_party/llama.cpp" CACHE PATH "llama.cpp v1.1.0 git checkout")
if(NOT EXISTS "${LLAMA_DIR}/CMakeLists.txt")
  message(FATAL_ERROR "llama.cpp not found in ${LLAMA_DIR}. Run `git submodule update --init` "
                      "(or pass -DLLAMA_DIR=<llama.cpp v1.1.0 git checkout>).")
endif()
# CLIP BPE merges (OpenAI CLIP vocabulary, MIT) as a C++ header.
set(JEV_VOCAB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/third_party" CACHE PATH "folder holding vocab/clip_merges.hpp")
if(NOT EXISTS "${JEV_VOCAB_DIR}/vocab/clip_merges.hpp")
  message(FATAL_ERROR "missing ${JEV_VOCAB_DIR}/vocab/clip_merges.hpp (set -DJEV_VOCAB_DIR)")
endif()

# patches/ hold the few changes the engine needs on top of llama.cpp v1.1.0. They are applied to the
# checkout at configure time, once: a patch that already reverse-applies is left alone. The submodule is
# marked `ignore = dirty` in .gitmodules, so the patched files stay out of `git status`.
find_package(Git REQUIRED)
file(GLOB JEV_LLAMA_PATCHES "${CMAKE_CURRENT_SOURCE_DIR}/patches/*.patch")
list(SORT JEV_LLAMA_PATCHES)
foreach(patch IN LISTS JEV_LLAMA_PATCHES)
  get_filename_component(patch_name "${patch}" NAME)
  execute_process(
    COMMAND "${GIT_EXECUTABLE}" apply --reverse --check --ignore-whitespace "${patch}"
    WORKING_DIRECTORY "${LLAMA_DIR}" RESULT_VARIABLE already_applied OUTPUT_QUIET ERROR_QUIET)
  if(NOT already_applied EQUAL 0)
    execute_process(
      COMMAND "${GIT_EXECUTABLE}" apply --ignore-whitespace "${patch}"
      WORKING_DIRECTORY "${LLAMA_DIR}" RESULT_VARIABLE apply_result ERROR_VARIABLE apply_error)
    if(NOT apply_result EQUAL 0)
      message(FATAL_ERROR "could not apply ${patch_name} to ${LLAMA_DIR} (is it llama.cpp v1.1.0?). A checkout that "
                          "carries an older version of these patches has to be reset first: "
                          "git -C \"${LLAMA_DIR}\" checkout -- .\n${apply_error}")
    endif()
    message(STATUS "lumenjev: applied ${patch_name} to llama.cpp")
  endif()
endforeach()

set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_COMMON   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS    OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS    OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_APP      OFF CACHE BOOL "" FORCE)
set(LLAMA_OPENSSL        OFF CACHE BOOL "" FORCE)
# libmtmd alone (the Qwen3.5 vision tower, for photo edits), without the rest of tools/ and without video
set(LLAMA_BUILD_MTMD     ON  CACHE BOOL "" FORCE)
set(MTMD_VIDEO           OFF CACHE BOOL "" FORCE)
add_subdirectory("${LLAMA_DIR}" llama.cpp EXCLUDE_FROM_ALL)

add_library(lumenjev_core STATIC
  src/jev_common.cpp
  src/jev_clip.cpp
  src/jev_head.cpp
  src/jev_decoder.cpp
  src/jev_kernels.cpp
  src/jev_vision.cpp
  src/jev_dense.cpp
  src/jev_anim.cpp
  src/jev_gif.cpp
  src/jev_pipeline.cpp)
# The engine's own kernels use fp16 NEON arithmetic: they need the same ARM arch flags as ggml-cpu (without them, or
# on another CPU, the file compiles to stubs and the engine stays on ggml's graph).
if(GGML_CPU_ARM_ARCH)
  set_source_files_properties(src/jev_kernels.cpp PROPERTIES COMPILE_OPTIONS "-march=${GGML_CPU_ARM_ARCH}")
endif()
target_include_directories(lumenjev_core PUBLIC src "${JEV_VOCAB_DIR}")
target_link_libraries(lumenjev_core PUBLIC llama ggml mtmd)

# Backbone mechanics alone (prefix pass + 128 decision tokens), without head or decoder; times each pass
add_executable(jev_probe tools/jev_probe.cpp)
target_include_directories(jev_probe PRIVATE src)
target_link_libraries(jev_probe PRIVATE llama ggml)

# Parity tests against the paper's PyTorch code (random weights, tools/jev_ref_export.py)
add_executable(jev_test tools/jev_test.cpp)
target_link_libraries(jev_test PRIVATE lumenjev_core)

# Command line for the whole pipeline (PC and phone)
add_executable(jev_cli tools/jev_cli.cpp)
target_link_libraries(jev_cli PRIVATE lumenjev_core vendor::stb)

# JNI library of the app (Android only): liblumenjev.so, with llama.cpp/ggml linked in and their symbols hidden
if(ANDROID)
  add_library(lumenjev SHARED lumenjev_jni.cpp)
  target_link_libraries(lumenjev PRIVATE lumenjev_core vendor::stb log android)
  target_compile_options(lumenjev PRIVATE -fvisibility=hidden -fexceptions -frtti -Wall)
  target_link_options(lumenjev PRIVATE -Wl,--exclude-libs,ALL -Wl,--gc-sections -Wl,-z,max-page-size=16384 -Wl,--build-id=sha1)
endif()
