// A Book entry's items (core pass15 set_item_category): the detail lists the receipt's items above the drawn
// receipt (on a 375x667 phone's first screen, without scrolling); tapping one moves it to another category, the snackbar says the amount moving ("¥680: 食費 → 嗜好品")
// and offers Undo (the core's undo step); nothing else is offered (no rule prompt). Text x2 in en and ja: no
// overflow. Moving the whole entry stays Edit (update_row).
import 'dart:io';

import 'package:chobomaru/l10n/app_localizations_en.dart';
import 'package:chobomaru/l10n/app_localizations_ja.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/row_detail_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'book_fakes.dart';
import 'row_receipt_test.dart' show settleIo;

/// A receipt of two items (¥680 food, ¥140 food), its artifact keyed by the row.
Map<String, Object?> _artifact(String rowId) => {
      'id': 'ev-$rowId',
      'kind': 'receipt_photo',
      'image': 'absent',
      'image_w': 400,
      'image_h': 300,
      'lines': [
        {'text': 'プリン', 'box': [20, 40, 200, 80]},
        {'text': '¥680', 'box': [260, 40, 380, 80]},
        {'text': '牛乳', 'box': [20, 100, 200, 140]},
        {'text': '¥140', 'box': [260, 100, 380, 140]},
        {'text': '合計 ¥820', 'box': [20, 200, 380, 240]},
      ],
      'sources': {'total': [4], 'shop': [], 'date': []},
      'items': [
        {'idx': 0, 'name': 'プリン', 'amount': 680, 'category': 'food', 'origin': 'app', 'price_lines': [1], 'name_lines': [0], 'removed': null},
        {'idx': 1, 'name': '牛乳', 'amount': 140, 'category': 'food', 'origin': 'app', 'price_lines': [3], 'name_lines': [2], 'removed': null},
      ],
      'adjustments': [],
      'rows': [
        {'row_id': rowId, 'category': 'food', 'amount_jpy': 140},
        {'row_id': '$rowId-c1', 'category': 'treats', 'amount_jpy': 680},
      ],
    };

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('chobo_item_edit'));
  tearDown(() => root.deleteSync(recursive: true));

  Future<(FakeLedger, Map<String, Object?>)> open(WidgetTester t, {Locale locale = const Locale('en'), double scale = 1}) async {
    t.view.physicalSize = const Size(375 * 3, 667 * 3);
    t.view.devicePixelRatio = 3;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final l = FakeLedger.load();
    final row = l.firstOf('2027-03')..['source'] = 'receipt';
    l.artifacts[row['row_id'] as String] = _artifact(row['row_id'] as String);
    await t.pumpWidget(bookApp(BookScreen(source: l, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)),
        services: FakeServices(rootDir: root), locale: locale));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('book-row-${row['row_id']}')));
    await settleIo(t);
    return (l, row);
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(Key(key));
    await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).last);
    await t.pumpAndSettle();
    await t.tap(f);
    await settleIo(t);
  }

  testWidgets('the items are listed on the first screen under a short receipt strip, with their category and amount', (t) async {
    await open(t);
    expect(find.byType(RowDetailPage), findsOneWidget);
    expect(find.byKey(const Key('detail-item-0')), findsOneWidget);
    expect(find.byKey(const Key('detail-item-1')), findsOneWidget);
    expect(find.text(AppLocalizationsEn().bookItemsHint), findsOneWidget);
    // regression: the drawn receipt (up to 420 pt) sat above the items, so they were off a phone's first screen
    const screen = Rect.fromLTWH(0, 0, 375, 667);
    for (final k in ['detail-item-0', 'detail-item-1']) {
      final r = t.getRect(find.byKey(Key(k)));
      expect(screen.contains(r.topLeft) && screen.contains(r.bottomRight - const Offset(0.5, 0.5)), isTrue, reason: '$k at $r');
    }
    // the receipt is a short strip above the record, not a tall drawing
    final strip = t.getRect(find.byKey(const Key('detail-receipt')));
    expect(strip.bottom <= t.getRect(find.byKey(const Key('detail-line-shop'))).top, isTrue);
    expect(strip.height <= screen.height / 3, isTrue, reason: 'strip $strip');
  });

  testWidgets('an item moved: set_item_category with the item, the amount moving said, Undo puts it back', (t) async {
    final (l, row) = await open(t);
    await tapKey(t, 'detail-item-0');
    expect(find.text('Move プリン (¥680) to:'), findsOneWidget);
    await t.tap(find.byKey(const Key('detail-item-to-treats')));
    await settleIo(t);
    expect(l.itemEdits, [('ev-${row['row_id']}', 0, 'treats')]);
    // en: the default categories by their English names (the book keeps 食費 / 嗜好品)
    expect(find.text('¥680: Groceries → Treats & snacks'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('detail-item-cat-0'))).data, 'Treats & snacks');
    // the row on this page follows the core's answer (the rest of the receipt stays food)
    expect(t.widget<Text>(find.byKey(const Key('detail-category'), skipOffstage: false)).data, 'Groceries');
    expect(t.widget<Text>(find.byKey(const Key('detail-amount'), skipOffstage: false)).data, contains('140'));
    expect(l.updated, isEmpty, reason: 'an item edit is not a row edit');
    expect(l.applied, isEmpty, reason: 'no rule is proposed or written');
    await t.tap(find.byKey(const Key('detail-item-undo')));
    await settleIo(t);
    expect(l.undone, 1);
    expect(t.widget<Text>(find.byKey(const Key('detail-item-cat-0'))).data, 'Groceries');
    expect(find.byKey(const Key('detail-item-undone')), findsOneWidget);
  });

  testWidgets('the same category again: nothing changes, no Undo offered', (t) async {
    final (l, _) = await open(t);
    await tapKey(t, 'detail-item-1');
    await t.tap(find.byKey(const Key('detail-item-to-food')));
    await settleIo(t);
    expect(l.itemEdits, isEmpty, reason: 'the picker closes on the current category');
    expect(find.byKey(const Key('detail-item-undo')), findsNothing);
  });

  for (final locale in const [Locale('en'), Locale('ja')]) {
    testWidgets('text x2 (${locale.languageCode}): the items, the picker and the snackbar fit', (t) async {
      final errors = <String>[];
      final old = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
      try {
        await open(t, locale: locale, scale: 2);
        await tapKey(t, 'detail-item-0');
        await t.tap(find.byKey(const Key('detail-item-to-treats')));
        await settleIo(t);
        expect(find.byKey(const Key('detail-item-moved')), findsOneWidget);
        expect(find.text(locale.languageCode == 'ja' ? AppLocalizationsJa().bookItemsTitle : AppLocalizationsEn().bookItemsTitle, skipOffstage: false), findsOneWidget);
      } finally {
        FlutterError.onError = old;
      }
      expect(errors, isEmpty);
    });
  }
}
