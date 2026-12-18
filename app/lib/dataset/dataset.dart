// Data-set capture for the test app ONLY (owner order 2026-12-11): every processed receipt is kept
// as a folder so it can be copied to the PC by cable. Remove this file and the calls guarded by
// [kSaveDataset] in the next version. Build without it: --dart-define=CHOBO_DATASET=false
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';

import '../app/build_flags.dart';
import '../app/private_dirs.dart';
import '../screens/scan/exif_gps.dart' show ExifGpsResult, UnsupportedPhotoFormat, gpsFreeImage;

/// Developer data-set capture (scan folders with request/result/model answer). Compiled out of the store
/// build: there, photos are kept only through "Keep receipt photos" (photos/ in the book's artifact store).
const bool kSaveDataset = bool.fromEnvironment('CHOBO_DATASET', defaultValue: true) && !kStoreBuild;

const _json = JsonEncoder.withIndent(' ');

class DatasetFolder {
  DatasetFolder._(this.dir, [this.gps]);
  final Directory dir;

  /// What [create] removed from the photo (GPS EXIF / XMP); null for [DatasetFolder.at].
  final ExifGpsResult? gps;

  /// An existing folder (e.g. [Processed.datasetDir]) to add files to, such as final.json.
  factory DatasetFolder.at(Directory dir) => DatasetFolder._(dir);

  /// `<root>/dataset/<UTC timestamp>-<first 8 hex of the image sha256>/` with the original bytes, GPS
  /// removed ([gpsFreeImage]: the only way a photo is written here; a format it cannot clean throws
  /// [UnsupportedPhotoFormat] and no folder is made).
  static Future<DatasetFolder> create(Directory root, String imagePath, List<int> original, DateTime nowUtc) async {
    final clean = gpsFreeImage(Uint8List.fromList(original));
    final bytes = clean.bytes;
    final sha = sha256.convert(bytes).toString();
    final dot = imagePath.lastIndexOf('.');
    final ext = dot >= 0 && imagePath.length - dot <= 5 ? imagePath.substring(dot).toLowerCase() : '.img';
    // The same photo queued twice within a second would share a folder: take the next free second.
    // dataset/ itself only through PrivateDirs: made and flagged excluded from backups when missing
    final ds = await PrivateDirs(root).ensure('dataset');
    late Directory d;
    for (var t = nowUtc;; t = t.add(const Duration(seconds: 1))) {
      final ts = t.toIso8601String().replaceAll(RegExp(r'[-:]'), '').split('.').first;
      d = Directory('${ds.path}/${ts}Z-${sha.substring(0, 8)}');
      if (!d.existsSync()) break;
    }
    await d.create(recursive: true);
    await File('${d.path}/original$ext').writeAsBytes(bytes, flush: true);
    return DatasetFolder._(d, clean.result);
  }

  /// Replaces the folder's photo (`original.*`) with [image]: the straightened receipt the OCR read (its lines'
  /// boxes are in that image; lib/app/receipt_photos.dart straightenedPathOf). GPS removed ([gpsFreeImage]; a
  /// format it cannot clean throws [UnsupportedPhotoFormat] and the old photo stays). Written next to it first,
  /// then renamed over `original<ext>`; an old `original.<other ext>` goes. Returns the new photo.
  Future<File> replaceOriginal(List<int> image, String ext) async {
    final bytes = gpsFreeImage(Uint8List.fromList(image)).bytes;
    final photo = File('${dir.path}/original$ext');
    final staged = File('${dir.path}/straightened.tmp'); // not `original.*`: never taken for the photo
    try {
      await staged.writeAsBytes(bytes, flush: true);
      // by name (listed paths may spell the folder differently from photo.path)
      final old = dir.listSync().whereType<File>().where((f) {
        final n = f.uri.pathSegments.last;
        return n.startsWith('original.') && n != 'original$ext';
      }).toList();
      await staged.rename(photo.path);
      for (final f in old) {
        f.deleteSync();
      }
      return photo;
    } catch (_) {
      try {
        if (staged.existsSync()) staged.deleteSync();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> writeJson(String name, Object? doc) => writeText(name, _json.convert(doc));

  /// Atomic: a temp file next to it (flushed), then rename. An app kill or a full disk mid-write leaves the
  /// old file (or none), never a cut one that the next launch cannot read; a failed temp file is removed.
  Future<void> writeText(String name, String text) async {
    final tmp = File('${dir.path}/$name.tmp');
    try {
      await tmp.writeAsString(text, flush: true);
      await tmp.rename('${dir.path}/$name');
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      rethrow;
    }
  }

  /// final.json, then its save state in meta.json ([recordSave]).
  Future<void> writeFinal(Map<String, Object?> doc) async {
    await writeJson('final.json', doc);
    await recordSave(doc);
  }

  /// meta.json `saved` and `event_id` from the final.json [doc] (null: final.json was removed, e.g. an
  /// approval undone). The eval's private set reads `event_id` (chobo_eval/private_set.py). Every other
  /// meta field is kept; nothing without a meta.json.
  Future<void> recordSave(Map<String, Object?>? doc) async {
    final f = File('${dir.path}/meta.json');
    if (!f.existsSync()) return;
    // synchronous: a small file, and the save's caller sees meta in step as soon as final.json is written
    final meta = jsonDecode(f.readAsStringSync());
    if (meta is! Map) return;
    final tmp = File('${f.path}.tmp'); // atomic, as writeText
    tmp.writeAsStringSync(_json.convert({...meta, ...finalMetaFields(doc)}), flush: true);
    tmp.renameSync(f.path);
  }
}

/// `{saved, event_id}` of a final.json [doc]: the receipt's book event id when the store took the event
/// (added, or held as a possible duplicate; one id per receipt, also when the core split it into rows), else
/// null; `saved` only when its row counts (added, or a held one the user kept).
Map<String, Object?> finalSaveFields(Map<String, Object?>? doc) {
  final sr = (doc?['store_result'] as Map?) ?? const {};
  final id = doc?['event_id'] ?? sr['event_id'];
  final outcome = sr['outcome'];
  final stored = doc != null && doc['discarded'] != true && id is String && !sr.containsKey('error') &&
      (outcome == 'added' || outcome == 'flagged_possible_duplicate');
  final saved = stored && (outcome == 'added' || (sr['decision'] == 'keep' && !sr.containsKey('decide_error')));
  return {'saved': saved, 'event_id': stored ? id : null};
}

/// meta.json's fields from a final.json [doc]: [finalSaveFields] plus `item_removals`, the items the user
/// removed on the review screen (`[{index, name, amount, reasons, via: item | marked}]`, index = position
/// in the model's answer; null when none), so the private regression set can tell the model's output from
/// the user's correction.
Map<String, Object?> finalMetaFields(Map<String, Object?>? doc) =>
    {...finalSaveFields(doc), 'item_removals': doc?['item_removals']};

/// Zips every folder under `<root>/dataset/` into `<root>/dataset-export-<UTC>.zip`.
Future<File> exportDataset(Directory root, DateTime nowUtc) async {
  final src = Directory('${root.path}/dataset');
  final ts = nowUtc.toIso8601String().replaceAll(RegExp(r'[-:]'), '').split('.').first;
  final out = File('${root.path}/dataset-export-${ts}Z.zip');
  final enc = ZipFileEncoder()..create(out.path);
  if (await src.exists()) {
    await enc.addDirectory(src, includeDirName: true);
  }
  await enc.close();
  return out;
}

/// `<root>/dataset/stats.json`, rebuilt from every folder's meta.json (so it is always consistent).
Future<File> writeStats(Directory root, Map<String, Object?> app, DateTime nowUtc) async {
  final src = await PrivateDirs(root).ensure('dataset'); // made and marked when missing
  final receipts = <Map<String, Object?>>[];
  final byDecision = <String, int>{'accept': 0, 'ask': 0, 'error': 0, 'cancelled': 0};
  final dirs = src.listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path));
  for (final d in dirs) {
    final f = File('${d.path}/meta.json');
    if (!f.existsSync()) continue;
    try {
      final m = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      final status = '${m['status']}';
      byDecision[status] = (byDecision[status] ?? 0) + 1;
      receipts.add({
        'folder': d.uri.pathSegments.where((s) => s.isNotEmpty).last,
        'status': status,
        'timings_ms': m['timings_ms'],
        'memory': m['memory'],
        'ocr_engine': (m['ocr'] as Map?)?['engine'],
      });
    } catch (_) {
      continue;
    }
  }
  final out = File('${src.path}/stats.json');
  final tmp = File('${out.path}.tmp'); // atomic: temp + rename; a failed temp file is removed
  final doc = _json.convert({
    'count': receipts.length,
    'by_decision': byDecision,
    'receipts': receipts,
    ...app,
    'updated_utc': nowUtc.toIso8601String(),
  });
  try {
    await tmp.writeAsString(doc, flush: true);
    await tmp.rename(out.path);
  } catch (_) {
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {}
    rethrow;
  }
  return out;
}
