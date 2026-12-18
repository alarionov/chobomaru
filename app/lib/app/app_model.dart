// The app's non-UI state and logic (pass 3; formerly the test HomePage): settings.json, root dir, core
// start, book open (old-schema recovery), OCR init, model check / auto-load (sha256 cache + saved
// extract prefix, CPU fallback), memory warnings, receipt processing with the data set (GPS EXIF
// stripped, folder written before OCR), interrupted-receipt recovery, export. Screens use it through
// AppServices (app_scope.dart) and the two narrow interfaces below (ScanServices, SettingsServices).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../chat/chat_book.dart' show BookStoreChatBook;
import '../chat/chat_prompt_state.dart';
import '../chat/chat_tools.dart' show ChatCategory;
import '../core/chobo_ffi.dart' show ChoboError;
import '../core/engine.dart';
import '../core/model_gate.dart';
import '../core/sys.dart';
import 'build_flags.dart';
import '../dataset/dataset.dart';
import '../ocr/ocr.dart';
import '../screens/scan/exif_gps.dart';
import '../screens/scan/receipt_gate.dart';
import '../screens/scan/scan_history.dart';
import '../store/book_migrator.dart';
import '../store/book_store.dart';
import 'app_scope.dart';
import 'model_delivery.dart' show kModelDeliveryKind, ModelDelivery, ModelDeliveryKind, PackHost, bundledModelPath; // bundled model (CHOBO_BUNDLED_MODEL)
import 'packs/pack_delivery.dart';
import 'packs/pack_platform.dart';
import 'packs/pack_registry.dart';
import 'packs/pack_verify.dart';
import 'model_files.dart';
import 'pending_op.dart';
import 'ocr_lines.dart';
import 'private_dirs.dart';
import 'receipt_photos.dart';
import 'plain_error.dart' show logRaw;
import 'receipt_save.dart';
import '../core/json_read.dart' show JsonRead;

const modelFileName = 'gemma-4-E2B-it-Q4_K_M.gguf';
const adapterFileName = 'adapter.gguf';
/// The app's marketing version, shown in Settings > Licenses and written into exports (app_version, informational
/// only: import never reads it). Must equal pubspec.yaml's version and upload-testflight.sh's VERSION default
/// (test/policy/app_version_policy_test.dart). Files made with older values ("0.1.0-poc") import the same way.
const appVersion = '1.0.0';

/// Default OCR engine whose lines go to the model (settings.json `ocr_engine` overrides it).
const ocrEngine = String.fromEnvironment('CHOBO_OCR_ENGINE', defaultValue: 'ppocr');

/// Where a receipt is in its processing (the Scan tab shows it; chobo_extract has no progress callback).
enum ProcessStage { queued, reading, understanding, checking, done }

/// One processed receipt of this session.
class Processed {
  Processed(this.imagePath, {this.datasetDir, this.history = false, DateTime? importedAt})
      : importedAt = importedAt ?? DateTime.now(),
        sourceName = imagePath.split('/').last;

  /// The photo this receipt reads. A picked or captured file (image_picker's temp copy, with its GPS) is
  /// replaced by the app's own GPS-free copy as soon as the receipt is queued, and then deleted.
  String imagePath;

  /// The file name the photo arrived with.
  final String sourceName;

  /// When the photo entered the app (the date guard's scan date when the photo has no EXIF date).
  final DateTime importedAt;

  /// The date guard's scan date (`YYYY-MM-DD`, local) and where it came from: `exif` (DateTimeOriginal of
  /// the picked file's own bytes) | `import` ([importedAt]); null before the receipt is read.
  String? scanDate, scanDateSource;

  /// The OCR read a straightened image that could not be adopted as the photo: the receipt keeps NO photo
  /// (its boxes would not match the old one); the drawn receipt is its only view. meta.json records it.
  bool straightenAdoptFailed = false;

  /// A second engine's lines (iOS: the data set's Vision pass) went to chobo_extract as `alt_ocr`.
  bool altOcrSent = false;

  /// That second engine's reading with its boxes (iOS: the Vision pass, data set only; null otherwise): the
  /// review screen's item_suspects gets it as `alt_ocr`.
  Map<String, Object?>? altOcr;

  /// The date-guard opts of this receipt's extract (scan_date, scan_date_source, alt_ocr?), for both the model
  /// and the no-AI call.
  Map<String, Object?> dateOpts = const {};

  /// The `alt_ocr` this receipt's chobo_extract was given (null: none), kept with the scan (request.json opts) so
  /// the review's item_suspects gets exactly the same one (core pass15f).
  Map<String, Object?>? get extractAltOcr => dateOpts['alt_ocr'] is Map ? (dateOpts['alt_ocr'] as Map).cast<String, Object?>() : null;

  /// Read from an earlier session's data-set folder (Scan history): shown read only, never processed again.
  final bool history;

  /// 'queued' while waiting, then the stage name, finally accept | ask | not_receipt | error | cancelled.
  String status = 'queued';
  ProcessStage stage = ProcessStage.queued;
  final Stopwatch watch = Stopwatch();
  Map<String, Object?>? ocr;

  /// Developer "OCR: join lines by row" as it was when this receipt was read (meta.json `ocr.join_rows`).
  bool ocrJoinRows = false;

  /// The OCR lines this receipt gives the model (chobo_extract, request.json, the no-AI replay):
  /// [ocrModelLines], rows joined when [ocrJoinRows] is on.
  List<String> get modelLines => ocrModelLines(ocr, joinRows: ocrJoinRows);

  /// The per-box OCR lines, in both line modes: the classifier and the receipt event's `ocr_lines` (the
  /// core's same-receipt key, which must not depend on the switch).
  List<String> get ocrLines => ocrLinesOf(ocr);
  Map<String, Object?>? result;
  int ocrMs = 0, extractMs = 0, totalMs = 0;
  String? error;
  String? datasetDir;
  ExifGpsResult? exif;

  /// The app went inactive / hidden / background while chobo_extract ran (slower on Metal).
  bool pausedDuringExtract = false;

  /// Its extract waits for the chat's model call to finish (one model call at a time).
  bool waitingForChat = false;

  /// The extract output format used (fenced | bare); null before the model step.
  String? format;

  /// Memory after this receipt (Sys.fmt), for the developer strip.
  String? memory;
  final lifecycle = <Map<String, Object?>>[];

  bool get finished => stage == ProcessStage.done;

  /// The user asked to cancel this receipt (queued: it is skipped; reading or extract: it stops).
  bool cancelRequested = false;

  /// What the user did with the finished receipt: saved | discarded | retaken (it leaves "To review").
  String? reviewed;

  /// From final.json (earlier sessions): saved | discarded, and its confirmed_at; null without one.
  String? finalState;
  String? finalAt;

  /// The receipt's main category (the To review row's chip, the review screen's default for every item);
  /// null until the classifier answered (then the book's first category).
  String? category;

  /// The classifier's per-item answers (contract §5.1; index = the result's item index), as suggestions.
  List<String?> classifierItems = const [];

  /// Completes when this receipt is finished (processPaths waits for its own receipts).
  final Completer<void> done = Completer<void>();
}

/// The date-guard opts of [it]'s extract (core docs/llm-runtime.md "Date guard"): `scan_date` and
/// `scan_date_source`, and `alt_ocr` only when a second engine's reading [alt] exists (iOS: the Vision pass of
/// the data set; never on Android). Its lines are the main lines' mode ([ocrLineMode] with this receipt's join
/// switch): per box, in the engine's reading order, as `{text, box?, row?}` ([ocrBoxLines]) when the switch is off
/// (the date guard reads only `text`, so the texts are exactly [ocrModelLines]'s; the boxes let item_suspects
/// compare the second reading per item), the joined row texts when it is on. The SAME object goes to the review's
/// item_suspects ([Processed.extractAltOcr]; core pass15f: "pass item_suspects the same alt_ocr you give
/// chobo_extract"). It goes to the core only: the receipt event's `ocr_lines` (the same-receipt key) stay the main
/// engine's. `date_guard` itself is not sent: the core defaults apply. Sets [Processed.altOcrSent].
Map<String, Object?> dateGuardOpts(Processed it, Map<String, Object?>? alt) {
  final usable = alt != null && alt['error'] == null;
  final List<Object?> altLines = !usable
      ? const []
      : ocrLineMode(alt, joinRows: it.ocrJoinRows) == 'lines'
          ? ocrBoxLines(alt)
          : ocrModelLines(alt, joinRows: true);
  it.altOcrSent = altLines.isNotEmpty;
  return {
    if (it.scanDate != null) 'scan_date': it.scanDate,
    if (it.scanDateSource != null) 'scan_date_source': it.scanDateSource,
    if (altLines.isNotEmpty) 'alt_ocr': {'engine': '${alt!['engine'] ?? 'vision'}', 'lines': altLines},
  };
}

/// chobo_extract stopped by chobo_cancel (CHOBO_CANCELLED = 7).
bool isCancelError(Object e) => (e is ChoboError && e.cancelled) || '$e'.contains('error 7');

/// Thrown inside the receipt step when the gate says "not a receipt" (no model call).
class _NotReceipt implements Exception {}

/// Thrown inside the receipt step in no-AI mode (switch off or no model, also when the switch goes off while
/// this receipt waits for or runs its model call): code fills what it can instead.
class _NoAi implements Exception {
  _NoAi(this.lines, this.today, {this.tooLong = false});
  final List<String> lines;
  final String today;

  /// The model could not read the whole receipt (its answer was cut at the length limit, or the prompt did not
  /// fit the context): the code fill runs instead and the review says so ([tooLongResult]).
  final bool tooLong;
}

/// The extract failed because the receipt's prompt does not fit the model's context (core status 4 LIMIT,
/// code `context_full`).
bool isContextFull(Object? e) => e is ChoboError && e.code == 'context_full';

/// The model stopped at its length limit (core result `model.finish_reason: length`): the answer is cut short.
/// Only the core's own field is read; nothing in the answer is judged here.
bool cutAtLength(Map<String, Object?> result) => result.obj('model')['finish_reason'] == 'length';

/// A receipt whose processing was cut off (the app was killed): its data-set folder's meta.json still
/// says queued / processing (or, without the data set, it is still in the support dir's queue file).
class Interrupted {
  const Interrupted({required this.imagePath, this.folder, this.sourceName, this.at, this.exif});
  final String imagePath;

  /// The data-set folder (null without the data-set module).
  final String? folder;
  final String? sourceName;
  final String? at; // processed_at_utc

  /// The EXIF result recorded when the folder was made (the copy in the folder is already stripped).
  final ExifGpsResult? exif;
}

/// What "Delete all receipts and data" would delete (live counts for the sheet).
class WipeCounts {
  const WipeCounts({this.datasetFolders = 0, this.stats = false, this.bookRows, this.bookBackups = 0, this.queued = 0, this.bookPhotos = 0});
  final int datasetFolders;
  final bool stats;

  /// The book's receipt photos in photos/ (deleted with the book).
  final int bookPhotos;

  /// Live + held rows; null when the book is not open.
  final int? bookRows;
  final int bookBackups;

  /// Unfinished receipts (interrupted, or in the queue file).
  final int queued;
}

/// The model cannot be used; [kind] is core | missing | failed | off (the switch) | device (below the memory
/// floor); screens word it.
class ModelUnavailable implements Exception {
  ModelUnavailable(this.kind, [this.detail = '']);
  final String kind;
  final String detail;
  @override
  String toString() => 'model unavailable ($kind)${detail.isEmpty ? '' : ': $detail'}';
}

/// The shell notice value for a book this open migrated: the core's pre-migration copy's file name
/// (ends in `-pre-migration.sqlite`; see [isMigratedNotice]).
String migratedNotice(String? backup) => backup == null ? 'pre-migration' : backup.split('/').last;

/// A notice value from [migratedNotice] (else: an old-schema book replaced, the backup's file name).
bool isMigratedNotice(String v) => v.contains('pre-migration');

/// `<application support>/settings.json`, version 1 (docs/platform-contract.md). Every key is optional;
/// a missing or null value means the platform default. Unknown keys (screen prefs) are kept.
class AppSettings {
  AppSettings([Map<String, Object?>? values]) : values = {...?values}..remove('version');
  static const version = 1;
  final Map<String, Object?> values;

  bool? _bool(String k) => values[k] is bool ? values[k] as bool : null;
  int? _int(String k) => values[k] is int ? values[k] as int : null;
  String? _str(String k) => values[k] is String ? values[k] as String : null;
  void _set(String k, Object? v) => v == null ? values.remove(k) : values[k] = v;

  bool get developer => _bool('developer') ?? false;
  set developer(bool v) => _set('developer', v);
  bool? get useGpu => _bool('gpu'); // the Metal / GPU switch
  set useGpu(bool? v) => _set('gpu', v);
  int? get nGpuLayers => _int('n_gpu_layers'); // advanced override of the switch
  set nGpuLayers(int? v) => _set('n_gpu_layers', v);
  int? get nThreads => _int('n_threads');
  set nThreads(int? v) => _set('n_threads', v);
  int? get nCtx => _int('n_ctx');
  set nCtx(int? v) => _set('n_ctx', v);
  String? get ocrEngineName => _str('ocr_engine');
  set ocrEngineName(String? v) => _set('ocr_engine', v);

  /// Developer "OCR: join lines by row (experimental)": the engine's row's lines go to the core as one
  /// line (`ocr_join_rows`, default off).
  bool get ocrJoinRows => _bool('ocr_join_rows') ?? false;
  set ocrJoinRows(bool v) => _set('ocr_join_rows', v ? true : null);

  /// The Developer override of the extract output format: null = auto, else fenced | bare
  /// (`extract_format`; an unknown value is auto).
  String? get extractFormat => switch (_str('extract_format')) { 'fenced' => 'fenced', 'bare' => 'bare', _ => null };
  set extractFormat(String? v) => _set('extract_format', v == 'fenced' || v == 'bare' ? v : null);

  /// Settings "AI model on this phone": false = no-AI mode, the model is not loaded (the file stays).
  bool get modelEnabled => _bool('model_enabled') ?? true;
  set modelEnabled(bool v) => _set('model_enabled', v);

  /// Settings "Keep receipt photos" (`keep_photos`, default on; owner ruling 2026-12-12, separate from the
  /// developer data set). Off: a new scan's photo is removed once it is processed (the scan stays); photos
  /// already kept stay until "Delete all photos, keep the book" (lib/app/receipt_photos.dart).
  bool get keepPhotos => _bool('keep_photos') ?? true;
  set keepPhotos(bool v) => _set('keep_photos', v ? null : false);

  /// Settings "Suggest a rule when I change an item's category" (`offer_item_rules`, default OFF; coordinator
  /// 2026-12-13): off, moving an item changes that receipt only and nothing is proposed afterwards.
  bool get offerItemRules => _bool('offer_item_rules') ?? false;
  set offerItemRules(bool v) => _set('offer_item_rules', v ? true : null);

  /// system | ja | en
  String get locale => _str('locale') ?? 'system';
  set locale(String v) => _set('locale', v);

  /// system | light | dark
  String get theme => _str('theme') ?? 'system';
  set theme(String v) => _set('theme', v);
  int? get lastTab => _int('last_tab');
  set lastTab(int? v) => _set('last_tab', v);

  Map<String, Object?> toJson() => {'version': version, ...values};

  /// Reads [f]; a missing or unreadable file gives the defaults (and is logged, never thrown).
  static Future<AppSettings> read(File f) async {
    try {
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) return AppSettings(j.cast<String, Object?>());
      }
    } catch (e) {
      debugPrint('POC settings.json unreadable, using defaults: $e');
    }
    return AppSettings();
  }

  static int _writeSeq = 0;

  /// Atomic write: a temp file next to [f] (flushed), then rename over [f].
  Future<void> write(File f) async {
    await f.parent.create(recursive: true);
    // a unique temp name: two overlapping saves must not rename the same temp file
    final tmp = File('${f.path}.${DateTime.now().microsecondsSinceEpoch}-${_writeSeq++}.tmp');
    await tmp.writeAsString(const JsonEncoder.withIndent(' ').convert(toJson()), flush: true);
    await tmp.rename(f.path);
  }
}

/// Platform defaults for the load settings: Metal on a real iPhone (20 tok/s vs 8 on CPU), off in the
/// iOS simulator (Metal crashes there) and on Android (the core ignores n_gpu_layers).
class PlatformDefaults {
  const PlatformDefaults({required this.isIOS, required this.isSimulator});
  factory PlatformDefaults.current() => PlatformDefaults(
      isIOS: Platform.isIOS, isSimulator: Platform.isIOS && Platform.environment.containsKey('SIMULATOR_DEVICE_NAME'));
  final bool isIOS, isSimulator;
  bool get gpu => isIOS && !isSimulator;
  int get threads => isIOS ? 2 : 4;
  /// n_ctx with the physical memory unknown; [ctxFor] with it.
  int get ctx => ctxFor(null);
  int ctxFor(int? physicalMemory) => contextForMemory(physicalMemory, isIOS: isIOS);
}

/// What a saved extract prefix state was built from (models/states/extract.state.identity): the core's
/// version (core, spec hash, llama build and system info, reference hashes), its spec hash, and the model and
/// add-on hashes of this load (from [metrics], the core's answer). Any change makes the saved state stale.
String prefixIdentity(ModelRuntime rt, String metrics) {
  Object? m;
  try {
    m = jsonDecode(metrics);
  } catch (_) {}
  Object? core;
  try {
    core = jsonDecode(rt.version);
  } catch (_) {
    core = rt.version;
  }
  final mm = m is Map ? m : const {};
  return jsonEncode({
    'format': 1,
    'mode': 'extract',
    'core': core,
    'spec_hash': rt.specHash,
    'llama_build': mm['llama_build'],
    'model_sha256': mm['model_sha256'],
    'adapter_sha256': mm['adapter_sha256'],
  });
}

/// The one-line memory report after a model load (`POC footprint: ...` in the device log): phys_footprint (what
/// jetsam counts, iOS task_info TASK_VM_INFO through chobo/sys) before and after the load, the growth, the OS's
/// available figure and the limit hint, in bytes, so the owner's first store build reports its memory.
String footprintLine(Map<String, Object?> before, Map<String, Object?> after, {bool bundled = false}) {
  final b = before['phys_footprint'], a = after['phys_footprint'];
  return jsonEncode({
    'phys_footprint': a,
    'phys_footprint_before_load': b,
    'growth': a is int && b is int ? a - b : null,
    'available': after['available'],
    'limit_hint': after['limit_hint'],
    'physical': after['physical'],
    'bundled': bundled,
    'source': after['source'] ?? 'platform',
  });
}

/// The model calls AppModel makes (CoreEngine in the app; a fake in tests, where FFI is not available).
abstract class ModelRuntime {
  String get version;
  String get specHash;
  Future<int> loadModel(Map<String, Object?> spec);
  Future<String> metrics();
  Future<int> modePrepare(Map<String, Object?> spec);
  Future<int> modeStateExport(String mode, String path);
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts);
  Future<void> memoryPressure(int level);

  /// chobo_model_unload (the switch "AI model on this phone" off, Delete model file, Remove add-on).
  Future<void> unloadModel();
  void cancel();
}

class CoreRuntime implements ModelRuntime {
  CoreRuntime(this.e);
  final CoreEngine e;
  @override
  String get version => e.version;
  @override
  String get specHash => e.specHash;
  @override
  Future<int> loadModel(Map<String, Object?> spec) => e.loadModel(spec);
  @override
  Future<String> metrics() => e.metrics();
  @override
  Future<int> modePrepare(Map<String, Object?> spec) => e.modePrepare(spec);
  @override
  Future<int> modeStateExport(String mode, String path) => e.modeStateExport(mode, path);
  @override
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts) => e.extract(lines, opts);
  @override
  Future<void> memoryPressure(int level) => e.memoryPressure(level);
  @override
  Future<void> unloadModel() => e.unloadModel();
  @override
  void cancel() => e.cancel();
}

/// Platform hooks of [AppModel]; the defaults are the real app, tests replace them.
class AppEnv {
  const AppEnv(
      {this.rootDir,
      this.supportDir,
      this.startRuntime,
      this.startEngine,
      this.ocrInit,
      this.ocr,
      this.datasetOn = kSaveDataset,
      this.closeBook,
      this.reopenBook,
      this.bookRows,
      this.freeSpace,
      this.bookOp,
      this.bookRowsList,
      this.modelSha256 = kModelSha256,
      this.adapterSha256 = kAdapterSha256,
      this.memory,
      this.minPhysicalMemory = kMinPhysicalMemory,
      this.receiptStore,
      this.tempDirs,
      this.deliveryKind = kModelDeliveryKind,
      this.bundleExecutable,
      this.packPlatform,
      this.packStat,
      this.chat = kChatEnabled,
      this.chatCategories,
      this.prepareChat,
      this.chatPrefixDelay = const Duration(seconds: 2),
      this.straighten = kStraighten});
  final Future<Directory?> Function()? rootDir;

  /// Where image_picker leaves its temporary copies (default: the system temp folder and path_provider's
  /// temporary folder); the first one also holds the app's working copies (tests pass their own).
  final Future<List<Directory>> Function()? tempDirs;
  final Future<Directory> Function()? supportDir;

  /// Starts the core and returns the runtime (null = the real CoreEngine, which also opens the book).
  final Future<ModelRuntime> Function()? startRuntime;

  /// Tests: a [CoreEngine] over fake core isolates ([CoreEngine.wired]) instead of [CoreEngine.start]; the book is
  /// opened through it as in the app (the native-only launch steps are skipped, as with [startRuntime]).
  final Future<CoreEngine> Function()? startEngine;
  final Future<Map<String, Object?>> Function(Directory dir)? ocrInit;
  final Future<Map<String, Object?>> Function(String path, String engine)? ocr;
  final bool datasetOn;

  /// iOS ppocr may straighten a tilted receipt, whose image then becomes the photo (default [kStraighten],
  /// `--dart-define=CHOBO_STRAIGHTEN=false` turns it off; tests pass their own).
  final bool straighten;

  /// Book hooks for tests (default: the core store through CoreEngine / BookStore).
  final Future<void> Function()? closeBook;
  final Future<void> Function()? reopenBook;
  final Future<int?> Function()? bookRows;

  /// Bytes free for important usage (default: chobo/sys freeSpace; tests pass a fake reader).
  final Future<int?> Function()? freeSpace;

  /// Store ops for the scan Delete (delete_row, undo) and the rows op (tests; default BookStore.current).
  final Future<Map<String, Object?>> Function(Map<String, Object?> op)? bookOp;
  final Future<List<Map<String, Object?>>> Function()? bookRowsList;

  /// The sha256 an imported model must have (tests use their own small file).
  final String modelSha256;

  /// The pinned add-on sha256 a bundled load passes to the core (null: not pinned, the core hashes the 48 MB
  /// add-on itself).
  final String? adapterSha256;

  /// The platform memory readout (default chobo/sys `memory`: {physical, phys_footprint, ...}); tests pass a fake
  /// phone or iPad.
  final Future<Map<String, Object?>> Function()? memory;

  /// Below this physical memory (bytes) the model is never loaded ([kMinPhysicalMemory]).
  final int minPhysicalMemory;

  /// The book for receipt saves (bulk approvals, classify; tests; default [ReceiptStore.current]).
  final ReceiptStore? Function()? receiptStore;

  /// Where the model comes from (default: this build's kind) and, for bundled, the app executable the
  /// bundle's models/ folder sits next to (default: the running one; tests pass a fake bundle).
  final ModelDeliveryKind deliveryKind;
  final String? bundleExecutable;

  /// Packs builds: the native asset-pack side (default: the `chobo/packs` channel; tests pass a fake) and the stat
  /// of a pack file (default: the file system).
  final PackPlatform? packPlatform;
  final PackFileStat? Function(String path)? packStat;

  /// Chat is part of this build (default [kChatEnabled]; the store build leaves it out). False: the chat
  /// prompt prefix is never built or imported, and "model ready" waits only for the extract prefix.
  final bool chat;

  /// The categories the chat turns use (default: the open book's, as ChatController reads them; null =
  /// no book open). Tests pass their own.
  final Future<List<ChatCategory>?> Function()? chatCategories;

  /// Builds (or imports) the chat prefix for [categories] in the loaded model; returns the status line
  /// (default: [prepareChatPromptState] on the core engine). Background work: it must end soon with
  /// [PrefixStopped] after [stop] fires (user work wants the model). Tests pass a fake.
  final Future<String> Function(List<ChatCategory> categories, bool modelChanged, PrefixStop stop)? prepareChat;

  /// How long the model must stay free of scans before the chat prefix starts in the background (a scan
  /// that waited for the load is queued first). A chat turn never waits for this.
  final Duration chatPrefixDelay;
}

/// What the Scan tab needs.
abstract class ScanServices implements Listenable {
  List<Processed> get items;
  bool get busy;

  /// Null when receipts can be processed (the model may still need loading), else core | ocr | missing.
  String? get scanBlocker;
  bool get modelLoaded;
  bool get modelLoading;
  DateTime? get modelLoadStarted;

  /// The last load fell back from the graphics chip to the CPU.
  bool get gpuFallback;
  Future<void> ensureModelLoaded();
  /// Appends the images to the queue (processing starts if idle) and completes when they are done.
  /// The queue runs one receipt at a time, one model call at a time; adding while busy just appends.
  Future<void> processPaths(List<String> paths);

  /// Cancels the receipt being processed now (the next queued one continues).
  void cancel();

  /// Cancels one receipt: a queued one is skipped, the current one stops (chobo_cancel in the extract).
  void cancelItem(Processed it);

  /// A cancelled or failed receipt: process it again (same data-set folder), at the end of the queue.
  Future<void> retry(Processed it);

  /// The user is done with a receipt: saved | discarded | retaken. Discarded / retaken ones get
  /// final.json {"discarded": true}; every one leaves "To review".
  Future<void> markReviewed(Processed it, String outcome);

  /// Retake: the old receipt is marked retaken, the new photo is queued in its place.
  Future<void> retake(Processed it, String newPath);
  ValueNotifier<bool> get developer;

  /// Receipts cut off by an earlier app kill ("Not finished — process again?").
  List<Interrupted> get interrupted;

  /// Processes an interrupted receipt again, into the same data-set folder.
  Future<void> resume(Interrupted r);

  /// Marks it abandoned (meta.json status "abandoned"); nothing is deleted.
  Future<void> dismiss(Interrupted r);

  /// Receipts of earlier sessions (their data-set folders, newest first; read only).
  List<Processed> get history;

  /// False = no-AI mode (switch off or no model): scans get the code fill (AppServices.aiAvailable).
  bool get aiAvailable;
  bool get modelEnabled;
  bool get modelPresent;
}

/// The chobo_extract output format (core docs/llm-runtime.md "Extract output format"): "bare" (compact JSON
/// from the first token, no thought channel, no fence) exactly when an adapter is configured and applied
/// (loaded with the model): the students are trained on minified JSON and otherwise write the whole answer
/// twice. "fenced" (the core default) otherwise: bare is not a drop-in for the base model. A failed adapter
/// means fenced. The Developer override ([AppSettings.extractFormat]) wins when set.
String chooseExtractFormat({required bool adapterConfigured, required bool adapterApplied, String? override}) =>
    override == 'fenced' || override == 'bare' ? override! : (adapterConfigured && adapterApplied ? 'bare' : 'fenced');

/// The "To review" list's bulk approvals and main-category chips (AppModel; the screen checks `is`).
abstract class ReviewServices {
  /// (id, label) of the book's categories (the default set when the book is not open).
  List<(String, String)> get categoryChoices;

  /// The main category shown for [it] (its own, else the book's first).
  String categoryOf(Processed it);

  /// The book's save calls (the review screen uses the same), or null when the book is not open.
  ReceiptStore? get receiptStore;

  /// Sets [it]'s main category from the list's chip (the receipt is not opened).
  void setCategory(Processed it, String category);

  /// The receipts "Approve green" / "Approve all" would save now ([all]: questioned ones too).
  List<Processed> approvable({required bool all});

  /// Saves them through the review screen's save path, oldest first. Every one counts at once (the core's
  /// default, pass15); duplicates are resolved later in Book > Find duplicates.
  Future<BulkApproval> approve({required bool all});

  /// Undo of one approval: each of its receipts back out of the book (newest first), back to "To review".
  Future<int> undoApproval(BulkApproval a);
}

/// What one bulk approval saved: (receipt, event id) in save order.
class BulkApproval {
  BulkApproval(this.saved, [this.undoId]);
  final List<(Processed, String)> saved;

  /// The batch's one undo action (core apply_batch), null when nothing was applied.
  final int? undoId;
}

/// What the Settings tab needs.
abstract class SettingsServices implements Listenable {
  PlatformDefaults get platform;
  AppSettings get settings;
  Future<void> saveSettings();
  ValueNotifier<bool> get developer;

  String get modelPath;

  /// `adapter.gguf (12.3 MB)` when `<root>/models/adapter.gguf` exists (extract only), else null.
  String? get adapterInfo;

  /// The format the next extract uses (fenced | bare): the override, or auto from the adapter state.
  String get extractFormat;
  bool get modelPresent;
  int? get modelSize;
  bool get modelLoaded;
  bool get modelLoading;
  DateTime? get modelLoadStarted;
  String get loadInfo;
  bool get gpuFallback;
  String? get modelSha;
  Future<void> ensureModelLoaded();
  void checkModel();

  String get coreInfo;
  String get ocrInfo;
  String get memInfo;
  List<String> get memoryWarnings;
  String get bookStatus;
  bool get bookOpenFailed;
  bool get canBackUp;

  /// (zip path, size text)
  Future<(String, String)> exportData();
  Future<String> backupBook();
  Future<void> resetBook();

  /// Effective load settings (settings.json over the platform defaults).
  int get effectiveGpuLayers;
  int get effectiveThreads;
  int get effectiveCtx;

  /// n_ctx without a settings override: by the phone's physical memory ([contextForMemory]).
  int get defaultCtx;

  /// A receipt or the model step is running (Delete all is disabled meanwhile).
  bool get busy;
  Future<WipeCounts> wipeCounts();

  /// "Export first": the data-set zip and a book backup, both at `<root>` level; returns the file names.
  Future<List<String>> exportFirst();

  /// Deletes the chosen parts (never `<root>/models`), logs to `<root>/reset-log.jsonl`; returns the
  /// receipts left (0).
  Future<int> wipe({required bool dataset, required bool book, required bool exportedFirst});
}

/// Delete for single scans (Scan history result page, review screen): AppModel implements it; pages check `is`.
abstract class ScanDeleteServices {
  /// The book row saved from [it] (final.json event id, else the photo's sha256), if any.
  Future<ScanLink> scanLink(Processed it);

  /// Deletes [it]'s data-set folder (photo, OCR, result; cannot be undone), and with [removeRow] its book
  /// row (store op delete_row: one undo step). stats.json is rebuilt; Book and Summary refresh.
  Future<ScanDeleteResult> deleteScan(Processed it, {required ScanLink link, required bool removeRow});

  /// Store op undo (brings back the book row of the last scan delete).
  Future<void> undoRowDelete();
}

class AppModel extends AppServices
    implements ScanServices, SettingsServices, ModelFileServices, ScanDeleteServices, ReviewServices, PhotoServices, BookPhotoServices, PackHost {
  AppModel({PlatformDefaults? platform, this.env = const AppEnv(), ModelGate? gate})
      : platform = platform ?? PlatformDefaults.current(),
        modelGate = gate ?? ModelGate.instance;

  /// One model call at a time, shared with the chat (a receipt queued behind a chat turn waits here).
  final ModelGate modelGate;

  final AppEnv env;
  @override
  final PlatformDefaults platform;
  @override
  Directory? root; // app external files dir (Android) / documents (iOS)
  Directory? support; // application support dir (settings.json, queue file, OCR models)
  @override
  CoreEngine? engine;
  ModelRuntime? runtime;
  @override
  String coreInfo = 'starting core...';
  String modelInfo = '';
  @override
  String loadInfo = '';
  @override
  bool modelLoaded = false;
  bool loading = false;
  @override
  DateTime? modelLoadStarted;
  @override
  String ocrInfo = 'OCR not initialised';
  bool ocrReady = false;
  List<String> ocrEngines = const [];
  @override
  final items = <Processed>[];
  @override
  final interrupted = <Interrupted>[];
  @override
  final history = <Processed>[];
  @override
  bool busy = false;
  String progress = '';
  String exportInfo = '';
  Map<String, Object?> memBeforeLoad = {}, memAfterLoad = {};
  @override
  String memInfo = '';
  String prepareInfo = '';
  @override
  final memoryWarnings = <String>[];
  DateTime? lastWarning;
  @override
  bool gpuFallback = false;
  String? gpuError;
  @override
  String? modelSha;

  /// Book open in progress (the shell shows a spinner on the Book tab's status).
  bool bookOpening = false;

  /// The settings of the last load attempt (meta.json load_settings).
  Map<String, Object?> loadSettings = {};

  /// One-time notice for the shell: an old-schema book was replaced (the backup file name), or the book
  /// was migrated ([migratedNotice]).
  final notice = ValueNotifier<String?>(null);

  @override
  AppSettings settings = AppSettings();
  @override
  final developer = ValueNotifier<bool>(false);
  @override
  final bookRevision = ValueNotifier<int>(0);

  Completer<void>? _loadDone;
  Processed? _current;
  AppLifecycleListener? _lifecycle;
  bool _initialised = false, _settingsRead = false;

  void _changed() => notifyListeners();

  String get activeOcrEngine => settings.ocrEngineName ?? ocrEngine;

  // ---- AppServices
  @override
  BookStore? get book => BookStore.current;
  @override
  String get bookStatus => BookStore.status;
  @override
  bool get bookOpenFailed => BookStore.openFailed;
  @override
  bool get modelLoading => loading;
  @override
  bool get canBackUp => BookStore.current != null;
  @override
  String? bookStart;

  Future<void> _readBookStart() async {
    try {
      final s = (await BookStore.current?.op({'op': 'info'}))?['book_start'];
      bookStart = s is String ? s : null;
    } catch (_) {}
  }

  @override
  Map<String, Object?> get prefs => Map.unmodifiable(settings.toJson());

  @override
  Future<void> setPref(String key, Object? value) async {
    if (key == 'version') return;
    value == null ? settings.values.remove(key) : settings.values[key] = value;
    if (key == 'developer') developer.value = value == true;
    await saveSettings();
  }

  @override
  String? get scanBlocker {
    if (root == null || runtime == null) return 'core';
    if (!ocrReady) return 'ocr';
    return null; // no model (or the switch off): no-AI mode, code fills what it can

  }

  // ---- settings.json (before the first frame)
  File get settingsFile => File('${support!.path}/settings.json');

  /// Reads settings.json; call before runApp so theme, language and the last tab apply at once.
  Future<void> readSettings() async {
    if (_settingsRead) return;
    _settingsRead = true;
    try {
      support = await (env.supportDir ?? getApplicationSupportDirectory)();
      settings = await AppSettings.read(settingsFile);
    } catch (e) {
      debugPrint('POC support dir failed: $e');
    }
    developer.value = settings.developer && developerUi(); // the store build has no developer mode
    developer.addListener(() {
      if (settings.developer == developer.value) return;
      settings.developer = developer.value;
      saveSettings();
    });
  }

  @override
  Future<void> saveSettings() async {
    settings.developer = developer.value;
    if (support != null) {
      try {
        await settings.write(settingsFile);
      } catch (e) {
        debugPrint('POC settings.json write failed: $e');
      }
    }
    _changed();
  }

  @override
  int get effectiveGpuLayers {
    // the iOS simulator's Metal is incomplete (ggml aborts): always CPU there, whatever the settings say
    if (platform.isSimulator || nativeSimulator) return 0;
    return settings.nGpuLayers ?? ((settings.useGpu ?? platform.gpu) ? -1 : 0);
  }

  /// The native side says this is a simulator (chobo/sys deviceState.simulator); the environment
  /// variable check in PlatformDefaults is not reliable for every launch path.
  bool nativeSimulator = false;
  @override
  int get effectiveThreads => settings.nThreads ?? platform.threads;
  @override
  int get effectiveCtx => settings.nCtx ?? defaultCtx;
  @override
  int get defaultCtx => platform.ctxFor(physicalMemory);

  /// The n_ctx the model was loaded with (each chat turn must fit it).
  @override
  int? get chatContextSize => modelLoaded ? (loadSettings['n_ctx'] as int? ?? effectiveCtx) : null;

  // ---- start
  Future<void> init() async {
    if (_initialised) return;
    _initialised = true;
    await readSettings();
    final native = env.startRuntime == null && env.startEngine == null;
    if (native) {
      try {
        nativeSimulator = (await Sys.deviceState())['simulator'] == true;
      } catch (_) {}
    }
    root = await (env.rootDir ?? (() async => Platform.isAndroid ? await getExternalStorageDirectory() : await getApplicationDocumentsDirectory()))();
    await _dirs.ensure('models');
    if (native) await PrivateDirs.mark(); // idempotent; launch already ran it natively
    try {
      if (env.startRuntime != null) {
        runtime = await env.startRuntime!();
      } else {
        engine = await (env.startEngine ?? () => CoreEngine.start(config: jsonEncode({'threads': 4})))();
        runtime = CoreRuntime(engine!);
      }
      coreInfo = 'core ${jsonDecode(runtime!.version)['core']} · spec ${runtime!.specHash.substring(0, 12)}';
    } catch (e) {
      coreInfo = 'core failed: $e';
    }
    checkModel();
    await _readModelGate();
    if (_packs) await _initPacks(); // after the memory gate: nothing is asked of the system below the floor
    // auto-load in the background: Book, Summary and manual entry do not wait for it (switch on only; never on a
    // phone below the memory floor, nor after a load that failed or was killed: Settings offers Try again)
    if (runtime != null && modelPresent && modelEnabled && modelBlock == null) unawaited(load());
    await _resumeWipe(); // before the book opens
    if (engine != null) {
      bookOpening = true;
      _changed();
      // the core migrates an older book off the launch path ("Updating your book…", lib/store/book_migrator.dart)
      await _openBook();
      await _readBookStart();
      bookOpening = false;
      bookChanged();
    }
    await _findInterrupted();
    await _resumeRemoveAllPhotos();
    await _resumePhotoCopies();
    await sweepPhotos(); // photos no live row references any more (core orphan_photos), past the undo window
    await _sweepScanCopies();
    if (env.datasetOn) {
      try {
        final f = readScanFolders(root!, skip: {for (final it in items) ?it.datasetDir});
        history
          ..clear()
          ..addAll(f.history);
        // finished but neither saved nor discarded: back into "To review" (review screen, Save)
        items.addAll(f.restored);
      } catch (e) {
        debugPrint('POC scan history: $e');
      }
    }
    await _loadCategories();
    // the book is open: the chat prefix is built from its real categories (never defaultCategories),
    // once the model is ready for scanning; later only when the categories change
    _bookReady = true;
    bookRevision.addListener(_onBookRevision);
    _scheduleChatPrefix();
    for (final it in items.where((i) => i.finished && i.category == null).toList()) {
      await _classify(it);
    }
    Sys.onMemoryWarning(_onMemoryWarning);
    memInfo = Sys.fmt(await Sys.memory());
    unawaited(refreshFreeSpace()); // shown next to the model switch
    try {
      final r = await (env.ocrInit ?? (d) => Ocr.init(d))(Directory('${support?.path ?? root!.path}/ocr'));
      ocrReady = true;
      ocrEngines = [for (final e in (r['engines'] as List? ?? const [])) '$e'];
      ocrInfo = 'OCR ready: engines ${r['engines']}, using $activeOcrEngine';
    } catch (e) {
      ocrInfo = 'OCR init failed: $e';
    }
    debugPrint('POC init: $coreInfo | $ocrInfo | root=${root!.path}');
    _changed();
  }

  // ---- book migration ("Updating your book…"; lib/store/book_migrator.dart)
  /// The core's migration as the "Updating your book…" state (BookStore.open calls it only when the core says a
  /// migration is pending).
  final migration = BookMigrationController();
  @override
  ValueListenable<BookMigrationState> get bookMigration => migration.state;
  @override
  void bookMigrationNoticeShown() => migration.noticeShown();

  // ---- book
  /// The book was made by a newer app (core `schema_too_new`): the shell shows "update the app" on every tab
  /// (lib/app/shell.dart NewerBookPanel). The book file is never touched.
  final newerBook = ValueNotifier<bool>(false);
  @override
  ValueListenable<bool> get bookTooNew => newerBook;

  /// Opens the book. A book from an older test schema is copied aside as
  /// `book/backup-<UTC>Z-old-schema.sqlite` (plain file copies), deleted and started anew, with a
  /// one-time notice. A NEWER book ([isNewerBook]) is left exactly as it is: [newerBook]. Other open errors keep
  /// the book and show "reset book" (developer builds, which asks first).
  Future<void> _openBook() async {
    try {
      final b = await BookStore.open(engine!, root!, onMigrate: migration.migrate);
      newerBook.value = false;
      // the one-time "book updated" notice comes from the migration state (shell); the line sources the
      // migration left are filled in the background, never on the launch path
      final mig = BookStore.lastMigration;
      if (mig != null) debugPrint('POC book migrated from schema ${mig.from} to ${mig.to}; pre-migration copy ${mig.backup}');
      unawaited(_fillSources(b));
    } on BookMigrationFailed {
      return; // the book is kept at its version; the failed state says so (Book / Summary / Scan wait)
    } catch (e) {
      // a book from a newer app: nothing below runs (no copy, no delete, no new book); the shell says so
      if (isNewerBook(e)) {
        newerBook.value = true;
        return;
      }
      if (!isSchemaError(e)) return; // failure shown via BookStore.status / openFailed
      try {
        await engine!.storeClose();
      } catch (_) {}
      final ts = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[-:]'), '').split('.').first;
      final name = 'backup-${ts}Z-old-schema.sqlite';
      final dir = '${root!.path}/book';
      for (final sfx in ['', '-wal', '-shm']) {
        final f = File('$dir/book.sqlite$sfx');
        if (f.existsSync()) await f.copy('$dir/$name$sfx');
      }
      for (final sfx in ['', '-wal', '-shm', '-journal']) {
        final f = File('$dir/book.sqlite$sfx');
        if (f.existsSync()) await f.delete();
      }
      debugPrint('POC old-schema book ($e) saved as $name; starting a new book');
      try {
        await BookStore.open(engine!, root!);
        notice.value = name;
      } catch (e2) {
        debugPrint('POC new book failed too: $e2');
      }
    }
  }

  /// A store open failure caused by an OLD test schema (not I/O, not a missing core feature): the book is copied
  /// aside and a new one started. A NEWER book (`schema_too_new`: made by a newer app; core pass15g refuses it on
  /// every open, `defer_migration` included) is never replaced: the open fails and the book stays as it is.
  static bool isSchemaError(Object e) {
    if (isNewerBook(e)) return false;
    final s = e is ChoboError ? e.detail : '$e';
    // a failed migration keeps the book as it is (never replaced): the open fails and Settings says so
    if (s.contains('migration_failed')) return false;
    return RegExp(r'schema_too_old|schema[ _]?mismatch|schema version|no such (table|column)|duplicate column',
            caseSensitive: false)
        .hasMatch(s);
  }

  /// The open failed because the book was made by a newer app (core pass15g `schema_too_new`, on every open).
  static bool isNewerBook(Object e) =>
      e is ChoboError ? (e.code == 'schema_too_new' || e.detail.contains('schema_too_new')) : '$e'.contains('schema_too_new');

  @override
  Future<void> resetBook() async {
    if (engine == null || root == null) return;
    await BookStore.reset(engine!, root!);
    migration.reset(); // a failed update no longer blocks Book / Summary / Scan: a new book
    await _openBook();
    bookChanged();
    _changed();
  }

  /// Fills the line sources a migration left (`fill_sources`, 200 at a time) until none remain; in the
  /// background (sources are otherwise computed when a receipt is viewed). Completes when done (tests).
  Future<int> _fillSources(BookStore b) => fillingSources = b.fillSources();

  /// The running (or last) background fill of line sources.
  Future<int> fillingSources = Future.value(0);

  @override
  Future<String> backupBook() async {
    final b = BookStore.current;
    if (b == null) throw StateError('book not open');
    final r = await b.backup(DateTime.now().toUtc());
    return '${r['path'] ?? r}';
  }

  // ---- model
  // Bundled: the model AND the add-on are read from the app bundle; everything the app writes (the sha
  // cache, the prefix states) stays in Documents/models (a phone's bundle is read-only).
  bool get _bundled => env.deliveryKind == ModelDeliveryKind.bundled;

  // Packs (store-packs builds): the files are the system's (url(for:) paths, resolved once per process by
  // [packs]); present = both packs local AND verified against the pins. Nothing of the model is in Documents.
  bool get _packs => env.deliveryKind == ModelDeliveryKind.packs;

  /// Whether a download requested earlier may resume at launch without a tap: the app (lib/app/shell.dart) sets it
  /// to the subscription's rule in the store build with the paywall; default: always (no paywall).
  bool Function() packResumeAllowed = () => true;

  /// The asset-pack delivery (packs builds; created on first use, never touches the platform before the memory
  /// gate passes).
  late final PackDelivery packs = PackDelivery(
    platform: env.packPlatform ?? ChannelPackPlatform(),
    mayResume: () => packResumeAllowed(),
    memoryOk: () => physicalMemory != null && !deviceTooSmall,
    cache: PackVerifyCache.at(() => File('${support?.path ?? root?.path ?? '.'}/model-verified.json')),
    stat: env.packStat,
    modelPin: env.modelSha256,
    adapterPin: env.adapterSha256 ?? kAdapterSha256,
    notify: () => settings.values['pack_notify'] == true,
    readySeen: () => settings.values['pack_ready_seen'] == kModelPackId,
    markReadySeen: () => setPref('pack_ready_seen', kModelPackId),
    recordDescriptor: kPackProbe,
    addonFirst: kPackProbe, // the probe: the small pack first, so its failure shows in minutes
    registry: PackRegistry.at(() => File('${support?.path ?? root?.path ?? '.'}/packs-requested.json')),
    freeSpace: () async {
      try {
        return await (env.freeSpace ?? Sys.freeSpace)();
      } catch (_) {
        return null;
      }
    },
  );
  @override
  ModelDelivery get packDelivery => packs;
  AppLifecycleListener? _packLifecycle;

  String _packPath(String? p) => p ?? '/nonexistent/asset-pack-not-local';
  File get modelFile => File(_packs
      ? _packPath(packs.paths?.model)
      : _bundled
          ? bundledModelPath(modelFileName, executable: env.bundleExecutable)
          : '${root!.path}/models/$modelFileName');
  File get adapterFile => File(_packs
      ? _packPath(packs.paths?.adapter)
      : _bundled
          ? bundledModelPath(adapterFileName, executable: env.bundleExecutable)
          : '${root!.path}/models/$adapterFileName');
  @override
  String get modelPath => root == null ? 'models/$modelFileName' : modelFile.path;
  @override
  bool get modelPresent => root != null && (_packs ? packs.aiState == AiModelState.ready : modelFile.existsSync());
  @override
  int? get modelSize => modelPresent ? (_packs ? kModelBytes : modelFile.lengthSync()) : null;
  @override
  String? get adapterInfo => root != null && adapterFile.existsSync()
      ? '$adapterFileName (${(adapterFile.lengthSync() / 1e6).toStringAsFixed(1)} MB) · extract only · '
          '${modelLoaded ? (adapterSha == null ? 'not in the loaded model' : 'loaded, sha256 ${adapterSha!.substring(0, 16)}') : 'loads with the model'}'
      : null;

  /// The loaded adapter's sha256 (core metrics), null when the model runs without one.
  String? adapterSha;

  @override
  String get extractFormat => chooseExtractFormat(
      adapterConfigured: root != null && adapterFile.existsSync(),
      adapterApplied: adapterSha != null, // the last load's core metrics: null = no adapter in the model
      override: settings.extractFormat);

  @override
  void checkModel() {
    if (root == null) return;
    final m = modelFile;
    modelInfo = m.existsSync()
        ? 'model: ${m.path}\n${(m.lengthSync() / 1e9).toStringAsFixed(3)} GB'
        : 'model missing: push it to ${m.path}';
    modelInfo += adapterFile.existsSync() ? '\nadapter: ${adapterFile.path}' : '\nadapter: none (base model)';
    try {
      final c = _shaCache;
      if (modelSha == null && c.existsSync()) modelSha = (jsonDecode(c.readAsStringSync()) as Map)['sha256'] as String?;
    } catch (_) {}
    _changed();
  }

  /// OS memory warning: level 1 (saved states out of RAM) first, level 3 (model unloaded) if a
  /// second warning follows within 10 s.
  Future<void> _onMemoryWarning() async {
    final now = DateTime.now();
    final level = lastWarning != null && now.difference(lastWarning!) < const Duration(seconds: 10) ? 3 : 1;
    lastWarning = now;
    String note = '${now.toUtc().toIso8601String()} memory warning -> chobo_memory_pressure($level)';
    if (loading && level == 3) _pressureInLoad = true;
    try {
      await runtime?.memoryPressure(level);
      if (level == 3) {
        modelLoaded = false;
        _chatPrefixFor = null; // the core dropped the model and its prepared prefixes
      }
    } catch (e) {
      note += ' failed: $e';
    }
    memoryWarnings.add(note);
    debugPrint('POC $note');
    _changed();
  }

  @override
  Future<void> ensureModelLoaded() async {
    if (modelLoaded) return;
    if (!modelEnabled) throw ModelUnavailable('off');
    if (runtime == null) throw ModelUnavailable('core', coreInfo);
    if (!modelPresent) throw ModelUnavailable('missing', modelPath);
    if (modelBlock != null) throw ModelUnavailable(modelBlock!, loadFailure ?? '');
    await load();
    if (!modelLoaded) throw ModelUnavailable('failed', loadInfo.replaceFirst('load failed: ', ''));
  }

  /// chobo_model_load with the effective settings; one automatic retry on the CPU when a GPU load
  /// fails. Concurrent calls (auto-load, Scan, Settings) wait for the same load.
  Future<void> load() async {
    if (_loadDone != null) return _loadDone!.future;
    if (runtime == null || !modelPresent || modelLoaded || !modelEnabled || modelBlock != null) return;
    final done = _loadDone = Completer<void>();
    _pressureInLoad = false;
    try {
      await _load();
    } catch (e) {
      // e.g. the model file went between the check and the load: never a stuck "loading" (callers do not await)
      loadInfo = 'load failed: $e';
      loading = false;
      modelLoadStarted = null;
      _changed();
    } finally {
      if (_pressureInLoad && modelLoaded) {
        // the OS warned twice within 10 s during the load (level 3): a phone at its limit; never kept loaded
        try {
          await runtime?.unloadModel();
        } catch (_) {}
        modelLoaded = false;
        loadInfo = 'load failed: memory pressure during the load';
      }
      if (modelLoaded) {
        await _writeLoadMarker(null);
      } else {
        await _rememberFailedLoad(_pressureInLoad ? 'memory' : loadInfo.replaceFirst('load failed: ', ''));
      }
      _loadDone = null;
      done.complete();
    }
  }

  // ---- the model gate: devices below the memory floor, and a remembered failed load
  /// The phone's physical memory in bytes (ProcessInfo.physicalMemory through chobo/sys), null when unknown.
  int? physicalMemory;

  /// The reason of the last failed (or killed) load, remembered across launches; null = none.
  String? loadFailure;
  bool _pressureInLoad = false;

  /// The phone is below [AppEnv.minPhysicalMemory]: the model is never loaded (unknown memory: not blocked).
  bool get deviceTooSmall => physicalMemory != null && physicalMemory! < env.minPhysicalMemory;

  /// null (the model may load) | `device` (below the memory floor) | `failed` (the last load failed or was
  /// killed; no automatic retry, Settings offers Try again).
  /// Packs builds: an unknown memory reading counts as below the floor (no pack is ever requested then).
  @override
  bool get belowMemoryFloor => deviceTooSmall;

  @override
  String? get modelBlock => deviceTooSmall || (_packs && physicalMemory == null) ? 'device' : loadFailure != null ? 'failed' : null;

  @override
  bool get aiAvailable => modelEnabled && modelPresent && modelBlock == null;

  File? get _loadMarkerFile => support == null ? null : File('${support!.path}/model-load.json');

  Future<void> _writeLoadMarker(Map<String, Object?>? v) async {
    final f = _loadMarkerFile;
    if (f == null) return;
    try {
      if (v == null) {
        if (f.existsSync()) f.deleteSync();
      } else {
        await f.writeAsString(jsonEncode({...v, 'utc': DateTime.now().toUtc().toIso8601String()}), flush: true);
      }
    } catch (e) {
      debugPrint('POC load marker: $e');
    }
  }

  Future<void> _rememberFailedLoad(String reason) async {
    loadFailure = reason.isEmpty ? 'failed' : reason;
    await _writeLoadMarker({'state': 'failed', 'reason': loadFailure});
    debugPrint('POC load gate: failed load remembered ($loadFailure); no automatic retry');
    _changed();
  }

  /// At launch: the physical memory, and the marker of the last load (`loading` = the app was killed during it).
  Future<void> _readModelGate() async {
    try {
      final mem = await (env.memory ?? Sys.memory)();
      final p = mem['physical'];
      physicalMemory = p is int && p > 0 ? p : null;
    } catch (_) {
      physicalMemory = null;
    }
    final fake = testPhysicalMemory(); // CHOBO_TEST_PHYS_MEM, debug / profile only (simulator journeys)
    if (fake != null) {
      debugPrint('POC load gate: CHOBO_TEST_PHYS_MEM=$fake replaces the physical memory $physicalMemory (not a release build)');
      physicalMemory = fake;
    }
    final f = _loadMarkerFile;
    try {
      if (f != null && f.existsSync()) {
        final j = jsonDecode(f.readAsStringSync());
        if (j is Map && j['state'] == 'loading') {
          await _rememberFailedLoad('killed during the load');
        } else if (j is Map && j['state'] == 'failed') {
          loadFailure = '${j['reason'] ?? 'failed'}';
        }
      }
    } catch (_) {}
    if (deviceTooSmall) debugPrint('POC load gate: physical memory $physicalMemory < ${env.minPhysicalMemory}: the model is never loaded');
    _changed(); // the reading is known: what depends on it (the subscribe screen's sentence) is shown again
  }

  /// Packs builds, at launch: the local state of the packs (no network) and the check of local files; then the
  /// model loads (auto-load below) once they are verified. A download the user starts later loads the model when
  /// it is verified (the switch on). The lifecycle is counted while a download runs (probe diagnostics).
  Future<void> _initPacks() async {
    var wasReady = false;
    packs.addListener(() {
      final ready = packs.aiState == AiModelState.ready;
      if (ready && !wasReady) checkModel();
      if (ready && !wasReady && runtime != null && modelEnabled && modelBlock == null && !modelLoaded && _initialised && !_packLaunch) unawaited(load());
      wasReady = ready;
      _changed();
    });
    try {
      _packLifecycle ??= AppLifecycleListener(onStateChange: packs.noteLifecycle);
    } catch (_) {} // no binding (pure Dart tests)
    _packLaunch = true;
    try {
      await packs.check();
    } finally {
      _packLaunch = false;
    }
  }

  /// [_initPacks] runs: init's own auto-load follows it.
  bool _packLaunch = false;

  /// Settings "Try again" after a failed load: forgets it and loads once (never on a phone below the floor).
  @override
  Future<void> retryModelLoad() async {
    if (deviceTooSmall) return;
    loadFailure = null;
    await _writeLoadMarker(null);
    _changed();
    await load();
  }

  Future<void> _load() async {
    final rt = runtime!;
    loading = true;
    modelLoadStarted = DateTime.now();
    loadInfo = 'loading...';
    _changed();
    await _writeLoadMarker({'state': 'loading'}); // still there at the next launch = killed during the load
    memBeforeLoad = await Sys.memory();
    // Model identity cache (Documents/models, documents kind only): the core trusts model_sha256 when size+mtime
    // match and re-hashes (reporting the new hash) when they do not.
    // Bundled: the bundle is sealed by the code signature and its files were checked against the pins at build
    // time (tools/ios/build-store.sh), so the pinned sha256 is passed and the core trusts it without reading the
    // multi-GB file (core runtime.cpp ModelConfig: model_sha256 without size/mtime). No sha cache is read or written.
    final bundled = _bundled;
    // Packs: the files were checked against the pins before this load (PackDelivery, once per pack version, cache
    // keyed on pack id + size + pin); the pin goes to the core with the file's size and mtime, so the core trusts it
    // while the file still has them and hashes again (and reports) when not. The Documents sha cache is not used.
    final packed = _packs;
    final st = modelFile.statSync();
    final size = st.size, mtime = st.modified.millisecondsSinceEpoch ~/ 1000;
    final cacheFile = _shaCache;
    Map<String, Object?>? cached;
    try {
      if (!bundled && !packed && cacheFile.existsSync()) cached = jsonDecode(cacheFile.readAsStringSync()) as Map<String, Object?>;
    } catch (_) {}
    final packStat = packed ? packs.modelStat : null;
    final hasAdapter = adapterFile.existsSync();
    final requested = effectiveGpuLayers;
    gpuFallback = false;
    gpuError = null;
    adapterSha = null; // set again from the metrics of this load
    Map<String, Object?> spec(int gpuLayers) => {
          'model': modelFile.path,
          if (bundled)
            'model_sha256': env.modelSha256
          else if (packed) ...{
            'model_sha256': env.modelSha256,
            if (packStat != null) ...{'model_size': packStat.size, 'model_mtime': packStat.mtime},
          } else if (cached?['sha256'] is String) ...{
            'model_sha256': cached!['sha256'],
            'model_size': cached['size'],
            'model_mtime': cached['mtime'],
          },
          if (hasAdapter) 'adapter': adapterFile.path,
          if ((bundled || packed) && hasAdapter && env.adapterSha256 != null) 'adapter_sha256': env.adapterSha256,
          'n_threads': effectiveThreads,
          'n_ctx': effectiveCtx,
          'n_gpu_layers': gpuLayers, // iOS core patch; ignored by cores without GPU offload
          'load_mode': 'mmap',
          'state_dir': '${root!.path}/models/states',
        };
    loadSettings = {'n_gpu_layers': requested, 'n_threads': effectiveThreads, 'n_ctx': effectiveCtx, 'gpu_fallback': false};
    try {
      int ms;
      try {
        ms = await rt.loadModel(spec(requested));
      } catch (e) {
        if (requested == 0) rethrow;
        // the graphics chip failed: once more on the CPU
        gpuFallback = true;
        gpuError = '$e';
        debugPrint('POC GPU load failed ($e); retrying with n_gpu_layers 0');
        loadSettings = {...loadSettings, 'n_gpu_layers': 0, 'n_gpu_layers_requested': requested, 'gpu_fallback': true, 'gpu_error': '$e'};
        ms = await rt.loadModel(spec(0));
      }
      String metrics = '';
      try {
        metrics = await rt.metrics();
      } catch (_) {}
      bool modelChanged = false;
      String? packMismatch;
      try {
        final sha = (jsonDecode(metrics) as Map)['model_sha256'];
        if (packed && sha is String && sha != env.modelSha256) packMismatch = sha;
        if (sha is String) modelSha = sha;
        final asha = (jsonDecode(metrics) as Map)['adapter_sha256'];
        adapterSha = asha is String ? asha : null;
        if (!bundled && !packed && sha is String && (cached?['sha256'] != sha || cached?['size'] != size || cached?['mtime'] != mtime)) {
          modelChanged = cached != null;
          await cacheFile.writeAsString(jsonEncode({'sha256': sha, 'size': size, 'mtime': mtime}), flush: true);
        }
      } catch (_) {}
      if (packMismatch != null) {
        // the core hashed again (size or mtime changed) and the file is not the pinned model: never used
        try {
          await rt.unloadModel();
        } catch (_) {}
        await packs.rejectLoaded(packMismatch);
        throw StateError('the AI model file is not the pinned one (sha256 $packMismatch)');
      }
      if (packed) {
        packs.diag
          ..loadSeconds = ms / 1000
          ..nCtx = loadSettings['n_ctx'] as int?
          ..physicalMemory = physicalMemory;
        unawaited(packs.noteLoaded()); // the new model is verified and loaded: now the old pack ids of ours go
      }
      // Saved extract prefix state: imported from the file when it matches (model, adapter, prompt
      // prefix, llama build; the core checks and rebuilds otherwise), exported so app restarts reuse it.
      // Every receipt then starts from this prefix (cached_tokens = prefix length).
      // The core's mode_prepare rebuilds a refused state without saying so (pass15g chobo.cpp:355-364), so the
      // app keeps `extract.state.identity` (what the saved state was built from: [prefixIdentity]) and, after an
      // import, reads the core's metrics (`states.extract.file` is the imported path, "" after a rebuild). A
      // stale or refused state is rebuilt once and SAVED, so the next launch imports it (P15-CHANGES "Prefix
      // state identity").
      final stateFile = File('${root!.path}/models/states/extract.state');
      try {
        await _dirs.ensure('models'); // models/ itself only through PrivateDirs (marked)
        await stateFile.parent.create(recursive: true);
        final idFile = File('${stateFile.path}.identity');
        final identity = prefixIdentity(rt, metrics);
        final had = stateFile.existsSync();
        String? savedId;
        try {
          if (idFile.existsSync()) savedId = idFile.readAsStringSync();
        } catch (_) {}
        // stale: the identity differs, or there is none (a state saved before this file existed: offered once,
        // kept only when the core reports it imported)
        final stale = savedId != null && savedId != identity;
        final offer = had && !stale && !modelChanged;
        final pms = await rt.modePrepare({'mode': 'extract', if (offer) 'state_file': stateFile.path});
        var imported = false;
        if (offer) {
          final file = await _preparedStateFile(rt, 'extract');
          imported = file == stateFile.path || (file == null && savedId == identity);
        }
        String exp = '';
        if (!imported) {
          // the identity goes first: an export that fails half way never leaves a file the identity vouches for
          if (idFile.existsSync()) idFile.deleteSync();
          exp = ', exported in ${await rt.modeStateExport('extract', stateFile.path)} ms';
          idFile.writeAsStringSync(identity, flush: true);
        } else if (savedId == null) {
          idFile.writeAsStringSync(identity, flush: true);
        }
        prefixExports += imported ? 0 : 1;
        final how = imported
            ? 'imported'
            : offer
                ? 'rebuilt (saved state refused by the core)'
                : had
                    ? 'computed (saved state stale)'
                    : 'computed';
        prepareInfo = 'extract prefix $how in $pms ms$exp';
      } catch (e) {
        prepareInfo = 'extract prefix state failed: $e';
      }
      // The chat prefix is NOT built here: "model ready" (Scan, Settings, onboarding) waits only for the
      // extract prefix. It is built afterwards from the open book's categories (_scheduleChatPrefix).
      _chatPrefixFor = null; // a new load holds no chat prefix yet
      if (modelChanged) _chatModelChanged = true;
      modelLoaded = true; // ready for scanning after the extract prefix state
      memAfterLoad = await Sys.memory();
      memInfo = Sys.fmt(memAfterLoad);
      final gpu = gpuFallback ? 'n_gpu_layers $requested failed, CPU fallback (gpu_fallback: true): $gpuError\n' : 'n_gpu_layers $requested\n';
      loadInfo = 'loaded in $ms ms; $prepareInfo\n${gpu}memory: $memInfo\n$metrics';
    } catch (e) {
      loadInfo = 'load failed: $e${gpuFallback ? ' (after GPU failure: $gpuError)' : ''}';
      if (packed) packs.diag.errors.add(loadInfo);
    }
    debugPrint('POC load: $loadInfo');
    if (modelLoaded) debugPrint('POC footprint: ${footprintLine(memBeforeLoad, memAfterLoad, bundled: bundled)}');
    loading = false;
    modelLoadStarted = null;
    _changed();
    _scheduleChatPrefix();
  }

  // ---- the chat prompt prefix (lib/chat/chat_prompt_state.dart), apart from "model ready"
  /// The book is open and its categories read (end of [init]).
  bool _bookReady = false;

  /// The categories of the chat prefix prepared in the loaded model (null: none yet).
  List<ChatCategory>? _chatPrefixFor;

  /// The model hash changed at a load: the next chat prefix is computed and exported again.
  bool _chatModelChanged = false;
  Future<void>? _chatPrefixRun;
  bool _chatBuilding = false;

  /// The last chat prefix status (developer view; also a line of [loadInfo]).
  String chatPrefixInfo = '';

  /// The number of chat prefix builds (imports or computes) since launch (tests, diagnostics).
  int chatPrefixBuilds = 0;

  /// The chat prefix is being built in the background (tests, diagnostics). Nothing waits for it: a chat
  /// turn or a scan that arrives meanwhile stops it and runs without it (the model gate preempts it); it is
  /// built again afterwards. So Chat shows no "Getting chat ready…" for it ([chatPreparing] stays false).
  bool get chatPrefixBuilding => _chatBuilding;

  /// The prefix check must run again when the running one ends (the book changed meanwhile, or user work
  /// stopped it).
  bool _chatPrefixAgain = false;

  /// A book change (a save, a category change): the chat prefix is checked again in the background. A save
  /// never waits for it: the book runs on its own isolate.
  void _onBookRevision() {
    if (_chatPrefixRun != null) {
      _chatPrefixAgain = true;
    } else {
      _scheduleChatPrefix();
    }
  }

  /// Starts the chat prefix in the background when chat is in this build, the model is loaded and the
  /// book is open, after [AppEnv.chatPrefixDelay] without scans. Never while receipts are being read
  /// ([_drain] calls again when the queue is idle), so a scan that waited for the model load goes first,
  /// nor while user work holds the model (it is tried again a little later). A scan or chat turn that
  /// arrives while it is being built preempts it (ModelGate, background).
  void _scheduleChatPrefix() {
    if (!_chatPrefixDue) return;
    _chatTimer?.cancel();
    _chatTimer = Timer(env.chatPrefixDelay, () {
      _chatTimer = null;
      if (!_chatPrefixDue) return;
      if (modelGate.busy) {
        // user work holds the model (a chat turn, an unload): try again later, never queue in front of it
        _chatTimer = Timer(env.chatPrefixDelay > _gateRetry ? env.chatPrefixDelay : _gateRetry, _scheduleChatPrefix);
        return;
      }
      unawaited(_chatPrefix());
    });
  }

  static const _gateRetry = Duration(milliseconds: 200);

  Timer? _chatTimer;

  bool get _chatPrefixDue =>
      env.chat &&
      _bookReady &&
      modelLoaded &&
      _chatPrefixRun == null &&
      (env.prepareChat != null || engine != null) &&
      !busy &&
      !items.any((i) => !i.finished);

  /// The running (or a new) chat prefix check: reads the categories, builds only when they differ from
  /// the prepared ones.
  Future<void> _chatPrefix() => _chatPrefixRun ??= _chatPrefixNow().whenComplete(() {
        _chatPrefixRun = null;
        if (_chatPrefixAgain) {
          _chatPrefixAgain = false;
          _scheduleChatPrefix();
        }
      });

  Future<void> _chatPrefixNow() async {
    final cats = await (env.chatCategories ?? _bookChatCategories)();
    if (cats == null || !modelLoaded) return;
    final had = _chatPrefixFor;
    if (had != null && _sameCategories(had, cats)) return;
    final prepare = env.prepareChat ?? (engine == null ? null : _prepareChatOnEngine);
    if (prepare == null) return;
    _chatTimer?.cancel();
    _chatTimer = null;
    _chatBuilding = true;
    _changed();
    final stop = PrefixStop();
    // background: a scan, a chat turn or an unload goes first, and preempts it while it runs
    final release = await modelGate.acquire('prepare', background: true, onPreempt: stop.stop);
    try {
      if (!modelLoaded || !_modelWanted) return; // unloaded meanwhile: the next load schedules again
      if (stop.stopped) {
        _chatPrefixAgain = true;
        return;
      }
      final changed = _chatModelChanged;
      try {
        chatPrefixInfo = await prepare(cats, changed, stop);
      } on PrefixStopped {
        // user work wanted the model: nothing was kept; built again once the model is free
        chatPrefixInfo = 'chat prefix stopped for user work; built again later';
        chatPrefixStops++;
        _chatPrefixAgain = true;
        debugPrint('POC $chatPrefixInfo');
        return;
      } catch (e) {
        chatPrefixInfo = 'chat prefix failed: $e';
      }
      chatPrefixBuilds++;
      // also after a failure: retried only when the categories (or the model) change, never in a loop
      _chatPrefixFor = cats;
      _chatModelChanged = false;
      final lines = loadInfo.split('\n')..removeWhere((l) => l.startsWith('chat prefix'));
      if (lines.first.startsWith('loaded in')) loadInfo = (lines..insert(1, chatPrefixInfo)).join('\n');
      debugPrint('POC $chatPrefixInfo');
    } finally {
      release();
      _chatBuilding = false;
      _changed();
    }
  }

  /// Chat prefix builds stopped for user work since launch (tests, diagnostics).
  int chatPrefixStops = 0;


  Future<List<ChatCategory>?> _bookChatCategories() async {
    final b = BookStore.current;
    return b == null ? null : BookStoreChatBook(b).categories();
  }

  Future<String> _prepareChatOnEngine(List<ChatCategory> categories, bool modelChanged, PrefixStop stop) =>
      prepareChatPromptState(engine!, root!,
          categories: categories, modelChanged: modelChanged, stop: stop, nCtx: chatContextSize);

  static bool _sameCategories(List<ChatCategory> a, List<ChatCategory> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Before a chat turn: the model only. The turn never waits for the chat prefix: without one (not built
  /// yet, or being built: the turn's gate preempts the build) the core reads the whole prompt, which is
  /// slower but the same answer. A prefix that is missing or stale (the categories changed without a book
  /// change) is (re)built in the background afterwards.
  @override
  Future<void> ensureChatReady() async {
    await ensureModelLoaded();
    if (!env.chat || !_bookReady) return;
    if (_chatPrefixRun != null) {
      _chatPrefixAgain = true;
    } else {
      _scheduleChatPrefix();
    }
  }

  // ---- the model on this phone: the switch, Delete model file, Remove add-on, import, free space
  @override
  bool get modelEnabled => settings.modelEnabled;

  @override
  Future<void> setModelEnabled(bool on) async {
    if (on == settings.modelEnabled) return;
    settings.modelEnabled = on;
    await saveSettings();
    if (on) {
      checkModel();
      if (runtime != null && modelPresent) unawaited(load()); // instant: loads when the file is there
    } else {
      await _unload();
    }
    _changed();
  }

  /// Unloads the engine. A load in progress finishes first. A receipt extract that is running now is
  /// cancelled (only while the scan holds the model gate: CoreEngine sends chobo_cancel once its call runs, and a
  /// pass15f core ignores a cancel with nothing running); the receipt then gets the no-AI code fill. A chat turn finishes
  /// first (the gate is taken for the unload).
  Future<void> _unload() async {
    _unloading = true;
    try {
      await _unloadNow();
    } finally {
      _unloading = false;
    }
  }

  /// An unload is under way (the switch going off, Delete model file, Remove add-on, an import).
  bool _unloading = false;

  /// The model may be used for the next call: the switch is on and no unload is under way.
  bool get _modelWanted => modelEnabled && !_unloading;

  Future<void> _unloadNow() async {
    if (_loadDone != null) await _loadDone!.future;
    final cur = _current;
    if (cur != null && cur.stage == ProcessStage.understanding && !cur.waitingForChat && modelGate.holder == 'scan') runtime?.cancel();
    final release = await modelGate.acquire('unload');
    try {
      await runtime?.unloadModel();
    } catch (e) {
      debugPrint('POC unload: $e');
    } finally {
      release();
    }
    modelLoaded = false;
    _chatPrefixFor = null;
    adapterSha = null;
    loadInfo = '';
    _changed();
  }

  /// Extract prefix exports since launch (tests, diagnostics): 0 on a launch that imported its saved state.
  int prefixExports = 0;

  /// The file the core's prepared [mode] state came from (metrics `states.<mode>.file`: the imported path, ""
  /// when it was computed), or null when the core does not say.
  Future<String?> _preparedStateFile(ModelRuntime rt, String mode) async {
    try {
      final s = ((jsonDecode(await rt.metrics()) as Map)['states'] as Map?)?[mode];
      return s is Map && s['file'] is String ? s['file'] as String : null;
    } catch (_) {
      return null;
    }
  }

  File get _shaCache => File('${root!.path}/models/$modelFileName.sha256.json'); // never in the bundle
  Directory get _statesDir => Directory('${root!.path}/models/states');

  @override
  int? get adapterBytes => root != null && adapterFile.existsSync() ? adapterFile.lengthSync() : null;

  int _size(FileSystemEntity e) {
    try {
      if (e is File) return e.existsSync() ? e.lengthSync() : 0;
      if (e is Directory && e.existsSync()) {
        return e.listSync(recursive: true).whereType<File>().fold(0, (a, f) => a + f.lengthSync());
      }
    } catch (_) {}
    return 0;
  }

  @override
  int get modelFilesBytes => root == null
      ? 0
      : _packs
          ? (modelPresent ? kModelBytes + kAdapterBytes : 0)
          : [modelFile, _shaCache, File('${modelFile.path}.part'), adapterFile, _statesDir].fold(0, (a, e) => a + _size(e));

  @override
  int? freeBytes;

  @override
  Future<int?> refreshFreeSpace() async {
    try {
      freeBytes = await (env.freeSpace ?? Sys.freeSpace)();
    } catch (_) {
      freeBytes = null;
    }
    _changed();
    return freeBytes;
  }

  @override
  Future<SpaceCheck> spaceFor(ModelSource source) async {
    final free = await refreshFreeSpace();
    final have = modelPresent ? modelSize ?? 0 : 0; // a model already there is replaced in place
    return SpaceCheck.forFetch(
        free: free == null ? null : free + have, modelBytes: kModelBytes, twoCopies: source.peakExtraBytes(kModelBytes) > 0);
  }

  /// One line in `<root>/reset-log.jsonl` (the delete-all log) for a model-file action.
  Future<void> _logModelAction(Map<String, Object?> entry) async {
    try {
      await File('${root!.path}/reset-log.jsonl').writeAsString(
          '${jsonEncode({'utc': DateTime.now().toUtc().toIso8601String(), ...entry})}\n',
          mode: FileMode.append,
          flush: true);
    } catch (e) {
      debugPrint('POC reset-log: $e');
    }
  }

  @override
  Future<void> deleteModelFiles() async {
    if (root == null || _bundled) return; // bundled: the files are part of the app (read-only), nothing to delete
    if (_packs) return _deletePacks();
    final bytes = modelFilesBytes;
    await _unload(); // unload first, then delete
    final deleted = <String>[];
    for (final f in [modelFile, _shaCache, File('${modelFile.path}.part'), adapterFile]) {
      try {
        if (f.existsSync()) {
          f.deleteSync();
          deleted.add(f.uri.pathSegments.last);
        }
      } catch (e) {
        debugPrint('POC delete ${f.path}: $e');
      }
    }
    try {
      if (_statesDir.existsSync()) {
        _statesDir.deleteSync(recursive: true);
        deleted.add('states/');
      }
    } catch (e) {
      debugPrint('POC delete states: $e');
    }
    modelSha = null;
    gpuFallback = false;
    prepareInfo = '';
    await _logModelAction({'action': 'delete_model', 'deleted': deleted, 'bytes_freed': bytes});
    debugPrint('POC delete model files: $deleted ($bytes bytes)');
    checkModel();
    await refreshFreeSpace();
  }

  /// Packs: Delete AI model removes both packs (the system frees the space) and forgets their verification; the
  /// saved prompt states stay (their identity names the model, a new pack rebuilds them once).
  Future<void> _deletePacks() async {
    final bytes = modelFilesBytes;
    await _unload();
    await packs.removePacks();
    modelSha = null;
    prepareInfo = '';
    await _logModelAction({'action': 'delete_model', 'deleted': ['pack $kModelPackId', 'pack $kAdapterPackId'], 'bytes_freed': bytes});
    checkModel();
    await refreshFreeSpace();
  }

  @override
  Future<void> removeAdapter() async {
    if (root == null || _bundled || _packs || !adapterFile.existsSync()) return; // bundled: part of the app; packs: one pair
    final bytes = adapterFile.lengthSync();
    await _unload();
    final deleted = <String>[];
    // the add-on, its saved extract prefix (made with it) and the sha cache: the next load re-verifies
    for (final f in [adapterFile, File('${_statesDir.path}/extract.state'), _shaCache]) {
      try {
        if (f.existsSync()) {
          f.deleteSync();
          deleted.add(f.uri.pathSegments.last);
        }
      } catch (e) {
        debugPrint('POC delete ${f.path}: $e');
      }
    }
    modelSha = null;
    await _logModelAction({'action': 'remove_adapter', 'deleted': deleted, 'bytes_freed': bytes});
    checkModel();
    await refreshFreeSpace();
    if (modelEnabled && modelPresent && runtime != null) unawaited(load()); // back to the base model (fenced)
  }

  @override
  Future<ImportResult> importModel(String pickedPath, {void Function(int done, int total)? onProgress, Future<void>? cancel}) async {
    // bundled: the model is part of the app; nothing is unloaded, copied or written
    if (_bundled) return const ImportResult(ImportEnd.failed, detail: 'bundled');
    if (_packs) return const ImportResult(ImportEnd.failed, detail: 'packs'); // the system downloads the packs
    await _unload();
    await _dirs.ensure('models'); // the copy lands in models/: made (and marked) only through PrivateDirs
    final r = await importModelFile(pickedPath, modelFile.path, expectedSha: env.modelSha256, onProgress: onProgress, cancel: cancel);
    if (r.ok) {
      // the copy was hashed on the way: the cache tells the core, which re-hashes if size or mtime differ
      await writeShaCache(modelFile, r.sha256!);
      modelSha = null;
      loadFailure = null; // a new file: the remembered failed load was another file's
      await _writeLoadMarker(null);
      _deleteStale(File('${_statesDir.path}/extract.state'));
      _deleteStale(File('${_statesDir.path}/chat.state'));
    }
    _deletePickerCopy(pickedPath);
    await _logModelAction({'action': 'import_model', 'source': 'files', 'result': r.end.name, 'bytes': r.bytes, 'sha256': r.sha256});
    checkModel();
    await refreshFreeSpace();
    // also after a failed import (a full disk): the model that was there is loaded again
    if (modelEnabled && runtime != null) unawaited(load());
    return r;
  }

  void _deleteStale(File f) {
    try {
      final type = FileSystemEntity.typeSync(f.path, followLinks: false);
      if (type == FileSystemEntityType.link) {
        Link(f.path).deleteSync(); // only the link, never its target
      } else if (type == FileSystemEntityType.file) {
        f.deleteSync();
      }
    } catch (e) {
      debugPrint('POC delete ${f.path}: $e');
    }
  }

  /// The document picker's copy lives in the app's tmp (iOS asCopy): delete it after the import; never a
  /// file outside tmp.
  void _deletePickerCopy(String path) {
    try {
      final tmp = Directory.systemTemp.path;
      if (path.startsWith(tmp) || path.contains('/tmp/')) _deleteStale(File(path));
    } catch (_) {}
  }

  @override
  Future<void> recheckModel() async {
    checkModel();
    await refreshFreeSpace();
    if (modelEnabled && modelPresent && runtime != null && !modelLoaded) unawaited(load());
  }

  /// final.json of [dir] as a map, or null (none, or unreadable).
  Map<String, Object?>? _finalDoc(String dir) {
    try {
      final f = File('$dir/final.json');
      if (!f.existsSync()) return null;
      final j = jsonDecode(f.readAsStringSync());
      return j is Map ? j.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  // ---- delete one scan
  String? _finalEventId(String dir) {
    try {
      final f = File('$dir/final.json');
      if (!f.existsSync()) return null;
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return null;
      final sr = j['store_result'];
      final id = (sr is Map ? sr['event_id'] : null) ?? j['event_id'];
      return id is String ? id : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<ScanLink> scanLink(Processed it) async {
    final dir = it.datasetDir;
    if (dir == null) return const ScanLink();
    final eventId = _finalEventId(dir);
    // the folder name ends with the first 8 hex of the photo's sha256 (the rows op has file_sha256)
    final sha8 = RegExp(r'-([0-9a-f]{8})$').firstMatch(dir)?.group(1);
    List<Map<String, Object?>> rows;
    try {
      rows = env.bookRowsList != null ? await env.bookRowsList!() : (await BookStore.current?.rows()) ?? const [];
    } catch (_) {
      return ScanLink(eventId: eventId);
    }
    bool live(Map r) => r['state'] == 'live' || r['state'] == 'held' || r['state'] == null;
    // a receipt split by category: one event, a row per category; the scan owns all of them
    final ofEvent = eventId == null ? const <Map<String, Object?>>[] : rows.where((r) => live(r) && r['event_id'] == eventId).toList();
    var row = ofEvent.firstOrNull;
    // without final.json's event id: the photo's sha256, only when exactly one live row has it
    if (row == null && eventId == null && sha8 != null) {
      final same = rows.where((r) => live(r) && '${r['file_sha256'] ?? ''}'.startsWith(sha8)).toList();
      if (same.length == 1) row = same.first;
    }
    if (row == null) return ScanLink(eventId: eventId);
    final all = ofEvent.length > 1 ? ofEvent : [row];
    return ScanLink(
        rowId: row.str('row_id'),
        rowIds: [for (final r in all) ?r.str('row_id')],
        eventId: row.str('event_id') ?? eventId,
        store: row.str('store'),
        amount: all.any((r) => r.int_('amount_jpy') == null) ? null : all.fold<int>(0, (a, r) => a + r.int_('amount_jpy')!),
        date: row.str('date'));
  }

  /// How many book rows the last scan delete removed (the Undo of that delete undoes as many steps).
  int _rowsDeleted = 0;

  @override
  Future<ScanDeleteResult> deleteScan(Processed it, {required ScanLink link, required bool removeRow}) async {
    if (!it.finished) throw StateError('still processing');
    var rowDeleted = false;
    _rowsDeleted = 0;
    if (removeRow && link.linked) {
      // every row of the scan's event (a split receipt has one per category); Undo brings them all back
      for (final id in link.allRowIds) {
        final op = {'op': 'delete_row', 'row_id': id, 'at': isoLocal(DateTime.now())};
        if (env.bookOp != null) {
          await env.bookOp!(op);
        } else {
          final b = BookStore.current;
          if (b == null) throw StateError('book not open');
          await b.op(op);
        }
        _rowsDeleted++;
      }
      rowDeleted = true;
      // the book's copy of the photo (photos/<file_sha256>) stays while the delete can be undone; the orphan-photos
      // sweep (after this change, and at launch) removes it once the core says no row uses it and the undo window
      // has passed (core pass15 orphan_photos)
      bookChanged();
    }
    var folderDeleted = false;
    final dir = it.datasetDir;
    if (dir != null && root != null && Directory(dir).absolute.path.startsWith(_dirs.dir('dataset').absolute.path)) {
      final d = Directory(dir);
      if (d.existsSync()) await d.delete(recursive: true);
      folderDeleted = true;
    }
    items.remove(it);
    history.remove(it);
    await _releaseScanCopy(it);
    if (root != null && env.datasetOn) await writeStats(root!, _statsApp(), DateTime.now().toUtc()); // rebuilt without it
    await _logModelAction({'action': 'delete_scan', 'folder': dir?.split('/').last, 'book_row_deleted': rowDeleted});
    _changed();
    return ScanDeleteResult(folderDeleted: folderDeleted, rowDeleted: rowDeleted);
  }

  @override
  Future<void> undoRowDelete() async {
    // one store undo per row the last scan delete removed (each delete_row is one undo step)
    for (var i = 0; i < (_rowsDeleted < 1 ? 1 : _rowsDeleted); i++) {
      if (env.bookOp != null) {
        await env.bookOp!({'op': 'undo'});
      } else {
        await BookStore.current?.op({'op': 'undo'});
      }
    }
    _rowsDeleted = 0;
    bookChanged();
    _changed();
  }

  // ---- receipts
  File get _queueFile => File('${support?.path ?? root!.path}/pending-receipts.json');

  Future<void> _writeQueue(List<String> paths) async {
    if (env.datasetOn) return;
    try {
      if (paths.isEmpty) {
        if (await _queueFile.exists()) await _queueFile.delete();
      } else {
        final tmp = File('${_queueFile.path}.tmp');
        await tmp.writeAsString(jsonEncode(paths), flush: true);
        await tmp.rename(_queueFile.path);
      }
    } catch (e) {
      debugPrint('POC queue file: $e');
    }
  }

  List<String> _readQueue() {
    try {
      if (_queueFile.existsSync()) return [for (final p in jsonDecode(_queueFile.readAsStringSync()) as List) '$p'];
    } catch (_) {}
    return [];
  }

  /// OCR -> chobo_extract for each image, one after the other. Public for the integration test and
  /// share-to-app. The model must be loaded (see [ensureModelLoaded]). Every image is first saved
  /// into its data-set folder (meta.json status "queued"), so an app kill loses nothing.
  @override
  Future<void> processPaths(List<String> paths) => _enqueue([for (final p in paths) Processed(p)]);

  /// Receipts waiting for the worker, oldest first.
  final _queue = <Processed>[];
  bool _draining = false;

  /// The receipts of the queue, oldest first (the one being processed is not in it).
  List<Processed> get queued => List.unmodifiable(_queue);

  /// Adds [batch] to the Scan list and the queue (each first saved into its data-set folder), starts the
  /// worker if it is idle, and completes when every receipt of [batch] is finished.
  Future<void> _enqueue(List<Processed> batch, {int? at}) async {
    at == null ? items.insertAll(0, batch.reversed) : items.insertAll(at, batch.reversed);
    _changed();
    final now = DateTime.now();
    for (final it in batch) {
      await _prepareFolder(it, now);
      await _dropPickerTemp(it);
    }
    await _writeQueue([..._readQueue(), for (final it in batch) it.imagePath]);
    for (final it in batch) {
      if (it.cancelRequested) {
        await _finishCancelled(it); // cancelled while its folder was being written
      } else {
        _queue.add(it);
      }
    }
    if (!_draining) unawaited(_drain());
    await Future.wait([for (final it in batch) it.done.future]);
  }

  /// The worker: one receipt at a time, until the queue is empty. Keeps the screen awake meanwhile.
  Future<void> _drain() async {
    _draining = true;
    busy = true;
    _changed();
    _lifecycle ??= AppLifecycleListener(onStateChange: (s) {
      final it = _current;
      if (it == null) return;
      it.lifecycle.add({'state': s.name, 't_ms': it.watch.elapsedMilliseconds});
      if (it.stage == ProcessStage.understanding && s != AppLifecycleState.resumed) it.pausedDuringExtract = true;
    });
    await Sys.keepAwake(true);
    try {
      while (_queue.isNotEmpty) {
        final it = _queue.removeAt(0);
        progress = '${_queue.length} waiting';
        try {
          await _processOne(it);
        } catch (e) {
          debugPrint('POC queue: $e'); // _processOne records its own errors; never stop the queue
        }
        await _writeQueue(_readQueue().where((p) => p != it.imagePath).toList());
        if (!it.done.isCompleted) it.done.complete();
      }
    } finally {
      await Sys.keepAwake(false);
      _current = null;
      busy = false;
      _draining = false;
      progress = '';
      _changed();
      _scheduleChatPrefix(); // the queue is idle: the chat prefix may be built now
    }
  }

  Future<void> _finishCancelled(Processed it) async {
    it.status = 'cancelled';
    it.stage = ProcessStage.done;
    try {
      await _writeMeta(it, DateTime.now(), null, null, null);
    } catch (e) {
      debugPrint('POC meta.json not written: $e'); // a full disk: the cancel still happens (called unawaited)
    }
    await _writeQueue(_readQueue().where((p) => p != it.imagePath).toList());
    await _releaseScanCopy(it);
    if (!it.done.isCompleted) it.done.complete();
    _changed();
  }

  @override
  void cancelItem(Processed it) {
    if (it.finished) return;
    it.cancelRequested = true;
    if (_queue.remove(it)) {
      unawaited(_finishCancelled(it));
      return;
    }
    // chobo_cancel only while this receipt's extract can be running (a queued receipt is skipped by its flag; a
    // pass15f core ignores a cancel with nothing running anyway). OCR and the gate check the flag instead.
    if (identical(it, _current) && it.stage == ProcessStage.understanding) runtime?.cancel();
    _changed();
  }

  @override
  Future<void> retry(Processed it) async {
    if (!it.finished) return;
    final i = items.indexOf(it);
    if (i >= 0) items.removeAt(i);
    await _enqueue([
      Processed(it.imagePath, datasetDir: it.datasetDir, importedAt: it.importedAt)
        ..exif = it.exif
        ..scanDate = it.scanDate
        ..scanDateSource = it.scanDateSource
    ], at: i < 0 ? 0 : i);
  }

  @override
  Future<void> markReviewed(Processed it, String outcome) async {
    it.reviewed = outcome;
    if (outcome != 'saved' && env.datasetOn && it.datasetDir != null) {
      try {
        // the review screen already wrote final.json for its own Discard; keep that one
        final f = File('${it.datasetDir}/final.json');
        if (!f.existsSync()) await DatasetFolder.at(Directory(it.datasetDir!)).writeFinal({'discarded': true, 'reason': outcome});
      } catch (e) {
        debugPrint('POC final.json: $e');
      }
    }
    await _releaseScanCopy(it);
    _changed();
  }

  @override
  Future<void> retake(Processed it, String newPath) async {
    final i = items.indexOf(it);
    await markReviewed(it, 'retaken');
    if (i >= 0) items.remove(it);
    await _enqueue([Processed(newPath)], at: i < 0 ? 0 : i);
  }

  Future<List<Directory>> _tempDirs() async {
    if (env.tempDirs != null) return env.tempDirs!();
    final dirs = [Directory.systemTemp];
    try {
      dirs.add(await getTemporaryDirectory());
    } catch (_) {}
    return dirs;
  }

  /// The folder of the store build's working copies ([keepScanCopy]).
  Future<Directory> _scanCopiesHome() async => (await _tempDirs()).first;

  /// A receipt reached a final state (saved, discarded, not saved, cancelled, retaken, deleted): its working
  /// copy goes, after any kept-photo copy that reads it has finished (the kept photo is the copy that stays).
  Future<void> _releaseScanCopy(Processed it) async {
    try {
      final home = await _scanCopiesHome();
      if (!isScanCopy(it.imagePath, home)) return;
      await photoWritesDone();
      if (items.any((o) => !identical(o, it) && o.imagePath == it.imagePath && o.reviewed == null)) return;
      final f = File(it.imagePath);
      if (f.existsSync()) await f.delete();
    } catch (e) {
      debugPrint('POC working copy not removed: $e');
    }
  }

  /// Working copies still needed: receipts queued, being read or waiting in "To review", and the queue
  /// journal (receipts cut off by a kill).
  Set<String> _scanCopiesInUse() => {
        for (final it in items)
          if (it.reviewed == null && it.status != 'cancelled') it.imagePath,
        for (final r in interrupted) r.imagePath,
        ..._readQueue(),
      };

  /// At launch: working copies no queued or "To review" receipt refers to are deleted.
  Future<void> _sweepScanCopies() async {
    try {
      final n = await removeScanCopies(await _scanCopiesHome(), keep: _scanCopiesInUse());
      if (n > 0) debugPrint('POC working copies swept: $n');
    } catch (e) {
      debugPrint('POC working copies sweep: $e');
    }
  }

  /// image_picker's temporary copy of a picked or captured photo keeps its metadata, GPS included. Once the
  /// app holds its own GPS-free copy (the data-set original, else a working copy in the temp folder's
  /// chobo-scans/), the receipt reads that copy (OCR, scan date, queue and resume, the kept photo) and the
  /// picker's file is deleted. Only image_picker files inside the temp folders ([isPickerTemp]); a format
  /// that cannot be cleaned (HEIC, …) keeps reading the picker's file.
  Future<void> _dropPickerTemp(Processed it) async {
    try {
      final dirs = await _tempDirs();
      final picked = it.imagePath;
      if (!isPickerTemp(picked, dirs)) return;
      final clean = photoOf(it.datasetDir)?.path ?? (await keepScanCopy(dirs.first, picked)).path;
      it.imagePath = clean;
      await File(picked).delete();
    } on UnsupportedPhotoFormat catch (e) {
      debugPrint('POC picked file kept: $e');
    } catch (e) {
      debugPrint('POC picked file not replaced: $e');
    }
  }

  /// The OCR straightened a tilted receipt (iOS ppocr, docs/platform-contract.md 2a): the lines' boxes are in
  /// the straightened, cropped image at [path], so that image becomes the receipt's photo, through the GPS gate:
  /// the data-set original (replaced), else a new working copy in chobo-scans/ (the old one goes unless another
  /// receipt reads it). The kept photo, the drawn receipt and the photo toggle then all use the one image
  /// (the artifact's `orientation` stays 0). The scan date is read first: the straightened JPEG has no EXIF.
  /// The OCR's file is always deleted. A failure leaves the receipt with NO photo ([_dropMismatchedPhoto]).
  Future<void> _adoptStraightened(Processed it, String path) async {
    final src = File(path);
    try {
      await _readScanDate(it);
      final old = it.imagePath;
      final ds = it.datasetDir == null || photoOf(it.datasetDir) == null ? null : DatasetFolder.at(Directory(it.datasetDir!));
      final now = ds != null
          ? (await ds.replaceOriginal(await src.readAsBytes(), '.jpg')).path
          : (await keepScanCopy(await _scanCopiesHome(), path)).path;
      it.imagePath = now;
      if (old == now) return;
      await _writeQueue([for (final p in _readQueue()) p == old ? now : p]);
      final home = await _scanCopiesHome();
      if (isScanCopy(old, home) && !items.any((o) => !identical(o, it) && o.imagePath == old) && File(old).existsSync()) {
        await File(old).delete();
      }
    } catch (e) {
      debugPrint('POC straightened photo not adopted: $e');
      await _dropMismatchedPhoto(it);
    } finally {
      try {
        if (src.uri.pathSegments.last.startsWith('straight-') && src.existsSync()) await src.delete();
      } catch (_) {}
    }
  }

  /// Straightening is off (CHOBO_STRAIGHTEN=false) but the OCR still returned a straightened image (a native
  /// side without the switch): the file is deleted and never adopted; the boxes are in that image, so the
  /// receipt keeps no photo ([_dropMismatchedPhoto]).
  Future<void> _discardStraightened(Processed it, String path) async {
    debugPrint('POC straightening is off but the OCR straightened: not adopted');
    try {
      final f = File(path);
      if (f.uri.pathSegments.last.startsWith('straight-') && f.existsSync()) await f.delete();
    } catch (_) {}
    await _dropMismatchedPhoto(it);
  }

  /// The lines' boxes are in a straightened image the app could not keep: the photo it has would not match them,
  /// so the receipt keeps none (no data-set original, no working copy, so no kept book photo either).
  Future<void> _dropMismatchedPhoto(Processed it) async {
    it.straightenAdoptFailed = true;
    try {
      if (it.datasetDir != null) await removePhoto(it.datasetDir!);
      final dirs = await _tempDirs();
      final p = it.imagePath;
      final ours = isScanCopy(p, dirs.first) || isPickerTemp(p, dirs);
      if (ours && !items.any((o) => !identical(o, it) && o.imagePath == p) && File(p).existsSync()) await File(p).delete();
    } catch (e) {
      debugPrint('POC mismatched photo not removed: $e');
    }
  }

  /// The data-set folder with the original (GPS EXIF zeroed) and a first meta.json (status "queued"),
  /// before any OCR. A resumed receipt keeps its folder.
  Future<void> _prepareFolder(Processed it, DateTime t0) async {
    if (!env.datasetOn) return;
    try {
      if (it.datasetDir == null) {
        // the data-set copy keeps the original bytes except the GPS block (DatasetFolder.create strips it;
        // a format it cannot clean, e.g. HEIC, is not stored: the receipt is still read)
        final ds = await DatasetFolder.create(root!, it.imagePath, await File(it.imagePath).readAsBytes(), t0.toUtc());
        it.exif = ds.gps;
        it.datasetDir = ds.dir.path;
      }
      await _writeMeta(it, t0, null, null, null, status: 'queued');
    } catch (e) {
      debugPrint('POC data-set folder failed: $e');
    }
  }

  /// The scan date of [it], once: the EXIF DateTimeOriginal of the photo file's own bytes (the picked or
  /// captured file, or the data-set copy of a resumed receipt, whose EXIF only lost GPS), else the import day.
  /// No photo-library or location permission is involved.
  Future<void> _readScanDate(Processed it) async {
    if (it.scanDate != null) return;
    String? d;
    try {
      final raf = await File(it.imagePath).open();
      try {
        d = exifDateOriginal(await raf.read(1 << 20)); // the metadata segments come before the image data
      } finally {
        await raf.close();
      }
    } catch (_) {}
    final day = it.importedAt;
    it.scanDate = d ?? '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    it.scanDateSource = d == null ? 'import' : 'exif';
  }

  void _stage(Processed it, ProcessStage s, String status) {
    it.stage = s;
    it.status = status;
    _changed();
  }

  Future<void> _processOne(Processed it) async {
    final t0 = DateTime.now();
    _current = it;
    it.watch.start();
    final ds = it.datasetDir == null ? null : DatasetFolder.at(Directory(it.datasetDir!));
    Map<String, Object?>? stateBefore, stateAfter;
    final engineName = activeOcrEngine;
    it.ocrJoinRows = settings.ocrJoinRows;
    try {
      await _writeMeta(it, t0, null, null, null, status: 'processing');
      _stage(it, ProcessStage.reading, 'OCR');
      // the OS may clear the temp folder (a working copy, or the picker's file) while a receipt waits
      if (!File(it.imagePath).existsSync()) throw kPhotoGoneError;
      final ocrFn = env.ocr ?? (p, e) => Ocr.ocr(p, engine: e, straighten: env.straighten);
      final ocr = await ocrFn(it.imagePath, engineName);
      it.ocr = ocr;
      // a tilted receipt read straightened (iOS ppocr): its boxes are in that image, which becomes the photo.
      // CHOBO_STRAIGHTEN=false: never adopted (v7b reads); a native side that straightened anyway is handled
      // as a failed adoption (its boxes do not match the photo).
      final straight = straightenedPathOf(ocr);
      if (straight != null) {
        if (env.straighten) {
          await _adoptStraightened(it, straight);
        } else {
          await _discardStraightened(it, straight);
        }
      }
      it.ocrMs = DateTime.now().difference(t0).inMilliseconds;
      await ds?.writeJson('ocr-$engineName.json', ocr);
      // data set only: every other engine of this platform too (iOS: "vision"), not given to the model; the
      // Vision lines are the date guard's second reading (alt_ocr), so this pass runs before the extract
      Map<String, Object?>? altOcr;
      if (ds != null) {
        for (final e in ocrEngines.where((e) => e != engineName)) {
          try {
            final o = await ocrFn(it.imagePath, e);
            await ds.writeJson('ocr-$e.json', o);
            if (e == 'vision') altOcr = o;
          } catch (err) {
            await ds.writeJson('ocr-$e.json', {'engine': e, 'error': '$err'});
          }
        }
      }
      final lines = it.modelLines;
      final today = t0.toIso8601String().substring(0, 10);
      await _readScanDate(it);
      it.altOcr = altOcr;
      it.dateOpts = dateGuardOpts(it, altOcr);
      if (it.cancelRequested) throw 'cancelled';
      // not a receipt: decided by code on the OCR lines, before any model call (receipt_gate.dart)
      final gate = receiptGate(ocrLinesOf(ocr)); // the detected lines, in either line mode
      if (gate != null) {
        final result = <String, Object?>{
          'decision': 'not_receipt',
          'reasons': ['not_receipt:${gate.reason}'],
          'not_receipt': gate.toJson(),
          'receipt': null,
          'model': null,
        };
        it.result = result;
        it.status = 'not_receipt';
        await ds?.writeJson('result.json', result);
        debugPrint('POC receipt not_receipt reason=${gate.reason} lines=${gate.lines} amount_lines=${gate.amountLines} '
            'total_word_lines=${gate.totalLines} ocr_ms=${it.ocrMs} (no extract call)');
        throw _NotReceipt();
      }
      if (!aiAvailable) throw _NoAi(lines, today);
      _stage(it, ProcessStage.understanding, 'model');
      it.format = extractFormat; // from the adapter state of the last load (processPaths needs a loaded model)
      final opts = {'today': today, 'format': it.format, ...it.dateOpts};
      await ds?.writeJson('request.json', {'lines': lines, 'opts': opts});
      if (modelGate.busy && !modelGate.holderIsBackground) {
        it.waitingForChat = true; // "Waiting for chat to finish…" (a chat prefix build yields at once)
        _changed();
      }
      final release = await modelGate.acquire('scan');
      it.waitingForChat = false;
      _changed();
      final t1 = DateTime.now();
      String text;
      int ms;
      try {
        if (it.cancelRequested) throw 'cancelled'; // cancelled while it waited
        if (!_modelWanted) throw _NoAi(lines, today); // the switch went off (or Delete) while it waited
        stateBefore = await Sys.deviceState();
        try {
          // core pass15f: a cancel reaches only the call running at that moment (never the next one), so a
          // CANCELLED here is this receipt's own cancel: the user's, or the switch going off
          (text, ms) = await runtime!.extract(lines, opts);
        } catch (e) {
          // the switch went off (or Delete): the app's own cancel, whatever the core answered after it
          if (!it.cancelRequested && !_modelWanted) throw _NoAi(lines, today);
          if (isContextFull(e)) throw _NoAi(lines, today, tooLong: true); // the receipt does not fit the context
          rethrow;
        }
      } finally {
        release();
      }
      stateAfter = await Sys.deviceState();
      it.extractMs = ms;
      _stage(it, ProcessStage.checking, 'checking');
      final result = jsonDecode(text) as Map<String, Object?>;
      result['format'] = it.format; // the output format of this extract (app-recorded; the core does not echo it)
      it.result = result;
      final model = result['model'] as Map?;
      await ds?.writeJson('result.json', result);
      await ds?.writeText('model_raw.txt', '${model?['generated_text'] ?? model?['content'] ?? ''}');
      // cut short at the length limit: what the model read is incomplete; the code fill prefills what code finds
      if (cutAtLength(result)) throw _NoAi(lines, today, tooLong: true);
      it.status = (result['decision'] ?? '?').toString();
      it.totalMs = DateTime.now().difference(t0).inMilliseconds;
      debugPrint('POC receipt ${it.status} ocr_ms=${it.ocrMs} extract_ms=${DateTime.now().difference(t1).inMilliseconds} '
          'lines=${lines.length} usage=${model?['usage']} timings=${model?['timings']}');
    } on _NotReceipt {
      // status and result.json are set; no model call was made
    } on _NoAi catch (n) {
      try {
        await _codeFill(it, n.lines, n.today, ds, tooLong: n.tooLong);
      } catch (e) {
        it.error = '$e';
        it.status = 'error';
        debugPrint('POC receipt code fill error: $e');
      }
    } catch (e) {
      // after the user's own cancel any core error counts as the cancel (no error shown or recorded)
      final cancelled = isCancelError(e) || '$e' == 'cancelled' || it.cancelRequested;
      it.error = cancelled ? null : '$e';
      it.status = cancelled ? 'cancelled' : 'error';
      debugPrint(cancelled ? 'POC receipt cancelled (${it.stage.name}) after ${DateTime.now().difference(t0).inMilliseconds} ms' : 'POC receipt error: $e');
    }
    it.totalMs = DateTime.now().difference(t0).inMilliseconds;
    final memAfter = await Sys.memory();
    memInfo = Sys.fmt(memAfter);
    it.memory = memInfo;
    try {
      await _writeMeta(it, t0, memAfter, stateBefore, stateAfter);
      if (env.datasetOn && root != null) await writeStats(root!, _statsApp(), DateTime.now().toUtc());
    } catch (e) {
      // a full disk: the receipt still finishes (never left "processing" for ever); only the record is missing
      debugPrint('POC receipt record not written: $e');
    }
    // "Keep receipt photos" off: the photo goes once the receipt is processed; the scan stays. A cancelled or
    // failed receipt keeps it for Retry / resume.
    if (!settings.keepPhotos && it.datasetDir != null && it.status != 'cancelled' && it.status != 'error') {
      try {
        await removePhoto(it.datasetDir!);
      } catch (e) {
        debugPrint('POC photo not removed: $e');
      }
    }
    await _classify(it);
    it.watch.stop();
    it.stage = ProcessStage.done;
    _changed();
  }

  /// No-AI mode: the core's code steps on the OCR lines without a model call. chobo_extract gets an empty
  /// answer as `content` (its replay path), so the date finder (chobo_dates receipt op) and the
  /// registration-number search run exactly as after a model answer; only what code found is kept
  /// ([codeOnlyResult]) and the review screen opens for the user to type the rest.
  /// [tooLong]: the model could not read the whole receipt ([_NoAi.tooLong]); the result says so (`too_long`).
  Future<void> _codeFill(Processed it, List<String> lines, String today, DatasetFolder? ds, {bool tooLong = false}) async {
    _stage(it, ProcessStage.checking, 'checking');
    it.format = null;
    final opts = {'today': today, 'content': jsonEncode(kEmptyAnswer), ...it.dateOpts};
    await ds?.writeJson(tooLong ? 'request_code_fill.json' : 'request.json', {'lines': lines, 'opts': opts, 'no_ai': true});
    final (text, _) = await runtime!.extract(lines, opts);
    final code = codeOnlyResult((jsonDecode(text) as Map).cast<String, Object?>());
    final result = tooLong ? tooLongResult(code) : code;
    it.result = result;
    it.status = '${result['decision']}';
    await ds?.writeJson('result.json', result);
    debugPrint('POC receipt no_ai: date ${result['date_iso']} registration ${(result['receipt'] as Map)['registration_number']}');
  }

  /// meta.json of [it]'s folder (every field of docs/platform-contract.md section 4).
  Future<void> _writeMeta(Processed it, DateTime t0, Map<String, Object?>? memAfter, Map<String, Object?>? stateBefore,
      Map<String, Object?>? stateAfter, {String? status}) async {
    if (it.datasetDir == null) return;
    await DatasetFolder.at(Directory(it.datasetDir!)).writeJson('meta.json', {
      'memory': {'before_load': memBeforeLoad, 'after_load': memAfterLoad, 'after_extract': memAfter},
      'memory_warnings': memoryWarnings,
      'load_settings': loadSettings.isEmpty
          ? {'n_gpu_layers': effectiveGpuLayers, 'n_threads': effectiveThreads, 'n_ctx': effectiveCtx}
          : loadSettings,
      'app_version': appVersion,
      'core_version': runtime == null ? null : jsonDecode(runtime!.version),
      'spec_hash': runtime?.specHash,
      'model_file': modelFileName,
      // which weights made result.json (the core's identity): the adapter file name or null (base model),
      // and whether this extract ran with it; before a result, the adapter file that is configured
      'adapter': it.result != null ? it.result!['adapter'] : (root != null && adapterFile.existsSync() ? adapterFileName : null),
      'adapter_applied': it.result?['adapter_applied'] == true,
      'adapter_sha256': it.result?['adapter_sha256'],
      'format': it.format, // the extract output format: fenced | bare (null before the model step)
      'ocr': {
        'engine': it.ocr?['engine'],
        'detail_engine': (it.ocr?['detail'] as Map?)?['engine'],
        'models': (it.ocr?['detail'] as Map?)?['models'],
        'join_rows': it.ocrJoinRows, // the Developer switch for this receipt
        'line_mode': ocrLineMode(it.ocr, joinRows: it.ocrJoinRows), // lines | rows: what the model was given
      },
      'device': {'os': Platform.operatingSystem, 'os_version': Platform.operatingSystemVersion, 'cpus': Platform.numberOfProcessors},
      'device_state': {'before_extract': stateBefore, 'after_extract': stateAfter},
      'lifecycle': it.lifecycle,
      'screen_kept_awake': true,
      'paused_during_extract': it.pausedDuringExtract,
      'processed_at_utc': t0.toUtc().toIso8601String(),
      'status': status ?? it.status,
      'error': it.error,
      'timings_ms': {'ocr': it.ocrMs, 'extract': it.extractMs, 'total': it.totalMs},
      // the date guard (docs/llm-runtime.md "Date guard"): the scan date sent, its source, whether a second
      // engine's lines were sent, and the core's date reasons (null before a result or without one)
      'scan_date': it.scanDate,
      'scan_date_source': it.scanDateSource,
      'alt_ocr_sent': it.altOcrSent,
      'date_reasons': it.result?['date_reasons'],
      // the save state (kept in step with final.json: DatasetFolder.writeFinal); false / null before a save
      ...finalMetaFields(_finalDoc(it.datasetDir!)),
      'source_name': it.sourceName,
      'image_path': it.imagePath,
      if (it.straightenAdoptFailed) 'straightened_adopt_failed': true,
      ...?it.exif?.toMeta(),
    });
  }

  // ---- interrupted receipts
  Future<void> _findInterrupted() async {
    interrupted.clear();
    final seen = <String>{};
    if (env.datasetOn) {
      final dirs = _dirs.list('dataset')..sort((a, b) => b.path.compareTo(a.path));
      for (final dir in dirs) {
        try {
          final m = jsonDecode(File('${dir.path}/meta.json').readAsStringSync()) as Map;
          if (m['status'] != 'queued' && m['status'] != 'processing') continue;
          final orig = dir.listSync().whereType<File>().where((f) => f.uri.pathSegments.last.startsWith('original.')).firstOrNull;
          if (orig == null) continue;
          interrupted.add(Interrupted(
            imagePath: orig.path,
            folder: dir.path,
            sourceName: m['source_name'] as String?,
            at: m['processed_at_utc'] as String?,
            exif: m.containsKey('exif_present')
                ? ExifGpsResult(
                    jpeg: true, exifPresent: m['exif_present'] == true, gpsFound: m['exif_gps_found'] == true, gpsRemoved: m['exif_gps_removed'] == true)
                : null,
          ));
          seen.add('${m['image_path']}');
        } catch (_) {}
      }
    } else {
      for (final p in _readQueue()) {
        if (seen.add(p)) interrupted.add(Interrupted(imagePath: p, sourceName: p.split('/').last));
      }
    }
  }

  @override
  Future<void> resume(Interrupted r) async {
    interrupted.remove(r);
    _changed();
    final at = r.at == null ? null : DateTime.tryParse(r.at!)?.toLocal(); // the first run's start: the import
    await _enqueue([Processed(r.imagePath, datasetDir: r.folder, importedAt: at)..exif = r.exif]);
  }

  @override
  Future<void> dismiss(Interrupted r) async {
    interrupted.remove(r);
    if (r.folder != null) {
      final f = File('${r.folder}/meta.json');
      try {
        final m = (jsonDecode(await f.readAsString()) as Map).cast<String, Object?>();
        m['status'] = 'abandoned';
        m['abandoned_at_utc'] = DateTime.now().toUtc().toIso8601String();
        await DatasetFolder.at(Directory(r.folder!)).writeJson('meta.json', m);
        if (root != null) await writeStats(root!, _statsApp(), DateTime.now().toUtc());
      } catch (e) {
        debugPrint('POC dismiss: $e');
      }
    } else {
      await _writeQueue(_readQueue().where((p) => p != r.imagePath).toList());
    }
    _changed();
  }

  // ---- delete all receipts and data
  /// The private top folders (book/, dataset/, models/) under [root]: every create / delete / recreate of
  /// one goes through it, so each is marked excluded from backups at once (lib/app/private_dirs.dart).
  PrivateDirs get _dirs => PrivateDirs(root!);

  List<Directory> _datasetFolders() => _dirs.list('dataset');

  List<File> _bookBackups() {
    final d = _dirs.dir('book');
    return d.existsSync()
        ? d.listSync().whereType<File>().where((f) => f.uri.pathSegments.last.startsWith('backup-')).toList()
        : [];
  }

  Future<int?> _bookRows() async {
    if (env.bookRows != null) return env.bookRows!();
    final b = BookStore.current;
    if (b == null) return null;
    try {
      final i = await b.op({'op': 'info'});
      return (i.int_('rows_live') ?? 0) + (i.int_('rows_held') ?? 0);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<WipeCounts> wipeCounts() async => WipeCounts(
        datasetFolders: _datasetFolders().length,
        stats: File('${root!.path}/dataset/stats.json').existsSync(),
        bookRows: await _bookRows(),
        bookBackups: _bookBackups().length,
        queued: env.datasetOn ? interrupted.length : _readQueue().length,
        bookPhotos: _dirs.dir(kPhotosDir).existsSync() ? _dirs.dir(kPhotosDir).listSync().whereType<File>().length : 0,
      );

  @override
  Future<List<String>> exportFirst() async {
    final out = <String>[];
    final (zip, _) = await exportData(); // <root>/dataset-export-<UTC>Z.zip (root level, survives the wipe)
    out.add(zip.split(RegExp(r'[/\\]')).last);
    final b = BookStore.current;
    if (b != null) {
      final ts = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[-:]'), '').split('.').first;
      final path = '${root!.path}/book-export-${ts}Z.sqlite';
      await b.op({'op': 'backup', 'path': path});
      out.add(path.split('/').last);
    }
    return out;
  }

  @override
  Future<int> wipe({required bool dataset, required bool book, required bool exportedFirst}) async {
    if (busy) throw StateError('busy');
    final rows = book ? await _bookRows() ?? 0 : 0;
    if (book) {
      if (env.closeBook != null) {
        await env.closeBook!();
      } else if (engine != null) {
        try {
          await engine!.storeClose();
        } catch (_) {}
      }
      BookStore.current = null;
      BookStore.status = 'book: not open';
    }
    // recorded first: a kill half way is finished at the next launch (lib/app/pending_op.dart)
    await PendingOp(root!).begin({'op': 'wipe', 'dataset': dataset, 'book': book, 'exported_first': exportedFirst});
    final (folders, backups, photos) = await _wipeFiles(dataset: dataset, book: book);
    if (dataset) {
      interrupted.clear();
      items.clear();
      history.clear();
    }
    if (book) {
      if (env.reopenBook != null) {
        await env.reopenBook!();
      } else if (engine != null) {
        await _openBook();
      }
      bookChanged();
    }
    await _logWipe(folders: folders, rows: rows, backups: backups, photos: photos, exportedFirst: exportedFirst);
    await PendingOp(root!).end();
    debugPrint('POC wipe: dataset=$dataset ($folders) book=$book ($rows rows, $backups backups, $photos photos)');
    _changed();
    return _datasetFolders().length;
  }

  /// The file steps of [wipe], each idempotent (also the resume after a kill). The book must be closed.
  /// Returns (data-set folders, book backups, book photos) deleted.
  Future<(int, int, int)> _wipeFiles({required bool dataset, required bool book}) async {
    var folders = 0, backups = 0, photos = 0;
    if (dataset) {
      folders = _datasetFolders().length;
      await _dirs.recreate('dataset'); // the recreated dataset/ is flagged excluded from backups at once, not at the next launch
      await writeStats(root!, _statsApp(), DateTime.now().toUtc()); // empty stats.json
      final q = _queueFile;
      if (q.existsSync()) await q.delete();
    }
    if (book) {
      final dir = '${root!.path}/book';
      // the side files first, the book last: a kill in between never leaves an old -wal next to a new book
      for (final sfx in ['-wal', '-shm', '-journal', '']) {
        final f = File('$dir/book.sqlite$sfx');
        if (f.existsSync()) await f.delete();
      }
      final bks = _bookBackups();
      backups = bks.length;
      for (final f in bks) {
        await f.delete();
      }
      // the book's receipt photos (photos/, keyed by the artifacts' file_sha256) go with the book; the folder
      // is made again (and marked) through PrivateDirs when the next photo is kept
      if (_dirs.dir(kPhotosDir).existsSync()) photos = _dirs.dir(kPhotosDir).listSync().whereType<File>().length;
      await _dirs.delete(kPhotosDir);
    }
    // the store build's working copies of photos: every one no remaining receipt reads (with the scans: all)
    await removeScanCopies(await _scanCopiesHome(), keep: dataset ? const {} : _scanCopiesInUse());
    return (folders, backups, photos);
  }

  Future<void> _logWipe({required int folders, required int rows, required int backups, required int photos, required bool exportedFirst, bool resumed = false}) =>
      File('${root!.path}/reset-log.jsonl').writeAsString(
          '${jsonEncode({
                'utc': DateTime.now().toUtc().toIso8601String(),
                'dataset_folders_deleted': folders,
                'book_rows_deleted': rows,
                'book_backups_deleted': backups,
                'book_photos_deleted': photos,
                'exported_first': exportedFirst,
                if (resumed) 'resumed_after_kill': true,
              })}\n',
          mode: FileMode.append,
          flush: true);

  /// A delete-all cut off by an app kill: finished now, before the book opens (lib/app/pending_op.dart).
  Future<void> _resumeWipe() async {
    final op = PendingOp(root!).read();
    if (op?['op'] != 'wipe') return;
    try {
      final (folders, backups, photos) = await _wipeFiles(dataset: op!['dataset'] == true, book: op['book'] == true);
      await _logWipe(folders: folders, rows: 0, backups: backups, photos: photos, exportedFirst: op['exported_first'] == true, resumed: true);
      await PendingOp(root!).end();
      debugPrint('POC wipe resumed after a kill: $op');
    } catch (e) {
      debugPrint('POC wipe resume: $e'); // the record stays: tried again at the next launch
    }
  }

  /// "Delete all photos" cut off by an app kill: finished now, after the interrupted receipts are known
  /// (they keep their photo for the resume).
  Future<void> _resumeRemoveAllPhotos() async {
    final op = PendingOp(root!).read();
    if (op?['op'] != 'delete_all_photos') return;
    try {
      await removeAllPhotos();
      debugPrint('POC delete all photos resumed after a kill');
    } catch (e) {
      debugPrint('POC delete all photos resume: $e');
    }
  }

  /// Book rows changed: Book and Summary reload, and the orphan-photos sweep runs (after deletes).
  @override
  void bookChanged() {
    super.bookChanged();
    unawaited(sweepPhotos());
    // Settings > Categories adds, renames and deletes categories: the "To review" chips read them again
    if (_bookReady) unawaited(_loadCategories());
  }

  Future<List<String>>? _sweep;

  /// When this app session started: Undo is offered only inside it (the orphan-photos sweep's window).
  final DateTime sessionStart = DateTime.now();

  /// The orphan-photos sweep (lib/app/receipt_photos.dart sweepOrphanPhotos): one at a time; never fails.
  Future<List<String>> sweepPhotos() {
    final b = BookStore.current;
    if (root == null || (b == null && env.bookOp == null)) return Future.value(const []);
    return _sweep ??= () async {
      try {
        return await sweepOrphanPhotos(root!,
            before: sessionStart, // the Undo window: this session's snackbars (receipt_photos.dart)
            orphans: () async => env.bookOp != null ? _orphansOf(await env.bookOp!({'op': 'orphan_photos'})) : b!.orphanPhotos(),
            markAbsent: (id) => _artifactPhoto(id, present: false));
      } catch (e) {
        logRaw('orphan photos', e);
        return const <String>[];
      } finally {
        _sweep = null;
      }
    }();
  }

  static List<OrphanPhoto> _orphansOf(Map<String, Object?> r) => [
        for (final p in r.objs('photos'))
          if (p.str('file_sha256') != null) OrphanPhoto(p.str('file_sha256')!, since: p.str('since'), artifacts: [for (final a in p.list_('artifacts')) '$a'])
      ];

  /// Core `artifact_photo` (pass15, not undoable): the receipt's photo is (not) kept on this phone.
  Future<void> _artifactPhoto(String artifactId, {required bool present}) async {
    final op = {'op': 'artifact_photo', 'artifact_id': artifactId, 'present': present};
    if (env.bookOp != null) {
      await env.bookOp!(op);
    } else {
      await BookStore.current?.op(op);
    }
  }

  /// After photos/ lost files ("Delete all photos"): every book receipt whose photo file is gone is marked
  /// `image: absent` in the core (artifact_photo), so the book never claims a photo the phone no longer has.
  /// Photos still being copied are skipped. Idempotent (a resume after a kill runs it again).
  Future<void> _markMissingPhotos() async {
    if (root == null) return;
    final copying = {for (final e in _readPhotoJournal()) e['sha']};
    List<Map<String, Object?>> rows;
    try {
      rows = env.bookOp != null ? (await env.bookOp!({'op': 'rows', 'all': true})).objs('rows') : await (BookStore.current?.rows() ?? Future.value(const <Map<String, Object?>>[]));
    } catch (e) {
      logRaw('photo presence', e);
      return;
    }
    final ids = <String>{
      for (final r in rows)
        if ((r['state'] == 'live' || r['state'] == 'held') && r.str('artifact_id') != null && r.str('file_sha256') != null && !copying.contains(r.str('file_sha256')) && bookPhotoOf(root, r.str('file_sha256')) == null)
          r.str('artifact_id')!
    };
    for (final id in ids) {
      try {
        await _artifactPhoto(id, present: false);
      } catch (e) {
        logRaw('artifact_photo', e);
      }
    }
  }

  @override
  bool get offerItemRules => settings.offerItemRules;

  @override
  Future<void> setOfferItemRules(bool v) async {
    settings.offerItemRules = v;
    await saveSettings();
    _changed();
  }

  // ---- receipt photos (lib/app/receipt_photos.dart)
  @override
  bool get keepPhotos => settings.keepPhotos;

  @override
  Future<void> setKeepPhotos(bool v) async {
    settings.keepPhotos = v; // only new scans: kept photos stay until the explicit delete
    await saveSettings();
    _changed();
  }

  @override
  Future<PhotoUsage> photoUsage() async => root == null ? const PhotoUsage(0, 0) : photoUsageOf(root!);

  @override
  Future<PhotoUsage> removeAllPhotos() async {
    if (root == null) return const PhotoUsage(0, 0);
    // receipts still queued or being processed keep their photo (OCR and Retry read it)
    final skip = {
      for (final it in items) if (!it.finished && it.datasetDir != null) it.datasetDir!,
      for (final r in interrupted) ?r.folder, // cut off by a kill: "process again" needs the photo
    };
    await PendingOp(root!).begin({'op': 'delete_all_photos'}); // a kill half way is finished at the next launch
    final out = await removeAllPhotosIn(root!, skip: skip);
    // working copies too, except those of receipts still queued or being read (and cut off by a kill)
    await removeScanCopies(await _scanCopiesHome(), keep: {
      for (final it in items) if (!it.finished) it.imagePath,
      for (final r in interrupted) r.imagePath,
      ..._readQueue(),
    });
    await _markMissingPhotos(); // the book's receipts say their photo is gone (core artifact_photo)
    await _logModelAction({'action': 'delete_all_photos', 'photos': out.count, 'bytes': out.bytes});
    await PendingOp(root!).end();
    _changed();
    return out;
  }

  /// Book-photo copies still running ([keepSavedPhoto]).
  final _photoWrites = <Future<File?>>{};

  /// Completes when every book-photo copy started so far has finished (tests; a save never waits).
  Future<void> photoWritesDone() => Future.wait([..._photoWrites]);

  @override
  Future<File?> keepSavedPhoto({required String imagePath, String? datasetDir, required String? sha, String? artifactId}) {
    if (!settings.keepPhotos || root == null || sha == null) return Future.value(null);
    final src = photoSource(imagePath, datasetDir);
    if (src == null) return Future.value(null);
    late final Future<File?> f;
    // journaled: a kill before the copy is done is finished at the next launch ([_resumePhotoCopies])
    f = _photoJournal({'sha': sha, 'src': src}, add: true)
        .then((_) => keepBookPhoto(root!, sha: sha, sourcePath: src))
        .then<File?>((x) => x, onError: (Object e) {
          debugPrint('POC book photo not kept: $e');
          return null;
        })
        .then<File?>((x) async {
          // the save said `present: true`; the copy failed: the book says the photo is not on this phone
          if (x == null && artifactId != null) {
            try {
              await _artifactPhoto(artifactId, present: false);
            } catch (e) {
              logRaw('artifact_photo', e);
            }
          }
          return x;
        })
        .whenComplete(() => _photoJournal({'sha': sha, 'src': src}, add: false))
        .whenComplete(() => _photoWrites.remove(f))
        .whenComplete(_changed); // Settings' "Photos on this phone" measures again (the copy is a new photo file)
    _photoWrites.add(f);
    return f;
  }

  File get _photoJournalFile => File('${root!.path}/photos-pending.json');
  Future<void> _photoJournalChain = Future<void>.value();

  /// The book-photo copies not finished yet (`[{sha, src}]`), one change at a time, written atomically.
  Future<void> _photoJournal(Map<String, String> e, {required bool add}) => _photoJournalChain = _photoJournalChain.then((_) async {
        try {
          final list = _readPhotoJournal()..removeWhere((x) => x['sha'] == e['sha']);
          if (add) list.add(e);
          final f = _photoJournalFile;
          if (list.isEmpty) {
            if (f.existsSync()) await f.delete();
          } else {
            final tmp = File('${f.path}.tmp');
            await tmp.writeAsString(jsonEncode(list), flush: true);
            await tmp.rename(f.path);
          }
        } catch (err) {
          debugPrint('POC photo journal: $err');
        }
      });

  List<Map<String, String>> _readPhotoJournal() {
    try {
      final f = _photoJournalFile;
      if (!f.existsSync()) return [];
      return [
        for (final x in jsonDecode(f.readAsStringSync()) as List)
          if (x is Map && x['sha'] is String && x['src'] is String) {'sha': x['sha'] as String, 'src': x['src'] as String}
      ];
    } catch (_) {
      return [];
    }
  }

  /// Book-photo copies an app kill cut off (the book took the receipt, its photo was not copied yet): copied
  /// now when the source is still there and "Keep receipt photos" is on; else the receipt shows as drawn.
  Future<void> _resumePhotoCopies() async {
    final pending = _readPhotoJournal();
    if (pending.isEmpty) return;
    for (final e in pending) {
      if (settings.keepPhotos && File(e['src']!).existsSync()) {
        try {
          await keepBookPhoto(root!, sha: e['sha']!, sourcePath: e['src']!);
        } catch (err) {
          debugPrint('POC book photo resume: $err');
        }
      }
    }
    await _photoJournal(const {'sha': ''}, add: false).then((_) async {
      try {
        if (_photoJournalFile.existsSync()) await _photoJournalFile.delete();
      } catch (_) {}
    });
  }

  /// The artifact facts of [it]'s receipt event ([receiptArtifact]); `present` = its photo will be kept.
  Map<String, Object?> _artifactOf(Processed it, String? sha) => receiptArtifact(it.ocr,
      scanDate: it.scanDate, photoKept: settings.keepPhotos && sha != null && photoSource(it.imagePath, it.datasetDir) != null);

  @override
  Future<bool> removePhotoOf(String scanDir) async {
    if (root == null || !Directory(scanDir).absolute.path.startsWith(_dirs.dir('dataset').absolute.path)) return false;
    final removed = await removePhoto(scanDir);
    await _logModelAction({'action': 'delete_photo', 'folder': scanDir.split('/').last});
    _changed();
    return removed > 0;
  }

  @override
  void cancel() {
    final it = _current;
    if (it != null) cancelItem(it);
  }

  Map<String, Object?> _statsApp() => {
        'app_version': appVersion,
        'core_version': runtime == null ? null : jsonDecode(runtime!.version),
        'spec_hash': runtime?.specHash,
        'model_file': modelFileName,
        'adapter': adapterFile.existsSync() ? adapterFileName : null,
      };

  /// "Export data set": stats.json + zip; returns the zip path and size (also in [exportInfo]).
  @override
  Future<(String, String)> exportData() async {
    await writeStats(root!, _statsApp(), DateTime.now().toUtc());
    final f = await exportDataset(root!, DateTime.now().toUtc());
    final size = '${(f.lengthSync() / 1e6).toStringAsFixed(1)} MB';
    exportInfo = 'exported ${f.path} ($size)';
    debugPrint('POC $exportInfo');
    _changed();
    return (f.path, size);
  }

  // ---- "To review": main categories, bulk approvals (the review screen's save path), chat scan status
  ReceiptStore? get _store => env.receiptStore != null ? env.receiptStore!() : ReceiptStore.current();

  List<(String, String)> _categories = [for (final (id, label) in defaultCategories) (id, label)];

  @override
  List<(String, String)> get categoryChoices => _categories;

  @override
  ReceiptStore? get receiptStore => _store;

  Future<void> _loadCategories() async {
    try {
      final c = await _store?.categories();
      if (c != null && c.isNotEmpty) _categories = c;
    } catch (_) {}
  }

  @override
  String categoryOf(Processed it) => it.category ?? _categories.first.$1;

  @override
  void setCategory(Processed it, String category) {
    it.category = category;
    _changed();
  }

  /// The core classifier on the receipt as read: its label (or dominant) is the main category; its
  /// per-item answers are kept as suggestions. Nothing is written.
  Future<void> _classify(Processed it) async {
    final r = it.result;
    if (r == null || it.category != null || (it.status != 'accept' && it.status != 'ask')) return;
    final store = _store;
    if (store == null) return;
    final c = confirmedFromResult(r, category: _categories.first.$1);
    if (c == null) return;
    try {
      final k = await store.classify(classifyInput(c, it.ocrLines, discount: receiptExtras(r).containsKey('adjustments')));
      final ids = {for (final (id, _) in _categories) id};
      final label = k['label'], dominant = k['dominant'];
      final main = label is String && ids.contains(label) ? label : (dominant is String && ids.contains(dominant) ? dominant : null);
      if (main != null) it.category = main;
      final n = r.obj('receipt').list_('items').length;
      final per = List<String?>.filled(n, null);
      for (final x in k.objs('items')) {
        final i = x['index'], cat = x['category'];
        if (i is int && i >= 0 && i < n && cat is String && ids.contains(cat)) per[i] = cat;
      }
      it.classifierItems = per;
    } catch (e) {
      debugPrint('POC classify: $e');
    }
  }

  bool _waiting(Processed it) => it.finished && !it.history && it.reviewed == null;

  @override
  List<Processed> approvable({required bool all}) => [
        for (final it in items.reversed) // oldest first
          if (_waiting(it) &&
              it.result != null &&
              (it.status == 'accept' || (all && it.status == 'ask')) &&
              it.result!['too_long'] != true && // a receipt too long to read fully is never approved in bulk
              confirmedFromResult(it.result!, category: categoryOf(it)) != null)
            it
      ];

  @override
  Future<BulkApproval> approve({required bool all}) async {
    final store = _store;
    if (store == null) throw StateError('book not open');
    final list = approvable(all: all);
    if (list.isEmpty) return BulkApproval(const []);
    final now = DateTime.now();
    final events = <String, (Processed, ConfirmedReceipt, Map<String, Object?>)>{};
    final shas = <String, String?>{};
    for (final (i, it) in list.indexed) {
      final r = confirmedFromResult(it.result!, category: categoryOf(it))!;
      final sha = await imageShaOf(it.imagePath, it.datasetDir);
      // one received time for the batch; the event id keeps each receipt apart
      final id = '${receiptEventId(now, sha)}-${i + 1}';
      events[id] = (
        it,
        r,
        reviewEvent(r: r, ocrLines: it.ocrLines, eventId: id, now: now, imageSha: sha, extras: receiptExtras(it.result), artifact: _artifactOf(it, sha)),
      );
      shas[id] = sha;
    }
    final b = await approveBatch(store, [for (final e in events.values) e.$3], now);
    final saved = <(Processed, String)>[];
    for (final MapEntry(key: id, value: (it, r, _)) in events.entries) {
      final res = b.byEvent[id];
      switch (res?['result']) {
        case 'applied':
          final outcome = res!.obj('outcome');
          if (env.datasetOn && it.datasetDir != null) {
            await _writeFinalSafe(it.datasetDir!, {
              ...finalJson(r: r, original: originalReceipt(it.result!), confirmedAt: now, storeResult: outcome, eventId: id),
              'approved': all ? 'all' : 'green',
            });
          }
          it.reviewed = 'saved';
          saved.add((it, id));
          unawaited(keepSavedPhoto(imagePath: it.imagePath, datasetDir: it.datasetDir, sha: shas[id], artifactId: id)); // in the background
          unawaited(_releaseScanCopy(it)); // after the kept-photo copy
        default:
          // not applied (an error; `held` / `rejected` no longer happen for new arrivals: the core counts every
          // scan, pass15): it stays in "To review"
          debugPrint('POC approve $id: ${res?['result']} ${res?['error']}');
      }
    }
    if (saved.isNotEmpty) bookChanged();
    _changed();
    return BulkApproval(saved, b.undoId);
  }

  /// final.json of a scan the book just took. Never throws: the book is the record, and a failed write
  /// (a full disk) must not stop the rest of a bulk approval half way.
  Future<void> _writeFinalSafe(String dir, Map<String, Object?> doc) async {
    try {
      await DatasetFolder.at(Directory(dir)).writeFinal(doc);
    } catch (e) {
      debugPrint('POC final.json not written: $e');
    }
  }

  @override
  Future<int> undoApproval(BulkApproval a) async {
    final store = _store;
    if (store == null || a.saved.isEmpty) return 0;
    // the whole batch is one undo action; if something was written since, each row is deleted instead
    final undone = await undoBatch(store, a.undoId, [for (final (_, id) in a.saved) id], DateTime.now());
    for (final (it, _) in a.saved) {
      if (it.datasetDir != null) {
        final f = File('${it.datasetDir}/final.json');
        try {
          if (undone) {
            if (f.existsSync()) f.deleteSync();
            await DatasetFolder.at(Directory(it.datasetDir!)).recordSave(null); // the row is gone again
          } else {
            await _writeFinalSafe(it.datasetDir!, {'discarded': true, 'reason': 'approval_undone_row_deleted'});
          }
        } catch (_) {}
      }
      it.reviewed = undone ? null : 'discarded';
    }
    bookChanged();
    _changed();
    return a.saved.length;
  }

  /// The chat tool get_app_status (one handler; see [AppServices.appStatus]).
  @override
  Future<Map<String, Object?>> appStatus() async {
    final waiting = items.where((i) => i.stage == ProcessStage.queued).length;
    final running = items.where((i) => !i.finished && i.stage != ProcessStage.queued).length;
    return {
      'scanning': _scanningStatus(),
      'model': {
        'state': modelLoaded
            ? 'loaded'
            : loading
                ? 'loading'
                : !modelEnabled
                    ? 'off'
                    : modelPresent
                        ? 'off'
                        : 'missing',
        'addon': modelLoaded && adapterSha != null ? 'applied' : (root != null && adapterFile.existsSync() ? 'present' : 'absent'),
      },
      'tasks': [
        if (running + waiting > 0) {'kind': 'scan', 'state': 'running', 'progress': {'running': running, 'queued': waiting}},
        if (loading) {'kind': 'model_load', 'state': 'running'},
      ],
    };
  }

  Map<String, Object?> _scanningStatus() {
    final today = DateTime.now();
    bool isToday(String? iso) {
      final t = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
      return t != null && t.year == today.year && t.month == today.month && t.day == today.day;
    }

    String? state(Processed it) {
      if (!reviewableDecisions.contains(it.status)) return null;
      if (it.history) return it.finalState;
      return switch (it.reviewed) {
        null => 'waiting',
        'saved' || 'manual' => 'saved',
        'not_saved' => 'not_saved', // the book did not take it (the same receipt again, a declined duplicate)
        _ => 'discarded',
      };
    }

    final all = [...items.where((i) => i.finished), ...history]; // newest first
    var savedToday = 0;
    for (final it in all) {
      if (state(it) != 'saved') continue;
      if (it.history ? isToday(it.finalAt) : true) savedToday++;
    }
    final recent = <Map<String, Object?>>[];
    for (final it in all) {
      final st = state(it);
      if (st == null) continue;
      final rc = (it.result?['receipt'] as Map?) ?? const {};
      recent.add({
        'shop': '${rc['merchant'] ?? rc['store'] ?? ''}'.trim(),
        'date': it.result?['date_iso'] ?? rc['date'],
        'total': rc['total'],
        'decision': it.status,
        'state': st,
      });
      if (recent.length == 10) break;
    }
    return {
      'processing': items.where((i) => !i.finished).length,
      'waiting_review': items.where((i) => _waiting(i) && reviewableDecisions.contains(i.status)).length,
      'saved_today': savedToday,
      'recent': recent,
    };
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _packLifecycle?.dispose();
    _chatTimer?.cancel();
    developer.dispose();
    bookRevision.dispose();
    notice.dispose();
    newerBook.dispose();
    super.dispose();
  }
}
