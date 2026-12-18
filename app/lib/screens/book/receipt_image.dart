// Finds the receipt photo of a book row. The row's `file_sha256` (rows op) names the image; data-set
// folders are `<root>/dataset/<UTC ts>Z-<first 8 hex of the image sha256>/`, so only the folders with that
// suffix are looked at, and the one whose final.json has the row's event id wins (the same photo can
// have several folders; any of them holds the same photo). Fallback for rows without file_sha256, or
// photos whose GPS block was removed (the folder's hash is then the stripped copy's): every folder's
// final.json is matched on `event_id` (top level, or store_result.event_id). The photo is `original.*`.
// Null when there is none (manual rows, no data set, deleted folder).
import 'dart:convert';
import 'dart:io';

Future<File?> findReceiptImage(Directory? root, String eventId, {String? fileSha256}) async {
  if (root == null || (eventId.isEmpty && fileSha256 == null)) return null;
  final ds = Directory('${root.path}/dataset');
  if (!await ds.exists()) return null;
  final dirs = <Directory>[
    await for (final d in ds.list(followLinks: false))
      if (d is Directory) d
  ]..sort((a, b) => b.path.compareTo(a.path)); // newest first
  if (fileSha256 != null && fileSha256.length >= 8) {
    final sfx = '-${fileSha256.substring(0, 8).toLowerCase()}';
    final same = [for (final d in dirs) if (_name(d).endsWith(sfx)) d];
    for (final d in same) {
      if (eventId.isNotEmpty && await _eventOf(d) == eventId) return _original(d);
    }
    for (final d in same) {
      final f = await _original(d);
      if (f != null) return f;
    }
  }
  if (eventId.isEmpty) return null;
  for (final d in dirs) {
    if (await _eventOf(d) == eventId) return _original(d);
  }
  return null;
}

String _name(Directory d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last;

Future<String?> _eventOf(Directory d) async {
  final f = File('${d.path}/final.json');
  try {
    if (!await f.exists()) return null;
    final j = jsonDecode(await f.readAsString());
    if (j is! Map) return null;
    final sr = j['store_result'];
    final id = j['event_id'] ?? (sr is Map ? sr['event_id'] : null);
    return id is String ? id : null;
  } catch (_) {
    return null;
  }
}

Future<File?> _original(Directory d) async {
  await for (final x in d.list(followLinks: false)) {
    if (x is File && x.uri.pathSegments.last.startsWith('original.')) return x;
  }
  return null;
}
