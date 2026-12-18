// Backup-exclusion flag check (iOS simulator, tools/backup-flag-sim.sh): are Documents/models, dataset and
// book flagged excluded from iCloud / computer backups (isExcludedFromBackup, the xattr
// com.apple.metadata:com_apple_backup_excludeItem) in each state below? The HOST reads the flag directly on
// the app's data container; the test only brings the app into the state and waits there:
//   prints "CHOBO_CHECK <state> <ack file>", waits until the host writes the ack file (its reading).
// The app's own answer (chobo/sys backupExcluded) is logged too where the tree has it ("not implemented" on
// trees without the fix). Same test on any tree. Stages (CHOBO_STAGE), the app kept installed between them:
//   fresh     first launch after a fresh install                                         -> fresh
//   (host: push-base, the base model into models/)
//   wipe      Settings > Delete all (both toggles, UI), no relaunch                      -> after-wipe
//             then one scan of synth1.jpg (scripted photo picker, UI) + Approve green  -> after-scan
//   relaunch  the app started again                                                      -> relaunch
//   io        Export .chobo.zip (UI, the save sheet scripted) -> Delete all (UI)         -> io-wipe
//             -> Import of that file (UI, the picker scripted) -> import confirmed      -> after-import
//   model     Settings > Delete model file (UI)                                          -> model-deleted
//             -> import of the model file (AppModel.importModel on a link to the Mac copy: the system
//                picker cannot be driven from a test, as in s6model)                     -> model-imported
// Synthetic images only (CHOBO_IMAGES_DIR: synth1.jpg).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'rc3_common.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'fresh');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');

/// The app's own reading (chobo/sys backupExcluded), or why there is none.
Future<String> appSide() async {
  try {
    return jsonEncode(await const MethodChannel('chobo/sys').invokeMethod<Object?>('backupExcluded'));
  } on MissingPluginException {
    return 'not implemented';
  } catch (e) {
    return 'error $e';
  }
}

/// Holds the app in [state] until the host has read the flags.
Future<void> checkpoint(WidgetTester t, String state) async {
  await idle(t, 1000);
  final ack = File('${(await getTemporaryDirectory()).path}/bflag-ack-$state');
  if (ack.existsSync()) ack.deleteSync();
  log('APP $state backupExcluded=${await appSide()}');
  // ignore: avoid_print
  print('CHOBO_CHECK $state ${ack.path}');
  await waitFor(t, () => ack.existsSync(), 'host check $state', seconds: 300);
  await idle(t, 300);
  log('HOST $state ${ack.readAsStringSync().trim()}');
}

Future<void> settingsKey(WidgetTester t, String key) async {
  await tapKey(t, 'tab_settings', settleMs: 1200);
  if (!has(key)) await t.scrollUntilVisible(find.byKey(ValueKey(key)), 300, scrollable: find.byType(Scrollable).first);
  await tapKey(t, key, settleMs: 1500);
}

/// Settings > Delete all, both toggles on, through the real sheet.
Future<void> deleteAll(WidgetTester t) async {
  final old = BookStore.current;
  await settingsKey(t, 'wipe');
  bool sw(String k) => t.widget<SwitchListTile>(find.byKey(ValueKey(k))).value;
  if (!sw('wipe_dataset')) await tapKey(t, 'wipe_dataset');
  if (!sw('wipe_book')) await tapKey(t, 'wipe_book');
  await tapKey(t, 'wipe_continue', settleMs: 1000);
  await tapKey(t, 'wipe_confirm', settleMs: 2500);
  await waitFor(t, () => !has('wipe_confirm') && BookStore.current != null && BookStore.current != old, 'wipe', seconds: 120);
  await idle(t, 1500);
  check((await liveRows()).isEmpty, 'Delete all: Book empty');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_BFLAG';

  testWidgets('backup flag $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final src = ScriptedSource();
    final m = await startApp(t, src: src);
    log('$stage docs=${docs.path} model=${m.modelPresent}');

    switch (stage) {
      case 'fresh':
        await checkpoint(t, 'fresh');

      case 'wipe':
        await waitModel(t, m, 'base');
        await deleteAll(t);
        await checkpoint(t, 'after-wipe');
        src.next.add(await copyImage('synth1', 'synth1.jpg'));
        await tapKey(t, 'tab_scan', settleMs: 800);
        await tapKey(t, 'pick', settleMs: 1500);
        await waitFor(t, () => m.items.isNotEmpty && m.items.every((i) => i.finished) && !m.busy, 'synth1 read', seconds: 1200);
        final s1 = byName(m, 'synth1.jpg');
        log('SYNTH1 ${s1?.status} dir=${s1?.datasetDir?.split('/').last}');
        check(s1 != null && File('${s1.datasetDir}/meta.json').existsSync(), 'synth1 scanned into a new dataset folder');
        if (has('approve_green')) {
          await tapKey(t, 'approve_green', settleMs: 2500);
          await waitFor(t, () => s1?.reviewed == 'saved', 'synth1 approved', seconds: 60, must: false);
        }
        log('rows after the scan: ${(await liveRows()).length}');
        await checkpoint(t, 'after-scan');

      case 'relaunch':
        await checkpoint(t, 'relaunch');

      case 'io':
        final files = ScriptedFiles();
        exchangeFiles = files;
        final rows0 = (await liveRows()).length;
        await settingsKey(t, 'exchange_export');
        await tapKey(t, 'export_continue', settleMs: 300);
        await waitFor(t, () => files.saved.isNotEmpty, 'export saved', seconds: 120);
        final (name, bytes) = files.saved.removeAt(0);
        log('EXPORT $name ${bytes.length} bytes, rows=$rows0');
        await idle(t, 800);
        await deleteAll(t);
        await checkpoint(t, 'io-wipe');
        files.next = PickedFile(name, bytes);
        await settingsKey(t, 'exchange_import');
        await waitFor(t, () => has('import_confirm'), 'import preview', seconds: 120);
        await tapKey(t, 'import_confirm', settleMs: 2500);
        await waitForAsync(t, () async => (await liveRows()).length == rows0, 'imported rows');
        check((await liveRows()).length == rows0, 'import brought back $rows0 rows');
        await okDialogs(t);
        await checkpoint(t, 'after-import');

      case 'model':
        await waitModel(t, m, 'before delete');
        await settingsKey(t, 'model_delete');
        await tapKey(t, 'model_delete_confirm', settleMs: 300);
        await waitFor(t, () => !m.modelPresent, 'model deleted', seconds: 120);
        check(!File(m.modelPath).existsSync(), 'model file deleted');
        await checkpoint(t, 'model-deleted');
        final inbox = Directory('${(await getTemporaryDirectory()).path}/bflag-Inbox')..createSync(recursive: true);
        final picked = Link('${inbox.path}/${m.modelPath.split('/').last}');
        if (picked.existsSync()) picked.deleteSync();
        picked.createSync(modelSrc);
        final r = await t.runAsync(() => m.importModel(picked.path));
        log('IMPORT model ${r?.end.name} ${r?.bytes} bytes');
        check(r != null && r.ok && File(m.modelPath).existsSync(), 'model imported');
        await waitModel(t, m, 'after import');
        await checkpoint(t, 'model-imported');
    }
    endRun('backup flag $stage');
    expect(failures, isEmpty);
  });
}

/// Like [waitFor] for an async condition (store reads).
Future<void> waitForAsync(WidgetTester t, Future<bool> Function() ok, String what, {int seconds = 120}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!(await t.runAsync(ok) ?? false)) {
    if (DateTime.now().isAfter(end)) {
      log('timeout waiting for $what');
      return;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump();
  }
}
