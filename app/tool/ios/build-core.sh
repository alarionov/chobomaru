#!/bin/bash
# Builds the C++ core for iOS and puts it where the Xcode project links it (ios/Flutter/chobo_native.xcconfig):
#   app/ios/native/iphonesimulator/libchobo_ios.a   (preset ios-llama-sim-arm64: Apple-silicon simulator)
#   app/ios/native/iphoneos/libchobo_ios.a          (preset ios-llama-device-arm64: iPhone)
# Each archive is the core + SQLite + Monocypher + llama.cpp/ggml (CPU and Metal), as in the App Store build.
#   CHOBO_THIRD_PARTY_DIR=<dir> app/tool/ios/build-core.sh [sim|device|both]     (default: both)
# <dir> is the folder core/scripts/fetch-third-party.sh filled. JOBS (default 4) sets the compile jobs.
# Needs Xcode (command line tools) and CMake 3.24 or newer. Build folders: core/out/<preset>/ (git-ignored).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
: "${CHOBO_THIRD_PARTY_DIR:?set CHOBO_THIRD_PARTY_DIR to the folder core/scripts/fetch-third-party.sh filled}"
[ -f "$CHOBO_THIRD_PARTY_DIR/nlohmann/json.hpp" ] && [ -d "$CHOBO_THIRD_PARTY_DIR/llama.cpp" ] \
  || { echo "FAILED: $CHOBO_THIRD_PARTY_DIR lacks nlohmann/json.hpp or llama.cpp/ (run core/scripts/fetch-third-party.sh)" >&2; exit 2; }
case "${1:-both}" in
  sim) targets="ios-llama-sim-arm64:iphonesimulator" ;;
  device) targets="ios-llama-device-arm64:iphoneos" ;;
  both) targets="ios-llama-sim-arm64:iphonesimulator ios-llama-device-arm64:iphoneos" ;;
  *) echo "usage: $0 [sim|device|both]" >&2; exit 2 ;;
esac
cd "$root/core"
for t in $targets; do
  preset=${t%%:*} sdk=${t#*:}
  echo "== $preset"
  cmake --preset "$preset" -DCHOBO_THIRD_PARTY_DIR="$CHOBO_THIRD_PARTY_DIR" >/dev/null
  cmake --build "out/$preset" --target chobo_ios -j "${JOBS:-4}"
  mkdir -p "$root/app/ios/native/$sdk"
  cp "out/$preset/libchobo_ios.a" "$root/app/ios/native/$sdk/libchobo_ios.a"
  echo "ok: app/ios/native/$sdk/libchobo_ios.a ($(wc -c < "$root/app/ios/native/$sdk/libchobo_ios.a" | tr -d ' ') bytes)"
done
