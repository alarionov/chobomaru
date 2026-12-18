// The sha256 pins of the pack files, checked before first use (docs/design-model-asset-packs.md section 5).
// Pack files are not sealed by the app's code signature, so the bundled build's "trust the pin" does not apply:
// a file is hashed once (natively, over the mapping) and compared with kModelSha256 / kAdapterSha256; the result
// is remembered in `Application Support/model-verified.json` under (pack id, size, pin) (docs/pack-channel-contract.md).
//
// The key is NEVER the inode, the ctime, the mtime or the path: every url(for:) call stages a fresh APFS clone with
// a new inode (spike finding 2), and the path is only valid for one process. Pack ids are immutable (new bytes = a
// new id), so id + size + pin names one verified file; a changed pin (a new app version) hashes again. The current
// file's size and mtime still go to the core with the pin (model_size / model_mtime) so the core does not hash.
import 'dart:convert';
import 'dart:io';

/// The parts of a file's stat the cache may use. Deliberately without inode, ctime or path.
class PackFileStat {
  const PackFileStat({required this.size, required this.mtime});

  /// Bytes, and modification time in whole seconds since the epoch (stat st_mtime, as the core reads it). The
  /// mtime is passed to the core only; it is not part of the cache key.
  final int size, mtime;

  static PackFileStat of(FileStat st) => PackFileStat(size: st.size, mtime: st.modified.millisecondsSinceEpoch ~/ 1000);
}

/// The cache key of a verified pack file: pack id, size and pin only (never inode, ctime, mtime or path).
String packCacheKey(String packId, int size, String pin) => '$packId|$size|$pin';

class PackVerifyCache {
  PackVerifyCache(File file) : _file = (() => file);

  /// The file is looked up when used (the support folder is known only after launch).
  PackVerifyCache.at(File Function() file) : _file = file;
  final File Function() _file;
  File get file => _file();

  Map<String, Object?> _read() {
    try {
      if (file.existsSync()) {
        final j = jsonDecode(file.readAsStringSync());
        if (j is Map<String, Object?>) return j;
      }
    } catch (_) {}
    return {};
  }

  /// True when [packId] at [st]'s size was verified to equal [pin].
  bool trusted(String packId, PackFileStat st, String pin) {
    final e = _read()[packId];
    return e is Map && e['key'] == packCacheKey(packId, st.size, pin) && e['sha256'] == pin;
  }

  /// Remembers a verified file (only a hash equal to the pin is ever written).
  Future<void> remember(String packId, PackFileStat st, String sha256) async {
    final j = _read();
    j[packId] = {'key': packCacheKey(packId, st.size, sha256), 'size': st.size, 'sha256': sha256};
    // a few hundred bytes: written synchronously (atomic rename), so no await can leave it half done
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(j), flush: true);
    tmp.renameSync(file.path);
  }

  /// Drops every entry (Delete AI model, or a mismatch).
  Future<void> forget([String? packId]) async {
    try {
      if (packId == null) {
        if (file.existsSync()) file.deleteSync();
        return;
      }
      final j = _read()..remove(packId);
      if (file.existsSync()) file.writeAsStringSync(jsonEncode(j), flush: true);
    } catch (_) {}
  }
}
