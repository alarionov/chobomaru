// 7b (pass15f): a 2-row split receipt exported to CSV, one line's amount edited in the CSV (洗剤 ¥500 -> ¥200,
// the daily_goods row) and imported into a fresh book; the Book entry detail from the core's recorded answers
// (test/fixtures/core_pass15/pass15f.json csvedit_*; tool/core_pass15/record.py):
// - the untouched line (food ¥580) keeps the receipt artifact with all three printed items (洗剤 ¥500 included)
//   and the core's `row_edit` adjustment of −500: shown under the items as 「帳簿で変更 −¥500」, so the items
//   and the adjustments add up to the entry's total;
// - the edited line is its own import entry (¥200): its artifact's one item is listed too.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/row_detail_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'book_fakes.dart';
import 'row_receipt_test.dart' show settleIo;

final _rec = jsonDecode(File('test/fixtures/core_pass15/pass15f.json').readAsStringSync()) as Map<String, Object?>;

Map<String, Object?> _recorded(String key, String id) =>
    ((_rec[key] as List).cast<Map>().firstWhere((a) => a['id'] == id || a['row_id'] == id)).cast<String, Object?>();

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('chobo_csvedit'));
  tearDown(() => root.deleteSync(recursive: true));

  /// The Book with the fixture's newest March row standing in for the recorded row [recRowId] (its amount,
  /// category, source, shop), its artifact the recorded one.
  Future<void> open(WidgetTester t, String recRowId, String artifactId, {Locale locale = const Locale('ja')}) async {
    t.view.physicalSize = const Size(375 * 3, 667 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final l = FakeLedger.load();
    final row = l.firstOf('2027-03');
    final rec = _recorded('csvedit_rows', recRowId);
    row.addAll({for (final k in ['amount_jpy', 'amount_original', 'category', 'source', 'store']) k: rec[k]});
    l.artifacts[row['row_id'] as String] = {..._recorded('csvedit_artifacts', artifactId), 'rows': [row['row_id']]};
    await t.pumpWidget(bookApp(BookScreen(source: l, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)),
        services: FakeServices(rootDir: root), locale: locale));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('book-row-${row['row_id']}')));
    await settleIo(t);
    expect(find.byType(RowDetailPage), findsOneWidget);
  }

  String itemText(WidgetTester t, int idx) => [
        for (final e in find.descendant(of: find.byKey(Key('detail-item-$idx')), matching: find.byType(Text)).evaluate()) (e.widget as Text).data,
      ].join(' | ');

  testWidgets('the untouched food line (¥580): the three printed items, then 「帳簿で変更 −¥500」; they add up to the total', (t) async {
    final art = _recorded('csvedit_artifacts', 'f15-csvedit/2');
    expect((art['adjustments'] as List).single, containsPair('kind', 'row_edit'));
    await open(t, 'f15-csvedit-2', 'f15-csvedit/2');
    expect(find.descendant(of: find.byKey(const Key('detail-line-total')), matching: find.text('¥580')), findsOneWidget);
    expect(itemText(t, 0), allOf(contains('牛乳'), contains('¥300')));
    expect(itemText(t, 1), allOf(contains('食パン'), contains('¥280')));
    await t.scrollUntilVisible(find.byKey(const Key('detail-adjustment-0')), 200, scrollable: find.byType(Scrollable).last);
    await t.pumpAndSettle();
    expect(itemText(t, 2), allOf(contains('洗剤'), contains('¥500')), reason: 'the receipt as printed');
    final adj = [
      for (final e in find.descendant(of: find.byKey(const Key('detail-adjustment-0')), matching: find.byType(Text)).evaluate()) (e.widget as Text).data,
    ];
    expect(adj, ['帳簿で変更', '−¥500']);
    expect(find.byKey(const Key('detail-adjustment-1')), findsNothing);
    final items = [for (final i in art['items'] as List) (i as Map)['amount'] as int];
    final adjustments = [for (final a in art['adjustments'] as List) (a as Map)['amount'] as int];
    expect(items.fold(0, (a, b) => a + b) + adjustments.fold(0, (a, b) => a + b), 580);
  });

  testWidgets('en: "Changed in the book"', (t) async {
    await open(t, 'f15-csvedit-2', 'f15-csvedit/2', locale: const Locale('en'));
    await t.scrollUntilVisible(find.byKey(const Key('detail-adjustment-0')), 200, scrollable: find.byType(Scrollable).last);
    expect(find.descendant(of: find.byKey(const Key('detail-adjustment-0')), matching: find.text('Changed in the book')), findsOneWidget);
  });

  testWidgets('the edited line (¥200) is its own import entry: its artifact\'s item is listed', (t) async {
    final art = _recorded('csvedit_artifacts', 'f15-csvedit/3');
    expect(art['kind'], 'import');
    await open(t, 'f15-csvedit-3', 'f15-csvedit/3');
    expect(find.descendant(of: find.byKey(const Key('detail-line-total')), matching: find.text('¥200')), findsOneWidget);
    expect(itemText(t, 0), allOf(contains('テスト商店 本町店'), contains('¥200')));
    expect(find.byKey(const Key('detail-item-1')), findsNothing);
    expect(find.byKey(const Key('detail-adjustment-0')), findsNothing);
    expect(find.byKey(const Key('detail-receipt')), findsNothing, reason: 'no printed lines: no receipt strip');
    expect(find.textContaining('洗剤'), findsNothing);
  });
}
