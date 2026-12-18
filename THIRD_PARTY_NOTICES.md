# Third-party notices

Chobomaru Kakeibo's own code is licensed under the Apache License 2.0 (`LICENSE`, `NOTICE`). This file lists the
third-party components the app and the core use, and where their licence texts are. The texts the app shows in
Settings > Licences are in `app/assets/licenses/`.

## Not in this repository

This repository does **not** contain or redistribute any model weights, OCR model files, prebuilt frameworks or
third-party C/C++ sources (apart from the ONNX Runtime headers listed below). They are obtained separately, each
under its own licence:

| Component | What the app uses | Licence | Notes |
|---|---|---|---|
| Language model | Gemma 4 E2B instruction-tuned (`google/gemma-4-E2B-it`), as a quantised GGUF file (`gemma-4-E2B-it-Q4_K_M.gguf`) | Provided by Google under its own licence terms, published on the model's page | Downloaded separately; not in this repository. The in-app notice is `app/assets/licenses/gemma-notice.txt`. The app also loads a LoRA adapter for reading receipts; it is not in this repository either. |
| PP-OCR models (PaddleOCR) | PP-OCRv6_small_det, PP-OCRv6_small_rec, PP-LCNet_x1_0_doc_ori, PP-LCNet_x0_25_textline_ori, converted to ONNX | Apache License 2.0 (Copyright (c) PaddlePaddle Authors) | Not in this repository. Notice: `app/assets/licenses/ppocr-notice.txt` + `apache-2.0.txt`. |
| ONNX Runtime | 1.28.0, static `onnxruntime.xcframework` from the NuGet package Microsoft.ML.OnnxRuntime (`app/ios-ocr/fetch-ort.sh`) | MIT (Copyright (c) Microsoft Corporation) | The framework is fetched, not committed. Its C/C++ API headers are in `app/ios-ocr/ChoboOcrKit/Sources/CChoboOrt/ort/` (MIT, unchanged headers). Licence: `app/assets/licenses/onnxruntime-mit.txt`. ONNX Runtime ships its own third-party notices with the package. |
| llama.cpp and ggml | tag b13132 (commit 756aea708a097e27c1aa437c4f1a2059c592ab8a) | MIT (Copyright (c) 2023-2026 The ggml authors) | Linked into the core. Licence: `app/assets/licenses/llama-cpp-mit.txt`. Pinned in `core/THIRD_PARTY.md`. |
| nlohmann/json | 3.12.0 (and llama.cpp's patched copy of 3.12.0) | MIT (Copyright (c) 2013-2025 Niels Lohmann) | Licence: `app/assets/licenses/nlohmann-json-mit.txt`. |
| SQLite | 3.55.0 amalgamation | Public domain | Licence statement: `app/assets/licenses/sqlite.txt`. |
| Monocypher | 4.0.3 | Dual: CC0-1.0 or BSD-2-Clause | Used for the password-protected export. Licence: `app/assets/licenses/monocypher.txt`. |
| Flutter SDK and engine | Flutter (the app is a Flutter app) | BSD-3-Clause (Copyright 2014 The Flutter Authors) | Not in this repository. The Flutter licence page in the app lists the engine's own third-party licences. |

Versions and sha256 hashes of the core's third-party sources are in `core/THIRD_PARTY.md`.

## Data in this repository

| Item | Licence |
|---|---|
| `core/data/unicode/ucd.txt`, `core/src/unicode/nfc_canon.inc`, `core/src/store/casefold_table.inc` (generated from Unicode Character Database data, Unicode 15.0.0, via Python's `unicodedata`) | Unicode License v3 (`app/assets/licenses/unicode-3.0.txt`) |
| Test receipts, fixture images and screenshots under `app/test/` and `app/integration_test/assets/` | Invented content made for this project (code-drawn or synthetic); no real receipts |

## Dart and Flutter packages (direct dependencies)

Versions are from `app/pubspec.lock`. Licences are those in each package's LICENSE file for that version. Flutter's
licence page in the app lists every package, including transitive ones.

| Package | Version | Licence |
|---|---|---|
| material_ui | 1.13.0 | BSD-3-Clause |
| ffi | 2.2.0 | BSD-3-Clause |
| image_picker | 1.2.4 | BSD-3-Clause (its LICENSE also includes aFileChooser under the Apache License 2.0) |
| path_provider | 2.1.6 | BSD-3-Clause |
| archive | 4.7.1 | MIT |
| crypto | 3.0.8 | BSD-3-Clause |
| fl_chart | 1.3.2 | MIT |
| intl | 0.20.3 | BSD-3-Clause |
| cupertino_icons | 1.0.9 | MIT |
| file_picker | 13.6.1 | MIT |
| flutter_lints (dev only) | 6.0.0 | BSD-3-Clause |

## Build and test tools (not shipped)

| Tool | Licence |
|---|---|
| doctest 2.5.3 (core tests) | MIT |
| nanobind 3.1.0 (Python bindings for tests) | BSD-3-Clause |
| numpy 2.3.5 (generates the tiny test model) | BSD-3-Clause |
| CMake, Ninja | their own licences (see the packages) |
