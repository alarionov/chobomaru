// Journey 23 with straightening OFF (v9, 2026-12-13): the same synthetic receipts as orient_j23 (upright + 35 deg),
// built with --dart-define=CHOBO_STRAIGHTEN=false (lib/app/build_flags.dart kStraighten; OcrChannel.swift / PpOcr.swift
// `straighten` arg). Checks: the app runs and reads both without a crash, the tilted one is NOT straightened (no
// `straightened` in the OCR result, the kept photo is the original's size), and the OCR lines of the tilted read are
// logged next to the upright ones (LINES ...) so the host can compare them with the straighten-on run (orient_j23).
// tools/orient-sim.sh stage j23off. Synthetic images only (CHOBO_ORIENT_IMAGES).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/build_flags.dart' show kStraighten;
import 'package:chobomaru/app/receipt_photos.dart' show photoOf;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import 'v7_common.dart';
import 'sim_common.dart';

const orientImages = String.fromEnvironment('CHOBO_ORIENT_IMAGES');

Future<String> copyOrient(String n, String as) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/orient')..createSync(recursive: true);
  return File('$orientImages/$n.jpg').copySync('${tmp.path}/$as').path;
}

List<String> normLines(Map<String, Object?>? ocr) => [
      for (final l in (ocr?['lines'] as List?) ?? const [])
        String.fromCharCodes('${(l as Map)['text']}'.runes.map((c) => c >= 0xFF01 && c <= 0xFF5E ? c - 0xFEE0 : (c == 0xFFE5 ? 0xA5 : c)))
            .replaceAll(RegExp(r'\s+'), '')
    ].where((s) => s.isNotEmpty).toList();

Map<String, Object?> mapOf(Object? o) => o is Map ? o.cast<String, Object?>() : const {};

Future<(int, int)> pixelSize(String path) async {
  final codec = await ui.instantiateImageCodec(File(path).readAsBytesSync());
  final f = await codec.getNextFrame();
  return (f.image.width, f.image.height);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_J23OFF';

  testWidgets('journey 23 off: straightening off reads the tilted receipt unstraightened, no crash', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    check(!kStraighten, 'built with CHOBO_STRAIGHTEN=false');
    await ensureModelFiles(t, 'j23off');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-07');
    await wipeAll(t, m);
    if (!m.keepPhotos) await m.setKeepPhotos(true);
    check(m.activeOcrEngine == 'ppocr', 'ppocr');
    final read = await pickAndRead(t, m, src, [await copyOrient('j23_upright', 'j23-upright.jpg'), await copyOrient('j23_tilt35', 'j23-tilt35.jpg')]);
    final up = read[0], tilt = read[1];
    final timing = mapOf(mapOf(tilt.ocr?['detail'])['timing_ms']);
    log('TIMING tilt35 straightened=${tilt.ocr?['straightened'] != null} ocr_ms=${tilt.ocr?['ms']} det=${timing['det']} rec=${timing['rec']} '
        '| upright ocr_ms=${up.ocr?['ms']}');
    check(tilt.ocr?['straightened'] == null, 'the tilted receipt is NOT straightened with the switch off');
    check(up.ocr?['straightened'] == null, 'the upright receipt is not straightened');
    final want = normLines(up.ocr), got = normLines(tilt.ocr);
    log('LINES upright ${jsonEncode(want)}');
    log('LINES tilt35  ${jsonEncode(got)}');
    final same = [for (final l in got) if (want.contains(l)) l].length;
    log('LINES off: tilt35 ${got.length} lines, $same of them equal to an upright line (upright ${want.length})');
    check(want.length >= 10, 'the upright receipt reads at least 10 lines (${want.length})');
    check(tilt.finished, 'the tilted receipt finished (status ${tilt.status})');
    final photo = photoOf(tilt.datasetDir);
    final size = (tilt.ocr?['image_size'] as List?)?.cast<num>();
    if (photo != null && size != null) {
      final (w, h) = await pixelSize(photo.path);
      log('photo ${w}x$h ocr image_size $size');
      check(w == size[0] && h == size[1], 'the kept photo is the image the OCR read (${w}x$h vs $size)');
    }
    final native = Directory('${Directory.systemTemp.path}/chobo-ocr');
    check(!native.existsSync() || native.listSync().isEmpty, 'no straightened file left by the native side');
    await shot(t, '01-read');
    endRun('j23off');
    expect(failures, isEmpty);
  });
}
