// Store-packs milestone M5 (iOS 27.2 simulator; tools/ios/packs-m5-sim.sh builds and runs it): the merged packs
// build (CHOBO_STORE=true, CHOBO_MODEL_DELIVERY=packs, CHOBO_PACK_PROBE=true) through the app's own screens. The
// packs come from the stand-in HTTPS server (src/spike-assetpacks/mockserve.py) via MBAURLOverride. The subscription
// is the test fake (test/support/fake_subscription_store.dart, subscribed) passed to ChoboApp's existing
// subscriptionStore parameter; nothing test-only is in lib/. The receipt is the code-drawn synthetic j12a
// (integration_test/assets/v7, CHOBO_V7_IMAGES). Screenshots: "CHOBO_SHOT <name>" (the host runs simctl io).
// One stage per launch, named by the host in Documents/m5-stage.txt (written before each launch):
//   fetch    first launch -> the AI model card (nothing asked at launch) -> Download -> progress -> ready notice ->
//            the model loads -> one receipt read and saved -> the diagnostics line
//   offline  relaunch with the server stopped: still ready, the model loads, the sha is cached (not hashed again)
//   refetch  Settings: Delete AI model (confirm) -> the card offers Download -> fetched again -> ready, loads
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart' show AiModelState;
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show runApp;
import 'package:path_provider/path_provider.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fake_subscription_store.dart';
import 'lazy_list.dart';
import 'onboarding_skip.dart';
import 'v7_common.dart';
import 'sim_common.dart';


Future<AppModel> start(WidgetTester t, ScriptedSource src) async {
  final m = AppModel();
  await m.readSettings();
  await m.setPref('locale', 'en');
  await m.setPref('last_tab', 0);
  runApp(ChoboApp(model: m, imageSource: src, subscriptionStore: FakeSubscriptionStore()));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
      seconds: 300);
  return m;
}

String state(AppModel m) => '${m.packs.aiState.name} progress=${((m.packs.progress ?? 0) * 100).toStringAsFixed(1)}%';

Future<void> diag(WidgetTester t, String name) async {
  await tapKey(t, 'tab_settings', settleMs: 800);
  await reveal(t, 'pack_diagnostics_line');
  await idle(t, 500);
  log('DIAG $name ${m0!.packs.diag.line()}');
  await shot(t, name);
}

AppModel? m0;

Future<bool> waitForMaybe(WidgetTester t, bool Function() ok, int seconds) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok() && DateTime.now().isBefore(end)) {
    await idle(t, 200);
  }
  return ok();
}

Future<void> fetchFromCard(WidgetTester t, AppModel m, String prefix) async {
  await tapKey(t, 'tab_settings', settleMs: 800);
  await reveal(t, 'ai_model_download');
  await shot(t, '$prefix-card');
  final sw = Stopwatch()..start();
  log('tap Download (${state(m)})');
  await tapKey(t, 'ai_model_download', settleMs: 300);
  await waitFor(t, () => (m.packs.progress ?? 0) > 0.10, 'progress above 10 %', seconds: 600);
  await reveal(t, 'ai_model_progress');
  log('progress ${state(m)} at ${sw.elapsedMilliseconds} ms');
  await shot(t, '$prefix-progress');
  await waitFor(t, () => m.packs.aiState == AiModelState.ready, 'ready', seconds: 1200);
  log('ready at ${sw.elapsedMilliseconds} ms (${state(m)})');
  // "AI reading is ready." is the Scan screen's banner (once per pack version, until OK)
  await tapKey(t, 'tab_scan', settleMs: 800);
  if (await waitForMaybe(t, () => has('ai_model_ready_notice'), 10)) {
    await shot(t, '$prefix-ready');
    await tapKey(t, 'ai_model_ready_ok', settleMs: 600);
    log('ready notice shown and dismissed');
  } else {
    await shot(t, '$prefix-ready');
    log('ready notice not shown (already seen for this pack version)');
  }
  await waitModel(t, m, 'after $prefix');
  log('model loaded at ${sw.elapsedMilliseconds} ms: loaded=${m.modelLoaded} path=${m.modelFile.path}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_PACKS5';

  testWidgets('M5', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final f = File('${(await getApplicationDocumentsDirectory()).path}/m5-stage.txt');
    final stage = f.existsSync() ? f.readAsStringSync().trim() : 'fetch';
    log('stage $stage');
    final src = ScriptedSource();
    final m = m0 = await start(t, src);
    switch (stage) {
      case 'fetch':
        await idle(t, 1500);
        await shot(t, '01-first-launch');
        await skipOnboarding(t);
        await idle(t, 1000);
        log('after launch: ${state(m)} ensure_called=${m.packs.diag.downloadSeconds != null}');
        check(m.packs.aiState != AiModelState.downloading && m.packs.aiState != AiModelState.ready, 'nothing is fetched at launch');
        await tapKey(t, 'tab_scan', settleMs: 800);
        await shot(t, '02-scan-card');
        await fetchFromCard(t, m, '03');
        check(m.modelLoaded, 'the model loaded from the packs');
        final it = (await pickAndRead(t, m, src, [await copyV7('j12a', 'm5-j12a.jpg')])).single;
        await openReview(t, it);
        await shot(t, '06-review');
        await saveAndClose(t, '07-saved');
        final rows = await liveRows();
        log('book rows ${rows.length}');
        check(rows.isNotEmpty, 'the receipt is saved in the book');
        await diag(t, '08-diagnostics');
      case 'offline':
        await skipOnboarding(t);
        await waitModel(t, m, 'offline relaunch');
        log('offline: ${state(m)} loaded=${m.modelLoaded}');
        check(m.packs.aiState == AiModelState.ready && m.modelLoaded, 'offline: still ready and loaded');
        check(m.packs.diag.shaCached, 'offline: the sha came from the cache (not hashed again)');
        await tapKey(t, 'tab_scan', settleMs: 800);
        await shot(t, '09-offline-scan');
        await diag(t, '10-offline-diagnostics');
      case 'refetch':
        await skipOnboarding(t);
        await waitModel(t, m, 'before delete');
        await tapKey(t, 'tab_settings', settleMs: 800);
        await tapKey(t, 'model_delete', settleMs: 1000);
        await shot(t, '11-delete-confirm');
        await tapKey(t, 'model_delete_confirm', settleMs: 1500);
        await waitFor(t, () => m.packs.aiState == AiModelState.notDownloaded, 'deleted', seconds: 120);
        log('deleted: ${state(m)} loaded=${m.modelLoaded}');
        check(!m.modelLoaded, 'deleted: the model is unloaded');
        await fetchFromCard(t, m, '12');
        check(m.modelLoaded, 're-fetched and loaded');
        await diag(t, '13-refetch-diagnostics');
    }
    log(failures.isEmpty ? 'M5 $stage PASS' : 'M5 $stage FAIL ${failures.join(' | ')}');
    expect(failures, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 60)));
}
