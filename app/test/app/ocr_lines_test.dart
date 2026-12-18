// ocrModelLines: the OCR lines one receipt gives the core, per line mode (lib/app/ocr_lines.dart).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/ocr_lines.dart';
import 'package:chobomaru/app/receipt_save.dart' show ocrLinesOf;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixture = jsonDecode(File('test/fixtures/ocr_ppocr_synth1.json').readAsStringSync()) as Map<String, Object?>;
  // the lines the phone's app sent to chobo_extract for this photo (its request.json)
  final golden = (jsonDecode(File('test/fixtures/ocr_ppocr_synth1_lines.json').readAsStringSync()) as List).cast<String>();

  test('off: unchanged, the golden from the phone run', () {
    expect(ocrModelLines(fixture, joinRows: false), golden);
    expect(ocrModelLines(fixture, joinRows: false), ocrLinesOf(fixture));
    expect(ocrLineMode(fixture, joinRows: false), 'lines');
  });

  test('on: lines of one row joined left to right with one space, rows in row order', () {
    final ocr = {
      'lines': [
        {'text': 'B', 'box': [300, 0, 400, 10], 'row': 1},
        {'text': '¥198', 'box': [500, 20, 600, 30], 'row': 2},
        {'text': 'A', 'box': [0, 0, 100, 10], 'row': 1},
        {'text': 'shop', 'box': [10, 0, 90, 10], 'row': 0},
        {'text': '歯ブラシ', 'box': [10, 20, 90, 30], 'row': 2},
        {'text': 'M', 'box': [150, 0, 250, 10], 'row': 1},
      ]
    };
    expect(ocrModelLines(ocr, joinRows: true), ['shop', 'A M B', '歯ブラシ ¥198']);
    expect(ocrLineMode(ocr, joinRows: true), 'rows');
    expect(ocrModelLines(ocr, joinRows: false), ['B', '¥198', 'A', 'shop', '歯ブラシ', 'M']);
  });

  test('on, real ppocr output: every row once, its lines in x order', () {
    final lines = ocrModelLines(fixture, joinRows: true);
    final byRow = <int, List<Map>>{};
    for (final l in (fixture['lines'] as List).cast<Map>()) {
      byRow.putIfAbsent(l['row'] as int, () => []).add(l);
    }
    final rows = byRow.keys.toList()..sort();
    expect(lines, [
      for (final r in rows)
        ((byRow[r]!..sort((a, b) => ((a['box'] as List)[0] as int).compareTo((b['box'] as List)[0] as int)))
            .map((l) => l['text'])
            .join(' '))
    ]);
    expect(lines.length, lessThan(golden.length));
    expect(lines.join(' ').split(' ').length, golden.join(' ').split(' ').length); // no text lost or added
  });

  test('on, but a line without the engine row: as off', () {
    final ocr = {
      'lines': [
        {'text': 'a', 'box': [0, 0, 1, 1]},
        {'text': 'b', 'box': [0, 0, 1, 1], 'row': 0},
      ]
    };
    expect(ocrModelLines(ocr, joinRows: true), ['a', 'b']);
    expect(ocrLineMode(ocr, joinRows: true), 'lines');
    expect(ocrModelLines(null, joinRows: true), isEmpty);
  });
}
