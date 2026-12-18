// "Not a receipt", decided by code after OCR and BEFORE any model call (docs/platform-contract.md
// section 4b). Pure Dart; every threshold is a named constant here and nowhere else.

/// Fewer non-empty OCR lines than this: not a receipt (a receipt has a shop, items, a total, a date;
/// the shortest synthetic receipt, a taxi slip, has 20 lines; a photo of a room or a gradient has 0-3).
const kGateMinOcrLines = 4;

/// An amount on a line (after [gateNormalize]): a yen sign before a digit, a digit before 円, a
/// comma-grouped number (1,569), or a line ending in a 2-7 digit number that is not part of a date,
/// a time, a phone number or a percentage (e.g. "合計1569").
final kGateAmountPattern = RegExp(r'[¥\\]-?\d|\d円|\d{1,3}(,\d{3})+|(^|[^\d:./%-])\d{2,7}$');

/// Total-like words (after [gateNormalize], so case-free and half-width). "計" alone covers 合計 / 小計 /
/// 総計 / 現計 / お会計; 料金 / 運賃 cover taxi and parking slips; お預り / お釣り cover cash lines.
const kGateTotalWords = [
  '計', 'お預', '預り', '預かり', 'お釣', 'おつり', '釣銭', '料金', '運賃', '金額', '代金', '領収', '税込', 'ご請求',
  'TOTAL', 'SUBTOTAL', 'AMOUNT', 'CASH', 'CHANGE', 'DUE',
];

/// Why the gate says "not a receipt": too_few_lines | no_amount | no_total_word.
class GateResult {
  const GateResult(this.reason, {required this.lines, required this.amountLines, required this.totalLines});
  final String reason;
  final int lines, amountLines, totalLines;

  Map<String, Object?> toJson() => {
        'reason': reason,
        'lines': lines,
        'amount_lines': amountLines,
        'total_word_lines': totalLines,
        'min_lines': kGateMinOcrLines,
      };
}

/// Full-width ASCII and the ideographic space to half-width, ￥ to ¥, whitespace removed, upper case.
String gateNormalize(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0xFF01 && r <= 0xFF5E) {
      b.writeCharCode(r - 0xFEE0);
    } else if (r == 0xFFE5) {
      b.write('¥');
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString().replaceAll(RegExp(r'\s+'), '').toUpperCase();
}

/// Null when [lines] (OCR line texts) look like a receipt, else the reason it is not one. The rules run
/// in this order: too few lines, no amount on any line, no total-like word on any line.
GateResult? receiptGate(List<String> lines) {
  final norm = [for (final l in lines) gateNormalize(l)].where((l) => l.isNotEmpty).toList();
  final amount = norm.where(kGateAmountPattern.hasMatch).length;
  final total = norm.where((l) => kGateTotalWords.any(l.contains)).length;
  GateResult r(String why) => GateResult(why, lines: norm.length, amountLines: amount, totalLines: total);
  if (norm.length < kGateMinOcrLines) return r('too_few_lines');
  if (amount == 0) return r('no_amount');
  if (total == 0) return r('no_total_word');
  return null;
}
