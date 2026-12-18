// RC (1.0.0, store-packs) release journey on the iOS 27.2 simulator (tools/ios/rc-packs-sim.sh builds and runs it):
// the store-packs build (CHOBO_STORE=true, CHOBO_MODEL_DELIVERY=packs, CHOBO_CTX_8192=true; no pack probe, no
// paywall: the default NoPaywallStore, nothing passed to ChoboApp) through the app's own screens. The packs come from
// the stand-in HTTPS server (src/spike-assetpacks/mockserve.py) via MBAURLOverride, as in packs M5. The receipt is
// the code-drawn synthetic j12a (integration_test/assets/v7, CHOBO_V7_IMAGES). Screenshots: "CHOBO_SHOT <name>".
// One launch per fresh install: Chat explainer (Download, Experimental) -> Download -> progress (percent) -> ready
// notice -> one receipt read and saved -> one chat question answered (n_ctx logged) -> Settings: Delete AI model
// (confirm) -> the Chat explainer again. Flutter runs integration tests in debug mode only on the simulator, so the
// release look is checked here: no CheckedModeBanner anywhere.
import 'dart:convert';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart' show AiModelState;
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/chat/chat_widgets.dart' show ChatBubble;
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'onboarding_skip.dart';
import 'sim_common.dart';
import 'v7_common.dart';

String state(AppModel m) => '${m.packs.aiState.name} progress=${((m.packs.progress ?? 0) * 100).toStringAsFixed(1)}%';

void noBanner(String where) => check(find.byType(CheckedModeBanner).evaluate().isEmpty, '$where: no debug banner');

String textOfKey(String key) => textUnder(key);

Future<bool> waitMaybe(WidgetTester t, bool Function() ok, int seconds) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok() && DateTime.now().isBefore(end)) {
    await idle(t, 200);
  }
  return ok();
}

Future<void> chatExplainer(WidgetTester t, String name) async {
  await tapKey(t, 'tab_chat', settleMs: 1000);
  await waitFor(t, () => has('ai_explainer'), 'the Chat explainer ($name)', seconds: 60);
  final title = textOfKey('chat_title'), mark = textOfKey('ai_explainer_experimental');
  log('CHAT_EXPLAINER $name title="$title" mark="$mark" download=${has('ai_model_download')}');
  check(has('ai_model_download'), '$name: the explainer offers Download');
  check(title.contains('Experimental') && mark.isNotEmpty, '$name: the Experimental mark');
  noBanner(name);
  await shot(t, name);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // the simulator runs integration tests in debug mode only; a release build never draws the ribbon (WidgetsApp
  // builds CheckedModeBanner inside an assert). Hidden here as in store_screens_test.dart, and checked absent.
  WidgetsApp.debugAllowBannerOverride = false;
  tag = 'CHOBO_RCP';

  testWidgets('RC packs journey', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    await m.setPref('last_tab', 0);
    runApp(ChoboApp(model: m, imageSource: src)); // the build's own store: NoPaywallStore (no CHOBO_PAYWALL)
    await t.pump();
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
        seconds: 300);
    await idle(t, 1500);
    noBanner('first launch');
    await shot(t, '01-first-launch');
    await skipOnboarding(t);
    await idle(t, 1000);
    log('after launch: ${state(m)}');
    check(m.packs.aiState == AiModelState.notDownloaded, 'fresh install: the model is not on the phone');

    // 2. Chat: the explainer with Download and the Experimental mark
    await chatExplainer(t, '02-chat-explainer');

    // 3. Download from the Chat tab: progress in percent, then ready
    final sw = Stopwatch()..start();
    await tapKey(t, 'ai_model_download', settleMs: 300);
    await waitFor(t, () => (m.packs.progress ?? 0) > 0.05 && has('ai_model_percent'), 'progress shown', seconds: 600);
    await idle(t, 300);
    final pct = textOfKey('ai_model_percent'), size = textOfKey('ai_model_size');
    log('PROGRESS ${state(m)} percent="$pct" size="$size" at ${sw.elapsedMilliseconds} ms');
    check(RegExp(r'^\d{1,3}%$').hasMatch(pct), 'progress shows a percentage');
    await shot(t, '03-progress');
    await waitFor(t, () => m.packs.aiState == AiModelState.ready, 'ready', seconds: 1200);
    log('ready at ${sw.elapsedMilliseconds} ms (${state(m)})');
    await tapKey(t, 'tab_scan', settleMs: 800);
    final notice = await waitMaybe(t, () => has('ai_model_ready_notice'), 20);
    check(notice, 'the ready notice shows');
    await shot(t, '04-ready-notice');
    if (notice) await tapKey(t, 'ai_model_ready_ok', settleMs: 600);
    await waitModel(t, m, 'after download');
    check(m.modelLoaded, 'the model loaded from the packs');

    // 4. one synthetic receipt, read and saved
    final it = (await pickAndRead(t, m, src, [await copyV7('j12a', 'rc-j12a.jpg')])).single;
    await openReview(t, it);
    noBanner('review');
    await shot(t, '05-review');
    await saveAndClose(t, '06-saved');
    final rows = await liveRows();
    log('book rows ${rows.length}');
    check(rows.isNotEmpty, 'the receipt is saved in the book');

    // 5. Chat answers one question about the book
    await tapKey(t, 'tab_chat', settleMs: 1000);
    await waitFor(t, () => has('chat_input') && !m.chatPreparing && !has('chat_getting_ready'), 'the chat itself', seconds: 600);
    check(!has('ai_explainer'), 'with the model, Chat shows the chat (not the explainer)');
    List<String> replies() => [
          for (final e in find.byType(ChatBubble).evaluate())
            if (!(e.widget as ChatBubble).mine) (e.widget as ChatBubble).text
        ];
    final before = replies();
    const q = 'How much did I spend this month?';
    t.widget<TextField>(find.byKey(const ValueKey('chat_input'))).controller!.text = q;
    await idle(t, 200);
    final swq = Stopwatch()..start();
    await tapKey(t, 'chat_send', settleMs: 200);
    await waitFor(t, () => has('chat_thinking'), 'turn start', seconds: 30, must: false);
    await waitFor(t, () => !has('chat_thinking'), 'reply', seconds: 900);
    await idle(t, 800);
    final left = [...before];
    final fresh = [for (final r in replies()) if (!left.remove(r)) r];
    log('ASK "$q" ms=${swq.elapsedMilliseconds} replies=${jsonEncode(fresh)}');
    log('N_CTX chat=${m.chatContextSize} load=${m.loadSettings['n_ctx']} diag_ctx=${m.packs.diag.nCtx} phys=${m.packs.diag.physicalMemory}');
    check(fresh.any((r) => r.trim().isNotEmpty), 'Chat answers (a non-empty reply)');
    check(m.chatContextSize == 8192, 'n_ctx 8192 (CHOBO_CTX_8192, the Mac reports >= 7e9 bytes)');
    noBanner('chat');
    await shot(t, '07-chat-answer');

    // 6. Settings: Delete AI model, confirmed
    await settingsShow(t, 'model_delete');
    await tapKey(t, 'model_delete', settleMs: 1000);
    check(has('model_delete_confirm'), 'the delete asks for confirmation');
    await shot(t, '08-delete-confirm');
    await tapKey(t, 'model_delete_confirm', settleMs: 1500);
    await waitFor(t, () => m.packs.aiState == AiModelState.notDownloaded, 'deleted', seconds: 120);
    log('deleted: ${state(m)} loaded=${m.modelLoaded}');
    check(!m.modelLoaded, 'deleted: the model is unloaded');

    // 7. Chat shows the explainer again
    await chatExplainer(t, '09-chat-explainer-again');

    log(failures.isEmpty ? 'RCP journey PASS' : 'RCP journey FAIL ${failures.join(' | ')}');
    expect(failures, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 60)));
}
