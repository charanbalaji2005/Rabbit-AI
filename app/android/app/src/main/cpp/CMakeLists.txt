# Native on-device inference for Rabbit AI: llama.cpp + a small JNI bridge.
#
# llama.cpp source, in order of preference:
#   1. -DLLAMA_CPP_DIR=/path/to/llama.cpp
#   2. app/native/llama.cpp   (run app/native/fetch_llama_cpp.sh once; works offline afterwards)
#   3. downloaded at configure time from GitHub at LLAMA_CPP_TAG
cmake_minimum_required(VERSION 3.22.1)
project(rabbit_llm LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)  # static llama.cpp linked into a shared JNI library

if(ANDROID)
    # Android 15+ devices with 16 KB pages need 16 KB-aligned ELF segments in every .so,
    # including the llama.cpp/ggml libraries built below.
    set(CMAKE_SHARED_LINKER_FLAGS "${CMAKE_SHARED_LINKER_FLAGS} -Wl,-z,max-page-size=16384")
    set(CMAKE_MODULE_LINKER_FLAGS "${CMAKE_MODULE_LINKER_FLAGS} -Wl,-z,max-page-size=16384")
endif()

# Keep in sync with app/native/fetch_llama_cpp.sh.
set(LLAMA_CPP_TAG "b13085" CACHE STRING "llama.cpp release tag")

# llama.cpp is built only for 64-bit ABIs. 32-bit ARM phones don't have the RAM for these
# models anyway; there the library still builds and reports "unsupported" at runtime.
set(RABBIT_HAS_LLAMA OFF)
if(NOT DEFINED ANDROID_ABI OR ANDROID_ABI STREQUAL "arm64-v8a" OR ANDROID_ABI STREQUAL "x86_64")
    set(RABBIT_HAS_LLAMA ON)
endif()

if(RABBIT_HAS_LLAMA)
    if(NOT LLAMA_CPP_DIR)
        set(_vendored "${CMAKE_CURRENT_LIST_DIR}/../../../../../native/llama.cpp")
        if(EXISTS "${_vendored}/CMakeLists.txt")
            get_filename_component(LLAMA_CPP_DIR "${_vendored}" ABSOLUTE)
        endif()
    endif()

    # llama.cpp build options (same recipe as llama.cpp's own examples/llama.android).
    set(LLAMA_BUILD_COMMON   OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TESTS    OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TOOLS    OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_SERVER   OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_APP      OFF CACHE BOOL "" FORCE)
    set(LLAMA_OPENSSL        OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE          OFF CACHE BOOL "" FORCE)
    set(GGML_LLAMAFILE       OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP          OFF CACHE BOOL "" FORCE)  # ggml's own thread pool; no libomp.so to ship

    if(ANDROID)
        # One CPU backend per ARM feature level (NEON, dotprod, fp16, SVE, i8mm, SME), each a
        # separate .so; the best one for the phone is loaded at runtime from nativeLibraryDir.
        set(BUILD_SHARED_LIBS     ON CACHE BOOL "" FORCE)
        set(GGML_BACKEND_DL       ON CACHE BOOL "" FORCE)
        set(GGML_CPU_ALL_VARIANTS ON CACHE BOOL "" FORCE)
    else()
        set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)    # desktop test build
    endif()

    if(LLAMA_CPP_DIR)
        message(STATUS "rabbit_llm: llama.cpp from ${LLAMA_CPP_DIR}")
        add_subdirectory("${LLAMA_CPP_DIR}" llama.cpp-build)
    else()
        message(STATUS "rabbit_llm: downloading llama.cpp ${LLAMA_CPP_TAG}")
        include(FetchContent)
        FetchContent_Declare(llama_cpp
            GIT_REPOSITORY https://github.com/ggml-org/llama.cpp.git
            GIT_TAG        ${LLAMA_CPP_TAG}
            GIT_SHALLOW    TRUE)
        FetchContent_MakeAvailable(llama_cpp)
    endif()
endif()

add_library(rabbit_llm SHARED rabbit_jni.cpp $<$<BOOL:${RABBIT_HAS_LLAMA}>:rabbit_engine.cpp> $<$<BOOL:${RABBIT_HAS_LLAMA}>:rabbit_embed.cpp>)
target_compile_definitions(rabbit_llm PRIVATE RABBIT_HAS_LLAMA=$<BOOL:${RABBIT_HAS_LLAMA}>)
target_compile_options(rabbit_llm PRIVATE -O3 -fvisibility=hidden)

if(RABBIT_HAS_LLAMA)
    target_link_libraries(rabbit_llm PRIVATE llama ggml)
endif()

if(ANDROID)
    target_link_libraries(rabbit_llm PRIVATE android log)
else()
    find_package(JNI)
    if(JNI_FOUND)
        target_include_directories(rabbit_llm PRIVATE ${JNI_INCLUDE_DIRS})
    endif()
endif()

# ---- Image generation: stable-diffusion.cpp (arm64 phones only) --------------------------
#
# stable-diffusion.cpp carries its own patched ggml, which must not mix with llama.cpp's ggml
# above. So it is built as a separate static project, linked into librabbit_sd.so, and none of
# its symbols are exported (--exclude-libs,ALL); the two engines never see each other.
# Source: app/native/stable-diffusion.cpp (run app/native/fetch_stable_diffusion_cpp.sh once).
set(SD_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../../native/stable-diffusion.cpp")
get_filename_component(SD_CPP_DIR "${SD_CPP_DIR}" ABSOLUTE)

if(ANDROID AND ANDROID_ABI STREQUAL "arm64-v8a" AND EXISTS "${SD_CPP_DIR}/CMakeLists.txt")
    include(ExternalProject)
    set(_sd_bin "${CMAKE_CURRENT_BINARY_DIR}/sdcpp-build")
    set(_sd_libs
        "${_sd_bin}/libstable-diffusion.a"
        "${_sd_bin}/ggml/src/libggml.a"
        "${_sd_bin}/ggml/src/libggml-cpu.a"
        "${_sd_bin}/ggml/src/libggml-base.a")
    ExternalProject_Add(sdcpp
        SOURCE_DIR "${SD_CPP_DIR}"
        BINARY_DIR "${_sd_bin}"
        CMAKE_ARGS
            -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}
            -DANDROID_ABI=${ANDROID_ABI}
            -DANDROID_PLATFORM=${ANDROID_PLATFORM}
            -DANDROID_STL=c++_shared
            -DCMAKE_BUILD_TYPE=Release
            -DCMAKE_MAKE_PROGRAM=${CMAKE_MAKE_PROGRAM}
            -DCMAKE_POSITION_INDEPENDENT_CODE=ON
            -DBUILD_SHARED_LIBS=OFF
            -DSD_BUILD_SHARED_LIBS=OFF
            -DSD_BUILD_EXAMPLES=OFF
            -DSD_OPENSSL=OFF
            -DSD_WEBP=OFF
            -DSD_WEBM=OFF
            -DSD_BUILD_PCH=OFF
            -DGGML_OPENMP=OFF
            -DGGML_NATIVE=OFF
            -DGGML_LLAMAFILE=OFF
            -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16
            # Its DGL video op uses posix_spawn (Android 9+). Declare newer APIs weak so the
            # library still loads on Android 8; image generation never calls that op.
            "-DCMAKE_C_FLAGS=-D__ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__ -Wno-unguarded-availability"
            "-DCMAKE_CXX_FLAGS=-D__ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__ -Wno-unguarded-availability"
        BUILD_COMMAND ${CMAKE_COMMAND} --build <BINARY_DIR> --target stable-diffusion
        INSTALL_COMMAND ""
        BUILD_BYPRODUCTS ${_sd_libs})

    add_library(rabbit_sd SHARED rabbit_sd_jni.cpp)
    add_dependencies(rabbit_sd sdcpp)
    target_include_directories(rabbit_sd PRIVATE "${SD_CPP_DIR}/include")
    target_compile_options(rabbit_sd PRIVATE -O3 -fvisibility=hidden)
    target_link_libraries(rabbit_sd PRIVATE
        -Wl,--start-group ${_sd_libs} -Wl,--end-group
        android log)
    target_link_options(rabbit_sd PRIVATE -Wl,--exclude-libs,ALL)
    message(STATUS "rabbit_sd: stable-diffusion.cpp from ${SD_CPP_DIR}")
endif()
