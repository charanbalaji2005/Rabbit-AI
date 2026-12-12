# Desktop build of the Android inference library + engine tests. See engine_test.cpp.
cmake_minimum_required(VERSION 3.22.1)
project(rabbit_llm_test LANGUAGES C CXX)

set(RABBIT_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}/../../android/app/src/main/cpp")
# Builds llama.cpp and librabbit_llm (the JNI library, against the desktop JDK headers).
add_subdirectory("${RABBIT_CPP_DIR}" rabbit_llm)

add_executable(engine_test engine_test.cpp "${RABBIT_CPP_DIR}/rabbit_engine.cpp")
target_include_directories(engine_test PRIVATE "${RABBIT_CPP_DIR}")
target_link_libraries(engine_test PRIVATE llama ggml)
