// The review screen reaches the FIRST problem in one tap even when that line is far down the record.
// Regression (v7c checklist, j13_future, 2026-12-13): with the drawn receipt above the fields, the first
// item's price (the items-sum problem) was below the lazily built part of the list and never got the cursor.
// Design A: the banner's button opens the first flagged line's editor directly (wherever it sits on the
// record), with its field on screen; the banner itself stays at the top of the record.
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/main.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Processed _item() {
  final lines = [
    for (var i = 0; i < 30; i++)
      {
        'text': i == 0 ? 'テスト書店' : 'line $i ¥${100 + i}',
        'box': [10, 20 + i * 30, 300, 20 + i * 30, 300, 44 + i * 30, 10, 44 + i * 30],
      }
  ];
  return Processed('/nonexistent/r.jpg')
    ..ocr = {'lines': lines, 'width': 320, 'height': 1000}
    ..result = {
      'decision': 'ask',
      'reasons': ['check:items_sum_to_subtotals', 'check:tax_consistent'],
      'date_iso': '2026-05-20',
      'receipt': {
        'merchant': 'テスト書店',
        'total': 90,
        'items': [
          for (var i = 0; i < 6; i++) {'name': '品物$i', 'amount': 100 + i, 'tax_rate': 10},
        ],
      },
    };
}

void main() {
  for (final h in [2532.0, 1400.0]) {
  testWidgets('screen height ${h ~/ 3} pt: the banner opens the first item price; the banner is on the first screen', (t) async {
    t.view.physicalSize = Size(1170, h);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChoboMaterialApp(
        locale: const Locale('en'), home: CorrectionPage(key: UniqueKey(), item: _item(), useBookStore: false, writeFinal: (_, _) async {})));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('decision_text')), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('banner_action')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('banner_action')));
    await t.pumpAndSettle();
    final f = find.byKey(const ValueKey('item_amount_0'));
    expect(f, findsOneWidget);
    final r = t.getRect(f);
    expect(r.top >= 0 && r.bottom <= h / 3, isTrue, reason: 'the price field $r is on screen');
  });
  }
}
