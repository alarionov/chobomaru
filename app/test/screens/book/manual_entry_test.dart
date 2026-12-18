import 'package:chobomaru/screens/book/book_row.dart';
import 'package:chobomaru/screens/book/manual_entry_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/golden.dart';
import 'book_fakes.dart';

Future<Widget> form(FakeLedger l, FakeServices s, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) async {
  final rows = [for (final r in await l.rows(start: DateTime(2000), end: DateTime(2100))) BookRow(r)];
  return bookApp(ManualEntryPage(source: l, setup: await l.setup(), services: s, rows: rows, now: () => DateTime(2027, 3, 20, 12, 30)),
      services: s, locale: locale, mode: mode);
}

Future<void> pickCategory(WidgetTester t) async {
  await t.tap(find.byKey(const Key('manual-category')));
  await t.pumpAndSettle();
  await t.tap(find.text('食費').last);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('empty amount is rejected only on save', (t) async {
    final l = FakeLedger.load();
    await t.pumpWidget(await form(l, FakeServices()));
    await t.pumpAndSettle();
    expect(find.text('Enter an amount.'), findsNothing); // nothing while typing / idle
    final tf = t.widget<TextField>(find.byKey(const Key('manual-amount')));
    expect(tf.keyboardType, const TextInputType.numberWithOptions(signed: true));
    await t.tap(find.byKey(const Key('manual-save')));
    await t.pumpAndSettle();
    expect(find.text('Enter an amount.'), findsOneWidget);
    expect(find.text('Choose a category.'), findsOneWidget);
    expect(l.applied, isEmpty);
  });

  testWidgets('negative amount is accepted and sent as a manual event', (t) async {
    final l = FakeLedger.load();
    final s = FakeServices();
    await t.pumpWidget(await form(l, s));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('manual-amount')), '-500');
    await pickCategory(t);
    await t.enterText(find.byKey(const Key('manual-shop')), 'テスト店');
    await t.tap(find.byKey(const Key('manual-save')));
    await t.pumpAndSettle();
    expect(l.applied, hasLength(1));
    final e = l.applied.single;
    expect(e['source'], 'manual');
    final row = (e['rows'] as List).single as Map;
    expect(row['amount_jpy'], -500);
    expect(row['date'], '2027-03-20');
    expect(row['category'], 'food');
    expect(row['store'], 'テスト店');
    expect(s.revision.value, 1);
  });

  // regression (class): the auto-keep workaround and the held-at-save question are gone (pass15 counts every
  // entry). Whatever the core answers, the form never asks Keep / Drop and never calls decide.
  for (final outcome in ['flagged_possible_duplicate', 'rejected_same_receipt']) {
    testWidgets('a save never decides a duplicate: $outcome stays open with a plain message', (t) async {
      final l = FakeLedger.load()
        ..applyResult = {
          'outcome': outcome,
          'duplicate_of': 'e00001',
          'decisions_needed': [
            {'key': 'k1', 'candidate': 'e00001', 'choices': ['keep', 'delete']}
          ]
        };
      await t.pumpWidget(await form(l, FakeServices()));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('manual-amount')), '1706');
      await pickCategory(t);
      await t.tap(find.byKey(const Key('manual-save')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Possible duplicate'), findsNothing);
      expect(find.text('Drop'), findsNothing);
      expect(l.decided, isEmpty);
      expect(find.byKey(const Key('manual-save')), findsOneWidget, reason: 'not closed as saved');
    });
  }

  testWidgets('golden: manual form', (t) async {
    final l = FakeLedger.load();
    final s = FakeServices();
    final rows = [for (final r in await l.rows(start: DateTime(2000), end: DateTime(2100))) BookRow(r)];
    final setup = await l.setup();
    await shootGoldens(t, 'book-manual',
        (loc, mode) => bookApp(ManualEntryPage(source: l, setup: setup, services: s, rows: rows, now: () => DateTime(2027, 3, 20)), services: s, locale: loc, mode: mode),
        afterPump: (t) async {
      await t.enterText(find.byKey(const Key('manual-amount')), '-1280');
      await t.pump();
    });
  });
}
