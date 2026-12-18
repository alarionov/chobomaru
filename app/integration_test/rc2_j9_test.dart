// Release checklist v6 (docs/release-checklist.md B.9), rc2: model switch and files. iOS simulator, real model
// on the CPU with the student add-on (tools/rc2-sim.sh; built on integration_test/s6model_sim_test.dart).
// Synthetic data only.
//  1. load with the add-on; 2. switch off -> unloaded, file kept, no-AI mode (a no-AI scan of synth1 saved: Book
//  row); 3. switch on -> loads; 4. Delete model file (confirm) -> first-run screens (Settings "Get the model",
//  Scan card, Chat note); 5. the host pushes again (CHOBO_PUSH -> tools/push-model.sh --sim <udid> --adapter)
//  -> Check again -> loads, sha256 computed again (no cache), add-on applied; 6. delete the scan with its row ->
//  Undo brings the row back; 7. Import model from Files: the copy path on the real file (scripted pick), then
//  the system picker opened from Get the model (screenshot; not drivable). Ends on Book + Summary.
// The free-space tips with a fake reader are host tests (test/app/model_switch_test.dart,
// test/screens/model_ui_test.dart), run by tools/rc2-sim.sh.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/sys.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/screens/scan/scan_history.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const adapterSrc = String.fromEnvironment('CHOBO_ADAPTER_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);
const shop = 'フレッシュマートさくら';
const total = 1569;

// ignore: avoid_print
void log(String s) => print('CHOBO_RC2 J9 $s');

final failures = <String>[];
void check(bool ok, String what) {
  log('${ok ? 'PASS' : 'FAIL'} $what');
  if (!ok) failures.add(what);
}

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

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 900}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 400);
  // ignore: avoid_print
  print('CHOBO_SHOT j9-$name');
  await idle(t, holdSec * 1000);
}

Future<void> tap(WidgetTester t, Finder f, {int settleMs = 800}) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
  await idle(t, settleMs);
}

/// A key on a lazy list's unbuilt part is scrolled to first (lazy_list.dart).
Future<void> tapKey(WidgetTester t, String key, {int settleMs = 800}) async {
  if (find.byKey(ValueKey(key)).evaluate().isEmpty) await reveal(t, key);
  await tap(t, find.byKey(ValueKey(key)), settleMs: settleMs);
}

Future<void> back(WidgetTester t) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
}

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

int? mb(Object? v) => v is int ? (v / 1048576).round() : null;

Future<List<Map<String, Object?>>> liveRows() async => [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live') r];

/// Type into [key] with the software keyboard up; the Done bar brings it down.
Future<void> typeWithKeyboard(WidgetTester t, String key, String value) async {
  final f = find.byKey(ValueKey(key));
  await reveal(t, key);
  await tap(t, f, settleMs: 300);
  await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard for $key', seconds: 20).catchError((_) {});
  await idle(t, 800);
  check(keyboardInset(t) > 0 && has('keyboard_bar'), 'software keyboard + Done bar up on $key (inset ${keyboardInset(t).toStringAsFixed(0)})');
  await t.enterText(f, value);
  await idle(t, 300);
  if (has('keyboard_done')) await tapKey(t, 'keyboard_done', settleMs: 300);
  await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down ($key)', seconds: 20).catchError((_) {});
  check(keyboardInset(t) == 0, 'Done bar brings the keyboard down ($key)');
  await closeEditor(t); // back on the record
}

/// Summary: step the period arrows until the month label for [ym] shows (the UI path).
Future<bool> summaryMonth(WidgetTester t, AppLocalizations l, String ym) async {
  final want = MaterialLocalizations.of(t.element(find.byKey(const ValueKey('tab_summary')))).formatMonthYear(DateTime.parse('$ym-01'));
  final now = DateTime.now();
  for (var i = 0; i < 30 && find.text(want).evaluate().isEmpty; i++) {
    final shownNow = find.text(MaterialLocalizations.of(t.element(find.byKey(const ValueKey('tab_summary')))).formatMonthYear(DateTime(now.year, now.month))).evaluate().isNotEmpty;
    // from the current month go back; otherwise first forward to the current month
    final goBack = shownNow || i >= 15;
    await tap(t, find.byTooltip(goBack ? l.summaryPrev : l.summaryNext), settleMs: 700);
  }
  return find.text(want).evaluate().isNotEmpty;
}

/// Book tab: go to month [ym] with the month picker (the UI path).
Future<void> bookMonth(WidgetTester t, AppLocalizations l, String ym) async {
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('rc2 journey 9: model switch and files', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    Directory('${docs.path}/models').createSync(recursive: true);
    final modelLink = Link('${docs.path}/models/$modelFileName');
    if (!modelLink.existsSync()) modelLink.createSync(modelSrc);
    File(adapterSrc).copySync('${docs.path}/models/$adapterFileName');
    final tmp = Directory('${(await getTemporaryDirectory()).path}/rc2j9')..createSync(recursive: true);

    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    await m.setPref('last_tab', 4);
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init', seconds: 300);
    await skipOnboarding(t);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load');
    log('1 load: ${m.loadInfo.split('\n').take(2).join(' / ')} adapter=${m.adapterInfo} format=${m.extractFormat}');
    check(m.modelLoaded, '1: the model loads with the add-on');
    check((m.adapterInfo ?? '').isNotEmpty && m.extractFormat == 'bare', '1: student add-on applied, format bare (${m.adapterInfo}; ${m.extractFormat})');
    await m.refreshFreeSpace();
    log('1 free space ${m.freeBytes} bytes; model ${m.modelSize}; files ${m.modelFilesBytes}');
    await idle(t, 500);
    await shot(t, '01-settings-on');

    // ---- 2. switch off: unloads, file kept, no-AI mode; a no-AI scan saved
    var sw = Stopwatch()..start();
    await tapKey(t, 'model_switch', settleMs: 300);
    await waitFor(t, () => !m.modelLoaded, 'unloaded', seconds: 120);
    log('2 switch off: unloaded in ${sw.elapsedMilliseconds} ms; enabled=${m.modelEnabled} memory ${Sys.fmt(await Sys.memory())}');
    check(!m.modelLoaded && m.modelPresent && !m.modelEnabled && File(m.modelPath).existsSync(), '2: switch off unloads, the file is kept');
    await shot(t, '02-settings-off');
    await tapKey(t, 'tab_scan', settleMs: 500);
    check(has('scan_no_ai'), '2: Scan shows the no-AI card');
    await shot(t, '03-scan-no-ai');
    src.next.add(File('$imagesDir/synth1.jpg').copySync('${tmp.path}/synth1.jpg').path);
    sw = Stopwatch()..start();
    await tapKey(t, 'take_photo');
    await tapKey(t, 'scan_done');
    await waitFor(t, () => m.items.isNotEmpty && m.items.first.finished, 'no-AI receipt', seconds: 300);
    final it = m.items.first;
    final rc = (it.result?['receipt'] as Map?) ?? const {};
    log('2 no-AI receipt in ${sw.elapsedMilliseconds} ms: no_ai=${it.result?['no_ai']} date_iso=${it.result?['date_iso']} '
        'registration=${rc['registration_number']} loaded_during=${m.modelLoaded}');
    check(it.result?['no_ai'] == true && !m.modelLoaded, '2: the receipt is read in no-AI mode, the model stays unloaded');
    await tapKey(t, 'item_${it.imagePath}', settleMs: 1500);
    FocusManager.instance.primaryFocus?.unfocus();
    await idle(t, 500);
    check(has('decision_no_ai'), '2: review shows the no-AI fill-in banner');
    await shot(t, '04-review-no-ai');
    await typeWithKeyboard(t, 'merchant', shop);
    await typeWithKeyboard(t, 'total', '$total');
    await shot(t, '05-review-typed');
    await tapKey(t, 'save', settleMs: 1500);
    await waitFor(t, () => has('ok'), 'saved dialog', seconds: 30);
    await tapKey(t, 'ok', settleMs: 1000);
    await back(t);
    await idle(t, 800);
    var rows = await liveRows();
    check(it.reviewed == 'saved' && rows.length == 1 && rows.single['amount_jpy'] == total && rows.single['store'] == shop,
        '2: Book has the one no-AI row ¥$total $shop (${rows.length} rows)');

    // ---- 3. switch on -> loads
    await tapKey(t, 'tab_settings', settleMs: 300);
    sw = Stopwatch()..start();
    await tapKey(t, 'model_switch', settleMs: 300);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'reload', seconds: 600);
    log('3 switch on: loaded in ${sw.elapsedMilliseconds} ms: ${m.loadInfo.split('\n').first}');
    check(m.modelLoaded && m.modelEnabled, '3: switch on loads');
    await shot(t, '06-settings-on-again');

    // ---- 4. Delete model file -> first-run screens
    final freeBefore = await m.refreshFreeSpace();
    final bytes = m.modelFilesBytes;
    await tapKey(t, 'model_delete', settleMs: 800);
    check(has('model_delete_confirm'), '4: Delete asks first');
    await shot(t, '07-delete-confirm');
    sw = Stopwatch()..start();
    await tapKey(t, 'model_delete_confirm', settleMs: 300);
    await waitFor(t, () => !m.modelPresent, 'deleted', seconds: 120);
    await idle(t, 800);
    final resetLog = File('${m.root!.path}/reset-log.jsonl');
    log('4 delete: ${sw.elapsedMilliseconds} ms, files $bytes bytes, free $freeBefore -> ${m.freeBytes}; '
        'states=${Directory('${m.root!.path}/models/states').existsSync()} adapter=${File('${m.root!.path}/models/$adapterFileName').existsSync()} '
        'sha cache=${File('${m.modelPath}.sha256.json').existsSync()} log=${resetLog.existsSync() ? resetLog.readAsLinesSync().last : 'none'}');
    check(!m.modelPresent && !m.modelLoaded && !File(m.modelPath).existsSync() && !Link(m.modelPath).existsSync(), '4: the model file is gone, unloaded');
    check(!File('${m.modelPath}.sha256.json').existsSync(), '4: the sha cache went with it (the next load re-hashes)');
    check(has('model_get'), '4: Settings shows "Get the model" (first-run state)');
    await shot(t, '08-settings-not-on-phone');
    await tapKey(t, 'model_get', settleMs: 800);
    check(has('import_files'), '4: the Get the model page offers Import from Files');
    await shot(t, '09-get-the-model');
    await back(t);
    await tapKey(t, 'tab_scan', settleMs: 500);
    check(find.textContaining('Model not on this phone yet').evaluate().isNotEmpty, '4: Scan says "Model not on this phone yet"');
    await shot(t, '10-scan-model-missing');
    await tapKey(t, 'tab_chat', settleMs: 500);
    check(has('chat_model_settings'), '4: Chat shows the needs-model note');
    await shot(t, '11-chat-needs-model');
    await tapKey(t, 'chat_model_settings', settleMs: 500);
    check(has('model_switch') || has('model_get'), '4: the Chat note leads to Settings');

    // ---- 5. the host pushes model + add-on again; Check again -> loads, sha re-verified
    // ignore: avoid_print
    print('CHOBO_PUSH');
    sw = Stopwatch()..start();
    await waitFor(t, () {
      if (!m.modelPresent) m.checkModel();
      return m.modelPresent && File('${m.root!.path}/models/$adapterFileName').existsSync();
    }, 'pushed model', seconds: 900);
    final cacheBefore = File('${m.modelPath}.sha256.json').existsSync();
    log('5 model back after ${sw.elapsedMilliseconds} ms; sha cache present=$cacheBefore');
    sw = Stopwatch()..start();
    await tapKey(t, 'recheck', settleMs: 300);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'load after push', seconds: 900);
    log('5 loaded in ${sw.elapsedMilliseconds} ms sha=${m.modelSha} cache now=${File('${m.modelPath}.sha256.json').existsSync()} '
        'adapter=${m.adapterInfo} format=${m.extractFormat}');
    check(m.modelLoaded, '5: loads after the push');
    check(!cacheBefore && m.modelSha == kModelSha256 && File('${m.modelPath}.sha256.json').existsSync(),
        '5: sha256 computed again and verified (no cache before, ${m.modelSha?.substring(0, 12)})');
    check(m.extractFormat == 'bare', '5: the add-on is applied again (bare)');
    await shot(t, '12-settings-loaded-after-push');

    // ---- 6. delete the past scan with its book row, then Undo
    m.items.clear();
    m.history
      ..clear()
      ..addAll(readScanHistory(m.root!));
    m.bookChanged();
    final before6 = (await liveRows()).length;
    await tapKey(t, 'tab_scan', settleMs: 800);
    final past = m.history.first;
    await tapKey(t, 'history_${past.datasetDir}', settleMs: 1200);
    await t.dragUntilVisible(find.byKey(const ValueKey('scan_delete')), find.byType(ListView).first, const Offset(0, -300));
    await idle(t, 300);
    await tapKey(t, 'scan_delete', settleMs: 1200);
    await shot(t, '13-delete-scan-confirm');
    await tapKey(t, 'scan_delete_confirm', settleMs: 1200);
    final after6 = (await liveRows()).length;
    check(!Directory(past.datasetDir!).existsSync() && before6 == 1 && after6 == 0, '6: scan deleted with its row ($before6 -> $after6)');
    await shot(t, '14-scan-deleted-undo');
    await tap(t, find.text('Undo'), settleMs: 1500);
    rows = await liveRows();
    check(rows.length == 1 && rows.single['amount_jpy'] == total && !Directory(past.datasetDir!).existsSync(),
        '6: Undo brings the row back, the photo stays deleted');

    // ---- 7a. Import model from Files: the copy path on the real file (the picker's asCopy result emulated)
    final inbox = Directory('${(await getTemporaryDirectory()).path}/rc2-Inbox')..createSync(recursive: true);
    final picked = Link('${inbox.path}/$modelFileName')..createSync(modelSrc);
    final space = await m.spaceFor(const FilesSource());
    log('7 space for a Files import: free ${space.free} need ${space.need} margin ${space.margin} -> ${space.verdict.name}');
    var peak = 0, last = 0;
    final memStart = (await Sys.memory())['phys_footprint'];
    sw = Stopwatch()..start();
    final r = await t.runAsync(() => m.importModel(picked.path, onProgress: (done, all) {
          if (done - last >= 256 * 1024 * 1024 || done == all) {
            last = done;
            unawaited(Sys.memory().then((x) {
              final f = x['phys_footprint'];
              if (f is int && f > peak) peak = f;
            }));
          }
        }));
    final ms = sw.elapsedMilliseconds;
    log('7 import copy: ${r!.end.name} ${r.bytes} bytes in $ms ms, sha ok=${r.sha256 == kModelSha256}, footprint start ${mb(memStart)} MB '
        'peak ${mb(peak)} MB; link removed=${!picked.existsSync()}');
    check(r.sha256 == kModelSha256 && FileSystemEntity.typeSync(m.modelPath, followLinks: false) == FileSystemEntityType.file,
        '7: Import from Files copies the real file, sha256 verified');
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'load after import', seconds: 900);
    check(m.modelLoaded, '7: loads after the import');

    // ---- Book + Summary (before the system picker covers the screen)
    rows = await liveRows();
    final ym = '${rows.isEmpty ? '' : rows.single['date']}'.padRight(7).substring(0, 7);
    final doc = await BookStore.current!.month(DateTime.parse('$ym-01'));
    log('END rows ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['source']]).toList())} period $ym total=${doc['total']} '
        'actual_all=${doc['actual_all']}');
    check(rows.length == 1 && doc['total'] == total, 'end: Book 1 row ¥$total, period document $ym total $total');
    final l = AppLocalizations.of(t.element(find.byKey(const ValueKey('tab_book'))))!;
    await tapKey(t, 'tab_book', settleMs: 1500);
    await bookMonth(t, l, ym);
    check(find.text(shop).evaluate().isNotEmpty, 'end: Book $ym shows the row $shop');
    await shot(t, '15-book');
    await tapKey(t, 'tab_summary', settleMs: 2000);
    check(await summaryMonth(t, l, ym), 'end: Summary period arrows reach $ym');
    await tap(t, find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(l.summaryPageBudget)), settleMs: 1500);
    check(find.text(yen(total)).evaluate().isNotEmpty, 'end: Summary Budget $ym shows ${yen(total)}');
    await shot(t, '15b-summary-budget');

    // ---- 7b. the system document picker from Get the model (opens; not drivable)
    await tapKey(t, 'tab_settings', settleMs: 500);
    await m.deleteModelFiles();
    await idle(t, 800);
    await tapKey(t, 'model_get', settleMs: 800);
    await t.tap(find.byKey(const ValueKey('import_files')));
    await idle(t, 4000);
    await shot(t, '16-files-picker');
    log('7 picker requested (system UI: see the screenshot; the test cannot pick in it)');
    await idle(t, 1000);

    log('END failures=${failures.length} $failures');
    expect(failures, isEmpty);
  });
}
