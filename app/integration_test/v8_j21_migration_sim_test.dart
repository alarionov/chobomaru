// v8 journey 21: an old book is updated off the launch path (core pass15 deferred migration), iOS simulator, real
// core (tools/v8-sim.sh j21a j21b; the app stays installed between the stages).
//  j21a: no app run. The app's book (Documents/book/) is replaced by a schema-5 book made by this core stopped at
//        schema 5 (store_open schema_target 5, the way rc2_j8_test.dart seeds old layouts), set up as the app does,
//        with three invented manual entries.
//  j21b: launch -> the book opens deferred, migration_status says pending -> "Updating your book…" (the shell's
//        panel, with the version step "Updating from version 5 to version <latest>") while the core migrates to
//        its schema_latest -> the pre-migration copy is written -> the book works: the three entries, the Summary
//        total, Find duplicates available (it needs the latest schema), a new manual entry counted.
// Invented data only.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/store/book_migrator.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'onboarding_skip.dart';
import 'v8_common.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'j21a');
const oldSchema = 5;
const seeded = [('j21-man-1', '2026-06-04', 2400, 'スーパーみどり'), ('j21-man-2', '2026-06-05', 860, 'ことりマート'), ('j21-man-3', '2026-06-06', 1200, '食堂さくら')];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V8J21';

  testWidgets('journey 21 $stage: an old book is updated behind "Updating your book…", then works', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    switch (stage) {
      case 'j21a':
        await make(docs);
      case 'j21b':
        await launchAndUpdate(t, docs);
      default:
        fail('unknown CHOBO_STAGE $stage');
    }
    endRun(stage);
    expect(failures, isEmpty);
  });
}

Future<void> make(Directory docs) async {
  final dir = Directory('${docs.path}/book');
  if (dir.existsSync()) {
    for (final f in dir.listSync().whereType<File>()) {
      log('removing the earlier journeys\' book file ${f.path.split('/').last}');
      f.deleteSync();
    }
  }
  dir.createSync(recursive: true);
  final e = await CoreEngine.start(config: jsonEncode({'threads': 4}));
  final path = '${dir.path}/book.sqlite';
  await e.storeOpen({'path': path, 'create': true, 'schema_target': oldSchema});
  final now = DateTime.now();
  log('setup ${await e.storeOp({'op': 'setup', ...defaultSetup(now)})}');
  for (final (id, date, jpy, store) in seeded) {
    final r = await e.ledgerApply({
      'event_id': id,
      'received': isoLocal(now),
      'source': 'manual',
      'rows': [
        {'date': date, 'category': 'food', 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': 'cash', 'store': store, 'claim': false, 'note': '', 'status': 'posted'}
      ],
    });
    log('apply $id -> $r');
  }
  final info = jsonDecode(await e.storeOp({'op': 'info'})) as Map;
  log('made info schema_version=${info['schema_version']} rows_live=${info['rows_live']}');
  await e.storeClose();
  check(BookStore.fileSchema(File(path)) == oldSchema, 'made a schema-$oldSchema book with ${seeded.length} entries');
}

Future<void> launchAndUpdate(WidgetTester t, Directory docs) async {
  final m = AppModel();
  // every state the "Updating your book…" controller goes through (the panel can be shorter than a frame)
  final states = <BookMigrationState>[];
  m.migration.state.addListener(() => states.add(m.migration.state.value));
  var panel = false, step = '';
  final src = ScriptedSource();
  await m.readSettings();
  await m.setPref('locale', 'en');
  await m.setPref('last_tab', 2);
  await m.setPref('book_month', '2026-06');
  runApp(ChoboApp(model: m, imageSource: src));
  await waitFor(t, () {
    if (has('book_updating')) {
      panel = true;
      step = textOf(t, 'book_updating_step') ?? step;
    }
    return !m.bookOpening && BookStore.current != null && m.root != null;
  }, 'book open', seconds: 300);
  await skipOnboarding(t);
  final latest = BookStore.latestSchema;
  final running = states.where((s) => s.phase == BookMigrationPhase.running).toList();
  log('MIGRATION states=$states panel_seen=$panel step="$step" latest=$latest lastMigration=${BookStore.lastMigration}');
  check(latest != null && latest > oldSchema, 'the core reports its latest schema ($latest)');
  check(running.isNotEmpty && running.any((s) => s.from == oldSchema && s.to == latest), '"Updating your book…" ran from version $oldSchema to $latest');
  if (panel) {
    check(step.isEmpty || step == 'Updating from version $oldSchema to version $latest.', 'the panel names the step ("$step")');
  } else {
    log('the panel was shorter than a frame (a small book): the controller states above are the evidence');
  }
  // done -> idle once the shell has shown its one-time "book updated" notice (BookMigrationController.noticeShown)
  check(states.any((s) => s.phase == BookMigrationPhase.done) && !states.any((s) => s.phase == BookMigrationPhase.failed),
      'the update finished (not failed)');
  // that notice is a modal dialog over the tabs: shown once, then OK (it blocked tab_book in the v8 sim run)
  await waitFor(t, () => has('book_notice'), 'the "book updated" notice', seconds: 20, must: false);
  await shot(t, '01-after-update');
  check(has('book_notice'), 'the "book updated" notice is shown once after the update');
  await dismissDialogs(t);
  check(!has('book_notice') && m.migration.state.value.phase == BookMigrationPhase.idle, 'OK closes the notice');
  final info = await BookStore.current!.op({'op': 'info'});
  log('BOOK info ${jsonEncode(info)}');
  check(info['schema_version'] == latest && info['schema_opened_from'] == oldSchema, 'the book is now schema $latest');
  final pre = Directory('${docs.path}/book').listSync().whereType<File>().where((f) => f.path.endsWith('-pre-migration.sqlite')).length;
  check(pre == 1, 'one pre-migration copy kept ($pre)');
  final status = await BookStore.current!.op({'op': 'migration_status'});
  log('migration_status ${jsonEncode(status)}');
  check(status['pending'] == false, 'nothing pending any more');

  // ---- the book works
  final rows = await liveRows();
  log('ROWS ${rowsText(rows)}');
  check(rows.length == seeded.length && seeded.every((s) => rows.any((r) => r['event_id'] == s.$1 && r['amount_jpy'] == s.$3)), 'the ${seeded.length} entries are there');
  final doc = await monthDoc('2026-06');
  final want = seeded.fold<int>(0, (a, s) => a + s.$3);
  check(doc['total'] == want, 'Summary June total ¥$want (got ${doc['total']})');
  await openFindDuplicates(t);
  check(!has('dup-unavailable') && (has('dup-none') || has('dup-list')), 'Find duplicates works on the updated book');
  await shot(t, '02-find-duplicates');
  await backToRoot(t);
  final r = await postManual('j21-new', '2026-06-07', 300, 'パン屋テスト');
  check(r['outcome'] == 'added' && (await liveRows()).length == seeded.length + 1, 'a new entry is counted');
  m.bookChanged();
  await showBookAndSummary(t, '03');
}
