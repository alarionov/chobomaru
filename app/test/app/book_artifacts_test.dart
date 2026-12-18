// Schema v6 on the app side (core docs/store-and-periods.md "Artifacts and items"): every saved receipt's
// event carries what its artifact stores (lines with boxes, image size, whether the photo is kept, the scan
// date) beside ocr_lines and the classifier facts (items, adjustments, taxes); the book's photo home
// photos/<file_sha256> (a PrivateDirs folder: backup mark, Delete all photos, Delete all receipts and data);
// "Keep receipt photos" works without the developer data set. AppModel without FFI: FakeBook behind
// ReceiptStore.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/app/private_dirs.dart';
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/store/book_store.dart' show ConfirmedReceipt;
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime;
import 'review_flow_test.dart' show FakeBook;

const _png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// An OCR reading with geometry (ppocr shape): image size, boxes, polys, rows, scores; one empty-text entry
/// that is not a line (the indexes count text lines only).
const _ocr = <String, Object?>{
  'engine': 'ppocr',
  'image_size': [1200, 2400],
  'lines': [
    {'text': 'フレッシュマートさくら', 'box': [100, 50, 900, 150], 'poly': [[100.0, 50.0], [900.0, 50.0], [900.0, 150.0], [100.0, 150.0]], 'score': 0.99, 'det_score': 0.8, 'row': 0},
    {'box': [0, 0, 1, 1]},
    {'text': '2026/05/28 10:15', 'box': [100, 200, 700, 260], 'row': 1},
    {'text': '牛乳 ¥248', 'box': [100, 300, 700, 360], 'row': 2, 'score': 0.97},
    {'text': '食パン ¥198', 'box': [100, 400, 700, 460], 'row': 3},
    {'text': '合計 ¥1,569', 'box': [100, 500, 700, 560], 'row': 4},
  ],
};

AppModel _app(Dirs d, FakeBook book, {bool dataset = false}) => AppModel(gate: ModelGate(), 
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => FakeRuntime(),
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {..._ocr, 'engine': e},
        receiptStore: () => book.store,
        datasetOn: dataset,
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('chobo/sys');
  late Dirs d;
  late List<(String, List<String>)> marks;
  setUp(() {
    d = Dirs();
    marks = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      if (c.method == 'prepareFiles') marks.add((c.method, [for (final n in ((c.arguments as Map?)?['names'] as List? ?? const [])) '$n']));
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('the artifact fields of a receipt event', () {
    test('lines keep the five keys the core stores, in ocr_lines order (same index everywhere)', () {
      final lines = artifactLines(_ocr);
      expect([for (final l in lines) l['text']], ocrLinesOf(_ocr));
      expect([for (final l in lines) l['text']], [for (final l in ocrBoxLines(_ocr)) l['text']]);
      expect(lines.first, {
        'text': 'フレッシュマートさくら',
        'box': [100, 50, 900, 150],
        'poly': [[100.0, 50.0], [900.0, 50.0], [900.0, 150.0], [100.0, 150.0]],
        'row': 0,
        'score': 0.99,
      });
      expect(lines[1], {'text': '2026/05/28 10:15', 'box': [100, 200, 700, 260], 'row': 1});
      for (final l in lines) {
        expect(l.keys.toSet().difference({'text', 'box', 'poly', 'row', 'score'}), isEmpty);
      }
    });

    test('image size from image_size or detail.image_size; present = the photo is kept; scan_date', () {
      expect(ocrImageSize(_ocr), (1200, 2400));
      expect(ocrImageSize({'detail': {'image_size': [640.0, 480.0]}, 'lines': []}), (640, 480));
      expect(ocrImageSize({'lines': []}), isNull);
      final a = receiptArtifact(_ocr, scanDate: '2026-05-28', photoKept: true);
      expect(a['image'], {'w': 1200, 'h': 2400, 'present': true, 'orientation': 0});
      expect(a['scan_date'], '2026-05-28');
      expect((a['lines'] as List).length, 5);
      expect(receiptArtifact(_ocr, photoKept: false)['image'], {'w': 1200, 'h': 2400, 'present': false, 'orientation': 0});
      expect(receiptArtifact(_ocr, photoKept: false).containsKey('scan_date'), isFalse);
      expect(receiptArtifact({'lines': []}, photoKept: true), isEmpty);
      expect(receiptArtifact(null, photoKept: true), isEmpty);
    });

    test('reviewEvent: receipt carries ocr_lines, lines, image, scan_date and the classifier facts; manual carries none', () {
      final r = ConfirmedReceipt(merchant: 'フレッシュマートさくら', date: '2026-05-28', total: 1569, items: [
        {'name': '牛乳', 'amount': 248, 'tax_rate': 8},
        {'name': '食パン', 'amount': 198, 'tax_rate': null},
      ]);
      final art = receiptArtifact(_ocr, scanDate: '2026-05-28', photoKept: true);
      final e = reviewEvent(
          r: r,
          ocrLines: ocrLinesOf(_ocr),
          eventId: 'rcpt-1',
          now: DateTime(2026, 5, 28, 12),
          imageSha: 'ab' * 32,
          extras: {
            'adjustments': [
              {'label': '値引', 'amount': 20, 'tax_rate': 8, 'item': 0}
            ],
            'tax_8': 116,
          },
          artifact: art);
      final rc = e['receipt'] as Map;
      expect(e['source'], 'receipt');
      expect(e['file_sha256'], 'ab' * 32);
      expect(rc['ocr_lines'], ocrLinesOf(_ocr)); // the same-receipt key is unchanged
      expect(rc['lines'], art['lines']);
      expect(rc['image'], {'w': 1200, 'h': 2400, 'present': true, 'orientation': 0});
      expect(rc['scan_date'], '2026-05-28');
      final cls = rc['classify'] as Map;
      expect(cls['items'], [
        {'name': '牛乳', 'amount': 248, 'tax_rate': 8},
        {'name': '食パン', 'amount': 198},
      ]);
      expect(cls['adjustments'], hasLength(1));
      expect(cls['tax_8'], 116);
      final m = reviewEvent(r: r, ocrLines: const [], eventId: 'm-1', now: DateTime(2026, 5, 28), artifact: art);
      expect(m['source'], 'manual');
      expect(m.containsKey('receipt'), isFalse);
    });

    test('saveReceipt sends them (and a refused split re-sends them unsplit)', () async {
      final book = FakeBook()..refuseSplit = 'unallocatable';
      final art = receiptArtifact(_ocr, scanDate: '2026-05-28', photoKept: false);
      final o = await saveReceipt(
        store: book.store,
        r: ConfirmedReceipt(merchant: 'S', date: '2026-05-28', total: 1569, items: [
          {'name': '牛乳', 'amount': 248, 'tax_rate': 8}
        ]),
        original: const {},
        ocrLines: ocrLinesOf(_ocr),
        imageSha: 'cd' * 32,
        now: DateTime(2026, 5, 28, 12),
        writeFinal: (_) async {},
        itemCategories: const [
          {'index': 0, 'category': 'treats'}
        ],
        artifact: art,
      );
      expect(o.stored, isTrue);
      expect(o.splitRefused, 'unallocatable');
      final rc = book.events.single['receipt'] as Map;
      expect(rc['lines'], art['lines']);
      expect(rc['image'], art['image']);
      expect(rc['scan_date'], '2026-05-28');
    });
  });

  group('photo home photos/<file_sha256>', () {
    test('a registered private folder: made and marked through PrivateDirs; GPS-free copy; found by sha', () async {
      expect(PrivateDirs.names, contains(kPhotosDir));
      expect(kNativePrivateDirNames, contains(kPhotosDir));
      final src = File('${d.base.path}/IMG_1.png')..writeAsBytesSync(base64Decode(_png1x1));
      final sha = sha256.convert(src.readAsBytesSync()).toString();
      expect(bookPhotoOf(d.root, sha), isNull);
      final f = await keepBookPhoto(d.root, sha: sha, sourcePath: src.path);
      expect(f.path.replaceAll(r'\', '/'), endsWith('/photos/$sha.png'));
      expect(f.readAsBytesSync(), src.readAsBytesSync());
      expect(marks.single.$2, containsAll(['book', 'dataset', 'models', 'photos']), reason: 'marked when photos/ was made');
      expect(bookPhotoOf(d.root, sha)?.uri.pathSegments.last, '$sha.png');
      expect(bookPhotoOf(d.root, '../$sha'), isNull);
      await keepBookPhoto(d.root, sha: sha, sourcePath: src.path); // kept once; no second mark
      expect(marks, hasLength(1));
      expect(Directory('${d.root.path}/photos').listSync(), hasLength(1));
      expect(await removeBookPhoto(d.root, sha), src.lengthSync());
      expect(bookPhotoOf(d.root, sha), isNull);
    });

    test('Keep receipt photos ON without the data set: the saved receipt has its photo and a full artifact', () async {
      d.modelFile();
      final book = FakeBook();
      final m = _app(d, book);
      await m.readSettings();
      await m.init();
      expect(m.keepPhotos, isTrue);
      final img = File('${d.base.path}/IMG_2.png')..writeAsBytesSync(base64Decode(_png1x1));
      final sha = sha256.convert(img.readAsBytesSync()).toString();
      await m.processPaths([img.path]);
      final it = m.items.single;
      expect(it.datasetDir, isNull);
      expect(Directory('${d.root.path}/dataset').existsSync(), isFalse, reason: 'no data set');
      final a = await m.approve(all: true);
      expect(a.saved, hasLength(1));
      await m.photoWritesDone();
      final e = book.events.single;
      expect(e['file_sha256'], sha);
      final rc = e['receipt'] as Map;
      expect(rc['lines'], artifactLines(_ocr));
      expect(rc['image'], {'w': 1200, 'h': 2400, 'present': true, 'orientation': 0});
      expect(rc['scan_date'], it.scanDate);
      expect((rc['classify'] as Map)['items'], isNotEmpty);
      final photo = bookPhotoOf(d.root, sha);
      expect(photo, isNotNull);
      expect(photo!.readAsBytesSync(), img.readAsBytesSync());
      expect(marks.any((c) => c.$2.contains('photos')), isTrue);
      img.deleteSync(); // the picked file goes away: the book's photo stays
      expect(bookPhotoOf(d.root, sha), isNotNull);
      expect((await m.photoUsage()).count, 1);
      // Delete all photos, keep the book: the book photo goes, the folder stays marked, no book op
      final out = await m.removeAllPhotos();
      expect(out.count, 1);
      expect(bookPhotoOf(d.root, sha), isNull);
      expect(book.live, hasLength(1));
    });

    test('Keep receipt photos OFF: nothing kept, the artifact says image absent', () async {
      d.modelFile();
      final book = FakeBook();
      final m = _app(d, book);
      await m.readSettings();
      await m.init();
      await m.setKeepPhotos(false);
      final img = File('${d.base.path}/IMG_3.png')..writeAsBytesSync(base64Decode(_png1x1));
      await m.processPaths([img.path]);
      await m.approve(all: true);
      expect(((book.events.single['receipt'] as Map)['image'] as Map)['present'], isFalse);
      expect(Directory('${d.root.path}/photos').existsSync(), isFalse);
    });

    test('with the data set on: the book photo is kept too (the data set keeps its own copy)', () async {
      d.modelFile();
      final book = FakeBook();
      final m = _app(d, book, dataset: true);
      await m.readSettings();
      await m.init();
      final img = File('${d.base.path}/IMG_4.png')..writeAsBytesSync(base64Decode(_png1x1));
      final sha = sha256.convert(img.readAsBytesSync()).toString();
      await m.processPaths([img.path]);
      await m.approve(all: true);
      await m.photoWritesDone();
      expect(photoOf(m.items.single.datasetDir), isNotNull);
      expect(bookPhotoOf(d.root, sha), isNotNull);
    });

    test('Delete all receipts and data: the book choice deletes photos/; the data-set choice alone keeps it', () async {
      final m = _app(d, FakeBook());
      await m.readSettings();
      await m.init();
      final src = File('${d.base.path}/IMG_5.png')..writeAsBytesSync(base64Decode(_png1x1));
      await keepBookPhoto(d.root, sha: '1' * 64, sourcePath: src.path);
      await keepBookPhoto(d.root, sha: '2' * 64, sourcePath: src.path);
      expect((await m.wipeCounts()).bookPhotos, 2);
      await m.wipe(dataset: true, book: false, exportedFirst: false);
      expect(bookPhotoOf(d.root, '1' * 64), isNotNull);
      await m.wipe(dataset: false, book: true, exportedFirst: false);
      expect(Directory('${d.root.path}/photos').existsSync(), isFalse);
      expect((await m.wipeCounts()).bookPhotos, 0);
      final log = File('${d.root.path}/reset-log.jsonl').readAsLinesSync();
      expect((jsonDecode(log.last) as Map)['book_photos_deleted'], 2);
      // the next kept photo makes photos/ again through PrivateDirs, marked at once
      marks.clear();
      await keepBookPhoto(d.root, sha: '3' * 64, sourcePath: src.path);
      expect(marks.single.$2, contains('photos'));
    });
  });
}
