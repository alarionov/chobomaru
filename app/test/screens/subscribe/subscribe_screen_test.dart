// The subscribe screen (lib/screens/subscribe/subscribe_screen.dart), en and ja: the benefit true for this iPhone
// (normal / under the memory gate), price and period only from StoreKit's values, the renewal and cancel line, Terms
// and Privacy in the system browser, and every plain state (checking, could not check, cancelled, pending, failed,
// offline, not available, restore found nothing, expired, revoked, billing retry).
import 'dart:async';

import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart';
import 'package:chobomaru/screens/subscribe/subscribe_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_subscription_store.dart';

const en = Locale('en'), ja = Locale('ja');

Future<SubscriptionController> pumpScreen(WidgetTester t, FakeSubscriptionStore s,
    {Locale locale = en, bool aiReading = true, bool start = true, VoidCallback? onSettings}) async {
  t.view.physicalSize = const Size(800, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final c = testController(s);
  if (start) await c.start();
  await t.pumpWidget(ChoboMaterialApp(
      locale: locale, home: SubscribeScreen(controller: c, aiReading: aiReading, onSettings: onSettings ?? () {})));
  // "checking" shows a running progress bar: pumpAndSettle would never settle
  start ? await t.pumpAndSettle() : await t.pump();
  return c;
}

/// Unmounts the screen, then drops the controller (its app-lifecycle observer).
Future<void> done(WidgetTester t, SubscriptionController c) async {
  await t.pumpWidget(const SizedBox());
  c.dispose();
}

String textOf(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key))).data!;

void main() {
  group('content (en, ja)', () {
    testWidgets('en: benefit, StoreKit price and period, renewal and how to cancel, Subscribe, Restore, links', (t) async {
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'));
      final c = await pumpScreen(t, s);
      expect(textOf(t, 'subscribe_title'), 'Subscription');
      expect(textOf(t, 'subscribe_benefit'), 'Unlocks the whole app: read receipts with the AI on your iPhone, keep and view your book, and use Chat (Experimental).');
      expect(textOf(t, 'subscribe_price'), 'XTS 123.45 every month');
      expect(textOf(t, 'subscribe_renewal'),
          'Renews every month until you cancel. Cancel any time in Settings > [your name] > Subscriptions.');
      expect(find.text('Subscribe'), findsOneWidget);
      expect(find.text('Restore purchases'), findsOneWidget);
      expect(find.text('Terms of Use'), findsOneWidget);
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('Settings and export'), findsOneWidget);
      expect(find.byKey(const ValueKey('brand_mascot')), findsOneWidget);
      expect(find.byKey(const ValueKey('subscribe_status')), findsNothing, reason: 'never subscribed: no status line');
      await done(t, c);
    });

    testWidgets('ja: the same, in Japanese, the period from StoreKit', (t) async {
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'));
      final c = await pumpScreen(t, s, locale: ja);
      expect(textOf(t, 'subscribe_title'), 'サブスクリプション');
      expect(textOf(t, 'subscribe_benefit'), 'アプリのすべてが使えます。iPhoneの中のAIでレシートを読み取り、家計簿をつけて見られ、チャット（試験版）も使えます。');
      expect(textOf(t, 'subscribe_price'), '1か月ごとにXTS 123.45');
      expect(textOf(t, 'subscribe_renewal'), '解約しない限り、1か月ごとに自動で更新されます。解約は、iPhoneの「設定」>［ご自分の名前］>「サブスクリプション」からいつでもできます。');
      expect(find.text('登録する'), findsOneWidget);
      expect(find.text('購入を復元'), findsOneWidget);
      expect(find.text('利用規約'), findsOneWidget);
      expect(find.text('プライバシーポリシー'), findsOneWidget);
      expect(find.text('設定とエクスポート'), findsOneWidget);
      await done(t, c);
    });

    testWidgets('memory-gated iPhone: says plainly, before the purchase, that AI reading is not available (en, ja)', (t) async {
      for (final (locale, text) in [
        (en, 'AI reading is not available on this iPhone. The subscription lets you keep and view your book, adding entries by hand.'),
        (ja, 'このiPhoneではAIによる読み取りは使えません。サブスクリプションでは、手入力で家計簿をつけて見られます。'),
      ]) {
        final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'));
        final c = await pumpScreen(t, s, locale: locale, aiReading: false);
        expect(textOf(t, 'subscribe_benefit'), text);
        expect(find.byKey(const ValueKey('subscribe_buy')), findsOneWidget, reason: 'said before the Subscribe button is used');
        await done(t, c);
      }
    });

    testWidgets('price and period are StoreKit values passed through: 3 months, a year, a week, a day', (t) async {
      for (final (unit, value, enText, jaText) in [
        (PeriodUnit.month, 3, 'P9 every 3 months', '3か月ごとにP9'),
        (PeriodUnit.year, 1, 'P9 every year', '1年ごとにP9'),
        (PeriodUnit.week, 2, 'P9 every 2 weeks', '2週間ごとにP9'),
        (PeriodUnit.day, 1, 'P9 every day', '1日ごとにP9'),
      ]) {
        for (final (locale, text) in [(en, enText), (ja, jaText)]) {
          final s = FakeSubscriptionStore(
              reading: const StoreReading(state: 'none'),
              products: [StoreProduct(id: kSubscriptionProductId, displayName: 'x', displayPrice: 'P9', periodUnit: unit, periodValue: value)]);
          final c = await pumpScreen(t, s, locale: locale);
          expect(textOf(t, 'subscribe_price'), text);
          await done(t, c);
        }
      }
    });

    testWidgets('Terms and Privacy open OUR pages in the system browser (en, ja)', (t) async {
      for (final (locale, terms, privacy) in [
        (en, 'https://chobomaru.kmgn.ai/en/terms/', 'https://chobomaru.kmgn.ai/en/privacy/'),
        (ja, 'https://chobomaru.kmgn.ai/terms/', 'https://chobomaru.kmgn.ai/privacy/'),
      ]) {
        final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'));
        final c = await pumpScreen(t, s, locale: locale);
        await t.tap(find.byKey(const ValueKey('subscribe_terms')));
        await t.tap(find.byKey(const ValueKey('subscribe_privacy')));
        await t.pump();
        expect(s.opened, [terms, privacy]);
        await done(t, c);
      }
    });
  });

  group('purchase states', () {
    Future<(FakeSubscriptionStore, SubscriptionController)> buy(WidgetTester t, PurchaseResult r, {Locale locale = en}) async {
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..purchaseResult = r;
      final c = await pumpScreen(t, s, locale: locale);
      await t.tap(find.byKey(const ValueKey('subscribe_buy')));
      await t.pumpAndSettle();
      return (s, c);
    }

    testWidgets('success: StoreKit is read again and the controller is entitled', (t) async {
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..afterPurchase = const StoreReading(state: 'subscribed');
      final c = await pumpScreen(t, s);
      expect(c.entitled, isFalse);
      await t.tap(find.byKey(const ValueKey('subscribe_buy')));
      await t.pumpAndSettle();
      expect(c.entitled, isTrue);
      expect(find.byKey(const ValueKey('subscribe_message')), findsNothing);
      await done(t, c);
    });

    testWidgets('busy while the App Store sheet is up: Subscribe and Restore wait', (t) async {
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..purchaseHold = Completer<void>();
      final c = await pumpScreen(t, s);
      await t.tap(find.byKey(const ValueKey('subscribe_buy')));
      await t.pump();
      expect(find.byKey(const ValueKey('subscribe_busy')), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('subscribe_buy'))).onPressed, isNull);
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('subscribe_restore'))).onPressed, isNull);
      s.purchaseHold!.complete();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('subscribe_busy')), findsNothing);
      await done(t, c);
    });

    testWidgets('cancelled: silent, back to the screen', (t) async {
      final (s, c) = await buy(t, const PurchaseResult(PurchaseOutcome.userCancelled));
      expect(s.purchases, 1);
      expect(find.byKey(const ValueKey('subscribe_message')), findsNothing);
      expect(find.byKey(const ValueKey('subscribe_buy')), findsOneWidget);
      expect(c.entitled, isFalse);
      await done(t, c);
    });

    for (final (name, result, enText, jaText) in [
      ('pending (Ask to Buy)', const PurchaseResult(PurchaseOutcome.pending), 'Waiting for approval.', '承認を待っています。'),
      ('failed', const PurchaseResult(PurchaseOutcome.failed, 'failed'), 'The purchase did not go through. Please try again.', '購入を完了できませんでした。もう一度お試しください。'),
      ('unverified', const PurchaseResult(PurchaseOutcome.failed, 'unverified'), 'The purchase did not go through. Please try again.', '購入を完了できませんでした。もう一度お試しください。'),
      ('offline', const PurchaseResult(PurchaseOutcome.failed, 'network'), 'Could not reach the App Store. Check your connection and try again.',
          'App Storeに接続できませんでした。通信状態を確かめて、もう一度お試しください。'),
      ('not available', const PurchaseResult(PurchaseOutcome.failed, 'not_available'), 'The subscription is not available right now.',
          '現在、サブスクリプションを利用できません。'),
    ]) {
      testWidgets('$name: one plain sentence (en, ja), not entitled', (t) async {
        for (final (locale, text) in [(en, enText), (ja, jaText)]) {
          final (_, c) = await buy(t, result, locale: locale);
          expect(textOf(t, 'subscribe_message'), text);
          expect(c.entitled, isFalse);
          await done(t, c);
        }
      });
    }
  });

  group('product states', () {
    testWidgets('no product from StoreKit: "not available right now", no Subscribe button; Try again asks again', (t) async {
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'), products: const []);
      final c = await pumpScreen(t, s);
      expect(textOf(t, 'subscribe_product_error'), 'The subscription is not available right now.');
      expect(find.byKey(const ValueKey('subscribe_buy')), findsNothing, reason: 'never a dead button');
      expect(find.byKey(const ValueKey('subscribe_price')), findsNothing);
      expect(find.byKey(const ValueKey('subscribe_renewal')), findsNothing, reason: 'no period without StoreKit');
      expect(find.byKey(const ValueKey('subscribe_restore')), findsOneWidget);
      s.productList = [monthly];
      await t.tap(find.byKey(const ValueKey('subscribe_product_retry')));
      await t.pumpAndSettle();
      expect(textOf(t, 'subscribe_price'), 'XTS 123.45 every month');
      await done(t, c);
    });

    testWidgets('offline while loading the product (en, ja)', (t) async {
      for (final (locale, text) in [
        (en, 'Could not reach the App Store. Check your connection and try again.'),
        (ja, 'App Storeに接続できませんでした。通信状態を確かめて、もう一度お試しください。'),
      ]) {
        final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..productFailure = const StoreFailure('network');
        final c = await pumpScreen(t, s, locale: locale);
        expect(textOf(t, 'subscribe_product_error'), text);
        await done(t, c);
      }
    });
  });

  group('entitlement states', () {
    testWidgets('checking: a plain line, Subscribe waits', (t) async {
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'));
      final c = await pumpScreen(t, s, start: false);
      expect(c.status.state, EntitlementState.checking);
      expect(textOf(t, 'subscribe_checking'), 'Checking the subscription…');
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('subscribe_buy'))).onPressed, isNull);
      await done(t, c);
    });

    testWidgets('could not check (en, ja): Restore and Try again; Try again reads StoreKit again', (t) async {
      for (final (locale, text) in [(en, 'Could not check the subscription.'), (ja, 'サブスクリプションを確認できませんでした。')]) {
        final s = FakeSubscriptionStore(reading: null);
        final c = await pumpScreen(t, s, locale: locale);
        expect(c.status.state, EntitlementState.couldNotCheck);
        expect(find.descendant(of: find.byKey(const ValueKey('subscribe_could_not_check')), matching: find.text(text)), findsOneWidget);
        expect(find.byKey(const ValueKey('subscribe_check_restore')), findsOneWidget);
        s.reading = const StoreReading(state: 'subscribed');
        await t.tap(find.byKey(const ValueKey('subscribe_check_again')));
        await t.pumpAndSettle();
        expect(c.entitled, isTrue);
        await done(t, c);
      }
    });

    testWidgets('Restore from "could not check" calls AppStore.sync', (t) async {
      final s = FakeSubscriptionStore(reading: null)..afterRestore = const StoreReading(state: 'subscribed');
      final c = await pumpScreen(t, s);
      await t.tap(find.byKey(const ValueKey('subscribe_check_restore')));
      await t.pumpAndSettle();
      expect(s.restores, 1);
      expect(c.entitled, isTrue);
      await done(t, c);
    });

    testWidgets('Restore that finds nothing says so (en, ja); a failed restore says so', (t) async {
      for (final (locale, text) in [(en, 'No subscription was found for this Apple Account.'), (ja, 'このApple Accountには、サブスクリプションが見つかりませんでした。')]) {
        final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'));
        final c = await pumpScreen(t, s, locale: locale);
        await t.tap(find.byKey(const ValueKey('subscribe_restore')));
        await t.pumpAndSettle();
        expect(textOf(t, 'subscribe_message'), text);
        await done(t, c);
      }
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..restoreResult = const PurchaseResult(PurchaseOutcome.failed, 'failed');
      final c = await pumpScreen(t, s);
      await t.tap(find.byKey(const ValueKey('subscribe_restore')));
      await t.pumpAndSettle();
      expect(textOf(t, 'subscribe_message'), 'Could not restore purchases. Please try again.');
      await done(t, c);
    });

    testWidgets('expired, revoked, billing retry: one plain status line each (en, ja)', (t) async {
      for (final (state, enText, jaText) in [
        ('expired', 'Your subscription has ended. Your data is still on this iPhone.', 'サブスクリプションの期間が終了しました。データはこのiPhoneに残っています。'),
        ('revoked', 'Your subscription is no longer active. Your data is still on this iPhone.', 'サブスクリプションは無効になりました。データはこのiPhoneに残っています。'),
        (
          'inBillingRetryPeriod',
          'Apple could not renew your subscription. Check your payment details in Settings > [your name] > Subscriptions.',
          'Appleがサブスクリプションを更新できませんでした。「設定」>［ご自分の名前］>「サブスクリプション」で、お支払い情報をご確認ください。'
        ),
      ]) {
        for (final (locale, text) in [(en, enText), (ja, jaText)]) {
          final s = FakeSubscriptionStore(reading: StoreReading(state: state));
          final c = await pumpScreen(t, s, locale: locale);
          expect(textOf(t, 'subscribe_status'), text, reason: '$state $locale');
          expect(c.entitled, isFalse);
          await done(t, c);
        }
      }
    });
  });
}
