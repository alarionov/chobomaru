// v9 timing (c), dev variant, iOS simulator, real core + real model (tmp/v9-scripts/v9-sim.sh stage measure).
// The book has its own isolate in p15e (chobo-book lane): Book figures and saves must not wait for the model load
// (v8b: ~70 s). A synthetic book with rows this month; the model files are pushed by the host; then AppModel.load()
// starts (what the model switch does) and, at the same moment:
//  - BOOK_MS: model load start -> the Book tab shows the seeded rows (book-row-*) with their amounts;
//  - SAVE_MS: model load start -> a manual entry saved through the app's BookStore (the Book's save path) returns,
//    issued 1 s after the load started; whether the model was still loading at that point is logged;
//  - LOAD_MS: the load itself.
// Synthetic entries only.
import 'dart:convert';

import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show Key;

import 'v7_common.dart';
import 'sim_common.dart';

String ym(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V9TM';

  testWidgets('v9 timing: model load vs Book figures and a save', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final now = DateTime.now();
    final month = ym(now);
    final m = await startApp(t, locale: 'en', month: month, tab: 4);
    check(!m.modelLoaded && !m.modelLoading, 'no model loaded at the start');
    final book = BookStore.current!;
    final at = isoLocal(now);
    for (var i = 1; i <= 6; i++) {
      await book.apply({'event_id': 'tm-$i', 'received': at, 'source': 'manual', 'rows': [
        {'date': '$month-0$i', 'category': 'food', 'currency': 'JPY', 'amount_jpy': 1000 + i, 'payment_method': 'cash', 'store': '計測店$i', 'claim': false, 'note': 'synthetic', 'status': 'posted'}
      ]});
    }
    m.bookChanged();
    final rowIds = [for (final r in await liveRows()) '${r['row_id']}'];
    await ensureModelFiles(t, 'tm');
    m.checkModel();
    await idle(t, 1000);
    check(m.modelPresent, 'model files present');

    // ---- the load starts; Book and a save at the same time
    final sw = Stopwatch()..start();
    int? loadMs;
    final loading = m.load().then((_) => loadMs = sw.elapsedMilliseconds);
    await t.pump(const Duration(milliseconds: 200));
    log('LOAD started modelLoading=${m.modelLoading}');
    await tapKey(t, 'tab_book', settleMs: 300);
    int? bookMs;
    bool? loadingAtBook;
    await waitFor(t, () {
      if (bookMs == null && rowIds.isNotEmpty && has('book-row-${rowIds.first}')) {
        bookMs = sw.elapsedMilliseconds;
        loadingAtBook = m.modelLoading;
      }
      return bookMs != null;
    }, 'Book figures during the load', seconds: 300, must: false);
    await shot(t, '01-book-during-load');
    final amounts = find.byKey(const Key('book-row-amount')).evaluate().length;
    log('BOOK_MS $bookMs (model loading then: $loadingAtBook; amounts shown $amounts)');
    check(bookMs != null, 'the Book shows its rows while the model loads');

    final wait = 1000 - sw.elapsedMilliseconds;
    if (wait > 0) await t.pump(Duration(milliseconds: wait));
    final saveIssued = sw.elapsedMilliseconds;
    final loadingAtSave = m.modelLoading;
    int? saveMs;
    final save = book.apply({'event_id': 'tm-save', 'received': isoLocal(DateTime.now()), 'source': 'manual', 'rows': [
      {'date': '$month-10', 'category': 'food', 'currency': 'JPY', 'amount_jpy': 777, 'payment_method': 'cash', 'store': '計測保存', 'claim': false, 'note': 'synthetic', 'status': 'posted'}
    ]}).then((r) {
      saveMs = sw.elapsedMilliseconds;
      return r;
    });
    await waitFor(t, () => saveMs != null, 'the save', seconds: 300, must: false);
    final r = saveMs == null ? null : await save;
    log('SAVE_MS $saveMs (issued at $saveIssued ms, model loading then: $loadingAtSave, still loading at the end: ${m.modelLoading}) outcome=${r?['outcome']}');
    check(saveMs != null && r?['outcome'] == 'added', 'the save completes during the load');
    m.bookChanged();
    await waitFor(t, () => loadMs != null, 'model loaded', seconds: 1200, must: false);
    await loading;
    log('LOAD_MS $loadMs loaded=${m.modelLoaded} info=${m.loadInfo.split('\n').take(2).join(' / ')}');
    log('TIMING ${jsonEncode({'book_ms': bookMs, 'save_ms': saveMs, 'save_issued_ms': saveIssued, 'load_ms': loadMs, 'loading_at_book': loadingAtBook, 'loading_at_save': loadingAtSave})}');
    check(m.modelLoaded, 'the model loads');
    await shot(t, '02-after-load');
    endRun('measure');
    expect(failures, isEmpty);
  });
}
