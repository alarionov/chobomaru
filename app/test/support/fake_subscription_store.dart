// A scriptable SubscriptionStore for tests (invented products and prices; never the channel).
import 'dart:async';

import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart';

const monthly = StoreProduct(
    id: kSubscriptionProductId, displayName: 'Chobomaru monthly', displayPrice: 'XTS 123.45', periodUnit: PeriodUnit.month, periodValue: 1);

const subscribedReading = StoreReading(state: 'subscribed');
const noneReading = StoreReading(state: 'none', verified: false);

class FakeSubscriptionStore implements SubscriptionStore {
  FakeSubscriptionStore({this.reading = subscribedReading, List<StoreProduct>? products}) : productList = products ?? [monthly];

  /// The next entitlement answer; null: StoreKit cannot be read (the call throws).
  StoreReading? reading;
  List<StoreProduct> productList;
  StoreFailure? productFailure;
  PurchaseResult purchaseResult = const PurchaseResult(PurchaseOutcome.success);
  PurchaseResult restoreResult = const PurchaseResult(PurchaseOutcome.success);

  /// After a successful purchase / restore StoreKit reads this (null: unchanged).
  StoreReading? afterPurchase, afterRestore;

  /// Holds purchase() until completed (to look at the busy state).
  Completer<void>? purchaseHold;
  final opened = <String>[];
  final updatesController = StreamController<void>.broadcast();
  int entitlementCalls = 0, productCalls = 0, purchases = 0, restores = 0;

  @override
  bool get paywall => true;

  @override
  Future<List<StoreProduct>> products(List<String> ids) async {
    productCalls++;
    if (productFailure != null) throw productFailure!;
    return productList;
  }

  @override
  Future<StoreReading> entitlement() async {
    entitlementCalls++;
    final r = reading;
    if (r == null) throw const StoreFailure('failed', 'unreadable');
    return r;
  }

  @override
  Future<PurchaseResult> purchase(String productId) async {
    purchases++;
    await purchaseHold?.future;
    if (purchaseResult.outcome == PurchaseOutcome.success && afterPurchase != null) reading = afterPurchase;
    return purchaseResult;
  }

  @override
  Future<PurchaseResult> restore() async {
    restores++;
    if (restoreResult.outcome == PurchaseOutcome.success && afterRestore != null) reading = afterRestore;
    return restoreResult;
  }

  @override
  Future<bool> openUrl(String url) async {
    opened.add(url);
    return true;
  }

  @override
  Stream<void> get updates => updatesController.stream;
}

/// A controller over [store] with an in-memory settings map ([prefs]) and a settable clock.
class TestClock {
  TestClock(this.now);
  DateTime now;
}

SubscriptionController testController(SubscriptionStore store, {Map<String, Object?>? prefs, TestClock? clock}) {
  final p = prefs ?? <String, Object?>{};
  final c = clock ?? TestClock(DateTime.utc(2027, 4, 10, 9));
  return SubscriptionController(
    store: store,
    readPref: (k) => p[k],
    writePref: (k, v) async => v == null ? p.remove(k) : p[k] = v,
    clock: () => c.now,
  );
}
