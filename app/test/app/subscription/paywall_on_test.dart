// The store build with the paywall ON (build 5: CHOBO_STORE + CHOBO_PAYWALL + CHOBO_MODEL_DELIVERY=packs). The tests
// inject a SubscriptionStore (FakeSubscriptionStore) instead of the define, the same seam the store build uses.
//  1. locked = the subscribe screen plus Settings: Chat (and its explainer with Download) is not built at all;
//     Settings keeps categories, budgets, rules, export and import;
//  2. while locked NO card anywhere offers Download, Try again or Delete and download again (Settings, Scan, the Chat
//     explainer all build the same AiModelCard, which reads the subscription itself);
//  4. Terms, Apple's EULA and Privacy links, Restore;
//  5. first launch offline with nothing remembered, and a remembered expiry (valid, then passed): what is shown;
//  6. the probe build's Copy diagnostics carries the subscription line; no other build does.
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/packs/pack_registry.dart';
import 'package:chobomaru/app/packs/pack_verify.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart';
import 'package:chobomaru/screens/chat/chat_gate.dart';
import 'package:chobomaru/screens/packs/ai_model_card.dart';
import 'package:chobomaru/screens/packs/ai_model_explainer.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/screens/subscribe/subscribe_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../screens/packs/packs_screens_test.dart' show PackApp;
import '../../support/fake_pack_platform.dart';
import '../../support/fake_subscription_store.dart';
import '../../support/shell_fakes.dart';
import '../../support/wait.dart';

const en = Locale('en'), ja = Locale('ja');

void main() {
  late Directory tmp;
  late FakePackPlatform fake;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chobo_paywall_on_');
    fake = FakePackPlatform();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<PackApp> packApp() async {
    final a = PackApp(fake, '${tmp.path}/v.json');
    await a.packs.check();
    return a;
  }

  Future<SubscriptionController> locked([StoreReading? reading = const StoreReading(state: 'none')]) async {
    final c = testController(FakeSubscriptionStore(reading: reading));
    await c.start();
    expect(c.entitled, isFalse);
    return c;
  }

  Future<void> done(WidgetTester t, SubscriptionController c) async {
    await t.pumpWidget(const SizedBox());
    c.dispose();
  }

  const downloadKeys = ['ai_model_download', 'ai_model_retry', 'ai_model_delete_retry'];
  void expectNoDownload(String why) {
    for (final k in downloadKeys) {
      expect(find.byKey(ValueKey(k), skipOffstage: false), findsNothing, reason: '$why: $k');
    }
  }

  group('1. locked: the subscribe screen plus Settings; Chat is not reachable', () {
    testWidgets('Chat on, model absent: no ChatGate, no explainer, no Download; Settings keeps categories, budgets, rules, export, import',
        (t) async {
      tall(t);
      final a = await packApp();
      final c = await locked();
      await t.pumpWidget(SubscriptionScope(
          controller: c,
          child: AppScope(
              services: a,
              child: ChoboMaterialApp(locale: en, home: HomePage(model: a, imageSource: FakeImageSource(), showChat: true, store: true)))));
      await t.pumpAndSettle();
      expect(find.byType(SubscribeScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('tab_chat')), findsNothing);
      for (final type in [ChatGate, AiModelExplainer, AiModelCard]) {
        expect(find.byType(type, skipOffstage: false), findsNothing, reason: '$type is not built while locked');
      }
      expectNoDownload('subscribe screen');
      await t.tap(find.byKey(const ValueKey('subscribe_settings')));
      await t.pumpAndSettle();
      for (final k in ['categories', 'budgets', 'rules', 'exchange_export', 'exchange_import', 'settings_restore']) {
        await t.scrollUntilVisible(find.byKey(ValueKey(k)), 200, scrollable: find.byType(Scrollable).first);
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      expect(find.byType(ChatGate, skipOffstage: false), findsNothing);
      expect(fake.calls.where((c) => c.startsWith('ensure:')), isEmpty);
      await done(t, c);
    });
  });

  group('2. locked: no Download prompt anywhere (the card reads the subscription)', () {
    Future<void> card(WidgetTester t, SubscriptionController c, Widget w, {Locale locale = en}) async {
      await t.pumpWidget(SubscriptionScope(controller: c, child: ChoboMaterialApp(locale: locale, home: Scaffold(body: ListView(children: [w])))));
      await t.pump();
    }

    testWidgets('not downloaded: "after subscribing", no Download, even when the caller does not pass locked (Scan, the explainer)', (t) async {
      final a = await packApp();
      final c = await locked();
      await card(t, c, AiModelCard(delivery: a.packs));
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data, 'You can download the AI model after subscribing.');
      expectNoDownload('card');
      await done(t, c);
    });

    testWidgets('a failed earlier download: no Try again, no Delete and download again while locked (en, ja)', (t) async {
      for (final kind in [PackFailureKind.network, PackFailureKind.verify]) {
        fake.local.updateAll((_, _) => const PackStatus(PackLocal.failed, error: 'The network connection was lost.'));
        final a = await packApp();
        expect(a.packs.aiState, AiModelState.failed);
        a.packs.failureKind = kind;
        final c = await locked(const StoreReading(state: 'expired'));
        for (final (loc, text) in [(en, 'You can download the AI model after subscribing.'), (ja, 'AIモデルは購読後にダウンロードできます。')]) {
          await card(t, c, AiModelCard(delivery: a.packs), locale: loc);
          expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data, text);
          expectNoDownload('$kind $loc');
        }
        await done(t, c);
      }
    });

    testWidgets('the Chat explainer under a locked scope: no Download (defence behind the shell)', (t) async {
      final a = await packApp();
      final c = await locked();
      await t.pumpWidget(SubscriptionScope(
          controller: c,
          child: AppScope(
              services: a,
              child: ChoboMaterialApp(locale: en, home: ChatGate(deliveryKind: ModelDeliveryKind.packs, chat: (_) => const SizedBox())))));
      await t.pump();
      expect(find.byType(AiModelExplainer), findsOneWidget);
      expectNoDownload('explainer');
      await done(t, c);
    });

    testWidgets('entitled: the same card offers Download (the lock is the only difference)', (t) async {
      final a = await packApp();
      final c = testController(FakeSubscriptionStore());
      await c.start();
      await card(t, c, AiModelCard(delivery: a.packs));
      expect(find.byKey(const ValueKey('ai_model_download')), findsOneWidget);
      await done(t, c);
    });

    testWidgets('Settings as a tab while not entitled (the lapse window): no Download either', (t) async {
      tall(t);
      final a = await packApp();
      final c = await locked();
      await t.pumpWidget(SubscriptionScope(
          controller: c,
          child: AppScope(
              services: a,
              child: ChoboMaterialApp(locale: en, home: SettingsScreen(s: a, store: true, deliveryKind: ModelDeliveryKind.packs, probe: false)))));
      await t.pump();
      expect(find.byKey(const ValueKey('ai_model_card')), findsOneWidget);
      expectNoDownload('settings tab');
      await done(t, c);
    });
  });

  group('3. the resume rule (SubscriptionController.mayResumeDownload)', () {
    final valid = StoredEntitlement(expires: DateTime.utc(2027, 5, 10), seen: DateTime.utc(2027, 4, 9));
    final passed = StoredEntitlement(expires: DateTime.utc(2027, 4, 1), seen: DateTime.utc(2027, 3, 30));
    for (final (name, reading, stored, may) in <(String, StoreReading?, StoredEntitlement?, bool)>[
      ('subscribed', subscribedReading, null, true),
      ('grace period', const StoreReading(state: 'inGracePeriod'), null, true),
      ('could not check, valid remembered expiry (offline subscriber)', null, valid, true),
      ('could not check, nothing remembered', null, null, false),
      ('could not check, remembered expiry passed', null, passed, false),
      ('never subscribed', const StoreReading(state: 'none'), null, false),
      ('expired', const StoreReading(state: 'expired'), valid, false),
      ('revoked', const StoreReading(state: 'revoked'), valid, false),
      ('billing retry', const StoreReading(state: 'inBillingRetryPeriod'), null, false),
      ('unverified only', const StoreReading(state: 'subscribed', verified: false, unverified: true), null, false),
    ]) {
      test('$name: ${may ? 'resumes' : 'held'}', () async {
        final c = testController(FakeSubscriptionStore(reading: reading), prefs: {if (stored != null) kSubscriptionPrefKey: stored.toJson()});
        await c.start();
        expect(c.mayResumeDownload, may);
        c.dispose();
      });
    }

    test('checking at launch: held with nothing remembered, allowed with a valid remembered expiry', () {
      final none = testController(FakeSubscriptionStore());
      expect((none.status.state, none.mayResumeDownload), (EntitlementState.checking, false));
      expect(testController(const NoPaywallStore()).mayResumeDownload, isTrue, reason: 'no paywall: unchanged');
    });

    test('PackDelivery: held resume asks nothing of the system; resumeIfHeld runs it', () async {
      var allowed = false;
      final d = PackDelivery(
        platform: fake,
        memoryOk: () => true,
        cache: PackVerifyCache(File('${tmp.path}/v.json')),
        registry: PackRegistry(File('${tmp.path}/r.json'))
          ..add(kModelPackId, kModelBytes)
          ..add(kAdapterPackId, kAdapterBytes),
        mayResume: () => allowed,
      );
      await d.check();
      expect(fake.calls.where((c) => c.startsWith('ensure:')), isEmpty);
      expect((d.aiState, d.resumeHeld), (AiModelState.notDownloaded, true));
      allowed = true;
      await d.resumeIfHeld();
      await until(() => fake.calls.any((c) => c.startsWith('ensure:')), what: 'the resumed ensure');
      expect(fake.calls.where((c) => c.startsWith('ensure:')), isNotEmpty);
      expect(d.resumeHeld, isFalse);
    });
  });

  group('4. the subscribe screen: Restore, Terms, Apple EULA, Privacy', () {
    testWidgets('the EULA link opens Apple\'s standard EULA (subscribe screen and Settings), en and ja', (t) async {
      tall(t);
      for (final (loc, label) in [(en, 'License Agreement (EULA)'), (ja, '使用許諾契約（EULA）')]) {
        final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'));
        final c = testController(s);
        await c.start();
        await t.pumpWidget(ChoboMaterialApp(locale: loc, home: SubscribeScreen(controller: c, aiReading: true, packs: true)));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('subscribe_restore')), findsOneWidget);
        expect(find.byKey(const ValueKey('subscribe_terms')), findsOneWidget);
        expect(find.byKey(const ValueKey('subscribe_privacy')), findsOneWidget);
        expect(find.text(label), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('subscribe_eula')));
        await t.pump();
        expect(s.opened, [kAppleEulaUrl]);
        final f = FakeApp();
        await t.pumpWidget(SubscriptionScope(
            controller: c, child: AppScope(services: f, child: ChoboMaterialApp(locale: loc, home: SettingsScreen(s: f, store: true)))));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(find.byKey(const ValueKey('settings_eula')), 200, scrollable: find.byType(Scrollable).first);
        await t.tap(find.byKey(const ValueKey('settings_eula')));
        await t.pump();
        expect(s.opened, [kAppleEulaUrl, kAppleEulaUrl]);
        await done(t, c);
      }
      expect(kAppleEulaUrl, 'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/');
    });
  });

  group('5. offline (StoreKit unreachable)', () {
    // what the native side answers offline with nothing on the device: no verified transaction, the App Store not reached
    const offline = StoreReading(state: 'none', verified: false, storeReachable: false);

    testWidgets('first launch, nothing remembered: locked, "Could not check the subscription." with Restore and Try again; '
        'the price: "Could not reach the App Store."', (t) async {
      tall(t);
      final s = FakeSubscriptionStore(reading: offline)..productFailure = const StoreFailure('network');
      final c = testController(s);
      await c.start();
      expect(c.status.state, EntitlementState.couldNotCheck);
      await t.pumpWidget(ChoboMaterialApp(locale: en, home: SubscribeScreen(controller: c, aiReading: true, packs: true)));
      await t.pumpAndSettle();
      expect(find.text('Could not check the subscription.'), findsOneWidget);
      expect(find.byKey(const ValueKey('subscribe_check_restore')), findsOneWidget);
      expect(find.byKey(const ValueKey('subscribe_check_again')), findsOneWidget);
      expect(find.text('Could not reach the App Store. Check your connection and try again.'), findsOneWidget);
      expect(find.byKey(const ValueKey('subscribe_buy')), findsNothing);
      await done(t, c);
    });

    test('a remembered verified expiry: entitled offline until it, then could_not_check (locked); no grace beyond it', () async {
      final clock = TestClock(DateTime.utc(2027, 4, 10, 9));
      final prefs = <String, Object?>{
        kSubscriptionPrefKey: StoredEntitlement(expires: DateTime.utc(2027, 4, 20), seen: DateTime.utc(2027, 4, 9)).toJson()
      };
      final c = testController(FakeSubscriptionStore(reading: offline), prefs: prefs, clock: clock);
      await c.start();
      expect(c.status, const EntitlementStatus(EntitlementState.entitled, fromStored: true));
      clock.now = DateTime.utc(2027, 4, 20, 0, 0, 1);
      await c.check();
      expect((c.status.state, c.entitled), (EntitlementState.couldNotCheck, false));
      c.dispose();
    });
  });

  group('6. probe diagnostics: the subscription line only in the probe build', () {
    Future<void> settings(WidgetTester t, PackApp a, SubscriptionController c, {required bool probe, bool store = true}) async {
      tall(t);
      await t.pumpWidget(SubscriptionScope(
          controller: c,
          child: AppScope(
              services: a,
              child: ChoboMaterialApp(
                  locale: en, home: SettingsScreen(key: UniqueKey(), s: a, store: store, deliveryKind: ModelDeliveryKind.packs, probe: probe)))));
      await t.pump();
    }

    testWidgets('probe: state, product id and last check time on screen and in Copy diagnostics', (t) async {
      final a = await packApp();
      final c = await locked();
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await settings(t, a, c, probe: true);
      const sub = 'subscription neverSubscribed | product ai.kmgn.chobomaru.monthly | last check 2027-04-10T09:00:00';
      expect(t.widget<SelectableText>(find.byKey(const ValueKey('pack_diagnostics_line'))).data, endsWith(sub));
      await t.tap(find.byKey(const ValueKey('pack_diagnostics_copy')));
      await t.pump();
      expect(copied, endsWith(sub));
      await done(t, c);
    });

    testWidgets('no probe: no line at all; a dev packs build with the Developer switch: the pack line without the subscription', (t) async {
      final a = await packApp();
      final c = await locked();
      await settings(t, a, c, probe: false);
      expect(find.byKey(const ValueKey('pack_diagnostics')), findsNothing);
      expect(find.textContaining('subscription neverSubscribed'), findsNothing);
      a.developer.value = true;
      await settings(t, a, c, probe: false, store: false);
      expect(find.byKey(const ValueKey('pack_diagnostics_line')), findsOneWidget);
      expect(t.widget<SelectableText>(find.byKey(const ValueKey('pack_diagnostics_line'))).data, isNot(contains('subscription')));
      await done(t, c);
    });
  });
}
