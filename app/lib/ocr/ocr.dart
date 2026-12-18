import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// On-device OCR behind one platform channel (docs/platform-contract.md).
/// Engines: "ppocr" (PP-OCRv6 small det + small rec, ONNX Runtime) on Android and iOS;
/// "vision" (Apple Vision) on iOS only. The core's chobo_ocr is not implemented yet, so each
/// platform runs its own port until OCR moves into the core.
class Ocr {
  static const _ch = MethodChannel('chobo/ocr');
  static const modelFiles = [
    'PP-OCRv6_small_det.onnx',
    'PP-OCRv6_small_rec.onnx',
    'PP-OCRv6_small_rec.chars.txt',
    'PP-LCNet_x1_0_doc_ori.onnx',
    'PP-LCNet_x0_25_textline_ori.onnx',
  ];

  /// Copies the bundled PP-OCR models out of the app bundle once (ORT loads files) and opens
  /// the engines. Returns {ok, engines: [..], models?}.
  static Future<Map<String, Object?>> init(Directory dir, {int threads = 4}) async {
    await dir.create(recursive: true);
    for (final f in modelFiles) {
      final file = File('${dir.path}/$f');
      final data = await rootBundle.load('assets/ocr/$f');
      if (!await file.exists() || await file.length() != data.lengthInBytes) {
        await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      }
    }
    final r = await _ch.invokeMethod<Map<Object?, Object?>>('init', {'modelDir': dir.path, 'threads': threads});
    return (r ?? {}).map((k, v) => MapEntry('$k', v));
  }

  /// {engine, ms, image_size: [w, h], lines: [{text, box: [x0, y0, x1, y1], conf, ...}], detail}
  /// [straighten] false: the native side must not straighten a tilted receipt (build flag CHOBO_STRAIGHTEN).
  static Future<Map<String, Object?>> ocr(String imagePath, {String engine = 'ppocr', bool straighten = true}) async {
    final r = await _ch.invokeMethod<String>('ocr', {'path': imagePath, 'engine': engine, 'straighten': straighten});
    return jsonDecode(r!) as Map<String, Object?>;
  }
}
