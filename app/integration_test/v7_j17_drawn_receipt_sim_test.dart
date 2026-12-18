// v7 journey 17: the drawn receipt view on the review screen (lib/ui/receipt_view.dart), iOS simulator, real
// core and model (tools/v7-sim.sh j17). Synthetic j12a (integration_test/assets/v7: two items, ¥440 + ¥660).
// Data set on, "Keep receipt photos" on (the default):
//  - the review screen's photo strip (photo_strip, receipt_view) shows the kept photo first; "Read text"
//    (receipt_mode_text) shows the receipt drawn from the read text (receipt_drawn, receipt_canvas) with the
//    label "Drawn from the read text, not the photo" (receipt_drawn_label); the scan folder keeps original.*;
//  - selecting an item (opening its line editor) highlights its lines: the canvas painter's price lines are
//    the core's source line of that item (item_suspects `source.amount`, the op the screen itself calls);
//  - tapping that item's drawn price line on the strip opens the item's editor (item_amount_<n>); the whole
//    receipt page (strip_whole) shows "Line <n>: <text>" under the drawing (receipt_tapped);
//  - the Photo / Read text toggle (receipt_mode) exists and switches: Photo shows the kept image
//    (receipt_photo_image) with the same highlight boxes, Read text the drawing again; screenshots of both;
//  - Save: one book row per the receipt.
import 'dart:convert';

import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

ReceiptPainter? canvasPainter(WidgetTester t) {
  // the receipt view may be scrolled out of sight above the selected item (built, but offstage to a finder)
  final f = find.byKey(const ValueKey('receipt_canvas'), skipOffstage: false);
  if (f.evaluate().isEmpty) return null;
  final p = t.widget<CustomPaint>(f).painter;
  return p is ReceiptPainter ? p : null;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J17';

  testWidgets('journey 17: drawn receipt view, line <-> item selection, photo toggle', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j17');
    final src = ScriptedSource();
    final m = await startV7(t, src);
    await wipeAll(t, m);
    if (!m.keepPhotos) {
      log('setup: "Keep receipt photos" was left off by an earlier run: switched back on (journey 18 tests the switch)');
      await m.setKeepPhotos(true);
    }
    check(m.env.datasetOn && m.keepPhotos, 'data set on, keep photos on');
    final it = (await pickAndRead(t, m, src, [await copyV7('j12a', 'j17-j12a.jpg')])).single;
    final photos = photosIn(it.datasetDir);
    log('scan folder ${it.datasetDir?.split('/').last} photos=$photos');
    check(photos.isNotEmpty && photoOf(it.datasetDir) != null, 'the scan folder keeps the photo (original.*)');

    await openReview(t, it);
    // the receipt is the photo strip above the record; with a kept photo it starts on the photo
    await waitFor(t, () => has('receipt_view'), 'the receipt view', seconds: 30, must: false);
    await reveal(t, 'receipt_view');
    await idle(t, 800);
    check(has('photo_strip') && has('receipt_view'), 'the review screen shows the photo strip');
    check(has('receipt_mode') && has('receipt_mode_text') && has('receipt_mode_photo'), 'the Photo / Read text toggle is there');
    check(has('receipt_photo') && !has('receipt_drawn'), 'the kept photo is shown first (the strip starts on the photo)');
    await tapKey(t, 'receipt_mode_text', settleMs: 1200);
    check(has('receipt_view') && has('receipt_drawn') && has('receipt_canvas'), 'Read text: the review screen shows the drawn receipt');
    check(textOf(t, 'receipt_drawn_label') == 'Drawn from the read text, not the photo', 'label "Drawn from the read text, not the photo"');
    await shot(t, '01-drawn');

    // ---- where each item was read (the same pure core op the screen calls)
    final st = t.state<CorrectionPageState>(find.byType(CorrectionPage));
    final items = [for (final f in st.items) (f.name.text.trim(), int.tryParse(f.amount.text.trim()))];
    final rc = ((it.result?['receipt'] as Map?) ?? const {}).cast<String, Object?>();
    final s = await ReceiptStore.current()!.itemSuspects(
      receipt: {
        ...rc,
        'items': [
          for (final (n, a) in items) {'name': n, 'amount': ?a}
        ],
      },
      lines: ocrBoxLines(it.ocr),
      altOcr: it.extractAltOcr,
    );
    final layout = ReceiptLayout.fromOcr(it.ocr)!;
    log('items ${jsonEncode([for (final (n, a) in items) [n, a]])} sources '
        '${jsonEncode([for (final i in s.items) {'index': i.index, 'amount': i.amountLines, 'name': i.nameLines}])} lines=${layout.lines.length}');
    final withSrc = [for (final i in s.items) if ((i.amountLines ?? const []).isNotEmpty && layout.line(i.amountLines!.first) != null) i];
    check(items.length >= 2 && withSrc.length >= 2, 'the core found where at least two items were read');
    if (withSrc.length < 2) {
      endRun('j17');
      expect(failures, isEmpty);
      return;
    }
    final a = withSrc[0], b = withSrc[1];
    final aLine = a.amountLines!.first, bLine = b.amountLines!.first;

    // ---- selecting an item highlights its line
    await waitFor(t, () => canvasPainter(t) != null, 'canvas', seconds: 10, must: false);
    await reveal(t, 'item_amount_${a.index}'); // opens the item's line editor: the item is selected
    await idle(t, 400);
    await t.tap(find.byKey(ValueKey('item_amount_${a.index}')));
    await idle(t, 1200);
    await shot(t, '02-item-selected', keepFocus: true);
    FocusManager.instance.primaryFocus?.unfocus();
    await closeEditor(t); // the selection stays: the strip's canvas shows the item's lines
    await idle(t, 600);
    final pa = canvasPainter(t);
    log('item ${a.index} selected: price lines=${pa?.priceLines} name lines=${pa?.nameLines} (core line $aLine)');
    check(pa != null && pa.priceLines.contains(aLine), 'selecting item ${a.index} ("${items[a.index].$1}") highlights its price line $aLine');
    check(pa != null && !pa.priceLines.contains(bLine), 'the other item\'s line $bLine is not highlighted');

    // ---- tapping a drawn line selects its item (its editor opens)
    await reveal(t, 'receipt_canvas');
    await idle(t, 600);
    final canvas = find.byKey(const ValueKey('receipt_canvas'));
    final pane = find.ancestor(of: canvas, matching: find.byType(SingleChildScrollView)).first;
    final scale = t.getSize(canvas).width / layout.imageSize.width;
    Offset at() => t.getTopLeft(canvas) + layout.line(bLine)!.bounds.center * scale;
    var p = at();
    final paneRect = visibleRect(t, pane);
    if (!paneRect.contains(p)) {
      // bring the line into the pane (the drawing scrolls inside its own height)
      await t.dragFrom(paneRect.center, Offset(0, (paneRect.center.dy - p.dy).clamp(-2000.0, 2000.0)));
      await idle(t, 800);
      p = at();
    }
    log('tap line $bLine "${layout.line(bLine)!.text}" at $p (pane $paneRect, scale ${scale.toStringAsFixed(3)})');
    await t.tapAt(p);
    await idle(t, 1500);
    log('after the tap: editor=${has('line_editor')} amount field=${has('item_amount_${b.index}')}');
    check(has('line_editor') && has('item_amount_${b.index}'), 'tapping the drawn line $bLine opens item ${b.index}\'s editor (price field)');
    await shot(t, '03-line-tapped', keepFocus: true);
    FocusManager.instance.primaryFocus?.unfocus();
    await closeEditor(t);
    await idle(t, 600);
    check(canvasPainter(t)?.priceLines.contains(bLine) == true, 'the tapped item\'s line is highlighted');
    // "Line <n>: <text>" is shown under the drawing on the whole-receipt page (the strip is compact)
    await tapKey(t, 'strip_whole', settleMs: 1200);
    final tapped = textOf(t, 'receipt_tapped') ?? '';
    check(tapped.startsWith('Line ${bLine + 1}:'), 'the tapped line\'s full text is shown under the drawing (whole receipt page)');
    await tap(t, find.byType(BackButton), settleMs: 800);

    // ---- the Photo / Read text toggle
    await reveal(t, 'receipt_mode');
    await tapKey(t, 'receipt_mode_photo', settleMs: 1500);
    check(has('receipt_photo') && has('receipt_photo_image') && has('receipt_photo_boxes') && !has('receipt_drawn'), 'Photo: the kept photo is shown');
    await shot(t, '04-photo');
    await tapKey(t, 'receipt_mode_text', settleMs: 1200);
    check(has('receipt_drawn') && !has('receipt_photo') && textOf(t, 'receipt_drawn_label') == 'Drawn from the read text, not the photo',
        'Read text: the drawing again');
    await shot(t, '05-read-text');

    // ---- Save: the book row
    final saveText = await saveAndClose(t, '06-saved');
    check(saveText.contains('Saved'), 'saved');
    final rows = await rowsOfItem(it);
    log('ROWS ${rowsText(rows)}');
    check(rows.isNotEmpty && rows.fold<num>(0, (x, r) => x + (r['amount_jpy'] as num)) == 1100, 'the book: ¥1,100 for j12a');
    check(photoOf(it.datasetDir) != null, 'the photo is still kept after Save');
    await showBookAndSummary(t, '07');
    endRun('j17');
    expect(failures, isEmpty);
  });
}
