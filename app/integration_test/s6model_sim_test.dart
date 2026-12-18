// Step 6 (owner orders 2026-12-12: the model switch, no-AI mode, Delete model file, free space, Delete for one
// scan), iOS simulator, real model on the CPU with the v3b adapter (tools/s6model-sim.sh). Synthetic data only.
//  1. load with the adapter; Settings shows the switch with the size and the free space;
//  2. switch off -> unloaded; scan synth1 in no-AI mode -> review with the code-filled fields; save it;
//  3. switch on -> loads;
//  4. Delete model file -> "not on this phone" (Settings, Scan card, Chat note);
//  5. the host pushes the model again (CHOBO_PUSH -> tools/push-model.sh --sim) -> Check again -> loads,
//     sha256 computed again;
//  6. delete the past scan with its book row -> Undo brings the row back;
//  7. Import from Files: the copy step on the real 3.1 GB file (time, memory, sha), then the system picker
//     opened from Get the model (it cannot be driven from the test).
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/sys.dart';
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

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const adapterSrc = String.fromEnvironment('CHOBO_ADAPTER_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_S6 $s');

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

int? mb(Object? v) => v is int ? (v / 1048576).round() : null;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('step 6: model switch, no-AI scan, delete model, push back, delete scan, import', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    Directory('${docs.path}/models').createSync(recursive: true);
    final modelLink = Link('${docs.path}/models/$modelFileName');
    if (!modelLink.existsSync()) modelLink.createSync(modelSrc);
    File(adapterSrc).copySync('${docs.path}/models/$adapterFileName');
    final tmp = Directory('${(await getTemporaryDirectory()).path}/s6')..createSync(recursive: true);
    String copy(String n, String as) => (File('$imagesDir/$n.jpg').copySync('${tmp.path}/$as')).path;

    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    await m.setPref('last_tab', 4);
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
    await skipOnboarding(t);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load');
    log('1 load: ${m.loadInfo.split('\n').take(2).join(' / ')} adapter=${m.adapterInfo} format=${m.extractFormat}');
    await m.refreshFreeSpace();
    log('1 free space (chobo/sys freeSpace, important): ${m.freeBytes} bytes; model ${m.modelSize}; files ${m.modelFilesBytes}');
    await idle(t, 500);
    await shot(t, '01-settings-on');

    // ---- 2. switch off, then a no-AI scan
    var sw = Stopwatch()..start();
    await tap(t, find.byKey(const ValueKey('model_switch')), settleMs: 300);
    await waitFor(t, () => !m.modelLoaded, 'unloaded', seconds: 120);
    log('2 switch off: unloaded in ${sw.elapsedMilliseconds} ms; file kept=${m.modelPresent}; enabled=${m.modelEnabled} '
        'memory ${Sys.fmt(await Sys.memory())}');
    await shot(t, '02-settings-off');
    await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 500);
    await shot(t, '03-scan-no-ai');
    src.next.add(copy('synth1', 'synth1.jpg'));
    sw = Stopwatch()..start();
    await tap(t, find.byKey(const ValueKey('take_photo')));
    await tap(t, find.byKey(const ValueKey('scan_done')));
    await waitFor(t, () => m.items.isNotEmpty && m.items.first.finished, 'no-AI receipt', seconds: 300);
    final it = m.items.first;
    final rc = (it.result?['receipt'] as Map?) ?? const {};
    log('2 no-AI receipt in ${sw.elapsedMilliseconds} ms (ocr ${it.ocrMs} ms): status=${it.status} no_ai=${it.result?['no_ai']} '
        'date_iso=${it.result?['date_iso']} registration=${rc['registration_number']} (source ${it.result?['registration_number_source']}) '
        'candidates=${it.result?['registration_candidates']} loads_during=${m.modelLoaded}');
    await tap(t, find.byKey(ValueKey('item_${it.imagePath}')), settleMs: 1500);
    FocusManager.instance.primaryFocus?.unfocus();
    await idle(t, 500);
    await shot(t, '04-review-no-ai');
    await setField(t, 'total', '1569');
    await setField(t, 'merchant', 'フレッシュマートさくら');
    FocusManager.instance.primaryFocus?.unfocus();
    await idle(t, 500);
    await shot(t, '05-review-typed');
    await tap(t, find.byKey(const ValueKey('save')), settleMs: 1500);
    await waitFor(t, () => find.byKey(const ValueKey('ok')).evaluate().isNotEmpty, 'saved dialog', seconds: 30);
    await tap(t, find.byKey(const ValueKey('ok')), settleMs: 1000);
    log('2 saved: reviewed=${it.reviewed}');

    // ---- 3. switch on -> loads
    await tap(t, find.byKey(const ValueKey('tab_settings')), settleMs: 300);
    sw = Stopwatch()..start();
    await tap(t, find.byKey(const ValueKey('model_switch')), settleMs: 300);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'reload', seconds: 600);
    log('3 switch on: loaded in ${sw.elapsedMilliseconds} ms: ${m.loadInfo.split('\n').first}');
    await shot(t, '06-settings-on-again');

    // ---- 4. Delete model file
    final freeBefore = await m.refreshFreeSpace();
    final bytes = m.modelFilesBytes;
    await tap(t, find.byKey(const ValueKey('model_delete')), settleMs: 800);
    await shot(t, '07-delete-confirm');
    sw = Stopwatch()..start();
    await tap(t, find.byKey(const ValueKey('model_delete_confirm')), settleMs: 300);
    await waitFor(t, () => !m.modelPresent, 'deleted', seconds: 120);
    await idle(t, 800);
    final log1 = File('${m.root!.path}/reset-log.jsonl').readAsLinesSync().last;
    log('4 delete: ${sw.elapsedMilliseconds} ms, files $bytes bytes, free $freeBefore -> ${m.freeBytes} (the model is a link to the Mac copy '
        'in this run: no real space comes back); states=${Directory('${m.root!.path}/models/states').existsSync()} '
        'adapter=${File('${m.root!.path}/models/$adapterFileName').existsSync()} log=$log1');
    await shot(t, '08-settings-not-on-phone');
    await tap(t, find.byKey(const ValueKey('model_get')), settleMs: 800);
    await shot(t, '09-get-the-model');
    await back(t);
    await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 500);
    await shot(t, '10-scan-model-missing');
    await tap(t, find.byKey(const ValueKey('tab_chat')), settleMs: 500);
    await shot(t, '11-chat-needs-model');
    await tap(t, find.byKey(const ValueKey('chat_model_settings')), settleMs: 500);
    log('4 chat shortcut -> Settings tab: ${find.byKey(const ValueKey('model_switch')).evaluate().isNotEmpty}');

    // ---- 5. the host pushes the model again; Check again -> loads, sha re-verified
    // ignore: avoid_print
    print('CHOBO_PUSH');
    sw = Stopwatch()..start();
    await waitFor(t, () {
      if (!m.modelPresent) m.checkModel();
      return m.modelPresent;
    }, 'pushed model', seconds: 900);
    log('5 model back after ${sw.elapsedMilliseconds} ms; sha cache present=${File('${m.modelPath}.sha256.json').existsSync()}');
    sw = Stopwatch()..start();
    await tap(t, find.byKey(const ValueKey('recheck')), settleMs: 300);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'load after push', seconds: 900);
    log('5 loaded in ${sw.elapsedMilliseconds} ms (core re-hashed: no cache) sha=${m.modelSha} '
        'cache now=${File('${m.modelPath}.sha256.json').existsSync()} format=${m.extractFormat}');
    await shot(t, '12-settings-loaded-after-push');

    // ---- 6. delete the past scan with its book row, then Undo
    // the saved scan as a past one (as after a restart: Scan history)
    m.items.clear();
    m.history
      ..clear()
      ..addAll(readScanHistory(m.root!));
    m.bookChanged();
    final rowsBefore = (await BookStore.current!.rows()).where((r) => r['state'] == 'live').length;
    await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 800);
    final past = m.history.first;
    await tap(t, find.byKey(ValueKey('history_${past.datasetDir}')), settleMs: 1200);
    await t.dragUntilVisible(find.byKey(const ValueKey('scan_delete')), find.byType(ListView).first, const Offset(0, -300));
    await idle(t, 300);
    await tap(t, find.byKey(const ValueKey('scan_delete')), settleMs: 1200);
    await shot(t, '13-delete-scan-confirm');
    await tap(t, find.byKey(const ValueKey('scan_delete_confirm')), settleMs: 1200);
    final rowsAfter = (await BookStore.current!.rows()).where((r) => r['state'] == 'live').length;
    log('6 deleted scan: folder gone=${!Directory(past.datasetDir!).existsSync()} live rows $rowsBefore -> $rowsAfter '
        'history=${m.history.length}');
    await shot(t, '14-scan-deleted-undo');
    await tap(t, find.text('Undo'), settleMs: 1500);
    final rowsUndone = (await BookStore.current!.rows()).where((r) => r['state'] == 'live').length;
    log('6 undo: live rows $rowsUndone; photo folder still gone=${!Directory(past.datasetDir!).existsSync()}');
    await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 1200);
    await shot(t, '15-book-after-undo');

    // ---- 7a. Import from Files: the copy step on the real file (the picker's asCopy result emulated by a
    // link in tmp: the simulator's picker cannot be driven from the test)
    final inbox = Directory('${(await getTemporaryDirectory()).path}/s6-Inbox')..createSync(recursive: true);
    final picked = Link('${inbox.path}/$modelFileName')..createSync(modelSrc);
    final space = await m.spaceFor(const FilesSource());
    log('7 space for a Files import: free ${space.free} need ${space.need} margin ${space.margin} -> ${space.verdict.name}');
    var peak = 0, last = 0;
    final memStart = (await Sys.memory())['phys_footprint'];
    sw = Stopwatch()..start();
    final r = await t.runAsync(() => m.importModel(picked.path, onProgress: (done, total) {
          if (done - last >= 256 * 1024 * 1024 || done == total) {
            last = done;
            unawaited(Sys.memory().then((x) {
              final f = x['phys_footprint'];
              if (f is int && f > peak) peak = f;
            }));
          }
        }));
    final ms = sw.elapsedMilliseconds;
    log('7 import copy: ${r!.end.name} ${r.bytes} bytes in $ms ms (${(r.bytes / 1e6 / (ms / 1000)).toStringAsFixed(0)} MB/s), '
        'sha ok=${r.sha256 == kModelSha256}, footprint start ${mb(memStart)} MB peak ${mb(peak)} MB; '
        'link removed=${!picked.existsSync()}; model is a real file=${FileSystemEntity.typeSync(m.modelPath, followLinks: false) == FileSystemEntityType.file}');
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'load after import', seconds: 900);
    log('7 loaded after import: ${m.loadInfo.split('\n').first}');

    // ---- 7b. the system document picker from Get the model (opens; not drivable from the test)
    await tap(t, find.byKey(const ValueKey('tab_settings')), settleMs: 500);
    await m.deleteModelFiles(); // back to "not on this phone" for the Get the model page
    await idle(t, 800);
    await tap(t, find.byKey(const ValueKey('model_get')), settleMs: 800);
    await t.tap(find.byKey(const ValueKey('import_files')));
    await idle(t, 4000);
    await shot(t, '16-files-picker');
    log('END picker shown (system UI; the test cannot pick in it)');
  });
}
