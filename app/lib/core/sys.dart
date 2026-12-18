import 'dart:io';

import 'package:flutter/services.dart';

/// Channel `chobo/sys` (docs/platform-contract.md): process memory from the platform, and the
/// OS memory warning (iOS didReceiveMemoryWarning) forwarded to Dart as `memoryWarning`.
class Sys {
  static const _ch = MethodChannel('chobo/sys');

  /// {phys_footprint, available, limit_hint} in bytes from the platform; on Android (no
  /// implementation) the same keys are filled from /proc where possible.
  static Future<Map<String, Object?>> memory() async {
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('memory');
      if (r != null) return r.map((k, v) => MapEntry('$k', v));
    } on MissingPluginException {
      // fall through
    } on PlatformException {
      // fall through
    }
    return _procMemory();
  }

  static Map<String, Object?> _procMemory() {
    int? kb(List<String> lines, String key) {
      final l = lines.where((l) => l.startsWith(key)).firstOrNull;
      return l == null ? null : int.tryParse(l.split(RegExp(r'\s+'))[1]);
    }

    try {
      final st = File('/proc/self/status').readAsLinesSync();
      final mi = File('/proc/meminfo').readAsLinesSync();
      final rss = kb(st, 'VmRSS:'), anon = kb(st, 'RssAnon:'), hwm = kb(st, 'VmHWM:'), avail = kb(mi, 'MemAvailable:');
      return {
        'phys_footprint': anon == null ? null : anon * 1024, // closest Android analogue: anonymous resident memory
        'available': avail == null ? null : avail * 1024,
        'limit_hint': null,
        'rss': rss == null ? null : rss * 1024,
        'rss_hwm': hwm == null ? null : hwm * 1024,
        'source': 'proc',
      };
    } catch (_) {
      return {'phys_footprint': null, 'available': null, 'limit_hint': null, 'source': 'none'};
    }
  }

  /// `prepareFiles {names}`: (re)creates `<Documents>/<name>` for each of [names] (with the native default
  /// list models/dataset/book/photos always included; [names] null: the default list only) and marks each excluded
  /// from iCloud/computer backups (iOS ChoboFiles.prepare, also run at launch). Called through
  /// PrivateDirs (lib/app/private_dirs.dart) whenever the app created or recreated one of them (a wipe, the
  /// first scan folder, the book's first open), so a recreated folder never waits for the next launch to get
  /// the flag. An AppDelegate without the `names` argument ignores it and marks its default list. No-op where
  /// not implemented.
  static Future<void> prepareFiles({List<String>? names}) async {
    try {
      await _ch.invokeMethod<Object?>('prepareFiles', names == null ? null : {'names': names});
    } catch (_) {
      // no implementation (Android: app-specific storage, no backup flag here), no binding (pure Dart
      // tests), or a native failure (logged natively): never blocks the caller
    }
  }

  /// `backupExcluded {names}` -> {models: bool, dataset: bool, book: bool, ...[names]} (iOS: URLResourceValues
  /// isExcludedFromBackup of each folder; false when missing); empty where not implemented. Checks only.
  static Future<Map<String, Object?>> backupExcluded({List<String>? names}) async {
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('backupExcluded', names == null ? null : {'names': names});
      if (r != null) return r.map((k, v) => MapEntry('$k', v));
    } on MissingPluginException {
      // no implementation
    } on PlatformException {
      // no answer
    }
    return {};
  }

  /// `keepAwake {on}`: iOS sets UIApplication.isIdleTimerDisabled while receipts process. No-op where
  /// the platform has no implementation (Android).
  static Future<void> keepAwake(bool on) async {
    try {
      await _ch.invokeMethod<Object?>('keepAwake', {'on': on});
    } on MissingPluginException {
      // no implementation
    } on PlatformException {
      // ignored: only a convenience
    }
  }

  /// `deviceState` -> {thermal_state: nominal|fair|serious|critical|null, low_power: bool|null}
  /// (iOS: ProcessInfo thermalState / isLowPowerModeEnabled); nulls where not implemented.
  static Future<Map<String, Object?>> deviceState() async {
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('deviceState');
      if (r != null) return r.map((k, v) => MapEntry('$k', v));
    } on MissingPluginException {
      // fall through
    } on PlatformException {
      // fall through
    }
    return {'thermal_state': null, 'low_power': null};
  }

  /// `freeSpace` -> {important, available, total} in bytes for the volume of Documents (iOS URL resource
  /// volumeAvailableCapacityForImportantUsage / volumeAvailableCapacity / volumeTotalCapacity). Returns
  /// `important` (what a fetch may count on), or null where the platform has no implementation.
  static Future<int?> freeSpace() async {
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('freeSpace');
      final v = r?['important'] ?? r?['available'];
      if (v is int && v >= 0) return v;
    } on MissingPluginException {
      // no implementation (Android, host)
    } on PlatformException {
      // unknown
    }
    return null;
  }

  static void onMemoryWarning(Future<void> Function() handler) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'memoryWarning') await handler();
      return null;
    });
  }

  static String fmt(Map<String, Object?> m) {
    String mb(Object? v) => v is int ? '${(v / 1048576).round()} MB' : '-';
    return 'footprint ${mb(m['phys_footprint'])}, available ${mb(m['available'])}'
        '${m['limit_hint'] != null ? ', limit ${mb(m['limit_hint'])}' : ''}${m['rss'] != null ? ', rss ${mb(m['rss'])}' : ''}';
  }
}
