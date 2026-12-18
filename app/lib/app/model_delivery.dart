// How the AI model gets onto the phone (ModelSource / ModelDelivery). Three kinds:
//  - bundled: the model is part of the app bundle (--dart-define=CHOBO_BUNDLED_MODEL=true), read-only. Settings
//    shows no delete / switch / import for it, the onboarding skips its model step, and the wipe never
//    touches it (the wipe deletes only under Documents, and the bundle is outside Documents).
//  - documents: the model in Documents/models, imported from Files (today's default, unchanged).
//  - download: fetched by a [ModelTransport]. The transport is the swappable part (Apple-hosted asset packs,
//    or own hosting, later). This build has only [UnavailableTransport]: it says "not available in this
//    build" and the UI offers Import from Files instead.
//  - packs: Apple-hosted asset packs (Background Assets), the store-packs build (CHOBO_MODEL_DELIVERY=packs):
//    lib/app/packs/pack_delivery.dart. The system downloads; the app has no network code for it.
//
// Network policy (test/policy/privacy_invariants_test.dart): this file is the ONLY lib/ file allowed to
// contain network code, for a future download transport. Today it contains none.
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/sys.dart';
import 'build_flags.dart';
import 'model_files.dart';

enum ModelDeliveryKind { bundled, documents, download, packs }

enum DeliveryState { missing, downloading, paused, ready, error }

/// Error codes in [DeliveryStatus.error].
const kDeliveryNotAvailable = 'not_available', kDeliveryNoSpace = 'no_space', kDeliveryBundleMissing = 'bundle_missing';

class DeliveryStatus {
  const DeliveryStatus(this.state, {this.done = 0, this.total = 0, this.error});
  static const missing = DeliveryStatus(DeliveryState.missing);
  static const ready = DeliveryStatus(DeliveryState.ready);
  final DeliveryState state;

  /// Bytes fetched or copied so far, of [total] (0 = unknown).
  final int done, total;

  /// For [DeliveryState.error]: a code above, an [ImportEnd] name, or the failure text.
  final String? error;

  /// 0..1, or null when the total is unknown.
  double? get progress => total > 0 ? done / total : null;
  @override
  String toString() => 'DeliveryStatus(${state.name}${state == DeliveryState.error ? ' $error' : ''}${total > 0 ? ' $done/$total' : ''})';
}

/// The Files import of today ([ModelFileServices.importModel] has this shape).
typedef ModelImporter = Future<ImportResult> Function(String pickedPath, {void Function(int done, int total)? onProgress, Future<void>? cancel});

/// What a download would run over (for the "use Wi-Fi" note). Unknown in this build (no native check yet).
enum NetworkKind { unmetered, metered, unknown }

/// The pre-download check: space ([Sys.freeSpace]) and the network kind.
class DownloadPreflight {
  const DownloadPreflight(this.space, this.network);
  final SpaceCheck space;
  final NetworkKind network;
  bool get canStart => space.verdict != SpaceVerdict.notEnough;
}

/// The swappable download mechanism.
abstract class ModelTransport {
  /// e.g. none | apple-asset-pack | own-hosting
  String get id;

  /// False: this build cannot fetch the model at all.
  bool get available;

  /// The size the fetch delivers (for the space check).
  int get totalBytes;

  /// Starts or continues (after a stop) the fetch into Documents/models; reports progress. Completes true
  /// when the model is in place, false when [stop] completed first (the partial data is kept for a resume).
  /// Throws on failure.
  Future<bool> fetch({required void Function(int done, int total) onProgress, required Future<void> stop});

  /// Drops any partial data (cancel).
  Future<void> discard();
}

/// This build: no download. Never fetches anything.
class UnavailableTransport implements ModelTransport {
  const UnavailableTransport();
  @override
  String get id => 'none';
  @override
  bool get available => false;
  @override
  int get totalBytes => kModelBytes;
  @override
  Future<bool> fetch({required void Function(int done, int total) onProgress, required Future<void> stop}) =>
      throw StateError(kDeliveryNotAvailable);
  @override
  Future<void> discard() async {}
}

/// A download as a [ModelSource] for the space rule (no second copy at the peak).
class DownloadSource implements ModelSource {
  const DownloadSource();
  @override
  String get id => 'download';
  @override
  int peakExtraBytes(int modelBytes) => 0;
}

/// The interface the onboarding and Settings use. Actions that do not apply to a kind are no-ops.
abstract class ModelDelivery extends ChangeNotifier {
  ModelDeliveryKind get kind;
  DeliveryStatus _status = DeliveryStatus.missing;
  DeliveryStatus get status => _status;

  @protected
  set status(DeliveryStatus s) {
    _status = s;
    notifyListeners();
  }

  /// Bundled: the model cannot be deleted or replaced from the app (the enable switch stays: off unloads it).
  bool get readOnly => kind == ModelDeliveryKind.bundled;

  /// The onboarding shows its model step (not when the model comes with the app, and not for packs: nothing is
  /// asked at launch; the download card is on Scan and in Settings).
  bool get showsOnboardingStep => kind != ModelDeliveryKind.bundled && kind != ModelDeliveryKind.packs;

  /// "Import from Files" is offered (documents, and as the fallback of download; never for packs).
  bool get canImport => !readOnly && kind != ModelDeliveryKind.packs;

  /// A download can run in this build.
  bool get canDownload => false;

  /// Reads the presence again (after an import elsewhere, a cable push, a delete).
  void refresh();

  Future<void> start() async {}
  Future<void> pause() async {}
  Future<void> resume() async {}
  Future<void> cancel() async {}

  /// Copies [pickedPath] (from the system document picker) into Documents/models.
  Future<ImportResult> importFromFiles(String pickedPath);
}

/// Shared by documents and download: the Files import with its status.
mixin _FilesImport on ModelDelivery {
  ModelImporter get importer;
  Completer<void>? _importStop;

  Future<ImportResult> _import(String pickedPath) async {
    _importStop = Completer<void>();
    status = const DeliveryStatus(DeliveryState.downloading);
    final r = await importer(pickedPath,
        onProgress: (d, t) => status = DeliveryStatus(DeliveryState.downloading, done: d, total: t), cancel: _importStop!.future);
    _importStop = null;
    status = switch (r.end) {
      ImportEnd.done => DeliveryStatus.ready,
      ImportEnd.cancelled => DeliveryStatus.missing,
      _ => DeliveryStatus(DeliveryState.error, error: r.end == ImportEnd.failed ? r.detail : r.end.name),
    };
    return r;
  }

  bool _cancelImport() {
    final s = _importStop;
    if (s == null || s.isCompleted) return false;
    s.complete();
    return true;
  }
}

class BundledDelivery extends ModelDelivery {
  BundledDelivery(this.path, {bool Function(String path)? exists}) : _exists = exists ?? ((p) => File(p).existsSync()) {
    refresh();
  }

  /// Inside the app bundle (read-only).
  final String path;
  final bool Function(String) _exists;
  @override
  ModelDeliveryKind get kind => ModelDeliveryKind.bundled;
  @override
  void refresh() => status = _exists(path) ? DeliveryStatus.ready : const DeliveryStatus(DeliveryState.error, error: kDeliveryBundleMissing);
  @override
  Future<ImportResult> importFromFiles(String pickedPath) => throw UnsupportedError('the bundled model is read-only');
}

class DocumentsDelivery extends ModelDelivery with _FilesImport {
  DocumentsDelivery({required this.present, required this.importer}) {
    refresh();
  }
  final bool Function() present;
  @override
  final ModelImporter importer;
  @override
  ModelDeliveryKind get kind => ModelDeliveryKind.documents;
  @override
  void refresh() {
    if (status.state != DeliveryState.downloading) status = present() ? DeliveryStatus.ready : DeliveryStatus.missing;
  }

  @override
  Future<void> cancel() async => _cancelImport();
  @override
  Future<ImportResult> importFromFiles(String pickedPath) => _import(pickedPath);
}

class DownloadDelivery extends ModelDelivery with _FilesImport {
  DownloadDelivery({
    required this.present,
    required this.importer,
    this.transport = const UnavailableTransport(),
    Future<int?> Function()? freeSpace,
    Future<NetworkKind> Function()? network,
  })  : _freeSpace = freeSpace ?? Sys.freeSpace,
        _network = network ?? (() async => NetworkKind.unknown) {
    refresh();
  }
  final bool Function() present;
  @override
  final ModelImporter importer;
  final ModelTransport transport;
  final Future<int?> Function() _freeSpace;
  final Future<NetworkKind> Function() _network;
  Completer<void>? _stop;
  bool _cancelling = false;

  @override
  ModelDeliveryKind get kind => ModelDeliveryKind.download;
  @override
  bool get canDownload => transport.available;

  @override
  void refresh() {
    if (status.state == DeliveryState.downloading || status.state == DeliveryState.paused) return;
    status = present() ? DeliveryStatus.ready : DeliveryStatus.missing;
  }

  /// The Wi-Fi / space check shown before Start.
  Future<DownloadPreflight> preflight() async =>
      DownloadPreflight(SpaceCheck.forFetch(free: await _freeSpace(), modelBytes: transport.totalBytes), await _network());

  @override
  Future<void> start() async {
    if (status.state == DeliveryState.downloading || status.state == DeliveryState.ready) return;
    if (!transport.available) {
      status = const DeliveryStatus(DeliveryState.error, error: kDeliveryNotAvailable);
      return;
    }
    if (!(await preflight()).canStart) {
      status = const DeliveryStatus(DeliveryState.error, error: kDeliveryNoSpace);
      return;
    }
    await _run();
  }

  Future<void> _run() async {
    _stop = Completer<void>();
    _cancelling = false;
    status = DeliveryStatus(DeliveryState.downloading, done: status.done, total: status.total);
    try {
      final complete = await transport.fetch(
          onProgress: (d, t) => status = DeliveryStatus(DeliveryState.downloading, done: d, total: t), stop: _stop!.future);
      if (complete) {
        status = DeliveryStatus.ready;
      } else if (_cancelling) {
        await transport.discard();
        status = DeliveryStatus.missing;
      } else {
        status = DeliveryStatus(DeliveryState.paused, done: status.done, total: status.total);
      }
    } catch (e) {
      status = DeliveryStatus(DeliveryState.error, error: '$e');
    } finally {
      _stop = null;
    }
  }

  @override
  Future<void> pause() async {
    if (status.state == DeliveryState.downloading && _stop?.isCompleted == false) _stop!.complete();
  }

  @override
  Future<void> resume() async {
    if (status.state == DeliveryState.paused) await _run();
  }

  @override
  Future<void> cancel() async {
    if (_cancelImport()) return;
    if (status.state == DeliveryState.downloading && _stop?.isCompleted == false) {
      _cancelling = true;
      _stop!.complete();
    } else if (status.state == DeliveryState.paused) {
      await transport.discard();
      status = DeliveryStatus.missing;
    }
  }

  @override
  Future<ImportResult> importFromFiles(String pickedPath) => _import(pickedPath);
}

/// The folder inside the app bundle that holds the bundled model (the Xcode side copies it there).
const kBundledModelDir = 'models';

/// `<App>.app/models/<file>`: next to the executable on iOS (Runner.app/Runner). Outside Documents, so no
/// wipe or delete reaches it.
String bundledModelPath(String fileName, {String? executable}) =>
    '${File(executable ?? Platform.resolvedExecutable).parent.path}/$kBundledModelDir/$fileName';

/// The kind for a CHOBO_MODEL_DELIVERY value; empty = the default rule (bundled with CHOBO_BUNDLED_MODEL, whose
/// default is the store build, else documents). Unknown values throw (tools/ios scripts pass only the four).
ModelDeliveryKind deliveryKindFor(String define, {required bool bundled}) => switch (define) {
      '' => bundled ? ModelDeliveryKind.bundled : ModelDeliveryKind.documents,
      'bundled' => ModelDeliveryKind.bundled,
      'packs' => ModelDeliveryKind.packs,
      'documents' => ModelDeliveryKind.documents,
      'download' => ModelDeliveryKind.download,
      _ => throw ArgumentError.value(define, 'CHOBO_MODEL_DELIVERY', 'bundled | packs | documents | download'),
    };

/// The kind this build uses: CHOBO_MODEL_DELIVERY when set, else bundled with CHOBO_BUNDLED_MODEL (default: the
/// store build), else documents. The same rule as [deliveryKindFor] (a const needs the conditional form; an
/// unknown value falls back to the default rule here, and the build scripts refuse it).
const ModelDeliveryKind kModelDeliveryKind = kModelDeliveryDefine == 'packs'
    ? ModelDeliveryKind.packs
    : kModelDeliveryDefine == 'bundled'
        ? ModelDeliveryKind.bundled
        : kModelDeliveryDefine == 'documents'
            ? ModelDeliveryKind.documents
            : kModelDeliveryDefine == 'download'
                ? ModelDeliveryKind.download
                : kBundledModel
                    ? ModelDeliveryKind.bundled
                    : ModelDeliveryKind.documents;

/// The pack delivery of an [AppModel] (lib/app/packs/pack_delivery.dart implements the delivery; AppModel this).
abstract class PackHost {
  ModelDelivery get packDelivery;
}

/// The delivery for [files] (AppModel) in this build.
ModelDelivery modelDeliveryFor(ModelFileServices files, {ModelDeliveryKind kind = kModelDeliveryKind, required String modelPath}) =>
    switch (kind) {
      ModelDeliveryKind.bundled => BundledDelivery(modelPath),
      ModelDeliveryKind.documents => DocumentsDelivery(present: () => files.modelPresent, importer: files.importModel),
      ModelDeliveryKind.download => DownloadDelivery(present: () => files.modelPresent, importer: files.importModel),
      // a host without packs (a test fake): a delivery that stays missing
      ModelDeliveryKind.packs => files is PackHost ? (files as PackHost).packDelivery : DocumentsDelivery(present: () => false, importer: files.importModel),
    };
