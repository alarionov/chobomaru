#!/bin/bash
# Puts the four PP-OCR ONNX models the app reads into app/assets/ocr/ (git-ignored: never committed) and checks each
# sha256. They are PaddlePaddle's own ONNX exports (Apache License 2.0), pinned to a commit of each Hugging Face
# repository PaddlePaddle/<name>_onnx (file inference.onnx). The character list PP-OCRv6_small_rec.chars.txt is in
# the repository already.
#   app/tool/ios/fetch-ocr-models.sh                download (needs curl)
#   app/tool/ios/fetch-ocr-models.sh --from <dir>   copy from a folder that already has the four <name>.onnx files
# Without these files the app still builds and runs; its PP-OCR reader then reports that it cannot start.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(cd "$here/../.." && pwd)/assets/ocr
from=""
if [ "${1:-}" = --from ]; then from=${2:?usage: $0 [--from <dir>]}; fi
sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
# name  repository commit  sha256 of the file
models="PP-OCRv6_small_det 28fe5895c24fd108c19eb3e8479f4ab385fbfc62 d73e0058b7a8086bbd57f3d10b8bcd4ff95363f67e06e2762b5e814fe9c9410e
PP-OCRv6_small_rec b8f84f0b80c529de40b4fbb3544b84fa7233a513 5435fd747c9e0efe15a96d0b378d5bd157e9492ed8fd80edf08f30d02fa24634
PP-LCNet_x1_0_doc_ori 7330ab7039123e46af2dc03154b9969aa412c61d af9a0a4f317ff0709ce752067807f819cb15d883f8ecad89f28df1c6ee2d9c92
PP-LCNet_x0_25_textline_ori aea1f18d97338aaf84b463f90192f2820524a00a 94a6a0a0425f2b5f08b5df72086f2d72abe40f1d22f6d12d2cd83674f11f2ff3"
mkdir -p "$out"
while read -r name commit sha; do
  dst="$out/$name.onnx"
  if [ ! -f "$dst" ] || [ "$(sha256 "$dst")" != "$sha" ]; then
    if [ -n "$from" ]; then cp "$from/$name.onnx" "$dst.tmp"
    else curl -fsSL -o "$dst.tmp" "https://huggingface.co/PaddlePaddle/${name}_onnx/resolve/$commit/inference.onnx"; fi
    got=$(sha256 "$dst.tmp")
    [ "$got" = "$sha" ] || { rm -f "$dst.tmp"; echo "MISMATCH: $name.onnx sha256 $got, expected $sha" >&2; exit 1; }
    mv "$dst.tmp" "$dst"
  fi
  echo "ok: assets/ocr/$name.onnx sha256 $sha"
done <<< "$models"
[ -f "$out/PP-OCRv6_small_rec.chars.txt" ] || { echo "MISSING: assets/ocr/PP-OCRv6_small_rec.chars.txt (part of the repository)" >&2; exit 1; }
echo "OK: PP-OCR models in $out"
