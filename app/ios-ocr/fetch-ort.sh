#!/bin/bash
# Fetches ONNX Runtime 1.28.0 for iOS (static onnxruntime.xcframework: device, simulator, catalyst)
# from the official NuGet package Microsoft.ML.OnnxRuntime, checks its SHA-512 against the value
# nuget.org publishes, and unpacks it to ChoboOcrKit/Frameworks/. MIT licence (LICENSE is copied too).
# 1.28.0 on purpose: from 1.29 the onnxruntime-c podspec adds Network/Security/SystemConfiguration
# (presumably the 1DS telemetry client seen on Android); 1.28.0 links no network API at all.
set -euo pipefail
cd "$(dirname "$0")"
V=1.28.0
SHA512_B64="2X2D0DH6dEzWfath6I3uzItsPBGxqYlRsPz3OFK7S9Tfk10McWdKGegNjT8KmOAtkSno3yTF9eo43mDvn9salw=="
OUT=ChoboOcrKit/Frameworks
[ -d "$OUT/onnxruntime.xcframework" ] && { echo "already there: $OUT/onnxruntime.xcframework"; exit 0; }
T=$(mktemp -d "${TMPDIR:-/tmp}/ort.XXXXXX"); trap 'rm -rf "$T"' EXIT
curl -fsSL -o "$T/ort.nupkg" "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$V/microsoft.ml.onnxruntime.$V.nupkg"
got=$(openssl dgst -sha512 -binary "$T/ort.nupkg" | base64)
[ "$got" = "$SHA512_B64" ] || { echo "SHA-512 mismatch: $got" >&2; exit 1; }
(cd "$T" && unzip -q ort.nupkg runtimes/ios/native/onnxruntime.xcframework.zip LICENSE ThirdPartyNotices.txt \
   && unzip -q runtimes/ios/native/onnxruntime.xcframework.zip)
mkdir -p "$OUT"
mv "$T/onnxruntime.xcframework" "$OUT/"
cp "$T/LICENSE" "$OUT/onnxruntime.LICENSE"; cp "$T/ThirdPartyNotices.txt" "$OUT/onnxruntime.ThirdPartyNotices.txt"
echo "ok: $OUT/onnxruntime.xcframework (ORT $V)"
