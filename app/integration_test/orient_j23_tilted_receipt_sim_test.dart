// Journey 23: a receipt photographed 35 deg off level (iOS ppocr straightening, 2026-12-13), iOS simulator, real
// core, real model and the real PP-OCR (tools/orient-sim.sh j23). Synthetic receipts from
// tools/orient_synth_receipts.py (integration_test/assets/orient: j23_upright, j23_tilt35; invented shop, ¥819).
// Data set on, "Keep receipt photos" on (the default):
//  - both are chosen at once; the tilted one comes back `straightened` (angle about -35: the lines rose to the
//    right), the upright one does not;
//  - the tilted one reads the same lines as the upright one (whitespace, full-width forms and small kana folded;
//    the raw comparison is logged);
//  - the kept photo IS the straightened image: its pixel size is the OCR's image_size, every box lies inside it,
//    the data-set folder holds one original.jpg; the scan date still comes from the photo's EXIF (2026-07-14);
//  - the review screen draws the receipt from those lines (receipt_canvas, a line per OCR line) and the Photo
//    toggle shows the straightened photo with its boxes; screenshots of both;
//  - Save: the book row is ¥819 on 2026-07-14;
//  - TIMING lines: the straightening cost (straighten + doc_ori2 + det2 + JPEG) at 35 deg, and the OCR at 0 deg.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const orientImages = String.fromEnvironment('CHOBO_ORIENT_IMAGES');

Future<String> copyOrient(String n, String as) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/orient')..createSync(recursive: true);
  return File('$orientImages/$n.jpg').copySync('${tmp.path}/$as').path;
}

/// The OCR line texts with whitespace removed and full-width ASCII / yen folded (a light NFKC).
List<String> normLines(Map<String, Object?>? ocr) => [
      for (final l in (ocr?['lines'] as List?) ?? const [])
        String.fromCharCodes('${(l as Map)['text']}'.runes.map((c) => c >= 0xFF01 && c <= 0xFF5E ? c - 0xFEE0 : (c == 0xFFE5 ? 0xA5 : c)))
            .replaceAll(RegExp(r'\s+'), '')
    ].where((s) => s.isNotEmpty).toList();

/// Small kana folded to full size (ぁぃぅぇぉっゃゅょゎ, ァィゥェォッャュョヮ, ヵヶ): PP-OCR reads a small ュ as ユ on
/// one image and not on another (j23 v8b, the rotation set), so the line comparison also runs folded.
const _smallKana = {
  0x3041, 0x3043, 0x3045, 0x3047, 0x3049, 0x3063, 0x3083, 0x3085, 0x3087, 0x308E, //
  0x30A1, 0x30A3, 0x30A5, 0x30A7, 0x30A9, 0x30C3, 0x30E3, 0x30E5, 0x30E7, 0x30EE,
};
String foldSmallKana(String s) =>
    String.fromCharCodes(s.runes.map((c) => _smallKana.contains(c) ? c + 1 : (c == 0x30F5 ? 0x30AB : (c == 0x30F6 ? 0x30B1 : c))));

Map<String, Object?> mapOf(Object? o) => o is Map ? o.cast<String, Object?>() : const {};

Future<(int, int)> pixelSize(String path) async {
  final codec = await ui.instantiateImageCodec(File(path).readAsBytesSync());
  final f = await codec.getNextFrame();
  return (f.image.width, f.image.height);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_J23';

  testWidgets('journey 23: a tilted receipt is read straightened and kept straightened', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'j23');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-07');
    await wipeAll(t, m);
    if (!m.keepPhotos) await m.setKeepPhotos(true);
    check(m.env.datasetOn && m.keepPhotos && m.activeOcrEngine == 'ppocr', 'data set on, keep photos on, ppocr');
    final read = await pickAndRead(t, m, src, [await copyOrient('j23_upright', 'j23-upright.jpg'), await copyOrient('j23_tilt35', 'j23-tilt35.jpg')]);
    final up = read[0], tilt = read[1];

    // ---- OCR: straightened or not, and the same lines
    final st = mapOf(tilt.ocr?['straightened']);
    final angle = (st['angle_deg'] as num?)?.toDouble();
    final timing = mapOf(mapOf(tilt.ocr?['detail'])['timing_ms']), upTiming = mapOf(mapOf(up.ocr?['detail'])['timing_ms']);
    log('TIMING tilt35 straightened=${st.isNotEmpty} angle=$angle added_ms=${st['added_ms']} ocr_ms=${tilt.ocr?['ms']} '
        'straighten=${timing['straighten']} doc_ori2=${timing['doc_ori2']} det2=${timing['det2']} jpeg=${timing['straight_jpeg']} '
        'det=${timing['det']} rec=${timing['rec']} | upright ocr_ms=${up.ocr?['ms']} det=${upTiming['det']} rec=${upTiming['rec']} '
        'line_axis=${mapOf(mapOf(up.ocr?['detail'])['preprocess'])['line_axis_deg']}');
    check(up.ocr?['straightened'] == null, 'the upright receipt is not straightened');
    check(angle != null && (angle + 35).abs() < 2, 'the tilted receipt is straightened by about -35 deg (got $angle)');
    final want = normLines(up.ocr), got = normLines(tilt.ocr);
    log('LINES upright ${jsonEncode(want)}');
    log('LINES tilt35  ${jsonEncode(got)}');
    check(want.length >= 10, 'the upright receipt reads at least 10 lines (${want.length})');
    final raw = listEquals(got, want);
    final folded = listEquals([for (final l in got) foldSmallKana(l)], [for (final l in want) foldSmallKana(l)]);
    final rawDiff = [for (var i = 0; i < got.length && i < want.length; i++) if (got[i] != want[i]) '${want[i]} -> ${got[i]}'];
    log('LINES raw_equal=$raw small_kana_folded_equal=$folded raw_diff=${jsonEncode(rawDiff)} lengths ${want.length}/${got.length}');
    check(folded, 'the tilted receipt reads the same lines as the upright one (small kana folded; raw equal: $raw)');

    // ---- the kept photo is the straightened image the boxes refer to
    final photos = photosIn(tilt.datasetDir);
    check(photos.length == 1 && photos.single == 'original.jpg', 'one photo in the scan folder: original.jpg ($photos)');
    final photo = photoOf(tilt.datasetDir);
    final size = (tilt.ocr?['image_size'] as List?)?.cast<num>();
    if (photo != null && size != null) {
      final (w, h) = await pixelSize(photo.path);
      log('photo ${w}x$h ocr image_size $size straightened image_size ${st['image_size']}');
      check(w == size[0] && h == size[1], 'the kept photo has the OCR image size (${w}x$h vs $size)');
      final boxes = [for (final l in (tilt.ocr?['lines'] as List?) ?? const []) ((l as Map)['box'] as List).cast<num>()];
      check(boxes.isNotEmpty && boxes.every((b) => b[0] >= 0 && b[1] >= 0 && b[2] <= w + 1 && b[3] <= h + 1), 'every box lies inside the kept photo');
    } else {
      check(false, 'the kept photo and the OCR image size exist');
    }
    check(tilt.scanDate == '2026-07-14' && tilt.scanDateSource == 'exif', "the scan date is the photo's EXIF date (${tilt.scanDate} ${tilt.scanDateSource})");
    final native = Directory('${Directory.systemTemp.path}/chobo-ocr');
    check(!native.existsSync() || native.listSync().isEmpty, "the OCR's straightened file was adopted and deleted");

    // ---- the drawn receipt and the photo toggle
    await openReview(t, tilt);
    await waitFor(t, () => has('receipt_view'), 'the receipt view', seconds: 30, must: false);
    await reveal(t, 'receipt_view');
    await tapKey(t, 'receipt_mode_text', settleMs: 1200); // the strip starts on the kept photo: the drawing is one tap away
    await idle(t, 800);
    final layout = ReceiptLayout.fromOcr(tilt.ocr);
    check(has('receipt_drawn') && has('receipt_canvas'), 'the review screen draws the receipt');
    check(layout != null && layout.lines.length == ((tilt.ocr?['lines'] as List?)?.length ?? -1), 'a drawn line per read line');
    await shot(t, '01-drawn');
    await reveal(t, 'receipt_mode');
    await tapKey(t, 'receipt_mode_photo', settleMs: 1500);
    check(has('receipt_photo_image') && has('receipt_photo_boxes'), 'Photo: the straightened photo with its boxes');
    await shot(t, '02-photo');
    await tapKey(t, 'receipt_mode_text', settleMs: 1200);

    // ---- Save
    final saved = await saveAndClose(t, '03-saved');
    check(saved.contains('Saved'), 'saved');
    final rows = await rowsOfItem(tilt);
    log('ROWS ${rowsText(rows)}');
    check(rows.isNotEmpty && rows.fold<num>(0, (x, r) => x + (r['amount_jpy'] as num)) == 819 && rows.first['date'] == '2026-07-14',
        'the book: ¥819 on 2026-07-14');
    check(photoOf(tilt.datasetDir) != null, 'the photo is still kept after Save');
    endRun('j23');
    expect(failures, isEmpty);
  });
}
