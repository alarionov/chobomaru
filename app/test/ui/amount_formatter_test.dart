// Thousands separators while typing (owner ruling 2026-12-13; lib/ui/amount_field.dart AmountFit.formatter): the
// digits are grouped as they are typed, the caret stays after the same digit (insert and delete in the middle and
// next to a comma; Backspace on a comma deletes the digit before it), a paste of ¥1,280 / 1280円 works, full-width
// digits become half-width, nothing happens while an IME composes. Through a real field too (the budget sheet).
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/screens/summary/budget_sheet.dart';
import 'package:chobomaru/ui/amount_field.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/summary/fakes.dart' as sumf;
import '../support/fake_category_core.dart';

/// `12|34` -> value with the caret at '|'.
TextEditingValue v(String s) {
  final i = s.indexOf('|');
  return TextEditingValue(text: s.replaceAll('|', ''), selection: TextSelection.collapsed(offset: i < 0 ? s.length : i));
}

String show(TextEditingValue x) => '${x.text.substring(0, x.selection.extentOffset)}|${x.text.substring(x.selection.extentOffset)}';

String edit(String before, String after, {bool signed = false, int decimals = 0, int maxDigits = 12}) =>
    show(AmountFit.formatter(signed: signed, decimals: decimals, maxDigits: maxDigits).formatEditUpdate(v(before), v(after)));

void main() {
  group('grouping and the caret', () {
    test('typing at the end groups the digits', () {
      expect(edit('3200|', '32000|'), '32,000|');
      expect(edit('999,999|', '9999999|'), '9,999,999|');
      expect(edit('|', '1|'), '1|');
    });

    test('insert in the middle: the caret stays after the typed digit', () {
      expect(edit('12|,345', '129|,345'), '129|,345');
      expect(edit('1|2,345', '19|2,345'), '19|2,345');
      expect(edit('1,2|34', '1,29|34'), '12,9|34');
    });

    test('insert next to a comma (either side)', () {
      expect(edit('12|,345', '125|,345'), '125|,345');
      expect(edit('12,|345', '12,9|345'), '129|,345');
      expect(edit('1,|234', '1,5|234'), '15|,234');
    });

    test('delete in the middle', () {
      expect(edit('12,3|45', '12,|45'), '1,2|45');
      expect(edit('123,4|56', '123,|56'), '12,3|56');
    });

    test('Backspace on a comma deletes the digit before it', () {
      expect(edit('12,|345', '12|345'), '1|,345');
      expect(edit('1,|234', '1|234'), '|234');
    });

    test('Delete (forward) next to a comma, and a whole selection replaced', () {
      expect(edit('12|,345', '12|345'), '12|,345', reason: 'forward Delete on a comma: nothing to delete');
      final f = AmountFit.formatter();
      final r = f.formatEditUpdate(
          const TextEditingValue(text: '1,234', selection: TextSelection(baseOffset: 0, extentOffset: 5)), v('9|'));
      expect(show(r), '9|');
    });
  });

  group('paste and full-width', () {
    test('a pasted amount with ¥, separators or 円', () {
      expect(edit('|', '¥1,280|'), '1,280|');
      expect(edit('|', '1280円|'), '1,280|');
      expect(edit('|', ' 12 800 |'), '12,800|');
    });

    test('full-width digits become half-width', () {
      expect(edit('|', '３２０００|'), '32,000|');
      expect(edit('3,200|', '3,200０|'), '32,000|');
      expect(edit('|', '１，２８０|'), '1,280|');
    });
  });

  group('options', () {
    test('signed keeps one leading minus; unsigned drops it', () {
      expect(edit('|', '-1500|', signed: true), '-1,500|');
      expect(edit('|', '－1500|', signed: true), '-1,500|');
      expect(edit('|', '-1500|'), '1,500|');
    });

    test('decimals: one point, at most that many digits after it', () {
      expect(edit('1,234|', '1,234.5|', decimals: 2), '1,234.5|');
      expect(edit('1,234.56|', '1,234.567|', decimals: 2), '1,234.56|');
      expect(edit('1234|', '1234.|'), '1,234|');
    });

    test('maxDigits caps the digits before the point', () {
      expect(edit('1,234|', '12345|', maxDigits: 4), '1,234|');
    });

    test('never while an IME composes', () {
      const composing = TextEditingValue(text: '３２', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 0, end: 2));
      expect(AmountFit.formatter().formatEditUpdate(TextEditingValue.empty, composing), composing);
    });

    test('group and parse', () {
      expect(AmountFit.group(1234567), '1,234,567');
      expect(AmountFit.group('1234.50'), '1,234.50');
      expect(AmountFit.group(-1500), '-1,500');
      expect(AmountFit.parse('1,234,567'), 1234567);
      expect(AmountFit.parse('¥ １，２８０'), 1280);
      expect(AmountFit.parse(''), isNull);
      expect(AmountFit.parse('12a'), isNull);
    });
  });

  testWidgets('a real field (the budget sheet): full-width typed, grouped on screen, saved as a number', (t) async {
    final core = FakeCategoryCore();
    t.view.physicalSize = const Size(393, 800) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(
      services: sumf.FakeServices(),
      child: ChoboMaterialApp(
        locale: const Locale('ja'),
        home: Scaffold(body: BudgetSheet(store: core.store, category: 'food', name: '食費', month: DateTime(2027, 3), current: 20000, clock: () => DateTime(2027, 3, 20))),
      ),
    ));
    await t.pumpAndSettle();
    final field = find.byKey(const ValueKey('budget-amount'));
    expect(t.widget<TextField>(field).controller!.text, '20,000', reason: 'a stored value shows grouped');
    await t.enterText(field, '３２０００');
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '32,000');
    await t.tap(find.byKey(const Key('budget-save')));
    await t.pumpAndSettle();
    expect(core.budgetRecords.single['monthly'], 32000);
  });
}
