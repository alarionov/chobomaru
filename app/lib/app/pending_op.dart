// A destructive multi-step action that must not stop half way when the app is killed (owner rule: a large
// deletion is never left half done). Before the first step the action is written to
// `<root>/pending-op.json` (atomic); after the last step the file is removed. The next launch finds a
// left-over file and runs the action again; every step is idempotent (deleting what is already gone is a
// no-op), so a second run finishes what the first started.
//
// Used by "Delete all receipts and data" (AppModel.wipe) and "Delete all photos, keep the book"
// (AppModel.removeAllPhotos).
import 'dart:convert';
import 'dart:io';

class PendingOp {
  PendingOp(this.root);
  final Directory root;

  File get file => File('${root.path}/pending-op.json');

  /// Records [op] (`{'op': name, ...arguments}`) before its first step.
  Future<void> begin(Map<String, Object?> op) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(op), flush: true);
    await tmp.rename(file.path);
  }

  /// The action a killed run left behind, or null (none, or unreadable: then it is dropped).
  Map<String, Object?>? read() {
    try {
      if (!file.existsSync()) return null;
      final j = jsonDecode(file.readAsStringSync());
      if (j is Map && j['op'] is String) return j.cast<String, Object?>();
    } catch (_) {}
    try {
      file.deleteSync();
    } catch (_) {}
    return null;
  }

  /// The action finished.
  Future<void> end() async {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }
}
