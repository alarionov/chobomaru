// Big books: 5,000 rows in one month. The Book list and Find duplicates build only what is on screen
// (lazy lists), so their cost does not grow with the book; scrolling reaches the last row. Checked by
// counting built rows, not by a wall-clock budget (that would be flaky on a busy machine).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/duplicates_source.dart';
import 'package:chobomaru/screens/book/find_duplicates_page.dart';
import 'package:chobomaru/screens/book/row_detail_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'book_fakes.dart';

const kRows = 5000;

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(375 * 3, 667 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

/// The fixture book with [kRows] synthetic rows in March 2027.
FakeLedger bigLedger() {
  final fx = jsonDecode(File('test/fixtures/book_h1_2027_03_04.json').readAsStringSync()) as Map<String, Object?>;
  final base = ((fx['ledger'] as List).first as Map).cast<String, Object?>();
  fx['ledger'] = [
    for (var i = 0; i < kRows; i++)
      {...base, 'row_id': 'big$i', 'event_id': 'big$i', 'purchase_id': 'big$i', 'date': '2027-03-${(i % 28 + 1).toString().padLeft(2, '0')}', 'store': 'Shop $i', 'amount_jpy': 100 + i, 'amount_original': 100 + i}
  ];
  return FakeLedger(fx);
}

class _ManyDuplicates implements DuplicatesSource {
  @override
  Future<DuplicatesReport> find() async {
    Map<String, Object?> e(int i, int k) => {'row_id': 'r$i-$k', 'event_id': 'e$i-$k', 'date': '2027-03-01', 'shop': 'Shop $i', 'amount': 100 + i};
    return DuplicatesReport.fromJson({
      'exact_copies': [
        for (var i = 0; i < 1000; i++) {'key': 'x$i', 'reason': 'same_file', 'keep': e(i, 0), 'remove': [e(i, 1)], 'amount_leaving': 100 + i}
      ],
      'same_content': [
        for (var i = 0; i < 1000; i++)
          {'key': 'c$i', 'entries': [e(i, 2), e(i, 3)], 'fields': [{'field': 'shop', 'same': true, 'values': ['Shop $i']}], 'amount_leaving': 100 + i}
      ],
    });
  }

  static const _none = DupRemoval(removed: [], amountLeaving: 0, undo: false);
  @override
  Future<DupRemoval> removeExact() async => _none;
  @override
  Future<DupRemoval> removeSame(String key) async => _none;
  @override
  Future<DupRemoval> remove(List<String> rowIds) async => _none;
  @override
  Future<void> undo() async {}
  @override
  Future<void> markSeparate(String key) async {}
  @override
  Future<Map<String, Object?>?> artifactOf(DupEntry e) async => null;
}

void main() {
  testWidgets('Book: 5,000 rows build lazily; the list scrolls to the last row', (t) async {
    phone(t);
    await t.pumpWidget(bookApp(BookScreen(source: bigLedger(), initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12))));
    await t.pumpAndSettle();
    final built = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('book-row-'));
    expect(built, findsWidgets);
    expect(built.evaluate().length, lessThan(40), reason: 'only the rows on screen (and a little cache) are built');
    // newest first: the oldest (1 March) rows are at the end
    await t.scrollUntilVisible(find.byKey(const ValueKey('book-row-big0')), 20000, scrollable: find.byType(Scrollable).last, maxScrolls: 200);
    expect(find.byKey(const ValueKey('book-row-big0')), findsOneWidget);
    expect(built.evaluate().length, lessThan(40));
  });

  testWidgets('Book on a wide screen: the table builds lazily, keeps its header on top, and reaches the last row', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(bookApp(BookScreen(source: bigLedger(), initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('book-table')), findsOneWidget);
    final built = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('book-row-'));
    expect(built.evaluate().length, inInclusiveRange(5, 40), reason: 'only the rows on screen (and a little cache) are built');
    // newest first: the first row is the newest (28 March), the oldest (1 March, big0) is at the end
    final header = find.byKey(const Key('book-table-header'));
    final headerTop = t.getTopLeft(header).dy;
    final list = find.descendant(of: find.byKey(const Key('book-table')), matching: find.byType(Scrollable));
    await t.scrollUntilVisible(find.byKey(const ValueKey('book-row-big0')), 20000, scrollable: list.first, maxScrolls: 400);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-row-big0')), findsOneWidget);
    expect(built.evaluate().length, inInclusiveRange(5, 40));
    // the header stayed where it was (sticky), and the last row is fully on screen above the totals bar
    expect(t.getTopLeft(header).dy, headerTop);
    expect(find.text('Shop 0'), findsOneWidget);
    // a tap opens the row, as before
    await t.tap(find.byKey(const ValueKey('book-row-big0')));
    await t.pumpAndSettle();
    expect(find.byType(RowDetailPage), findsOneWidget);
    expect(find.byKey(const Key('detail-amount')), findsOneWidget);
  });

  testWidgets('Find duplicates: 2,000 groups build lazily', (t) async {
    phone(t);
    final s = FakeServices();
    await t.pumpWidget(bookApp(FindDuplicatesPage(source: _ManyDuplicates(), services: s), services: s));
    await t.pumpAndSettle();
    final groups = find.byWidgetPredicate((w) => w.key is Key && '${w.key}'.contains('dup-'));
    expect(groups, findsWidgets);
    expect(groups.evaluate().length, lessThan(60));
  });
}
