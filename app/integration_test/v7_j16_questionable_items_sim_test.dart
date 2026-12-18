// v7 journey 16: questionable items on the review screen (core item_suspects; core docs/store-and-periods.md
// "Questionable items"), iOS simulator, real core and model (tools/v7-sim.sh j16). Synthetic fast-food receipts
// (integration_test/assets/v7, tools/v7_synth_receipts.py):
//   j16a  set components with bare marks 12 / 12 / 17 in the price column (810+12+12+17+140 = 991 vs ¥950);
//   j16b  one set price printed once, components without a price (the amount_reused shape).
// Both are read; the first whose model answer fails the items-sum check and whose core answer has a
// remove_marked that holds is reviewed ("shape=model"):
//  - the marked items (item_reasons_<n>) are exactly the core's suspects, each with its reason sentence(s);
//  - "Remove N marked items…" (remove_marked) is shown exactly when the core's remove_marked holds;
//  - its sheet lists the marked items (rm_item_<k>) and "Items add up to <before> → <after>" (rm_sum);
//    Cancel changes nothing; Confirm removes them (total unchanged); ONE Undo brings all back; Confirm again;
//    the checks rerun: no marks, no button, the decision "Looks right" (green);
//  - the per-item delete (item_delete_<n>) + Undo (items_undo) restores the item;
//  - Save: final.json and meta.json `item_removals` = the marked items (via "marked", suspect true, their
//    answer indexes and amounts); the book has one row of the printed total.
// The expected marks come from the same pure core op the screen calls (ReceiptStore.itemSuspects on the
// review screen's items and the receipt's OCR lines): read-only, nothing is injected.
// If neither answer has the shape ("shape=fallback", logged): the review screen asks item_suspects only when the
// model's own items failed the sum check (correction_page.dart _sumCheckFailed), so edits cannot raise marks.
// The test then drives what the UI allows with honest input on j16a: adds the 12 / 12 / 17 lines (no marks
// appear, as designed; the core's answer on the edited items is logged), deletes an added line + Undo, removes
// the added lines, deletes one of the model's items, and Save writes `item_removals` (via "item") to final.json
// and meta.json; the book row is the unchanged total.
import 'dart:convert';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/format.dart' show yen;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'lazy_list.dart';
import 'v7_common.dart';
import 'sim_common.dart';

CorrectionPageState reviewState(WidgetTester t) => t.state<CorrectionPageState>(find.byType(CorrectionPage));

/// The review screen's items (name, yen), from the screen's own controllers (the list builds lazily).
List<(String, int?)> screenItems(WidgetTester t) =>
    [for (final f in reviewState(t).items) (f.name.text.trim(), int.tryParse(f.amount.text.trim()))];

String itemsText(List<(String, int?)> items) => jsonEncode([for (final (n, a) in items) [n, a]]);

/// The model's answer failed the items-sum check (what opens the review screen's item_suspects).
bool sumCheckFailed(Processed it) {
  final r = it.result ?? const {};
  if (r['decision'] == 'accept') return false;
  final checks = (((r['check'] as Map?) ?? const {})['checks'] as Map?) ?? const {};
  return ((r['reasons'] as List?) ?? const []).contains('check:items_sum_to_subtotals') || checks['items_sum_to_subtotals'] == false;
}

/// The core's item_suspects for [items] of [it] (the op the review screen calls; pure, writes nothing).
Future<ItemSuspects> coreSuspects(Processed it, List<(String, int?)> items, int? total) {
  final rc = ((it.result?['receipt'] as Map?) ?? const {}).cast<String, Object?>();
  return ReceiptStore.current()!.itemSuspects(
    receipt: {
      ...rc,
      'total': total ?? rc['total'],
      'items': [
        for (final (n, a) in items) {'name': n, 'amount': ?a}
      ],
    },
    lines: ocrBoxLines(it.ocr),
    altOcr: it.extractAltOcr,
  );
}

String suspectsText(ItemSuspects s) => jsonEncode({
      'sum': s.sum,
      'sum_holds': s.sumHolds,
      'targets': s.targets,
      'items': [for (final i in s.items) {'index': i.index, 'amount': i.amount, 'suspect': i.suspect, 'reasons': i.reasons}],
      'remove_marked': s.removeMarked == null ? null : {'remove': s.removeMarked!.remove, 'sum': s.removeMarked!.sum, 'holds': s.removeMarked!.holds},
    });

/// The review form's list (not the receipt view's panes).
Finder formScroll() => find
    .ancestor(of: find.byKey(const ValueKey('items_title'), skipOffstage: false), matching: find.byType(Scrollable, skipOffstage: false))
    .first;

/// [key] is built on the review form, in sight or scrolled away (a default finder skips what is out of sight:
/// the v8 sim's "button text \"\"" with the receipt panel open, 2026-12-13).
bool built(String key) => find.byKey(ValueKey(key), skipOffstage: false).evaluate().isNotEmpty;

/// Scrolls the review form until [key] is built and visible (down first, then up).
Future<bool> reviewShow(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty && editorRowOf(key) != null) {
    await reveal(t, key); // a field / chip of an item's line editor: the item's row is tapped
    return f.evaluate().isNotEmpty;
  }
  if (f.evaluate().isEmpty && editorOpen()) await closeEditor(t); // a key of the record itself
  if (f.evaluate().isEmpty && built(key)) {
    await reveal(t, key);
    await idle(t, 300);
  }
  for (final delta in [150.0, -150.0]) {
    if (f.evaluate().isNotEmpty) break;
    try {
      await t.scrollUntilVisible(f, delta, scrollable: formScroll(), maxScrolls: 30);
    } catch (_) {}
  }
  if (f.evaluate().isEmpty) return false;
  await t.ensureVisible(f.first);
  await idle(t, 300);
  return true;
}

/// Positions of the items the screen shows as marked, with their reason sentences: a marked item's editor lists
/// them (`editor_reason_<sentence>`); the record's row only carries the first one as its note.
Future<Map<int, List<String>>> shownMarks(WidgetTester t) async {
  final out = <int, List<String>>{};
  for (var n = 0; n < reviewState(t).items.length; n++) {
    await reveal(t, 'item_cat_$n'); // opens item n's editor
    final reasons = [
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('editor_reason_')).evaluate())
        (e.widget.key as ValueKey<String>).value.substring('editor_reason_'.length)
    ];
    if (reasons.isNotEmpty) out[n] = reasons;
  }
  await closeEditor(t);
  return out;
}

const reasonSentences = {
  'qty_token': 'Looks like a quantity mark, not a price.',
  'no_price_format': 'Printed without ¥ or a comma, unlike the other prices.',
  'amount_not_printed': 'Not found on the receipt.',
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J16';

  testWidgets('journey 16: questionable items, remove marked, undo, item_removals', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j16');
    final src = ScriptedSource();
    final m = await startV7(t, src);
    await wipeAll(t, m);
    final read = await pickAndRead(t, m, src, [await copyV7('j16a', 'j16a.jpg'), await copyV7('j16b', 'j16b.jpg')]);
    await shot(t, '01-to-review');

    Processed? q;
    ItemSuspects? s0;
    for (final it in read) {
      final rc = (it.result?['receipt'] as Map?) ?? const {};
      final items = [for (final i in (rc['items'] as List?) ?? const []) ('${(i as Map)['name'] ?? ''}'.trim(), (i['amount'] as num?)?.toInt())];
      final s = await coreSuspects(it, items, (rc['total'] as num?)?.toInt());
      final name = it.imagePath.split('/').last;
      log('SHAPE $name sum_check_failed=${sumCheckFailed(it)} core=${suspectsText(s)}');
      if (q == null && sumCheckFailed(it) && s.removeMarked?.holds != null) {
        q = it;
        s0 = s;
      }
    }

    if (q != null) {
      // ================= shape=model: the model's answer has questionable items
      log('J16 shape=model on ${q.imagePath.split('/').last}');
      await openReview(t, q);
      await waitFor(t, () => built('remove_marked') || reviewState(t).suspects != null, 'item_suspects on the screen', seconds: 60, must: false);
      await idle(t, 800);
      // a questionable item: on a phone the receipt panel opens by itself (marked lines in sight), the check
      // sentence stays pinned above the fields
      if (has('photo_strip')) {
        check(has('receipt_view'), 'questionable items: the photo strip shows the receipt');
        check(find.byKey(const ValueKey('decision_text')).hitTestable().evaluate().isNotEmpty, 'the check sentence is on screen with the strip');
      }
      final before = screenItems(t);
      final total0 = fieldText(t, 'total');
      final rm = s0!.removeMarked!;
      final suspectIdx = {for (final i in s0.items) if (i.suspect) i.index};
      log('items ${itemsText(before)} total=$total0 core suspects=$suspectIdx remove_marked=${rm.remove} -> ${rm.sum} (${rm.holds})');

      // ---- the marks and their sentences
      final marks = await shownMarks(t);
      log('MARKS shown ${jsonEncode(marks.map((k, v) => MapEntry('$k', v)))}');
      check(marks.keys.toSet().containsAll(suspectIdx) && suspectIdx.containsAll(marks.keys), 'the marked items are exactly the core\'s suspects $suspectIdx');
      var sentencesOk = marks.isNotEmpty;
      for (final e in marks.entries) {
        final codes = s0.item(e.key)?.reasons ?? const [];
        for (final code in codes) {
          // the editor's reasons carry no code in their key: a code is matched by its sentence
          final want = reasonSentences[code];
          final shown = want != null
              ? e.value.where((x) => x == want).firstOrNull
              : code == 'amount_reused'
                  ? e.value.where((x) => x.startsWith('This price is printed')).firstOrNull
                  : e.value.where((x) => x.isNotEmpty).firstOrNull;
          final ok = shown != null && shown.isNotEmpty && !shown.startsWith('Marked by the check');
          if (!ok) log('reason $code of item ${e.key}: shown "$shown" want "${want ?? '(a sentence)'}"');
          sentencesOk &= ok;
        }
      }
      check(sentencesOk, 'every marked item shows one plain sentence per reason');
      if (q.imagePath.endsWith('j16a.jpg')) {
        check(marks.values.any((v) => v.contains(reasonSentences['qty_token'])), 'j16a: "Looks like a quantity mark, not a price." shown');
      }
      // ---- "Remove N marked items…" exactly when remove_marked holds
      final k = rm.remove.length;
      await reviewShow(t, 'remove_marked');
      check(has('remove_marked'), '"Remove $k marked items…" shown (the core\'s remove_marked holds: ${rm.holds})');
      final label = textUnder('remove_marked');
      log('button: "$label"');
      check(label == (k == 1 ? 'Remove 1 marked item…' : 'Remove $k marked items…'), 'the button says "Remove $k marked items…"');
      await shot(t, '02-marked');

      // ---- the sheet: items, before -> after; Cancel changes nothing
      await tapKey(t, 'remove_marked', settleMs: 1500);
      check(has('remove_marked_sheet'), 'the confirm sheet opens');
      final sheetNames = [
        for (var j = 0; has('rm_item_$j'); j++)
          find.descendant(of: find.byKey(ValueKey('rm_item_$j')), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).first
      ];
      final markedNames = [for (final i in rm.remove) before[i].$1.isEmpty ? '—' : before[i].$1];
      final sumText = textUnder('rm_sum'), targetText = textUnder('rm_target');
      log('SHEET items=${jsonEncode(sheetNames)} sum="$sumText" target="$targetText"');
      check(jsonEncode(sheetNames) == jsonEncode(markedNames), 'the sheet lists the marked items ${jsonEncode(markedNames)}');
      check(sumText == 'Items add up to ${yen(s0.sum)} → ${yen(rm.sum)}', 'the sheet shows "Items add up to ${yen(s0.sum)} → ${yen(rm.sum)}"');
      check(targetText.contains(yen(rm.sum)), 'the sheet names the printed figure ${yen(rm.sum)}');
      await shot(t, '03-sheet');
      await tapKey(t, 'rm_cancel', settleMs: 1200);
      check(!has('remove_marked_sheet') && itemsText(screenItems(t)) == itemsText(before) && !has('items_removed'), 'Cancel: nothing removed');

      // ---- Confirm removes them; one Undo brings all back
      await reviewShow(t, 'remove_marked');
      await tapKey(t, 'remove_marked', settleMs: 1500);
      await tapKey(t, 'rm_confirm', settleMs: 2000);
      final after = screenItems(t);
      final kept = [for (final (i, x) in before.indexed) if (!rm.remove.contains(i)) x];
      log('after Confirm ${itemsText(after)}');
      check(itemsText(after) == itemsText(kept), 'Confirm removes the $k marked items');
      check(fieldText(t, 'total') == total0, 'the total is unchanged ($total0)');
      await reviewShow(t, 'items_removed');
      check(has('items_removed') && textUnder('items_removed').contains('$k items removed.'), '"$k items removed." with Undo');
      await shot(t, '04-removed');
      await tapKey(t, 'items_undo', settleMs: 1500);
      check(itemsText(screenItems(t)) == itemsText(before) && !has('items_removed'), 'one Undo restores all $k items in place');
      await waitFor(t, () => built('remove_marked'), 'marks back after Undo', seconds: 30, must: false);
      await reviewShow(t, 'remove_marked');
      check(has('remove_marked'), 'after Undo the button is back');
      await tapKey(t, 'remove_marked', settleMs: 1500);
      await tapKey(t, 'rm_confirm', settleMs: 2000);
      check(itemsText(screenItems(t)) == itemsText(kept), 'Confirm again: removed');

      // ---- the checks rerun: no marks, no button, green
      await waitFor(t, () => reviewState(t).suspects?.sumHolds == true, 'checks rerun', seconds: 30, must: false);
      await idle(t, 800);
      final s1 = await coreSuspects(q, screenItems(t), int.tryParse(total0));
      log('core on the kept items: ${suspectsText(s1)}');
      check(s1.sumHolds && !s1.items.any((i) => i.suspect), 'the core: the kept items add up, none marked');
      final marks1 = await shownMarks(t);
      await reviewShow(t, 'items_title');
      check(marks1.isEmpty && !built('remove_marked'), 'no marks and no "Remove…" after the checks rerun');
      // phone: the sentence is pinned above the fields (no scrolling); wide: it heads the fields' list
      if (find.byKey(const ValueKey('decision')).hitTestable().evaluate().isEmpty) {
        await t.scrollUntilVisible(find.byKey(const ValueKey('decision')), -300, scrollable: formScroll());
      }
      final decision = textOf(t, 'decision_text');
      log('decision: "$decision"');
      check(decision == 'Looks right', 'the receipt turns green ("Looks right")');
      await shot(t, '05-green');

      // ---- the per-item delete + Undo
      final n = screenItems(t).length - 1;
      await reviewShow(t, 'item_delete_$n');
      final beforeDel = screenItems(t);
      await tapKey(t, 'item_delete_$n', settleMs: 1500);
      check(screenItems(t).length == beforeDel.length - 1 && !screenItems(t).contains(beforeDel[n]), 'the delete button removes "${beforeDel[n].$1}"');
      await reviewShow(t, 'items_undo');
      check(textUnder('items_removed').contains('1 item removed.'), '"1 item removed." with Undo');
      await shot(t, '06-item-deleted');
      await tapKey(t, 'items_undo', settleMs: 1500);
      check(itemsText(screenItems(t)) == itemsText(beforeDel), 'Undo brings the deleted item back in place');

      // ---- Save: item_removals in final.json and meta.json; the book row
      final saveText = await saveAndClose(t, '07-saved');
      check(saveText.contains('Saved'), 'saved');
      final fin = folderJson(q, 'final.json'), meta = folderJson(q, 'meta.json');
      final removals = ((fin['item_removals'] as List?) ?? const []).cast<Map>();
      log('final.item_removals=${jsonEncode(fin['item_removals'])} meta.item_removals=${jsonEncode(meta['item_removals'])} '
          'final.items=${jsonEncode((fin['receipt'] as Map?)?['items'])}');
      check(removals.length == k && removals.every((r) => r['via'] == 'marked' && r['suspect'] == true),
          'final.json item_removals: $k items, via "marked", suspect');
      check(jsonEncode([for (final r in removals) r['index']]) == jsonEncode(rm.remove) &&
              jsonEncode([for (final r in removals) r['amount']]) == jsonEncode([for (final i in rm.remove) before[i].$2]),
          'final.json item_removals: the answer indexes ${rm.remove} and their amounts');
      check(jsonEncode(meta['item_removals']) == jsonEncode(fin['item_removals']), 'meta.json item_removals == final.json');
      check(((fin['receipt'] as Map?)?['items'] as List?)?.length == kept.length, 'final.json receipt keeps ${kept.length} items');
      final rows = await rowsOfItem(q);
      log('ROWS ${rowsText(rows)}');
      check(rows.length == 1 && '${rows.single['amount_jpy']}' == total0, 'the book: one row of the printed total ¥$total0');
      endRun('j16 shape=model');
    } else {
      // ================= shape=fallback: no questionable answer from the model
      final a = read.first;
      log('J16 shape=fallback: the model\'s items add up on both receipts (no item_suspects marks); the review screen '
          'asks for marks only when the model\'s own items failed the sum check, so the marks, "Remove N marked items…" '
          'and its sheet are NOT exercised in this run (SKIP). Driving the UI with honest edits on j16a.');
      await openReview(t, a);
      await idle(t, 1500);
      final total0 = fieldText(t, 'total');
      final model = screenItems(t);
      log('items ${itemsText(model)} total=$total0');
      // add the lines 12 / 12 / 17 as a user would
      const added = [('ポテトM', 12), ('ドリンクM', 12), ('ナゲット5P', 17)];
      for (final (name, yenv) in added) {
        await reviewShow(t, 'item_add');
        await tapKey(t, 'item_add', settleMs: 1000);
        final n = screenItems(t).length - 1;
        await reviewShow(t, 'item_name_$n');
        await enterField(t, 'item_name_$n', name);
        await enterField(t, 'item_amount_$n', '$yenv');
      }
      final edited = screenItems(t);
      log('edited ${itemsText(edited)}');
      check(edited.length == model.length + 3 && itemsText(edited.sublist(model.length)) == itemsText([for (final (n, v) in added) (n, v)]),
          'three lines added: 12 / 12 / 17');
      final sEdited = await coreSuspects(a, edited, int.tryParse(total0));
      log('core on the edited items (not shown by design): ${suspectsText(sEdited)}');
      final marks = await shownMarks(t);
      await reviewShow(t, 'items_title');
      check(marks.isEmpty && !built('remove_marked'), 'no marks on user-added lines (the screen marks only a model answer that failed the sum check)');
      await shot(t, '02-fallback-added');
      // per-item delete + Undo on an added line
      final last = edited.length - 1;
      await reviewShow(t, 'item_delete_$last');
      await tapKey(t, 'item_delete_$last', settleMs: 1500);
      check(itemsText(screenItems(t)) == itemsText(edited.sublist(0, last)), 'the delete button removes the added 17 line');
      await reviewShow(t, 'items_undo');
      check(textUnder('items_removed').contains('1 item removed.'), '"1 item removed." with Undo');
      await tapKey(t, 'items_undo', settleMs: 1500);
      check(itemsText(screenItems(t)) == itemsText(edited), 'Undo brings it back');
      // remove the three added lines again, then one of the model's items
      for (var i = 0; i < 3; i++) {
        final n = screenItems(t).length - 1;
        await reviewShow(t, 'item_delete_$n');
        await tapKey(t, 'item_delete_$n', settleMs: 1200);
      }
      check(itemsText(screenItems(t)) == itemsText(model), 'the added lines removed');
      final victim = model.length - 1;
      await reviewShow(t, 'item_delete_$victim');
      await tapKey(t, 'item_delete_$victim', settleMs: 1200);
      check(fieldText(t, 'total') == total0, 'the total is unchanged ($total0)');
      await shot(t, '03-fallback-model-item-deleted');
      final saveText = await saveAndClose(t, '04-fallback-saved');
      check(saveText.contains('Saved'), 'saved');
      final fin = folderJson(a, 'final.json'), meta = folderJson(a, 'meta.json');
      final removals = ((fin['item_removals'] as List?) ?? const []).cast<Map>();
      log('final.item_removals=${jsonEncode(fin['item_removals'])} meta.item_removals=${jsonEncode(meta['item_removals'])}');
      check(removals.length == 1 && removals.single['via'] == 'item' && removals.single['index'] == victim &&
              removals.single['name'] == model[victim].$1 && removals.single['amount'] == model[victim].$2,
          'final.json item_removals: the deleted model item (index $victim, via "item"); the added lines are not recorded');
      check(jsonEncode(meta['item_removals']) == jsonEncode(fin['item_removals']), 'meta.json item_removals == final.json');
      final rows = await rowsOfItem(a);
      log('ROWS ${rowsText(rows)}');
      check(rows.length == 1 && '${rows.single['amount_jpy']}' == total0, 'the book: one row of the unchanged total ¥$total0');
      endRun('j16 shape=fallback');
    }
    await showBookAndSummary(t, '08');
    expect(failures, isEmpty);
  });
}
