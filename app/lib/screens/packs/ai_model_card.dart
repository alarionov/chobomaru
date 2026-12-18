// The one card for AI reading in a packs build (Scan and Settings show the same states): not downloaded with
// Download, downloading with progress (and paused), checking, ready, failed with Try again (or, after a failed
// check, Delete and download again), and the memory gate (no download is ever offered). The in-app "ready"
// notice and the pack-probe diagnostics line live here too. The download and the check are long waits: the
// mascot shows (its still under Reduce Motion). Nothing here asks at launch: the download starts
// only on the user's tap.
import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../app/model_files.dart' show gb, gbUp, kPacksSize;
import '../../app/packs/pack_delivery.dart';
import '../../app/subscription/subscription_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/brand_progress.dart';

/// The main sentence of a state (en/ja), the same on Scan and in Settings. While downloading, the percent and the
/// size have their own line under the bar ([AiModelCard]).
String aiModelStateText(AppLocalizations l, PackDelivery d) => switch (d.aiState) {
      AiModelState.gated => l.modelDeviceTooSmall,
      AiModelState.notDownloaded => d.unfinished ? l.packsUnfinished : l.packsNotDownloaded(kPacksSize),
      AiModelState.downloading => d.restarting ? l.packsRestarting : l.packsDownloadingStarting,
      AiModelState.verifying => l.packsVerifying,
      AiModelState.ready => l.packsReady,
      AiModelState.failed => switch (d.failureKind) {
          PackFailureKind.verify => l.packsVerifyFailed,
          PackFailureKind.network => l.packsNoNetwork,
          PackFailureKind.interrupted => l.packsInterrupted,
          PackFailureKind.storage => d.spaceNeed == null
              ? l.packsNoSpaceSystem
              : l.packsNoSpace(gbUp(d.spaceNeed!), gb(d.spaceFree ?? 0), gbUp(d.spaceToFree ?? 0)),
          PackFailureKind.unavailable => l.packsUnavailable,
          PackFailureKind.cancelled => l.packsCancelled,
          _ => l.packsFailed,
        },
    };

/// The download's percent (0..100) and "1.3 GB downloaded", null while the total is unknown. No total: the system's
/// total is the compressed download (about 3.0 GB) while the card names the space on the phone (kPacksSize, 3.2 GB);
/// two different totals would read as a contradiction (owner, M8 RC).
(int, String)? aiModelProgressText(AppLocalizations l, PackDelivery d) {
  final p = d.progress;
  if (d.aiState != AiModelState.downloading || p == null) return null;
  return ((p * 100).floor().clamp(0, 100), l.packsProgressSize(gb(d.status.done)));
}

class AiModelCard extends StatefulWidget {
  const AiModelCard({super.key, required this.delivery, this.locked = false, this.onDelete});
  final PackDelivery delivery;

  /// The subscription is not active (Settings reached from the subscribe screen): the download is offered after
  /// subscribing, as the subscribe screen says. The card also reads [SubscriptionScope] itself, so no card anywhere
  /// (Settings, Scan, the Chat explainer) offers Download, Try again or Delete and download again while not
  /// entitled: a locked user can never start the download.
  final bool locked;

  /// "Delete and download again" after a failed check (Settings and Scan pass the model services' delete).
  final Future<void> Function()? onDelete;
  @override
  State<AiModelCard> createState() => _AiModelCardState();
}

class _AiModelCardState extends State<AiModelCard> {
  PackDelivery get d => widget.delivery;

  @override
  void initState() {
    super.initState();
    d.addListener(_changed);
    d.attachView(); // the screen stays on while this card shows a download in front
  }

  @override
  void didUpdateWidget(AiModelCard old) {
    super.didUpdateWidget(old);
    if (old.delivery != d) {
      old.delivery.removeListener(_changed);
      old.delivery.detachView();
      d.addListener(_changed);
      d.attachView();
    }
  }

  @override
  void dispose() {
    d.removeListener(_changed);
    d.detachView();
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _deleteAndRetry() async {
    await (widget.onDelete ?? d.removePacks)();
    await d.start();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final s = d.aiState;
    final onColor = theme.colorScheme.onSecondaryContainer;
    final busy = s == AiModelState.downloading || s == AiModelState.verifying;
    final locked = widget.locked || !(SubscriptionScope.maybeOf(context)?.entitled ?? true);
    // locked: no download can start; a failure of an earlier download reads as "after subscribing" too
    final lockedOut = locked && (s == AiModelState.notDownloaded || s == AiModelState.failed);
    return Card(
      key: const ValueKey('ai_model_card'),
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(s == AiModelState.ready ? Icons.check_circle_outline : Icons.download_for_offline_outlined, color: onColor),
            const SizedBox(width: 12),
            Expanded(
              child: Text(lockedOut ? l.packsAfterSubscribe : aiModelStateText(l, d),
                  key: const ValueKey('ai_model_state'), style: TextStyle(color: onColor)),
            ),
          ]),
          if (busy) ...[
            // the bar right under the sentence, thick enough to see, then the percent and the size on their own
            // line (it wraps at the largest text size instead of clipping); the mascot below them (a long wait;
            // its still under Reduce Motion: BrandProgress.long)
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: LinearProgressIndicator(
                  key: const ValueKey('ai_model_progress'),
                  minHeight: 8,
                  color: theme.colorScheme.primary,
                  backgroundColor: theme.colorScheme.surface,
                  value: s == AiModelState.downloading ? d.progress : null),
            ),
            if (aiModelProgressText(l, d) case (final pct, final size)) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 2, children: [
                  Text('$pct%', key: const ValueKey('ai_model_percent'), style: theme.textTheme.titleMedium?.copyWith(color: onColor, fontWeight: FontWeight.w600)),
                  Text(size, key: const ValueKey('ai_model_size'), style: theme.textTheme.bodyMedium?.copyWith(color: onColor)),
                ]),
              ),
            ],
            if (s == AiModelState.downloading) ...[
              const SizedBox(height: 8),
              Text(l.packsKeepOpen, key: const ValueKey('ai_model_keep_open'), style: theme.textTheme.bodyMedium?.copyWith(color: onColor)),
            ],
            if (s == AiModelState.downloading && d.paused) ...[
              const SizedBox(height: 8),
              Text(l.packsPaused, key: const ValueKey('ai_model_paused'), style: theme.textTheme.bodySmall?.copyWith(color: onColor)),
            ],
            const SizedBox(height: 8),
            const Center(child: BrandProgress.long(key: ValueKey('ai_model_mascot'), size: 72)),
          ],
          if (s == AiModelState.failed && d.error != null && !lockedOut) ...[
            const SizedBox(height: 6),
            // the system's own text, verbatim (the owner's probe reads it off the phone)
            SelectableText(l.packsErrorDetail(d.error!), key: const ValueKey('ai_model_error'), style: theme.textTheme.bodySmall?.copyWith(color: onColor)),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: switch (s) {
              _ when lockedOut => const SizedBox.shrink(),
              AiModelState.notDownloaded =>
                FilledButton.icon(key: const ValueKey('ai_model_download'), onPressed: d.start, icon: const Icon(Icons.download), label: Text(l.packsDownload)),
              AiModelState.failed when d.failureKind == PackFailureKind.verify =>
                TextButton(key: const ValueKey('ai_model_delete_retry'), onPressed: _deleteAndRetry, child: Text(l.packsDeleteAndRetry)),
              AiModelState.failed => TextButton(key: const ValueKey('ai_model_retry'), onPressed: d.start, child: Text(l.packsTryAgain)),
              _ => const SizedBox.shrink(),
            },
          ),
        ]),
      ),
    );
  }
}

/// "AI reading is ready." once per pack version, in the app (no system notification unless opted in).
class PackReadyBanner extends StatelessWidget {
  const PackReadyBanner({super.key, required this.delivery});
  final PackDelivery delivery;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: delivery,
        builder: (context, _) {
          if (!delivery.readyNotice || delivery.aiState != AiModelState.ready) return const SizedBox.shrink();
          final l = AppLocalizations.of(context)!;
          final theme = Theme.of(context);
          return Card(
            key: const ValueKey('ai_model_ready_notice'),
            color: theme.colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(children: [
                Icon(Icons.check_circle_outline, color: theme.colorScheme.onPrimaryContainer),
                const SizedBox(width: 12),
                Expanded(child: Text(l.packsReady, style: TextStyle(color: theme.colorScheme.onPrimaryContainer))),
                TextButton(key: const ValueKey('ai_model_ready_ok'), onPressed: () => unawaited(delivery.dismissReady()), child: Text(l.packsReadyOk)),
              ]),
            ),
          );
        },
      );
}

/// The pack-probe diagnostics line (milestone 1): read-only, selectable, and a Copy button. Diagnostics only.
class PackDiagnosticsTile extends StatelessWidget {
  const PackDiagnosticsTile({super.key, required this.delivery, this.subscription});
  final PackDelivery delivery;

  /// The pack-probe build only (Settings passes it when CHOBO_PACK_PROBE is on): the subscription's plain state,
  /// product id and last check time, appended to the line (on screen and in Copy diagnostics).
  final SubscriptionController? subscription;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([delivery, ?subscription]),
        builder: (context, _) {
          final l = AppLocalizations.of(context)!;
          final sub = subscription;
          final line = sub == null ? delivery.diag.line() : '${delivery.diag.line()} | ${sub.diagnosticsLine()}';
          return Padding(
            key: const ValueKey('pack_diagnostics'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.packsDiagTitle, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              SelectableText(line, key: const ValueKey('pack_diagnostics_line'), style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const ValueKey('pack_diagnostics_copy'),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: line));
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.packsDiagCopied)));
                  },
                  icon: const Icon(Icons.copy),
                  label: Text(l.packsDiagCopy),
                ),
              ),
            ]),
          );
        },
      );
}
