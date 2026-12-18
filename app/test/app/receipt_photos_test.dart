// Receipt photos (owner ruling 2026-12-12; lib/app/receipt_photos.dart): "Keep receipt photos" is a normal
// setting, default on, persisted; off removes a new scan's photo after processing and keeps the scan.
// "Delete all photos, keep the book" needs its confirm (cancel changes nothing); after it no original.*
// is left while meta / result / OCR / final json stay, the book is untouched, the backup mark is re-applied,
// and the review screen shows the drawn receipt with no photo control. One photo can be deleted on the
// review screen (confirm; the scan stays).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/app/receipt_save.dart' show imageShaOf;
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/screens/settings/photos_section.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime, model, receiptLines;

const _png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// A scan folder as processing leaves it: the photo and the artifact files.
Directory _scan(Directory root, String name, {List<int>? photo}) {
  final d = Directory('${root.path}/dataset/$name')..createSync(recursive: true);
  File('${d.path}/original.png').writeAsBytesSync(photo ?? base64Decode(_png1x1));
  File('${d.path}/meta.json').writeAsStringSync(jsonEncode({'status': 'accept', 'saved': true, 'event_id': 'ev-$name'}));
  File('${d.path}/result.json').writeAsStringSync(jsonEncode({'decision': 'accept'}));
  File('${d.path}/ocr-ppocr.json').writeAsStringSync(jsonEncode({
    'image_size': [400, 300],
    'lines': [
      {'text': 'BURGER', 'box': [20, 40, 200, 80]},
      {'text': '¥810', 'box': [260, 40, 380, 80]},
    ]
  }));
  File('${d.path}/final.json').writeAsStringSync(jsonEncode({'event_id': 'ev-$name'}));
  return d;
}

Set<String> _names(Directory d) => {for (final f in d.listSync().whereType<File>()) f.uri.pathSegments.last};

/// PhotoServices over a temp root (the Settings section's tests).
class _Photos implements PhotoServices {
  _Photos(this.root);
  final Directory root;
  @override
  bool keepPhotos = true;
  int removeCalls = 0;
  @override
  Future<void> setKeepPhotos(bool v) async => keepPhotos = v;
  @override
  Future<PhotoUsage> photoUsage() async => photoUsageOf(root);
  @override
  Future<PhotoUsage> removeAllPhotos() async {
    removeCalls++;
    return removeAllPhotosIn(root);
  }

  @override
  Future<bool> removePhotoOf(String scanDir) async => await removePhoto(scanDir) > 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('chobo/sys');
  late Dirs d;
  late List<String> sysCalls;
  setUp(() {
    d = Dirs();
    sysCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      sysCalls.add(c.method);
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('"Keep receipt photos": default on, off persisted in settings.json, on again drops the key', () async {
    final f = File('${d.support.path}/settings.json');
    expect(AppSettings().keepPhotos, isTrue);
    expect((await AppSettings.read(f)).keepPhotos, isTrue); // no file
    final m = model(d, FakeRuntime());
    await m.readSettings();
    await m.init();
    expect(m.keepPhotos, isTrue);
    await m.setKeepPhotos(false);
    expect((jsonDecode(f.readAsStringSync()) as Map)['keep_photos'], false);
    expect((await AppSettings.read(f)).keepPhotos, isFalse);
    await m.setKeepPhotos(true);
    expect((jsonDecode(f.readAsStringSync()) as Map).containsKey('keep_photos'), isFalse);
    expect((await AppSettings.read(f)).keepPhotos, isTrue);
  });

  test('switch off: a new scan keeps no original after processing; the scan stays and keeps the photo hash', () async {
    d.modelFile();
    final m = model(d, FakeRuntime());
    await m.readSettings();
    await m.init();
    await m.setKeepPhotos(false);
    final img = File('${d.base.path}/IMG_9.png')..writeAsBytesSync(base64Decode(_png1x1));
    await m.processPaths([img.path]);
    final dir = Directory(m.items.single.datasetDir!);
    final names = _names(dir);
    expect(names.where((n) => n.startsWith('original.')), isEmpty);
    expect(names, containsAll(['meta.json', 'result.json', 'request.json']));
    final meta = jsonDecode(File('${dir.path}/meta.json').readAsStringSync()) as Map;
    expect(meta['status'], isNotNull);
    expect(meta['image_sha256'], sha256.convert(base64Decode(_png1x1)).toString());
    img.deleteSync(); // the picked file is gone too: the book's same-receipt key still comes from meta.json
    expect(await imageShaOf(img.path, dir.path), meta['image_sha256']);
  });

  test('switch on (default): the original stays', () async {
    d.modelFile();
    final m = model(d, FakeRuntime());
    await m.readSettings();
    await m.init();
    final img = File('${d.base.path}/IMG_8.png')..writeAsBytesSync(base64Decode(_png1x1));
    await m.processPaths([img.path]);
    expect(_names(Directory(m.items.single.datasetDir!)).where((n) => n.startsWith('original.')), hasLength(1));
  });

  // regression (v7c j18): the book-photo copy after Save notifies, so Settings measures the space used again
  test('a saved receipt\'s book photo: the app notifies once the copy is on the phone', () async {
    d.modelFile();
    final m = model(d, FakeRuntime());
    await m.readSettings();
    await m.init();
    final img = File('${d.base.path}/IMG_7.png')..writeAsBytesSync(base64Decode(_png1x1));
    await m.processPaths([img.path]);
    final it = m.items.single;
    final sha = 'cd' * 32;
    var seenWithCopy = 0;
    void l() {
      if (bookPhotoOf(d.root, sha) != null) seenWithCopy++;
    }

    m.addListener(l);
    final kept = await m.keepSavedPhoto(imagePath: it.imagePath, datasetDir: it.datasetDir, sha: sha);
    await Future<void>.delayed(Duration.zero);
    m.removeListener(l);
    expect(kept, isNotNull);
    expect(seenWithCopy, greaterThan(0));
    expect((await m.photoUsage()).count, 2); // the scan's original and the book copy
  });

  test('Delete all photos: no original.* left, every other file stays, the book untouched, the mark re-applied', () async {
    final m = model(d, FakeRuntime());
    await m.readSettings();
    await m.init();
    final a = _scan(d.root, '20261212T100000Z-aaaaaaaa'), b = _scan(d.root, '20261212T100100Z-bbbbbbbb');
    final before = {for (final s in [a, b]) s.path: _names(s)};
    expect((await m.photoUsage()).count, 2);
    sysCalls.clear();
    final out = await m.removeAllPhotos();
    expect(out.count, 2);
    expect(out.bytes, 2 * base64Decode(_png1x1).length);
    for (final s in [a, b]) {
      expect(_names(s), before[s.path]!.where((n) => !n.startsWith('original.')).toSet());
      expect(jsonDecode(File('${s.path}/final.json').readAsStringSync()), {'event_id': 'ev-${s.uri.pathSegments.where((x) => x.isNotEmpty).last}'});
    }
    expect((await m.photoUsage()).count, 0);
    expect(sysCalls, contains('prepareFiles')); // PrivateDirs.mark: the backup exclusion re-applied
    expect(Directory('${d.root.path}/book').existsSync() ? Directory('${d.root.path}/book').listSync() : const [], isEmpty,
        reason: 'nothing under book/ is touched');
  });

  test('Delete all photos goes through the AppModel without any book op (rows unchanged)', () async {
    final ops = <Map<String, Object?>>[];
    var rows = 7;
    final m = AppModel(gate: ModelGate(), 
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => FakeRuntime(),
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {'engine': e, 'lines': receiptLines},
        bookRows: () async => rows,
        bookOp: (o) async {
          ops.add(o);
          if (!const {'orphan_photos', 'rows', 'artifact_photo'}.contains(o['op'])) rows--;
          return {};
        },
      ),
    );
    await m.readSettings();
    await m.init();
    _scan(d.root, '20261212T100000Z-cccccccc');
    final rowsBefore = (await m.wipeCounts()).bookRows;
    await m.removeAllPhotos();
    // only reads and the photo-presence marks (artifact_photo, which never changes a row): no row op
    expect(ops.map((o) => o['op']).toSet().difference({'orphan_photos', 'rows', 'artifact_photo'}), isEmpty);
    expect((await m.wipeCounts()).bookRows, rowsBefore);
  });

  group('Settings section', () {
    Future<_Photos> open(WidgetTester t) async {
      final p = _Photos(d.root);
      await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: Scaffold(body: ListView(children: [PhotosSection(p: p)]))));
      await t.runAsync(() async {});
      await t.pumpAndSettle();
      return p;
    }

    testWidgets('the switch is on by default and says it only stops keeping new photos', (t) async {
      final p = await open(t);
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('keep_photos'))).value, isTrue);
      await t.tap(find.byKey(const ValueKey('keep_photos')));
      await t.pumpAndSettle();
      expect(p.keepPhotos, isFalse);
      expect(find.textContaining('does not delete photos already kept'), findsOneWidget);
      expect(p.removeCalls, 0); // never a side effect of the switch
    });

    // regression (found writing journey 18): Settings stays alive in the shell's IndexedStack, so the space
    // used was measured once at app start and never again; it is measured again when the section turns
    // enabled (the scan queue ended)
    testWidgets('the space used follows new photos once the scan queue ends (the section stays alive)', (t) async {
      final p = _Photos(d.root);
      Widget section(bool enabled) =>
          ChoboMaterialApp(locale: const Locale('en'), home: Scaffold(body: ListView(children: [PhotosSection(p: p, enabled: enabled)])));
      await t.pumpWidget(section(true));
      await t.runAsync(() async {});
      await t.pumpAndSettle();
      expect(find.text('Photos on this phone: 0 (0 B)'), findsOneWidget);
      await t.pumpWidget(section(false)); // a scan runs (the app is busy)
      _scan(d.root, '20261212T100000Z-ffffffff');
      await t.pumpWidget(section(true)); // the queue ended
      await t.runAsync(() async {});
      await t.pumpAndSettle();
      expect(find.text('Photos on this phone: 1 (70 B)'), findsOneWidget);
      expect(t.widget<ListTile>(find.byKey(const ValueKey('photos_delete'))).enabled, isTrue);
    });

    // regression (v7c checklist j18, 2026-12-13): a saved receipt's book photo (photos/<sha>) is copied in the
    // background after Save, while the app is not busy: the section only measured when it turned enabled, so
    // Settings said 2 photos with 4 on the phone. It measures on every rebuild while enabled; the app notifies
    // when the copy is done (next test).
    testWidgets('the space used follows a photo kept while the section is enabled (an app rebuild)', (t) async {
      final p = _Photos(d.root);
      Widget section() => ChoboMaterialApp(locale: const Locale('en'), home: Scaffold(body: ListView(children: [PhotosSection(p: p)])));
      await t.pumpWidget(section());
      await t.runAsync(() async {});
      await t.pumpAndSettle();
      expect(find.text('Photos on this phone: 0 (0 B)'), findsOneWidget);
      _scan(d.root, '20261212T100000Z-abababab'); // the copy landed, still enabled
      await t.pumpWidget(section()); // the app notified: Settings rebuilds
      await t.runAsync(() async {});
      await t.pumpAndSettle();
      expect(find.text('Photos on this phone: 1 (70 B)'), findsOneWidget);
    });

    testWidgets('Delete all photos: the sheet shows count and size; cancel changes nothing; confirm deletes', (t) async {
      final a = _scan(d.root, '20261212T100000Z-dddddddd');
      _scan(d.root, '20261212T100100Z-eeeeeeee');
      final p = await open(t);
      expect(find.text('Photos on this phone: 2 (140 B)'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('photos_delete')));
      await t.runAsync(() async {});
      await t.pumpAndSettle();
      expect(find.text('Delete all 2 photos?'), findsOneWidget);
      expect(find.textContaining('140 B will be freed'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('photos_delete_cancel')));
      await t.pumpAndSettle();
      expect(p.removeCalls, 0);
      expect(photoOf(a.path), isNotNull);
      await t.tap(find.byKey(const ValueKey('photos_delete')));
      await t.runAsync(() async {});
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('photos_delete_confirm')));
      // the delete runs real file IO (the progress bar animates meanwhile): let it finish
      for (var i = 0; i < 20 && photoOf(a.path) != null; i++) {
        await t.pump(const Duration(milliseconds: 50));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      expect(p.removeCalls, 1);
      expect(photoOf(a.path), isNull);
      expect(_names(a), containsAll(['meta.json', 'result.json', 'ocr-ppocr.json', 'final.json']));
    });
  });

  group('review screen', () {
    Processed scanned(Directory dir) => Processed('/nonexistent/r.png', datasetDir: dir.path)
      ..ocr = (jsonDecode(File('${dir.path}/ocr-ppocr.json').readAsStringSync()) as Map).cast<String, Object?>()
      ..classifierItems = ['food']
      ..category = 'food'
      ..result = {
        'decision': 'accept',
        'date_iso': '2026-12-10',
        'reasons': [],
        'receipt': {
          'merchant': 'Burger',
          'total': 810,
          'items': [
            {'name': 'BURGER', 'amount': 810, 'tax_rate': 8}
          ],
        },
      };

    Future<void> openReview(WidgetTester t, Processed it) async {
      t.view.physicalSize = const Size(800, 2400);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: CorrectionPage(item: it, useBookStore: false, writeFinal: (_, _) async {})));
      await t.pumpAndSettle();
    }

    /// Delete photo lives on the whole receipt (the strip's "Whole receipt"); it goes back to the review to ask.
    Future<void> deletePhoto(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('strip_whole')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('receipt_delete_photo')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('receipt_delete_photo')));
      await t.pumpAndSettle();
    }

    testWidgets('photo kept: the photo control; after Delete all photos: the drawing only', (t) async {
      final dir = _scan(d.root, '20261212T100000Z-ffffffff');
      await openReview(t, scanned(dir));
      expect(find.byKey(const ValueKey('receipt_mode')), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt_photo_image')), findsOneWidget); // the photo by default when kept
      await t.runAsync(() => removeAllPhotosIn(d.root));
      await t.pumpWidget(const SizedBox());
      await openReview(t, scanned(dir));
      expect(find.byKey(const ValueKey('receipt_view')), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt_mode')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('receipt_view')), matching: find.byKey(const ValueKey('receipt_canvas'))), findsOneWidget);
    });

    testWidgets('Delete photo on the review screen: confirm required; the scan stays', (t) async {
      final dir = _scan(d.root, '20261212T100000Z-abababab');
      await openReview(t, scanned(dir));
      await deletePhoto(t);
      await t.tap(find.byKey(const ValueKey('photo_delete_cancel')));
      await t.pumpAndSettle();
      expect(photoOf(dir.path), isNotNull);
      await deletePhoto(t);
      await t.tap(find.byKey(const ValueKey('photo_delete_confirm')));
      await t.runAsync(() async => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(photoOf(dir.path), isNull);
      expect(_names(dir), containsAll(['meta.json', 'result.json', 'ocr-ppocr.json', 'final.json']));
      expect(find.byKey(const ValueKey('receipt_mode')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('receipt_view')), matching: find.byKey(const ValueKey('receipt_canvas'))), findsOneWidget);
    });
  });
}
