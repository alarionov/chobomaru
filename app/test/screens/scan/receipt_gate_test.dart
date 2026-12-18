// The not-a-receipt gate (receipt_gate.dart) against the real simulator OCR lines of the three synthetic
// receipts (must pass) and of the synthetic text page (must be caught); fixtures from the step 2 run.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/screens/scan/receipt_gate.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> ocrLines(String name) => [for (final l in jsonDecode(File('test/fixtures/ocr_$name.json').readAsStringSync()) as List) '$l'];

void main() {
  test('the three synthetic receipts pass', () {
    for (final n in ['synth1', 'synth3', 'synth1b']) {
      final lines = ocrLines(n);
      expect(lines.length, greaterThanOrEqualTo(kGateMinOcrLines), reason: n);
      expect(receiptGate(lines), isNull, reason: '$n: ${receiptGate(lines)?.toJson()}');
    }
  });

  test('the synthetic text page is caught: no amount', () {
    final g = receiptGate(ocrLines('text_page'));
    expect(g, isNotNull);
    expect(g!.reason, 'no_amount');
  });

  test('each rule on its own', () {
    expect(receiptGate(const [])!.reason, 'too_few_lines'); // a gradient / a photo with no text
    expect(receiptGate(const ['a', 'b', '合計 ¥500'])!.reason, 'too_few_lines');
    expect(receiptGate(const ['お店', '2026/05/28', '12:30', 'TEL 03-1234-5678', '10%'])!.reason, 'no_amount');
    expect(receiptGate(const ['お店', 'りんご ¥120', 'みかん 98円', 'ありがとう'])!.reason, 'no_total_word');
    expect(receiptGate(const ['お店', 'りんご ¥120', 'みかん 98円', '合計 ¥218']), isNull);
    // full-width digits and yen sign, a bare amount at the line end, Latin total words
    expect(receiptGate(const ['ＳＨＯＰ', 'ＴＥＡ', '￥３２０', 'ＴＯＴＡＬ ３２０']), isNull);
    expect(receiptGate(const ['SHOP', 'TEA', 'COFFEE 450', 'Total 770']), isNull);
    expect(receiptGate(const ['SHOP', 'item', 'item', 'subtotal 1,234']), isNull);
  });

  test('normalisation', () {
    expect(gateNormalize('合 計　￥１，５６９'), '合計¥1,569');
    expect(gateNormalize('Total'), 'TOTAL');
  });
}
