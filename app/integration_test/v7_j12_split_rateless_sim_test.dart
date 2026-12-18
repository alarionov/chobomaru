// v7 journey 12: split preview with an item without a tax rate, iOS simulator, real core and model
// (tools/v7-sim.sh j12). Synthetic receipts (integration_test/assets/v7):
//  A. j12a, one tax rate (10 %, 洗濯洗剤 ¥440 + 単3電池 ¥660 = ¥1,100): 洗剤's rate set to 10, 電池's rate
//     cleared and 電池 moved to another category -> the preview says "tax rate not printed, 10% assumed"
//     (split_rate_assumed_<i>) -> Save -> the book rows per category == the preview == 電池 ¥660 / the rest ¥440.
//  B. j12b, two rates (食パン ¥540 8 % + 洗濯洗剤 ¥330 10 % + 単3電池 ¥440): rates 8 / 10 set, 電池's cleared
//     and moved -> "Tax rate not read for 単3電池: split by amount" (split_rate_unknown) -> Save -> rows ==
//     preview == 電池 ¥440 / the rest ¥870.
// The item rates are typed on the review screen so the case does not depend on what the model read.
import 'dart:convert';

import 'package:chobomaru/app/app_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

/// One receipt: rates set ([rates]: item name part -> rate, null = cleared), [moved] moved to another category.
Future<void> splitCase(WidgetTester t, AppModel m, Processed it, String tagName,
    {required Map<String, int?> rates, required String moved, required int movedYen, required int total, required bool assumed}) async {
  await openReview(t, it);
  final idx = {for (final k in rates.keys) k: itemIndex(t, k)};
  log('$tagName items=${itemCount()} index=${jsonEncode(idx)} total="${fieldText(t, 'total')}"');
  check(idx.values.every((i) => i >= 0) && itemCount() == rates.length, '$tagName: the review screen lists the ${rates.length} items');
  if (!idx.values.every((i) => i >= 0)) {
    await shot(t, '$tagName-items-missing');
    await backToRoot(t);
    return;
  }
  if (fieldText(t, 'total') != '$total') await enterField(t, 'total', '$total');
  for (final e in rates.entries) {
    await enterField(t, 'item_tax_${idx[e.key]}', e.value == null ? '' : '${e.value}');
  }
  final n = idx[moved]!;
  check(fieldText(t, 'item_tax_$n').isEmpty, '$tagName: $moved has no tax rate');
  final rowsBefore = (await liveRows()).length;
  final main = m.categoryOf(it), other = otherThan(main);
  await moveItem(t, n, other);
  await waitFor(t, () => has('split_preview') || has('split_refused'), 'split preview', seconds: 60, must: false);
  await idle(t, 1500);
  await reveal(t, has('split_refused') ? 'split_refused' : 'split_preview');
  await idle(t, 500);
  final parts = splitParts();
  final assumedText = textOf(t, 'split_rate_assumed_$n'), unknownText = textOf(t, 'split_rate_unknown');
  final unalloc = textOf(t, 'split_unallocated');
  log('$tagName preview parts=${jsonEncode(parts)} assumed="$assumedText" unknown="$unknownText" unallocated="$unalloc" refused=${has('split_refused')}');
  check(has('split_preview') && !has('split_refused'), '$tagName: the split preview is shown (no refusal) with the rate left empty');
  check(parts.length == 2 && parts.containsKey(other) && parts.containsKey(main), '$tagName: preview parts $main + $other');
  check(parts.values.fold<int>(0, (a, b) => a + b) == total, '$tagName: preview parts sum to ¥$total');
  if (assumed) {
    check(assumedText != null && assumedText.contains('10% assumed') && assumedText.contains(moved), '$tagName: "$moved: tax rate not printed, 10% assumed"');
    check(unknownText == null, '$tagName: no "split by amount" line');
  } else {
    check(unknownText != null && unknownText.contains('split by amount') && unknownText.contains(moved), '$tagName: "Tax rate not read for $moved: split by amount"');
    check(!find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('split_rate_assumed_')).evaluate().isNotEmpty,
        '$tagName: no "rate assumed" line');
  }
  if (unalloc == null) check(parts[other] == movedYen && parts[main] == total - movedYen, '$tagName: $other ¥$movedYen, $main ¥${total - movedYen}');
  check((await liveRows()).length == rowsBefore, '$tagName: nothing saved by the preview');
  await shot(t, '$tagName-preview');
  final s = await saveAndClose(t, '$tagName-saved');
  check(s.contains('Saved'), '$tagName saved');
  final rows = await rowsOfItem(it);
  log('$tagName rows ${rowsText(rows)}');
  final byCat = <String, int>{for (final r in rows) '${r['category']}': (r['amount_jpy'] as num).toInt()};
  check(rows.length == 2 && jsonEncode(Map.fromEntries(byCat.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) ==
      jsonEncode(Map.fromEntries(parts.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))), '$tagName: book rows per category == the preview');
  check(rows.map((r) => r['event_id']).toSet().length == 1 && rows.map((r) => r['purchase_id']).toSet().length == 1,
      '$tagName: the rows are one event, one purchase');
  check(rows.every((r) => r['date'] == it.result?['date_iso']), '$tagName: rows dated ${it.result?['date_iso']}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J12';

  testWidgets('journey 12: split with an item without a tax rate', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j12');
    final src = ScriptedSource();
    final m = await startV7(t, src);
    await wipeAll(t, m);
    final items = await pickAndRead(t, m, src, [await copyV7('j12a', 'j12a.jpg'), await copyV7('j12b', 'j12b.jpg')]);
    await shot(t, '01-to-review');
    check((await liveRows()).isEmpty, 'nothing saved after reading');
    await splitCase(t, m, items[0], 'j12a', rates: {'洗剤': 10, '電池': null}, moved: '電池', movedYen: 660, total: 1100, assumed: true);
    await splitCase(t, m, items[1], 'j12b', rates: {'パン': 8, '洗剤': 10, '電池': null}, moved: '電池', movedYen: 440, total: 1310, assumed: false);
    final rows = await liveRows();
    log('ROWS ${rowsText(rows)}');
    check(rows.length == 4 && rows.fold<num>(0, (a, r) => a + (r['amount_jpy'] as num)) == 2410, 'the book: 4 rows, ¥2,410');
    await showBookAndSummary(t, '02');
    endRun('j12');
    expect(failures, isEmpty);
  });
}
