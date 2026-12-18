# Toolchain wrapper for the android-* presets: the NDK location comes from the cache variable
# CHOBO_ANDROID_NDK (e.g. -DCHOBO_ANDROID_NDK=C:/Android/Sdk/ndk/28.1.13356709), else from the
# environment (ANDROID_NDK_HOME, ANDROID_NDK_ROOT). Works with Windows and POSIX paths.
if(NOT CHOBO_ANDROID_NDK)
  if(DEFINED ENV{ANDROID_NDK_HOME})
    set(CHOBO_ANDROID_NDK "$ENV{ANDROID_NDK_HOME}")
  elseif(DEFINED ENV{ANDROID_NDK_ROOT})
    set(CHOBO_ANDROID_NDK "$ENV{ANDROID_NDK_ROOT}")
  endif()
endif()
if(NOT CHOBO_ANDROID_NDK)
  message(FATAL_ERROR "Set -DCHOBO_ANDROID_NDK=<NDK dir> (r28 or later), or ANDROID_NDK_HOME")
endif()
file(TO_CMAKE_PATH "${CHOBO_ANDROID_NDK}" CHOBO_ANDROID_NDK)
set(CHOBO_ANDROID_NDK "${CHOBO_ANDROID_NDK}" CACHE PATH "Android NDK directory" FORCE)
# try_compile projects re-read the toolchain file: pass the variable on
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES CHOBO_ANDROID_NDK)
include("${CHOBO_ANDROID_NDK}/build/cmake/android.toolchain.cmake")
