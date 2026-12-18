// The model file on the phone (owner orders 2026-12-12): the known model, the free-space rule before any
// fetch, the model sources (cable push today, "Import from Files" through the system document picker; a
// download source slots in later and has no code yet), the chunked off-isolate import copy with its sha256,
// and the interfaces the Settings section and the scan Delete use. Every constant of the space rule lives
// here and is documented in docs/platform-contract.md section 3c.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

// ---- the model this build expects (models/gemma-4-E2B-it-Q4_K_M.gguf)
const kModelBytes = 3106738272;
const kModelSha256 = '740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8';

/// The student add-on (LoRA GGUF, extract only): v3b-clean-1-lora-f16.gguf.
const kAdapterBytes = 48345056;

/// The add-on's sha256, pinned for the bundled store build (tools/ios/build-store.sh and the bundled load):
/// v3b-clean-1-lora-f16.gguf (owner ruling on record: "ship the no-noise E2B student (v3b-clean-1, 48 MB LoRA)";
/// coordinator pick 2026-12-13; sha256 read on the Mac with shasum -a 256). Not v3b-noisy-1 (02d160b2...).
const kAdapterSha256 = 'b88829b401c2d75c61ae1399fef7bc83f1987778d9d2ed24c80f947503dc55c1';

// ---- Apple-hosted asset packs (store-packs builds, CHOBO_MODEL_DELIVERY=packs; docs/design-model-asset-packs.md).
// Pack ids are immutable: new bytes = a new id. The Swift twins (ios-ocr-src/ios/Runner/PackChannel.swift and
// ios-ocr-src/ios/ChoboDownloader/BackgroundDownloadHandler.swift) and the ba-package manifests
// (tools/ios/packs/*.json) must say the same; test/policy/model_packs_policy_test.dart checks it.
/// The model pack (on demand) and its one file in the shared pack namespace.
const kModelPackId = 'model-gemma4e2b-q4km-1';
const kModelPackPath = 'model/gemma-4-E2B-it-Q4_K_M.gguf';

/// The add-on pack (on demand) and its one file.
const kAdapterPackId = 'addon-v3b-clean-1';
const kAdapterPackPath = 'addon/v3b-clean-1.gguf';

/// The memory floor (ProcessInfo.physicalMemory, bytes): below it the model is never loaded, and Scan and
/// Settings say AI reading needs an iPhone with more memory. 4 GB iPhones report about 3.6-4.0e9 (below a nominal
/// 4 GiB = 4.29e9); 6 GB iPhones (the tested base iPhone 15) about 5.6-6.0e9. The cut sits between them.
/// Provisional; the owner's store build logs `physical` in its `POC footprint:` line.
const kMinPhysicalMemory = 5000000000;

/// From this physical memory (bytes) the model loads with n_ctx 8192, below it with 4096 ([contextForMemory]).
/// 8 GB iPhones (15 Pro and later) report about 7.5-8.0e9, 6 GB ones 5.6-6.0e9 (see [kMinPhysicalMemory]); the cut
/// sits between them. The chat prompt grows ~45-50 tokens per category, so 8192 roughly doubles the categories
/// a chat turn can carry (chat_fit.dart). Provisional: the KV memory of 8192 is measured on the simulator.
const kCtx8192MinPhysicalMemory = 7000000000;

/// `--dart-define=CHOBO_CTX_8192=true`: iOS loads with 8192 on phones from [kCtx8192MinPhysicalMemory]. Off by
/// default: 8192 ships only once its memory cost is measured and modest; until then iOS uses 4096 on every phone.
const bool kCtx8192 = bool.fromEnvironment('CHOBO_CTX_8192');

/// The default n_ctx (a settings `n_ctx` still wins). iOS: 4096, or 8192 with [ctx8192] on and [physical] from
/// [kCtx8192MinPhysicalMemory]. Android: 8192 as before (no physical-memory reading there).
int contextForMemory(int? physical, {required bool isIOS, bool ctx8192 = kCtx8192}) {
  if (!isIOS) return 8192;
  return ctx8192 && physical != null && physical >= kCtx8192MinPhysicalMemory ? 8192 : 4096;
}

/// Simulator test hook (`--dart-define=CHOBO_TEST_PHYS_MEM=<bytes>`): replaces the physical memory reading so the
/// Mac can show the low-memory path on a simulator (which reports the Mac's RAM). Honoured ONLY when [release] is
/// false (kReleaseMode: debug / profile runs); a release or store archive always reads the real figure.
const kTestPhysMem = int.fromEnvironment('CHOBO_TEST_PHYS_MEM');
int? testPhysicalMemory({bool release = kReleaseMode, int value = kTestPhysMem}) => release || value <= 0 ? null : value;

/// The saved prompt states next to the model (models/states: the extract prefix and the chat prefix).
/// An upper estimate: 25 MB measured on the simulator 2026-12-12 with 13 categories (docs/platform-contract.md 3d).
const kStatesBytes = 64 * 1024 * 1024;

/// What must stay free after a fetch: max(1 GiB, 10% of the model). iOS needs room for its own work and
/// purges caches only for "important" usage; a phone that is left with less than this is "tight".
const kMarginFloorBytes = 1024 * 1024 * 1024;
int spaceMargin(int modelBytes) => modelBytes ~/ 10 > kMarginFloorBytes ? modelBytes ~/ 10 : kMarginFloorBytes;

/// Bytes per read/write of the import copy (progress is reported per chunk).
const kCopyChunkBytes = 8 * 1024 * 1024;

/// GGUF files start with these four bytes.
const kGgufMagic = [0x47, 0x47, 0x55, 0x46];

enum SpaceVerdict {
  /// Clearly enough: proceed without a tip.
  ok,

  /// Enough, but less than the margin would be left: a tip with Continue / Not now.
  tight,

  /// Not enough: a tip saying how much to free; no attempt is made.
  notEnough,

  /// The platform cannot say (no native call): proceed; a full disk mid-copy is still caught.
  unknown,
}

/// The free-space rule before a fetch: need = model + add-on + states (+ a second copy of the model while a
/// Files import exists twice) and, on top, the margin.
class SpaceCheck {
  const SpaceCheck({required this.free, required this.need, required this.margin});

  /// Bytes free for important usage (iOS volumeAvailableCapacityForImportantUsage), null = unknown.
  final int? free;
  final int need;
  final int margin;

  factory SpaceCheck.forFetch({required int? free, int modelBytes = kModelBytes, int adapterBytes = 0, int statesBytes = kStatesBytes, bool twoCopies = false}) =>
      SpaceCheck(
          free: free,
          need: modelBytes + adapterBytes + statesBytes + (twoCopies ? modelBytes : 0),
          margin: spaceMargin(modelBytes));

  SpaceVerdict get verdict {
    final f = free;
    if (f == null) return SpaceVerdict.unknown;
    if (f < need) return SpaceVerdict.notEnough;
    if (f - need < margin) return SpaceVerdict.tight;
    return SpaceVerdict.ok;
  }

  /// What is left after the fetch (negative when it cannot finish).
  int? get left => free == null ? null : free! - need;

  /// How much the user must free before a fetch can start (0 when it can).
  int get toFree => free == null || free! >= need ? 0 : need - free!;
}

/// "1.2 GB" (decimal, as iOS Settings shows storage).
String gb(int bytes) => bytes >= 1e9 ? '${(bytes / 1e9).toStringAsFixed(1)} GB' : '${(bytes / 1e6).toStringAsFixed(0)} MB';

/// "1.3 GB", rounded UP to 0.1 GB (a size the user must have or free is never understated).
String gbUp(int bytes) => bytes >= 1e9 ? '${((bytes / 1e8).ceil() / 10).toStringAsFixed(1)} GB' : '${(bytes / 1e6).ceil()} MB';

/// THE size of the AI model download in a packs build (owner ruling 2026-12-13): model + add-on pins, rounded up
/// ("3.2 GB"). Every text that names the download size takes it as a parameter (card, subscribe screen, Settings);
/// test/policy/model_packs_policy_test.dart checks it and that no other figure is written anywhere.
final String kPacksSize = gbUp(kModelBytes + kAdapterBytes);

// ---- no-AI mode: what code fills
/// An empty answer in the extract schema ("parser"): chobo_extract replays it (`content`) instead of calling
/// the model, so only the core's code steps fill anything (the date from the OCR lines, the registration
/// number by its anchored search).
const kEmptyAnswer = <String, Object?>{
  'merchant': '',
  'registration_number': null,
  'items': [],
  'adjustments': [],
  'subtotal_8': 0,
  'tax_8': null,
  'subtotal_10': 0,
  'tax_10': null,
  'total': 0,
};

/// The no-AI result: the core's date resolution and a code-found registration number; every other field
/// empty for the user to type (there is no code rule for the shop, the total, the items or the tax). The
/// decision is always "ask"; `no_ai: true` marks it (the review screen says so instead of listing checks).
Map<String, Object?> codeOnlyResult(Map<String, Object?> core) {
  final rc = (core['receipt'] as Map?) ?? const {};
  final reg = core['registration_number_source'] == 'code' ? rc['registration_number'] : null;
  return {
    'decision': 'ask',
    'reasons': ['no_ai'],
    'no_ai': true,
    'date': core['date'],
    'date_iso': core['date_iso'],
    'date_flagged': core['date_flagged'] ?? core['date_iso'] == null,
    // the date guard's reasons (core docs/llm-runtime.md "Date guard"), only when the core gave them
    for (final k in const ['date_reasons', 'date_max_age_days', 'alt_date'])
      if (core.containsKey(k)) k: core[k],
    'receipt': {'merchant': null, 'total': null, 'items': [], 'adjustments': [], 'registration_number': reg},
    'registration_number_source': reg == null ? null : 'code',
    'registration_line': reg == null ? null : core['registration_line'],
    'registration_candidates': core['registration_candidates'] ?? const [],
    'model': null,
  };
}

/// The code fill of a receipt the model could not read whole (its answer cut at the length limit, or the prompt
/// over the context): [codeOnlyResult] marked `too_long` (reason `too_long`). The review says so plainly and the
/// user completes it; it is never approved in bulk.
Map<String, Object?> tooLongResult(Map<String, Object?> code) => {...code, 'too_long': true, 'reasons': const ['too_long']};

// ---- model sources
/// Where the model comes from. A download source implements this later; there is no network code now.
abstract class ModelSource {
  String get id;

  /// Extra bytes the fetch needs at its peak on top of the final files (a Files import exists twice
  /// briefly: the picker's copy in tmp and ours).
  int peakExtraBytes(int modelBytes);
}

/// Today's path: the model is copied by cable from the Mac (tools/push-model.sh). The app only explains it.
class CableSource implements ModelSource {
  const CableSource();
  @override
  String get id => 'cable';
  @override
  int peakExtraBytes(int modelBytes) => 0;
}

/// "Import model from Files": the system document picker (file_picker; iOS hands over a copy in the app's
/// tmp, so no security-scoped access is needed), then [importModelFile].
class FilesSource implements ModelSource {
  const FilesSource();
  @override
  String get id => 'files';
  @override
  int peakExtraBytes(int modelBytes) => modelBytes;
}

/// How an import ended.
enum ImportEnd { done, notGguf, wrongModel, noSpace, failed, cancelled }

class ImportResult {
  const ImportResult(this.end, {this.sha256, this.bytes = 0, this.detail = ''});
  final ImportEnd end;
  final String? sha256;
  final int bytes;
  final String detail;
  bool get ok => end == ImportEnd.done;
}

/// True when [path] starts with the GGUF magic.
Future<bool> isGguf(String path) async {
  try {
    final f = await File(path).open();
    try {
      final b = await f.read(4);
      return b.length == 4 && [for (var i = 0; i < 4; i++) b[i] == kGgufMagic[i]].every((x) => x);
    } finally {
      await f.close();
    }
  } catch (_) {
    return false;
  }
}

/// Copies [src] to `<dest>.part` in [kCopyChunkBytes] chunks on a background isolate, hashing as it goes,
/// then checks the sha256 against [expectedSha] (null: any GGUF is accepted) and renames the part over
/// [dest]. A full disk (ENOSPC) or any failure removes the partial file. [onProgress] gets (done, total).
/// [cancel] completes to stop the copy (the partial file is removed).
Future<ImportResult> importModelFile(String src, String dest,
    {String? expectedSha = kModelSha256, void Function(int done, int total)? onProgress, Future<void>? cancel}) async {
  if (!await isGguf(src)) return const ImportResult(ImportEnd.notGguf);
  final part = '$dest.part';
  final rp = ReceivePort();
  final exit = ReceivePort();
  final iso = await Isolate.spawn(_copyMain, [rp.sendPort, src, part], onExit: exit.sendPort);
  final done = Completer<ImportResult>();
  var cancelled = false;
  unawaited(cancel?.then((_) {
    if (done.isCompleted) return;
    cancelled = true;
    iso.kill(priority: Isolate.immediate);
  }));
  rp.listen((m) {
    final l = m as List;
    switch (l[0]) {
      case 'p':
        onProgress?.call(l[1] as int, l[2] as int);
      case 'ok':
        if (!done.isCompleted) done.complete(ImportResult(ImportEnd.done, sha256: l[1] as String, bytes: l[2] as int));
      case 'nospace':
        if (!done.isCompleted) done.complete(ImportResult(ImportEnd.noSpace, detail: l[1] as String));
      case 'err':
        if (!done.isCompleted) done.complete(ImportResult(ImportEnd.failed, detail: l[1] as String));
    }
  });
  exit.listen((_) {
    if (!done.isCompleted) done.complete(ImportResult(cancelled ? ImportEnd.cancelled : ImportEnd.failed, detail: 'copy stopped'));
  });
  var r = await done.future;
  rp.close();
  exit.close();
  final p = File(part);
  if (r.ok && expectedSha != null && r.sha256 != expectedSha) {
    r = ImportResult(ImportEnd.wrongModel, sha256: r.sha256, bytes: r.bytes);
  }
  if (!r.ok) {
    try {
      if (p.existsSync()) p.deleteSync();
    } catch (_) {}
    return r;
  }
  await p.rename(dest);
  return r;
}

/// The copy isolate: [SendPort, src, part].
Future<void> _copyMain(List<Object?> a) async {
  final out = a[0] as SendPort;
  final src = File(a[1] as String), part = File(a[2] as String);
  RandomAccessFile? r, w;
  try {
    final total = src.lengthSync();
    r = src.openSync();
    w = part.openSync(mode: FileMode.write);
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    var done = 0;
    while (true) {
      final b = r.readSync(kCopyChunkBytes);
      if (b.isEmpty) break;
      w.writeFromSync(b);
      hash.add(b);
      done += b.length;
      out.send(['p', done, total]);
    }
    w.flushSync();
    w.closeSync();
    w = null;
    hash.close();
    out.send(['ok', digest.value.toString(), done]);
  } on FileSystemException catch (e) {
    try {
      w?.closeSync();
    } catch (_) {}
    w = null;
    try {
      if (part.existsSync()) part.deleteSync();
    } catch (_) {}
    out.send([isNoSpace(e) ? 'nospace' : 'err', '$e']);
  } catch (e) {
    out.send(['err', '$e']);
  } finally {
    try {
      r?.closeSync();
      w?.closeSync();
    } catch (_) {}
  }
}

/// ENOSPC (28 on Linux, Android and iOS / macOS).
bool isNoSpace(FileSystemException e) => e.osError?.errorCode == 28 || '${e.osError?.message}'.toLowerCase().contains('no space');

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// `.sha256.json` next to the model, in the shape AppModel._load reads (sha256, size, mtime in seconds).
Future<void> writeShaCache(File model, String sha) async {
  final st = model.statSync();
  await File('${model.path}.sha256.json')
      .writeAsString(jsonEncode({'sha256': sha, 'size': st.size, 'mtime': st.modified.millisecondsSinceEpoch ~/ 1000}), flush: true);
}

// ---- what the Settings model section uses (AppModel implements it; screens check `is`)
abstract class ModelFileServices implements Listenable {
  /// The switch "AI model on this phone" (settings.json `model_enabled`, default on).
  bool get modelEnabled;

  /// Off: the engine is unloaded (a running receipt extract is cancelled, a chat turn finishes first); the
  /// file stays. On: loads at once if the file is present.
  Future<void> setModelEnabled(bool on);
  bool get modelPresent;
  bool get modelLoaded;
  bool get modelLoading;

  /// The model file's size on the phone, or null.
  int? get modelSize;

  /// The student add-on (models/adapter.gguf): its size, or null when absent.
  int? get adapterBytes;

  /// Bytes free for important usage (the last reading), null when the platform cannot say.
  int? get freeBytes;
  Future<int?> refreshFreeSpace();

  /// The space rule for a fetch from [source] (reads the free space first).
  Future<SpaceCheck> spaceFor(ModelSource source);

  /// Bytes "Delete model file" frees: model + sha cache + add-on + saved states.
  int get modelFilesBytes;

  /// Unloads, then deletes the base model, its sha cache, the add-on and the saved prompt states; logs it.
  Future<void> deleteModelFiles();

  /// Unloads, deletes models/adapter.gguf (and the sha cache, so the next load re-verifies); logs it.
  Future<void> removeAdapter();

  /// Copies a picked file into models/ (space checked by the caller with [spaceFor]); then loads.
  Future<ImportResult> importModel(String pickedPath, {void Function(int done, int total)? onProgress, Future<void>? cancel});

  /// Looks again for the model file (after a cable push) and loads it if the switch is on.
  Future<void> recheckModel();
}

/// A past or current receipt scan, as the Delete action sees it.
class ScanLink {
  const ScanLink({this.rowId, this.eventId, this.store, this.amount, this.date, this.rowIds = const []});

  /// The live (or held) book row saved from this scan, or null (the first one when it was split).
  final String? rowId;

  /// Every live (or held) row of the scan's event: a receipt split by category has one per category
  /// (the dialog shows their sum in [amount]); empty means just [rowId].
  final List<String> rowIds;
  List<String> get allRowIds => rowIds.isNotEmpty ? rowIds : [?rowId];
  final String? eventId;
  final String? store;
  final int? amount;
  final String? date;
  bool get linked => rowId != null;
}

/// The result of deleting one scan: what went, and whether the book row can be undone.
class ScanDeleteResult {
  const ScanDeleteResult({required this.folderDeleted, this.rowDeleted = false});
  final bool folderDeleted;

  /// The book row was deleted with store op `delete_row` (one undo step: store op `undo`).
  final bool rowDeleted;
}
