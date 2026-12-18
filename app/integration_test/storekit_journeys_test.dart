// StoreKit journeys (store variant, simulator): the real StoreKit 2 code (ios/Runner/StoreChannel.swift) against an
// SKTestSession built from ios/Runner/Chobomaru.storekit. The session lives in the XCTest that hosts this app
// (ios/RunnerTests/RunnerTests.swift, StoreJourneysTests), which answers the test-only channel chobo/storetest:
//   hello | start {path, reset} | clear | askToBuy {on} | approve | refund | expire | offline {on} | done {failures}
// This file is the app's Dart entrypoint under `xcodebuild test` (tools/storekit-sim.sh); nothing here ships.
// Runs (CHOBO_SK_RUN):
//   a  fresh install: (1) first launch is locked, Subscribe -> the tabs open
//   b  after the app was uninstalled (the session keeps its transactions): (2) restore after reinstall, (4) a refund
//      closes the views, (3) Ask to Buy pending -> approved, (5) expiry while Review is open keeps the receipt in
//      To review, (6) StoreKit unreadable with a stored expiry stays open, (7) export and import while locked
//   shot-en, shot-ja  the subscribe screen with its loaded price for App Review (no debug banner), no journey
// Defines: CHOBO_STORE=true, CHOBO_PAYWALL=true, CHOBO_SK_RUN, CHOBO_STOREKIT_FILE (host path of the .storekit file),
// CHOBO_STORE_IMAGES (integration_test/assets/store, host path).
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart' show kPaywall;
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'lazy_list.dart';
import 'onboarding_skip.dart';
import 'v7_common.dart';
import 'sim_common.dart';

const skRun = String.fromEnvironment('CHOBO_SK_RUN', defaultValue: 'a');
const storekitFile = String.fromEnvironment('CHOBO_STOREKIT_FILE');
const storeImages = String.fromEnvironment('CHOBO_STORE_IMAGES');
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
  throw StateError('no chobo/storetest channel: run under xcodebuild test (tools/storekit-sim.sh)');
}

SubscriptionController sub() =>
    // skipOffstage false: HomePage is offstage while a route (the review screen) is pushed over it
    find.byType(HomePage, skipOffstage: false).evaluate().first.getInheritedWidgetOfExactType<SubscriptionScope>()!.notifier!;

bool locked() => has('subscribe_screen');

String statusOf() => '${sub().status}';

/// The lock follows Transaction.updates; when no update arrives in [seconds], the app is "resumed" (the
/// controller re-checks on resume, as after switching back to the app). Returns how it happened.
Future<String> until(WidgetTester t, bool Function() ok, String what, {int seconds = 60}) async {
  if (await waitFor(t, ok, '$what (Transaction.updates)', seconds: seconds, must: false)) return 'updates';
  sub().didChangeAppLifecycleState(AppLifecycleState.resumed);
  if (await waitFor(t, ok, '$what (after resume)', seconds: 60, must: false)) return 'resume';
  return 'never';
}

Future<String> copyStore(String n, String as) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/sk')..createSync(recursive: true);
  return File('$storeImages/$n.jpg').copySync('${tmp.path}/$as').path;
}

Future<AppModel> launch(WidgetTester t, ScriptedSource src, {String lang = 'en'}) async {
  final m = AppModel();
  await m.readSettings();
  await m.setPref('locale', lang);
  runApp(ChoboApp(model: m, imageSource: src));
  await t.pump();
  await skipOnboarding(t);
  await waitFor(t, () => BookStore.current != null && !m.bookOpening && m.root != null, 'book open', seconds: 300);
  await idle(t, 1000);
  return m;
}

Future<void> settle(WidgetTester t) async {
  await sub().check();
  await waitFor(t, () => sub().status.state != EntitlementState.checking, 'a subscription answer', seconds: 60, must: false);
  await idle(t, 1200);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_SK';

  testWidgets('StoreKit journeys run $skRun', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    try {
      check(kStoreBuild, 'built with --dart-define=CHOBO_STORE=true');
      check(kPaywall, 'built with --dart-define=CHOBO_PAYWALL=true (the subscription is on)');
      await hello();
      final src = ScriptedSource();
      if (skRun.startsWith('shot-')) {
        // App Review screenshot (not the public set): the subscribe screen with the loaded price, no debug banner;
        // the host takes `simctl io screenshot` on "CHOBO_SK SHOT subscribe-<lang>" (tools/storekit-sim.sh)
        final lang = skRun.substring(5);
        WidgetsApp.debugAllowBannerOverride = false;
        await sk('start', {'path': storekitFile, 'reset': true});
        await launch(t, src, lang: lang);
        await settle(t);
        await waitFor(t, () => has('subscribe_price'), 'the price', seconds: 60, must: false);
        log('SHOT price=${has('subscribe_price') ? t.widget<Text>(find.byKey(const ValueKey('subscribe_price'))).data : null}');
        check(locked() && has('subscribe_price') && has('subscribe_buy'), 'shot $lang: the subscribe screen with its price');
        check(find.byType(CheckedModeBanner).evaluate().isEmpty, 'shot $lang: no debug banner');
        await idle(t, 1500);
        log('SHOT subscribe-$lang');
        await idle(t, 8000);
      } else if (skRun == 'a') {
        await sk('start', {'path': storekitFile, 'reset': true});
        final m = await launch(t, src);
        // (1) first launch -> locked -> Subscribe -> the tabs open
        await settle(t);
        log('J1 status=${statusOf()} stored=${m.prefs[kSubscriptionPrefKey]}');
        check(locked() && !sub().entitled, 'J1 first launch: the subscribe screen, not entitled (${statusOf()})');
        await waitFor(t, () => has('subscribe_price'), 'the price', seconds: 60, must: false);
        log('J1 price=${has('subscribe_price') ? t.widget<Text>(find.byKey(const ValueKey('subscribe_price'))).data : null}');
        check(has('subscribe_buy'), 'J1: the Subscribe button');
        await tapKey(t, 'subscribe_buy', settleMs: 1500);
        // the app's own purchase (Product.purchase); when the StoreKit sheet stays up (it cannot be tapped from
        // here), the purchase is made test-side (SKTestSession.buyProduct) and the app must see it by itself
        var via = 'purchase UI (app Product.purchase)';
        if (!await waitFor(t, () => sub().entitled && !locked(), 'J1 entitled after the purchase', seconds: 20, must: false)) {
          via = 'test-side SKTestSession.buyProduct';
          await sk('buy');
          await until(t, () => sub().entitled && !locked(), 'J1 entitled after the test-side purchase');
        }
        log('J1 via=$via');
        check(sub().entitled && !locked(), 'J1 after Subscribe: entitled and the views open (via $via; ${statusOf()})');
        for (final (tab, key) in [('tab_book', 'book-total'), ('tab_summary', 'summary-pages'), ('tab_scan', 'pick')]) {
          await tapKey(t, tab, settleMs: 1500);
          check(has(key) && !locked(), 'J1: $tab opens ($key)');
        }
        check(m.prefs[kSubscriptionPrefKey] != null, 'J1: the verified expiry is remembered (${m.prefs[kSubscriptionPrefKey]})');
      } else {
        final kept = await sk('start', {'path': storekitFile, 'reset': false});
        // Xcode 27.2: uninstalling the app also removes its StoreKit test transactions (run b starts with 0), so the
        // earlier purchase is then made test-side (SKTestSession.buyProduct) before the app opens: "bought before"
        var source = 'run a purchase, kept across the reinstall';
        if (kept == 0) {
          source = 'test-side SKTestSession.buyProduct (the uninstall removed run a\'s transaction)';
          await sk('buy');
        }
        log('J2 source=$source');
        final m = await launch(t, src);

        // (2) restore after reinstall
        log('J2 stored after reinstall=${m.prefs[kSubscriptionPrefKey]}');
        await settle(t);
        var how = 'at launch (Transaction.currentEntitlements)';
        if (!sub().entitled) {
          how = 'after Restore';
          if (has('subscribe_restore')) await tapKey(t, 'subscribe_restore', settleMs: 2000);
          await waitFor(t, () => sub().entitled, 'J2 entitled after Restore', seconds: 90, must: false);
        }
        log('J2 how=$how status=${statusOf()}');
        check(sub().entitled && !locked(), 'J2 reinstall: entitled $how (${statusOf()})');
        await tapKey(t, 'tab_settings', settleMs: 1200);
        await reveal(t, 'settings_restore');
        await tapKey(t, 'settings_restore', settleMs: 3000);
        await waitFor(t, () => sub().entitled, 'J2 after Settings > Restore', seconds: 60, must: false);
        check(sub().entitled, 'J2: Settings > Restore purchases keeps it entitled (${statusOf()})');

        // (4) a refund closes the views
        await tapKey(t, 'tab_book', settleMs: 1500);
        check(has('book-total') && !locked(), 'J4 before: the Book is open');
        await sk('refund');
        how = await until(t, () => locked(), 'J4 locked after the refund');
        log('J4 how=$how status=${statusOf()} stored=${m.prefs[kSubscriptionPrefKey]}');
        check(locked() && sub().status.state == EntitlementState.revoked, 'J4 refund: the views close (revoked, via $how; ${statusOf()})');
        check(m.prefs[kSubscriptionPrefKey] == null, 'J4: the remembered expiry is forgotten');

        // (3) Ask to Buy: pending, then approved
        await sk('clear');
        await sk('askToBuy', {'on': true});
        await settle(t);
        check(locked(), 'J3 before: locked (${statusOf()})');
        await waitFor(t, () => has('subscribe_buy'), 'the Subscribe button', seconds: 60, must: false);
        await tapKey(t, 'subscribe_buy', settleMs: 2000);
        await waitFor(t, () => has('subscribe_message'), 'J3 the pending message', seconds: 60, must: false);
        final msg = has('subscribe_message') ? t.widget<Text>(find.byKey(const ValueKey('subscribe_message'))).data : null;
        log('J3 message=$msg status=${statusOf()}');
        check(msg != null && locked() && !sub().entitled, 'J3 Ask to Buy: a pending message, still locked ($msg)');
        await sk('approve');
        how = await until(t, () => sub().entitled && !locked(), 'J3 entitled after the approval');
        check(sub().entitled && !locked(), 'J3: after the approval the views open (via $how; ${statusOf()})');
        await sk('askToBuy', {'on': false});

        // (5) expiry while Review is open: the receipt stays in To review
        await waitModel(t, m, 'sk');
        final read = await pickAndRead(t, m, src, [await copyStore('s3_cafe_plain', 'IMG_3001.jpg')]);
        final it = read.first;
        await openReview(t, it);
        check(has('save'), 'J5 before: the review screen is open');
        await sk('expire');
        how = await until(t, () => locked(), 'J5 locked after the expiry');
        await idle(t, 1500);
        log('J5 how=$how status=${statusOf()} reviewed=${it.reviewed} finalState=${it.finalState} review_open=${has('save')}');
        check(locked() && !has('save'), 'J5 expiry: the review closes to the subscribe screen (via $how; ${statusOf()})');
        check(it.reviewed == null && m.items.contains(it), 'J5: the receipt is still in To review (not saved, not discarded)');
        final rows = await liveRows();
        check(!rows.any((r) => '${r['store']}'.contains('ことり')), 'J5: nothing from the receipt went into the book');

        // (6) StoreKit unreadable with a stored expiry: stays open; with an expired one: could not check
        await sk('clear');
        await sk('offline', {'on': true});
        final now = DateTime.now().toUtc();
        await m.setPref(kSubscriptionPrefKey, StoredEntitlement(expires: now.add(const Duration(days: 3)), seen: now).toJson());
        await settle(t);
        log('J6 status=${statusOf()}');
        check(sub().entitled && sub().status.fromStored && !locked(), 'J6 offline + stored expiry in 3 days: open (${statusOf()})');
        await m.setPref(kSubscriptionPrefKey, StoredEntitlement(expires: now.subtract(const Duration(hours: 1)), seen: now).toJson());
        await settle(t);
        check(!sub().entitled && sub().status.state == EntitlementState.couldNotCheck, 'J6 offline + stored expiry passed: could not check, locked (${statusOf()})');
        await sk('offline', {'on': false});

        // (7) export and import while locked
        await settle(t);
        check(locked() && !sub().entitled, 'J7 before: locked (${statusOf()})');
        final files = ScriptedFiles();
        exchangeFiles = files;
        // locked: no tab bar (LockedShell); Settings opens from the subscribe screen's Settings link
        await tapKey(t, 'subscribe_settings', settleMs: 1200);
        await reveal(t, 'exchange_export');
        await tapKey(t, 'exchange_export', settleMs: 1200);
        await tapKey(t, 'export_continue', settleMs: 3000);
        await waitFor(t, () => files.saved.isNotEmpty, 'J7 the export file', seconds: 120, must: false);
        check(files.saved.isNotEmpty && files.saved.first.$2.isNotEmpty, 'J7: export works while locked (${files.saved.map((f) => '${f.$1} ${f.$2.length} B').join(', ')})');
        if (files.saved.isNotEmpty) {
          final (name, bytes) = files.saved.first;
          files.next = PickedFile(name, bytes);
          await reveal(t, 'exchange_import');
          await tapKey(t, 'exchange_import', settleMs: 2500);
          await waitFor(t, () => has('import_confirm'), 'J7 the import preview', seconds: 120, must: false);
          check(has('import_confirm'), 'J7: the import preview opens while locked');
          if (has('import_confirm')) {
            // the file is this book's own export: the preview offers no import of the same file (confirm disabled,
            // export_import.dart canImport); what J7 checks is that the preview opens while locked, then Cancel
            final enabled = t.widget<FilledButton>(find.byKey(const ValueKey('import_confirm'))).onPressed != null;
            log('J7 import_confirm enabled=$enabled (same file: disabled by design)');
            await tapKey(t, enabled ? 'import_confirm' : 'import_cancel', settleMs: 2500);
            await waitFor(t, () => !has('import_confirm'), 'J7 the preview closes', seconds: 120, must: false);
            check(!has('import_confirm'), 'J7: the import preview closes while locked (${enabled ? 'imported' : 'cancelled: same file'})');
          }
        }
        check(!has('tab_book') && !has('book-total'), 'J7 after: the views stay closed (no tab bar while locked)');
        check(!sub().entitled, 'J7 after: still locked (${statusOf()})');
      }
    } catch (e, s) {
      check(false, 'exception: $e');
      log('STACK $s');
    } finally {
      endRun('storekit-$skRun');
      try {
        await sk('done', {'failures': [...failures]});
      } catch (_) {}
    }
  });
}
