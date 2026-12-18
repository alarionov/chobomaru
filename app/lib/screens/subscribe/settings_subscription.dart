// Settings > Subscription (store build only; nothing when there is no paywall): the status in plain words,
// Restore purchases, our Terms of Use and Privacy Policy (system browser). Works without a subscription.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/subscription/entitlement.dart';
import '../../app/subscription/subscription_controller.dart';
import '../../app/subscription/subscription_store.dart';
import '../../l10n/app_localizations.dart';
import 'subscribe_screen.dart';

String subscriptionStatusLine(AppLocalizations l, EntitlementState s) => switch (s) {
      EntitlementState.entitled => l.subscribeActive,
      EntitlementState.entitledGrace => l.subscribeActiveGrace,
      EntitlementState.checking => l.subscribeChecking,
      EntitlementState.couldNotCheck => l.subscribeCouldNotCheck,
      EntitlementState.billingRetry => l.subscribeBillingRetry,
      _ => l.subscribeInactive,
    };

List<Widget> subscriptionSettings(BuildContext context, {required Widget Function(String) header}) {
  final c = SubscriptionScope.maybeOf(context);
  if (c == null || !c.paywall) return const [];
  final l = AppLocalizations.of(context)!;
  final lang = Localizations.localeOf(context).languageCode;
  return [
    header(l.subscribeTitle),
    ListTile(
      key: const ValueKey('settings_subscription_status'),
      leading: const Icon(Icons.workspace_premium_outlined),
      title: Text(l.subscribeTitle),
      subtitle: Text(subscriptionStatusLine(l, c.status.state)),
    ),
    ListTile(
      key: const ValueKey('settings_restore'),
      leading: const Icon(Icons.restore),
      title: Text(l.subscribeRestore),
      onTap: () async {
        final messenger = ScaffoldMessenger.of(context);
        final m = await restoreAndTell(l, c);
        if (m != null) messenger.showSnackBar(SnackBar(content: Text(m)));
      },
    ),
    ListTile(
      key: const ValueKey('settings_terms'),
      leading: const Icon(Icons.gavel_outlined),
      title: Text(l.subscribeTerms),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => unawaited(c.openUrl(termsUrl(lang))),
    ),
    ListTile(
      key: const ValueKey('settings_eula'),
      leading: const Icon(Icons.description_outlined),
      title: Text(l.subscribeEula),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => unawaited(c.openUrl(kAppleEulaUrl)),
    ),
    ListTile(
      key: const ValueKey('settings_privacy'),
      leading: const Icon(Icons.privacy_tip_outlined),
      title: Text(l.subscribePrivacy),
      trailing: const Icon(Icons.open_in_new, size: 18),
      onTap: () => unawaited(c.openUrl(privacyUrl(lang))),
    ),
  ];
}
