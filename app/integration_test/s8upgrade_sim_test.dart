// Step 8 (core_pass9: store schema 5), iOS simulator, real model on the CPU (tools/s8upgrade-sim.sh).
// The owner's phone today: the v4b app's layout with an EMPTY schema-4 book (after delete-all), the base
// model + sha cache + states, no adapter, the v4b settings.json. Synthetic data only.
// CHOBO_STAGE selects the run (one simulator, the app stays installed between upgrade and relaunch):
//  - makev4:   a real schema-4 book made by this core (store_open schema_target 4, the app's default setup
//              with the classifier, no rows), copied to CHOBO_OUT/book-v4.sqlite. No app launch.
//  - upgrade:  CHOBO_SEED (Documents: dataset folders, models/ sha cache + states, book/book.sqlite;
//              support/settings.json) is copied in, the model linked; first launch: the migration to 5,
//              the core's pre-migration copy (header user_version 4), the notice, auto-load, nothing outside
//              book/ changed; one synthetic receipt saved; the keyboard Done bar; model switch off and on;
//              the scan deleted.
//  - relaunch: no notice again; settings kept; auto-load; the book is schema 5.
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/screens/scan/scan_history.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE');
const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const seedDir = String.fromEnvironment('CHOBO_SEED');
const outDir = String.fromEnvironment('CHOBO_OUT');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_S8 $s');

class ScriptedSource implements ImageSource {
  final next = <String>[];
  @override
  Future<List<String>> capture() async => next.isEmpty ? const [] : [next.removeAt(0)];
  @override
  Future<List<String>> choose() async {
    final all = [...next];
    next.clear();
    return all;
  }
}

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 900, bool must = true}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      if (must) fail('timeout waiting for $what');
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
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

Future<void> back(WidgetTester t) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
}

Future<void> dismissDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
    final ok = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
    if (ok.evaluate().isEmpty) break;
    await tap(t, ok.last);
  }
}

String dialogText() =>
    find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' | ');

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

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

Future<AppModel> launch(WidgetTester t, ScriptedSource src) async {
  final m = AppModel();
  await m.readSettings();
  runApp(ChoboApp(model: m, imageSource: src));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
  await skipOnboarding(t);
  return m;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('step 8 stage $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final support = await getApplicationSupportDirectory();
    log('stage $stage docs=${docs.path} support=${support.path}');
    switch (stage) {
      case 'makev4':
        await makeV4(docs);
      case 'upgrade':
        await upgrade(t, docs, support);
      case 'relaunch':
        await relaunch(t, docs, support);
      default:
        fail('unknown CHOBO_STAGE $stage');
    }
    log('stage $stage done');
  });
}

Future<void> makeV4(Directory docs) async {
  final e = await CoreEngine.start(config: jsonEncode({'threads': 4}));
  final path = '${docs.path}/book/book.sqlite';
  Directory('${docs.path}/book').createSync(recursive: true);
  await e.storeOpen({'path': path, 'create': true, 'schema_target': 4});
  await e.storeOp({'op': 'setup', ...defaultSetup(DateTime.now())});
  final info = await e.storeOp({'op': 'info'});
  log('makev4 info=$info');
  await e.storeClose();
  for (final sfx in ['', '-wal', '-shm']) {
    final f = File('$path$sfx');
    if (f.existsSync()) f.copySync('$outDir/book-v4.sqlite$sfx');
  }
  log('makev4 header user_version=${BookStore.fileSchema(File('$outDir/book-v4.sqlite'))} copied ${listing(Directory(outDir))}');
}

Future<void> upgrade(WidgetTester t, Directory docs, Directory support) async {
  // ---- the v4b phone, before the first v5 launch
  copyTree(Directory('$seedDir/docs'), docs);
  copyTree(Directory('$seedDir/support'), support);
  Directory('${docs.path}/models').createSync(recursive: true);
  final link = Link('${docs.path}/models/$modelFileName');
  if (!link.existsSync()) link.createSync(modelSrc);
  final settingsBefore = File('${support.path}/settings.json').readAsStringSync();
  final before = listing(docs);
  log('B before: ${before.length} files; book header user_version=${BookStore.fileSchema(File('${docs.path}/book/book.sqlite'))}; '
      'adapter present=${File('${docs.path}/models/$adapterFileName').existsSync()}; ${jsonEncode(before)}');

  final t0 = DateTime.now();
  final src = ScriptedSource();
  final m = await launch(t, src);
  await idle(t, 1500);
  final shown = find.byKey(const ValueKey('book_notice')).evaluate().isNotEmpty;
  log('NOTICE shown=$shown text=${dialogText()}');
  await shot(t, '10-upgrade-notice');
  await dismissDialogs(t);
  final mig = BookStore.lastMigration;
  final bookDir = Directory('${docs.path}/book');
  log('MIGRATION $mig; book dir ${listing(bookDir)}');
  if (mig?.backup != null) {
    log('BACKUP ${mig!.backup!.split('/').last} header user_version=${BookStore.fileSchema(File(mig.backup!))} '
        'book header user_version=${BookStore.fileSchema(File('${bookDir.path}/book.sqlite'))}');
  }
  final info = await BookStore.current!.op({'op': 'info'});
  log('BOOK info schema_version=${info['schema_version']} schema_opened_from=${info['schema_opened_from']} rows_live=${info['rows_live']} '
      'classifier=${(await BookStore.current!.op({'op': 'categories'}))['classifier']}');
  log('BOOK status ${m.bookStatus}');

  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'auto-load', seconds: 900);
  log('LOAD first launch ${DateTime.now().difference(t0).inMilliseconds} ms loaded=${m.modelLoaded} adapter=${m.adapterInfo} '
      'info=${m.loadInfo.split('\n').take(3).join(' | ')}');
  final after = listing(docs);
  final lost = [for (final e in before.entries) if (!e.key.startsWith('book/') && after[e.key] != e.value) '${e.key} ${e.value}->${after[e.key]}'];
  log('B lost or changed outside book/: $lost');
  log('B new files: ${[for (final k in after.keys) if (!before.containsKey(k)) k]}');
  log('SETTINGS kept=${File('${support.path}/settings.json').readAsStringSync() == settingsBefore} theme=${m.settings.theme} '
      'last_tab=${m.settings.lastTab} values=${jsonEncode(m.settings.values)}');
  await shot(t, '11-upgrade-loaded');

  // ---- one synthetic receipt, the review's total field (software keyboard + Done bar), save
  await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 500);
  final img = '${(await getTemporaryDirectory()).path}/s8-synth1.jpg';
  File('$imagesDir/synth1.jpg').copySync(img);
  src.next.add(img);
  final sw = Stopwatch()..start();
  await tap(t, find.byKey(const ValueKey('take_photo')));
  await tap(t, find.byKey(const ValueKey('scan_done')));
  await waitFor(t, () => m.items.isNotEmpty && m.items.first.finished, 'receipt', seconds: 1200);
  final it = m.items.first;
  final rc = (it.result?['receipt'] as Map?) ?? const {};
  log('RECEIPT ${sw.elapsedMilliseconds} ms status=${it.status} total=${rc['total']} shop=${rc['merchant']} date=${it.result?['date_iso']} '
      'extract_ms=${it.extractMs} error=${it.error}');
  await shot(t, '20-receipt-done');
  await tap(t, find.byKey(ValueKey('item_${it.imagePath}')), settleMs: 1500);
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 500);
  // the total's field is in its line editor (the record row 'line_total')
  if (find.byKey(const ValueKey('line_total')).evaluate().isNotEmpty) {
    await reveal(t, 'total');
    await tap(t, find.byKey(const ValueKey('total')), settleMs: 300);
    await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard', seconds: 20, must: false);
    await idle(t, 800);
    log('KEYBOARD up inset=${keyboardInset(t).toStringAsFixed(0)} bar=${find.byKey(const ValueKey('keyboard_bar')).evaluate().isNotEmpty}');
    await shot(t, '21-keyboard-done-bar');
    if (find.byKey(const ValueKey('keyboard_done')).evaluate().isNotEmpty) {
      await tap(t, find.byKey(const ValueKey('keyboard_done')), settleMs: 300);
      await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down', seconds: 20, must: false);
    }
    log('KEYBOARD after Done inset=${keyboardInset(t)}');
    await closeEditor(t);
  } else {
    log('KEYBOARD no total field on this page');
  }
  final save = find.byKey(const ValueKey('save'));
  await tap(t, save, settleMs: 1500);
  await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'saved dialog', seconds: 60);
  log('SAVED dialog=${dialogText()}');
  await shot(t, '22-receipt-saved');
  // core pass15 counts every save: no duplicate question
  await dismissDialogs(t);
  await back(t);
  final rows = await BookStore.current!.rows();
  log('ROWS after save: ${rows.map((r) => '${r['date']} ${r['currency']} ${r['amount_jpy']} ${r['store']} ${r['state']} ${r['source']} sha=${r['file_sha256'] != null}').toList()}');

  // ---- model switch off, then on
  await tap(t, find.byKey(const ValueKey('tab_settings')), settleMs: 500);
  final sw2 = Stopwatch()..start();
  await tap(t, find.byKey(const ValueKey('model_switch')), settleMs: 300);
  await waitFor(t, () => !m.modelLoaded, 'unloaded', seconds: 120);
  log('SWITCH off: unloaded in ${sw2.elapsedMilliseconds} ms enabled=${m.modelEnabled} file kept=${m.modelPresent}');
  await shot(t, '30-switch-off');
  sw2.reset();
  await tap(t, find.byKey(const ValueKey('model_switch')), settleMs: 300);
  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'reload', seconds: 600);
  log('SWITCH on: loaded=${m.modelLoaded} in ${sw2.elapsedMilliseconds} ms: ${m.loadInfo.split('\n').first}');
  await shot(t, '31-switch-on');

  // ---- delete the scan (with its book row)
  m.items.clear();
  m.history
    ..clear()
    ..addAll(readScanHistory(m.root!));
  m.bookChanged();
  final live0 = (await BookStore.current!.rows()).where((r) => r['state'] == 'live').length;
  await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 800);
  final past = m.history.first;
  await tap(t, find.byKey(ValueKey('history_${past.datasetDir}')), settleMs: 1200);
  await t.dragUntilVisible(find.byKey(const ValueKey('scan_delete')), find.byType(ListView).first, const Offset(0, -300));
  await idle(t, 300);
  await tap(t, find.byKey(const ValueKey('scan_delete')), settleMs: 1200);
  await shot(t, '40-delete-scan-confirm');
  await tap(t, find.byKey(const ValueKey('scan_delete_confirm')), settleMs: 1500);
  final live1 = (await BookStore.current!.rows()).where((r) => r['state'] == 'live').length;
  log('DELETE scan: folder gone=${!Directory(past.datasetDir!).existsSync()} live rows $live0 -> $live1 history=${m.history.length}');
  await shot(t, '41-scan-deleted');
  await idle(t, 6000); // let the Undo snack bar time out
  final all = listing(docs);
  log('END dataset folders=${Directory('${docs.path}/dataset').listSync().whereType<Directory>().length} '
      'models=${[for (final k in all.keys) if (k.startsWith('models/')) k]} book=${[for (final k in all.keys) if (k.startsWith('book/')) k]}');
}

Future<void> relaunch(WidgetTester t, Directory docs, Directory support) async {
  final t0 = DateTime.now();
  final m = await launch(t, ScriptedSource());
  await idle(t, 1500);
  log('RELAUNCH notice shown=${find.byKey(const ValueKey('book_notice')).evaluate().isNotEmpty} migration=${BookStore.lastMigration}');
  await shot(t, '50-relaunch');
  await dismissDialogs(t);
  final info = await BookStore.current!.op({'op': 'info'});
  log('RELAUNCH book schema_version=${info['schema_version']} schema_opened_from=${info['schema_opened_from']} rows_live=${info['rows_live']}');
  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'auto-load', seconds: 900);
  log('RELAUNCH launch-to-ready ${DateTime.now().difference(t0).inMilliseconds} ms loaded=${m.modelLoaded} theme=${m.settings.theme} '
      'last_tab=${m.settings.lastTab} settings=${File('${support.path}/settings.json').readAsStringSync().replaceAll('\n', '')}');
  log('RELAUNCH book dir ${listing(Directory('${docs.path}/book'))}');
  await shot(t, '51-relaunch-ready');
}
