#!/bin/bash
# Builds the core and its tests for this computer (macOS or Linux) with AddressSanitizer + UBSan (preset
# desktop-cpu-asan) and runs them with ctest.
#   CHOBO_THIRD_PARTY_DIR=<dir> core/scripts/test-host.sh        (JOBS, default 4: compile jobs)
# <dir> is the folder core/scripts/fetch-third-party.sh filled. Build folder: core/out/host-asan/ (git-ignored).
# Uses Ninja when it is on PATH, else Unix Makefiles. On macOS: OpenMP off (Apple's compiler has no libomp), and the
# preset's ELF-only network-symbol test (nm -D) is replaced by the same check on the Mach-O library (nm -u).
# The model tests in tests/test_llm.cpp skip without the tiny test model (CHOBO_TEST_MODEL_DIR); it is generated
# by a tool that is not in this repository.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
core=$(cd "$here/.." && pwd)
: "${CHOBO_THIRD_PARTY_DIR:?set CHOBO_THIRD_PARTY_DIR to the folder core/scripts/fetch-third-party.sh filled}"
B="$core/out/host-asan"
gen=(); command -v ninja >/dev/null || gen=(-G "Unix Makefiles")
extra=(); exclude=()
if [ "$(uname)" = Darwin ]; then extra=(-DGGML_OPENMP=OFF); exclude=(-E '^no_network_symbols$'); fi
cd "$core"
cmake --preset desktop-cpu-asan ${gen[@]+"${gen[@]}"} -B "$B" -DCHOBO_THIRD_PARTY_DIR="$CHOBO_THIRD_PARTY_DIR" ${extra[@]+"${extra[@]}"} >/dev/null
cmake --build "$B" -j "${JOBS:-4}"
export ASAN_OPTIONS=${ASAN_OPTIONS:-abort_on_error=1} UBSAN_OPTIONS=${UBSAN_OPTIONS:-print_stacktrace=1:halt_on_error=1}
(cd "$B" && ctest --output-on-failure ${exclude[@]+"${exclude[@]}"})
if [ "$(uname)" = Darwin ]; then
  lib="$B/libchobo.dylib"
  bad=$(nm -u "$lib" | grep -E '^_(connect|getaddrinfo|gethostbyname|socket|bind|listen|accept|sendto|recvfrom)$' || true)
  [ -z "$bad" ] || { echo "FAILED: network symbols referenced by $lib: $bad" >&2; exit 1; }
  echo "ok: no network symbols in $lib (nm -u)"
fi
echo "OK: core host tests"
