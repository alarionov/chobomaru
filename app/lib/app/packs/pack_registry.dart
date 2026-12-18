// Every pack id of ours this app has ever asked the system for (M8, pack replacement and cleanup). Apple: the system
// "won't automatically remove your asset packs while your app is installed", and pack ids never change (new bytes =
// a new id), so a new app version that pins a new id must remove the old one itself. The list lives in
// `Application Support/packs-requested.json` as {"<id>": {"bytes": <pinned bytes>}}; an id is added when `ensure`
// is called for it (the user's Download tap, or the resume of a download the user started), and dropped only once
// the system has removed it. PackDelivery removes the ids that are not pinned any more only after the NEW model is
// verified and loaded (docs/pack-channel-contract.md "Replacement").
import 'dart:convert';
import 'dart:io';

class PackRegistry {
  PackRegistry(File file) : _file = (() => file);

  /// The file is looked up when used (the support folder is known only after launch).
  PackRegistry.at(File Function() file) : _file = file;

  /// No file (tests and pure-Dart callers that do not care): kept in memory only.
  PackRegistry.memory() : _file = null;

  final File Function()? _file;
  Map<String, Object?> _mem = {};

  Map<String, Object?> _read() {
    final f = _file?.call();
    if (f == null) return Map.of(_mem);
    try {
      if (f.existsSync()) {
        final j = jsonDecode(f.readAsStringSync());
        if (j is Map<String, Object?>) return j;
      }
    } catch (_) {}
    return {};
  }

  void _write(Map<String, Object?> j) {
    final f = _file?.call();
    if (f == null) {
      _mem = j;
      return;
    }
    // a few hundred bytes: written synchronously with an atomic rename (no await can leave it half done)
    f.parent.createSync(recursive: true);
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(j), flush: true);
    tmp.renameSync(f.path);
  }

  /// Every id ever requested and not yet removed.
  Set<String> get ids => _read().keys.toSet();

  /// The pinned bytes recorded for [id] (0 when unknown).
  int bytesOf(String id) {
    final e = _read()[id];
    return e is Map && e['bytes'] is num ? (e['bytes'] as num).toInt() : 0;
  }

  /// Records [id] before `ensure` is called for it (no-op when it is there already; a completed id stays completed).
  void add(String id, int bytes) {
    final j = _read();
    if (j[id] is Map && (j[id] as Map)['bytes'] == bytes) return;
    j[id] = {'bytes': bytes};
    _write(j);
  }

  /// The system has [id] locally (its `ensure` returned, or `status` says available).
  void complete(String id) {
    final j = _read();
    final e = j[id];
    if (e is! Map || e['done'] == true) return;
    j[id] = {...e, 'done': true};
    _write(j);
  }

  /// Requested by the user and never completed: a download an earlier process started (M8 RC: the daemon may have
  /// finished it in the background while `localStatus` of the new process says absent).
  bool pending(String id) {
    final e = _read()[id];
    return e is Map && e['done'] != true;
  }

  /// Drops [id] once the system no longer has it.
  void drop(String id) {
    final j = _read();
    if (j.remove(id) == null) return;
    _write(j);
  }
}
