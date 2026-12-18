# iOS: the app links ONE static archive into its executable and finds the C ABI with
# DynamicLibrary.process(). libchobo_ios.a = chobo_core + SQLite (+ llama.cpp/ggml with CHOBO_WITH_LLAMA).
# The app's linker flags keep the C ABI: -u _chobo_<fn> for every function (or -force_load) and
# -exported_symbols_list cmake/chobo_exports.apple.txt; with llama also -framework Metal Foundation Accelerate.
# Without -force_load, only the archive members the C ABI reaches are linked (no cpp-httplib: no network code).
# The shared `chobo` target is not used on iOS.
if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
  set(_out "${CMAKE_CURRENT_BINARY_DIR}/libchobo_ios.a")
  set(_libs $<TARGET_FILE:chobo_core>)
  set(_deps chobo_core)
  foreach(t chobo_sqlite chobo_monocypher llama llama-common llama-common-base ggml ggml-base ggml-cpu ggml-metal ggml-blas)
    if(TARGET ${t})
      get_target_property(_type ${t} TYPE)
      if(_type STREQUAL "STATIC_LIBRARY")
        list(APPEND _libs $<TARGET_FILE:${t}>)
        list(APPEND _deps ${t})
      endif()
    endif()
  endforeach()
  add_custom_command(OUTPUT "${_out}"
    COMMAND xcrun libtool -static -no_warning_for_no_symbols -o "${_out}" ${_libs}
    DEPENDS ${_deps}
    COMMENT "Merging the core, SQLite and llama.cpp into libchobo_ios.a" VERBATIM)
  add_custom_target(chobo_ios DEPENDS "${_out}")
endif()
