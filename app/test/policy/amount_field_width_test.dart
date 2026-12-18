// Regression (owner's phone, 2026-12-13): an item price field showed "49" while the value was 490, the box
// was narrower than its digits. A clipped number is a wrong number on screen.
//
// The class: no amount field is narrower than its text. On a 375 pt phone at text x1.0, x1.3 and x2.0, with
// 490, 12,800 and 1,234,567, on every screen that edits an amount (review items and total, manual entry,
// Book entry edit, fixed costs, the category budget sheet, the Budgets screen), every amount field:
//   - is an AmountFit (lib/ui/amount_field.dart), the one width rule;
//   - lays its text out wider than the painted text (plus the caret) and wider than ¥1,234,567;
//   - never scrolls its text inside (a scrolled field shows only part of the number);
//   - sits inside the screen (the row wraps or the field shrinks, it is never pushed off).
// Layout errors (a row overflowing) fail the test too.
import 'package:chobomaru/app/app_model.dart' show Processed;
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/book_row.dart';
import 'package:chobomaru/screens/book/manual_entry_page.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_screens.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_store.dart';
import 'package:chobomaru/ui/amount_field.dart';
import 'package:chobomaru/screens/summary/budget_sheet.dart';
import 'package:chobomaru/screens/settings/budgets_page.dart';
import 'package:chobomaru/ui/format.dart' show yen;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/book/book_fakes.dart' as bookf;
import '../screens/scan/result_page_test.dart' as review;
import '../support/fake_category_core.dart';
import '../support/record_nav.dart' as nav;
import '../screens/summary/fakes.dart' as sumf;
import '../support/golden.dart';
import '../support/shell_fakes.dart';

const _phone = Size(375, 667);
const _scales = [1.0, 1.3, 2.0];
const _values = [490, 12800, 1234567];

Future<void> _setUp(WidgetTester t, double scale) async {
  t.view.physicalSize = _phone * 3;
  t.view.devicePixelRatio = 3;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

/// The key of the TextField / TextFormField an EditableText belongs to ('' when none).
String _fieldKey(Element e) {
  String key = '';
  e.visitAncestorElements((a) {
    final w = a.widget;
    if ((w is TextField || w is TextFormField) && w.key is ValueKey) {
      key = '${(w.key! as ValueKey).value}';
      return false;
    }
    return true;
  });
  return key;
}

bool _isAmountKey(String k) => k == 'total' || k.contains('amount');

/// Checks every amount field on screen; returns how many were checked.
int _checkAmounts(WidgetTester t, String where) {
  var n = 0;
  for (final e in find.byType(EditableText, skipOffstage: false).evaluate()) {
    final key = _fieldKey(e);
    if (!_isAmountKey(key)) continue;
    n++;
    final edit = e.widget as EditableText;
    final at = '$where $key "${edit.controller.text}"';
    expect(find.ancestor(of: find.byWidget(edit, skipOffstage: false), matching: find.byType(AmountFit, skipOffstage: false)), findsOneWidget, reason: '$at: an amount field is an AmountFit');
    final box = e.renderObject! as RenderBox;
    final scaler = edit.textScaler ?? MediaQuery.textScalerOf(e);
    final text = AmountFit.textWidth(edit.controller.text, edit.style, scaler);
    expect(box.size.width, greaterThanOrEqualTo(text + edit.cursorWidth), reason: '$at: narrower than its text');
    expect(box.size.width, greaterThanOrEqualTo(AmountFit.textWidth(AmountFit.sample, edit.style, scaler)), reason: '$at: narrower than ¥1,234,567');
    final scroll = find.descendant(of: find.byWidget(edit, skipOffstage: false), matching: find.byType(Scrollable, skipOffstage: false));
    for (final s in scroll.evaluate()) {
      final pos = (s as StatefulElement).state as ScrollableState;
      expect(pos.position.maxScrollExtent, 0, reason: '$at: the text scrolls inside the field (digits hidden)');
    }
    final r = box.localToGlobal(Offset.zero) & box.size;
    // the transformed rect (a shrunk field is smaller on screen)
    final br = box.localToGlobal(box.size.bottomRight(Offset.zero));
    expect(r.left, greaterThanOrEqualTo(0), reason: '$at: off the screen');
    expect(br.dx, lessThanOrEqualTo(_phone.width), reason: '$at: off the screen');
  }
  return n;
}

Processed _reviewItem(String fixture, List<int> amounts) {
  final p = fixtureItem(fixture);
  final r = p.result!;
  final receipt = (r['receipt'] as Map).cast<String, Object?>();
  p.result = {
    ...r,
    'receipt': {
      ...receipt,
      'items': [for (final (i, a) in amounts.indexed) {'amount': a, 'name': 'item $i', 'tax_rate': 10}],
      'total': amounts.fold<int>(0, (a, b) => a + b),
    },
  };
  return p;
}

Widget _fixedApp(Widget home) => AppScope(
      services: sumf.FakeServices(),
      child: MaterialApp(
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ja'),
        home: home,
      ),
    );

Future<void> _enterEach(WidgetTester t, Key key, String where) async {
  for (final v in _values) {
    await t.enterText(find.byKey(key), '$v');
    await t.pumpAndSettle();
    expect(_checkAmounts(t, '$where $v'), greaterThanOrEqualTo(1));
  }
}

void main() {
  setUpAll(loadGoldenFonts); // real glyph widths when the machine has the font (the test font draws every glyph 1 em wide)

  for (final scale in _scales) {
    for (final fixture in ['result_accept', 'result_ask']) {
      testWidgets('review ($fixture) at x$scale: item amounts 490 / 12,800 / 1,234,567 and the total fit', (t) async {
        await _setUp(t, scale);
        await t.pumpWidget(review.review(FakeApp(), _reviewItem(fixture, _values), locale: const Locale('ja')));
        await t.pumpAndSettle();
        // the record (read first): every amount whole on the screen, never cut
        final total = _values.fold<int>(0, (a, b) => a + b);
        for (final (row, v) in [('line_total', total), for (final (i, v) in _values.indexed) ('item_row_$i', v)]) {
          await nav.revealOnRecord(t, row);
          expect(find.descendant(of: find.byKey(ValueKey(row)), matching: find.text(yen(v))), findsOneWidget, reason: row);
          for (final e in find.descendant(of: find.byKey(ValueKey(row)), matching: find.text(yen(v))).evaluate()) {
            final box = e.renderObject! as RenderBox;
            final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
            expect(r.left >= 0 && r.right <= _phone.width + 0.5, isTrue, reason: 'record ${yen(v)} $r off the screen');
          }
        }
        // each line's editor: its amount field (AmountFit, full width, starting with the value, grouped)
        for (var i = 0; i < 3; i++) {
          expect(await nav.fieldText(t, 'item_amount_$i'), AmountFit.group(_values[i]));
          expect(_checkAmounts(t, 'review item $i x$scale'), 1);
          await nav.closeEditor(t);
        }
        await nav.field(t, 'total');
        expect(_checkAmounts(t, 'review total x$scale'), 1);
        await nav.closeEditor(t);
      });
    }

    testWidgets('manual entry at x$scale', (t) async {
      await _setUp(t, scale);
      await t.pumpWidget(await _manual(null));
      await t.pumpAndSettle();
      await _enterEach(t, const Key('manual-amount'), 'manual x$scale');
    });

    testWidgets('Book entry edit at x$scale', (t) async {
      await _setUp(t, scale);
      await t.pumpWidget(await _manual(1234567));
      await t.pumpAndSettle();
      expect(_checkAmounts(t, 'edit x$scale opened'), 1);
      await _enterEach(t, const Key('manual-amount'), 'edit x$scale');
    });

    testWidgets('fixed cost at x$scale', (t) async {
      await _setUp(t, scale);
      final store = sumf.FakeFixedStore(items: [
        FixedItem(id: 'f1', label: 'Rent', category: 'utilities', paymentMethod: 'card', day: 27, currency: 'JPY', amount: 1234567, from: '2027-01'),
      ]);
      await t.pumpWidget(_fixedApp(FixedCostFormScreen(store: store, id: 'f1', clock: () => DateTime(2027, 3, 20))));
      await t.pumpAndSettle();
      expect(_checkAmounts(t, 'fixed x$scale opened'), 1);
      await _enterEach(t, const Key('fixed-amount'), 'fixed x$scale');
    });

    testWidgets('category budget sheet at x$scale', (t) async {
      await _setUp(t, scale);
      final core = FakeCategoryCore();
      await t.pumpWidget(_fixedApp(Scaffold(
          body: BudgetSheet(store: core.store, category: 'food', name: '食費', month: DateTime(2027, 3), current: 1234567, clock: () => DateTime(2027, 3, 20)))));
      await t.pumpAndSettle();
      expect(_checkAmounts(t, 'budget x$scale opened'), 1);
      await _enterEach(t, const Key('budget-amount'), 'budget x$scale');
    });

    testWidgets('Budgets screen at x$scale (every row; 10,000,000 too)', (t) async {
      await _setUp(t, scale);
      final core = FakeCategoryCore();
      core.st['budgets'] = [
        for (final id in ['food', 'dining_out', 'hobbies', 'other']) {'category': id, 'monthly': 1234567, 'from': '2027-01'}
      ];
      await t.pumpWidget(_fixedApp(BudgetsPage(store: core.store, month: DateTime(2027, 3), clock: () => DateTime(2027, 3, 20))));
      await t.pumpAndSettle();
      expect(_checkAmounts(t, 'budgets x$scale opened'), greaterThanOrEqualTo(1));
      await _enterEach(t, const ValueKey('budgets-amount-food'), 'budgets x$scale');
      await t.enterText(find.byKey(const ValueKey('budgets-amount-food')), '10000000');
      await t.pumpAndSettle();
      expect(_checkAmounts(t, 'budgets x$scale 10,000,000'), greaterThanOrEqualTo(1));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a number wider than the slot is shrunk to fit, never cut', (t) async {
    await _setUp(t, 3.1);
    final c = TextEditingController(text: '123456789012345');
    addTearDown(c.dispose);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 120,
          child: AmountFit(controller: c, fill: true, child: TextField(key: const ValueKey('x_amount'), controller: c)),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final box = t.renderObject<RenderBox>(find.byType(EditableText));
    final right = box.localToGlobal(box.size.bottomRight(Offset.zero)).dx;
    expect(right, lessThanOrEqualTo(120.5)); // inside its slot
    expect(box.size.width, greaterThanOrEqualTo(AmountFit.textWidth(c.text, t.widget<EditableText>(find.byType(EditableText)).style, const TextScaler.linear(3.1))));
  });
}

/// The manual entry form; with [editAmount], the Book entry edit of a row with that amount.
Future<Widget> _manual(int? editAmount) async {
  final l = bookf.FakeLedger.load();
  final s = bookf.FakeServices();
  final rows = [for (final r in await l.rows(start: DateTime(2000), end: DateTime(2100))) BookRow(r)];
  final edit = editAmount == null ? null : BookRow({...rows.first.json, 'amount_jpy': editAmount, 'amount': editAmount});
  return bookf.bookApp(ManualEntryPage(source: l, setup: await l.setup(), services: s, rows: rows, edit: edit, now: () => DateTime(2027, 3, 20, 12, 30)),
      services: s, locale: const Locale('ja'));
}
