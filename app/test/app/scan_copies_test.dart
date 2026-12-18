// The store build's working copies of picked or captured photos (`<tmp>/chobo-scans/`, made GPS-free when a
// receipt is queued: lib/app/receipt_photos.dart keepScanCopy) never linger after the user is done:
//   - a final state (saved, discarded, cancelled) deletes the receipt's copy; with keep-photos on the kept
//     photo is the copy that stays;
//   - "Delete all photos" and "Delete all" remove them inside their pending op (a kill finishes it at launch);
//   - the launch sweeps copies no queued or "To review" receipt refers to;
//   - a receipt whose copy the OS cleared while it waited shows a plain error (it cannot be read again).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/pending_op.dart';
import 'package:chobomaru/app/plain_error.dart';
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/l10n/app_localizations_en.dart';
import 'package:chobomaru/l10n/app_localizations_ja.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime, model, receiptLines;
import 'picker_gps_test.dart' show gpsLeft, pickedJpeg;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  late Directory tmp;
  setUp(() {
    d = Dirs();
    tmp = Directory('${d.base.path}/tmp')..createSync();
  });
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  Directory copies() => Directory('${tmp.path}/$kScanCopiesDir');
  List<File> copyFiles() => copies().existsSync() ? copies().listSync().whereType<File>().toList() : [];
  String picked(String name) => (File('${tmp.path}/image_picker_$name.jpg')..writeAsBytesSync(pickedJpeg())).path;

  Future<void> idle(AppModel m) async {
    for (var i = 0; m.busy && i < 400; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(m.busy, isFalse);
  }

  /// The store build (no data set), launched; [ocr] may hold a receipt in its reading step.
  Future<AppModel> launch({Future<void> Function(String path)? ocr}) async {
    d.modelFile();
    final m = model(d, FakeRuntime(), dataset: false, tempDirs: [tmp], ocr: (p, e) async {
      await ocr?.call(p);
      return {'engine': e, 'lines': receiptLines};
    });
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    return m;
  }

  test('saved with keep-photos on: the kept photo stays (GPS-free), the working copy goes', () async {
    final m = await launch();
    await m.processPaths([picked('A')]);
    final it = m.items.single;
    expect(copyFiles(), hasLength(1));
    // as the review screen saves: the kept-photo copy starts in the background, then the receipt is done
    final kept = m.keepSavedPhoto(imagePath: it.imagePath, datasetDir: it.datasetDir, sha: 'ab' * 32);
    await m.markReviewed(it, 'saved');
    expect(await kept, isNotNull);
    expect(gpsLeft(bookPhotoOf(d.root, 'ab' * 32)!.readAsBytesSync()), isEmpty);
    expect(copyFiles(), isEmpty);
  });

  test('discarded: the working copy goes', () async {
    final m = await launch();
    await m.processPaths([picked('B')]);
    await m.markReviewed(m.items.single, 'discarded');
    expect(copyFiles(), isEmpty);
  });

  test('cancelled while queued: the working copy goes; the one being read stays until it is done', () async {
    final hold = Completer<void>();
    var reads = 0;
    final m = await launch(ocr: (_) async {
      if (reads++ == 0) await hold.future;
    });
    final run = m.processPaths([picked('C1'), picked('C2')]);
    while (copyFiles().length < 2 || reads == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final second = m.items.firstWhere((it) => it.sourceName == 'image_picker_C2.jpg');
    m.cancelItem(second);
    await second.done.future;
    expect(second.status, 'cancelled');
    expect(File(second.imagePath).existsSync(), isFalse);
    expect(copyFiles(), hasLength(1), reason: 'the first receipt still needs its copy');
    hold.complete();
    await run;
    expect(m.items.firstWhere((it) => it.sourceName == 'image_picker_C1.jpg').status, 'accept');
  });

  test('Delete all photos: working copies of receipts waiting in To review go too', () async {
    final m = await launch();
    await m.processPaths([picked('D')]);
    expect(copyFiles(), hasLength(1));
    await m.removeAllPhotos();
    expect(copyFiles(), isEmpty);
    expect(PendingOp(d.root).file.existsSync(), isFalse);
  });

  test('Delete all: every working copy goes', () async {
    final m = await launch();
    await m.processPaths([picked('E')]);
    await idle(m);
    await m.wipe(dataset: true, book: false, exportedFirst: false);
    expect(copyFiles(), isEmpty);
  });

  for (final op in [
    {'op': 'delete_all_photos'},
    {'op': 'wipe', 'dataset': true, 'book': false, 'exported_first': false},
  ]) {
    test('${op['op']} cut off by a kill: the working copies go at the next launch', () async {
      copies().createSync(recursive: true);
      File('${copies().path}/scan-1.jpg').writeAsBytesSync([0xFF, 0xD8]);
      await PendingOp(d.root).begin(op);
      await launch();
      expect(copyFiles(), isEmpty);
      expect(PendingOp(d.root).file.existsSync(), isFalse);
    });
  }

  test('launch sweep: a copy no receipt refers to goes; one in the queue (cut off by a kill) stays', () async {
    copies().createSync(recursive: true);
    final stray = File('${copies().path}/scan-1.jpg')..writeAsBytesSync([0xFF, 0xD8]);
    final queued = File('${copies().path}/scan-2.jpg')..writeAsBytesSync([0xFF, 0xD8]);
    File('${d.support.path}/pending-receipts.json').writeAsStringSync(jsonEncode([queued.path]));
    final m = await launch();
    expect(stray.existsSync(), isFalse);
    expect(queued.existsSync(), isTrue);
    expect(m.interrupted.map((r) => r.imagePath), [queued.path]);
  });

  test('the OS cleared the copy while the receipt waited: a plain error, no crash', () async {
    final gone = '${copies().path}/scan-9.jpg';
    File('${d.support.path}/pending-receipts.json').writeAsStringSync(jsonEncode([gone]));
    final m = await launch();
    await m.resume(m.interrupted.single);
    final it = m.items.single;
    expect(it.status, 'error');
    expect(it.error, kPhotoGoneError);
    expect(plainFailure(AppLocalizationsEn(), it.error), 'The photo is no longer on this phone, so it cannot be read again. Take or choose it again.');
    expect(plainFailure(AppLocalizationsJa(), it.error), startsWith('写真がこの端末に残っていない'));
    await idle(m); // the queue ends normally
  });
}
