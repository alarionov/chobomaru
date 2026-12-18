import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/receipt_image.dart';
import 'package:chobomaru/ui/amount_field.dart' show AmountFit;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:io';

import '../../support/golden.dart';
import 'book_fakes.dart';

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(393 * 3, 852 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Widget screen(FakeLedger l, {FakeServices? s, Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) =>
    bookApp(BookScreen(source: l, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)),
        services: s, locale: locale, mode: mode);

void main() {
  testWidgets('list renders rows and the core totals', (t) async {
    phone(t);
    final l = FakeLedger.load();
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    expect(find.text('March 2027'), findsOneWidget);
    final first = l.firstOf('2027-03');
    expect(find.byKey(Key('book-row-${first['row_id']}')), findsOneWidget);
    expect(find.text('¥63,965'), findsOneWidget); // period total from the core document
    expect(find.byKey(const Key('book-refunds')), findsOneWidget);
  });

  testWidgets('wide screens use a table', (t) async {
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(screen(FakeLedger.load()));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('book-table')), findsOneWidget);
    expect(find.byKey(const Key('book-table-header')), findsOneWidget);
    for (final h in ['Date', 'Shop', 'Category', 'Payment', 'Amount']) {
      expect(find.descendant(of: find.byKey(const Key('book-table-header')), matching: find.text(h)), findsOneWidget, reason: h);
    }
    expect(find.text('¥63,965'), findsOneWidget);
  });

  testWidgets('month switch asks the core for the other month', (t) async {
    phone(t);
    final l = FakeLedger.load();
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Next month'));
    await t.pumpAndSettle();
    expect(find.text('April 2027'), findsOneWidget);
    expect(find.text('¥118,874'), findsOneWidget);
    expect(l.periodAsked.last, '2027-04');
    // month picker
    await t.tap(find.byKey(const Key('book-month-label')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('book-picker-m3')));
    await t.pumpAndSettle();
    expect(find.text('March 2027'), findsOneWidget);
  });

  testWidgets('detail: delete then Undo', (t) async {
    phone(t);
    final l = FakeLedger.load();
    final s = FakeServices();
    await t.pumpWidget(screen(l, s: s));
    await t.pumpAndSettle();
    final first = l.firstOf('2027-03');
    await t.tap(find.byKey(Key('book-row-${first['row_id']}')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('detail-no-image')), findsOneWidget);
    // a saved record: Delete under More, never the scan's Discard
    await t.tap(find.byKey(const Key('more')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('detail-delete')), findsOneWidget);
    expect(find.byKey(const Key('discard')), findsNothing);
    expect(find.text('Discard this scan'), findsNothing);
    await t.tap(find.byKey(const Key('detail-delete')));
    await t.pumpAndSettle();
    expect(l.deleted, [first['row_id']]);
    expect(s.revision.value, 1);
    expect(find.text('Entry deleted.'), findsOneWidget);
    expect(find.byKey(Key('book-row-${first['row_id']}')), findsNothing);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(l.undone, 1);
    expect(s.revision.value, 2);
    expect(find.byKey(Key('book-row-${first['row_id']}')), findsOneWidget);
  });

  testWidgets('the month view asks the core for its date window', (t) async {
    phone(t);
    final l = FakeLedger.load();
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    expect(l.rowsAsked.last, ('2027-03-01', '2027-03-31'));
    await t.tap(find.byTooltip('Previous month'));
    await t.pumpAndSettle();
    expect(l.rowsAsked.last, ('2027-02-01', '2027-02-28'));
  });

  testWidgets('payment labels come from the book', (t) async {
    phone(t);
    final l = FakeLedger.load();
    final r = l.firstOf('2027-03')..['payment_method'] = 'card-jcb';
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(Key('book-row-${r['row_id']}')), matching: find.textContaining('JCBカード')), findsOneWidget);
    expect(find.textContaining('card-jcb'), findsNothing);
    await t.tap(find.byKey(Key('book-row-${r['row_id']}')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('detail-payment'))).data, 'JCBカード');
    // the edit form offers the book's methods by label
    await t.tap(find.byKey(const Key('detail-edit')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('manual-payment')));
    await t.pumpAndSettle();
    // en: the default method shows its English name; the book's own methods show as typed
    for (final label in ['Cash', 'Suica', 'PayPay', 'JCBカード', '商品券']) {
      expect(find.text(label), findsWidgets);
    }
  });

  testWidgets('Edit: amount and category -> one update_row with the changed fields; Undo restores', (t) async {
    phone(t);
    final l = FakeLedger.load();
    final s = FakeServices();
    await t.pumpWidget(screen(l, s: s));
    await t.pumpAndSettle();
    final r = l.firstOf('2027-03');
    final id = r['row_id'] as String;
    final oldAmount = r['amount_jpy'];
    await t.tap(find.byKey(Key('book-row-$id')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('detail-edit')));
    await t.pumpAndSettle();
    expect(find.text('Edit entry'), findsOneWidget);
    // prefilled with the row
    expect(t.widget<TextField>(find.byKey(const Key('manual-amount'))).controller!.text, AmountFit.group(oldAmount!));
    expect(t.widget<TextField>(find.byKey(const Key('manual-shop'))).controller!.text, r['store']);
    await t.enterText(find.byKey(const Key('manual-amount')), '4321');
    await t.tap(find.byKey(const Key('manual-category')));
    await t.pumpAndSettle();
    await t.tap(find.text('Groceries').last); // 食費, shown by its English name in en
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('manual-save')));
    await t.pumpAndSettle();
    expect(l.updated, hasLength(1));
    expect(l.updated.single.$1, id);
    expect(l.updated.single.$2, {'amount_jpy': 4321, 'category': 'food'});
    expect(l.applied, isEmpty); // not a new entry
    expect(s.revision.value, 1); // Book and Summary reload
    expect(find.text('Changes saved.'), findsOneWidget);
    expect(find.descendant(of: find.byKey(Key('book-row-$id')), matching: find.text('¥4,321')), findsOneWidget);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(l.undone, 1);
    expect(s.revision.value, 2);
    expect(find.descendant(of: find.byKey(Key('book-row-$id')), matching: find.text('¥4,321')), findsNothing);
  });

  testWidgets('Edit with nothing changed sends nothing', (t) async {
    phone(t);
    final l = FakeLedger.load();
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('book-row-${l.firstOf('2027-03')['row_id']}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('detail-edit')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('manual-save')));
    await t.pumpAndSettle();
    expect(l.updated, isEmpty);
    expect(find.byKey(const Key('detail-edit')), findsOneWidget); // back on the detail page
  });

  testWidgets('Edit of a mixed-payment row: a clear message, no form', (t) async {
    phone(t);
    final l = FakeLedger.load();
    final r = l.firstOf('2027-03')..['payment_method'] = 'mixed';
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('book-row-${r['row_id']}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('detail-edit')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('edit-unsupported')), findsOneWidget);
    expect(find.textContaining('more than one payment method'), findsOneWidget);
    expect(find.byKey(const Key('manual-amount')), findsNothing);
  });

  testWidgets('Edit refused by the core with code unsupported: a clear message', (t) async {
    phone(t);
    final l = FakeLedger.load()
      ..updateError = ChoboError(6, '{"code":"unsupported","status":6,"message":"editing a foreign-currency row is not supported yet"}');
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('book-row-${l.firstOf('2027-03')['row_id']}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('detail-edit')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('manual-amount')), '100');
    await t.tap(find.byKey(const Key('manual-save')));
    await t.pumpAndSettle();
    expect(find.text('Cannot edit this entry'), findsOneWidget);
    expect(find.textContaining('foreign currency'), findsOneWidget);
  });

  testWidgets('a USD row without a rate: USD 9.99 in the list and detail, the not-converted line', (t) async {
    phone(t);
    final l = FakeLedger.load();
    final r = l.addUsdRow('2027-03-05', 9.99);
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(Key('book-row-${r['row_id']}')), matching: find.text('USD 9.99')), findsOneWidget);
    expect(find.text('¥63,965'), findsOneWidget); // the yen total is the core's, JPY rows only
    expect(find.text('plus USD 9.99, not converted'), findsOneWidget);
    final add = t.getRect(find.byKey(const Key('book-add')));
    expect(add.bottom <= t.getRect(find.byKey(const Key('book-totals'))).top, isTrue);
    await t.tap(find.byKey(Key('book-row-${r['row_id']}')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('detail-amount'))).data, 'USD 9.99');
    expect(find.byKey(const Key('detail-amount-jpy')), findsNothing);
  });

  testWidgets('Japanese: the not-converted line', (t) async {
    phone(t);
    final l = FakeLedger.load()..addUsdRow('2027-03-05', 12.34);
    await t.pumpWidget(screen(l, locale: const Locale('ja')));
    await t.pumpAndSettle();
    expect(find.text('ほかに USD 12.34（円に換算していません）'), findsOneWidget);
  });

  testWidgets('the Add button does not cover the totals bar', (t) async {
    phone(t);
    await t.pumpWidget(screen(FakeLedger.load()));
    await t.pumpAndSettle();
    final add = t.getRect(find.byKey(const Key('book-add')));
    for (final k in ['book-total', 'book-refunds', 'book-pending', 'book-totals']) {
      final r = t.getRect(find.byKey(Key(k)));
      expect(add.overlaps(r), isFalse, reason: '$k $r vs Add $add');
    }
    expect(add.bottom <= t.getRect(find.byKey(const Key('book-totals'))).top, isTrue);
  });

  // App Store shot 03 (2026-12-13): a floating Add button covered the amounts of the rows under it. Add sits in
  // the month bar now; no row's amount may ever be under it, at any scroll offset, on small and large phones.
  for (final size in const [Size(375, 667), Size(430, 932)]) {
    testWidgets('no row amount is under the Add button (${size.width.toInt()}x${size.height.toInt()})', (t) async {
      t.view.physicalSize = size * 3;
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final l = FakeLedger.load();
      final like = l.firstOf('2027-03');
      for (var i = 0; i < 30; i++) {
        // a long month: the list must scroll on the big phone too
        l.addRow(like, {'row_id': 'pad-$i', 'purchase_id': 'pad-$i', 'event_id': 'pad-$i', 'date': '2027-03-${(i % 28 + 1).toString().padLeft(2, '0')}', 'amount_jpy': 12345 + i});
      }
      await t.pumpWidget(screen(l));
      await t.pumpAndSettle();
      expect(find.byType(FloatingActionButton), findsNothing);
      final addFinder = find.byKey(const Key('book-add'));
      expect(addFinder, findsOneWidget);
      final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      void noOverlap(String when) {
        final add = t.getRect(addFinder);
        final viewport = t.getRect(list);
        final amounts = find.byKey(const Key('book-row-amount'));
        var visible = 0;
        for (var i = 0; i < amounts.evaluate().length; i++) {
          // the part of the amount the list shows (rows built above or below the viewport are clipped)
          final r = t.getRect(amounts.at(i)).intersect(viewport);
          if (r.width <= 0 || r.height <= 0) continue;
          visible++;
          expect(r.overlaps(add), isFalse, reason: '$when: amount $r vs Add $add');
        }
        expect(visible, greaterThan(5), reason: when);
      }

      noOverlap('offset 0');
      await t.drag(list, const Offset(0, -250));
      await t.pumpAndSettle();
      expect(t.state<ScrollableState>(list).position.pixels, greaterThan(0), reason: 'the list scrolled');
      noOverlap('after a scroll');
      await t.drag(list, const Offset(0, -5000));
      await t.pumpAndSettle();
      noOverlap('at the end');
      // still one tap away after scrolling: Add opens the manual entry form
      await t.tap(addFinder);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('manual-amount')), findsOneWidget);
    });
  }

  testWidgets('held row shows Keep / Drop and calls decide', (t) async {
    phone(t);
    final l = FakeLedger.load();
    final h = l.holdFirst('2027-03');
    await t.pumpWidget(screen(l));
    await t.pumpAndSettle();
    expect(find.text('Possible duplicate'), findsOneWidget);
    await t.tap(find.text('Keep'));
    await t.pumpAndSettle();
    expect(l.decided.single['key'], h['event_id']);
    expect(l.decided.single['decision'], 'keep');
  });

  testWidgets('no book: a plain reason (never the raw status) and the hint', (t) async {
    phone(t);
    await t.pumpWidget(bookApp(const BookScreen(), services: FakeServices(bookStatusText: 'book failed: chobo error 6: disk I/O error')));
    await t.pumpAndSettle();
    expect(find.textContaining('chobo error'), findsNothing);
    expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
    expect(find.text('No book yet'), findsOneWidget);
  });

  test('receipt image is found through final.json event_id', () async {
    final tmp = await Directory.systemTemp.createTemp('bk');
    final d = Directory('${tmp.path}/dataset/20270301T000000Z-abcd1234')..createSync(recursive: true);
    File('${d.path}/original.jpg').writeAsBytesSync([1, 2]);
    File('${d.path}/final.json').writeAsStringSync('{"store_result":{"event_id":"e1"}}');
    expect((await findReceiptImage(tmp, 'e1'))?.path.endsWith('original.jpg'), isTrue);
    expect(await findReceiptImage(tmp, 'e2'), isNull);
    await tmp.delete(recursive: true);
  });

  test('receipt image is found through the row file_sha256 (folder suffix), final.json event first', () async {
    final tmp = await Directory.systemTemp.createTemp('bk');
    Directory dir(String n) => Directory('${tmp.path}/dataset/$n')..createSync(recursive: true);
    final a = dir('20270301T000000Z-abcd1234'), b = dir('20270302T000000Z-abcd1234'), c = dir('20270303T000000Z-ffff0000');
    for (final d in [a, b, c]) {
      File('${d.path}/original.jpg').writeAsBytesSync([1]);
    }
    File('${a.path}/final.json').writeAsStringSync('{"event_id":"rcpt-1"}');
    File('${b.path}/final.json').writeAsStringSync('{"store_result":{"outcome":"rejected_same_receipt"}}');
    final sha = 'abcd1234${'0' * 56}';
    String? folder(File? f) => f?.parent.uri.pathSegments.where((s) => s.isNotEmpty).last;
    expect(folder(await findReceiptImage(tmp, 'rcpt-1', fileSha256: sha)), '20270301T000000Z-abcd1234');
    // no event match: any folder of the same photo (newest)
    expect(folder(await findReceiptImage(tmp, 'rcpt-9', fileSha256: sha)), '20270302T000000Z-abcd1234');
    // a sha with no folder and no event: nothing
    expect(await findReceiptImage(tmp, '', fileSha256: '9' * 64), isNull);
    await tmp.delete(recursive: true);
  });

  testWidgets('golden: month list', (t) async {
    final l = FakeLedger.load();
    l.holdFirst('2027-03');
    await shootGoldens(t, 'book-month', (loc, mode) => screen(l, locale: loc, mode: mode));
  });

  testWidgets('golden: row detail', (t) async {
    final l = FakeLedger.load();
    final first = l.firstOf('2027-03');
    await shootGoldens(t, 'book-detail', (loc, mode) => screen(l, locale: loc, mode: mode), afterPump: (t) async {
      await t.tap(find.byKey(Key('book-row-${first['row_id']}')));
      await t.pumpAndSettle();
    });
  });

  testWidgets('golden: edit form', (t) async {
    final l = FakeLedger.load();
    final first = l.firstOf('2027-03');
    await shootGoldens(t, 'book-edit', (loc, mode) => screen(l, locale: loc, mode: mode), afterPump: (t) async {
      await t.tap(find.byKey(Key('book-row-${first['row_id']}')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('detail-edit')));
      await t.pumpAndSettle();
    });
  });
}
