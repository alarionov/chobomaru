# chobo_poc platform contract (Dart ↔ Android / iOS)

**Design driver (owner):** "easy by default for a happy path or users who do not care about details much; easy and
flexible to switch to itemization in cases when it's important." Every UI choice follows it:
- The default path is the "To review" list → Approve green / Approve all, with only total and main category in view.
  Itemised content, tax tables and check details appear only when the user opens a receipt (one tap).
- Per-item categories are one tap per item (chip → picker); no mode switch or setting is needed first.
- A receipt whose items all share the main category never mentions "split"; the word and the split preview appear
  only once the user has made items differ.
- A user who never opens a receipt still gets a correct book by totals.
- Nothing is saved without a user action (Save, or a bulk approve).

Standing rules: one kind of content per screen; no hidden gesture as the only way to do something; a visible
keyboard-down bar on every text field; OS permissions off by default (camera only, just in time); no network, and
no cloud / upload / sync imagery or wording; a large or hard-to-recover deletion is always its own explicit action.

Status: 2026-12-12, v5 + step 2 (scan flow: queue, review screen, not-a-receipt gate, section 4b). The app keeps user data in exactly three directories:
- `<root>/models` and `<root>/dataset`: iOS marks both as excluded from backup.
- `<root>/book`: the household book, section 8. The PoC book is test data with a provisional schema and may be reset by an update.

Saved prompt states go to `<root>/models/states`. The book is never stored inside dataset/ (which gets exported) or models/. The Dart code in lib/ is platform-neutral. Each platform supplies only what this page lists. If you change anything here, change this file in the same commit.

## 1. Core library (FFI, lib/core/chobo_ffi.dart)
- Loading: `Platform.isIOS ? DynamicLibrary.process() : DynamicLibrary.open('libchobo.so')`.
  - iOS: the core is linked statically into the Runner (see apps/chobo_trial core-patches/0002-ios-static-core.patch). Every `chobo_*` symbol must survive dead-stripping. Use `-force_load` or an exported-symbols list.
  - Android: `android/app/src/main/jniLibs/<abi>/libchobo.so`, built with **static libc++** (`build-core-full.bat <abi> c++_static`), copied by `tools/copy-core-libs.sh`.
- The core must be built with `CHOBO_WITH_LLAMA=ON`.
- Functions used by the Dart code:
  - chobo_version, chobo_spec_hash, chobo_open, chobo_close;
  - chobo_model_load, chobo_model_unload, chobo_extract, chobo_cancel, chobo_metrics;
  - chobo_last_error, chobo_free;
  - chobo_store_open, chobo_store_close, chobo_store_op, chobo_ledger_apply, chobo_ledger_decide, chobo_ledger_period (pass 2);
  - chobo_chat_turn (pass 3, Chat tab; looked up on first use). Sent as `{"request": <OpenAI-style body with the app's household tools>, "mode": "chat"}` (lib/chat/chat_tools.dart). The token callback is a `NativeCallable.isolateLocal` on the engine isolate (the core calls it on the calling thread, inside the blocking call); pieces go to the UI isolate over the SendPort as they arrive.
- Threading: one background isolate owns the `chobo_t` and the `chobo_store_t` (lib/core/engine.dart; the store calls take their own `chobo_store_t*`, not `chobo_t*`, and run on that same isolate, so the handle is used from one thread only). `chobo_cancel` is called from the UI isolate with the handle's address.
- `chobo_open` config: `{"threads": 4}`.
- `chobo_model_load` JSON: `{"model": <path>, "adapter"?: <path>, "n_threads", "n_ctx", "n_gpu_layers", "load_mode": "mmap", "state_dir": "<root>/models/states"}`.
  - Settings > Developer (pass 3). Defaults: real iPhone n_gpu_layers **-1** (Metal; 20 tok/s vs 8 on CPU) / n_threads 2 / n_ctx 4096; iOS simulator always 0, even over settings.json (Metal aborts there; detected by chobo/sys `deviceState.simulator` or `SIMULATOR_DEVICE_NAME`) / 2 / 4096; Android 0 / 4 / 8192. Values saved in settings.json (section 3b) win.
  - The switch "Use graphics chip (Metal)" (iOS; Android shows "GPU offload (ignored on this device)") sends -1 when on and 0 when off. The advanced n_gpu_layers field (accepts a minus sign) overrides the switch with any value -1..999; n_threads / n_ctx take positive integers. Fields are validated on submit / save, never while an IME composition is open. Changes apply at the next load.
  - **Auto-load:** at launch, if the model file is present, Dart starts chobo_model_load in the background with these settings and the sha256 cache (no re-hash; bundled store build: the pinned `model_sha256` / `adapter_sha256` of lib/app/model_files.dart, no size/mtime, no cache), then the prefix state below.
  - **Model gate (2026-12-13):** never when chobo/sys `memory.physical` (ProcessInfo.physicalMemory) is below `kMinPhysicalMemory` (5.0e9 bytes; unknown = allowed), nor after a remembered failed load: `<application support>/model-load.json` is `{"state":"loading"}` during a load (still there at the next launch = killed during the load) and `{"state":"failed","reason"}` after a failed one (or level-3 memory pressure during the load). No automatic retry; Scan and Settings say it in one sentence; Settings "Try again" forgets it and loads once. A good load removes the file.
  - **Footprint line:** after a load, `POC footprint: {phys_footprint, phys_footprint_before_load, growth, available, limit_hint, physical, bundled}` in the device log. Book, Summary and manual entry do not wait; Scan and Chat show "Loading model…" with the elapsed time.
  - **CPU fallback:** if a load with n_gpu_layers ≠ 0 fails, Dart retries once with 0, shows "Graphics chip failed; using CPU", and records `gpu_fallback: true`, `gpu_error`, `n_gpu_layers_requested` in the load info and in meta.json `load_settings`.
  - `n_gpu_layers` (-1..999, -1 = all) is read by the iOS core patch. The Android core ignores unknown keys (ModelConfig::from_json reads only the keys it knows), so Dart always sends it.
- **Prompt prefix reuse.** After a successful load, Dart calls `chobo_mode_prepare({"mode":"extract", "state_file"?: "<root>/models/states/extract.state"})`.
  - `state_file` is passed when the file exists, the model hash cache did not change, and `extract.state.identity` (what the saved state was built from: the core's version JSON, spec hash, llama build, model and add-on sha256) is absent or equal to this load's. The core imports it, or refuses on a model / adapter / prefix / llama-build mismatch and rebuilds WITHOUT an error (pass15g).
  - After a prepare with `state_file`, Dart reads `chobo_metrics` `states.extract.file`: the imported path = imported; anything else ("" after a rebuild) = refused.
  - When the file was absent, stale, refused, or the model changed, Dart then calls `chobo_mode_state_export("extract", <same path>)` and writes the identity file (deleted first, written after the export). So a stale state is rebuilt once and the next launch imports it. The chat prefix (`chat.state` + `.key`) applies the same metrics check (`states.chat.file`).
  - The saved prefix is restored at the start of every extract. This is needed because plain KV reuse fails after a request longer than Gemma's 512-token sliding window, which caused cached_tokens 0 on most receipts.
- `chobo_memory_pressure(level)` runs on the engine isolate, driven by `memoryWarning` (section 2b).
- `chobo_extract(lines, opts)`:
  - `lines` = list of OCR line texts in reading order (strings);
  - `opts` = `{"today": "YYYY-MM-DD", "format": "fenced" | "bare"}`: the local date of processing and the output format (core docs/llm-runtime.md "Extract output format").
  - `format` is `"bare"` (compact JSON from the first token, no thought channel, no fence) exactly when an adapter is configured and applied: `<root>/models/adapter.gguf` exists and the last model load reported its `adapter_sha256` (core metrics). Otherwise it is `"fenced"` (the core default), including when the adapter failed to load. Reason: the students write their whole answer twice under fenced (1379 vs 651 tokens on 5 receipts, identical results); bare is not a drop-in for the base model (accepts 3 → 1 of 5).
  - The Developer override `extract_format` in settings.json (section 3b) replaces that choice.

## 2. OCR platform channel
Channel name: **`chobo/ocr`** (MethodChannel, standard codec). All work runs off the platform main thread. Results are delivered on the main thread.

| method | arguments | returns |
|---|---|---|
| `init` | `{modelDir: String, threads: int}` | Map `{ok: true, engines: [String], models?: Map}` |
| `ocr` | `{path: String, engine: String, straightenDir?: String}` | **String** of JSON (below) |
| `close` | none | null |

- `modelDir` is a writable directory: `<application support>/ocr`. Dart has already copied the bundled PP-OCR files there: PP-OCRv6_small_det.onnx, PP-OCRv6_small_rec.onnx, PP-OCRv6_small_rec.chars.txt, PP-LCNet_x1_0_doc_ori.onnx and PP-LCNet_x0_25_textline_ori.onnx, from Flutter assets `assets/ocr/` (38 MB, Apache 2.0).
- `engines`:
  - `"ppocr"`: PP-OCRv6, both platforms, same parameters as receipts-tool/src/receipts_tool/ocr.py.
  - `"vision"`: Apple Vision, iOS only. List it only if it works.
- The first engine the app uses for the model is `--dart-define=CHOBO_OCR_ENGINE` (default `ppocr`). Every other engine in `engines` is also run, for the data set only.
- `ocr` result JSON:
  ```
  {"engine": "ppocr" | "vision",
   "ms": <number, wall time of the OCR call>,
   "image_size": [w, h]           // of the upright image (EXIF orientation applied first)
   "lines": [{"text": String, "box": [x0, y0, x1, y1] (int pixels, upright image), "conf": 0..1,
              ...engine extras: Android ppocr adds poly, score, det_score; both the iPhone and Android OCR set row
              (ReadingOrder.swift `readingOrder` is the port of PpOcr.kt `readingOrder`)}],
   "detail": {...}}               // engine-specific: ppocr = receipts-tool ocr_format 1 minus "lines"
  ```
  Lines are in reading order: top to bottom, left to right within a row.
- **Straightened receipts (iOS ppocr, 2026-12-13; Android: TODO in PpOcr.kt).** After detection the engine takes the
  median axis angle of the long text boxes (no clamp; = eval/experiments/ocr-orientation `orient/geom.py`). Beyond
  5 deg it turns the image back by it, crops to the text boxes + 3 median box heights, runs the page classifier and
  detection once more and reads that image. The result then has
  `"straightened": {"path": <JPEG of the straightened image, in straightenDir or <tmp>/chobo-ocr>, "angle_deg",
  "image_size", "crop", "canvas", "margin", "long_boxes", "doc_rotation_after", "added_ms"}`, and `image_size`,
  `box` and `poly` are in THAT image (not the photo). The app keeps it as the receipt's photo (data-set original,
  working copy, kept photo; through gpsFreeImage) and deletes the file (AppModel._adoptStraightened). Within 5 deg:
  no `straightened`, nothing changes. `detail.preprocess` always has `line_axis_deg` and `line_axis_long_boxes`.
- Errors: `PlatformException` with code `bad_args`, `not_initialized`, `unsupported_engine`, `init_failed` or `run_failed`.
- Android implementation: android/app/src/main/kotlin/dev/chobo/chobo_poc/{PpOcr,OcrChannel,MainActivity}.kt, built on ONNX Runtime Android 1.32.0 and OpenCV 4.14.0. ORT's telemetry provider and its INTERNET/ACCESS_NETWORK_STATE permissions are removed in the manifest. **iOS must check the same**: ORT's iOS pod/SPM package contains telemetry code too, so call `OrtEnv` with telemetry disabled and confirm there is no network entitlement or usage.

## 2b. System channel `chobo/sys`
| direction | method | arguments | returns |
|---|---|---|---|
| Dart → native | `memory` | none | Map `{phys_footprint: int bytes, available: int bytes, limit_hint: int or null}`. iOS: task_vm_info phys_footprint, os_proc_available_memory(), and a limit hint if known. Android: not implemented; Dart falls back to /proc (RssAnon as footprint, MemAvailable) and adds `rss`, `rss_hwm`, `source: "proc"`. |
| Dart → native | `keepAwake` | `{on: bool}` | null. iOS: `UIApplication.shared.isIdleTimerDisabled = on`. Dart turns it on for a batch of receipts and off in a finally block (the screen turning off pauses Metal and slows extract). Android: not implemented (Dart ignores MissingPluginException). |
| Dart → native | `deviceState` | none | Map `{simulator: bool (iOS `targetEnvironment(simulator)`), thermal_state: "nominal" \| "fair" \| "serious" \| "critical" \| null, low_power: bool \| null}`. iOS: `ProcessInfo.processInfo.thermalState`, `isLowPowerModeEnabled`. Android: not implemented; Dart records nulls. Read before and after each chobo_extract (meta.json `device_state`). |
| Dart → native | `freeSpace` | none | Map `{important: int bytes, available: int bytes, total: int bytes}` for the volume of Documents. iOS: URL resource values `volumeAvailableCapacityForImportantUsage`, `volumeAvailableCapacity`, `volumeTotalCapacity` (null when unreadable). Dart uses `important` (`Sys.freeSpace`; null = unknown). Android: not implemented. Read before any model fetch (section 3d) and shown next to the model switch. |
| native → Dart | `memoryWarning` | none | null. Dart then calls chobo_memory_pressure: level 1 first, level 3 if a second warning comes within 10 s (level 3 unloads the model; the screen shows "Load model" again). Each warning is shown in red on the home screen and recorded in meta.json `memory_warnings`. |

## 3. Files and folders
`<root>` is `getExternalStorageDirectory()` on Android (`/sdcard/Android/data/dev.chobo.chobo_poc/files`, reachable with adb and over USB/MTP). On iOS it is `getApplicationDocumentsDirectory()`. iOS Info.plist needs `UIFileSharingEnabled` = YES and `LSSupportsOpeningDocumentsInPlace` = YES, so the folder appears in the Files app.

| path | what |
|---|---|
| `<root>/models/gemma-4-E2B-it-Q4_K_M.gguf` | the model (3,106,738,272 bytes, sha256 740185b2…34b8), put there by cable (push-model.sh / adb push) or Settings → Get the model → Import from Files (section 3d). Not in the app bundle. |
| `<root>/models/adapter.gguf` | optional LoRA adapter; absent = base model (shown as "adapter: none (base model)"; meta.json `adapter: null`) |
| `<root>/models/<model>.sha256.json` | `{sha256, size, mtime}` (mtime = whole seconds since epoch). Written after the first load, using the `model_sha256` from chobo_metrics. Later loads pass `model_sha256`, `model_size` and `model_mtime` to chobo_model_load. The core trusts the hash when size and mtime match, and re-hashes otherwise; Dart then rewrites the cache file. |
| `<root>/models/states/` | saved prompt states (core, under memory pressure) |
| `<root>/dataset/<UTC yyyymmddTHHMMSSZ>-<first 8 hex of the image sha256>/` | one folder per processed image (removable module, section 4) |
| `<root>/dataset/stats.json` | rebuilt from all meta.json after each receipt and at export: `{count, by_decision: {accept, ask, error, cancelled, not_receipt?}, receipts: [{folder, status, timings_ms, memory, ocr_engine}], app_version, core_version, spec_hash, model_file, adapter, updated_utc}` |
| `<root>/dataset-export-<UTC>Z.zip` | "Export data set": zip of `dataset/` |
| `<root>/book/book.sqlite` | household book (core store, section 8). WAL mode, so `-wal` / `-shm` sit next to it. Not part of the data-set export. |
| `<root>/book/backup-<UTC>Z.sqlite` | made by the Book page's "Backup" button (store op `backup {path}`) |

## 3b. Settings file
`<application support>/settings.json` (path_provider getApplicationSupportDirectory; not in the Files app, not exported). Read before the first frame; written atomically (`settings.json.tmp`, then rename). Missing or null keys mean the platform default; an unreadable file means all defaults.
```
{"version": 1, "gpu": bool|null, "n_gpu_layers": int|null, "n_threads": int|null, "n_ctx": int|null,
 "ocr_engine": String|null, "developer": bool, "locale": "system"|"ja"|"en", "theme": "system"|"light"|"dark",
 "last_tab": 0..4, "book_month": "YYYY-MM", "summary_period": <Summary's own JSON>,
 "extract_format": "fenced"|"bare"|absent, "model_enabled": bool|absent}
```
`model_enabled` is the switch "AI model on this phone" (section 3d); absent means on. Version stays 1.
`extract_format` (Settings > Developer settings > Extract output format: Auto / fenced / bare) overrides the extract output format of section 1; absent (Auto, the default) or any other value means the automatic choice. The file stays version 1: the key is optional, like every other one.
Screens read and write their keys through `AppServices.prefs` / `setPref(key, value)`. **Developer** (default off) shows timings, tokens, memory, adapter, raw JSON, load settings and the model sha; the data set records everything regardless. The result page's Developer strip has the line `format <fenced|bare> · generated <usage.completion_tokens> tok · visible <N> chars, thought <M> chars (no visible token count from the core)`: generated counts every sampled token, hidden thought included; the core gives no visible-token count, so visible is the length in characters of the reply content (the JSON) and thought that of `reasoning_content` (empty with bare).

## 3c. Delete all receipts and data (Settings → Data)
- Destructive button; disabled with the reason shown while a receipt is processing (OCR or the model step).
- The sheet lists, with live counts, what goes: N receipt folders with their images, stats.json, the unfinished-receipt queue, the book with M rows (store op `info`: rows_live + rows_held), the book backups `book/backup-*`. It also lists what stays: the model file, `models/states`, settings.json. Two toggles, both on by default: "Receipt folders (data set)" and "Household book".
- "Export first" writes the data-set zip (`<root>/dataset-export-<UTC>Z.zip`) and a book backup (`<root>/book-export-<UTC>Z.sqlite`, store op `backup`), both at `<root>` level so they survive and can be pulled by cable.
- Deleting needs a second tap: "Delete…" arms, then a red "Delete" runs it.
  - Data set: `<root>/dataset` is removed and recreated empty, stats.json is rebuilt (count 0), and the queue file and the interrupted list are cleared.
  - Book: `chobo_store_close`, then delete book.sqlite (+ -wal/-shm/-journal) and `book/backup-*`, then reopen with `create: true` (default setup). Book and Summary reload through `bookRevision`.
  - `<root>/models` is never touched.
- Each run appends one line to `<root>/reset-log.jsonl`: `{utc, dataset_folders_deleted, book_rows_deleted, book_backups_deleted, exported_first}`. The result is shown as "Done: 0 receipts".

## 3d. The model on this phone (Settings → Model; lib/app/model_files.dart, lib/screens/settings/model_section.dart)
- **Switch "AI model on this phone"** (ja 「このiPhoneでAIモデルを使う」), on by default, settings.json `model_enabled`. The model's size and the free space are always shown next to it. It only turns the use of the model on or off:
  - Off: chobo_model_unload. A load in progress finishes first; a receipt extract that is running is cancelled with chobo_cancel (only while the scan holds the model gate, so a stale cancel cannot hit a later call) and that receipt gets the code fill below; a chat turn finishes first (the unload takes the model gate). No auto-load at launch, no nagging. The file stays.
  - On: loads at once if the file is present.
- **No-AI mode** (switch off, or no model file): a non-blocking card on Scan ("AI is off" / "Model not on this phone yet"); photos are read by OCR, the not-a-receipt gate runs, then `chobo_extract(lines, {"today", "content": <empty answer>})` — the core's replay path, no model call — so the core's date finder (chobo_dates `receipt` op) and the registration-number search (llm-runtime.md "Registration number by code") run exactly as after a model answer. result.json gets `{"decision": "ask", "reasons": ["no_ai"], "no_ai": true, date, date_iso, date_flagged, receipt: {merchant: null, total: null, items: [], adjustments: [], registration_number: <code or null>}, registration_*}`; the review screen says "Read without AI" and highlights what is missing. There is no code rule for the shop, the total, the items or the tax. Manual entry, Book, Summary and Settings are unchanged; Chat shows "needs the AI model" with a shortcut to the switch.
- **Delete model file (frees N)**: its own button with a confirm (what goes, what stays, how to get it back). Unload first, then delete `models/<model>`, `<model>.sha256.json`, `<model>.part`, `adapter.gguf` and `models/states/`. Logged in `<root>/reset-log.jsonl` as `{utc, action: "delete_model", deleted, bytes_freed}`. Nothing else ever deletes the model (Delete all keeps `models/`, section 3c).
- **Remove student add-on**: its own action with a confirm. Unload, delete `adapter.gguf`, `states/extract.state` (made with it) and the sha cache; log `{action: "remove_adapter"}`; reload. The next load re-hashes the model (no cache) and the extract format is fenced.
- **Sources** (`ModelSource`): cable push from the Mac (tools/push-model.sh; the "Get the model" page says so), and "Import model from Files" (file_selector → UIDocumentPickerViewController, asCopy: the picked file arrives as a copy in the app's tmp; no Info.plist keys, no network). The import checks the GGUF magic, copies in 8 MiB chunks on a background isolate with progress while hashing, compares the sha256 with the known value (`kModelSha256`), renames `<model>.part` over the model, writes the sha cache, deletes the picker's tmp copy, logs `{action: "import_model"}` and loads. A full disk (ENOSPC) or any failure removes the partial file and says so. A download source slots in later; there is no network code.
- **Free space before any fetch** (constants in lib/app/model_files.dart):
  - `kModelBytes` = 3,106,738,272; `kAdapterBytes` = 48,345,056; `kStatesBytes` = 64 MiB (upper estimate of `models/states`; 25 MB measured);
  - `need` = model + add-on (when fetched) + states (+ one more model while a Files import exists twice);
  - `margin` = `spaceMargin(model)` = max(`kMarginFloorBytes` = 1 GiB, 10% of the model) = 1 GiB today;
  - free ≥ need + margin: proceed; need ≤ free < need + margin: TIGHT, an inline tip with free / needed / left and Continue / Not now; free < need: NOT ENOUGH, an inline tip with how much to free and no attempt. Unknown free space (no native call): proceed, ENOSPC still caught.
- **Delete one scan** (Scan history result page, review screen; `ScanDeleteServices`): a confirm in plain words; the data-set folder (photo, OCR, result) is removed — this cannot be undone and the dialog says so. If a live book row came from it (final.json event id, else the folder's sha8 against `file_sha256` when exactly one row matches), the dialog asks whether to remove it too (default yes): store op `delete_row`, one undo step, offered as Undo. stats.json is rebuilt; Book and Summary refresh; `{action: "delete_scan"}` is logged. The Book edit page has Delete too (confirm, `delete_row`, Undo on the list).

## 4. Data-set folder (lib/dataset/dataset.dart; build flag `--dart-define=CHOBO_DATASET=false` removes it)
| file | content |
|---|---|
| `original.<ext>` | the picked image bytes, unchanged except EXIF GPS: Dart (lib/screens/scan/exif_gps.dart, pure Dart, in place, same length, no re-encode) zeroes the GPS IFD and its values and removes the GPSInfo pointer (tag 0x8825) from IFD0. Written, with a first meta.json (status `queued`, then `processing`), **before** OCR starts. |
| `ocr-<engine>.json` | the `ocr` result above, one file per engine (iOS: ocr-ppocr.json + ocr-vision.json) |
| `request.json` | `{"lines": [...], "opts": {...}}` as passed to chobo_extract |
| `result.json` | chobo_extract's full output (decision, reasons, receipt, check, date, model turn with usage/timings and core/spec/model hashes), plus `format` (fenced \| bare: the output format the app requested; the core does not echo it) |
| `model_raw.txt` | the model's raw reply (`result.model.generated_text` or `content`) |
| `final.json` | written by the correction form: the row as the user confirmed it plus the book's answer, or `{"discarded": true}` (shape in section 8) |
| `meta.json` | `memory` {before_load, after_load, after_extract} (the `chobo/sys` memory map), `memory_warnings`, `load_settings` {n_gpu_layers, n_threads, n_ctx}, app/core versions, spec hash, model file name, `adapter` (the file name of the adapter that made result.json, from the core's identity; null = base model), `adapter_applied` (the extract ran with it), `adapter_sha256`, `format` (the extract output format: fenced \| bare; null before the model step), OCR engine + models, device (os, version, cpus), UTC time, status, error, timings_ms {ocr, extract, total}, source file name; pass 3: `exif_present`, `exif_gps_found`, `exif_gps_removed`, `xmp_present`, `xmp_gps_found`, `xmp_gps_removed` (bools; an XMP packet mentioning GPS is replaced in place by an empty packet), `image_path`, `device_state` {before_extract, after_extract}, `lifecycle` [{state, t_ms}] (AppLifecycleState changes during the receipt, ms from its start), `screen_kept_awake`, `paused_during_extract` (the app left the foreground during chobo_extract; the Scan tab says "Paused while the screen was off: slower"). Status: `queued` / `processing` while running; `accept` / `ask` / `not_receipt` (section 4b) / `error` / `cancelled`; `abandoned` when the user dismissed an interrupted receipt. Two photos with the same bytes queued within one second get the next free second in the folder name (no shared folder). |

**Interrupted receipts.** At launch Dart scans `<root>/dataset/*/meta.json` for status `queued` / `processing` (the app was killed mid-run) and shows each on the Scan tab as "Not finished — process again?": Process re-runs OCR and the model into the same folder; Dismiss sets status `abandoned`. Nothing is deleted. With `CHOBO_DATASET=false`, the pending image paths are kept in `<application support>/pending-receipts.json` instead.

## 4b. Scan flow (step 2): queue, not a receipt, review
**Queue** (lib/app/app_model.dart). `processPaths(paths)` appends: each image gets its data-set folder (status `queued`), then joins a FIFO queue; one worker processes one receipt at a time (one model call at a time) while the user keeps shooting, and the Future completes when those images are done. The Scan tab shows "Processing (n)" (current stage with spinner and elapsed time, Cancel; queued ones with ✕) and "To review (n)".
- Stages: OCR (1/3) → Reading (2/3, chobo_extract) → Checking (3/3).
- **Cancel** applies to one receipt. A queued one is just skipped. The current one gets `chobo_cancel` only while its extract runs (a cancel with nothing running would cancel the NEXT request at its start, core chobo.h); during OCR a flag stops it before the model. It ends `cancelled` with Process again (same folder, back into the queue) / Discard. If an extract still comes back CHOBO_CANCELLED although its receipt was not cancelled (a late cancel), it is run once more.
- A finished receipt leaves "To review" when the user saves it, discards it (final.json `{"discarded": true, "reason": "discarded"}` unless the review screen wrote its own), retakes it (`"reason": "retaken"`; the new photo is queued in its place) or answers the book's duplicate question.

**Not a receipt** (lib/screens/scan/receipt_gate.dart, code only): after OCR and BEFORE any model call, on the OCR line texts normalised (full-width ASCII → half-width, ￥ → ¥, whitespace removed, upper case). In order:
| rule | constant | value |
|---|---|---|
| too few lines → `too_few_lines` | `kGateMinOcrLines` | 4 non-empty lines |
| no amount on any line → `no_amount` | `kGateAmountPattern` | `¥`/`\` + digit, digit + `円`, a comma-grouped number (1,569), or a line ending in a 2-7 digit number not part of a date, time, phone number or percentage |
| no total-like word → `no_total_word` | `kGateTotalWords` | 計 (合計 小計 総計 現計 お会計), お預, 預り, 預かり, お釣, おつり, 釣銭, 料金, 運賃, 金額, 代金, 領収, 税込, ご請求, TOTAL, SUBTOTAL, AMOUNT, CASH, CHANGE, DUE |
The three synthetic receipts pass and a synthetic text page is caught (test/screens/scan/receipt_gate_test.dart, with their real simulator OCR lines). A caught photo gets status `not_receipt`, result.json `{"decision": "not_receipt", "reasons": ["not_receipt:<reason>"], "not_receipt": {reason, lines, amount_lines, total_word_lines, min_lines}, "receipt": null, "model": null}`, no request.json and no chobo_extract call. The screen says "This does not look like a receipt" with Retake / Enter manually (the Book tab's manual entry form) / Discard.

**Review screen** (lib/ui/correction_page.dart; one screen): "Looks right" (accept, nothing missing) or "Please check: <sentence>" with any further sentences below. Sentences: a missing total / date / shop first, then each reason (`check:<name>`, `date_flagged`, …; `date_flagged` is not repeated when the date is missing). Each maps to a field (lib/ui/result_page.dart `reasonField`): date_flagged, date_plausible → date; parts_sum_to_total, values_printed, values_on_lines, schema_valid, invalid_json, not_an_object → total; items_sum_to_subtotals, items_plausible, tax_consistent, tax_null_allowed, adjustments_valid, no_review_reason → items (Details opens, first item amount); registration_format → registration number (Details opens). Flagged fields are filled with the "check" colour; the first gets the cursor. Editable: total, date, shop, category, payment method (labels from the book). Details (collapsed): items, tax per rate, registration number. Save only on an explicit tap; never on open. Retake / Discard. Developer adds the strip, including `registration <model|code|none> · line <n> · candidates <k> [...]` when the core gives `registration_number_source` (nothing in the normal UI). Earlier sessions' receipts and failed reads still open the read-only result page.

**Duplicate at save**: the core decides (section 8). `flagged_possible_duplicate` → "This looks already saved" with the earlier entry `shop · date · total`: **Save anyway** (keep) / **Don't save** (delete), then "Saved" / "Not saved". `rejected_same_receipt` is unchanged ("Already in the book").

## 5. Camera and photos
- The Scan tab knows only `abstract class ImageSource { Future<List<String>> capture(); Future<List<String>> choose(); }` (lib/screens/scan/image_source.dart). Multi-shot ("Take another?") is the Scan tab's loop around `capture()`. The default `PickerImageSource` uses image_picker: `pickImage(source: camera, preferredCameraDevice: rear, requestFullMetadata: false)` and `pickMultiImage(requestFullMetadata: false)`; imageQuality / maxWidth / maxHeight stay null, so the plugin does not recompress (HEIC library photos are still converted to JPEG by the plugin on iOS).
- iOS Info.plist: `NSCameraUsageDescription` en "Chobo uses the camera to photograph receipts. Photos stay on this iPhone." / ja "レシートを撮影するためにカメラを使います。写真はこのiPhoneの中だけに保存されます。" (InfoPlist.strings). A VisionKit document scanner (VNDocumentCameraViewController) is optional later, behind `ImageSource.capture()`.
- `pickMultiImage(requestFullMetadata: false)`. Android uses the system photo picker and needs no storage permission. iOS uses PHPicker and needs no photo-library permission for picking. The plugin supports Swift Package Manager since Flutter's SPM integration; check `flutter config --enable-swift-package-manager` on the Mac.
- The picked path is a temporary copy; Dart reads its bytes at once.
- Share-to-app (pass 2) will hand Dart file paths through `processPaths(List<String>)`.

## 6. dart-defines
| define | default | meaning |
|---|---|---|
| `CHOBO_DATASET` | true | data-set capture module on/off |
| `CHOBO_OCR_ENGINE` | ppocr | engine whose lines go to the model |

## 7. Not in the contract yet
- Streaming tokens: chobo_extract has no callback, so the UI shows stages plus elapsed time. (Chat streams through chobo_chat_turn's token callback.)

## 8. Household book and the correction form (pass 2; lib/store/book_store.dart, lib/ui/correction_page.dart, lib/ui/book_page.dart)
All Dart, no platform code.
- **Old-schema book** (pass 3): if `chobo_store_open` / setup fails with an old-schema error (`schema_too_old`, schema mismatch, or a migration's `no such table/column` / `duplicate column`), Dart closes the store, copies book.sqlite (+ -wal/-shm) with plain file copies to `<root>/book/backup-<UTC>Z-old-schema.sqlite` (-wal/-shm likewise suffixed), deletes the originals, reopens with `create: true` (default setup) and shows once: "Your test book was from an older version; it was saved as <file> and a new book was started." A NEWER book (`schema_too_new`, refused by core pass15g on every open, `defer_migration` included) is never copied aside or replaced: the open fails and the book stays as it is. The shell then shows, instead of every tab, "This book was made by a newer version of the app. Update the app to open it. Your data is unchanged." (lib/app/shell.dart NewerBookPanel; store build: full screen, nothing else reachable, no reset; developer builds keep Settings with its developer-only Reset book).
- A book of an older schema that the core can migrate (e.g. the pass-1 app's schema-3 book; `chobo_store_open` migrates 3 -> 4) is kept with its rows, no backup and no notice. Such a book was set up without a classifier, so after open Dart checks store op `categories` and, when `classifier` is null on a schema-4 book, runs `{"op": "setup", "classifier": "household", "at": ...}` (nothing else changes). Without it, chat propose_category_rule fails with `no_classifier`.
- Any other open failure: Settings shows `book failed: ...` and a **reset book** button. Reset asks first, then closes the store and deletes book.sqlite and its -wal/-shm files; backups are kept. The book is never deleted silently.
- The Book page shows "test data: may be reset by an update".

The core must be built with the SQLite store (the stub build fails every store call with `unimplemented`; the home screen then shows `book failed: ...` and Save says "Not saved to the book").
- **Open** (after chobo_open): `chobo_store_open({"path": "<root>/book/book.sqlite", "create": true})`, then `chobo_store_op({"op": "info"})`. If `book_start` or `category_set` is null, the app sets the book up once:
  ```
  {"op": "setup", "base_currency": "JPY", "book_start": "<current year>-01-01",
   "category_set": {"id": "household-v1", "categories": [{"id": "food", "label": "食費"}, ... the fixture's 13 ids ...]},
   "payment_methods": [{"id": "cash", "class": "cash", "label": "現金"}, {"id": "card", "class": "credit_card", "label": "クレジットカード"},
                       {"id": "qr", "class": "qr", "label": "QR決済"}, {"id": "emoney", "class": "e_money", "label": "電子マネー"}],
   "classifier": "household",
   "at": "<local ISO time with offset>"}
  ```
- **Correction form** (ResultPage → "Correct / save"): merchant, date (ISO), total, registration_number, items (name, amount, tax_rate; add / delete), category, payment method. Prefill: `result.receipt` fields; date = `result.date_iso` (else `receipt.date`). IME rule: no parsing, validation or reformatting while `controller.value.composing` is valid; fields are normalised (full-width digits, `¥`, `,`, `円`, `/` dates) only when a composition ends or on Save; Save while composing refuses with "finish typing first".
- **Save** sends one event to `chobo_ledger_apply` (format: jev/docs/household-year-fixture.md section 3):
  ```
  {"event_id": "rcpt-<local yyyymmddTHHMMSSmmm>-<first 8 hex of image sha256 | noimage>",
   "received": "<local ISO time with offset, e.g. 2026-12-11T20:05:09+09:00>",
   "source": "receipt",
   "file_sha256": "<sha256 of the image bytes>",            // omitted if the image is gone
   "receipt": {"ocr_lines": [<the OCR line texts given to chobo_extract>],
               "identity": {"shop": <merchant>, "datetime": <date>, "total": <total>}},
   "rows": [{"date": <date>, "category": <id>, "currency": "JPY", "amount_jpy": <total>,
             "payment_method": <id>, "store": <merchant>, "claim": false, "note": "", "status": "posted"}]}
  ```
  With no OCR lines the event is `"source": "manual"` without `receipt` (the core requires `receipt.ocr_lines`).
- **Outcome**, always shown in a dialog: `added` → "Saved"; `rejected_same_receipt` (same NFKC, whitespace-free OCR lines as an earlier receipt) → "Already in the book ... NOT added again"; `flagged_possible_duplicate` (same store key + total within 3 days) → "This looks already saved" with **Save anyway** / **Don't save** (section 4b), which call `chobo_ledger_decide({"key": <decisions_needed[0].key>, "decision": "keep" | "delete", "at": <local ISO>})`; an error → "Could not save to the book". A held receipt whose decision failed stays held and gets Keep / Drop on the Book page.
- **final.json** (data-set folder of the receipt; not written when `CHOBO_DATASET=false` or the item has no folder; rewritten after a decision):
  ```
  {"discarded": false, "confirmed_at": <local ISO>,
   "receipt": {"merchant", "date", "total", "registration_number" (null if empty), "items": [{"name", "amount", "tax_rate"}]},
   "category": <id>, "payment_method": <id>,
   "changed": [<receipt keys that differ from the prefill>],
   "event_id": <id or null>,
   "store_result": <chobo_ledger_apply output> + {"decision", "decide_result" | "decide_error"} after a duplicate decision,
                   or {"error": "...", "detail"?} when the book is not open or the call failed}
  ```
  Discard writes `{"discarded": true}` and touches nothing else.
- **Book page** (home → "Book"): `chobo_ledger_period({"kind": "month", "start": "YYYY-MM-01", "end": "YYYY-MM-<last>"})` for the month chosen with ‹ / ›, and the month's rows from `chobo_store_op({"op": "rows", "all": true})` (every state: live / held / discarded / deleted).
