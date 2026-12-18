// v8b upgrade journey, iOS simulator, real core + real model (tools/upgrade-sim.sh). The owner's phone has an
// older app; this proves a book made by that app updates cleanly when the new app is installed OVER it (same
// bundle id, no uninstall). The old app (a copy of the v6 or v7b tree) made the book first with its own journey
// (integration_test/upgrade_make_sim_test.dart in that copy) and recorded it to Documents/upgrade-before.json.
//  u1: the first launch of the new app, as a user starts it (no prefs set by the test):
//      - the book opens deferred, "Updating your book…" runs (seen or logged by the controller), the update
//        finishes: schema = the core's latest, nothing pending, one pre-migration copy;
//      - onboarding: shown once (provisional for upgrading users) and skipped, or not shown;
//      - the same live rows (ids, amounts, categories, dates, status), the same count, every month's period
//        document (the Summary's: total, by_category, fixed, budgets) equal;
//      - every photo the old app kept is still there with the same sha256, and the Book row's photo lookup
//        (row detail: findReceiptImage) finds that file for its row;
//      - the undo history: the old top step is still on top (id, label) and undoing it works; afterwards the book
//        is consistent (the step's row gone, that month down by its amount, other months equal, artifact_check
//        empty);
//      - settings.json: every old key keeps its value;
//      - Documents/{models,dataset,book,photos} excluded from backup (host xattr reading, CHOBO_CHECK);
//      - a new scan (j12b) is read and saved, and its photo is kept in photos/.
//  u2: relaunch: onboarding not shown again, the book as u1 left it, every photo still there.
// Synthetic images only; invented entries only.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/receipt_photos.dart' show bookPhotoOf;
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/book/receipt_image.dart' show findReceiptImage;
import 'package:chobomaru/store/book_migrator.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show runApp;
import 'package:path_provider/path_provider.dart';

import 'onboarding_skip.dart';
import 'v8_common.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'u1');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V8BUP';

  testWidgets('v8b upgrade $stage: an old app\'s book after installing over it', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final bf = File('${docs.path}/upgrade-before.json');
    check(bf.existsSync(), 'the old app recorded its book (upgrade-before.json)');
    if (!bf.existsSync()) {
      endRun(stage);
      expect(failures, isEmpty);
      return;
    }
    final before = (jsonDecode(bf.readAsStringSync()) as Map).cast<String, Object?>();
    switch (stage) {
      case 'u1':
        await firstLaunch(t, docs, before);
      case 'u2':
        await relaunch(t, docs, before);
      default:
        fail('unknown CHOBO_STAGE $stage');
    }
    endRun(stage);
    expect(failures, isEmpty);
  });
}

String sha(File f) => sha256.convert(f.readAsBytesSync()).toString();

/// The fields of a row that an update must not change.
String rowKey(Map r) => jsonEncode([r['row_id'], r['event_id'], r['date'], r['category'], r['amount_jpy'], r['currency'], r['status'], r['state'], r['store']]);

/// The "book updated" notice was seen (and closed) during [launch].
var noticeSeen = false;

Future<List<Map<String, Object?>>> allRows() async => [for (final r in await BookStore.current!.rows()) r];

/// Launch as a user does (no prefs set): waits for the book, records the "Updating your book…" states.
Future<(AppModel, List<BookMigrationState>, bool, bool)> launch(WidgetTester t, ScriptedSource src) async {
  final m = AppModel();
  final states = <BookMigrationState>[];
  m.migration.state.addListener(() => states.add(m.migration.state.value));
  var panel = false;
  await m.readSettings();
  runApp(ChoboApp(model: m, imageSource: src));
  await waitFor(t, () {
    if (has('book_updating')) panel = true;
    return !m.bookOpening && BookStore.current != null && m.root != null;
  }, 'book open', seconds: 600);
  // the one-time "book updated" notice may come up over the introduction: note it and close it first
  await idle(t, 1500);
  if (has('book_notice')) {
    noticeSeen = true;
    await shot(t, '$stage-book-notice-first');
    await dismissDialogs(t);
  }
  // onboarding: screenshot it when it shows, then Skip
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (!has('onboarding_skip') && find.byType(HomePage).evaluate().isEmpty && DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 200));
  }
  if (has('onboarding_skip')) await shot(t, '$stage-onboarding');
  final shown = await skipOnboarding(t);
  return (m, states, panel, shown);
}

/// Every photo the old app kept: still there with the same sha256, and linked to its book row the way the Book
/// row detail finds it (`photos/<sha>`, else findReceiptImage by the row's event id and file_sha256). The old apps'
/// meta.json has no event id, so the row is the live receipt row whose file_sha256 is the photo's sha256 (or whose
/// first 8 hex are the scan folder's suffix).
Future<void> checkPhotos(Directory root, Map<String, Object?> before, List<Map<String, Object?>> rows, String st) async {
  final photos = [for (final x in before['photos'] as List) (x as Map).cast<String, Object?>()];
  check(photos.isNotEmpty, '$st: the old app kept ${photos.length} photos');
  for (final p in photos) {
    final f = File('${root.path}/${p['path']}');
    check(f.existsSync() && sha(f) == p['sha256'], '$st: kept photo ${p['path']} still there, same sha256');
    final ev = p['event_id'] as String?;
    final folder = '${p['path']}'.split('/').reversed.skip(1).first;
    final suffix = folder.contains('-') ? folder.split('-').last : '';
    final live = rows.where((r) => r['state'] == 'live').toList();
    final row = live.where((r) => ev != null && r['event_id'] == ev).firstOrNull ??
        live.where((r) => r['file_sha256'] == p['sha256']).firstOrNull ??
        live.where((r) => suffix.length == 8 && '${r['file_sha256'] ?? ''}'.startsWith(suffix)).firstOrNull;
    if (row == null) {
      check(false, '$st: photo ${p['path']} has a live receipt row (file_sha256 ${'${p['sha256']}'.substring(0, 12)})');
      continue;
    }
    final rsha = row['file_sha256'] as String?;
    final found = bookPhotoOf(root, rsha) ?? await findReceiptImage(root, '${row['event_id'] ?? ''}', fileSha256: rsha);
    log('PHOTO $st ${p['path']} row=${row['row_id']} event=${row['event_id']} row_sha=${rsha?.substring(0, 12)} found=${found?.path.substring(root.path.length + 1)}');
    check(found != null && sha(found) == p['sha256'], '$st: the photo is linked to its row ${row['row_id']} (the Book row detail finds it)');
  }
}

Future<void> hostCheck(WidgetTester t, String state) async {
  await idle(t, 800);
  final ack = File('${(await getTemporaryDirectory()).path}/upflag-ack-$state');
  if (ack.existsSync()) ack.deleteSync();
  String app;
  try {
    app = jsonEncode(await const MethodChannel('chobo/sys').invokeMethod<Object?>('backupExcluded', {'names': ['models', 'dataset', 'book', 'photos']}));
  } catch (e) {
    app = 'error $e';
  }
  log('APP $state backupExcluded=$app');
  // ignore: avoid_print
  print('CHOBO_CHECK $state ${ack.path}');
  await waitFor(t, () => ack.existsSync(), 'host check $state', seconds: 300);
  final host = ack.readAsStringSync().trim();
  log('HOST $state $host');
  for (final n in ['models', 'dataset', 'book']) {
    check(RegExp('$n=yes').hasMatch(host), 'after the upgrade Documents/$n is excluded from backup ($state)');
  }
  check(!RegExp('photos=no').hasMatch(host), 'Documents/photos excluded from backup when present ($state)');
}

Future<void> firstLaunch(WidgetTester t, Directory docs, Map<String, Object?> before) async {
  final support = await getApplicationSupportDirectory();
  final sFile = File('${support.path}/settings.json');
  final oldSettings = before['settings_json'] as String?;
  check(sFile.existsSync() && sFile.readAsStringSync() == oldSettings, 'the install over the top left settings.json as the old app wrote it');
  final oldInfo = (before['info'] as Map).cast<String, Object?>();
  final oldSchema = oldInfo['schema_version'] as int?;
  log('OLD from=${before['from']} schema=$oldSchema live=${before['live_count']} photos=${(before['photos'] as List).length}');

  final src = ScriptedSource();
  final (m, states, panel, shown) = await launch(t, src);
  log('ONBOARDING shown=$shown (provisional: shown once to upgrading users)');
  check(find.byType(HomePage).evaluate().isNotEmpty, 'the tabs show after the introduction');

  // ---- "Updating your book…"
  final latest = BookStore.latestSchema;
  final running = states.where((s) => s.phase == BookMigrationPhase.running).toList();
  log('MIGRATION states=$states panel_seen=$panel latest=$latest lastMigration=${BookStore.lastMigration}');
  if (oldSchema != null && latest != null && oldSchema < latest) {
    check(running.any((s) => s.from == oldSchema && s.to == latest), '"Updating your book…" ran from version $oldSchema to $latest (panel seen: $panel)');
    // done, then idle once the shell showed its one-time "book updated" notice (BookMigrationController.noticeShown)
    check(states.any((s) => s.phase == BookMigrationPhase.done) && !states.any((s) => s.phase == BookMigrationPhase.failed), 'the update finished (not failed)');
    if (!noticeSeen) await waitFor(t, () => has('book_notice'), 'the "book updated" notice', seconds: 20, must: false);
    final notice = noticeSeen || has('book_notice');
    log('NOTICE book_notice shown=$notice (before the introduction: $noticeSeen)');
    check(notice, 'the "book updated" notice is shown after the update');
    if (has('book_notice')) {
      await shot(t, 'u1-00-book-notice');
      await dismissDialogs(t);
    }
    check(!has('book_notice'), 'OK closes the notice');
    final pre = Directory('${docs.path}/book').listSync().whereType<File>().where((f) => f.path.endsWith('-pre-migration.sqlite')).length;
    check(pre == 1, 'one pre-migration copy kept ($pre)');
  } else {
    log('no schema step needed: old $oldSchema, latest $latest');
  }
  final info = await BookStore.current!.op({'op': 'info'});
  log('BOOK info ${jsonEncode(info)}');
  check(info['schema_version'] == latest, 'the book is now schema $latest (${info['schema_version']})');
  final status = await BookStore.current!.op({'op': 'migration_status'});
  log('migration_status ${jsonEncode(status)}');
  check(status['pending'] == false, 'nothing pending any more');
  await shot(t, 'u1-01-after-update');

  // ---- rows and totals
  final oldRows = [for (final r in before['rows'] as List) (r as Map).cast<String, Object?>()];
  final rows = await allRows();
  final oldLive = [for (final r in oldRows) if (r['state'] == 'live') rowKey(r)]..sort();
  final live = [for (final r in rows) if (r['state'] == 'live') rowKey(r)]..sort();
  log('ROWS after ${rows.length} (live ${live.length}); before ${oldRows.length} (live ${oldLive.length})');
  check(live.length == before['live_count'], 'row count equal: ${live.length} live rows (before ${before['live_count']})');
  final lost = oldLive.where((k) => !live.contains(k)).toList(), added = live.where((k) => !oldLive.contains(k)).toList();
  if (lost.isNotEmpty || added.isNotEmpty) log('ROWS DIFF lost=${jsonEncode(lost)} added=${jsonEncode(added)}');
  check(lost.isEmpty && added.isEmpty, 'every live row the same (id, event, date, category, amount, status, store)');
  final oldOther = [for (final r in oldRows) if (r['state'] != 'live') rowKey(r)]..sort();
  final other = [for (final r in rows) if (r['state'] != 'live') rowKey(r)]..sort();
  check(jsonEncode(other) == jsonEncode(oldOther), 'held / deleted rows the same (${other.length})');
  final oldMonths = (before['months'] as Map).cast<String, Object?>();
  const keys = ['total', 'by_category', 'fixed', 'actual_all', 'budget_all', 'variable_actual', 'variable_budget'];
  final monthsAfter = <String, Map<String, Object?>>{};
  for (final e in oldMonths.entries) {
    final a = await monthDoc(e.key);
    monthsAfter[e.key] = a;
    final b = (e.value as Map).cast<String, Object?>();
    final diff = [for (final k in keys) if ((b.containsKey(k) || a.containsKey(k)) && jsonEncode(a[k]) != jsonEncode(b[k])) k];
    log('MONTH ${e.key} total before=${b['total']} after=${a['total']} diff=$diff');
    for (final k in diff) {
      log('MONTH ${e.key} $k before=${jsonEncode(b[k])} after=${jsonEncode(a[k])}');
    }
    check(a['total'] == b['total'], 'Book / Summary ${e.key} total equal (¥${a['total']})');
    check(diff.isEmpty, 'Summary ${e.key} period document equal (${keys.join(', ')})');
  }
  await showBookAndSummary(t, 'u1-02');

  // ---- photos
  final root = m.root!;
  await checkPhotos(root, before, rows, 'u1');

  // ---- undo history
  final oldUndo = before['undo_list'] as List;
  final undo = await BookStore.current!.rawOp({'op': 'undo_list'}) as List;
  final top0 = (oldUndo.first as Map).cast<String, Object?>(), top = undo.isEmpty ? const <String, Object?>{} : (undo.first as Map).cast<String, Object?>();
  log('UNDO before top=${jsonEncode(top0)} after top=${jsonEncode(top)} (lengths ${oldUndo.length} -> ${undo.length})');
  bool sameStep(Map a, Map b) {
    final ks = ['id', 'label', 'action', 'event_id'].where((k) => a.containsKey(k) || b.containsKey(k)).toList();
    return ks.isEmpty ? jsonEncode(a) == jsonEncode(b) : ks.every((k) => jsonEncode(a[k]) == jsonEncode(b[k]));
  }

  check(undo.length >= oldUndo.length, 'the undo history kept every step (${undo.length} >= ${oldUndo.length})');
  check(sameStep(top0, top), 'the top undo step is the old app\'s last action');
  final lastRow = rows.where((r) => r['event_id'] == 'up-last' && r['state'] == 'live').firstOrNull;
  final juneBefore = (oldMonths['2026-06'] as Map?)?['total'] as int?;
  final u = await BookStore.current!.rawOp({'op': 'undo'});
  log('UNDO -> ${jsonEncode(u)}');
  m.bookChanged();
  final rowsU = await allRows();
  final liveU = rowsU.where((r) => r['state'] == 'live').toList();
  check(lastRow != null && !liveU.any((r) => r['event_id'] == 'up-last'), 'undo removed the old app\'s last entry (up-last ¥500)');
  check(liveU.length == (before['live_count'] as int) - 1, 'one live row fewer after the undo (${liveU.length})');
  for (final e in oldMonths.entries) {
    final a = await monthDoc(e.key);
    final want = (e.value as Map)['total'] as int? ?? 0;
    final expect_ = e.key == '2026-06' && juneBefore != null ? want - 500 : want;
    check(a['total'] == expect_, 'after the undo ${e.key} total ¥${a['total']} (want ¥$expect_)');
  }
  final ac = await BookStore.current!.rawOp({'op': 'artifact_check'});
  log('artifact_check ${jsonEncode(ac)}');
  check(ac is List && ac.isEmpty, 'artifact_check finds nothing after the undo (the book is consistent)');
  final undo2 = await BookStore.current!.rawOp({'op': 'undo_list'}) as List;
  log('UNDO after the undo: top=${jsonEncode(undo2.isEmpty ? null : undo2.first)} length=${undo2.length}');
  await showBookAndSummary(t, 'u1-03-after-undo');

  // ---- settings
  final now = jsonDecode(sFile.readAsStringSync()) as Map;
  final old = oldSettings == null ? const {} : jsonDecode(oldSettings) as Map;
  final changed = [for (final k in old.keys) if (jsonEncode(old[k]) != jsonEncode(now[k])) k];
  log('SETTINGS before=${jsonEncode(old)} after=${jsonEncode(now)} changed=$changed added=${[for (final k in now.keys) if (!old.containsKey(k)) k]}');
  check(changed.isEmpty, 'settings kept: every old settings.json key has its old value');
  check(m.settings.values['locale'] == old['locale'], 'the language setting kept (${m.settings.values['locale']})');

  // ---- backup exclusion after the upgrade
  await hostCheck(t, 'upgraded');

  // ---- a new scan saves
  await ensureModelFiles(t, 'u1');
  await waitModel(t, m, 'after the upgrade');
  check(m.modelLoaded, 'the model loads after the upgrade');
  final n0 = liveU.length;
  final it = (await pickAndRead(t, m, src, [await copyV7('j12b', 'up-new-j12b.jpg')])).single;
  await openReview(t, it);
  final saved = await saveAndClose(t, 'u1-04-new-scan-saved');
  check(saved.contains('Saved'), 'the new scan saves ("$saved")');
  final rowsN = await liveRows();
  final newRows = await rowsOfItem(it);
  check(rowsN.length > n0 && newRows.isNotEmpty, 'the new receipt is in the book (${rowsN.length} live rows, ${newRows.length} new)');
  final nsha = newRows.isEmpty ? null : newRows.first['file_sha256'] as String?;
  await waitFor(t, () => bookPhotoOf(root, nsha) != null, 'the new photo kept in photos/', seconds: 60, must: false);
  check(bookPhotoOf(root, nsha) != null, 'the new scan\'s photo is kept (photos/${nsha?.substring(0, 8)}…)');
  await hostCheck(t, 'after-new-scan');
  m.bookChanged();
  await showBookAndSummary(t, 'u1-05');
  File('${docs.path}/upgrade-after-u1.json').writeAsStringSync(jsonEncode({
    'live': [for (final r in rowsN) rowKey(r)]..sort(),
    'months': {for (final ym in oldMonths.keys) ym: (await monthDoc(ym))['total']},
    'new_photo': nsha,
  }));
}

Future<void> relaunch(WidgetTester t, Directory docs, Map<String, Object?> before) async {
  final af = File('${docs.path}/upgrade-after-u1.json');
  check(af.existsSync(), 'u1 recorded its book');
  final after = af.existsSync() ? (jsonDecode(af.readAsStringSync()) as Map).cast<String, Object?>() : const <String, Object?>{};
  final (m, states, panel, shown) = await launch(t, ScriptedSource());
  log('RELAUNCH onboarding shown=$shown states=$states panel=$panel');
  check(!shown, 'the introduction is not shown again');
  check(!states.any((s) => s.phase == BookMigrationPhase.running), 'no second update');
  final live = [for (final r in await liveRows()) rowKey(r)]..sort();
  check(jsonEncode(live) == jsonEncode(after['live']), 'the book as u1 left it (${live.length} live rows)');
  for (final e in ((after['months'] as Map?) ?? const {}).entries) {
    final a = await monthDoc(e.key as String);
    check(a['total'] == e.value, '${e.key} total ¥${a['total']} kept');
  }
  final root = m.root!;
  await checkPhotos(root, before, await allRows(), 'u2');
  check(bookPhotoOf(root, after['new_photo'] as String?) != null, 'the new scan\'s photo is still kept after a relaunch (the sweep keeps it)');
  await showBookAndSummary(t, 'u2-01');
}
