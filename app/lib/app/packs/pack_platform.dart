// The native side of Apple-hosted asset packs (store-packs builds only). This file is the ONLY Dart file that
// names the channels `chobo/packs` and `chobo/packs/events` (test/policy/model_packs_policy_test.dart); the Swift
// twin is ios-ocr-src/ios/Runner/PackChannel.swift (registered only when the built Info.plist has
// BAHasManagedAssetPacks, i.e. a packs build). There is no network code here or there: the system's Background
// Assets daemon downloads.
//
// Spike findings honoured (RESULTS.md, iOS 27.2 simulator):
//  1. `url(for:)` returns a path even when the file does not exist: availability comes from
//     assetPackIsAvailableLocally / localStatus ([status]), and [probe] opens the file itself.
//  2. every `url(for:)` call stages a new clone (new inode): [paths] is resolved once per process (natively, and
//     PackDelivery asks once), and the sha cache never keys on inode or ctime (pack_verify.dart).
//  3. whether the sandboxed app may open()/mmap() the daemon's file on a phone is unproven: [probe] says, and
//     [probeDescriptor] tries `descriptor(for:)` for the record (path kind "descriptor").
import 'dart:async';

import 'package:flutter/services.dart';

/// One pack's local state, as the system reports it without network traffic.
enum PackLocal { available, downloading, absent, failed }

class PackStatus {
  const PackStatus(this.state, {this.done = 0, this.total = 0, this.error});
  final PackLocal state;
  final int done, total;

  /// The system's error text, verbatim (failed only).
  final String? error;

  static PackStatus fromMap(Map<Object?, Object?> m) => PackStatus(
        switch (m['state']) { 'available' => PackLocal.available, 'downloading' => PackLocal.downloading, 'failed' => PackLocal.failed, _ => PackLocal.absent },
        done: (m['done'] as num?)?.toInt() ?? 0,
        total: (m['total'] as num?)?.toInt() ?? 0,
        error: m['error'] as String?,
      );
  @override
  String toString() => 'PackStatus(${state.name} $done/$total${error == null ? '' : ' $error'})';
}

/// A status update of one pack (AssetPackManager.statusUpdates).
enum PackEventKind { began, paused, downloading, finished, failed }

class PackEvent {
  const PackEvent(this.id, this.kind, {this.done = 0, this.total = 0, this.error});
  final String id;
  final PackEventKind kind;
  final int done, total;
  final String? error;

  static PackEvent? fromMap(Object? o) {
    if (o is! Map) return null;
    final kind = PackEventKind.values.where((k) => k.name == o['event']).firstOrNull;
    final id = o['id'];
    if (kind == null || id is! String) return null;
    return PackEvent(id, kind, done: (o['done'] as num?)?.toInt() ?? 0, total: (o['total'] as num?)?.toInt() ?? 0, error: o['error'] as String?);
  }
}

/// The two files' paths for this process. [kind]: `url` (url(for:).path, a plain file path the core opens).
class PackPaths {
  const PackPaths({required this.model, required this.adapter, this.kind = 'url'});
  final String model, adapter;
  final String kind;
}

/// What the native side saw when it opened a pack file: open, mmap(PROT_READ, MAP_SHARED) as llama.cpp does,
/// the GGUF magic, and (when asked) the sha256 over the mapping (CryptoKit).
class FileProbe {
  const FileProbe({required this.pathKind, required this.opened, required this.mapped, this.bytes = 0, this.sha256, this.seconds = 0, this.error});
  final String pathKind; // url | descriptor
  final bool opened, mapped;
  final int bytes;
  final String? sha256;

  /// Seconds the probe took (open, map, and the hash when asked); used as the sha time only when hashed.
  final double seconds;

  /// The native error text, verbatim (errno and strerror, or the Background Assets error).
  final String? error;

  static FileProbe fromMap(Map<Object?, Object?> m) => FileProbe(
        pathKind: '${m['path_kind'] ?? 'url'}',
        opened: m['open'] == true,
        mapped: m['mmap'] == true,
        bytes: (m['bytes'] as num?)?.toInt() ?? 0,
        sha256: m['sha256'] as String?,
        seconds: (m['seconds'] as num?)?.toDouble() ?? 0,
        error: m['error'] as String?,
      );
}

/// The network path the system would use now (NWPathMonitor, read once; no traffic). [type]: wifi | cellular | wired
/// | other | none | unknown. [expensive]: NWPath.isExpensive (cellular, or a personal hotspot).
class PackNetwork {
  const PackNetwork(this.type, {this.expensive = false});
  final String type;
  final bool expensive;

  /// The automatic retry never runs on cellular or an expensive path (the user taps Try again there).
  bool get cellular => type == 'cellular' || expensive;

  static PackNetwork fromMap(Map<Object?, Object?> m) => PackNetwork('${m['type'] ?? 'unknown'}', expensive: m['expensive'] == true);
  @override
  String toString() => expensive && type != 'cellular' ? '$type (expensive)' : type;
}

/// A failure the native side reported; [message] is the system's text, verbatim.
class PackFailure implements Exception {
  const PackFailure(this.message, {this.code = 'failed'});
  final String code, message;
  @override
  String toString() => message;
}

/// The seam PackDelivery uses; tests use test/support/fake_pack_platform.dart.
abstract class PackPlatform {
  /// Local state of each pack (no network: assetPackIsAvailableLocally, localStatus).
  Future<Map<String, PackStatus>> status(List<String> ids);

  /// ensureLocalAvailability for one pack: completes when the pack is local, throws [PackFailure] otherwise.
  /// Progress arrives on [events]. [notify]: post a system notification when it finishes (the opt-in setting).
  Future<void> ensure(String id, {bool notify = false});

  Stream<PackEvent> get events;

  /// url(for:) of both files, resolved once per process natively (only when both packs are local).
  Future<PackPaths> paths();

  /// Opens and maps [path]; hashes it when [hash].
  Future<FileProbe> probe(String path, {required bool hash});

  /// The same through descriptor(for:searchingInAssetPackWithID:) (path kind "descriptor").
  Future<FileProbe> probeDescriptor(String id, String relPath, {required bool hash});

  /// remove(assetPackWithID:).
  Future<void> remove(String id);

  /// Asks iOS for permission to post notifications (only from the opt-in switch); true when granted.
  Future<bool> requestNotifications();

  /// UIApplication.isIdleTimerDisabled: the screen stays on only while a pack downloads with the app in front
  /// (leaving the app can lose the download: Apple forum thread 848686, PipelineNotFound).
  Future<void> keepAwake(bool on);

  /// The current network path (NWPathMonitor, one reading).
  Future<PackNetwork> network();
}

class ChannelPackPlatform implements PackPlatform {
  ChannelPackPlatform({MethodChannel? channel, EventChannel? eventChannel})
      : _ch = channel ?? const MethodChannel('chobo/packs'),
        _ev = eventChannel ?? const EventChannel('chobo/packs/events');
  final MethodChannel _ch;
  final EventChannel _ev;
  Stream<PackEvent>? _events;

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw PackFailure(e.message ?? e.code, code: e.code);
    } on MissingPluginException {
      throw const PackFailure('asset packs are not available in this build', code: 'unavailable');
    }
  }

  @override
  Future<Map<String, PackStatus>> status(List<String> ids) async {
    final r = await _call<Map<Object?, Object?>>('status', {'ids': ids}) ?? const {};
    return {for (final id in ids) id: r[id] is Map ? PackStatus.fromMap(r[id] as Map<Object?, Object?>) : const PackStatus(PackLocal.absent)};
  }

  @override
  Future<void> ensure(String id, {bool notify = false}) => _call<Object?>('ensure', {'id': id, 'notify': notify});

  @override
  Stream<PackEvent> get events => _events ??= _ev.receiveBroadcastStream().map(PackEvent.fromMap).where((e) => e != null).cast<PackEvent>();

  @override
  Future<PackPaths> paths() async {
    final r = await _call<Map<Object?, Object?>>('paths') ?? const {};
    return PackPaths(model: '${r['model']}', adapter: '${r['adapter']}', kind: '${r['kind'] ?? 'url'}');
  }

  @override
  Future<FileProbe> probe(String path, {required bool hash}) async =>
      FileProbe.fromMap(await _call<Map<Object?, Object?>>('probe', {'path': path, 'hash': hash}) ?? const {});

  @override
  Future<FileProbe> probeDescriptor(String id, String relPath, {required bool hash}) async =>
      FileProbe.fromMap(await _call<Map<Object?, Object?>>('probeDescriptor', {'id': id, 'path': relPath, 'hash': hash}) ?? const {});

  @override
  Future<void> remove(String id) => _call<Object?>('remove', {'id': id});

  @override
  Future<bool> requestNotifications() async => await _call<bool>('requestNotifications') ?? false;

  @override
  Future<void> keepAwake(bool on) => _call<Object?>('keepAwake', {'on': on});

  @override
  Future<PackNetwork> network() async => PackNetwork.fromMap(await _call<Map<Object?, Object?>>('network') ?? const {});
}
