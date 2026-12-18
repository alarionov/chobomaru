// The one seam to the App Store subscription. The store build uses ChannelSubscriptionStore
// (channel_store.dart: StoreKit 2 through the native chobo/store channel); the dev build and the PC tests use
// NoPaywallStore, which is always entitled and never touches the channel. Tests use a fake
// (test/support/fake_subscription_store.dart). Nothing here talks to a network: StoreKit does, on the phone.
import 'dart:async';

import '../build_flags.dart';
import 'channel_store.dart';
import 'entitlement.dart';

/// The one product, in the subscription group "Chobomaru".
const kSubscriptionProductId = 'ai.kmgn.chobomaru.monthly';

/// Our Terms and Privacy pages (the app's own site), opened in the system browser.
const kSiteBase = 'https://chobomaru.kmgn.ai';
String termsUrl(String languageCode) => languageCode == 'ja' ? '$kSiteBase/terms/' : '$kSiteBase/en/terms/';
/// Apple's standard licence agreement (EULA) for apps from the App Store: the one this app uses (App Store Connect
/// keeps the standard one); linked next to our Terms, as Apple asks for an auto-renewable subscription.
const kAppleEulaUrl = 'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';
String privacyUrl(String languageCode) => languageCode == 'ja' ? '$kSiteBase/privacy/' : '$kSiteBase/en/privacy/';

/// A subscription period unit as StoreKit reports it.
enum PeriodUnit { day, week, month, year }

/// A product as StoreKit describes it: the price and period come only from here, never from the app.
class StoreProduct {
  const StoreProduct({required this.id, required this.displayName, required this.displayPrice, this.periodUnit, this.periodValue = 1});
  final String id, displayName;

  /// StoreKit's localized price (currency included).
  final String displayPrice;
  final PeriodUnit? periodUnit;
  final int periodValue;

  static StoreProduct? fromMap(Object? v) {
    if (v is! Map) return null;
    final id = v['id'], price = v['displayPrice'];
    if (id is! String || price is! String) return null;
    final unit = switch (v['periodUnit']) { 'day' => PeriodUnit.day, 'week' => PeriodUnit.week, 'month' => PeriodUnit.month, 'year' => PeriodUnit.year, _ => null };
    return StoreProduct(
        id: id,
        displayName: v['displayName'] is String ? v['displayName'] as String : '',
        displayPrice: price,
        periodUnit: unit,
        periodValue: v['periodValue'] is num ? (v['periodValue'] as num).toInt() : 1);
  }
}

enum PurchaseOutcome { success, userCancelled, pending, failed }

class PurchaseResult {
  const PurchaseResult(this.outcome, [this.reason]);
  final PurchaseOutcome outcome;

  /// For [PurchaseOutcome.failed]: network | not_available | unverified | failed.
  final String? reason;

  static PurchaseResult fromMap(Object? v) {
    final m = v is Map ? v : const {};
    final reason = m['reason'] is String ? m['reason'] as String : null;
    return switch (m['result']) {
      'success' => const PurchaseResult(PurchaseOutcome.success),
      'userCancelled' => const PurchaseResult(PurchaseOutcome.userCancelled),
      'pending' => const PurchaseResult(PurchaseOutcome.pending),
      _ => PurchaseResult(PurchaseOutcome.failed, reason ?? 'failed'),
    };
  }
}

/// StoreKit could not answer: [kind] network | not_available | failed.
class StoreFailure implements Exception {
  const StoreFailure(this.kind, [this.detail]);
  final String kind;
  final String? detail;
  @override
  String toString() => 'StoreFailure($kind${detail == null ? '' : ': $detail'})';
}

abstract class SubscriptionStore {
  /// False: no paywall at all (the dev build): always entitled, nothing is asked of StoreKit.
  bool get paywall;

  /// The products for [ids]; throws [StoreFailure].
  Future<List<StoreProduct>> products(List<String> ids);

  /// The current entitlement as StoreKit reads it; throws when StoreKit cannot be read at all.
  Future<StoreReading> entitlement();

  Future<PurchaseResult> purchase(String productId);

  /// AppStore.sync (Restore purchases).
  Future<PurchaseResult> restore();

  /// Opens [url] in the system browser (no web view).
  Future<bool> openUrl(String url);

  /// Fires on every Transaction.updates element (renewal, refund, Ask to Buy approval).
  Stream<void> get updates;
}

/// The dev build and the PC tests: no paywall, always entitled; never calls the channel.
class NoPaywallStore implements SubscriptionStore {
  const NoPaywallStore();
  @override
  bool get paywall => false;
  @override
  Future<List<StoreProduct>> products(List<String> ids) async => const [];
  @override
  Future<StoreReading> entitlement() async => const StoreReading(state: 'subscribed');
  @override
  Future<PurchaseResult> purchase(String productId) async => const PurchaseResult(PurchaseOutcome.success);
  @override
  Future<PurchaseResult> restore() async => const PurchaseResult(PurchaseOutcome.success);
  @override
  Future<bool> openUrl(String url) async => false;
  @override
  Stream<void> get updates => const Stream.empty();
}

/// `--dart-define=CHOBO_PAYWALL=true`: the store build asks StoreKit for the subscription. Off by default (the
/// App Review release candidate has no paywall): every store build then uses [NoPaywallStore], so the subscribe
/// screen and Settings > Subscription never appear and Dart never calls `chobo/store` (StoreChannel.swift may stay
/// registered). Turned on once the subscription journeys are green.
const bool kPaywall = bool.fromEnvironment('CHOBO_PAYWALL');

/// The store for this build: StoreKit only in a store build with [kPaywall]; no paywall otherwise.
SubscriptionStore subscriptionStoreFor({bool store = kStoreBuild, bool paywall = kPaywall}) =>
    store && paywall ? ChannelSubscriptionStore() : const NoPaywallStore();
