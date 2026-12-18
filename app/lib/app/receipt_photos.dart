// Receipt photos (owner ruling 2026-12-12): the photo of a scan is kept by default (Settings "Keep receipt
// photos", AppSettings.keepPhotos, default on). Removing a photo removes ONLY the image file
// (`original.*`); the scan's artifact stays whole: OCR lines with their boxes (ocr-*.json), the model's
// answer (result.json, request.json, model_raw.txt), meta.json and final.json. Without the image the receipt
// is shown as a drawing of the read text (lib/ui/receipt_view.dart).
//
// The switch only decides whether a NEW scan's photo is kept after processing; it never deletes photos
// already kept. Deleting kept photos is always its own explicit action with a confirm (one photo on the
// review screen, or "Delete all photos, keep the book" in Settings): owner rule, a large or hard-to-recover
// deletion is never a side effect.
//
// The book's photo home (schema v6, 2026-12-12): every saved receipt has an artifact in the book (core
// docs/store-and-periods.md "Artifacts and items") with its OCR lines, boxes, image size and `file_sha256`.
// The core stores no image bytes and names no place for them, so the app keeps the photo of a SAVED receipt
// at `<root>/photos/<file_sha256>.<ext>` (GPS EXIF blanked, as in the data set), keyed by the artifact's
// `file_sha256`: the artifact finds its photo with no data-set folder. photos/ is a PrivateDirs folder
// (backup-exclusion mark; the guard test covers it). Kept only with "Keep receipt photos" on, independent of
// the developer data set; "Delete all photos" and "Delete all receipts and data" (book) remove them.
//
// The developer data set keeps its own copy in `<root>/dataset/<UTC>-<sha8>/original.*` (unchanged); the
// folder itself is listed through PrivateDirs and the backup-exclusion mark is re-applied after a bulk
// delete. Only files inside a scan folder or photos/ are removed here.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../screens/scan/exif_gps.dart' show UnsupportedPhotoFormat, gpsFreeImage;
import '../store/book_store.dart' show OrphanPhoto;
import 'pending_op.dart';
import 'private_dirs.dart';

/// The private folder of the book's receipt photos.
const kPhotosDir = 'photos';

final _sha = RegExp(r'^[0-9a-f]{64}$');

/// The kept photo of the book receipt whose artifact has [sha] (`file_sha256`), or null.
File? bookPhotoOf(Directory? root, String? sha) {
  if (root == null || sha == null || !_sha.hasMatch(sha)) return null;
  final d = PrivateDirs(root).dir(kPhotosDir);
  if (!d.existsSync()) return null;
  // never a `.tmp` (a copy cut off by a full disk or an app kill): it is not the photo
  return d.listSync().whereType<File>().where((f) => f.uri.pathSegments.last.startsWith('$sha.') && !f.path.endsWith('.tmp')).firstOrNull;
}

/// The straightened image an OCR result carries, or null (docs/platform-contract.md 2a). iOS ppocr turns a
/// receipt photographed more than 5 deg off level back, crops it to its text and reads that image; the lines'
/// boxes are then in it, so it becomes the receipt's photo (AppModel adopts it through [gpsFreeImage]).
String? straightenedPathOf(Map<String, Object?>? ocr) {
  final s = ocr?['straightened'];
  final p = s is Map ? s['path'] : null;
  return p is String && p.isNotEmpty ? p : null;
}

/// The image of a receipt still being reviewed: the picked file while it exists, else the data-set copy.
String? photoSource(String imagePath, String? datasetDir) => File(imagePath).existsSync() ? imagePath : photoOf(datasetDir)?.path;

/// Copies [sourcePath] to `photos/<sha>.<ext>` with GPS removed ([gpsFreeImage]; a format it cannot clean
/// throws [UnsupportedPhotoFormat] and nothing is written); photos/ is made and marked through PrivateDirs
/// when missing. An existing photo of the same artifact is kept. Returns the photo.
Future<File> keepBookPhoto(Directory root, {required String sha, required String sourcePath}) async {
  if (!_sha.hasMatch(sha)) throw ArgumentError.value(sha, 'sha', 'a sha256 hex');
  final have = bookPhotoOf(root, sha);
  if (have != null) return have;
  final dir = await PrivateDirs(root).ensure(kPhotosDir);
  final dot = sourcePath.lastIndexOf('.');
  final ext = dot >= 0 && sourcePath.length - dot <= 5 && !sourcePath.substring(dot).contains('/') ? sourcePath.substring(dot).toLowerCase() : '.img';
  // JPEG: in place, the copy keeps the original bytes except the GPS block; PNG: GPS chunks dropped
  final bytes = gpsFreeImage(Uint8List.fromList(await File(sourcePath).readAsBytes())).bytes;
  final tmp = File('${dir.path}/$sha$ext.tmp');
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    return await tmp.rename('${dir.path}/$sha$ext');
  } catch (_) {
    // a full disk (or any failure): no partial file stays behind
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {}
    rethrow;
  }
}

/// The file name image_picker gives its own temporary copies, from the library picker and the camera alike
/// (image_picker_ios ImagePickerPhotoAssetUtil.temporaryFilePath: `image_picker_<GUID><suffix>` in
/// NSTemporaryDirectory). These copies keep the photo's metadata, GPS included.
const kPickerTempPrefix = 'image_picker_';

/// The working copies of photos waiting for review when no data-set folder holds one (the store build).
const kScanCopiesDir = 'chobo-scans';

String _real(String path) {
  try {
    return File(path).resolveSymbolicLinksSync(); // iOS: /var is a link to /private/var
  } catch (_) {
    return File(path).absolute.path;
  }
}

String _realDir(Directory d) {
  try {
    return d.resolveSymbolicLinksSync();
  } catch (_) {
    return d.absolute.path;
  }
}

/// True only for an image_picker temporary file directly inside one of [tempDirs] (the system temp folder
/// and path_provider's temporary folder): the only files the app ever deletes on the picker's behalf.
bool isPickerTemp(String path, List<Directory> tempDirs) {
  final f = File(path);
  final name = f.uri.pathSegments.last;
  if (!name.startsWith(kPickerTempPrefix) || path.contains('/../') || !f.existsSync()) return false;
  final parent = _real(f.parent.path);
  return tempDirs.any((d) => d.existsSync() && _realDir(d) == parent);
}

/// A GPS-free working copy of [sourcePath] at `<tempDir>/chobo-scans/scan-<micros>.<ext>` ([gpsFreeImage];
/// a format it cannot clean throws [UnsupportedPhotoFormat] and nothing is written).
Future<File> keepScanCopy(Directory tempDir, String sourcePath) async {
  final dot = sourcePath.lastIndexOf('.');
  final ext = dot >= 0 && sourcePath.length - dot <= 5 && !sourcePath.substring(dot).contains('/') ? sourcePath.substring(dot).toLowerCase() : '.img';
  final bytes = gpsFreeImage(Uint8List.fromList(await File(sourcePath).readAsBytes())).bytes;
  final dir = await Directory('${tempDir.path}/$kScanCopiesDir').create(recursive: true);
  var n = DateTime.now().microsecondsSinceEpoch;
  while (File('${dir.path}/scan-$n$ext').existsSync()) {
    n++;
  }
  final out = File('${dir.path}/scan-$n$ext');
  try {
    await out.writeAsBytes(bytes, flush: true);
  } catch (_) {
    try {
      if (out.existsSync()) out.deleteSync();
    } catch (_) {}
    rethrow;
  }
  return out;
}

/// True for a working copy made by [keepScanCopy] under [tempDir].
bool isScanCopy(String path, Directory tempDir) {
  final f = File(path);
  return f.uri.pathSegments.last.startsWith('scan-') && _real(f.parent.path) == _realDir(Directory('${tempDir.path}/$kScanCopiesDir'));
}

/// Deletes the working copies under [tempDir] except the paths in [keep] (receipts that still need theirs);
/// returns how many were deleted.
Future<int> removeScanCopies(Directory tempDir, {Set<String> keep = const {}}) async {
  final d = Directory('${tempDir.path}/$kScanCopiesDir');
  if (!d.existsSync()) return 0;
  final keepReal = {for (final k in keep) _real(k)};
  var n = 0;
  for (final f in d.listSync().whereType<File>()) {
    if (keepReal.contains(_real(f.path))) continue;
    try {
      await f.delete();
      n++;
    } catch (_) {}
  }
  return n;
}

/// The stored error text of a receipt whose photo is gone before it could be read (the OS cleared the temp
/// folder while it waited): it cannot be read again; the Scan list shows it in plain words.
const kPhotoGoneError = 'photo_gone: the photo is no longer on this phone';

/// Removes the book photo of [sha]; returns the bytes removed (0: none).
Future<int> removeBookPhoto(Directory root, String? sha) async {
  final f = bookPhotoOf(root, sha);
  if (f == null) return 0;
  final n = f.lengthSync();
  await f.delete();
  return n;
}

/// The files in photos/ (none when it is missing).
List<File> _bookPhotos(Directory root) {
  final d = PrivateDirs(root).dir(kPhotosDir);
  return d.existsSync() ? d.listSync().whereType<File>().toList() : const [];
}

/// Photos kept on the phone: how many and their bytes.
class PhotoUsage {
  const PhotoUsage(this.count, this.bytes);
  final int count;
  final int bytes;
}

/// "12.3 MB" / "456 KB" / "0 B".
String photoSizeText(int bytes) {
  if (bytes >= 1000 * 1000) return '${(bytes / 1e6).toStringAsFixed(1)} MB';
  if (bytes >= 1000) return '${(bytes / 1e3).toStringAsFixed(0)} KB';
  return '$bytes B';
}

bool _isPhoto(File f) => f.uri.pathSegments.last.startsWith('original.');

/// The kept photo of a scan folder (`original.*`), or null.
File? photoOf(String? scanDir) {
  if (scanDir == null) return null;
  final d = Directory(scanDir);
  if (!d.existsSync()) return null;
  return d.listSync().whereType<File>().where(_isPhoto).firstOrNull;
}

/// The scan folders (through PrivateDirs: never creates dataset/).
List<Directory> _scanFolders(Directory root) {
  final dirs = PrivateDirs(root);
  if (!dirs.dir('dataset').existsSync()) return const [];
  return dirs.list('dataset');
}

/// The photos kept under [root]: every scan folder's and the book's (photos/).
PhotoUsage photoUsageOf(Directory root) {
  var n = 0, b = 0;
  for (final d in _scanFolders(root)) {
    for (final f in d.listSync().whereType<File>().where(_isPhoto)) {
      n++;
      b += f.lengthSync();
    }
  }
  for (final f in _bookPhotos(root)) {
    n++;
    b += f.lengthSync();
  }
  return PhotoUsage(n, b);
}

/// Removes the photo of one scan folder and keeps everything else. meta.json first records the photo's
/// sha256 (`image_sha256`, the book's same-receipt key) and `photo_removed_utc`, so the artifact still
/// names its image. Returns the bytes removed (0: there was no photo).
Future<int> removePhoto(String scanDir, {DateTime? nowUtc}) async {
  final d = Directory(scanDir);
  if (!d.existsSync()) return 0;
  var bytes = 0;
  for (final f in d.listSync().whereType<File>().where(_isPhoto).toList()) {
    final data = f.readAsBytesSync();
    final meta = File('${d.path}/meta.json');
    if (meta.existsSync()) {
      try {
        final m = jsonDecode(meta.readAsStringSync());
        if (m is Map) {
          // atomic (temp + rename): a kill here leaves the old meta.json, never a cut one
          final tmp = File('${meta.path}.tmp');
          tmp.writeAsStringSync(
              const JsonEncoder.withIndent(' ').convert({
                ...m,
                'image_sha256': m['image_sha256'] ?? sha256.convert(data).toString(),
                'image_bytes': data.length,
                'photo_removed_utc': (nowUtc ?? DateTime.now().toUtc()).toIso8601String(),
              }),
              flush: true);
          tmp.renameSync(meta.path);
        }
      } catch (_) {
        // an unreadable meta.json stays as it is; the photo still goes
      }
    }
    bytes += data.length;
    await f.delete();
  }
  return bytes;
}

/// The image sha256 meta.json recorded when the photo was removed ([removePhoto]), else null.
String? recordedImageSha(String? scanDir) {
  if (scanDir == null) return null;
  final f = File('$scanDir/meta.json');
  if (!f.existsSync()) return null;
  try {
    final m = jsonDecode(f.readAsStringSync());
    return m is Map && m['image_sha256'] is String ? m['image_sha256'] as String : null;
  } catch (_) {
    return null;
  }
}

/// "Delete all photos, keep the book": every scan folder's photo except the folders in [skip] (receipts
/// still being processed need theirs), and every book photo in photos/ (the folder stays). Scans, results,
/// the book and its artifacts (lines, boxes) stay. The private folders' backup mark is re-applied afterwards
/// (PrivateDirs.mark). Returns what was removed.
Future<PhotoUsage> removeAllPhotosIn(Directory root, {Set<String> skip = const {}, DateTime? nowUtc}) async {
  var n = 0, b = 0;
  final skipAbs = {for (final s in skip) Directory(s).absolute.path};
  for (final d in _scanFolders(root)) {
    if (skipAbs.contains(d.absolute.path)) continue;
    final removed = await removePhoto(d.path, nowUtc: nowUtc);
    if (removed > 0) {
      n++;
      b += removed;
    }
  }
  for (final f in _bookPhotos(root)) {
    n++;
    b += f.lengthSync();
    await f.delete();
  }
  await PrivateDirs.mark();
  return PhotoUsage(n, b);
}

/// The photo side of the app (AppModel implements it; Settings and the review screen check `is`).
abstract class PhotoServices {
  /// Settings "Keep receipt photos" (default on). Off: a new scan's photo is removed once it is processed.
  bool get keepPhotos;
  Future<void> setKeepPhotos(bool v);

  /// The photos kept now.
  Future<PhotoUsage> photoUsage();

  /// Removes every kept photo (scans and book stay); returns what was removed.
  Future<PhotoUsage> removeAllPhotos();

  /// Removes one scan's photo (the scan stays); true when there was one.
  Future<bool> removePhotoOf(String scanDir);
}

/// The book-photo side of a receipt save (AppModel implements it; the review screen checks `is`).
abstract class BookPhotoServices {
  /// Settings "Keep receipt photos" (default on), read at save time.
  bool get keepPhotos;

  /// After the book took a receipt (added, or held as a possible duplicate): its photo goes to
  /// `photos/<sha>` ([sha]) when "Keep receipt photos" is on and the image is still there. The copy runs in
  /// the background (a save never waits for it); the future completes with the photo, or null.
  /// [artifactId]: the receipt's artifact (its event id); when the copy fails the core is told the photo is not
  /// on this phone (`artifact_photo present: false`).
  Future<File?> keepSavedPhoto({required String imagePath, String? datasetDir, required String? sha, String? artifactId});
}

/// The orphan-photos sweep (core pass15 `orphan_photos`): deletes `photos/<sha>.*` of every photo no live or held
/// row references, once its rows changed before [before] ([OrphanPhoto.since]; an unreadable time keeps the file).
///
/// The window is the app's Undo: the app offers Undo only from the snackbar right after an action, in the session
/// that made it (no Undo survives a relaunch; a snackbar with an action can stay up as long as the user wants
/// under accessible navigation, so no time value is safe). The core's own undo journal has no time or depth
/// limit. So [before] is the start of this app session: a photo whose rows were deleted in this session waits for
/// the next launch; anything older goes. If the app ever offers Undo across launches, this window must follow.
///
/// The deletion is recorded first (PendingOp `orphan_photos`); a sweep cut off by a kill is finished by the next
/// one, which asks the core again (a photo whose rows came back by an undo is kept). [markAbsent] tells the core
/// the photo of those artifacts is gone (`artifact_photo present: false`). Returns the hashes deleted.
Future<List<String>> sweepOrphanPhotos(
  Directory root, {
  required Future<List<OrphanPhoto>> Function() orphans,
  required DateTime before,
  Future<void> Function(String artifactId)? markAbsent,
}) async {
  final cutoff = before.toUtc();
  final due = [
    for (final o in await orphans())
      if (_sha.hasMatch(o.sha) && DateTime.tryParse(o.since ?? '')?.toUtc().isBefore(cutoff) == true && bookPhotoOf(root, o.sha) != null) o
  ];
  final pending = PendingOp(root);
  final other = pending.read();
  if (other != null && other['op'] != 'orphan_photos') return const []; // another big action is not finished: never mix records
  if (other != null) await pending.end(); // a cut-off sweep: this one asked the core again
  if (due.isEmpty) return const [];
  await pending.begin({'op': 'orphan_photos', 'photos': [for (final o in due) o.sha]});
  final done = <String>[];
  for (final o in due) {
    try {
      await removeBookPhoto(root, o.sha);
      done.add(o.sha);
      for (final a in o.artifacts) {
        try {
          await markAbsent?.call(a);
        } catch (_) {}
      }
    } catch (_) {
      // a file that cannot be deleted now stays; the next sweep tries again
    }
  }
  await pending.end();
  return done;
}
