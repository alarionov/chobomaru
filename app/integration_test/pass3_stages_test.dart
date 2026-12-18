// Pass 3, iOS simulator, several `flutter test` runs on ONE simulator (tools/pass3-sim-stages.sh; the
// app stays installed between runs with --no-uninstall, so Documents and Application Support persist).
// CHOBO_STAGE selects the run:
//  - makev3:   a real schema-3 book made by the core itself (store_open schema_target 3, setup without
//              the v4 classifier, one manual row), copied to CHOBO_OUT/book-v3.sqlite. No app launch.
//  - upgrade:  the pass-1 phone layout (CHOBO_SEED: dataset folders, stray screenshots, model cache
//              json + states/, the schema-3 book, no settings.json) is copied into Documents before the
//              first launch; checks B + A8, then A1 (save as is -> Book row + image -> Edit note ->
//              Summary), A3 (same receipt again), A2 (manual entry + refund), settings for A5, and A4:
//              prints CHOBO_KILL during the model step (the host kills the app).
//  - relaunch: A5 (settings kept, auto-load with the saved prefix, launch-to-ready), A4 (interrupted
//              item -> Process), A7 (two chat turns on the real model), A6 (delete all, both toggles).
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`). Synthetic data only.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart' show ProcessStage;
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/main.dart' as app;
import 'package:chobomaru/screens/book/manual_entry_page.dart' show buildManualEvent;
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/display_names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE');
const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const seedDir = String.fromEnvironment('CHOBO_SEED');
const outDir = String.fromEnvironment('CHOBO_OUT');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);
const chatQ1 = String.fromEnvironment('CHOBO_CHAT1', defaultValue: '今月の支出の合計はいくら？');
const chatQ2 = String.fromEnvironment('CHOBO_CHAT2', defaultValue: 'ローソンの買い物はこれから日用雑貨に分類して');

// ignore: avoid_print
void log(String s) => print('CHOBO_P3 $s');

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 1800, bool must = true}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      if (must) fail('timeout waiting for $what');
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump();
  }
  return true;
}

Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 400);
  // ignore: avoid_print
  print('CHOBO_SHOT $name');
  await idle(t, holdSec * 1000);
}

Future<void> tap(WidgetTester t, Finder f, {int settleMs = 800}) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
  await idle(t, settleMs);
}

Map<String, int> listing(Directory d) {
  final out = <String, int>{};
  if (!d.existsSync()) return out;
  for (final e in d.listSync(recursive: true, followLinks: false)) {
    final rel = e.path.substring(d.path.length + 1);
    if (e is File) out[rel] = e.lengthSync();
    if (e is Link) out[rel] = File(e.path).lengthSync(); // the model symlink: size of the target
  }
  return out;
}

void copyTree(Directory from, Directory to) {
  for (final e in from.listSync(recursive: true, followLinks: false)) {
    final rel = e.path.substring(from.path.length + 1);
    if (e is Directory) Directory('${to.path}/$rel').createSync(recursive: true);
    if (e is File) {
      File('${to.path}/$rel').parent.createSync(recursive: true);
      e.copySync('${to.path}/$rel');
    }
  }
}

Finder byKeyPrefix(String p) => find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith(p));

AppLocalizations loc(WidgetTester t) => AppLocalizations.of(t.element(find.byType(app.HomePage, skipOffstage: false)))!;

Future<app.AppModel> launch(WidgetTester t) async {
  await app.main();
  await t.pump();
  return t.widget<app.ChoboApp>(find.byType(app.ChoboApp)).model;
}

/// Book tab: go to month [ym] (YYYY-MM) with the month picker.
Future<void> bookMonth(WidgetTester t, String ym) async {
  final l = loc(t);
  await tap(t, find.byKey(const Key('book-month-label')));
  final want = int.parse(ym.substring(0, 4));
  for (var i = 0; i < 20; i++) {
    final shown = (t.widget<Text>(find.byKey(const Key('book-picker-year'))).data ?? '').replaceAll(RegExp(r'\D'), '');
    final y = int.tryParse(shown) ?? want;
    if (y == want) break;
    await tap(t, find.byTooltip(y > want ? l.bookPrevYear : l.bookNextYear), settleMs: 300);
  }
  await tap(t, find.byKey(Key('book-picker-m${int.parse(ym.substring(5, 7))}')), settleMs: 1500);
}

String ymOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

Future<void> dismissDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
    final ok = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
    if (ok.evaluate().isEmpty) break;
    await tap(t, ok.last);
  }
}

/// Process one image on the Scan tab's path (processPaths), then open its result and "Save as is";
/// returns (dialog title, final.json store_result.outcome).
Future<(String, String?)> processAndSave(WidgetTester t, app.AppModel m, String path, String shotPrefix) async {
  await tap(t, find.byKey(const ValueKey('tab_scan')));
  var done = false;
  m.processPaths([path]).whenComplete(() => done = true);
  await waitFor(t, () => done, 'process $path');
  final it = m.items.first;
  final r = (it.result?['receipt'] as Map?) ?? const {};
  final u = ((it.result?['model'] as Map?)?['usage'] as Map?) ?? const {};
  log('receipt ${path.split('/').last} status=${it.status} date=${it.result?['date_iso']} total=${r['total']} shop=${r['merchant']} '
      'ocr_ms=${it.ocrMs} extract_ms=${it.extractMs} prompt=${u['prompt_tokens']} cached=${u['cached_tokens']} gen=${u['completion_tokens']} error=${it.error}');
  await shot(t, '$shotPrefix-scan');
  await tap(t, find.byKey(ValueKey('item_$path')), settleMs: 1200);
  await shot(t, '$shotPrefix-result');
  // the review screen's Save ("Please check" on an older result page: its correction form first)
  if (find.byKey(const ValueKey('save')).evaluate().isEmpty) await tap(t, find.byKey(const ValueKey('correct')), settleMs: 1200);
  await tap(t, find.byKey(const ValueKey('save')), settleMs: 300);
  await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save dialog', seconds: 60);
  await idle(t, 500);
  final title = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data ?? '').join(' | ');
  await shot(t, '$shotPrefix-saved');
  // core pass15 counts every save: no duplicate question here (Find duplicates resolves them later)
  await dismissDialogs(t);
  await idle(t, 800);
  String? outcome;
  try {
    final f = jsonDecode(File('${it.datasetDir}/final.json').readAsStringSync()) as Map;
    outcome = '${(f['store_result'] as Map?)?['outcome']}';
  } catch (_) {}
  // back to the Scan tab
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
  return (title, outcome);
}

Future<void> manualEntry(WidgetTester t, String amount, String shop, String shotName) async {
  await waitFor(t, () => find.byKey(const Key('book-add')).evaluate().isNotEmpty, 'book Add', seconds: 30);
  // the "Saved" snack bar moves the button while it shows: let it go first
  await waitFor(t, () => find.byType(SnackBar).evaluate().isEmpty, 'snack bar gone', seconds: 15, must: false);
  await idle(t, 500);
  await tap(t, find.byKey(const Key('book-add')), settleMs: 1200);
  await waitFor(t, () => find.byKey(const Key('manual-amount')).evaluate().isNotEmpty, 'manual form', seconds: 30);
  await t.enterText(find.byKey(const Key('manual-amount')), amount);
  await tap(t, find.byKey(const Key('manual-category')));
  await tap(t, find.text(categoryName(loc(t), 'food', '食費')).last); // the display name in the app's language
  await t.enterText(find.byKey(const Key('manual-shop')), shop);
  await idle(t, 300);
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 300);
  await shot(t, shotName);
  await tap(t, find.byKey(const Key('manual-save')), settleMs: 2000);
  final closed = await waitFor(t, () => find.byKey(const Key('manual-amount')).evaluate().isEmpty, 'manual form closed', seconds: 20, must: false);
  if (!closed) {
    final texts = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().join(' | ');
    log('A2 form still open after save ($amount): $texts');
    await shot(t, '$shotName-stuck');
  }
  await dismissDialogs(t);
  if (!closed && find.byKey(const Key('manual-amount')).evaluate().isNotEmpty) await t.pageBack();
  await idle(t, 1000);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pass 3 stage $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final support = await getApplicationSupportDirectory();
    log('stage $stage docs=${docs.path}');
    switch (stage) {
      case 'makev3':
        await makeV3(t, docs);
      case 'upgrade':
        await upgrade(t, docs, support);
      case 'relaunch':
        await relaunch(t, docs);
      case 'toonew':
        await tooNew(t, docs);
      default:
        fail('unknown CHOBO_STAGE $stage');
    }
    log('stage $stage done');
  });
}

Future<void> makeV3(WidgetTester t, Directory docs) async {
  final e = await CoreEngine.start(config: jsonEncode({'threads': 4}));
  final path = '${docs.path}/book/book.sqlite';
  Directory('${docs.path}/book').createSync(recursive: true);
  await e.storeOpen({'path': path, 'create': true, 'schema_target': 3});
  final setup = defaultSetup(DateTime.now())..remove('classifier'); // v3 has no classifier
  await e.storeOp({'op': 'setup', ...setup});
  final now = DateTime.now();
  final r = await e.ledgerApply(buildManualEvent(
      eventId: 'man-pass1-0001', received: now, date: now.toIso8601String().substring(0, 10), amount: 980,
      category: 'food', payment: 'cash', shop: 'パス1商店', note: 'pass-1 row'));
  final info = await e.storeOp({'op': 'info'});
  log('makev3 apply=$r info=$info');
  await e.storeClose();
  for (final sfx in ['', '-wal', '-shm']) {
    final f = File('$path$sfx');
    if (f.existsSync()) f.copySync('$outDir/book-v3.sqlite$sfx');
  }
  log('makev3 copied ${listing(Directory(outDir))}');
}

Future<void> upgrade(WidgetTester t, Directory docs, Directory support) async {
  // ---- the pass-1 phone, before the first pass-3 launch
  log('B support settings.json present before: ${File('${support.path}/settings.json').existsSync()}');
  copyTree(Directory(seedDir), docs);
  Directory('${docs.path}/models').createSync(recursive: true);
  final link = Link('${docs.path}/models/${app.modelFileName}');
  if (!link.existsSync()) link.createSync(modelSrc);
  final before = listing(docs);
  log('B before: ${before.length} files; ${jsonEncode(before)}');

  final t0 = DateTime.now();
  final m = await launch(t);
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
  await idle(t, 1500);
  final noticeShown = find.byType(AlertDialog).evaluate().isNotEmpty;
  final noticeText = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' | ');
  log('A8 notice dialog shown=$noticeShown text=$noticeText');
  await shot(t, '10-upgrade-first-launch');
  await dismissDialogs(t);
  final bookDir = Directory('${docs.path}/book');
  log('A8 book dir: ${listing(bookDir)}');
  try {
    log('A8 book info: ${await BookStore.current?.op({'op': 'info'})}');
    log('A8 book rows: ${(await BookStore.current?.rows())?.map((r) => '${r['date']} ${r['amount_jpy']} ${r['store']} ${r['state']}').toList()}');
    log('A8 categories classifier: ${(await BookStore.current?.op({'op': 'categories'}))?['classifier']}');
  } catch (e) {
    log('A8 book info failed: $e');
  }
  log('book status: ${m.bookStatus}');

  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'auto-load', seconds: 900);
  log('B auto-load first launch ${DateTime.now().difference(t0).inMilliseconds} ms (launch to ready) loaded=${m.modelLoaded} '
      'info=${m.loadInfo.split('\n').take(3).join(' | ')}');
  final after = listing(docs);
  final lost = [for (final e in before.entries) if (!e.key.startsWith('book/') && after[e.key] != e.value) '${e.key} ${e.value}->${after[e.key]}'];
  log('B after: ${after.length} files; lost or changed outside book/: $lost');
  log('B new files: ${[for (final k in after.keys) if (!before.containsKey(k)) k]}');
  log('B interrupted at launch: ${m.interrupted.length}');
  await tap(t, find.byKey(const ValueKey('tab_settings')));
  await shot(t, '11-upgrade-settings');

  // ---- A1: receipt -> Save as is -> Book row + image -> Edit note -> Summary
  final synth1 = '$imagesDir/synth1.jpg';
  final (title1, out1) = await processAndSave(t, m, synth1, '20-a1');
  log('A1 save dialog="$title1" outcome=$out1');
  final it1 = m.items.first;
  try {
    final st = jsonDecode(File('${docs.path}/dataset/stats.json').readAsStringSync()) as Map;
    final folders = Directory('${docs.path}/dataset').listSync().whereType<Directory>().length;
    log('B stats.json valid count=${st['count']} by_decision=${st['by_decision']} folders=$folders');
  } catch (e) {
    log('B stats.json INVALID: $e');
  }
  final date = DateTime.tryParse('${it1.result?['date_iso']}') ?? DateTime.now();
  await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 1500);
  final rowsBeforeNav = byKeyPrefix('book-row-').evaluate().length;
  log('A1 book rows visible before month change (month ${ymOf(DateTime.now())}): $rowsBeforeNav');
  if (ymOf(date) != ymOf(DateTime.now())) await bookMonth(t, ymOf(date));
  await shot(t, '21-a1-book');
  final rows = byKeyPrefix('book-row-');
  log('A1 book rows visible in ${ymOf(date)}: ${rows.evaluate().length}');
  final shopText = '${(it1.result?['receipt'] as Map?)?['merchant'] ?? ''}';
  final mine = find.descendant(of: rows, matching: find.textContaining(shopText.isEmpty ? '¥' : shopText));
  await tap(t, mine.evaluate().isNotEmpty ? mine : rows, settleMs: 2500);
  log('A1 detail image=${find.byKey(const Key('detail-image')).evaluate().length} no-image=${find.byKey(const Key('detail-no-image')).evaluate().length}');
  await shot(t, '22-a1-detail');
  await t.scrollUntilVisible(find.byIcon(Icons.edit_outlined), 300, scrollable: find.byType(Scrollable).last);
  await tap(t, find.byIcon(Icons.edit_outlined), settleMs: 500);
  log('A1 edit note shown=${find.text(loc(t).bookEditUnavailable).evaluate().isNotEmpty}');
  await shot(t, '23-a1-edit-note');
  await t.pageBack();
  await idle(t, 1000);
  await tap(t, find.byKey(const ValueKey('tab_summary')), settleMs: 1500);
  final now = DateTime.now();
  final back = (now.year - date.year) * 12 + now.month - date.month;
  for (var i = 0; i < back; i++) {
    await tap(t, find.byTooltip(loc(t).summaryPrev), settleMs: 600);
  }
  await idle(t, 1500);
  final month = await BookStore.current!.month(date);
  log('A1 summary month ${ymOf(date)} (back $back) core total=${month['total']} rows=${month['rows']} '
      'yen text visible=${find.textContaining('${month['total']}'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (x) => '${x[1]},')).evaluate().length}');
  await shot(t, '24-a1-summary');

  // ---- A3: the same receipt again (byte copy)
  final (title3, out3) = await processAndSave(t, m, '$imagesDir/synth1b.jpg', '30-a3');
  log('A3 save dialog="$title3" outcome=$out3');

  // ---- A2: manual entry and a refund
  await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 1000);
  if (ymOf(date) != ymOf(now)) await bookMonth(t, ymOf(now));
  await manualEntry(t, '1280', 'ローソン', '40-a2-manual-form');
  await manualEntry(t, '-500', 'ローソン', '41-a2-refund-form');
  await idle(t, 1500);
  await shot(t, '42-a2-book');
  final all = await BookStore.current!.rows();
  log('A2 rows: ${all.map((r) => '${r['date']} ${r['amount_jpy']} ${r['store']} ${r['state']} ${r['source']}').toList()}');
  log('A2 month: ${await BookStore.current!.month(now)}');

  // ---- settings for A5
  await m.setPref('theme', 'dark');
  await m.setPref('book_month', ymOf(DateTime.now()));
  await idle(t, 1000);
  log('A5 settings written: ${File('${(await getApplicationSupportDirectory()).path}/settings.json').readAsStringSync().replaceAll('\n', '')}');

  // ---- A4: kill during the model step
  await tap(t, find.byKey(const ValueKey('tab_scan')));
  m.processPaths(['$imagesDir/synth1.jpg']);
  await waitFor(t, () => m.items.first.stage == ProcessStage.understanding, 'model step', seconds: 120);
  await idle(t, 4000);
  log('A4 meta before kill: ${File('${m.items.first.datasetDir}/meta.json').readAsStringSync().contains('"processing"') ? 'processing' : '?'}');
  await shot(t, '50-a4-before-kill');
  // ignore: avoid_print
  print('CHOBO_KILL now');
  await idle(t, 1000);
  // a hard kill of the app process (as iOS ends a suspended or crashed app); `simctl terminate` did
  // not stop a test-launched app
  final killed = Process.killPid(pid, ProcessSignal.sigkill);
  log('A4 killPid($pid) returned $killed; exiting the process instead');
  exit(137); // no Dart cleanup, no meta.json update: the folder stays at status processing
}

Future<void> relaunch(WidgetTester t, Directory docs) async {
  final t0 = DateTime.now();
  final m = await launch(t);
  await waitFor(t, () => m.root != null && !m.bookOpening && m.ocrInfo != 'OCR not initialised', 'init', seconds: 300);
  await idle(t, 500);
  await shot(t, '60-a5-relaunch');
  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'auto-load', seconds: 900);
  final ready = DateTime.now().difference(t0).inMilliseconds;
  log('A5 launch-to-ready $ready ms loaded=${m.modelLoaded} info=${m.loadInfo.split('\n').take(4).join(' | ')}');
  log('A5 settings theme=${m.settings.theme} developer=${m.settings.developer} last_tab=${m.settings.lastTab} '
      'states=${listing(Directory('${docs.path}/models/states'))}');
  await shot(t, '61-a5-ready');

  // ---- A4: the interrupted receipt
  await tap(t, find.byKey(const ValueKey('tab_scan')));
  log('A4 interrupted=${m.interrupted.map((r) => r.sourceName).toList()} card=${find.byKey(const ValueKey('interrupted_process')).evaluate().length}');
  await shot(t, '62-a4-interrupted');
  if (find.byKey(const ValueKey('interrupted_process')).evaluate().isNotEmpty) {
    await tap(t, find.byKey(const ValueKey('interrupted_process')), settleMs: 2000);
    await waitFor(t, () => !m.busy && m.items.isNotEmpty && m.items.first.finished, 'resume', seconds: 600);
    final it = m.items.first;
    log('A4 resumed status=${it.status} extract_ms=${it.extractMs} folder=${it.datasetDir?.split('/').last} '
        'meta=${File('${it.datasetDir}/meta.json').readAsStringSync().contains('"processing"') ? 'processing' : 'final'} left=${m.interrupted.length}');
    await shot(t, '63-a4-processed');
  }

  // ---- A7: two chat turns
  await tap(t, find.byKey(const ValueKey('tab_chat')), settleMs: 1000);
  Future<void> ask(String q, String name) async {
    final t1 = DateTime.now();
    final shown = find.text(q).evaluate().length;
    await tap(t, find.byKey(const ValueKey('chat_input')), settleMs: 300);
    await t.enterText(find.byKey(const ValueKey('chat_input')), q);
    await idle(t, 500);
    final field = t.widget<TextField>(find.byKey(const ValueKey('chat_input')));
    final btn = t.widget<IconButton>(find.byKey(const ValueKey('chat_send')));
    log('A7 $name input="${field.controller?.text}" composing=${field.controller?.value.composing} send enabled=${btn.onPressed != null}');
    await tap(t, find.byKey(const ValueKey('chat_send')), settleMs: 1500);
    if (find.text(q).evaluate().length <= shown) {
      log('A7 $name: the send button did not send; trying the keyboard send action');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await idle(t, 1500);
    }
    log('A7 $name sent=${find.text(q).evaluate().length > shown}');
    bool idleNow() => find.byKey(const ValueKey('chat_stop')).evaluate().isEmpty && find.byKey(const ValueKey('chat_thinking')).evaluate().isEmpty;
    await waitFor(t, () => idleNow() || find.byKey(const ValueKey('chat_confirm')).evaluate().isNotEmpty, 'chat $name', seconds: 1200, must: false);
    log('A7 $name first stop after ${DateTime.now().difference(t1).inMilliseconds} ms confirm=${find.byKey(const ValueKey('chat_confirm')).evaluate().length}');
    await shot(t, '70-a7-$name');
    if (find.byKey(const ValueKey('chat_confirm')).evaluate().isNotEmpty) {
      await tap(t, find.byKey(const ValueKey('chat_confirm')), settleMs: 1500);
      await waitFor(t, idleNow, 'chat $name after confirm', seconds: 1200, must: false);
      log('A7 $name after confirm ${DateTime.now().difference(t1).inMilliseconds} ms');
      await shot(t, '71-a7-$name-confirmed');
    }
    log('A7 $name total ${DateTime.now().difference(t1).inMilliseconds} ms');
  }

  // Developer off: plain chat (no tools sent); then Developer on: the two tool turns
  log('A7 developer=${m.developer.value}');
  await ask(chatQ1, 'plain');
  m.developer.value = true;
  await idle(t, 1000);
  await tap(t, find.byKey(const ValueKey('tab_settings')), settleMs: 500);
  await tap(t, find.byKey(const ValueKey('tab_chat')), settleMs: 1000);
  log('A7 developer=${m.developer.value}');
  await ask(chatQ1, 'summary');
  await ask(chatQ2, 'rule');
  log('A7 tool cards=${find.byKey(const ValueKey('chat_confirm')).evaluate().length} '
      'raw call text visible=${find.textContaining('get_period_summary(').evaluate().length + find.textContaining('propose_category_rule(').evaluate().length}');
  try {
    log('A7 rules: ${await BookStore.current!.op({'op': 'rules'})}');
  } catch (e) {
    log('A7 rules failed: $e');
  }

  // ---- A6: delete all, both toggles
  await tap(t, find.byKey(const ValueKey('tab_settings')), settleMs: 1000);
  final before = await m.wipeCounts();
  log('A6 before: folders=${before.datasetFolders} rows=${before.bookRows} backups=${before.bookBackups}');
  await t.scrollUntilVisible(find.byKey(const ValueKey('wipe')), 200, scrollable: find.byType(Scrollable).first);
  await tap(t, find.byKey(const ValueKey('wipe')), settleMs: 1500);
  await shot(t, '80-a6-sheet');
  await tap(t, find.byKey(const ValueKey('wipe_continue')));
  await tap(t, find.byKey(const ValueKey('wipe_confirm')), settleMs: 3000);
  await dismissDialogs(t);
  final after = await m.wipeCounts();
  log('A6 after: folders=${after.datasetFolders} rows=${after.bookRows} backups=${after.bookBackups} queued=${after.queued} '
      'model present=${m.modelPresent} size=${m.modelSize} loaded=${m.modelLoaded} models=${listing(Directory('${docs.path}/models')).keys.toList()}');
  try {
    final mt = await m.runtime!.metrics();
    log('A6 metrics after wipe: ${mt.substring(0, mt.length.clamp(0, 300))}');
  } catch (e) {
    log('A6 metrics failed: $e');
  }
  await shot(t, '81-a6-after');
  await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 1500);
  log('A6 book rows visible=${byKeyPrefix('book-row-').evaluate().length}');
  await shot(t, '82-a6-book');
}

/// A8, the replace path: a book whose schema is newer than the core (user_version 5, made on the host
/// from the core-made v3 book) cannot be opened: backed up as `backup-<UTC>Z-old-schema.sqlite`, a new
/// book is started, and the one-time notice is shown.
Future<void> tooNew(WidgetTester t, Directory docs) async {
  Directory('${docs.path}/book').createSync(recursive: true);
  File('$outDir/book-v5.sqlite').copySync('${docs.path}/book/book.sqlite');
  final m = await launch(t);
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
  await idle(t, 1500);
  final text = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' | ');
  log('A8 too-new notice shown=${find.byType(AlertDialog).evaluate().isNotEmpty} text=$text');
  await shot(t, '90-a8-old-schema-notice');
  await dismissDialogs(t);
  log('A8 too-new book dir: ${listing(Directory('${docs.path}/book'))}');
  log('A8 too-new new book info: ${await BookStore.current?.op({'op': 'info'})}');
  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail') || !m.modelPresent, 'auto-load', seconds: 300, must: false);
}
