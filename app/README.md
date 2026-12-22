# Chobomaru Kakeibo: the iOS app

The Flutter app of Chobomaru Kakeibo (App Store: https://apps.apple.com/jp/app/id6846636865, website:
https://chobomaru.kmgn.ai). It reads a receipt photo in two steps, both on the phone: OCR (PP-OCR on ONNX Runtime,
with Apple Vision as the second reader) and then the language model (Gemma 4 E2B in llama.cpp, inside the C++ core in
`../core`). The result goes into the household book (SQLite, in the core).

This file explains how to build it from a clean checkout. Everything below was run on a clean copy of this
repository (no git metadata, no private files) on the versions listed.

## What you need

| Tool | Version used | Notes |
|---|---|---|
| Mac | Apple silicon, macOS 26.5 | The simulator core is built for arm64 only. |
| Xcode | 27.2 (with the iOS 27.2 simulator runtime) | Command line tools selected (`xcode-select`). |
| Flutter | 3.50.3 stable (Dart 3.14.3) | `pubspec.lock` pins the packages. |
| CMake | 4.5.1 (3.24 or newer works with the presets) | Ninja is optional. |
| git, curl, unzip | as shipped with macOS | Only for the fetch scripts. |

No CocoaPods: the Flutter plugins come in through Swift Package Manager.

Minimum iOS: the App Store version needs iOS 26.4 (it gets its model through Apple-hosted asset packs). A build
from this repository (the default "dev" variant) targets iOS 18.0. The language model only loads on iPhones with
at least 5 GB of memory (6 GB models and up, `lib/app/model_files.dart`); the simulator always has enough.

## 1. Third-party sources (once)

```
core/scripts/fetch-third-party.sh ~/chobomaru-third-party
export CHOBO_THIRD_PARTY_DIR=~/chobomaru-third-party
```

It downloads doctest 2.5.3, nlohmann/json 3.12.0, llama.cpp b13132, SQLite 3.55.0 and Monocypher 4.0.3 and checks
the hashes in `core/THIRD_PARTY.md` (`--verify <dir>` checks an existing folder without downloading).

## 2. App tests

```
cd app
flutter pub get
flutter test
```

Expected on macOS: about 1,400 tests pass and about 80 are skipped, each with its reason:
- tests whose subject is a private build, upload or simulator script, or a working note, that is not in this
  repository ("not in the public repository (held back): ...");
- text-layout tests that measure real Japanese text widths: they need Noto Sans JP. Set
  `CHOBO_JP_FONT=<path to NotoSansJP-VF.ttf>` to run them (on Windows the system copy is found by itself);
- pixel comparisons recorded on Windows (the ReceiptView golden images and the launch picture): other hosts render
  a few per cent of the pixels differently.

`test/policy/public_checkout_test.dart` checks what this repository may contain (no machine paths, addresses,
credentials, team ids, model or signing files, hold-out cases or real receipts; references to missing files only
from the reviewed list `test/policy/public_refs_allowlist.txt`).

## 3. Core tests (optional)

```
core/scripts/test-host.sh
```

Builds the core with AddressSanitizer and UBSan in `core/out/host-asan/` and runs its tests with ctest (about 6
minutes on an M1 Max). The model tests skip: they need a tiny generated test model whose generator is not in this
repository.

## 4. The core for iOS

```
app/tool/ios/build-core.sh sim        # or: device, both (default)
```

Builds `libchobo_ios.a` (core + SQLite + Monocypher + llama.cpp with Metal) with the CMake presets
`ios-llama-sim-arm64` / `ios-llama-device-arm64` and copies it to `app/ios/native/<sdk>/`, where the Xcode project
links it (`ios/Flutter/chobo_native.xcconfig`).

## 5. ONNX Runtime and the OCR models

```
app/ios-ocr/fetch-ort.sh                    # ONNX Runtime 1.28.0 for iOS, from the official NuGet package
app/tool/ios/fetch-ocr-models.sh            # optional: the four PP-OCR ONNX models into app/assets/ocr/
```

`fetch-ort.sh` checks the package's SHA-512 against nuget.org's. `fetch-ocr-models.sh` takes PaddlePaddle's own
ONNX exports from Hugging Face (repositories `PaddlePaddle/PP-OCRv6_small_det_onnx`, `PP-OCRv6_small_rec_onnx`,
`PP-LCNet_x1_0_doc_ori_onnx`, `PP-LCNet_x0_25_textline_ori_onnx`; Apache License 2.0), pinned to a commit and
checked by sha256. Without them the app builds and runs, and the PP-OCR reader reports that it cannot start;
`--dart-define=CHOBO_OCR_ENGINE=vision` makes Apple Vision the reader instead (a developer option, not what the App
Store version uses).

## 6. Run it in the iOS Simulator

```
app/tool/ios/run-simulator.sh                       # no model
app/tool/ios/run-simulator.sh --model <file.gguf>   # with the language model
```

It builds the app for the simulator (debug, no signing), creates a simulator "chobomaru-dev" (newest iPhone and
iOS runtime), installs and launches the app and saves a screenshot to `app/build/simulator-first-launch.png`.
`flutter run` from `app/` works as well once steps 4 and 5 are done.

## The language model

The app looks for `Documents/models/gemma-4-E2B-it-Q4_K_M.gguf`, and optionally `Documents/models/adapter.gguf`.

- Model: Gemma 4 E2B, instruction-tuned (`google/gemma-4-E2B-it` on Hugging Face, Apache License 2.0 according to
  its model card), quantised to Q4_K_M in GGUF format. The App Store version pins one such file (3,106,738,272
  bytes, sha256 in `lib/app/model_files.dart`). You can make a Q4_K_M GGUF from the upstream weights with llama.cpp
  b13132 (`convert_hf_to_gguf.py`, then `llama-quantize ... Q4_K_M`); a dev build loads any GGUF placed under that
  name, but the in-app "Import from Files" accepts only the pinned file.
- The pinned file is published as
  [alarionov/chobomaru-gemma-4-e2b-it-q4km-gguf](https://huggingface.co/alarionov/chobomaru-gemma-4-e2b-it-q4km-gguf) (an unchanged copy of
  Unsloth's Q4_K_M GGUF). The smaller reduced-vocabulary model prepared for app version 1.0.1 is
  [alarionov/chobomaru-gemma-4-e2b-it-w5-gguf](https://huggingface.co/alarionov/chobomaru-gemma-4-e2b-it-w5-gguf); this source tree (version 1.0)
  does not pin it.
- Add-on: the App Store version also loads a small LoRA adapter trained for reading receipts, published as
  [alarionov/chobomaru-receipt-lora](https://huggingface.co/alarionov/chobomaru-receipt-lora) (`v3b-clean-1-lora-f16.gguf`; place it as
  `adapter.gguf`). Without it the base model reads the receipts, less well.
- OCR models: unchanged copies of the PP-OCR files the app uses are also at
  [alarionov/chobomaru-ppocr-onnx](https://huggingface.co/alarionov/chobomaru-ppocr-onnx); `tool/ios/fetch-ocr-models.sh` fetches them from
  PaddlePaddle's own repositories.
- Simulator: `run-simulator.sh --model` places the file. iPhone (dev build): the app shares its Documents folder
  with Finder (Finder > your iPhone > Files); copy a folder `models` holding the file there. This route was not
  tested for this README.

Without the model the app still works as a household book: manual entries, the book, summaries and budgets,
categories and rules, CSV and password-protected export and import, and taking or picking receipt photos with OCR.
Reading the fields of a receipt and the chat need the model.

## Your own iPhone

Create `app/ios/Flutter/team.xcconfig` (git-ignored) with your signing team and a bundle id of your own:

```
DEVELOPMENT_TEAM = <your 10-character team id>
CHOBO_BUNDLE_ID = <your bundle id, e.g. com.example.chobomaru>
```

Then build the device core (`app/tool/ios/build-core.sh device`) and `flutter run -d <your iPhone>` from `app/`, or
open `app/ios/Runner.xcworkspace` in Xcode. Xcode's automatic signing makes the profile.

## Build variants

| Variant | How | Who can build it |
|---|---|---|
| dev (default) | plain `flutter build` / `flutter run` | anyone; your bundle id, iOS 18.0, developer settings visible |
| store, model inside the app | `--dart-define=CHOBO_STORE=true` and `CHOBO_STORE_BUILD=YES` in the environment | the publisher: the Runner phase "Check store bundle id" ties it to the bundle id `ai.kmgn.chobomaru` |
| store, asset packs (the App Store version) | additionally `--dart-define=CHOBO_MODEL_DELIVERY=packs` and `CHOBO_PACKS_BUILD=YES` | the publisher: the model comes as Apple-hosted asset packs of the publisher's App Store Connect account; iOS 26.4 |

The subscription (product `ai.kmgn.chobomaru.monthly`) exists only in the publisher's account. A dev build shows no
paywall; `ios/Runner/Chobomaru.storekit` is the local StoreKit configuration the `StoreJourneys` scheme uses for
tests.

## Other notes

- `integration_test/`: simulator journeys. Most of them need the private scripts that drive them, test images or
  the model, and are not part of the check above.
- `docs/platform-contract.md` (Dart and iOS interface), `docs/export-crypto.md` (export encryption),
  `docs/view-spec.md`; the core's own documents are in `../core/docs/`.
- `android/` is the first proof of concept for Android. It is not maintained and not built.
- Privacy: the app opens no network connection of its own. The App Store version lets iOS download the model
  packs; the Terms and Privacy links open the website in the browser.
- Test images are invented (drawn by code or synthetic). Never put real receipt photos into this repository.
