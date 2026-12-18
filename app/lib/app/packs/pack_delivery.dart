// The model from Apple-hosted asset packs (store-packs builds, CHOBO_MODEL_DELIVERY=packs): the one gate state
// every AI entry point shows ([AiModelState]), the memory gate before ANY pack request, the download on the
// user's tap, the sha256 pins checked before first use (pack_verify.dart), the paths resolved once per process,
// and the probe diagnostics (milestone 1, docs/owner-asset-packs.md).
//
// No network code: the system (Background Assets) downloads; this file only talks to PackPlatform.
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../model_delivery.dart';
import '../model_files.dart';
import 'pack_platform.dart';
import 'pack_registry.dart';
import 'pack_verify.dart';

/// The plain states of AI reading in a packs build (ja/en wording: lib/l10n/fragments/packs_*.arb).
enum AiModelState {
  /// Below the memory floor (or memory unknown): never downloads, never asks the system anything.
  gated,

  /// Not on this iPhone yet (first run, or deleted): the card offers Download.
  notDownloaded,

  /// The system is downloading ([PackDelivery.progress]); [PackDelivery.paused] when it waits.
  downloading,

  /// Checking the sha256 pins (once per pack version).
  verifying,

  /// Both files are local and verified: AI reading can load the model.
  ready,

  /// The download or the check failed: the error text verbatim and Try again.
  failed,
}

/// What failed (M8; each has its own plain en/ja sentence on the card, the system's text stays verbatim in [PackDelivery.error]
/// and in the diagnostics):
/// - [download]: any other download failure (Try again);
/// - [network]: no internet connection (Try again);
/// - [interrupted]: the download stopped before it finished (Try again);
/// - [storage]: not enough free space, found before `ensure` or reported by the system (Try again; says how much);
/// - [verify]: the check of a downloaded file failed (Delete and download again);
/// - [unavailable]: Apple has no such pack, or this is not a packs build (update the app; Try again stays, since a
///   stale manifest right after launch can also say "not found");
/// - [cancelled]: the system or the user cancelled the request (Try again). Background Assets has no documented
///   cancel for a managed pack, so the card has no Cancel button; the state comes only from the system's answer.
enum PackFailureKind { download, network, interrupted, storage, verify, unavailable, cancelled }

/// Maps a native error ([code] from docs/pack-channel-contract.md, [text] verbatim) to its kind. The Swift side
/// sends `network`, `interrupted`, `no_space`, `cancelled` when it can tell from the NSError; the text is matched too
/// (status reports a failure as text only, and older natives send `failed` for everything).
PackFailureKind packFailureKindOf(String? code, String text) {
  switch (code) {
    case 'unavailable' || 'not_found':
      return PackFailureKind.unavailable;
    case 'cancelled':
      return PackFailureKind.cancelled;
    case 'network':
      return PackFailureKind.network;
    case 'interrupted':
      return PackFailureKind.interrupted;
    case 'no_space':
      return PackFailureKind.storage;
  }
  final t = text.toLowerCase();
  final url = t.contains('nsurlerrordomain');
  final n = int.tryParse(RegExp(r'code=(-?\d+)').firstMatch(t)?[1] ?? '');
  if (t.contains('cancellationerror') || (url && n == -999) || RegExp(r'\bcancell?ed\b').hasMatch(t)) return PackFailureKind.cancelled;
  if ((t.contains('nscocoaerrordomain') && n == 640) ||
      (t.contains('nsposixerrordomain') && n == 28) ||
      RegExp(r'no space left|out of space|not enough (free )?(space|storage)|insufficient (disk )?(space|storage)|enospc').hasMatch(t)) {
    return PackFailureKind.storage;
  }
  if (RegExp(r'assetpacknotfound|asset ?pack\b.*\bnot found|no asset pack|not available in this build').hasMatch(t)) return PackFailureKind.unavailable;
  if ((url && n == -1005) || RegExp(r'connection was lost|pipelinenotfound|interrupted').hasMatch(t)) return PackFailureKind.interrupted;
  if ((url && const [-1001, -1003, -1004, -1006, -1009, -1018, -1020].contains(n)) ||
      RegExp(r'not connected to the internet|internet connection appears to be offline|hostname could not be found').hasMatch(t)) {
    return PackFailureKind.network;
  }
  return PackFailureKind.download;
}

String _clock(DateTime t) => [t.hour, t.minute, t.second].map((v) => '$v'.padLeft(2, '0')).join(':');

/// One `ensure` call of one pack: its progress events, the first byte count they reported (0 = downloaded from the
/// start again; more = resumed or reused), whether bytes arrived, and how it ended (the error verbatim).
class PackAttempt {
  int events = 0;
  int? firstDone;
  bool bytes = false;
  String? outcome;

  /// The network path at the attempt's start (null: not read), app lifecycle changes during it with the clock time,
  /// and whether the app left the foreground (hidden, paused or detached) while it ran: the suspected cause of
  /// PipelineNotFound (Apple forum thread 848686).
  String? network;
  final lifecycle = <String>[];
  bool left = false;

  String line(int n) {
    final how = events == 0
        ? 'no progress events'
        : '${events == 1 ? '1 progress event' : '$events progress events'} from ${firstDone == 0 ? '0 B' : gb(firstDone!)}';
    final ctx = [
      if (network != null) 'net $network',
      left ? 'left the app' : 'in front',
      if (lifecycle.isNotEmpty) 'lifecycle ${lifecycle.join(', ')}',
    ].join(', ');
    return 'try$n ${outcome ?? 'running'} ($how) [$ctx]';
  }
}

/// One pack in the diagnostics (probe, M8 follow-up): its state, its last event with the clock time, every attempt
/// with its error verbatim (never shortened, on screen or in Copy diagnostics).
class PackTrace {
  String state = '-';
  int done = 0, total = 0;
  String? event, error;
  DateTime? at;
  final attempts = <PackAttempt>[];
  PackAttempt? get current => attempts.lastOrNull;

  String line(String id) => [
        'pack $id ${state == 'downloading' && total > 0 ? 'downloading ${gb(done)} of ${gb(total)}' : state}',
        'last ${event == null ? '-' : '$event ${_clock(at!)}'}',
        if (attempts.isNotEmpty) 'attempts ${attempts.length}',
        for (final (i, a) in attempts.indexed) a.line(i + 1),
        if (error != null && attempts.isEmpty) 'error $error',
      ].join(' · ');
}

/// The diagnostics line of the pack probe (Settings, hidden; "Copy diagnostics"). In memory only.
class PackDiagnostics {
  String pathKind = '-';

  /// null: not checked yet in this process.
  bool? mmapOk;
  int modelBytes = 0, adapterBytes = 0;
  double? downloadSeconds, shaSeconds, loadSeconds;

  /// The sha came from the verified cache (no hash in this process).
  bool shaCached = false;

  /// App lifecycle changes while a download ran: to the background, back to the foreground.
  int background = 0, foreground = 0;

  /// The descriptor(for:) route, tried only when the path could not be opened or mapped.
  String? descriptor;

  /// Errors verbatim, in order.
  final errors = <String>[];

  /// How the packs were requested: `together` or `add-on first` (one candidate cause of a failure).
  String? request;

  /// Per pack (model, add-on), in that order.
  final packs = <String, PackTrace>{};
  PackTrace trace(String id) => packs.putIfAbsent(id, PackTrace.new);

  /// The kind of the current failure (null when nothing failed), and how many old pack ids wait for removal.
  String? failKind;
  int oldIds = 0;

  /// The n_ctx of the last load and the physical memory (bytes) it was chosen from (contextForMemory; null:
  /// unknown). The KV memory the context costs is not in the line: the core reports no such figure (chobo_metrics
  /// has kv_tokens and the prefix states' in_ram_bytes only); it is measured on the simulator from footprints.
  int? nCtx, physicalMemory;

  String _s(double? v) => v == null ? '-' : '${v.toStringAsFixed(1)}s';

  /// One line the owner reads off the phone and pastes back.
  String line() => [
        'pack-probe 1',
        'path $pathKind',
        'mmap ${mmapOk == null ? '-' : mmapOk! ? 'ok' : 'failed'}',
        'bytes model $modelBytes add-on $adapterBytes',
        'download ${_s(downloadSeconds)}',
        'sha ${shaCached ? 'cached' : _s(shaSeconds)}',
        'load ${_s(loadSeconds)}',
        'bg $background fg $foreground',
        if (request != null) 'request $request',
        'ctx ${nCtx ?? '-'} phys ${physicalMemory ?? '-'}',
        for (final e in packs.entries) e.value.line(e.key),
        if (descriptor != null) 'descriptor $descriptor',
        if (failKind != null) 'fail $failKind',
        if (oldIds > 0) 'old $oldIds',
        'errors ${errors.isEmpty ? 'none' : errors.join(' || ')}',
      ].join(' | ');
}

class PackDelivery extends ModelDelivery {
  PackDelivery({
    required this.platform,
    required this.memoryOk,
    required this.cache,
    PackFileStat? Function(String path)? stat,
    this.modelPin = kModelSha256,
    this.adapterPin = kAdapterSha256,
    bool Function()? notify,
    bool Function()? readySeen,
    Future<void> Function()? markReadySeen,
    DateTime Function()? now,
    this.recordDescriptor = false,
    PackRegistry? registry,
    this.freeSpace,
    this.addonFirst = false,
    Future<void> Function(Duration)? sleep,
    this.retryDelay = const Duration(seconds: 5),
    bool Function()? mayResume,
  })  : mayResume = mayResume ?? (() => true),
        _sleep = sleep ?? ((d) => Future<void>.delayed(d)),
        registry = registry ?? PackRegistry.memory(),
        _stat = stat ?? _statFile,
        _notify = notify ?? (() => false),
        _readySeen = readySeen ?? (() => false),
        _markReadySeen = markReadySeen ?? (() async {}),
        _now = now ?? DateTime.now;

  final PackPlatform platform;
  final PackVerifyCache cache;

  /// The probe build: the add-on is requested first and alone, then the model, so a failure on the small pack shows
  /// in minutes instead of after 3 GB. Otherwise both are requested together (and the first failure shows at once).
  final bool addonFirst;

  /// The one automatic retry waits this long ([_ensureOne]); tests pass a [sleep] that returns at once.
  final Duration retryDelay;
  final Future<void> Function(Duration) _sleep;

  /// Every pack id of ours ever requested (pack_registry.dart): the old ones are removed after the new model is
  /// verified and loaded ([noteLoaded]).
  final PackRegistry registry;

  /// Bytes free for important usage (chobo/sys freeSpace), read before every `ensure` the user asks for; null =
  /// unknown (the request goes ahead; a system "out of space" still maps to [PackFailureKind.storage]).
  final Future<int?> Function()? freeSpace;
  final String modelPin, adapterPin;
  /// The memory gate (AppModel: physical memory known and at or above kMinPhysicalMemory).
  final bool Function() memoryOk;

  /// A download requested earlier may resume at launch without a tap ([check]): the store build with the paywall
  /// asks the subscription (SubscriptionController.mayResumeDownload; lib/app/shell.dart). False: the resume is held
  /// ([resumeHeld]) and runs on [resumeIfHeld] once access is granted. Default: always (no paywall).
  final bool Function() mayResume;

  /// [check] found a download to resume but [mayResume] said no.
  bool resumeHeld = false;

  /// Access was granted (the subscription): runs the held resume, if any (the same [check]).
  Future<void> resumeIfHeld() async {
    if (!resumeHeld) return;
    resumeHeld = false;
    await check();
  }

  /// Holds a resume while [mayResume] says no: not downloaded (Settings, locked, says the download comes after
  /// subscribing); nothing is asked of the system.
  bool _holdResume() {
    if (mayResume()) return false;
    resumeHeld = true;
    diag.errors.add('resume: held, no subscription');
    _set(AiModelState.notDownloaded);
    return true;
  }
  final PackFileStat? Function(String) _stat;
  final bool Function() _notify, _readySeen;
  final Future<void> Function() _markReadySeen;
  final DateTime Function() _now;

  /// The pack-probe build (CHOBO_PACK_PROBE): descriptor(for:) is also tried when the path works, for the record
  /// (the diagnostics line then shows both routes). Otherwise only after an open or mmap failure.
  final bool recordDescriptor;

  static const ids = [kModelPackId, kAdapterPackId];
  static const pinnedBytes = {kModelPackId: kModelBytes, kAdapterPackId: kAdapterBytes};

  static PackFileStat? _statFile(String path) {
    try {
      final st = File(path).statSync();
      return st.type == FileSystemEntityType.notFound ? null : PackFileStat.of(st);
    } catch (_) {
      return null;
    }
  }

  @override
  ModelDeliveryKind get kind => ModelDeliveryKind.packs;
  @override
  bool get canDownload => true;

  AiModelState _state = AiModelState.notDownloaded;
  AiModelState get aiState => _state;

  /// The last failure, verbatim (the system's text, or the check's).
  String? error;
  PackFailureKind? failureKind;

  /// The system says the download waits (no connection, or iOS decided to wait).
  bool paused = false;

  /// The one automatic retry runs: "Downloading again from the start…".
  bool restarting = false;

  /// A download the user started earlier did not finish and was not resumed (cellular): "The download did not
  /// finish." with Download. Cleared by the next request.
  bool unfinished = false;

  /// [PackFailureKind.storage] found before `ensure`: what the download needs free (the files, the saved states and
  /// room to unpack: [SpaceCheck] need + margin), what is free, and how much more to free. Null otherwise.
  int? spaceNeed, spaceFree, spaceToFree;

  /// The last local state the system reported (current and old ids), from [check].
  Map<String, PackStatus> local = const {};

  /// Old ids (requested once, not pinned by this app version) still in the registry.
  Set<String> get oldIds => registry.ids.difference(ids.toSet());

  /// Bytes the AI model packs take on this iPhone: the current packs that are local (the probe's bytes when known,
  /// else the pins) plus every old pack still local (the bytes recorded when it was requested). No native call.
  int get usageBytes {
    var sum = 0;
    for (final id in ids) {
      if (_state == AiModelState.ready || local[id]?.state == PackLocal.available) {
        final probed = id == kModelPackId ? diag.modelBytes : diag.adapterBytes;
        sum += probed > 0 ? probed : pinnedBytes[id]!;
      }
    }
    for (final id in oldIds) {
      if (local[id]?.state == PackLocal.available) sum += registry.bytesOf(id);
    }
    return sum;
  }

  /// 0..1 over both packs, null when the total is unknown yet.
  double? get progress => status.progress;

  /// The paths for this process, resolved once ([PackPlatform.paths]); null until both packs are local.
  PackPaths? paths;

  /// The verified stat of the model file (passed to the core as model_size / model_mtime, so it trusts the pin).
  PackFileStat? modelStat;

  /// "AI reading is ready" should be shown (once per pack version, until dismissed).
  bool readyNotice = false;

  final diag = PackDiagnostics();
  final _done = <String, int>{}, _total = <String, int>{};
  StreamSubscription<PackEvent>? _sub;
  DateTime? _downloadStart;

  void _set(AiModelState s, {String? err, PackFailureKind? kind}) {
    _state = s;
    error = err;
    failureKind = s == AiModelState.failed ? (kind ?? PackFailureKind.download) : null;
    diag.failKind = failureKind?.name;
    if (failureKind != PackFailureKind.storage) spaceNeed = spaceFree = spaceToFree = null;
    if (s != AiModelState.downloading) {
      paused = false;
      restarting = false;
    }
    if (err != null) diag.errors.add(err);
    status = switch (s) {
      AiModelState.ready => DeliveryStatus.ready,
      AiModelState.downloading => _downloadingStatus(),
      AiModelState.failed => DeliveryStatus(DeliveryState.error, error: err),
      _ => DeliveryStatus.missing,
    }; // notifies
    _syncAwake();
  }

  /// One percentage over BOTH packs (RC1.1, 2026-12-14): a pack that has not reported its size yet counts with its
  /// pinned size, so the bar never shows the small add-on alone (87 %) and then drops to the model's 2 %. The bytes
  /// downloaded are the same sum.
  DeliveryStatus _downloadingStatus() {
    // before any pack has reported anything: no percentage yet (the bar is indeterminate)
    if (_total.isEmpty && _done.values.every((v) => v == 0)) return const DeliveryStatus(DeliveryState.downloading);
    var done = 0, total = 0;
    for (final id in ids) {
      final t = _total[id] ?? pinnedBytes[id]!;
      total += t;
      done += (_done[id] ?? 0).clamp(0, t);
    }
    return DeliveryStatus(DeliveryState.downloading, done: done, total: total);
  }

  /// The memory gate. Checked before every call to the platform: a phone below the floor (or whose memory is
  /// unknown) never asks the system anything about packs (the first reference to AssetPackManager opts the app
  /// into automatic management).
  bool get allowed => memoryOk();

  @override
  void refresh() => unawaited(check());

  /// At launch and on Settings' visit: the local state (no network), then the check of local files.
  Future<void> check() async {
    if (!allowed) return _set(AiModelState.gated);
    if (_state == AiModelState.downloading || _state == AiModelState.verifying) return;
    Map<String, PackStatus> st;
    final old = oldIds;
    diag.oldIds = old.length;
    try {
      st = await platform.status([...ids, ...old]);
    } on PackFailure catch (e) {
      return _set(AiModelState.failed, err: e.message, kind: packFailureKindOf(e.code, e.message));
    } catch (e) {
      return _set(AiModelState.failed, err: '$e');
    }
    local = st;
    for (final id in ids) {
      if (st[id]?.state == PackLocal.available) {
        try {
          registry.complete(id);
        } catch (_) {}
      }
    }
    _traceOrder();
    for (final id in ids) {
      final s = st[id];
      if (s == null) continue;
      diag.trace(id)
        ..state = s.state.name
        ..done = s.done
        ..total = s.total
        ..error = s.error ?? diag.trace(id).error;
    }
    final all = [for (final id in ids) st[id]?.state ?? PackLocal.absent];
    if (all.every((s) => s == PackLocal.available)) {
      await _verify();
    } else if (all.contains(PackLocal.downloading)) {
      if (_holdResume()) return;
      // started in an earlier process (the app was killed or left) and still running in the system: show its
      // progress at once and wait for it again (returns when local); no new tap is needed
      for (final id in ids) {
        final s = st[id]!;
        if (s.total > 0) _total[id] = s.total;
        if (s.state == PackLocal.available && s.total > 0) {
          _done[id] = s.total;
        } else if (s.done > 0) {
          _done[id] = s.done;
        }
      }
      // never awaited: app start (OCR, the book) must not wait for a 3 GB download (Mac RC run 2026-12-14: 3 m 29 s)
      unawaited(_fetch());
    } else if (all.contains(PackLocal.failed)) {
      final e = [for (final id in ids) st[id]?.error].whereType<String>().firstOrNull ?? 'failed';
      _set(AiModelState.failed, err: e, kind: packFailureKindOf(null, e));
    } else if (ids.any((id) => st[id]?.state != PackLocal.available && registry.pending(id))) {
      // the user started this download in an earlier process and it never completed here; `localStatus` of a new
      // process does not report it (Mac RC run): resume it without a tap (the same retry rules), except on cellular
      // or an expensive path, where the user chooses again ("The download did not finish." + Download)
      if (_holdResume()) return;
      diag.errors.add('resume: requested earlier, not complete (${[for (final id in ids) '$id ${st[id]?.state.name}'].join(', ')})');
      if (await _onCellular()) {
        unfinished = true;
        return _set(AiModelState.notDownloaded);
      }
      if (!await _spaceOk()) return;
      unawaited(_fetch()); // never awaited (as above)
    } else {
      _set(AiModelState.notDownloaded);
    }
  }

  /// The user's Download / Try again.
  @override
  Future<void> start() async {
    if (!allowed) return _set(AiModelState.gated);
    if (_state == AiModelState.downloading || _state == AiModelState.verifying || _state == AiModelState.ready) return;
    if (!await _spaceOk()) return;
    await _fetch();
  }

  /// Free space before `ensure` (each tap reads it again): the missing packs, the saved states and room to unpack
  /// ([SpaceCheck.forFetch] need + margin). Short: failed (storage) with how much is needed; nothing is requested.
  Future<bool> _spaceOk() async {
    final read = freeSpace;
    if (read == null) return true;
    int? free;
    try {
      free = await read();
    } catch (_) {}
    if (free == null) return true;
    bool missing(String id) => local[id]?.state != PackLocal.available;
    final c = SpaceCheck.forFetch(
        free: free, modelBytes: missing(kModelPackId) ? kModelBytes : 0, adapterBytes: missing(kAdapterPackId) ? kAdapterBytes : 0);
    final need = c.need + c.margin;
    if (free >= need) return true;
    _set(AiModelState.failed, err: 'not enough free space: $free bytes free, $need needed', kind: PackFailureKind.storage);
    spaceNeed = need;
    spaceFree = free;
    spaceToFree = need - free;
    notifyListeners();
    return false;
  }

  Future<void> _fetch() async {
    _sub ??= platform.events.listen(_onEvent);
    _downloadStart = _now();
    diag.oldIds = oldIds.length;
    _set(AiModelState.downloading);
    for (final id in ids) {
      try {
        registry.add(id, pinnedBytes[id]!); // before the request: an id the system may hold is always listed
      } catch (e) {
        diag.errors.add('registry: $e');
      }
    }
    _traceOrder();
    unfinished = false;
    diag.request = addonFirst ? 'add-on first' : 'together';
    try {
      if (addonFirst) {
        await _ensureOne(kAdapterPackId);
        await _ensureOne(kModelPackId);
      } else {
        await Future.wait([for (final id in ids) _ensureOne(id)], eagerError: true);
      }
    } on PackFailure catch (e) {
      return _set(AiModelState.failed, err: e.message, kind: packFailureKindOf(e.code, e.message));
    } catch (e) {
      return _set(AiModelState.failed, err: '$e');
    }
    diag.downloadSeconds = _now().difference(_downloadStart!).inMilliseconds / 1000;
    await _verify();
  }

  void _traceOrder() {
    for (final id in ids) {
      diag.trace(id);
    }
  }

  /// The failures one automatic retry may cure (the owner's phone: PipelineNotFound at the end of the first model
  /// download, fine on the second): "PipelineNotFound" anywhere in the text (Swift sends the description, the
  /// underlying errors and the userInfo), or a generic processing / failed error. The private helper domain
  /// `ManagedBackgroundAssetsHelper.ErrorCoding.SwiftErrorProjection` Code=1 is generic by itself and is NOT a
  /// reason of its own. Never unavailable (AssetPackNotFound), no_space, cancelled or network (a few seconds do not
  /// bring the network back); the caller also requires that bytes arrived and that the path is not cellular.
  static bool retryable(PackFailureKind kind, String text) =>
      kind != PackFailureKind.unavailable &&
      (text.contains('PipelineNotFound') || kind == PackFailureKind.download || kind == PackFailureKind.interrupted);

  /// One pack's `ensure`, traced per attempt. When it fails after bytes arrived (a downloading event with done > 0,
  /// or done = total) with a [retryable] failure, it is requested ONCE more after [retryDelay], without a tap; a
  /// second failure is the card's failure (Try again).
  Future<void> _ensureOne(String id) async {
    final t = diag.trace(id);
    for (var n = 1;; n++) {
      final a = PackAttempt();
      t.attempts.add(a);
      a.network = await _networkNow();
      try {
        await platform.ensure(id, notify: _notify());
        a.outcome = 'ok';
        _done[id] = _total[id] ?? pinnedBytes[id]!; // local now, even if the system sent no events for it
        if (_state == AiModelState.downloading) status = _downloadingStatus();
        try {
          registry.complete(id);
        } catch (_) {}
        t
          ..state = 'available'
          ..error = null;
        return;
      } catch (e) {
        final code = e is PackFailure ? e.code : null;
        final text = e is PackFailure ? e.message : '$e';
        final kind = packFailureKindOf(code, text);
        a.outcome = 'failed ${_clock(_now())} $text';
        t
          ..state = 'failed'
          ..error = text;
        final retry = n == 1 && a.bytes && kind != PackFailureKind.storage && kind != PackFailureKind.cancelled && retryable(kind, text) && allowed;
        if (!retry) rethrow;
        if (await _onCellular()) {
          diag.errors.add('$id: $text (no automatic retry on cellular)');
          rethrow; // Try again, by the user's choice
        }
        diag.errors.add('$id: $text (retrying once)');
        t.state = 'retrying';
        restarting = true;
        _done[id] = 0;
        status = _downloadingStatus();
        await _sleep(retryDelay);
        if (!allowed) rethrow;
      }
    }
  }

  void _onEvent(PackEvent e) {
    if (ids.contains(e.id)) {
      final t = diag.trace(e.id)
        ..event = e.kind.name
        ..at = _now();
      if (e.total > 0) t.total = e.total;
      if (e.kind == PackEventKind.downloading) t.done = e.done;
      final a = t.current;
      if (a != null && a.outcome == null) {
        if (e.kind == PackEventKind.downloading) {
          a.events++;
          a.firstDone ??= e.done;
          if (e.done > 0) a.bytes = true;
        }
        if ((e.kind == PackEventKind.finished || e.kind == PackEventKind.failed) && e.total > 0 && e.done == e.total) a.bytes = true;
      }
      t.state = switch (e.kind) {
        PackEventKind.failed => 'failed',
        PackEventKind.finished => 'available',
        PackEventKind.paused => 'paused',
        _ => 'downloading',
      };
      if (e.error != null) t.error = e.error;
    }
    if (!ids.contains(e.id) || _state != AiModelState.downloading) return;
    switch (e.kind) {
      case PackEventKind.began || PackEventKind.downloading:
        paused = false;
        if (e.total > 0) _total[e.id] = e.total;
        if (e.kind == PackEventKind.downloading) _done[e.id] = e.done;
      case PackEventKind.paused:
        paused = true;
      case PackEventKind.finished:
        if (_total[e.id] != null) _done[e.id] = _total[e.id]!;
      case PackEventKind.failed:
        if (e.error != null) diag.errors.add(e.error!); // ensure() throws with the same text; the state follows it
    }
    status = _downloadingStatus();
  }

  /// The app went to the background or came back while a download ran (the probe's abandon test).
  void noteLifecycle(AppLifecycleState s) {
    _foreground = s == AppLifecycleState.resumed;
    _syncAwake();
    if (_state != AiModelState.downloading) return;
    if (s == AppLifecycleState.paused) diag.background++;
    if (s == AppLifecycleState.resumed) diag.foreground++;
    for (final t in diag.packs.values) {
      final a = t.current;
      if (a == null || a.outcome != null) continue;
      a.lifecycle.add('${s.name} ${_clock(_now())}');
      if (s == AppLifecycleState.hidden || s == AppLifecycleState.paused || s == AppLifecycleState.detached) a.left = true;
    }
    notifyListeners();
  }

  // ---- keep the screen on while downloading in front (leaving the app can lose the download: thread 848686)
  bool _foreground = true, _awake = false;
  int _views = 0;

  /// An AI model card is on screen (Scan, Settings, Chat): the screen is kept on only while one is.
  void attachView() {
    _views++;
    _syncAwake();
  }

  void detachView() {
    if (_views > 0) _views--;
    _syncAwake();
  }

  /// On exactly while a pack downloads, the app is in front and a card shows it; off on finish, failure, leaving
  /// the app, or the card going away. Never on a memory-gated phone (it never downloads).
  void _syncAwake() {
    final want = allowed && _state == AiModelState.downloading && _foreground && _views > 0;
    if (want == _awake) return;
    _awake = want;
    unawaited(platform.keepAwake(want).catchError((Object e) => diag.errors.add('keepAwake: $e')));
  }

  Future<String> _networkNow() async {
    try {
      return '${await platform.network()}';
    } catch (e) {
      return 'unknown';
    }
  }

  Future<bool> _onCellular() async {
    try {
      return (await platform.network()).cellular;
    } catch (_) {
      return false;
    }
  }

  /// Paths once per process, then each file: stat (url(for:) may name a missing file), the cache, the native
  /// open + mmap (+ sha256 when not cached), the pin.
  Future<void> _verify() async {
    try {
      paths ??= await platform.paths();
    } catch (e) {
      return _set(AiModelState.failed, err: '$e');
    }
    final p = paths!;
    diag.pathKind = p.kind;
    var hashed = 0.0;
    var anyHash = false;
    for (final (id, path, pin, rel) in [(kModelPackId, p.model, modelPin, kModelPackPath), (kAdapterPackId, p.adapter, adapterPin, kAdapterPackPath)]) {
      final st = _stat(path);
      if (st == null) return _set(AiModelState.failed, err: 'file missing: $rel');
      final cached = cache.trusted(id, st, pin);
      if (!cached) {
        anyHash = true;
        _set(AiModelState.verifying);
      }
      FileProbe probe;
      try {
        probe = await platform.probe(path, hash: !cached);
      } catch (e) {
        return _set(AiModelState.failed, err: '$e');
      }
      diag.mmapOk = (diag.mmapOk ?? true) && probe.opened && probe.mapped;
      if (id == kModelPackId) {
        diag.modelBytes = probe.bytes;
      } else {
        diag.adapterBytes = probe.bytes;
      }
      if (!probe.opened || !probe.mapped) {
        await _tryDescriptor(id, rel);
        return _set(AiModelState.failed, err: '${probe.opened ? 'mmap' : 'open'} failed: ${probe.error ?? '?'}');
      }
      if (recordDescriptor && id == kModelPackId) await _tryDescriptor(id, rel);
      if (probe.error != null) {
        // opened and mapped, but not a GGUF file (the native magic check): never used
        await cache.forget(id);
        return _set(AiModelState.failed, err: '$rel: ${probe.error}', kind: PackFailureKind.verify);
      }
      if (!cached) {
        hashed += probe.seconds;
        if (probe.sha256 != pin) {
          await cache.forget(id);
          return _set(AiModelState.failed, err: 'sha256 mismatch $rel: ${probe.sha256} != $pin', kind: PackFailureKind.verify);
        }
        await cache.remember(id, st, probe.sha256!);
      }
      if (id == kModelPackId) modelStat = st;
    }
    diag.shaCached = !anyHash;
    if (anyHash) diag.shaSeconds = hashed;
    readyNotice = !_readySeen(); // once per pack version: until dismissed (settings.json pack_ready_seen)
    _set(AiModelState.ready);
  }

  Future<void> _tryDescriptor(String id, String rel) async {
    try {
      final d = await platform.probeDescriptor(id, rel, hash: false);
      diag.descriptor = d.opened ? 'fd ok${d.mapped ? ', mmap ok' : ', mmap failed'} ${d.bytes} B' : 'failed: ${d.error}';
    } catch (e) {
      diag.descriptor = 'failed: $e';
    }
  }

  /// The core reported a model hash other than the pin after a load: never used; the user is told.
  Future<void> rejectLoaded(String sha) async {
    await cache.forget();
    _set(AiModelState.failed, err: 'sha256 mismatch after load: $sha', kind: PackFailureKind.verify);
  }

  /// The opt-in "Notify me when the download finishes" (Settings; default off): iOS asks for permission now, on
  /// the user's switch. Never on a phone below the memory floor.
  Future<bool> requestNotifications() async {
    if (!allowed) return false;
    try {
      return await platform.requestNotifications();
    } catch (e) {
      diag.errors.add('notifications: $e');
      return false;
    }
  }

  /// Dismisses "AI reading is ready" (remembered: it is not shown again for this pack).
  Future<void> dismissReady() async {
    readyNotice = false;
    notifyListeners();
    await _markReadySeen();
  }

  /// The new model was verified AND loaded (AppModel, after a successful load): only now are the old pack ids of
  /// ours removed (never the only working model before the new one is proven). An id the system does not hold any
  /// more is dropped from the list; a failed remove stays listed and is tried again after the next load (a crash
  /// between the load and the remove is retried at the next launch the same way).
  Future<void> noteLoaded() async {
    if (!allowed || _state != AiModelState.ready) return;
    final old = oldIds.toList()..sort();
    if (old.isEmpty) return;
    await _removeOld(old);
    notifyListeners();
  }

  Future<void> _removeOld(List<String> old) async {
    Map<String, PackStatus> st;
    try {
      st = await platform.status(old);
    } catch (e) {
      diag.errors.add('status of old packs: $e');
      return;
    }
    for (final id in old) {
      if (st[id]?.state == PackLocal.absent) {
        registry.drop(id);
        continue;
      }
      try {
        await platform.remove(id);
        registry.drop(id);
      } on PackFailure catch (e) {
        diag.errors.add('remove $id: ${e.message}');
        if (packFailureKindOf(e.code, e.message) == PackFailureKind.unavailable) registry.drop(id); // the system has no such pack
      } catch (e) {
        diag.errors.add('remove $id: $e');
      }
    }
    local = {...local}..removeWhere((id, _) => !registry.ids.contains(id) && !ids.contains(id));
    diag.oldIds = oldIds.length;
  }

  /// Delete AI model: removes both packs (and any old pack of ours still listed) and forgets the verification. The
  /// paths of this process are dropped.
  Future<void> removePacks() async {
    if (!allowed) return _set(AiModelState.gated);
    final old = oldIds.toList()..sort();
    for (final id in ids) {
      try {
        await platform.remove(id);
        registry.drop(id);
      } catch (e) {
        diag.errors.add('remove $id: $e');
      }
    }
    if (old.isNotEmpty) await _removeOld(old);
    local = const {};
    await cache.forget();
    paths = null;
    modelStat = null;
    readyNotice = false;
    _done.clear();
    _total.clear();
    _set(AiModelState.notDownloaded);
  }

  @override
  Future<ImportResult> importFromFiles(String pickedPath) => throw UnsupportedError('asset packs are downloaded by the system');

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
