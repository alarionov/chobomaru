// v9 Design A review journey, iOS simulator, real core + real model (tmp/v9-scripts/v9-sim.sh stage designa).
// The synthetic receipt synth1 (CHOBO_IMAGES_DIR) is read, its review screen (the read-only record) is checked:
//  - the banner (green "looks right" or blue naming the thing, with its button banner_action);
//  - the line editors: line_total / line_date / line_shop open a pushed editor (line_editor) and Done closes it;
//  - the Checked block (checked, checked_toggle, checked_fact_*): only core facts;
// then Save; the Book row's detail shows the entry with NO flags (no banner, no editor reasons); after an amount
// edit in the Book (update_row, as the Book's edit sheet does) the detail shows the 「帳簿で変更」 line
// (detail-adjustment-0, bookChangedInBook) and the items stay as read. Japanese UI. Synthetic only.
import 'dart:convert';

import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'lazy_list.dart';
import 'v7_common.dart';
import 'sim_common.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V9DA';

  testWidgets('v9 design A review', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'da');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-05');
    await m.setPref('locale', 'ja');
    await idle(t, 1500);
    await wipeAll(t, m);
    final it = (await pickAndRead(t, m, src, [await copyImage('synth1', 'da-synth1.jpg')])).single;
    await openReview(t, it);
    await idle(t, 1500);

    // ---- banner, Checked block. Green (nothing to check): the banner itself opens the Checked list (decision_toggle),
    // no button; blue: a button naming the thing (banner_action) and the Checked block shown collapsed under it.
    check(has('decision') && has('decision_text'), 'the banner (decision)');
    final blue = has('banner_action');
    final banner = [for (final k in ['decision_text', 'decision_body']) if (has(k)) t.widget<Text>(find.byKey(ValueKey(k))).data];
    log('BANNER kind=${blue ? 'check (button)' : 'ok (no button)'} texts=${jsonEncode(banner)}');
    await shot(t, '01-review');
    if (!blue) {
      check(has('decision_toggle'), 'a green banner opens the Checked list');
      await tapKey(t, 'decision_toggle', settleMs: 1000);
    } else {
      if (!has('checked')) await reveal(t, 'checked');
      await tapKey(t, 'checked_toggle', settleMs: 1000);
    }
    check(has('checked'), 'the Checked block');
    final facts = [for (var i = 0; i < 20; i++) if (has('checked_fact_$i')) i].length;
    log('CHECKED facts=$facts text=${has('checked_text') ? t.widget<Text>(find.byKey(const ValueKey('checked_text'))).data : null}');
    check(facts > 0, 'the Checked block lists core facts ($facts)');
    await shot(t, '02-checked');

    // ---- line editors
    for (final k in ['line_total', 'line_date', 'line_shop']) {
      if (!has(k)) await reveal(t, k);
      if (!has(k)) {
        check(false, 'the record line $k');
        continue;
      }
      await tapKey(t, k, settleMs: 1500);
      final ok = has('line_editor');
      check(ok, 'tapping $k opens its line editor');
      await shot(t, '03-editor-$k');
      if (has('editor_done')) await tapKey(t, 'editor_done', settleMs: 1200);
      check(!has('line_editor'), 'Done closes the $k editor (nothing saved yet)');
    }

    // ---- Save, then the Book row: no flags
    final saved = await saveAndClose(t, '04-saved');
    check(saved.contains('Saved') || saved.contains('保存') || saved.contains('追加'), 'saved ("$saved")');
    final rows = await rowsOfItem(it);
    check(rows.isNotEmpty, 'the receipt is in the book (${rows.length} rows)');
    if (rows.isEmpty) {
      endRun('designa');
      expect(failures, isEmpty);
      return;
    }
    final row = rows.first;
    final rowId = '${row['row_id']}';
    log('ROW ${jsonEncode(row)}');
    await m.setPref('book_month', '${row['date']}'.substring(0, 7));
    m.bookChanged();
    await tapKey(t, 'tab_book', settleMs: 1500);
    await waitFor(t, () => has('book-row-$rowId'), 'the Book row', seconds: 30, must: false);
    if (!has('book-row-$rowId')) await reveal(t, 'book-row-$rowId');
    await tapKey(t, 'book-row-$rowId', settleMs: 2000);
    check(has('detail-receipt') || has('detail-line-total'), 'the row detail opens');
    check(!has('banner_action') && !find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('editor_reason_')).evaluate().isNotEmpty,
        'a saved entry shows no flags (no banner, no flagged reasons)');
    check(!has('detail-adjustment-0'), 'no 「帳簿で変更」 line before any Book edit');
    await shot(t, '05-detail');
    await backToRoot(t);

    // ---- an amount edit in the Book: the 「帳簿で変更」 line, items as read
    final amt = (row['amount_jpy'] as num).toInt();
    final r = await BookStore.current!.updateRow(rowId, {'amount_jpy': amt - 300}, DateTime.now());
    log('update_row -> ${jsonEncode(r)}');
    m.bookChanged();
    await idle(t, 1200);
    await tapKey(t, 'tab_book', settleMs: 1500);
    if (!has('book-row-$rowId')) await reveal(t, 'book-row-$rowId');
    await tapKey(t, 'book-row-$rowId', settleMs: 2000);
    if (!has('detail-adjustment-0')) await reveal(t, 'detail-adjustment-0');
    final adj = has('detail-adjustment-0');
    final adjText = adj
        ? find.descendant(of: find.byKey(const Key('detail-adjustment-0')), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList()
        : const [];
    log('ADJUSTMENT shown=$adj texts=${jsonEncode(adjText)}');
    check(adj && adjText.contains('帳簿で変更'), 'the detail shows the 「帳簿で変更」 line after the amount edit');
    check(adjText.any((s) => '$s'.contains('300')), 'the line carries the -300 difference (${jsonEncode(adjText)})');
    await shot(t, '06-detail-changed-in-book');
    await backToRoot(t);
    endRun('designa');
    expect(failures, isEmpty);
  });
}
