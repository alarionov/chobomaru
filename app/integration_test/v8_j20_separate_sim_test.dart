// v8 journey 20: "Separate purchases" is remembered (core pass15 duplicates_resolve separate), iOS simulator,
// real core (tools/v8-sim.sh j20a j20b; the app stays installed between the stages, so j20b is a relaunch).
//  j20a: an empty book; two invented manual entries with the same shop, date and amount (posted to the core: the
//        journey is about Find duplicates, not the form) -> both counted -> Book > Find duplicates lists them as
//        one same-content group -> "Separate purchases" -> the group is gone, both entries stay.
//  j20b: relaunch -> Find duplicates does not propose the pair again ("No duplicates"); both entries still there.
// Invented data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'v8_common.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'j20a');
const shop = 'テスト青果店', date = '2026-06-10';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V8J20';

  testWidgets('journey 20 $stage: a same-content pair marked separate is not proposed again after a relaunch', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v8j20');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-06');
    switch (stage) {
      case 'j20a':
        await wipeAll(t, m);
        final a = await postManual('j20-manual-a', date, 480, shop), b = await postManual('j20-manual-b', date, 480, shop);
        check(a['outcome'] == 'added' && b['outcome'] == 'added', 'both entries counted at once (outcome added)');
        m.bookChanged();
        await idle(t, 800);
        await openFindDuplicates(t);
        final (exact, content) = await dupGroups();
        final g = content.isEmpty ? const <String, Object?>{} : content.single;
        check(exact.isEmpty && content.length == 1 && ((g['entries'] as List?) ?? const []).length == 2,
            'Find duplicates: one same-content group of the two entries (manual entries are never exact copies)');
        final key = '${g['key']}';
        check(has('dup-group-$key') && has('dup-separate-$key'), 'the group card offers "Separate purchases"');
        await shot(t, '01-same-content');
        await tapInDuplicates(t, 'dup-separate-$key');
        await idle(t, 1500);
        final (exact2, content2) = await dupGroups();
        check(exact2.isEmpty && content2.isEmpty, 'after "Separate purchases": the group is gone');
        check((await liveRows()).length == 2, 'both entries stay in the book');
        await shot(t, '02-separate');
        await backToRoot(t);
      case 'j20b':
        final rows = await liveRows();
        log('ROWS ${rowsText(rows)}');
        check(rows.length == 2 && rows.every((r) => r['store'] == shop && r['amount_jpy'] == 480), 'relaunch: both entries still there');
        await openFindDuplicates(t);
        final (exact, content) = await dupGroups();
        check(exact.isEmpty && content.isEmpty, 'relaunch: the pair is not proposed again (remembered by the core)');
        check(has('dup-none'), 'relaunch: Find duplicates says there are none');
        await shot(t, '03-relaunch-none');
        await backToRoot(t);
      default:
        fail('unknown CHOBO_STAGE $stage');
    }
    endRun(stage);
    expect(failures, isEmpty);
  });
}
