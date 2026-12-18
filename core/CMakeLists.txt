cmake_minimum_required(VERSION 3.24)
project(chobo_core VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Third-party sources live OUTSIDE the repository (see THIRD_PARTY.md for pins and hashes).
set(CHOBO_THIRD_PARTY_DIR "" CACHE PATH "Directory with doctest/, nlohmann/, llama.cpp/ (pinned, see THIRD_PARTY.md)")
option(CHOBO_WITH_LLAMA "Compile and link llama.cpp (CPU only) into the core" OFF)
option(CHOBO_GGML_METAL "llama.cpp: also build the Metal backend (Apple GPUs; iOS/macOS). Layers on the GPU: model_json n_gpu_layers" OFF)
option(CHOBO_BUILD_TESTS "Build the doctest suite, the golden runner and the fuzzer" ON)
option(CHOBO_SANITIZE "Build with AddressSanitizer + UndefinedBehaviorSanitizer" OFF)
set(CHOBO_LLAMA_BUILD "b13132" CACHE STRING "llama.cpp release tag the harness measured (pinned)")

if(NOT CHOBO_THIRD_PARTY_DIR OR NOT EXISTS "${CHOBO_THIRD_PARTY_DIR}/nlohmann/json.hpp")
  message(FATAL_ERROR "Set CHOBO_THIRD_PARTY_DIR to the pinned third-party tree (e.g. <work dir>/third_party)")
endif()

if(CHOBO_SANITIZE)
  add_compile_options(-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g)
  add_link_options(-fsanitize=address,undefined)
endif()

# ---------------------------------------------------------------- build id (pass15e process fix)
# build_id = {name, source_hash}: the Python binding's chobo_core.build_id() and the store test binary print it, so a
# test run names the build it ran against. The hash is computed at BUILD time on every build (never stale); the
# header changes only when the id does. No C ABI export (docs/store-and-periods.md "Build id").
set(CHOBO_BUILD_NAME "worktree" CACHE STRING "build name in build_id() (a snapshot build: its name, e.g. pass15e)")
set(_chobo_build_id_h "${CMAKE_CURRENT_BINARY_DIR}/build_id/chobo_build_id.h")
add_custom_target(chobo_build_id_gen
  COMMAND ${CMAKE_COMMAND} "-DROOT=${CMAKE_CURRENT_SOURCE_DIR}/.." "-DNAME=${CHOBO_BUILD_NAME}" "-DOUT=${_chobo_build_id_h}"
          -P "${CMAKE_CURRENT_SOURCE_DIR}/cmake/build_id.cmake"
  BYPRODUCTS "${_chobo_build_id_h}"
  COMMENT "chobo build id"
  VERBATIM)
add_library(chobo_build_id INTERFACE)
target_include_directories(chobo_build_id INTERFACE "${CMAKE_CURRENT_BINARY_DIR}/build_id")
add_dependencies(chobo_build_id chobo_build_id_gen)

# ---------------------------------------------------------------- spec hash over the data files
file(GLOB_RECURSE CHOBO_DATA_FILES RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}" CONFIGURE_DEPENDS
     "${CMAKE_CURRENT_SOURCE_DIR}/data/*")
list(SORT CHOBO_DATA_FILES)
set(_manifest "")
foreach(f IN LISTS CHOBO_DATA_FILES)
  file(SHA256 "${CMAKE_CURRENT_SOURCE_DIR}/${f}" _h)
  string(APPEND _manifest "${_h}  ${f}\n")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/${f}")
endforeach()
string(SHA256 CHOBO_SPEC_HASH "${_manifest}")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/spec_manifest.txt" "${_manifest}")
message(STATUS "chobo spec hash: ${CHOBO_SPEC_HASH}")

# ---------------------------------------------------------------- embedded data
set(_embedded)
foreach(pair "data/unicode/ucd.txt;chobo_embed_ucd_txt" "data/rules/dates_spec.json;chobo_embed_dates_spec_json"
        "data/rules/checks_spec.json;chobo_embed_checks_spec_json"
        "data/llm/requests.json;chobo_embed_llm_requests_json"
        "data/llm/household_chat.json;chobo_embed_llm_household_chat_json"
        "data/store/import_aliases.json;chobo_embed_store_import_aliases_json")
  list(GET pair 0 _in)
  list(GET pair 1 _sym)
  set(_out "${CMAKE_CURRENT_BINARY_DIR}/embed/${_sym}.cpp")
  add_custom_command(OUTPUT "${_out}"
    COMMAND ${CMAKE_COMMAND} -DIN=${CMAKE_CURRENT_SOURCE_DIR}/${_in} -DOUT=${_out} -DSYM=${_sym}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake/embed.cmake
    DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/${_in}" "${CMAKE_CURRENT_SOURCE_DIR}/cmake/embed.cmake"
    COMMENT "Embedding ${_in}")
  list(APPEND _embedded "${_out}")
endforeach()
# classifier files (data/classifiers/<name>.json, chobo-classifier-v1), side by side; a generated registry
# lists them by name (src/util/embedded.h: chobo::embedded::classifiers()).
file(GLOB CHOBO_CLASSIFIER_FILES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/data/classifiers/*.json")
list(SORT CHOBO_CLASSIFIER_FILES)
set(_reg_decl "")
set(_reg_body "")
foreach(f IN LISTS CHOBO_CLASSIFIER_FILES)
  get_filename_component(_name "${f}" NAME_WE)
  string(MAKE_C_IDENTIFIER "chobo_embed_classifier_${_name}" _sym)
  set(_out "${CMAKE_CURRENT_BINARY_DIR}/embed/${_sym}.cpp")
  add_custom_command(OUTPUT "${_out}"
    COMMAND ${CMAKE_COMMAND} -DIN=${f} -DOUT=${_out} -DSYM=${_sym} -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake/embed.cmake
    DEPENDS "${f}" "${CMAKE_CURRENT_SOURCE_DIR}/cmake/embed.cmake"
    COMMENT "Embedding classifier ${_name}")
  list(APPEND _embedded "${_out}")
  string(APPEND _reg_decl "extern const unsigned char ${_sym}[];\nextern const std::size_t ${_sym}_len;\n")
  string(APPEND _reg_body "    {\"${_name}\", {reinterpret_cast<const char*>(${_sym}), ${_sym}_len}},\n")
endforeach()
file(CONFIGURE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/embed/classifier_registry.cpp" CONTENT
"// generated by CMakeLists.txt from data/classifiers/*.json; do not edit
#include <cstddef>
#include <string_view>
#include <utility>
#include <vector>
${_reg_decl}
namespace chobo::embedded {
const std::vector<std::pair<std::string_view, std::string_view>>& classifiers() {
  static const std::vector<std::pair<std::string_view, std::string_view>> v = {
${_reg_body}  };
  return v;
}
}  // namespace chobo::embedded
")
list(APPEND _embedded "${CMAKE_CURRENT_BINARY_DIR}/embed/classifier_registry.cpp")

# ---------------------------------------------------------------- the core
add_library(chobo_core STATIC
  src/chobo.cpp
  src/dates/dates.cpp
  src/dates/guard.cpp
  src/checks/tax.cpp
  src/checks/schema_v3.cpp
  src/checks/checks.cpp
  src/checks/registration.cpp
  src/llm/requests.cpp
  src/llm/pipeline.cpp
  src/regex/pyre.cpp
  src/unicode/ucd.cpp
  src/util/pyjson.cpp
  src/util/sha256.cpp
  src/crypto/container.cpp
  ${_embedded})
target_include_directories(chobo_core
  PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include"
  PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
target_include_directories(chobo_core SYSTEM PUBLIC "${CHOBO_THIRD_PARTY_DIR}")
target_compile_definitions(chobo_core PRIVATE
  CHOBO_SPEC_HASH="${CHOBO_SPEC_HASH}" CHOBO_CORE_VERSION="${PROJECT_VERSION}")
set_target_properties(chobo_core PROPERTIES CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN ON)
target_compile_options(chobo_core PRIVATE -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wno-sign-conversion)

# Monocypher 4.0.3 (THIRD_PARTY.md): Argon2id + XChaCha20-Poly1305 for the export container
set(_monocypher "${CHOBO_THIRD_PARTY_DIR}/monocypher/src")
if(NOT EXISTS "${_monocypher}/monocypher.c")
  message(FATAL_ERROR "Monocypher not found at ${_monocypher} (see THIRD_PARTY.md)")
endif()
add_library(chobo_monocypher STATIC "${_monocypher}/monocypher.c")
set_source_files_properties("${_monocypher}/monocypher.c" PROPERTIES LANGUAGE C)
target_include_directories(chobo_monocypher SYSTEM PUBLIC "${_monocypher}")
set_target_properties(chobo_monocypher PROPERTIES C_VISIBILITY_PRESET hidden POSITION_INDEPENDENT_CODE ON)
target_link_libraries(chobo_core PRIVATE chobo_monocypher)
if(WIN32)
  target_link_libraries(chobo_core PRIVATE bcrypt)
endif()

if(NOT CHOBO_WITH_LLAMA AND EXISTS "${CHOBO_THIRD_PARTY_DIR}/llama.cpp/vendor/nlohmann/json.hpp")
  # Same JSON library with or without llama.cpp: its patched 3.12.0 copy (deep-nesting fixes, THIRD_PARTY.md),
  # so a no-llama build (iOS for now) parses exactly like the shipping one. Only the vendor/ headers are needed.
  target_include_directories(chobo_core SYSTEM BEFORE PUBLIC "${CHOBO_THIRD_PARTY_DIR}/llama.cpp/vendor")
endif()

if(CHOBO_WITH_LLAMA)
  set(_llama "${CHOBO_THIRD_PARTY_DIR}/llama.cpp")
  if(NOT EXISTS "${_llama}/CMakeLists.txt")
    message(FATAL_ERROR "CHOBO_WITH_LLAMA: llama.cpp not found at ${_llama}")
  endif()
  # CPU only; llama + llama-common (chat templates, json-schema-to-grammar, sampler, tool-call parsing as
  # llama-server uses them). libchobo.so must not contain network code (test no_network_symbols).
  set(LLAMA_BUILD_COMMON ON CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_APP OFF CACHE BOOL "" FORCE)
  set(LLAMA_CONNECT OFF CACHE BOOL "" FORCE)
  set(LLAMA_CURL OFF CACHE BOOL "" FORCE)
  set(LLAMA_OPENSSL OFF CACHE BOOL "" FORCE)
  set(GGML_CUDA OFF CACHE BOOL "" FORCE)
  set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
  set(GGML_METAL ${CHOBO_GGML_METAL} CACHE BOOL "" FORCE)
  if(CHOBO_GGML_METAL)
    set(GGML_METAL_EMBED_LIBRARY ON CACHE BOOL "" FORCE)  # shader source inside the binary: no .metallib file to ship
  endif()
  set(GGML_OPENCL OFF CACHE BOOL "" FORCE)
  set(GGML_NATIVE OFF CACHE BOOL "" FORCE)  # portable binaries; the harness build flags are matched later
  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  add_subdirectory("${_llama}" "${CMAKE_CURRENT_BINARY_DIR}/llama.cpp" EXCLUDE_FROM_ALL SYSTEM)
  # One nlohmann/json in the process: llama.cpp's vendored 3.12.0 carries a deep-nesting patch, and mixing
  # it with the plain 3.12.0 (same inline namespace) is an ODR violation that crashes in dump().
  target_include_directories(chobo_core SYSTEM BEFORE PUBLIC "${_llama}/vendor")
  target_sources(chobo_core PRIVATE src/llm/runtime.cpp)
  target_link_libraries(chobo_core PRIVATE llama llama-common)
  target_include_directories(chobo_core PRIVATE "${_llama}/common")
  target_compile_definitions(chobo_core PRIVATE CHOBO_WITH_LLAMA CHOBO_LLAMA_BUILD="${CHOBO_LLAMA_BUILD}")
endif()

# Shared library for FFI consumers (Dart, ctypes); exports only the C ABI.
add_library(chobo SHARED src/chobo_shared.cpp)
target_link_libraries(chobo PRIVATE chobo_core)
target_compile_definitions(chobo PRIVATE CHOBO_BUILDING_SHARED)
set_target_properties(chobo PROPERTIES CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN ON)
if(NOT APPLE)
  target_link_options(chobo PRIVATE "LINKER:--whole-archive" $<TARGET_FILE:chobo_core> "LINKER:--no-whole-archive")
else()
  # ld64 has no --whole-archive: without -force_load the dylib would not contain the C ABI. The exported
  # symbols list is the Apple counterpart of chobo_exports.map: only _chobo_* is visible.
  target_link_options(chobo PRIVATE "LINKER:-force_load,$<TARGET_FILE:chobo_core>"
    "LINKER:-exported_symbols_list,${CMAKE_CURRENT_SOURCE_DIR}/cmake/chobo_exports.apple.txt")
  set_property(TARGET chobo APPEND PROPERTY LINK_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/cmake/chobo_exports.apple.txt")
endif()
if(ANDROID)
  # --whole-archive pulls libc++/libc++abi (ANDROID_STL=c++_static) and the third-party code into libchobo.so
  # with default visibility; export only the chobo_* C ABI so a second C++ library in the same process
  # (ONNX Runtime, another STL) cannot clash with it. A version script is used rather than --exclude-libs,
  # which would also hide chobo_* because they come out of the whole-archive'd chobo_core.
  target_link_options(chobo PRIVATE "LINKER:--version-script=${CMAKE_CURRENT_SOURCE_DIR}/cmake/chobo_exports.map")
  set_property(TARGET chobo APPEND PROPERTY LINK_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/cmake/chobo_exports.map")
endif()

# ---------------------------------------------------------------- tests
if(CHOBO_BUILD_TESTS)
  enable_testing()
  add_library(chobo_doctest_main STATIC tests/doctest_main.cpp)
  target_include_directories(chobo_doctest_main SYSTEM PUBLIC "${CHOBO_THIRD_PARTY_DIR}/doctest")

  add_executable(chobo_tests tests/test_unicode.cpp tests/test_pyre.cpp tests/test_dates.cpp tests/test_abi.cpp tests/test_checks.cpp tests/test_util.cpp
    tests/test_registration.cpp tests/test_container.cpp tests/test_date_guard.cpp)
  target_link_libraries(chobo_tests PRIVATE chobo_core chobo_monocypher chobo_doctest_main)
  target_include_directories(chobo_tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
  target_compile_definitions(chobo_tests PRIVATE CHOBO_TEST_CASES_DIR="${CMAKE_CURRENT_SOURCE_DIR}/tests/cases")
  add_test(NAME unit COMMAND chobo_tests)
  if(CHOBO_WITH_LLAMA)
    # tiny random-weight model + LoRA from tools/testmodel/make_tiny_gguf.py (tests skip without them)
    set(CHOBO_TEST_MODEL_DIR "$ENV{HOME}/chobo-core/testmodel" CACHE PATH "directory of tiny-llama.gguf / tiny-lora.gguf")
    target_sources(chobo_tests PRIVATE tests/test_llm.cpp)
    set_tests_properties(unit PROPERTIES ENVIRONMENT "CHOBO_TEST_MODEL_DIR=${CHOBO_TEST_MODEL_DIR}")
  endif()

  add_executable(chobo_golden tests/golden_runner.cpp)
  target_link_libraries(chobo_golden PRIVATE chobo_core)
  add_test(NAME handwritten_cases COMMAND chobo_golden "${CMAKE_CURRENT_SOURCE_DIR}/tests/cases/dates_handwritten.jsonl"
           "${CMAKE_CURRENT_SOURCE_DIR}/tests/cases/checks_handwritten.jsonl")

  add_executable(chobo_fuzz tests/fuzz_dates.cpp)
  target_link_libraries(chobo_fuzz PRIVATE chobo_core)
  add_test(NAME fuzz_smoke COMMAND chobo_fuzz --seconds 10 --seed 1)

  add_test(NAME no_network_symbols
    COMMAND ${CMAKE_COMMAND} -DLIB=$<TARGET_FILE:chobo> -P "${CMAKE_CURRENT_SOURCE_DIR}/cmake/check_no_network.cmake")
endif()

# ---------------------------------------------------------------- slice 4: SQLite store, ledger, periods
include("${CMAKE_CURRENT_SOURCE_DIR}/src/store/store.cmake")

# ---------------------------------------------------------------- iOS: one static archive for the app
include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/ios.cmake")
