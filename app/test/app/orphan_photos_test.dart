// The orphan-photos sweep (core pass15 `orphan_photos`, lib/app/receipt_photos.dart sweepOrphanPhotos): a photo in
// photos/ that no live or held row references is deleted once its rows changed longer ago than the undo window;
// the window is this app session (Undo is offered only by the snackbars of this session); the deletion is recorded
// first (PendingOp) and finished by the next sweep after a kill; the core is told the photo is gone
// (artifact_photo present: false). Shapes from test/fixtures/core_pass15/photos.json.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/pending_op.dart';
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/store/book_store.dart' show OrphanPhoto;
import 'package:flutter_test/flutter_test.dart';

import '../support/core_pass15.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('chobo_orphans'));
  tearDown(() => root.deleteSync(recursive: true));

  final recordedOrphan = () {
    final p = answer(recorded('photos')['orphans_after_delete']);
    final o = (p['photos'] as List).cast<Map>().single;
    return OrphanPhoto(o['file_sha256'] as String, since: o['since'] as String, artifacts: (o['artifacts'] as List).cast<String>());
  }();
  final since = DateTime.parse(recordedOrphan.since!);

  File photo(String sha) => (File('${root.path}/photos/$sha.jpg')..createSync(recursive: true))..writeAsBytesSync([1, 2, 3]);

  test('rows deleted before this session started: deleted, the core told (artifact_photo absent), the record ended', () async {
    final f = photo(recordedOrphan.sha);
    final keep = photo('b' * 64); // referenced by a live row: never listed by the core
    final absent = <String>[];
    final done = await sweepOrphanPhotos(root,
        orphans: () async => [recordedOrphan], markAbsent: (a) async => absent.add(a), before: since.add(const Duration(minutes: 1)));
    expect(done, [recordedOrphan.sha]);
    expect(f.existsSync(), isFalse);
    expect(keep.existsSync(), isTrue);
    expect(absent, recordedOrphan.artifacts);
    expect(PendingOp(root).read(), isNull);
  });

  // regression (class): deleting a receipt deleted its photo at once, so Undo brought the rows back without their
  // photo. A photo stays while an Undo that needs it can still be offered: rows deleted in this session (since at
  // or after the session start) keep their photo until the next launch.
  test('rows deleted in this session: kept (an Undo brings the rows back with their photo)', () async {
    final f = photo(recordedOrphan.sha);
    for (final sessionStart in [since, since.subtract(const Duration(minutes: 1)), since.subtract(const Duration(days: 3))]) {
      final done = await sweepOrphanPhotos(root, orphans: () async => [recordedOrphan], before: sessionStart);
      expect(done, isEmpty, reason: 'session started $sessionStart');
      expect(f.existsSync(), isTrue);
    }
  });

  test('the AppModel sweeps with its session start as the window', () {
    final src = File('lib/app/app_model.dart').readAsStringSync();
    expect(src, contains('before: sessionStart'));
  });

  test('an unreadable or missing since keeps the file; a hash that is not one is never a path', () async {
    final f = photo(recordedOrphan.sha);
    final later = since.add(const Duration(days: 30));
    expect(await sweepOrphanPhotos(root, orphans: () async => [OrphanPhoto(recordedOrphan.sha, since: 'yesterday')], before: later), isEmpty);
    expect(await sweepOrphanPhotos(root, orphans: () async => [OrphanPhoto(recordedOrphan.sha)], before: later), isEmpty);
    expect(await sweepOrphanPhotos(root, orphans: () async => [OrphanPhoto('../book/book', since: recordedOrphan.since)], before: later), isEmpty);
    expect(f.existsSync(), isTrue);
  });

  test('another big action not finished (its pending-op record): the sweep waits, touches nothing', () async {
    final f = photo(recordedOrphan.sha);
    await PendingOp(root).begin({'op': 'delete_all_photos'});
    final done = await sweepOrphanPhotos(root, orphans: () async => [recordedOrphan], before: since.add(const Duration(days: 30)));
    expect(done, isEmpty);
    expect(f.existsSync(), isTrue);
    expect(PendingOp(root).read()?['op'], 'delete_all_photos');
  });

  test('a sweep cut off by a kill: the next one asks the core again; a photo whose rows came back is kept', () async {
    final gone = photo(recordedOrphan.sha), back = photo('c' * 64);
    File('${root.path}/pending-op.json').writeAsStringSync(jsonEncode({
      'op': 'orphan_photos',
      'photos': [recordedOrphan.sha, 'c' * 64]
    }));
    // the core now lists only the first (the second's rows were brought back by an undo)
    final done = await sweepOrphanPhotos(root, orphans: () async => [recordedOrphan], before: since.add(const Duration(days: 30)));
    expect(done, [recordedOrphan.sha]);
    expect(gone.existsSync(), isFalse);
    expect(back.existsSync(), isTrue);
    expect(PendingOp(root).read(), isNull);
  });

  test('no orphans (recorded: none; after an undo: none): nothing happens, no record', () async {
    final p = recorded('photos');
    for (final k in ['orphans_none', 'orphans_after_undo']) {
      expect(answer(p[k])['photos'], isEmpty);
    }
    expect(await sweepOrphanPhotos(root, orphans: () async => const [], before: DateTime.now()), isEmpty);
    expect(File('${root.path}/pending-op.json').existsSync(), isFalse);
  });
}
