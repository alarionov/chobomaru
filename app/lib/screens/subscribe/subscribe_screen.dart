// The one subscribe screen (store build) and the locked shell around it (owner ruling 2026-12-13): without an
// active entitlement the app shows only this screen and, through its plain "Settings and export" link, Settings,
// where everything about the user's own data keeps working (export, import of their own export, language,
// licences, terms / privacy, Restore purchases, Delete all). Scan, Book and Summary are not reachable.
//
// One kind of content: what the subscription gives on THIS iPhone (said before the purchase; a phone under the
// memory gate is told plainly that AI reading is not available and the subscription covers adding entries by
// hand only), the price and period ONLY as StoreKit gives them, Subscribe, Restore purchases, how it renews and
// how to cancel, our Terms and Privacy (system browser). The mascot is a still picture (no motion to reduce).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/build_flags.dart' show kModelDeliveryDefine;
import '../../app/model_files.dart' show kPacksSize;
import '../../app/subscription/entitlement.dart';
import '../../app/subscription/subscription_controller.dart';
import '../../app/subscription/subscription_store.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/brand.dart';

/// This build gets the model from Apple-hosted asset packs (CHOBO_MODEL_DELIVERY=packs).
const bool kPacksBuild = kModelDeliveryDefine == 'packs'; // the same rule as model_delivery.dart deliveryKindFor

/// The period in words from StoreKit's unit and value ("month", "3 months" / 「1か月」); null when unknown.
String? periodWords(AppLocalizations l, StoreProduct p) => switch (p.periodUnit) {
      PeriodUnit.day => l.subscribePeriodDay(p.periodValue),
      PeriodUnit.week => l.subscribePeriodWeek(p.periodValue),
      PeriodUnit.month => l.subscribePeriodMonth(p.periodValue),
      PeriodUnit.year => l.subscribePeriodYear(p.periodValue),
      null => null,
    };

/// The plain sentence for a purchase or restore answer; null: say nothing (success, or the user cancelled).
String? purchaseMessage(AppLocalizations l, PurchaseResult r, {bool restore = false}) => switch (r.outcome) {
      PurchaseOutcome.success || PurchaseOutcome.userCancelled => null,
      PurchaseOutcome.pending => l.subscribePending,
      PurchaseOutcome.failed => switch (r.reason) {
          'network' => l.subscribeOffline,
          'not_available' => l.subscribeNotAvailable,
          _ => restore ? l.subscribeRestoreFailed : l.subscribeFailed,
        },
    };

/// Restore purchases, then the sentence to show (null: nothing to say, the app opens).
Future<String?> restoreAndTell(AppLocalizations l, SubscriptionController c) async {
  final r = await c.restore();
  final m = purchaseMessage(l, r, restore: true);
  if (m != null || r.outcome != PurchaseOutcome.success) return m;
  return c.entitled ? null : (c.status.state == EntitlementState.couldNotCheck ? l.subscribeCouldNotCheck : l.subscribeRestoreNone);
}

/// The status sentence for a non-entitled state; null for none.
String? statusText(AppLocalizations l, EntitlementState s) => switch (s) {
      EntitlementState.expired => l.subscribeExpired,
      EntitlementState.revoked => l.subscribeRevoked,
      EntitlementState.billingRetry => l.subscribeBillingRetry,
      _ => null,
    };

class SubscribeScreen extends StatefulWidget {
  const SubscribeScreen({super.key, required this.controller, required this.aiReading, this.onSettings, this.mascot, this.packs = kPacksBuild});
  final SubscriptionController controller;

  /// A packs build (the AI model is downloaded after subscribing): said plainly before any purchase, so nobody pays
  /// before knowing that AI reading needs the download. Not said under the memory gate (no download there).
  final bool packs;

  /// AI reading works on this iPhone (false: under the memory gate, lib/app/model_files.dart kMinPhysicalMemory).
  final bool aiReading;

  /// The plain "Settings and export" link; null hides it.
  final VoidCallback? onSettings;

  /// The still mascot; null: [Brand.mascot].
  final Mascot? mascot;
  @override
  State<SubscribeScreen> createState() => SubscribeScreenState();
}

class SubscribeScreenState extends State<SubscribeScreen> {
  SubscriptionController get c => widget.controller;
  StoreProduct? product;
  bool loadingProduct = true, busy = false;

  /// Why there is no product: network | not_available | failed.
  String? productError;
  String? message;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    unawaited(_loadProduct());
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _loadProduct() async {
    setState(() {
      loadingProduct = true;
      productError = null;
    });
    StoreProduct? p;
    String? err;
    try {
      p = await c.product();
      if (p == null) err = 'not_available';
    } on StoreFailure catch (e) {
      err = e.kind;
    } catch (_) {
      err = 'failed';
    }
    if (!mounted) return;
    setState(() {
      product = p;
      productError = err;
      loadingProduct = false;
    });
  }

  Future<void> _subscribe() async {
    final p = product;
    if (p == null || busy) return;
    final l = AppLocalizations.of(context)!;
    setState(() {
      busy = true;
      message = null;
    });
    final r = await c.purchase(p.id);
    if (!mounted) return;
    setState(() {
      busy = false;
      message = purchaseMessage(l, r);
    });
  }

  Future<void> _restore() async {
    if (busy) return;
    final l = AppLocalizations.of(context)!;
    setState(() {
      busy = true;
      message = null;
    });
    final m = await restoreAndTell(l, c);
    if (!mounted) return;
    setState(() {
      busy = false;
      message = m;
    });
  }

  Future<void> _tryAgain() async {
    setState(() => message = null);
    await Future.wait([c.check(), if (product == null) _loadProduct()]);
  }

  void _open(String Function(String) url) => unawaited(c.openUrl(url(Localizations.localeOf(context).languageCode)));

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = c.status.state;
    final checking = state == EntitlementState.checking;
    final p = product;
    final period = p == null ? null : periodWords(l, p);
    final status = statusText(l, state);
    return Scaffold(
      key: const ValueKey('subscribe_screen'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          children: [
            Center(child: BrandMascot(mascot: widget.mascot ?? Brand.mascot, size: 120)),
            const SizedBox(height: 16),
            Text(l.subscribeTitle, key: const ValueKey('subscribe_title'), textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 16),
            // what it gives on THIS iPhone, before any purchase
            Text(widget.aiReading ? l.subscribeBenefit : l.subscribeBenefitNoAi,
                key: const ValueKey('subscribe_benefit'), style: theme.textTheme.bodyLarge),
            if (widget.packs && widget.aiReading) ...[
              const SizedBox(height: 8),
              Text(l.packsBeforeSubscribe(kPacksSize), key: const ValueKey('subscribe_packs_download'), style: theme.textTheme.bodyMedium),
            ],
            if (status != null) ...[
              const SizedBox(height: 12),
              Text(status, key: const ValueKey('subscribe_status'), style: theme.textTheme.bodyMedium),
            ],
            if (checking) ...[
              const SizedBox(height: 16),
              Text(l.subscribeChecking, key: const ValueKey('subscribe_checking')),
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            if (state == EntitlementState.couldNotCheck)
              Card(
                key: const ValueKey('subscribe_could_not_check'),
                margin: const EdgeInsets.only(top: 16),
                color: theme.colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.subscribeCouldNotCheck, style: TextStyle(color: theme.colorScheme.onSecondaryContainer)),
                    Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                      TextButton(key: const ValueKey('subscribe_check_restore'), onPressed: busy ? null : _restore, child: Text(l.subscribeRestore)),
                      TextButton(key: const ValueKey('subscribe_check_again'), onPressed: busy ? null : _tryAgain, child: Text(l.subscribeTryAgain)),
                    ]),
                  ]),
                ),
              ),
            const SizedBox(height: 24),
            if (loadingProduct)
              const LinearProgressIndicator(key: ValueKey('subscribe_price_loading'))
            else if (p == null) ...[
              Text(productError == 'network' ? l.subscribeOffline : l.subscribeNotAvailable, key: const ValueKey('subscribe_product_error')),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(key: const ValueKey('subscribe_product_retry'), onPressed: _loadProduct, child: Text(l.subscribeTryAgain)),
              ),
            ] else ...[
              // StoreKit's own price and period, never the app's
              Text(period == null ? p.displayPrice : l.subscribePriceLine(p.displayPrice, period),
                  key: const ValueKey('subscribe_price'), textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('subscribe_buy'),
                onPressed: busy || checking ? null : _subscribe,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: Text(l.subscribeButton),
              ),
            ],
            const SizedBox(height: 8),
            OutlinedButton(
              key: const ValueKey('subscribe_restore'),
              onPressed: busy ? null : _restore,
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: Text(l.subscribeRestore),
            ),
            if (busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator(key: ValueKey('subscribe_busy'))),
            if (message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(message!, key: const ValueKey('subscribe_message'), style: theme.textTheme.bodyMedium),
              ),
            const SizedBox(height: 16),
            if (period != null) Text(l.subscribeRenewal(period), key: const ValueKey('subscribe_renewal'), style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(l.subscribeKeepData, key: const ValueKey('subscribe_keep_data'), style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              TextButton(key: const ValueKey('subscribe_terms'), onPressed: () => _open(termsUrl), child: Text(l.subscribeTerms)),
              TextButton(key: const ValueKey('subscribe_eula'), onPressed: () => _open((_) => kAppleEulaUrl), child: Text(l.subscribeEula)),
              TextButton(key: const ValueKey('subscribe_privacy'), onPressed: () => _open(privacyUrl), child: Text(l.subscribePrivacy)),
            ]),
            if (widget.onSettings != null)
              Center(
                child: TextButton.icon(
                  key: const ValueKey('subscribe_settings'),
                  onPressed: widget.onSettings,
                  icon: const Icon(Icons.settings_outlined),
                  label: Text(l.subscribeSettingsLink),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// In place of Scan, Book and Summary while not entitled: the subscribe screen, or Settings through its link
/// (Settings' own back button returns to the subscribe screen). No tab bar, no teaser of the locked views.
class LockedShell extends StatefulWidget {
  const LockedShell({super.key, required this.controller, required this.aiReading, required this.settings, this.startInSettings = false, this.mascot});
  final SubscriptionController controller;
  final bool aiReading;

  /// Settings, with a back action to the subscribe screen.
  final Widget Function(VoidCallback onBack) settings;

  /// The subscription lapsed while Settings was open: stay there (an export in progress is not interrupted).
  final bool startInSettings;
  final Mascot? mascot;
  @override
  State<LockedShell> createState() => _LockedShellState();
}

class _LockedShellState extends State<LockedShell> {
  late bool inSettings = widget.startInSettings;

  @override
  Widget build(BuildContext context) => inSettings
      ? PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) => didPop ? null : setState(() => inSettings = false),
          child: widget.settings(() => setState(() => inSettings = false)),
        )
      : SubscribeScreen(
          controller: widget.controller,
          aiReading: widget.aiReading,
          mascot: widget.mascot,
          onSettings: () => setState(() => inSettings = true),
        );
}
