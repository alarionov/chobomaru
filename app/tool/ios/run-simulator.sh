#!/bin/bash
# Builds the app for the iOS Simulator (debug, no signing), installs it on a simulator and launches it once.
#   app/tool/ios/run-simulator.sh [--model <gguf>] [--adapter <gguf>] [--udid <simulator udid>]
# Without --udid it creates a simulator named "chobomaru-dev" (the newest iPhone device type and iOS runtime Xcode
# has) and leaves it booted; delete it later with `xcrun simctl delete chobomaru-dev`.
# --model copies a GGUF into the app's Documents/models/ as gemma-4-E2B-it-Q4_K_M.gguf (the name the app looks
# for); --adapter copies an optional LoRA add-on as adapter.gguf. Without a model the app runs (book, manual entry,
# summary, export, OCR) and the model features say that no model is installed.
# Before: app/tool/ios/build-core.sh sim and app/ios-ocr/fetch-ort.sh. Run from anywhere; writes build/ in app/.
# Writes a screenshot of the first screen to app/build/simulator-first-launch.png.
set -euo pipefail
export FLUTTER_SUPPRESS_ANALYTICS=true
here=$(cd "$(dirname "$0")" && pwd)
app=$(cd "$here/../.." && pwd)
model="" adapter="" udid=""
while [ $# -gt 0 ]; do
  case "$1" in
    --model) model=$2; shift 2 ;;
    --adapter) adapter=$2; shift 2 ;;
    --udid) udid=$2; shift 2 ;;
    *) echo "usage: $0 [--model <gguf>] [--adapter <gguf>] [--udid <udid>]" >&2; exit 2 ;;
  esac
done
for f in "$app/ios/native/iphonesimulator/libchobo_ios.a" "$app/ios-ocr/ChoboOcrKit/Frameworks/onnxruntime.xcframework"; do
  [ -e "$f" ] || { echo "FAILED: $f missing (see app/README.md: build the core, fetch ONNX Runtime)" >&2; exit 2; }
done
for f in "$model" "$adapter"; do [ -z "$f" ] || [ -f "$f" ] || { echo "FAILED: $f is not a file" >&2; exit 2; }; done

cd "$app"
flutter --suppress-analytics build ios --simulator --debug
APP_DIR=build/ios/iphonesimulator/Runner.app
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_DIR/Info.plist")

if [ -z "$udid" ]; then
  # the newest iOS runtime, and the newest iPhone it supports (simctl lists device types newest first)
  rt=$(xcrun simctl list runtimes available | sed -n 's/^iOS .* - \(com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]*\)$/\1/p' | tail -1)
  [ -n "$rt" ] || { echo "FAILED: no iOS simulator runtime (Xcode > Settings > Components)" >&2; exit 1; }
  for dtype in $(xcrun simctl list devicetypes | sed -n 's/^iPhone .* (\(com\.apple\.CoreSimulator\.SimDeviceType\.[^)]*\))$/\1/p'); do
    udid=$(xcrun simctl create chobomaru-dev "$dtype" "$rt" 2>/dev/null) && break
  done
  [ -n "$udid" ] || { echo "FAILED: could not create an iPhone simulator for $rt" >&2; exit 1; }
  echo "created simulator chobomaru-dev $udid ($dtype, $rt)"
fi
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$APP_DIR"
if [ -n "$model$adapter" ]; then
  data=$(xcrun simctl get_app_container "$udid" "$BUNDLE" data)
  mkdir -p "$data/Documents/models"
  [ -z "$model" ] || cp "$model" "$data/Documents/models/gemma-4-E2B-it-Q4_K_M.gguf"
  [ -z "$adapter" ] || cp "$adapter" "$data/Documents/models/adapter.gguf"
  echo "model files placed in $data/Documents/models"
fi
xcrun simctl launch "$udid" "$BUNDLE"
sleep 8
xcrun simctl io "$udid" screenshot build/simulator-first-launch.png >/dev/null
echo "OK: $BUNDLE running on simulator $udid; screenshot app/build/simulator-first-launch.png"
