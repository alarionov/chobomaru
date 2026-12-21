// ReceiptView (lib/ui/receipt_view.dart): the receipt drawn from the read text (lines + boxes + image size),
// and the photo with the same highlight boxes. Goldens (test/ui/goldens/, the test font: layout, not glyphs):
// the synth1 fixture, a rotated / tilted box, a long line, overlapping boxes, tiny boxes, the price and name
// highlight on the drawing and on the photo. Widget tests: the photo control only when a photo exists, the
// label always on the drawing, a tap selects, a list selection highlights.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> _fixture(String name) => (jsonDecode(File('test/fixtures/$name').readAsStringSync()) as Map).cast<String, Object?>();


/// One synthetic line: an axis-aligned box, or a poly when given.
Map<String, Object?> _line(String text, List<num> box, {List<List<num>>? poly}) => {'text': text, 'box': box, 'poly': ?poly};

/// A poly for a box of [w] x [h] at ([x], [y]) turned by [deg] around its top-left corner.
List<List<num>> _turned(double x, double y, double w, double h, double deg) {
  final a = deg * math.pi / 180, c = math.cos(a), s = math.sin(a);
  Offset rot(Offset p) => Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c);
  final o = Offset(x, y);
  return [for (final p in [o, o + rot(Offset(w, 0)), o + rot(Offset(w, h)), o + rot(Offset(0, h))]) [p.dx, p.dy]];
}

Widget _app(Widget child, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) => ChoboMaterialApp(
      locale: locale,
      themeMode: mode,
      home: Scaffold(body: Padding(padding: const EdgeInsets.all(12), child: SingleChildScrollView(child: child))),
    );

Future<void> _size(WidgetTester t, Size s) async {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

ReceiptPainter _painter(WidgetTester t, String key) => t.widget<CustomPaint>(find.byKey(ValueKey(key))).painter! as ReceiptPainter;

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  final synth1 = ReceiptLayout.fromOcr(_fixture('ocr_ppocr_synth1.json'))!;

  test('the layout reads lines, polys, boxes and the image size; indexes count the text lines only', () {
    expect(synth1.imageSize, const Size(2297, 4007));
    expect(synth1.lines.length, 43);
    final names = (jsonDecode(File('test/fixtures/ocr_ppocr_synth1_lines.json').readAsStringSync()) as List).cast<String>();
    expect([for (final l in synth1.lines) l.text], names);
    expect(synth1.lines.first.angle, lessThan(0)); // the poly's top edge rises: drawn along it
    final noSize = ReceiptLayout.fromOcr({
      'lines': [
        {'text': 'a', 'box': [10, 10, 110, 30]},
        {'no_text': true},
        {'text': 'b', 'box': [10, 40, 60, 60]},
      ]
    })!;
    expect(noSize.imageSize, const Size(120, 70)); // the lines' extent with the same margin
    expect([for (final l in noSize.lines) l.index], [0, 1]);
    expect(ReceiptLayout.fromOcr({'lines': []}), isNull);
  });

  test('a long line is scaled down to the box, then cut with an ellipsis at the minimum size', () {
    final layout = ReceiptLayout.fromOcr({
      'image_size': [400, 200],
      'lines': [
        _line('ABCDEFGHIJKLMNOPQRST', [10, 10, 210, 40]), // scaled
        _line('A very long line that cannot fit in a small box at all', [10, 60, 70, 90]), // ellipsis
      ]
    })!;
    final p = ReceiptPainter(layout: layout, scale: 1, colors: ReceiptColors.of(const ColorScheme.light()), drawText: true);
    final (a, cutA) = p.fit(layout.lines[0]);
    expect(cutA, isFalse);
    expect(a.width, lessThanOrEqualTo(200.5));
    final (b, cutB) = p.fit(layout.lines[1]);
    expect(cutB, isTrue);
    expect(b.didExceedMaxLines, isTrue);
    expect(b.width, lessThanOrEqualTo(60.5));
  });

  test('the highlighted lines are painted last (on top), the others in line order', () {
    final layout = ReceiptLayout.fromOcr({
      'image_size': [300, 200],
      'lines': [for (var i = 0; i < 4; i++) _line('L$i', [10, 10 + i * 5, 200, 40 + i * 5])],
    })!;
    final p = ReceiptPainter(layout: layout, scale: 1, colors: ReceiptColors.of(const ColorScheme.light()), drawText: true, priceLines: {0}, nameLines: {2});
    expect([for (final l in p.ordered) l.index], [1, 3, 2, 0]);
  });

  // The PNGs were recorded on Windows; the test renderer's pixels differ slightly on other hosts (macOS: about 4 %).
  group('goldens', skip: Platform.isWindows ? null : 'goldens recorded on Windows: pixel output differs on this host', () {
    Future<void> shot(WidgetTester t, String name, Widget view, {Size size = const Size(420, 900), Future<void> Function()? before}) async {
      await _size(t, size);
      await t.pumpWidget(_app(RepaintBoundary(key: const ValueKey('shot'), child: view)));
      if (before != null) await before();
      await t.pumpAndSettle();
      await expectLater(find.byKey(const ValueKey('shot')), matchesGoldenFile('goldens/receipt_$name.png'));
    }

    testWidgets('synth1 fixture', (t) async {
      await shot(t, 'synth1', ReceiptView(layout: synth1));
    });

    testWidgets('highlighted price and name (synth1: 歯ブラシ ¥198)', (t) async {
      final sel = ReceiptSelection()..select(const ReceiptTarget.item(0));
      await shot(
          t,
          'highlight',
          ReceiptView(
            layout: synth1,
            selection: sel,
            marks: const ReceiptMarks(items: {
              0: ItemSource(amount: [7], name: [6]),
              1: ItemSource(amount: [9], name: [8], marked: true),
            }, removed: [
              ItemSource(amount: [13], name: [12], removed: true)
            ], fields: {
              ReceiptField.total: [23],
              ReceiptField.date: [5],
            }),
          ));
    });

    testWidgets('a rotated and a tilted box', (t) async {
      final layout = ReceiptLayout.fromOcr({
        'image_size': [400, 400],
        'lines': [
          _line('TILTED 12 DEG', [0, 0, 0, 0], poly: _turned(40, 60, 260, 36, 12)),
          _line('UPRIGHT', [40, 200, 300, 236]),
          _line('ROTATED 90', [0, 0, 0, 0], poly: _turned(360, 60, 240, 30, 90)),
          _line('BOX ONLY', [40, 300, 200, 330]), // no poly: the box
        ],
      })!;
      await shot(t, 'rotated', ReceiptView(layout: layout, selection: ReceiptSelection()..select(const ReceiptTarget.item(0)),
          marks: const ReceiptMarks(items: {0: ItemSource(amount: [0], name: [2])})), size: const Size(420, 560));
    });

    testWidgets('a long line: scaled to the box, ellipsis last', (t) async {
      final layout = ReceiptLayout.fromOcr({
        'image_size': [400, 300],
        'lines': [
          _line('SHORT', [20, 20, 380, 60]),
          _line('A MUCH LONGER LINE OF TEXT SCALED DOWN', [20, 90, 380, 130]),
          _line('A VERY VERY LONG LINE THAT IS CUT WITH AN ELLIPSIS AT THE END', [20, 160, 140, 200]),
        ],
      })!;
      await shot(t, 'long', ReceiptView(layout: layout), size: const Size(420, 460));
    });

    testWidgets('overlapping boxes: stable order, the highlighted one on top', (t) async {
      final layout = ReceiptLayout.fromOcr({
        'image_size': [400, 260],
        'lines': [
          _line('FIRST OVERLAP', [20, 40, 300, 90]),
          _line('SECOND 1,234', [60, 60, 380, 110]),
          _line('THIRD', [40, 75, 200, 125]),
        ],
      })!;
      await shot(t, 'overlap', ReceiptView(layout: layout, selection: ReceiptSelection()..select(const ReceiptTarget.item(0)),
          marks: const ReceiptMarks(items: {0: ItemSource(amount: [1], name: [0])})), size: const Size(420, 420));
    });

    testWidgets('tiny boxes: the minimum size, the full text under the drawing when tapped', (t) async {
      final layout = ReceiptLayout.fromOcr({
        'image_size': [2000, 1200],
        'lines': [
          _line('NORMAL LINE', [100, 100, 1900, 260]),
          _line('tiny text', [100, 400, 260, 420]),
          _line('small print at the bottom of the receipt', [100, 600, 700, 625]),
        ],
      })!;
      await shot(t, 'tiny', ReceiptView(layout: layout), size: const Size(420, 420), before: () async {
        final p = _painter(t, 'receipt_canvas');
        await t.tapAt(t.getTopLeft(find.byKey(const ValueKey('receipt_canvas'))) + Offset(180 * p.scale, 410 * p.scale));
      });
      expect(find.text(_en.receiptTappedLine(2, 'tiny text')), findsOneWidget);
    });

    testWidgets('the photo with the same highlight boxes', (t) async {
      final dir = Directory.systemTemp.createTempSync('chobo_rv');
      addTearDown(() => dir.deleteSync(recursive: true));
      final photo = File('${dir.path}/original.png')..writeAsBytesSync(await _png(t, 400, 300));
      final layout = ReceiptLayout.fromOcr({
        'image_size': [400, 300],
        'lines': [
          _line('BURGER', [20, 40, 200, 80]),
          _line('810', [260, 40, 380, 80]),
          _line('TOTAL', [20, 200, 200, 240]),
        ],
      })!;
      final sel = ReceiptSelection()..select(const ReceiptTarget.item(0));
      final marks = const ReceiptMarks(items: {0: ItemSource(amount: [1], name: [0])}, fields: {ReceiptField.total: [2]});
      await _decode(t, photo); // into the image cache before the Image widget asks for it
      await shot(t, 'photo', ReceiptView(layout: layout, selection: sel, marks: marks, photo: photo), size: const Size(420, 460), before: () async {
        await t.tap(find.byKey(const ValueKey('receipt_mode_photo')));
      });
      // the same spots as on the drawing
      final p = _painter(t, 'receipt_photo_boxes');
      expect(p.priceLines, {1});
      expect(p.nameLines, {0});
    });

    testWidgets('wide: drawing and photo side by side', (t) async {
      final dir = Directory.systemTemp.createTempSync('chobo_rv');
      addTearDown(() => dir.deleteSync(recursive: true));
      final photo = File('${dir.path}/original.png')..writeAsBytesSync(await _png(t, 400, 300));
      final layout = ReceiptLayout.fromOcr({
        'image_size': [400, 300],
        'lines': [_line('BURGER', [20, 40, 200, 80]), _line('810', [260, 40, 380, 80])],
      })!;
      await _decode(t, photo); // before the Image widget starts its own load in the test zone
      await shot(t, 'wide', ReceiptView(layout: layout, photo: photo, selection: ReceiptSelection()..select(const ReceiptTarget.item(0)),
          marks: const ReceiptMarks(items: {0: ItemSource(amount: [1], name: [0])})), size: const Size(900, 420));
      expect(find.byKey(const ValueKey('receipt_mode')), findsNothing); // both shown: no toggle
      expect(find.byKey(const ValueKey('receipt_drawn')), findsOneWidget);
      expect(find.byKey(const ValueKey('receipt_photo')), findsOneWidget);
    });
  });

  testWidgets('no photo: no photo control at all; the label is on the drawing (en and ja)', (t) async {
    await _size(t, const Size(420, 900));
    await t.pumpWidget(_app(ReceiptView(layout: synth1)));
    expect(find.byKey(const ValueKey('receipt_mode')), findsNothing);
    expect(find.byKey(const ValueKey('receipt_photo')), findsNothing);
    expect(find.byKey(const ValueKey('receipt_delete_photo')), findsNothing);
    expect(find.text('Drawn from the read text, not the photo'), findsOneWidget);
    await t.pumpWidget(_app(ReceiptView(layout: synth1), locale: const Locale('ja')));
    await t.pumpAndSettle();
    expect(find.text(lookupAppLocalizations(const Locale('ja')).receiptDrawnLabel), findsOneWidget);
  });

  testWidgets('a photo: the toggle is there, the drawing first, the label stays on the drawing', (t) async {
    final dir = Directory.systemTemp.createTempSync('chobo_rv');
    addTearDown(() => dir.deleteSync(recursive: true));
    final photo = File('${dir.path}/original.png')..writeAsBytesSync(await _png(t, 40, 30));
    await _size(t, const Size(420, 900));
    var deleted = 0;
    await t.pumpWidget(_app(ReceiptView(layout: synth1, photo: photo, onDeletePhoto: () => deleted++)));
    expect(find.byKey(const ValueKey('receipt_mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt_drawn_label')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('receipt_mode_photo')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('receipt_photo_image')), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt_drawn')), findsNothing);
    await t.tap(find.byKey(const ValueKey('receipt_delete_photo')));
    expect(deleted, 1);
  });

  testWidgets('a tapped line selects its item; selecting an item highlights its lines', (t) async {
    await _size(t, const Size(420, 900));
    final sel = ReceiptSelection();
    const marks = ReceiptMarks(items: {0: ItemSource(amount: [7], name: [6]), 1: ItemSource(amount: [9], name: [8])});
    await t.pumpWidget(_app(ReceiptView(layout: synth1, selection: sel, marks: marks)));
    final p = _painter(t, 'receipt_canvas');
    final line = synth1.line(9)!.bounds.center; // ¥165 (item 1's price)
    await t.tapAt(t.getTopLeft(find.byKey(const ValueKey('receipt_canvas'))) + line * p.scale);
    await t.pump();
    expect(sel.target, const ReceiptTarget.item(1));
    expect(sel.fromView, isTrue);
    expect(sel.line, 9);
    expect(_painter(t, 'receipt_canvas').priceLines, {9});
    sel.select(const ReceiptTarget.item(0)); // from the list
    await t.pumpAndSettle();
    expect(_painter(t, 'receipt_canvas').priceLines, {7});
    expect(_painter(t, 'receipt_canvas').nameLines, {6});
    expect(_en.receiptDrawnLabel, 'Drawn from the read text, not the photo');
  });
}

/// Resolves [f] into the image cache with real IO (an Image widget then finds it there).
Future<void> _decode(WidgetTester t, File f) async {
  await t.runAsync(() async {
    final done = Completer<void>();
    final stream = FileImage(f).resolve(ImageConfiguration.empty);
    late final ImageStreamListener l;
    l = ImageStreamListener((_, _) {
      if (!done.isCompleted) done.complete();
      stream.removeListener(l);
    }, onError: (e, _) {
      if (!done.isCompleted) done.completeError(e);
    });
    stream.addListener(l);
    await done.future.timeout(const Duration(seconds: 10));
  });
}

/// A plain PNG of [w] x [h] (light grey with a dark band), made by the engine.
Future<List<int>> _png(WidgetTester t, int w, int h) async {
  return (await t.runAsync(() async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFFDDDDDD));
    c.drawRect(Rect.fromLTWH(0, h * 0.4, w.toDouble(), h * 0.1), Paint()..color = const Color(0xFF555555));
    final img = await rec.endRecording().toImage(w, h);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }))!;
}
