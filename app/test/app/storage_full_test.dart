// Storage full (ENOSPC) on every write path: a clear message in plain words and no partial state.
// The full disk is a fake (test/support/full_disk.dart): writes through `*.tmp` write half their bytes,
// then throw FileSystemException ENOSPC. Export: test/screens/settings/export_import_test.dart; model import
// (copy to `.part`, removed on ENOSPC): test/app/model_switch_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/app/storage_full.dart';
import 'package:chobomaru/dataset/dataset.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Locale;

import '../support/full_disk.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('chobo_full_'));
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  List<String> tmpFiles() => root.listSync(recursive: true).whereType<File>().map((f) => f.path).where((p) => p.endsWith('.tmp')).toList();

  test('storage full is recognised: ENOSPC, the core / SQLite texts; nothing else', () {
    expect(isStorageFull(const FileSystemException('write', 'x', kNoSpace)), isTrue);
    expect(isStorageFull(StateError('chobo error 6: database or disk is full')), isTrue);
    expect(isStorageFull(StateError('chobo error 6: SQLITE_FULL')), isTrue);
    expect(isStorageFull(const FileSystemException('write', 'x', OSError('Permission denied', 13))), isFalse);
    expect(isStorageFull(StateError('chobo error 6: disk I/O error')), isFalse);
  });

  test('failText: the plain message in en and ja, never the raw error; others get a plain reason', () {
    for (final lang in ['en', 'ja']) {
      final l = lookupAppLocalizations(Locale(lang));
      final full = failText(l, const FileSystemException('write', 'x', kNoSpace), l.bookActionFailed);
      expect(full, l.shellStorageFull);
      expect(full, isNot(contains('No space')));
      expect(failText(l, StateError('boom'), l.bookActionFailed), l.bookActionFailed(l.errReasonUnexpected));
      expect(failText(l, StateError('boom'), l.bookActionFailed), isNot(contains('boom')));
    }
  });

  test('keeping a photo on a full disk: throws storage full, no photo, no half file; the next try works', () async {
    final src = File('${root.path}/scan.jpg')..writeAsBytesSync([0xFF, 0xD8, ...List.filled(3998, 7)]); // a JPEG: only formats whose GPS can be removed are kept
    final sha = 'ab' * 32;
    Object? err;
    await withFullDisk(() async {
      try {
        await keepBookPhoto(root, sha: sha, sourcePath: src.path);
      } catch (e) {
        err = e;
      }
    });
    expect(isStorageFull(err), isTrue);
    expect(bookPhotoOf(root, sha), isNull);
    expect(tmpFiles(), isEmpty);
    final kept = await keepBookPhoto(root, sha: sha, sourcePath: src.path);
    expect(kept.lengthSync(), 4000);
  });

  test('a cut-off photo copy (an app kill left `<sha>.jpg.tmp`) is never taken for the photo', () async {
    final sha = 'cd' * 32;
    File('${root.path}/$kPhotosDir/$sha.jpg.tmp')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2]);
    expect(bookPhotoOf(root, sha), isNull);
    final src = File('${root.path}/scan.jpg')..writeAsBytesSync([0xFF, 0xD8, ...List.filled(98, 7)]);
    expect((await keepBookPhoto(root, sha: sha, sourcePath: src.path)).lengthSync(), 100);
  });

  test('saving a scan on a full disk: final.json / meta.json keep their old content, no half file', () async {
    final dir = Directory('${root.path}/dataset/20261213T000000Z-abcdef01')..createSync(recursive: true);
    final ds = DatasetFolder.at(dir);
    await ds.writeJson('meta.json', {'status': 'accept'});
    Object? err;
    await withFullDisk(() async {
      try {
        await ds.writeFinal({'event_id': 'e1', 'store_result': {'outcome': 'added', 'event_id': 'e1'}});
      } catch (e) {
        err = e;
      }
    });
    expect(isStorageFull(err), isTrue);
    expect(File('${dir.path}/final.json').existsSync(), isFalse);
    expect(jsonDecode(File('${dir.path}/meta.json').readAsStringSync()), {'status': 'accept'});
    expect(tmpFiles(), isEmpty);
  });

  test('stats.json on a full disk keeps the old one whole', () async {
    Directory('${root.path}/dataset').createSync(recursive: true);
    await writeStats(root, const {}, DateTime.utc(2026, 12, 13));
    final before = File('${root.path}/dataset/stats.json').readAsStringSync();
    await withFullDisk(() async {
      try {
        await writeStats(root, const {'x': 1}, DateTime.utc(2026, 12, 14));
      } catch (_) {}
    });
    expect(File('${root.path}/dataset/stats.json').readAsStringSync(), before);
  });
}
