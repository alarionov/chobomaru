// The subscription state of the running app: re-checked at launch, on resume and on every Transaction.updates
// element; the last verified expiry is remembered in settings.json (`subscription`, app-local, never sent
// anywhere). The decision itself is entitlement.dart (pure). The shell (lib/app/shell.dart) shows the
// subscribe screen in place of Scan, Book and Summary while [entitled] is false; Settings stays reachable.
import 'dart:async';

import 'package:flutter/widgets.dart';

import 'entitlement.dart';
import 'subscription_store.dart';

/// settings.json key of the remembered verified entitlement ({expires_ms, seen_ms}).
const kSubscriptionPrefKey = 'subscription';

class SubscriptionController extends ChangeNotifier with WidgetsBindingObserver {
  SubscriptionController({required this.store, required this.readPref, required this.writePref, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final SubscriptionStore store;

  /// settings.json, read and written by the app model (AppServices.prefs / setPref).
  final Object? Function(String key) readPref;
  final Future<void> Function(String key, Object? value) writePref;
  final DateTime Function() _clock;

  EntitlementStatus _status = const EntitlementStatus(EntitlementState.checking);
  EntitlementStatus get status => store.paywall ? _status : const EntitlementStatus(EntitlementState.entitled);

  /// No paywall (dev build), or an active entitlement (subscribed, grace period, or a valid remembered expiry).
  bool get paywall => store.paywall;
  bool get entitled => !store.paywall || _status.grantsAccess;

  /// The latest answer of [check] (local clock; null: none yet in this process). Probe diagnostics only.
  DateTime? lastCheck;

  /// A download of the AI model may resume without a tap (lib/app/packs/pack_delivery.dart check): only while the
  /// subscription grants access, which includes a valid remembered expiry while StoreKit cannot be read (an offline
  /// subscriber, before the first answer and after could_not_check). Locked (never subscribed, expired, revoked,
  /// billing retry, checking or could_not_check with nothing valid remembered): held until access is granted.
  bool get mayResumeDownload => entitled;

  /// The pack-probe build's "Copy diagnostics" line (never shown in other builds): the plain state, the product id
  /// and the last check time.
  String diagnosticsLine() {
    final t = lastCheck;
    final at = t == null ? '-' : t.toUtc().toIso8601String().split('.').first;
    return 'subscription ${paywall ? status.state.name : 'no-paywall'}${status.fromStored ? ' (stored)' : ''}'
        ' | product $kSubscriptionProductId | last check $at';
  }

  StreamSubscription<void>? _updates;
  Future<void>? _running;
  bool _started = false, _disposed = false;

  StoredEntitlement? get _stored => StoredEntitlement.fromJson(readPref(kSubscriptionPrefKey));

  Future<void> _remember(StoredEntitlement? s) async {
    if (s == _stored) return;
    try {
      await writePref(kSubscriptionPrefKey, s?.toJson());
    } catch (e) {
      debugPrint('POC subscription pref: $e');
    }
  }

  void _set(EntitlementStatus s) {
    if (_disposed || s == _status) return;
    _status = s;
    notifyListeners();
  }

  /// At launch: the remembered entitlement at once (no flash of the subscribe screen for a subscriber), then
  /// StoreKit; listens to Transaction.updates and app resume. The dev build: nothing at all.
  Future<void> start() async {
    if (!store.paywall || _started) return;
    _started = true;
    final d = beforeFirstCheck(_stored, _clock());
    _set(d.status);
    await _remember(d.stored);
    WidgetsBinding.instance.addObserver(this);
    _updates = store.updates.listen((_) => check());
    await check();
  }

  /// Asks StoreKit again (one check at a time; a second caller waits for the running one).
  Future<void> check() {
    if (!store.paywall) return Future.value();
    return _running ??= _check().whenComplete(() => _running = null);
  }

  Future<void> _check() async {
    StoreReading? reading;
    try {
      reading = await store.entitlement();
    } catch (e) {
      debugPrint('POC subscription check: $e');
    }
    final d = decideEntitlement(reading, _stored, _clock());
    lastCheck = _clock();
    await _remember(d.stored);
    _set(d.status);
  }

  /// The product(s) for the subscribe screen; throws [StoreFailure].
  Future<StoreProduct?> product() async {
    final list = await store.products(const [kSubscriptionProductId]);
    return list.where((p) => p.id == kSubscriptionProductId).firstOrNull;
  }

  Future<PurchaseResult> purchase(String productId) async {
    final r = await store.purchase(productId);
    if (r.outcome == PurchaseOutcome.success) await check();
    return r;
  }

  Future<PurchaseResult> restore() async {
    final r = await store.restore();
    await check();
    return r;
  }

  Future<bool> openUrl(String url) => store.openUrl(url);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(check());
  }

  @override
  void dispose() {
    _disposed = true;
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _updates?.cancel();
    super.dispose();
  }
}

/// Provides the controller to the whole app (above the MaterialApp, so pushed pages see it too).
class SubscriptionScope extends InheritedNotifier<SubscriptionController> {
  const SubscriptionScope({super.key, required SubscriptionController controller, required super.child}) : super(notifier: controller);

  /// Null: no scope (screens built alone in tests): no paywall.
  static SubscriptionController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SubscriptionScope>()?.notifier;
}
