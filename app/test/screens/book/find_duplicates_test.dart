// Find duplicates, step 1 (the same receipt saved more than once): the real CoreDuplicatesSource over a fake core
// answering the pass15 ops in the core's shapes (fake_duplicates.dart), and the book fakes.
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/find_duplicates_page.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'book_fakes.dart';
import 'fake_duplicates.dart';

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(393 * 3, 852 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

const _content = 'content:e00099+dupC1';

/// Scrolls [key] into view, fully (a button half under the edge would not take the tap).
Future<void> reveal(WidgetTester t, String key) async {
  await t.scrollUntilVisible(find.byKey(Key(key)), 200, scrollable: find.byType(Scrollable).first);
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

void main() {
  late FakeLedger l;
  late FakeDuplicates d;
  late FakeServices s;
  setUp(() {
    l = FakeLedger.load();
    seedDuplicates(l);
    d = FakeDuplicates(l);
    s = FakeServices();
  });

  Future<void> page(WidgetTester t, {Locale locale = const Locale('en')}) async {
    phone(t);
    await t.pumpWidget(bookApp(FindDuplicatesPage(key: UniqueKey(), source: d, services: s), services: s, locale: locale));
    await t.pumpAndSettle();
  }

  String state(String id) => l.row(id)['state'] as String;

  testWidgets('the Book menu item opens Find duplicates', (t) async {
    phone(t);
    await t.pumpWidget(bookApp(BookScreen(source: l, duplicates: d, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)), services: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('book-menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('book-menu-find-duplicates')), findsOneWidget);
    await t.tap(find.text('Find duplicates'));
    await t.pumpAndSettle();
    expect(find.byType(FindDuplicatesPage), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Find duplicates')), findsOneWidget);
    expect(d.finds, 1);
  });

  testWidgets('ja labels: menu item and title 重複を探す', (t) async {
    phone(t);
    await t.pumpWidget(bookApp(BookScreen(source: l, duplicates: d, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)),
        services: s, locale: const Locale('ja')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('book-menu')));
    await t.pumpAndSettle();
    await t.tap(find.text('重複を探す'));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('重複を探す')), findsOneWidget);
    expect(find.text('余分な3件を削除（最初の1件を残す）…'), findsOneWidget);
  });

  testWidgets('exact copies: the sheet lists every copy and −¥; Cancel changes nothing; confirm keeps the earliest; one Undo restores all', (t) async {
    await page(t);
    expect(find.text('Exact copies'), findsOneWidget);
    expect(find.text('Remove 3 extra copies (keep the earliest)…'), findsOneWidget);
    await t.tap(find.byKey(const Key('dup-exact-remove')));
    await t.pumpAndSettle();
    for (final id in ['dupA1', 'dupA2', 'dupB1']) {
      expect(find.byKey(Key('dup-sheet-row-$id')), findsOneWidget);
    }
    for (final id in ['e00090', 'e00094', 'e00099', 'dupC1']) {
      expect(find.byKey(Key('dup-sheet-row-$id')), findsNothing);
    }
    expect(find.descendant(of: find.byKey(const Key('dup-sheet-row-dupB1')), matching: find.text('¥2,142')), findsOneWidget);
    expect(find.text('−¥2,880 from your totals'), findsOneWidget);

    await t.tap(find.byKey(const Key('dup-sheet-cancel')));
    await t.pumpAndSettle();
    expect(d.removed, isEmpty);
    expect(l.deleted, isEmpty);
    expect(s.revision.value, 0);

    await t.tap(find.byKey(const Key('dup-exact-remove')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('dup-sheet-confirm')));
    await t.pumpAndSettle();
    expect(d.removed, [
      ['dupA1', 'dupA2', 'dupB1']
    ]); // one step: the core's own op, which keeps the earliest
    expect(d.ops.where((o) => o['op'] != 'duplicate_groups').map((o) => o['op']), ['duplicates_remove_exact']);
    expect([for (final id in ['dupA1', 'dupA2', 'dupB1']) state(id)], ['deleted', 'deleted', 'deleted']);
    expect([state('e00090'), state('e00094')], ['live', 'live']); // the earliest stay
    expect(s.revision.value, 1);
    expect(find.text('Removed 3 copies.'), findsOneWidget);
    expect(find.byKey(const Key('dup-exact-remove')), findsNothing); // nothing left to remove

    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(l.undone, 1);
    expect([for (final id in ['dupA1', 'dupA2', 'dupB1']) state(id)], ['live', 'live', 'live']);
    expect(find.text('Remove 3 extra copies (keep the earliest)…'), findsOneWidget);
  });

  testWidgets('same content: the matched-details table and the receipts side by side', (t) async {
    await page(t);
    await reveal(t, 'dup-table-$_content');
    expect(find.byKey(const Key('dup-group-$_content')), findsOneWidget);
    String match(String f) => t.widget<Text>(find.byKey(Key('dup-match-$_content-$f'))).data!;
    expect({for (final f in ['shop', 'date', 'total', 'items', 'photo']) f: match(f)},
        {'shop': 'Same', 'date': 'Same', 'total': 'Same', 'items': 'Same', 'photo': 'Differs'});
    final table = find.byKey(const Key('dup-table-$_content'));
    expect(find.descendant(of: table, matching: find.text('Receipt 1')), findsOneWidget);
    expect(find.descendant(of: table, matching: find.text('Receipt 2')), findsOneWidget);
    expect(find.descendant(of: table, matching: find.text('¥898')), findsNWidgets(2));
    expect(find.descendant(of: table, matching: find.text('MOS 浦和東店')), findsNWidgets(2));
    // drawn side by side from the artifacts
    await reveal(t, 'dup-receipt-dupC1');
    final pair = find.byKey(const Key('dup-receipts-$_content'));
    expect(find.descendant(of: pair, matching: find.byType(ReceiptView)), findsNWidgets(2));
    expect(find.byKey(const Key('dup-receipt-e00099')), findsOneWidget);
    expect(find.byKey(const Key('dup-receipt-dupC1')), findsOneWidget);
    final a = t.getTopLeft(find.byKey(const Key('dup-receipt-e00099'))), b = t.getTopLeft(find.byKey(const Key('dup-receipt-dupC1')));
    expect(a.dy, b.dy);
    expect(b.dx, greaterThan(a.dx));
    expect(t.takeException(), isNull);
  });

  testWidgets('same content: Same receipt states −¥ and keeps the first; Cancel changes nothing; Undo restores', (t) async {
    await page(t);
    await reveal(t, 'dup-same-$_content');
    expect(t.widget<Text>(find.byKey(const Key('dup-same-leaving-$_content'))).data, 'Same receipt: −¥898 from your totals');
    await t.tap(find.byKey(const Key('dup-same-$_content')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('dup-sheet-row-dupC1')), findsOneWidget);
    expect(find.byKey(const Key('dup-sheet-row-e00099')), findsNothing);
    expect(find.textContaining('Stays in the book:'), findsOneWidget);
    expect(find.text('−¥898 from your totals'), findsOneWidget);
    await t.tap(find.byKey(const Key('dup-sheet-cancel')));
    await t.pumpAndSettle();
    expect(d.removed, isEmpty);

    await t.tap(find.byKey(const Key('dup-same-$_content')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('dup-sheet-confirm')));
    await t.pumpAndSettle();
    expect(d.removed, [
      ['dupC1']
    ]);
    expect(d.ops.where((o) => o['op'] == 'duplicates_resolve').single, containsPair('action', 'same'));
    expect([state('e00099'), state('dupC1')], ['live', 'deleted']);
    expect(find.byKey(const Key('dup-group-$_content')), findsNothing);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(state('dupC1'), 'live');
  });

  testWidgets('same content: Separate purchases removes nothing and is remembered', (t) async {
    await page(t);
    await reveal(t, 'dup-separate-$_content');
    await t.tap(find.byKey(const Key('dup-separate-$_content')));
    await t.pumpAndSettle();
    expect(d.separate, {_content});
    expect(d.removed, isEmpty);
    expect(d.ops.where((o) => o['op'] == 'duplicates_resolve').single, allOf(containsPair('key', _content), containsPair('action', 'separate')));
    expect(find.byKey(const Key('dup-group-$_content')), findsNothing);
    expect(find.text("Marked as separate purchases. They won't be shown again."), findsOneWidget);
    // the page opened again: still not shown
    await page(t);
    expect(find.byKey(const Key('dup-group-$_content')), findsNothing);
    expect(find.text('Same content'), findsNothing);
    expect(find.byKey(const Key('dup-exact-remove')), findsOneWidget);
  });

  testWidgets('same content: Later hides the group until next time', (t) async {
    await page(t);
    await reveal(t, 'dup-later-$_content');
    await t.tap(find.byKey(const Key('dup-later-$_content')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('dup-group-$_content')), findsNothing);
    expect(d.removed, isEmpty);
    expect(d.separate, isEmpty);
    await page(t);
    await reveal(t, 'dup-group-$_content');
    expect(find.byKey(const Key('dup-group-$_content')), findsOneWidget);
  });

  testWidgets('a book not migrated yet (core code unsupported) is said plainly', (t) async {
    d.unsupported = true;
    await page(t);
    expect(find.byKey(const Key('dup-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('dup-exact-remove')), findsNothing);
  });

  testWidgets('nothing left: "No duplicates found."', (t) async {
    await page(t);
    await t.tap(find.byKey(const Key('dup-exact-remove')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('dup-sheet-confirm')));
    await t.pumpAndSettle();
    d.separate.add(_content);
    await page(t);
    expect(find.byKey(const Key('dup-none')), findsOneWidget);
  });
}
