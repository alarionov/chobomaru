// Review marks belong to the review only (coordinator ruling on 7a, 2026-12-13): a receipt the owner SAVED never
// raises a question again. A flagged receipt ("?" on the items, the "check this" banner) is saved once after
// answering the flag and once without; then:
// - reopened from the Book (RowDetailPage, the core's artifact of the saved event): no "?" line, no banner;
//   Edit opens the editor without flags;
// - reopened from the Scan history after a relaunch (ResultPage): "Saved in the book", no "Please check", no reasons.
// Real Scan tab, AppModel and the review-flow fake book; the Book from book_fakes with the saved event's artifact.
import 'dart:io';

import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/manual_entry_page.dart';
import 'package:chobomaru/screens/book/row_detail_page.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/record/record_view.dart';
import 'package:chobomaru/ui/result_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_model_test.dart' show Dirs;
import '../../app/review_flow_test.dart' show FakeBook, folder, launch;
import '../book/book_fakes.dart';
import '../book/row_receipt_test.dart' show settleIo;
import 'review_journey_test.dart' show app, io, quiet, settle, settleUntil, tapKey;

/// Any "?" line or review banner on screen.
int flags(WidgetTester t) =>
    find.byWidgetPredicate((w) => w is RecordRow && w.flagged, skipOffstage: false).evaluate().length +
    find.byType(RecordBanner, skipOffstage: false).evaluate().length +
    find.byKey(const ValueKey('banner_action'), skipOffstage: false).evaluate().length;

/// The artifact the core keeps for the saved receipt event [e] (its printed lines and items), keyed to [rowId].
Map<String, Object?> artifactOf(Map<String, Object?> e, String rowId) {
  final rc = (e['receipt'] as Map).cast<String, Object?>();
  final cl = ((rc['classify'] as Map?) ?? const {}).cast<String, Object?>();
  return {
    'id': e['event_id'],
    'kind': 'receipt_photo',
    'image': 'absent',
    'lines': [
      for (final l in (rc['ocr_lines'] as List? ?? const [])) l is Map ? l : {'text': '$l'}
    ],
    'items': [
      for (final (k, i) in ((cl['items'] as List?) ?? const []).cast<Map>().indexed)
        {'idx': k, 'name': i['name'], 'amount': i['amount'], 'category': 'food', 'origin': 'app', 'removed': null}
    ],
    'adjustments': [],
    'rows': [rowId],
  };
}

void main() {
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  for (final answered in [true, false]) {
    testWidgets('a flagged receipt saved ${answered ? 'after answering' : 'without answering'}: reopened from the Book and the '
        'Scan history, no flags', (t) async {
      final dir = folder(d, '20261202T090000Z-bbbbbbbb', result: 'test/fixtures/result_ask.json', status: 'ask');
      final book = FakeBook();
      final m = launch(d, book);
      await io(t, 'AppModel.init', m.init);
      t.view.physicalSize = const Size(1080, 4000);
      addTearDown(t.view.reset);
      await t.pumpWidget(app(m));
      await settle(t);
      await tapKey(t, 'item_${m.items.single.imagePath}');
      expect(find.byType(CorrectionPage), findsOneWidget);
      expect(flags(t), greaterThan(0), reason: 'the review asks: the items do not add up to the total');
      if (answered) {
        // the answer: the total is what the items add up to
        await tapKey(t, 'line_total');
        await t.enterText(find.byKey(const ValueKey('total')), '420');
        await settle(t);
        await tapKey(t, 'editor_done');
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await tapKey(t, 'save');
      // the save's answer: the "Saved" dialog (OK), or the page already closed; waited for, never guessed once
      bool pageGone() => find.byType(CorrectionPage).evaluate().isEmpty;
      await settleUntil(t, () => find.byKey(const ValueKey('ok')).evaluate().isNotEmpty || pageGone(), what: 'the save\'s answer');
      if (!pageGone()) await tapKey(t, 'ok');
      await settleUntil(t, () => book.live.isNotEmpty && pageGone(), what: 'the saved row and the review page closed');
      // the first launch's own work after the save (the book-photo copy and its journal, final.json) is finished
      // through pumps BEFORE the relaunch: started in the fake-async zone, it cannot progress while the relaunch's
      // init runs inside runAsync, and the relaunch reads the same folders (photos-pending.json, photos/)
      await quiet(t, 'the first launch\'s photo copy', m.photoWritesDone());
      final saved = book.live.single;
      expect(saved['amount_jpy'], answered ? 420 : 680);
      expect(m.items.single.reviewed, 'saved');

      // the Scan history after a relaunch: read only, no question
      final m2 = launch(d, book);
      await io(t, 'the relaunch (AppModel.init)', m2.init);
      await t.pumpWidget(app(m2));
      await settle(t);
      final hist = m2.history.singleWhere((h) => h.datasetDir!.endsWith(dir.path.split(RegExp(r'[/\\]')).last));
      expect(savedReceipt(hist), isTrue);
      await tapKey(t, 'history_${hist.datasetDir}');
      expect(find.byType(ResultPage), findsOneWidget);
      expect(find.text('Saved in the book'), findsOneWidget);
      expect(find.text('Please check'), findsNothing);
      expect(find.text('The items do not add up to the subtotal/total.'), findsNothing);
      expect(find.byKey(const ValueKey('correct')), findsNothing);
      expect(flags(t), 0);

      // the Book: the entry's detail from the core's artifact of the saved event, then Edit
      final l = FakeLedger.load();
      final row = l.firstOf('2027-03');
      row.addAll({for (final k in ['amount_jpy', 'amount_original', 'store', 'category']) k: saved[k], 'source': 'receipt'});
      l.artifacts[row['row_id'] as String] = artifactOf(book.events.last, row['row_id'] as String);
      final root = Directory.systemTemp.createTempSync('chobo_saved');
      addTearDown(() => root.deleteSync(recursive: true));
      await t.pumpWidget(bookApp(BookScreen(source: l, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)),
          services: FakeServices(rootDir: root)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('book-row-${row['row_id']}')));
      await settleIo(t);
      expect(find.byType(RowDetailPage), findsOneWidget);
      expect(find.byKey(const Key('detail-item-0')), findsOneWidget, reason: 'the saved items are listed');
      expect(flags(t), 0);
      await t.tap(find.byKey(const Key('detail-edit')));
      await settleIo(t);
      expect(find.byType(ManualEntryPage), findsOneWidget);
      expect(flags(t), 0);
    });
  }
}
