import 'receipt_save.dart' show ocrLinesOf;

/// True when every text line of [ocr] carries the engine's own `row` index (ppocr on Android and iOS
/// and Apple Vision all give it: PpOcr.kt / ChoboOcrKit ReadingOrder.swift `readingOrder`).
bool ocrHasRows(Map<String, Object?>? ocr) {
  final lines = [for (final l in (ocr?['lines'] as List?) ?? const []) if (l is Map && l['text'] is String) l];
  return lines.isNotEmpty && lines.every((l) => l['row'] is int);
}

/// The line mode a receipt actually used: `rows` when [joinRows] is on and the engine gave rows, else `lines`.
String ocrLineMode(Map<String, Object?>? ocr, {required bool joinRows}) =>
    joinRows && ocrHasRows(ocr) ? 'rows' : 'lines';

/// The OCR lines that go to the model for one receipt (chobo_extract, request.json, the no-AI replay).
/// The classifier and the receipt event's `ocr_lines` (the core's same-receipt key) always get the
/// per-box [ocrLinesOf]. Off: one entry per detected line, exactly [ocrLinesOf]. On (Developer "OCR: join lines
/// by row"): the lines with the same engine-given `row` joined left to right (box x0) with one space,
/// rows in row order. No geometry of our own: without the engine's `row` on every line, as off.
List<String> ocrModelLines(Map<String, Object?>? ocr, {required bool joinRows}) {
  if (ocrLineMode(ocr, joinRows: joinRows) == 'lines') return ocrLinesOf(ocr);
  final byRow = <int, List<(num, int, String)>>{};
  var i = 0;
  for (final l in (ocr!['lines'] as List)) {
    if (l is! Map || l['text'] is! String) continue;
    final box = l['box'];
    final x = box is List && box.isNotEmpty && box.first is num ? box.first as num : 0;
    byRow.putIfAbsent(l['row'] as int, () => []).add((x, i++, l['text'] as String));
  }
  final rows = byRow.keys.toList()..sort();
  return [
    for (final r in rows)
      (byRow[r]!..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2))).map((e) => e.$3).join(' ')
  ];
}
