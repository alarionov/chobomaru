# chobo_poc

This is the first proof-of-concept app. You pick receipt photos, and the phone reads each one in two steps:
1. OCR with PP-OCRv6.
2. `chobo_extract` with Gemma 4 E2B.

The result screen shows the fields, the items, the checks, the decision and the timings. Every receipt is also saved as a data-set folder. Everything runs on the device, and the release build has no network permission.

- The platform interface (Dart ↔ Android/iOS), the folder layout and the dart-defines are in [docs/platform-contract.md](docs/platform-contract.md).
- iOS (`ios/`) is maintained separately on the Mac.

## Build (Android)

Prerequisites:
- Flutter 3.50.
- The Android SDK with platform 36.1, NDK 28.2 and CMake 3.31.
- The android-36 platform is not needed: `android/build.gradle.kts` redirects every plugin's compileSdk to android-36.1.

Steps:
1. Build the core for each ABI (`x86_64`, `arm64-v8a`) with static libc++, using `core/tools/android`: `build-core-full.bat <abi> c++_static`.
   - Static libc++ is needed because a `libc++_shared.so` in the core would clash with OpenCV's copy.
2. Run `tools/copy-core-libs.sh`. It copies each `libchobo.so` into `android/app/src/main/jniLibs/<abi>/`.
3. Run `tools/copy-ocr-assets.sh`. It copies the five PP-OCR model files (38 MB) from `<models dir>/ocr` into `assets/ocr/`.
4. Build the APK:
   - Emulator: `flutter build apk --debug --target-platform android-x64`.
   - Release: `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64`. This produces `app-arm64-v8a-release.apk` (phone) and `app-x86_64-release.apk` (emulator). Both are signed with the debug key and run without a cable.
   - Do not run Gradle builds while the emulator is up on a 32 GB host: free memory drops below 3 GB.

## Put the model on the device

The model is not in the APK. The app looks for `<root>/models/gemma-4-E2B-it-Q4_K_M.gguf` (3,106,738,272 bytes). On Android, `<root>` is `/sdcard/Android/data/dev.chobo.chobo_poc/files`.

The adapter is optional: put it at `<root>/models/adapter.gguf`. If that file is absent, the base model runs.

**Start the app once before pushing the model.** The app must create `files/models` itself. If adb creates the folder first, `shell` owns it and the app cannot see the file.

```
adb install -r app-release.apk
adb shell am start -n dev.chobo.chobo_poc/.MainActivity      # creates files/models
adb push gemma-4-E2B-it-Q4_K_M.gguf /sdcard/Android/data/dev.chobo.chobo_poc/files/models/
```

Then tap **Re-check**, then **Load model**.

## Pull the data set

You can export a zip with **Export data set**, or pull the folder directly:

```
adb pull /sdcard/Android/data/dev.chobo.chobo_poc/files/dataset ./dataset
adb pull /sdcard/Android/data/dev.chobo.chobo_poc/files/dataset-export-<UTC>Z.zip .
```

Each receipt gets its own folder, `dataset/<UTC>-<sha8>/`, holding:
- `original.*`
- `ocr-<engine>.json`
- `request.json`
- `result.json`
- `model_raw.txt`
- `meta.json`

`dataset/stats.json` summarises all the receipts.

The household book is kept separately in `<root>/book/`: `book.sqlite`, plus the `backup-<UTC>Z.sqlite` files made by the Book page's Backup button. It is not part of the data-set export, and in the PoC it is test data (provisional schema). To pull it: `adb pull /sdcard/Android/data/dev.chobo.chobo_poc/files/book ./book`.

To build without the data-set module, pass `--dart-define=CHOBO_DATASET=false`.

## Privacy

- **No network.** ONNX Runtime Android ships Microsoft telemetry. To block it:
  - the manifest removes ORT's telemetry provider and its INTERNET and ACCESS_NETWORK_STATE permissions;
  - the code calls `setTelemetry(false)`.

  Only debug builds have INTERNET, which Flutter adds for the tool connection.
- **Synthetic test images only.** Never put real receipt photos into the repo.
