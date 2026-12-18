// v8 journey 19: the same receipt scanned three times (core pass15 counts every scan), iOS simulator, real core
// and model (tools/v8-sim.sh j19). Synthetic synth1 (out/p3-images), three byte-identical copies:
//  - three photos chosen, read; Approve green saves all three at once (three ¥1,569 entries, no question);
//  - Book > Find duplicates: one exact copy (reason same_image) with two extra copies, the earliest kept;
//  - "Remove extra copies (keep the earliest)" -> the sheet -> Confirm: one entry left, the earliest one;
//  - Undo on the snackbar: all three back (one undo step);
//  - removed again; the Book and the Summary show one ¥1,569.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'v8_common.dart';
import 'sim_common.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V8J19';

  testWidgets('journey 19: three copies of one receipt -> Find duplicates -> remove extra copies -> Undo', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v8j19');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-05');
    await wipeAll(t, m);

    // ---- 1. three scans of the same receipt: three entries at once
    final its = await pickAndRead(t, m, src, [for (final n in ['a', 'b', 'c']) await copyImage('synth1', 'j19-$n.jpg')]);
    check(its.every((i) => i.status == 'accept'), 'the three copies read as accept (got ${its.map((i) => i.status).toList()})');
    await tapKey(t, 'approve_green', settleMs: 2500);
    await waitFor(t, () => its.every((i) => i.reviewed == 'saved'), 'three saved', seconds: 120, must: false);
    var rows = await liveRows();
    log('ROWS ${rowsText(rows)}');
    check(rows.length == 3 && rows.every((r) => r['amount_jpy'] == 1569), 'three entries of ¥1,569, saved at once (no duplicate question)');
    await shot(t, '01-three-saved');
    hideSnack();

    // ---- 2. Find duplicates: one exact copy, two to remove, the earliest kept
    await openFindDuplicates(t);
    final (exact, content) = await dupGroups();
    final g = exact.isEmpty ? const <String, Object?>{} : exact.single;
    final keep = (g['keep'] as Map?) ?? const {};
    final remove = (g['remove'] as List?) ?? const [];
    check(exact.length == 1 && content.isEmpty && g['reason'] == 'same_image' && remove.length == 2,
        'Find duplicates: one exact copy (the same photo), two extra copies');
    // the earliest arrival is kept (added_at, then the store's order)
    final earliest = '${keep['row_id']}';
    check(remove.every((e) => '${(e as Map)['added_at']}'.compareTo('${keep['added_at']}') >= 0), 'the copy kept is the earliest entry ($earliest)');
    check(has('dup-exact-${g['key']}') && has('dup-exact-remove'), 'the screen lists the copy and "Remove extra copies"');
    await shot(t, '02-find-duplicates');

    // ---- 3. remove the extra copies, then Undo
    await tapInDuplicates(t, 'dup-exact-remove');
    await confirmRemoval(t, '03-confirm');
    rows = await liveRows();
    log('after remove ROWS ${rowsText(rows)}');
    check(rows.length == 1 && rows.single['row_id'] == earliest, 'one entry left: the earliest');
    await shot(t, '04-removed');
    await snackUndo(t, 'dup-removed-snack');
    await idle(t, 1500);
    rows = await liveRows();
    log('after undo ROWS ${rowsText(rows)}');
    check(rows.length == 3, 'Undo: all three entries back (one undo step)');
    await shot(t, '05-undone');
    hideSnack();
    await idle(t, 1000);

    // ---- 4. removed again; Book and Summary
    final (exact2, _) = await dupGroups();
    check(exact2.length == 1, 'after Undo the copy is listed again');
    await tapInDuplicates(t, 'dup-exact-remove');
    await confirmRemoval(t, '06-confirm-again');
    rows = await liveRows();
    check(rows.length == 1 && rows.single['row_id'] == earliest, 'removed again: one entry, the earliest');
    final (exact3, content3) = await dupGroups();
    check(exact3.isEmpty && content3.isEmpty, 'Find duplicates: nothing left');
    await backToRoot(t);
    final doc = await monthDoc('2026-05');
    check(doc['total'] == 1569, 'Summary May total ¥1,569 (got ${doc['total']})');
    await showBookAndSummary(t, '07');
    endRun('j19');
    expect(failures, isEmpty);
  });
}
