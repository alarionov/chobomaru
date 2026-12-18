// SubscriptionController: re-checks at launch, on resume and on Transaction.updates; remembers the verified
// expiry in settings; purchase / restore re-check; the dev build's NoPaywallStore is always entitled.
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_subscription_store.dart';

final expiry = DateTime.utc(2027, 5, 10, 9);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('launch: StoreKit says subscribed -> entitled; the verified expiry is remembered in settings', () async {
    final prefs = <String, Object?>{};
    final s = FakeSubscriptionStore(reading: StoreReading(state: 'subscribed', expires: expiry));
    final c = testController(s, prefs: prefs);
    expect(c.status.state, EntitlementState.checking);
    expect(c.entitled, isFalse);
    await c.start();
    expect(c.entitled, isTrue);
    expect(s.entitlementCalls, 1);
    expect(StoredEntitlement.fromJson(prefs[kSubscriptionPrefKey])!.expires, expiry);
    c.dispose();
  });

  test('launch offline with a remembered expiry: entitled before and after the (failing) check', () async {
    final prefs = <String, Object?>{kSubscriptionPrefKey: StoredEntitlement(expires: expiry, seen: DateTime.utc(2027, 4, 1)).toJson()};
    final s = FakeSubscriptionStore(reading: null);
    final c = testController(s, prefs: prefs);
    final seen = <EntitlementStatus>[];
    c.addListener(() => seen.add(c.status));
    await c.start();
    expect(seen.first, const EntitlementStatus(EntitlementState.entitled, fromStored: true));
    expect(c.entitled, isTrue);
    expect(StoredEntitlement.fromJson(prefs[kSubscriptionPrefKey])!.expires, expiry, reason: 'never prolonged');
    c.dispose();
  });

  test('launch offline, nothing remembered: could_not_check; Try again (check) after reconnecting -> entitled', () async {
    final s = FakeSubscriptionStore(reading: null);
    final c = testController(s);
    await c.start();
    expect(c.status.state, EntitlementState.couldNotCheck);
    expect(c.entitled, isFalse);
    s.reading = StoreReading(state: 'subscribed', expires: expiry);
    await c.check();
    expect(c.entitled, isTrue);
    c.dispose();
  });

  test('Transaction.updates: a refund (revoked) ends access at once', () async {
    final s = FakeSubscriptionStore(reading: StoreReading(state: 'subscribed', expires: expiry));
    final c = testController(s);
    await c.start();
    expect(c.entitled, isTrue);
    s.reading = StoreReading(state: 'revoked', revoked: DateTime.utc(2027, 4, 10));
    s.updatesController.add(null);
    await pumpEventQueue();
    expect(c.status.state, EntitlementState.revoked);
    expect(c.entitled, isFalse);
    c.dispose();
  });

  test('resume re-checks: an expiry seen on return to the app', () async {
    final s = FakeSubscriptionStore(reading: StoreReading(state: 'subscribed', expires: expiry));
    final c = testController(s);
    await c.start();
    s.reading = const StoreReading(state: 'expired');
    c.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(c.status.state, EntitlementState.expired);
    expect(s.entitlementCalls, 2);
    c.dispose();
  });

  test('grace period stays entitled; billing retry does not', () async {
    final s = FakeSubscriptionStore(reading: StoreReading(state: 'inGracePeriod', expires: expiry));
    final c = testController(s);
    await c.start();
    expect((c.status.state, c.entitled), (EntitlementState.entitledGrace, true));
    s.reading = const StoreReading(state: 'inBillingRetryPeriod');
    await c.check();
    expect((c.status.state, c.entitled), (EntitlementState.billingRetry, false));
    c.dispose();
  });

  test('purchase success re-checks StoreKit; restore re-checks too', () async {
    final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..afterPurchase = StoreReading(state: 'subscribed', expires: expiry);
    final c = testController(s);
    await c.start();
    expect(c.status.state, EntitlementState.neverSubscribed);
    final r = await c.purchase(kSubscriptionProductId);
    expect(r.outcome, PurchaseOutcome.success);
    expect(c.entitled, isTrue);
    s.reading = const StoreReading(state: 'expired');
    await c.restore();
    expect(c.status.state, EntitlementState.expired);
    c.dispose();
  });

  test('one check at a time: a second caller waits for the running one', () async {
    final s = FakeSubscriptionStore();
    final c = testController(s);
    await Future.wait([c.check(), c.check(), c.check()]);
    expect(s.entitlementCalls, 1);
    c.dispose();
  });

  test('dev build (NoPaywallStore): always entitled, start/check do nothing', () async {
    final prefs = <String, Object?>{};
    final c = testController(const NoPaywallStore(), prefs: prefs);
    expect(c.paywall, isFalse);
    expect(c.entitled, isTrue);
    await c.start();
    await c.check();
    expect(c.entitled, isTrue);
    expect(c.status.state, EntitlementState.entitled);
    expect(prefs, isEmpty, reason: 'nothing remembered in the dev build');
    expect(subscriptionStoreFor(store: false), isA<NoPaywallStore>());
    c.dispose();
  });
}
