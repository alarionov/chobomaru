// RC2 (1.0.0, store-packs, subscription ON) release journey on the iOS 27.2 simulator, under `xcodebuild test` with
// the StoreJourneys scheme (tools/ios/rc-packs-paywall-sim.sh): the XCTest StoreJourneysTests
// (ios/RunnerTests/RunnerTests.swift) holds an SKTestSession made from ios/Runner/Chobomaru.storekit, which the scheme
// attaches at test time only, and answers the test-only channel chobo/storetest. The app's own StoreKit code runs.
// Build: CHOBO_STORE=true, CHOBO_PAYWALL=true, CHOBO_MODEL_DELIVERY=packs, CHOBO_CTX_8192=true, no pack probe; the
// packs come from the stand-in HTTPS server via MBAURLOverride (as rc_packs_sim_test.dart). Synthetic receipt only.
// CHOBO_RCP_MODE:
//   journey   fresh install: locked, the price from StoreKit, no Download anywhere while locked (subscribe screen,
//             Settings from its link; no tab bar, so no Chat) -> Subscribe (Product.purchase) -> unlocked -> Chat
//             explainer -> Download -> progress (percent) -> ready notice -> one receipt read and saved -> Chat
//             answers (n_ctx 8192) -> Settings: Delete AI model (confirm) -> the Chat explainer again
//   shot-en, shot-ja  the subscribe screen with its StoreKit price, for App Review (no journey)
// Flutter runs integration tests in debug mode only on the simulator: the debug ribbon is hidden and checked absent.
import 'dart:async';
import 'dart:convert';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/model_delivery.dart' show ModelDeliveryKind, kModelDeliveryKind;
import 'package:chobomaru/app/packs/pack_delivery.dart' show AiModelState;
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart' show kPaywall;
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/chat/chat_widgets.dart' show ChatBubble;
import 'package:chobomaru/screens/settings/settings_screen.dart' show SettingsScreen;
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'onboarding_skip.dart';
import 'sim_common.dart';
import 'v7_common.dart';

const mode = String.fromEnvironment('CHOBO_RCP_MODE', defaultValue: 'journey');
const storekitFile = String.fromEnvironment('CHOBO_STOREKIT_FILE');
const _st = MethodChannel('chobo/storetest');

Future<Object?> sk(String method, [Map<String, Object?>? args]) async {
  final r = await _st.invokeMethod<Object?>(method, args);
  log('SK $method ${args ?? ''} -> $r');
  return r;
}

/// Waits for the XCTest to register chobo/storetest (it starts after the app's first frame).
Future<void> hello() async {
  for (var i = 0; i < 360; i++) {
    try {
      if (await _st.invokeMethod<Object?>('hello') == true) return;
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  throw StateError('no chobo/storetest channel: run under xcodebuild test (tools/ios/rc-packs-paywall-sim.sh)');
}

SubscriptionController sub() =>
    find.byType(HomePage, skipOffstage: false).evaluate().first.getInheritedWidgetOfExactType<SubscriptionScope>()!.notifier!;
bool locked() => has('subscribe_screen');
String state(AppModel m) => '${m.packs.aiState.name} progress=${((m.packs.progress ?? 0) * 100).toStringAsFixed(1)}%';
void noBanner(String where) => check(find.byType(CheckedModeBanner).evaluate().isEmpty, '$where: no debug banner');
String? textOfKey(String key) {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty) return null;
  final w = t0!.widget(f.first);
  return w is Text ? w.data : textUnder(key);
}

WidgetTester? t0;

Future<bool> waitMaybe(WidgetTester t, bool Function() ok, int seconds) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok() && DateTime.now().isBefore(end)) {
    await idle(t, 200);
  }
  return ok();
}

Future<void> settle(WidgetTester t) async {
  await sub().check();
  await waitFor(t, () => sub().status.state != EntitlementState.checking, 'a subscription answer', seconds: 60, must: false);
  await idle(t, 1200);
}

/// Settings opened from the subscribe screen: scrolls the whole list; true when a Download button is anywhere.
Future<bool> lockedSettingsShowDownload(WidgetTester t) async {
  final scroll = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
  final pos = t.state<ScrollableState>(scroll).position;
  pos.jumpTo(0);
  await idle(t, 500);
  var seen = has('ai_model_download');
  var card = has('ai_model_card');
  final states = <String>{if (has('ai_model_state')) textUnder('ai_model_state')};
  while (pos.pixels < pos.maxScrollExtent && !seen) {
    pos.jumpTo((pos.pixels + 400).clamp(0, pos.maxScrollExtent));
    await idle(t, 250);
    seen = seen || has('ai_model_download');
    card = card || has('ai_model_card');
    if (has('ai_model_state')) states.add(textUnder('ai_model_state'));
  }
  log('LOCKED_SETTINGS download=$seen card=$card state=${jsonEncode(states.toList())} max=${pos.maxScrollExtent.toStringAsFixed(0)}');
  pos.jumpTo(0);
  await idle(t, 500);
  return seen;
}

/// The locked screen's benefit sentence is the AI one (subscribeBenefit) of [lang], never subscribeBenefitNoAi: this
/// phone can run the model (RC2 build 5 defect: a fresh install showed "AI reading is not available on this iPhone").
void checkBenefit(String lang, String where) {
  final l = lookupAppLocalizations(Locale(lang));
  final shown = textUnder('subscribe_benefit');
  log('BENEFIT $where lang=$lang "$shown"');
  check(shown == l.subscribeBenefit, '$where: the benefit sentence is subscribeBenefit ($lang)');
  check(!shown.contains(l.subscribeBenefitNoAi) && !find.text(l.subscribeBenefitNoAi).evaluate().isNotEmpty,
      '$where: never subscribeBenefitNoAi');
}

Future<void> chatExplainer(WidgetTester t, String name) async {
  await tapKey(t, 'tab_chat', settleMs: 1000);
  await waitFor(t, () => has('ai_explainer'), 'the Chat explainer ($name)', seconds: 60);
  final title = textUnder('chat_title'), mark = textUnder('ai_explainer_experimental');
  log('CHAT_EXPLAINER $name title="$title" mark="$mark" download=${has('ai_model_download')}');
  check(has('ai_model_download'), '$name: the explainer offers Download');
  check(title.contains('Experimental') && mark.isNotEmpty, '$name: the Experimental mark');
  noBanner(name);
  await shot(t, name);
}

Future<AppModel> launch(WidgetTester t, ScriptedSource src, String lang) async {
  final m = AppModel();
  await m.readSettings();
  await m.setPref('locale', lang);
  await m.setPref('last_tab', 0);
  runApp(ChoboApp(model: m, imageSource: src)); // the build's own store: StoreKit (CHOBO_PAYWALL=true)
  await t.pump();
  await skipOnboarding(t);
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
      seconds: 300);
  await idle(t, 1000);
  return m;
}

Future<void> journey(WidgetTester t, ScriptedSource src) async {
  await sk('start', {'path': storekitFile, 'reset': true});
  final m = await launch(t, src, 'en');
  log('after launch: ${state(m)}');
  check(m.packs.aiState == AiModelState.notDownloaded, 'fresh install: the model is not on the phone');

  // 1. locked: the subscribe screen with the price from StoreKit; no Download anywhere, no Chat
  await settle(t);
  check(locked() && !sub().entitled, 'first launch: the subscribe screen, not entitled (${sub().status})');
  await waitFor(t, () => has('subscribe_price'), 'the price', seconds: 60, must: false);
  final price = textOfKey('subscribe_price');
  log('PRICE "$price" benefit="${textUnder('subscribe_benefit')}"');
  check(price != null && price.isNotEmpty, 'locked: the price from StoreKit is shown');
  checkBenefit('en', 'locked');
  check(has('subscribe_buy'), 'locked: the Subscribe button');
  check(!has('ai_model_download'), 'locked: no Download on the subscribe screen');
  check(!has('tab_chat') && !has('ai_explainer'), 'locked: no tab bar, so no Chat (the subscribe screen stands in for it)');
  noBanner('locked');
  await shot(t, '01-locked-subscribe');
  await tapKey(t, 'subscribe_settings', settleMs: 1500);
  check(!await lockedSettingsShowDownload(t), 'locked: no Download in Settings');
  await shot(t, '02-locked-settings');
  await tapKey(t, 'settings_back', settleMs: 1200);
  check(locked(), 'back on the subscribe screen');

  // 2. Subscribe: the app's own Product.purchase; unlocked
  await tapKey(t, 'subscribe_buy', settleMs: 1500);
  final bought = await waitFor(t, () => sub().entitled && !locked(), 'entitled after the purchase', seconds: 60, must: false);
  log('PURCHASE via=${bought ? 'purchase UI (app Product.purchase)' : 'none'} status=${sub().status}');
  check(bought, 'Subscribe: entitled and unlocked through the app\'s own purchase');
  if (!bought) return;
  await idle(t, 1000);
  await shot(t, '03-unlocked');

  // 3. Chat: the explainer with Download and the Experimental mark
  await chatExplainer(t, '04-chat-explainer');

  // 4. Download from the Chat tab: progress in percent, then ready
  final sw = Stopwatch()..start();
  await tapKey(t, 'ai_model_download', settleMs: 300);
  await waitFor(t, () => (m.packs.progress ?? 0) > 0.05 && has('ai_model_percent'), 'progress shown', seconds: 600);
  await idle(t, 300);
  final pct = textUnder('ai_model_percent'), size = textUnder('ai_model_size');
  log('PROGRESS ${state(m)} percent="$pct" size="$size" at ${sw.elapsedMilliseconds} ms');
  check(RegExp(r'^\d{1,3}%$').hasMatch(pct), 'progress shows a percentage');
  await shot(t, '05-progress');
  await waitFor(t, () => m.packs.aiState == AiModelState.ready, 'ready', seconds: 1200);
  log('ready at ${sw.elapsedMilliseconds} ms (${state(m)})');
  await tapKey(t, 'tab_scan', settleMs: 800);
  final notice = await waitMaybe(t, () => has('ai_model_ready_notice'), 20);
  check(notice, 'the ready notice shows');
  await shot(t, '06-ready-notice');
  if (notice) await tapKey(t, 'ai_model_ready_ok', settleMs: 600);
  await waitModel(t, m, 'after download');
  check(m.modelLoaded, 'the model loaded from the packs');

  // 5. one synthetic receipt, read and saved
  final it = (await pickAndRead(t, m, src, [await copyV7('j12a', 'rc-j12a.jpg')])).single;
  await openReview(t, it);
  noBanner('review');
  await shot(t, '07-review');
  await saveAndClose(t, '08-saved');
  final rows = await liveRows();
  log('book rows ${rows.length}');
  check(rows.isNotEmpty, 'the receipt is saved in the book');

  // 6. Chat answers one question about the book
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
  await shot(t, '09-chat-answer');

  // 7. Settings: Delete AI model, confirmed
  await settingsShow(t, 'model_delete');
  await tapKey(t, 'model_delete', settleMs: 1000);
  check(has('model_delete_confirm'), 'the delete asks for confirmation');
  await shot(t, '10-delete-confirm');
  await tapKey(t, 'model_delete_confirm', settleMs: 1500);
  await waitFor(t, () => m.packs.aiState == AiModelState.notDownloaded, 'deleted', seconds: 120);
  log('deleted: ${state(m)} loaded=${m.modelLoaded}');
  check(!m.modelLoaded, 'deleted: the model is unloaded');

  // 8. Chat shows the explainer again
  await chatExplainer(t, '11-chat-explainer-again');
  check(sub().entitled && !locked(), 'still entitled at the end (${sub().status})');
}

/// App Review screenshot: the subscribe screen with the StoreKit price, in [lang].
Future<void> reviewShot(WidgetTester t, ScriptedSource src, String lang) async {
  await sk('start', {'path': storekitFile, 'reset': true});
  await launch(t, src, lang);
  await settle(t);
  await waitFor(t, () => has('subscribe_price'), 'the price', seconds: 60, must: false);
  log('SHOT price="${textOfKey('subscribe_price')}" benefit="${textUnder('subscribe_benefit')}"');
  check(locked() && has('subscribe_price') && has('subscribe_buy'), 'shot $lang: the subscribe screen with its price');
  checkBenefit(lang, 'shot $lang');
  noBanner('shot $lang');
  await idle(t, 1500);
  await shot(t, 'subscribe-$lang');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsApp.debugAllowBannerOverride = false; // debug-only ribbon; a release build never draws it
  tag = 'CHOBO_RCP';

  testWidgets('RC2 packs + paywall ($mode)', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    t0 = t;
    try {
      check(kStoreBuild && kPaywall && kModelDeliveryKind == ModelDeliveryKind.packs,
          'built with CHOBO_STORE, CHOBO_PAYWALL and CHOBO_MODEL_DELIVERY=packs');
      await hello();
      final src = ScriptedSource();
      if (mode.startsWith('shot-')) {
        await reviewShot(t, src, mode.substring(5));
      } else {
        await journey(t, src);
      }
    } catch (e, s) {
      check(false, 'exception: $e');
      log('STACK $s');
    }
    log(failures.isEmpty ? 'RCP2 $mode PASS' : 'RCP2 $mode FAIL ${failures.join(' | ')}');
    expect(failures, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 60)));

  // the XCTest host ends the app on "done": sent 5 s after the last test, not awaited, so the framework's own
  // summary ("All tests passed!" / "Some tests failed") is logged before the app goes
  tearDownAll(() {
    unawaited(Future<void>.delayed(const Duration(seconds: 5), () async {
      try {
        await sk('done', {'failures': [...failures]});
      } catch (_) {}
    }));
  });
}
