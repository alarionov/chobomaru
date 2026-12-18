// v6 release checklist (docs/release-checklist.md, section B), journeys 2-5 on one simulator, real model
// on the CPU (tools/rc1-sim.sh). The app stays installed between stages (CHOBO_STAGE); the host pushes the
// model files between them with tools/push-model.sh --sim, as the owner does on the phone:
//   nomodel  fresh install, no model: the app starts without it (no-AI status).        host: push base model
//   j2       relaunch -> the model auto-loads (timed); journey 2 on the BASE model.    host: push the add-on
//   j3       relaunch -> base + student add-on (bare); journey 3: the same with the scripted camera (multi-shot).
//   j4       delete one scan (+ its row; Undo brings the row back, the photo stays deleted) -> Settings ›
//            Delete all (both toggles) -> Book and dataset empty, models/ kept and loaded -> journey 2 again.
//   j5a      a receipt processed and left unsaved; a second one killed mid-reading (host: simctl terminate).
//   j5b      relaunch: the unsaved one is in "To review" with Save -> Save -> in the Book; the killed one
//            is back as "Process again" -> processed.
// Synthetic receipts only. Every journey ends with assertions on the core's rows and the period document.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/core/sys.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'rc1_common.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'nomodel');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('rc1 $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    stagePrefix = '$stage-';
    final wall = Stopwatch()..start();
    final docs = await getApplicationDocumentsDirectory();
    final tmp = Directory('${(await getTemporaryDirectory()).path}/rc1')..createSync(recursive: true);
    final src = ScriptedSource();
    final models = Directory('${docs.path}/models');
    final modelFile = File('${models.path}/$modelFileName'), adapter = File('${models.path}/$adapterFileName');
    log('$stage docs=${docs.path} model=${modelFile.existsSync()} adapter=${adapter.existsSync()}');

    final m = await start(t, src);
    final initMs = wall.elapsedMilliseconds;
    Future<void> waitLoad() async {
      await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
      log('$stage LOAD wall_ms=${wall.elapsedMilliseconds} (init done at $initMs ms) info="${m.loadInfo.split('\n').first}" '
          'adapter="${m.adapterInfo}" format=${m.extractFormat}');
    }

    switch (stage) {
      case 'nomodel':
        await idle(t, 2000);
        check(!modelFile.existsSync() && !m.modelPresent && !m.modelLoaded, 'nomodel: no model file, nothing loaded');
        check(hasKey('scan_no_ai'), 'nomodel: the Scan tab shows the no-model status card');
        await shot(t, '01-no-model');
        File('${docs.path}/rc1-installed.txt').writeAsStringSync('ok');

      case 'j2':
        // ---- the model arrived (pushed by the host): it auto-loads at launch, base model alone
        check(modelFile.existsSync() && !adapter.existsSync(), 'j2: model pushed, no add-on');
        check(m.modelLoading || m.modelLoaded, 'j2: the model auto-loads at launch (no tap)');
        await shot(t, '01-model-loading');
        await waitLoad();
        check(m.modelLoaded && m.adapterInfo == null && m.extractFormat == 'fenced', 'j2: base model loaded, no adapter, format fenced');
        await shot(t, '02-model-loaded');
        final w0 = wall.elapsedMilliseconds;
        await batchJourney(t, m, src, 'j2', camera: false, tmp: tmp.path);
        final fmts = m.items.map((i) => i.result?['format']).toSet();
        check(fmts.length == 1 && fmts.single == 'fenced', 'j2: every receipt read in fenced format (base model): $fmts');
        log('j2 JOURNEY run_ms=${wall.elapsedMilliseconds - w0}');

      case 'j3':
        check(adapter.existsSync(), 'j3: add-on pushed (models/adapter.gguf)');
        await waitLoad();
        check(m.modelLoaded && m.extractFormat == 'bare' && (m.adapterInfo ?? '').contains('loaded, sha256'), 'j3: model + add-on loaded, format bare');
        // setup: the same empty start as journey 2 (journey 2's rows removed)
        await m.wipe(dataset: true, book: true, exportedFirst: false);
        await waitFor(t, () => BookStore.current != null, 'book reopened');
        await idle(t, 1000);
        final w0 = wall.elapsedMilliseconds;
        await batchJourney(t, m, src, 'j3', camera: true, tmp: tmp.path);
        final fmts = m.items.where((i) => !i.history).map((i) => i.result?['format']).toSet();
        check(fmts.length == 1 && fmts.single == 'bare', 'j3: every receipt read in bare format (add-on): $fmts');
        log('j3 JOURNEY run_ms=${wall.elapsedMilliseconds - w0}');

      case 'j4':
        await waitLoad();
        final w0 = wall.elapsedMilliseconds;
        var rows = await liveRows();
        log('j4 start ROWS ${rowsText(rows)} history=${m.history.length}');
        check(rows.length == 3, 'j4: starts with journey 3\'s 3 rows');
        // ---- delete one scan (synth1's, with its book row)
        // synth1's scan (synth1b, the same receipt, has the same total; its row was removed in Find duplicates in
        // journey 3, core pass15): the one linked to a live row
        Processed? h;
        for (final i in m.history.where((i) => ((i.result?['receipt'] as Map?)?['total']) == 1569)) {
          final link = await m.scanLink(i);
          log('j4 history ${i.datasetDir?.split('/').last} final=${i.finalState} link row=${link.rowId} event=${link.eventId}');
          if (link.rowId != null) h ??= i;
          // synth1b (its row removed as an extra copy): linked to no live row, so never offered as the row to delete
          if (link.rowId == null) log('j4: the removed copy\'s scan: history ${i.finalState}, no live row');
        }
        check(h != null, 'j4: synth1\'s saved scan is in Scan history');
        final dir = h!.datasetDir!;
        await tapKey(t, 'history_$dir', settleMs: 1800);
        await shot(t, '01-scan-page');
        await tapKey(t, 'scan_delete', settleMs: 1500);
        check(hasKey('scan_delete_linked') && hasKey('scan_delete_row'), 'j4: the delete dialog names the linked book row (box checked)');
        await shot(t, '02-delete-dialog');
        await tapKey(t, 'scan_delete_confirm', settleMs: 1500);
        await waitForAsync(t, () async => (await liveRows()).length == 2, 'row deleted');
        rows = await liveRows();
        check(rows.length == 2 && !rows.any((r) => r['amount_jpy'] == 1569) && !Directory(dir).existsSync(),
            'j4: scan deleted with its row (2 rows left, folder gone)');
        await shot(t, '03-deleted');
        check(hasKey('scan_delete_undo'), 'j4: the snackbar offers Undo');
        await tapKey(t, 'scan_delete_undo', settleMs: 1500);
        await waitForAsync(t, () async => (await liveRows()).length == 3, 'undo row delete');
        rows = await liveRows();
        check(rows.length == 3 && rows.any((r) => r['amount_jpy'] == 1569) && !Directory(dir).existsSync(),
            'j4: Undo brought the row back (3 rows), the photo stays deleted');
        await shot(t, '04-undo');
        await assertBookAndSummary(t, m, 'j4-05', '2026-05', expectRows: 3, expectTotal: 2299);

        // probe: the split receipt's scan (one event, two rows): what does Delete remove? (Undo restores)
        final hs = m.history.where((i) => '${(i.result?['receipt'] as Map?)?['merchant']}'.contains('ひばり')).firstOrNull;
        if (hs != null) {
          final ls = await m.scanLink(hs);
          log('j4 PROBE split scan ${hs.datasetDir?.split('/').last} link row=${ls.rowId} event=${ls.eventId}');
          await tapKey(t, 'tab_scan', settleMs: 800);
          await t.scrollUntilVisible(find.byKey(ValueKey('history_${hs.datasetDir}')), 200, scrollable: find.byType(Scrollable).first);
          await tapKey(t, 'history_${hs.datasetDir}', settleMs: 1800);
          await tapKey(t, 'scan_delete', settleMs: 1500);
          final linkedText = hasKey('scan_delete_linked') ? t.widget<Text>(find.byKey(const ValueKey('scan_delete_linked'))).data : null;
          log('j4 PROBE split delete dialog: "$linkedText"');
          check(linkedText != null && linkedText.contains('¥730'), 'j4: the split scan\'s delete dialog names its rows with ¥730');
          await shot(t, '05p-split-delete-dialog');
          await tapKey(t, 'scan_delete_confirm', settleMs: 2500);
          final rs = await liveRows();
          final taxi = rs.where((r) => '${r['store']}'.contains('ひばり')).toList();
          log('j4 PROBE after deleting the split scan: rows=${rs.length} taxi rows left=${rowsText(taxi)}');
          check(taxi.isEmpty, 'j4: deleting the split receipt\'s scan removes both of its rows (left ${taxi.length})');
          await shot(t, '05q-split-deleted');
          if (hasKey('scan_delete_undo')) {
            await tapKey(t, 'scan_delete_undo', settleMs: 2000);
            final ru = await liveRows();
            log('j4 PROBE after Undo: rows=${ru.length} ${rowsText(ru.where((r) => '${r['store']}'.contains('ひばり')).toList())}');
            check(ru.length == 3 && ru.where((r) => '${r['store']}'.contains('ひばり')).length == 2,
                'j4: one Undo of the split scan delete brings both taxi rows back (3 rows, got ${ru.length})');
          }
        }

        // ---- Settings › Delete all (both toggles)
        await tapKey(t, 'tab_settings', settleMs: 1500);
        await t.scrollUntilVisible(find.byKey(const ValueKey('wipe')), 300, scrollable: find.byType(Scrollable).first);
        await tapKey(t, 'wipe', settleMs: 1500);
        bool sw(String k) => t.widget<SwitchListTile>(find.byKey(ValueKey(k))).value;
        check(sw('wipe_dataset') && sw('wipe_book'), 'j4: Delete all: both toggles on');
        await shot(t, '06-delete-all-sheet');
        await tapKey(t, 'wipe_continue', settleMs: 1000);
        await shot(t, '07-delete-all-confirm');
        await tapKey(t, 'wipe_confirm', settleMs: 2500);
        await waitFor(t, () => !hasKey('wipe_confirm') && BookStore.current != null, 'wipe', seconds: 120);
        await idle(t, 1500);
        rows = await liveRows();
        final ds = Directory('${docs.path}/dataset');
        final folders = ds.existsSync() ? ds.listSync().whereType<Directory>().length : 0;
        final modelsLeft = models.listSync().map((e) => e.path.split('/').last).toList();
        log('j4 after delete all: rows=${rows.length} dataset folders=$folders items=${m.items.length} history=${m.history.length} '
            'models=$modelsLeft loaded=${m.modelLoaded} adapter="${m.adapterInfo}"');
        check(rows.isEmpty, 'j4: Book empty after Delete all');
        check(folders == 0 && m.items.isEmpty && m.history.isEmpty, 'j4: dataset empty (no folders, no scans listed)');
        check(modelFile.existsSync() && adapter.existsSync(), 'j4: models/ kept (model + add-on)');
        check(m.modelLoaded && m.extractFormat == 'bare', 'j4: model still loaded (bare)');
        await shot(t, '08-after-delete-all');
        await tapKey(t, 'tab_scan', settleMs: 1200);
        // ---- journey 2 again
        await batchJourney(t, m, src, 'j4r', camera: false, tmp: tmp.path);
        // privacy: the recreated dataset/ and book/ (and models/) carry the backup-exclusion flag at once,
        // without a relaunch (iOS isExcludedFromBackup via chobo/sys backupExcluded)
        final ex = await Sys.backupExcluded();
        log('j4 backup excluded after Delete all + scan: ${jsonEncode(ex)}');
        check(ex['models'] == true && ex['dataset'] == true && ex['book'] == true,
            'j4: models/, dataset/ and book/ excluded from backups right after Delete all + a new scan');
        log('j4 JOURNEY run_ms=${wall.elapsedMilliseconds - w0}');

      case 'j5a':
        await waitLoad();
        final w0 = wall.elapsedMilliseconds;
        final before = await liveRows();
        check(before.length == 3, 'j5a: starts with 3 rows (journey 4)');
        final r4 = '${tmp.path}/receipt4.png';
        await t.runAsync(() => renderReceipt(r4));
        src.next.add(r4);
        await tapKey(t, 'pick', settleMs: 1500);
        await waitFor(t, () => byName(m, 'receipt4.png')?.finished == true && !m.busy, 'receipt4', seconds: 900);
        final it4 = byName(m, 'receipt4.png')!;
        final rc4 = (it4.result?['receipt'] as Map?) ?? const {};
        log('j5a RESULT receipt4 ${it4.status} ${rc4['merchant']} ${it4.result?['date_iso']} ${rc4['total']} items=${jsonEncode(rc4['items'])}');
        check(it4.reviewed == null && File('${it4.datasetDir}/result.json').existsSync() && !File('${it4.datasetDir}/final.json').existsSync(),
            'j5a: receipt4 processed and left unsaved (no final.json)');
        check((await liveRows()).length == 3, 'j5a: nothing added to the Book');
        await shot(t, '01-receipt4-unsaved');
        File('${docs.path}/rc1-receipt4.txt').writeAsStringSync(it4.datasetDir!.split('/').last);
        // a second receipt, killed mid-reading
        final k = File('$imagesDir/synth1.jpg').copySync('${tmp.path}/killed-synth1.jpg').path;
        src.next.add(k);
        await tapKey(t, 'pick', settleMs: 500);
        await waitFor(t, () => byName(m, 'killed-synth1.jpg')?.stage == ProcessStage.understanding, 'kill target extract', seconds: 300);
        await idle(t, 2500);
        final kd = byName(m, 'killed-synth1.jpg')!.datasetDir!;
        final meta = jsonDecode(File('$kd/meta.json').readAsStringSync()) as Map;
        log('j5a kill target ${kd.split('/').last} meta.status=${meta['status']}');
        File('${docs.path}/rc1-killed.txt').writeAsStringSync(kd.split('/').last);
        await shot(t, '02-reading-before-kill');
        log('j5a JOURNEY part1 run_ms=${wall.elapsedMilliseconds - w0}');
        log('FAILURES ${jsonEncode(failures)}');
        // ignore: avoid_print
        print('CHOBO_KILL now');
        await idle(t, 600000); // the host terminates the app here

      case 'j5b':
        final w0 = wall.elapsedMilliseconds;
        final d4 = File('${docs.path}/rc1-receipt4.txt').readAsStringSync().trim();
        final dk = File('${docs.path}/rc1-killed.txt').readAsStringSync().trim();
        final it4 = m.items.where((i) => i.datasetDir?.split('/').last == d4).firstOrNull;
        log('j5b RELAUNCH items=${m.items.map((i) => '${i.datasetDir?.split('/').last}:${i.status}').toList()} '
            'interrupted=${m.interrupted.map((r) => r.folder?.split('/').last).toList()} history=${m.history.length}');
        check(it4 != null && !it4.history && it4.reviewed == null, 'j5b: receipt4 is back in "To review" (not read-only history)');
        final killed = m.interrupted.where((r) => r.folder?.split('/').last == dk).firstOrNull;
        check(killed != null && hasKey('interrupted_${killed.imagePath}') && hasKey('interrupted_process'),
            'j5b: the receipt killed mid-reading is back as "Process again"');
        await idle(t, 1000);
        await shot(t, '01-relaunch');
        final before = await liveRows();
        await tapKey(t, 'item_${it4!.imagePath}', settleMs: 2000);
        check(hasKey('save'), 'j5b: receipt4 opens the review screen with Save');
        await shot(t, '02-receipt4-review');
        final ans = await tapSave(t);
        await shot(t, '03-receipt4-saved');
        await okDialogs(t);
        await backToRoot(t);
        final after = await liveRows();
        final added = after.where((r) => !before.any((b) => b['row_id'] == r['row_id'])).toList();
        log('j5b ADDED ${rowsText(added)}');
        check(ans.contains('Saved') && added.isNotEmpty && added.fold<num>(0, (a, r) => a + (r['amount_jpy'] as num)) == 1000 &&
                added.every((r) => r['date'] == '2026-05-30' && '${r['store']}'.contains('ことり')),
            'j5b: receipt4 saved after the relaunch: ¥1,000 on 2026-05-30 in the Book');
        await assertBookAndSummary(t, m, 'j5b-04', '2026-05', expectRows: 3 + added.length, expectTotal: 3299);
        // the killed receipt: Process again
        await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
        await tapKey(t, 'interrupted_process', settleMs: 1500);
        await waitFor(t, () => m.interrupted.isEmpty && !m.busy && m.items.any((i) => i.datasetDir?.split('/').last == dk && i.finished),
            'process again', seconds: 900);
        final ik = m.items.firstWhere((i) => i.datasetDir?.split('/').last == dk);
        final rck = (ik.result?['receipt'] as Map?) ?? const {};
        log('j5b RESULT killed ${ik.status} ${rck['merchant']} ${ik.result?['date_iso']} ${rck['total']} format=${ik.result?['format']}');
        check(ik.status == 'accept' && rck['total'] == 1569 && ik.reviewed == null, 'j5b: Process again read it (accept ¥1,569), waiting in To review');
        await shot(t, '05-processed-again');
        check((await liveRows()).length == after.length, 'j5b: Process again saved nothing by itself');
        log('j5b JOURNEY run_ms=${wall.elapsedMilliseconds - w0}');
    }
    log('FAILURES ${jsonEncode(failures)}');
    log('done $stage wall_ms=${wall.elapsedMilliseconds}');
    expect(failures, isEmpty);
  });
}
