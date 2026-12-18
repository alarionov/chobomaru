// v8 journey 22: one item of a saved receipt moved to another category from its Book entry (core pass15
// set_item_category), with Undo, iOS simulator, real core and model (tools/v8-sim.sh j22). Synthetic j12a
// (integration_test/assets/v7: 洗濯洗剤 ¥440 + 単3電池 ¥660, total ¥1,100):
//  - read and saved (its items in one category: one book entry of ¥1,100);
//  - Book > the entry: the drawn receipt and its items; tapping an item opens "Move <item> (¥…) to:";
//  - another category picked: the snackbar says the amount moving ("¥440: <from> → <to>"), the core splits the
//    receipt (¥660 stays, ¥440 in the new category), the Summary follows; no rule is proposed;
//  - Undo on the snackbar: one entry of ¥1,100 in the first category again.
import 'dart:convert';

import 'package:chobomaru/screens/book/row_detail_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v8_common.dart';
import 'sim_common.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V8J22';

  testWidgets('journey 22: an item recategorised from the Book entry, with Undo', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v8j22');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-06');
    await wipeAll(t, m);
    if (m.offerItemRules) await m.setOfferItemRules(false); // the default: no rule prompt after an item edit

    // ---- 1. j12a read and saved
    final it = (await pickAndRead(t, m, src, [await copyV7('j12a', 'j22-j12a.jpg')])).single;
    await openReview(t, it);
    final saved = await saveAndClose(t, '01-saved');
    check(saved.contains('Saved'), 'j12a saved');
    var rows = await rowsOfItem(it);
    log('ROWS ${rowsText(rows)}');
    check(rows.fold<num>(0, (a, r) => a + (r['amount_jpy'] as num)) == 1100, 'the book: ¥1,100 for j12a');
    if (rows.length != 1) {
      log('j12a was saved split already (${rows.length} rows): the journey moves an item of the first row');
    }
    final row = rows.first, from = '${row['category']}';

    // ---- 2. the Book entry: its items
    await tapKey(t, 'tab_book', settleMs: 1500);
    await tapKey(t, 'book-row-${row['row_id']}', settleMs: 2500);
    await waitFor(t, () => has('detail-receipt') || has('detail-item-0'), 'the entry\'s receipt', seconds: 30, must: false);
    final items = find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^detail-item-\d+$').hasMatch((w.key as ValueKey<String>).value));
    final itemKeys = [for (final e in items.evaluate()) ((e.widget.key as ValueKey<String>).value)];
    log('items on the entry: $itemKeys');
    check(itemKeys.length >= 2, 'the entry lists the receipt\'s items (${itemKeys.length})');
    await shot(t, '02-entry-items');
    if (itemKeys.isEmpty) {
      endRun('j22');
      expect(failures, isEmpty);
      return;
    }
    final k = itemKeys.first;
    await t.scrollUntilVisible(find.byKey(ValueKey(k)), 200, scrollable: find.descendant(of: find.byType(RowDetailPage), matching: find.byType(Scrollable)).first);
    await tapKey(t, k, settleMs: 1500);
    check(has('detail-item-picker'), 'tapping an item opens the category choice');
    await shot(t, '03-picker');
    final to = from == 'hobbies' ? 'daily_goods' : 'hobbies';
    final toKey = find.byKey(ValueKey('detail-item-to-$to'));
    await t.scrollUntilVisible(toKey, 120, scrollable: find.descendant(of: find.byKey(const ValueKey('detail-item-picker')), matching: find.byType(Scrollable)).first);
    await tapKey(t, 'detail-item-to-$to', settleMs: 2000);

    // ---- 3. the amount moving, the core's split
    final snack = textUnder('detail-item-moved');
    log('snackbar "$snack"');
    check(has('detail-item-moved') && snack.contains('→') && snack.contains('¥'), 'the snackbar says the amount moving ("$snack")');
    check(!has('item_rule_0') && !hasText('Always file'), 'no rule is proposed after the item edit');
    rows = await rowsOfItem(it);
    log('after the move ROWS ${rowsText(rows)}');
    final byCat = <String, num>{};
    for (final r in rows) {
      byCat['${r['category']}'] = (byCat['${r['category']}'] ?? 0) + (r['amount_jpy'] as num);
    }
    final moved = digits(snack.split(':').first);
    check(byCat[to] == moved && byCat.values.fold<num>(0, (a, b) => a + b) == 1100, 'the core moved ¥$moved to $to; the receipt still totals ¥1,100 (${jsonEncode(byCat)})');
    await shot(t, '04-moved');

    // ---- 4. Undo
    check(has('detail-item-undo'), 'the snackbar offers Undo');
    await tapKey(t, 'detail-item-undo', settleMs: 2000);
    rows = await rowsOfItem(it);
    log('after Undo ROWS ${rowsText(rows)}');
    check(!rows.any((r) => r['category'] == to) && rows.fold<num>(0, (a, r) => a + (r['amount_jpy'] as num)) == 1100,
        'Undo: the item is back in $from (nothing left in $to, ¥1,100 in all)');
    check(has('detail-item-undone'), 'Undo is said');
    await shot(t, '05-undone');
    await backToRoot(t);
    await showBookAndSummary(t, '06');
    endRun('j22');
    expect(failures, isEmpty);
  });
}
