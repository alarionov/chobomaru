// A tilted receipt read straightened (iOS ppocr, 2026-12-13; docs/platform-contract.md 2a): the OCR result's
// `straightened.path` is a JPEG of the straightened, cropped receipt, and the lines' boxes are in THAT image.
// So the app keeps that image as the receipt's photo (the drawn receipt, its highlights and the photo toggle
// then agree; the artifact's `orientation` stays 0):
//   - data set on: the data-set original is replaced by it; store build: it becomes the working copy;
//   - it passes the GPS gate (gpsFreeImage) like every stored image;
//   - the kept book photo is made from it;
//   - the scan date still comes from the photo's own EXIF (read before the swap);
//   - the OCR's file is deleted, the old working copy goes, the queue journal follows the new path;
//   - no `straightened` (within 5 deg, Android, Vision): nothing changes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/build_flags.dart' show kStraighten;
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/ocr/ocr.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime, model, receiptLines;
import 'date_guard_test.dart' show exifJpeg;
import 'picker_gps_test.dart' show gpsLeft, pickedJpeg;

/// What ppocr writes for a straightened receipt (here with GPS in it, to prove the gate runs on it too) and a
/// marker to tell it from the photo.
Uint8List straightJpeg() => Uint8List.fromList([...pickedJpeg(), ...ascii.encode('STRAIGHTENED-RECEIPT')]);

bool isStraight(List<int> b) => latin1.decode(b).contains('STRAIGHTENED-RECEIPT');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  late Directory tmp, native;
  setUp(() {
    d = Dirs();
    tmp = Directory('${d.base.path}/tmp')..createSync();
    native = Directory('${d.base.path}/native-tmp/chobo-ocr')..createSync(recursive: true);
  });
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  String picked(String name) => (File('${tmp.path}/image_picker_$name.jpg')..writeAsBytesSync(exifJpeg('2026:07:14 11:20:00'))).path;
  List<File> copyFiles() {
    final c = Directory('${tmp.path}/$kScanCopiesDir');
    return c.existsSync() ? c.listSync().whereType<File>().toList() : [];
  }

  /// A fake ppocr that straightens every photo it has not straightened before (as the native side: a photo
  /// already straight reads level, so a second read returns no `straightened`).
  final reads = <String>[];
  Future<Map<String, Object?>> straightening(String p, String e) async {
    reads.add(p);
    if (isStraight(File(p).readAsBytesSync())) return {'engine': e, 'image_size': [700, 1400], 'lines': receiptLines};
    final out = File('${native.path}/straight-${reads.length}.jpg')..writeAsBytesSync(straightJpeg());
    return {
      'engine': e,
      'image_size': [700, 1400],
      'lines': receiptLines,
      'straightened': {'path': out.path, 'angle_deg': -35.0, 'image_size': [700, 1400]},
    };
  }

  Future<AppModel> launch({required bool dataset, Future<Map<String, Object?>> Function(String, String)? ocr, bool straighten = true}) async {
    reads.clear();
    d.modelFile();
    final m = model(d, FakeRuntime(), dataset: dataset, tempDirs: [tmp], ocr: ocr ?? straightening, straighten: straighten);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    return m;
  }

  test('straightenedPathOf reads only a non-empty string path', () {
    expect(straightenedPathOf(null), isNull);
    expect(straightenedPathOf({'lines': []}), isNull);
    expect(straightenedPathOf({'straightened': 'x'}), isNull);
    expect(straightenedPathOf({'straightened': {'path': ''}}), isNull);
    expect(straightenedPathOf({'straightened': {'path': 7}}), isNull);
    expect(straightenedPathOf({'straightened': {'path': '/t/straight-1.jpg', 'angle_deg': 35}}), '/t/straight-1.jpg');
  });

  test('store build: the straightened image becomes the working copy, GPS-free; the kept photo is made from it', () async {
    final m = await launch(dataset: false);
    await m.processPaths([picked('A')]);
    final it = m.items.single;
    expect(it.status, 'accept');
    expect(isScanCopy(it.imagePath, tmp), isTrue);
    final photo = File(it.imagePath).readAsBytesSync();
    expect(isStraight(photo), isTrue, reason: 'the receipt reads the straightened image now');
    expect(gpsLeft(photo), isEmpty, reason: 'through the GPS gate');
    expect(copyFiles(), hasLength(1), reason: 'the unstraightened working copy went');
    expect(native.listSync(), isEmpty, reason: "the OCR's file is deleted");
    expect(it.scanDate, '2026-07-14', reason: "from the photo's EXIF, read before the swap");
    expect(it.scanDateSource, 'exif');
    expect(File('${d.support.path}/pending-receipts.json').existsSync() ? jsonDecode(File('${d.support.path}/pending-receipts.json').readAsStringSync()) : [],
        isEmpty, reason: 'the queue journal followed the new path and was cleared when the receipt finished');
    final kept = m.keepSavedPhoto(imagePath: it.imagePath, datasetDir: it.datasetDir, sha: 'cd' * 32);
    await m.markReviewed(it, 'saved');
    final book = (await kept)!.readAsBytesSync();
    expect(isStraight(book), isTrue, reason: 'the kept photo is the straightened image the boxes refer to');
    expect(gpsLeft(book), isEmpty);
    expect(copyFiles(), isEmpty);
  });

  test('data set on: the data-set original is replaced by the straightened image (one original, GPS-free)', () async {
    final m = await launch(dataset: true);
    await m.processPaths([picked('B')]);
    final it = m.items.single;
    expect(it.status, 'accept');
    final dir = Directory(it.datasetDir!);
    final originals = dir.listSync().whereType<File>().where((f) => f.uri.pathSegments.last.startsWith('original.')).toList();
    expect(originals.map((f) => f.uri.pathSegments.last), ['original.jpg']);
    String slash(String p) => p.replaceAll(r'\', '/');
    expect(slash(it.imagePath), slash(originals.single.path));
    final bytes = originals.single.readAsBytesSync();
    expect(isStraight(bytes), isTrue);
    expect(gpsLeft(bytes), isEmpty);
    expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    expect(native.listSync(), isEmpty);
    expect(it.scanDateSource, 'exif');
    // the OCR json kept in the folder holds the straightened facts (boxes in the stored image)
    final ocr = jsonDecode(File('${dir.path}/ocr-ppocr.json').readAsStringSync()) as Map;
    expect((ocr['straightened'] as Map)['angle_deg'], -35.0);
    expect(slash(photoOf(dir.path)!.path), slash(originals.single.path));
  });

  test('no `straightened` (a level receipt): the photo and its copies are untouched, no extra read', () async {
    final m = await launch(dataset: false, ocr: (p, e) async {
      reads.add(p);
      return {'engine': e, 'lines': receiptLines};
    });
    await m.processPaths([picked('C')]);
    final it = m.items.single;
    expect(isStraight(File(it.imagePath).readAsBytesSync()), isFalse);
    expect(File(it.imagePath).readAsBytesSync(), exifJpeg('2026:07:14 11:20:00'), reason: 'the GPS-free copy of the photo itself');
    expect(reads, hasLength(1));
  });

  for (final dataset in [false, true]) {
    test('adoption fails (dataset=$dataset): the receipt keeps NO photo, meta records it, the OCR file still goes', () async {
      // the file exists but is not an image the GPS gate can clean: adoption throws
      final m = await launch(dataset: dataset, ocr: (p, e) async {
        final bad = File('${native.path}/straight-bad.jpg')..writeAsBytesSync(ascii.encode('GIF89a not a jpeg'));
        return {
          'engine': e,
          'lines': receiptLines,
          'straightened': {'path': bad.path, 'angle_deg': 20.0},
        };
      });
      await m.processPaths([picked('D$dataset')]);
      final it = m.items.single;
      expect(it.status, 'accept', reason: 'the receipt is still read');
      expect(it.straightenAdoptFailed, isTrue);
      expect(native.listSync(), isEmpty, reason: "the OCR's file is deleted all the same");
      expect(photoSource(it.imagePath, it.datasetDir), isNull, reason: 'no photo with boxes that do not match it');
      expect(copyFiles(), isEmpty, reason: 'the working copy went');
      if (dataset) {
        expect(photoOf(it.datasetDir), isNull, reason: 'no data-set original');
        final meta = jsonDecode(File('${it.datasetDir}/meta.json').readAsStringSync()) as Map;
        expect(meta['straightened_adopt_failed'], isTrue);
      }
      expect(await m.keepSavedPhoto(imagePath: it.imagePath, datasetDir: it.datasetDir, sha: 'ef' * 32), isNull, reason: 'no kept book photo');
      expect(bookPhotoOf(d.root, 'ef' * 32), isNull);
    });
  }

  // ---- the build flag CHOBO_STRAIGHTEN (lib/app/build_flags.dart kStraighten, default true)
  test('CHOBO_STRAIGHTEN defaults to on', () {
    expect(kStraighten, isTrue);
    expect(const AppEnv().straighten, isTrue);
  });

  for (final dataset in [false, true]) {
    test('straightening on (dataset=$dataset): the straightened path is adopted as the photo', () async {
      final m = await launch(dataset: dataset, straighten: true);
      await m.processPaths([picked('ON$dataset')]);
      final it = m.items.single;
      expect(it.finished, isTrue);
      expect(isStraight(File(it.imagePath).readAsBytesSync()), isTrue);
      expect(it.straightenAdoptFailed, isFalse);
      expect(native.listSync(), isEmpty);
      // j23 (v8 sim) waited 30 min for a receipt found by its path's file name: after the adoption the path
      // is the new photo's, so the integration helpers (byName) find a receipt by the name it arrived with
      expect(it.imagePath.endsWith('/image_picker_ON$dataset.jpg'), isFalse);
      expect(it.sourceName, 'image_picker_ON$dataset.jpg', reason: 'the arrival name survives the adoption');
    });

    test('straightening off (dataset=$dataset): a level read keeps the original photo, nothing adopted', () async {
      final m = await launch(dataset: dataset, straighten: false, ocr: (p, e) async {
        reads.add(p);
        return {'engine': e, 'lines': receiptLines};
      });
      await m.processPaths([picked('OFF$dataset')]);
      final it = m.items.single;
      expect(it.status, 'accept');
      expect(File(it.imagePath).readAsBytesSync(), exifJpeg('2026:07:14 11:20:00'), reason: 'the photo itself, as in v7b');
      expect(it.straightenAdoptFailed, isFalse);
      if (dataset) expect(isStraight(photoOf(it.datasetDir)!.readAsBytesSync()), isFalse);
    });

    test('straightening off (dataset=$dataset): a native side that straightened anyway is never adopted', () async {
      final m = await launch(dataset: dataset, straighten: false);
      await m.processPaths([picked('OFFX$dataset')]);
      final it = m.items.single;
      expect(it.finished, isTrue);
      expect(it.status, 'accept', reason: 'the receipt is still read');
      final photo = photoSource(it.imagePath, it.datasetDir);
      expect(photo == null || !isStraight(File(photo).readAsBytesSync()), isTrue, reason: 'never the straightened image');
      expect(it.straightenAdoptFailed, isTrue, reason: 'its boxes would not match the original');
      expect(native.listSync(), isEmpty, reason: "the OCR's file is deleted");
    });
  }

  test('Ocr.ocr passes the straighten switch to the native channel (on by default, off when asked)', () async {
    final calls = <Map>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const ch = MethodChannel('chobo/ocr');
    messenger.setMockMethodCallHandler(ch, (c) async {
      calls.add(c.arguments as Map);
      return jsonEncode({'engine': 'ppocr', 'lines': []});
    });
    addTearDown(() => messenger.setMockMethodCallHandler(ch, null));
    await Ocr.ocr('/x.jpg');
    await Ocr.ocr('/x.jpg', straighten: false);
    expect(calls.map((c) => c['straighten']), [true, false]);
  });
}
