// Scan tab (step 2): shoot -> wait -> review -> save. Photos (multi-shot "Take another?", or chosen) go
// straight into the queue, which runs in the background one receipt at a time while the user keeps
// shooting. "Processing (n)" shows the current stage (OCR -> Reading -> Checking) with the elapsed time
// and Cancel; finished receipts land in "To review (n)" and open the review screen (or "not a receipt").
// Cancelled / failed ones offer Process again / Discard. Below, the receipts of earlier sessions.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_model.dart';
import '../../app/app_scope.dart' show AppServices;
import '../../app/save_guard.dart';
import '../../app/storage_full.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/display_names.dart';
import '../../ui/format.dart';
import '../../ui/correction_page.dart';
import '../../ui/brand.dart';
import '../../ui/brand_progress.dart';
import '../../ui/result_page.dart';
import 'image_source.dart';
import 'not_receipt_page.dart';
import '../../app/plain_error.dart';
import '../../app/model_delivery.dart' show ModelDeliveryKind, PackHost, kModelDeliveryKind;
import '../../app/packs/pack_delivery.dart';
import '../packs/ai_model_card.dart';

/// The "To review" outcome of a book answer: added (or kept) is saved, anything else not saved.
String savedOutcome(Map<Object?, Object?> r) => r['outcome'] == 'added' || r['decision'] == 'keep' ? 'saved' : 'not_saved';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, required this.scan, required this.source, this.onOpenSettings, this.deliveryKind = kModelDeliveryKind});

  /// Packs builds: the AI model card (download, progress, check, failure) and the ready notice replace the plain
  /// no-AI line while the model is not on this iPhone; scanning without AI keeps working meanwhile.
  final ModelDeliveryKind deliveryKind;
  final ScanServices scan;
  final ImageSource source;

  /// Switches to the Settings tab (where the model file's place is explained).
  final VoidCallback? onOpenSettings;
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  /// The pack delivery in a packs build (null otherwise, and for a fake without packs).
  PackDelivery? get _packs {
    final sc = scan;
    if (widget.deliveryKind != ModelDeliveryKind.packs || sc is! PackHost) return null;
    final d = (sc as PackHost).packDelivery;
    return d is PackDelivery ? d : null;
  }

  bool preparing = false;
  Timer? ticker;

  ScanServices get scan => widget.scan;

  @override
  void initState() {
    super.initState();
    scan.addListener(_onChange);
  }

  @override
  void dispose() {
    scan.removeListener(_onChange);
    ticker?.cancel();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    final running = scan.busy || preparing || scan.modelLoading;
    if (running && ticker == null) {
      ticker = Timer.periodic(const Duration(milliseconds: 200), (_) => mounted ? setState(() {}) : null);
    } else if (!running) {
      ticker?.cancel();
      ticker = null;
    }
    setState(() {});
  }

  /// Adding photos never waits for the queue: only a blocker or a model load in progress stops it.
  bool get _canStart => !preparing && !scan.modelLoading && scan.scanBlocker == null;

  Future<void> _take() async {
    final l = AppLocalizations.of(context)!;
    final paths = <String>[];
    try {
      while (true) {
        final p = await widget.source.capture();
        if (p.isEmpty || !mounted) break;
        paths.addAll(p);
        final again = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(l.scanTakeAnotherTitle),
            content: Text(l.scanTakeAnotherBody(paths.length)),
            actions: [
              TextButton(key: const ValueKey('scan_done'), onPressed: () => Navigator.of(c).pop(false), child: Text(l.scanTakeAnotherNo)),
              FilledButton(key: const ValueKey('scan_another'), onPressed: () => Navigator.of(c).pop(true), child: Text(l.scanTakeAnotherYes)),
            ],
          ),
        );
        if (again != true) break;
      }
    } catch (e) {
      _snack(failText(l, e, l.scanPickFailed));
    }
    if (paths.isNotEmpty) await _run(paths);
  }

  Future<void> _choose() async {
    List<String> paths = const [];
    try {
      paths = await widget.source.choose();
    } catch (e) {
      if (mounted) _snack(failText(AppLocalizations.of(context)!, e, AppLocalizations.of(context)!.scanPickFailed));
    }
    if (paths.isNotEmpty) await _run(paths);
  }

  /// Loads the model first if needed (waits for a running auto-load); false (and a message) if it fails.
  Future<bool> _ensureModel() async {
    if (scan.modelLoaded || !scan.aiAvailable) return true; // no-AI mode: OCR and the code fill only
    setState(() => preparing = true);
    _onChange();
    try {
      await scan.ensureModelLoaded();
      return true;
    } catch (e) {
      logRaw('model load', e);
      if (mounted) {
        final l = AppLocalizations.of(context)!;
        _snack(e is ModelUnavailable && e.kind == 'missing' ? l.scanModelMissing : l.scanModelFailed(plainReason(l, e)));
      }
      return false;
    } finally {
      if (mounted) setState(() => preparing = false);
      _onChange();
    }
  }

  /// Runs [f] in the background; a failure (e.g. the phone is out of storage) is told, never unhandled.
  void _background(Future<void> f) => unawaited(f.catchError((Object e) {
        if (mounted) _snack(failText(AppLocalizations.of(context)!, e, AppLocalizations.of(context)!.bookActionFailed));
      }));

  /// Queues the photos and returns at once (the queue runs in the background).
  Future<void> _run(List<String> paths) async {
    if (!await _ensureModel()) return;
    _background(scan.processPaths(paths));
  }

  Future<void> _resume(Interrupted r) async {
    if (!await _ensureModel()) return;
    _background(scan.resume(r));
  }

  Future<void> _retry(Processed it) async {
    if (!await _ensureModel()) return;
    _background(scan.retry(it));
  }

  /// Retake from the review / not-a-receipt screen: close it, take one photo, queue it in place of [it].
  Future<void> _retake(BuildContext pageContext, Processed it) async {
    Navigator.of(pageContext).pop();
    List<String> p = const [];
    try {
      p = await widget.source.capture();
    } catch (e) {
      if (mounted) _snack(failText(AppLocalizations.of(context)!, e, AppLocalizations.of(context)!.scanPickFailed));
    }
    if (p.isEmpty || !mounted || !await _ensureModel()) return;
    _background(scan.retake(it, p.first));
  }

  /// Opens a finished receipt: the review screen, "not a receipt", or (errors, history) the read-only page.
  Future<void> _open(Processed it) async {
    final nav = Navigator.of(context);
    // a saved receipt opens read only, without review marks (save means the owner accepted it)
    if (it.history || it.result == null || it.status == 'error' || savedReceipt(it)) {
      await nav.push(MaterialPageRoute<Object?>(builder: (_) => ResultPage(item: it)));
      return;
    }
    if (it.status == 'not_receipt') {
      final r = await nav.push<String>(MaterialPageRoute(
          builder: (c) => NotReceiptPage(item: it, onRetake: () => _retake(c, it), onManualSaved: () => scan.markReviewed(it, 'manual'))));
      if (r == NotReceiptPage.discarded) await scan.markReviewed(it, 'discarded');
      return;
    }
    final cats = _review?.categoryChoices;
    final rs = _review?.receiptStore;
    final r = await nav.push<Object?>(MaterialPageRoute(
        builder: (c) => CorrectionPage(
            item: it,
            categories: cats,
            ledger: rs?.ledger,
            storeOp: rs?.op,
            onRetake: () => _retake(c, it),
            // cleared inside the save itself (a subscription lapse mid-save must not leave it in "To review")
            onSaved: (res) => scan.markReviewed(it, savedOutcome(res)))));
    if (r is! Map) return; // back without a choice, or Retake (handled there)
    if (it.reviewed != null) return; // the save already cleared it
    if (r['deleted'] == true) return; // Delete: the scan and its folder are gone
    if (r['discarded'] == true) {
      await scan.markReviewed(it, 'discarded');
    } else if (!r.containsKey('error')) {
      // the book answered (added, same receipt, or a duplicate decision): it leaves "To review"
      await scan.markReviewed(it, savedOutcome(r));
    }
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  ReviewServices? get _review => scan is ReviewServices ? scan as ReviewServices : null;
  bool approving = false;

  /// "Approve green" / "Approve all": saves through the review screen's save path; "n saved" + Undo.
  Future<void> _approve({required bool all}) async {
    final rv = _review;
    if (rv == null || approving) return;
    final l = AppLocalizations.of(context)!;
    final list = rv.approvable(all: all);
    if (list.isEmpty) return;
    final questioned = list.where((i) => i.status != 'accept').length;
    if (all && questioned > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          key: const ValueKey('approve_all_dialog'),
          title: Text(l.scanApproveAllTitle),
          content: Text(l.scanApproveAllBody(questioned)),
          actions: [
            TextButton(key: const ValueKey('approve_all_cancel'), onPressed: () => Navigator.of(c).pop(false), child: Text(l.scanApproveCancel)),
            FilledButton(key: const ValueKey('approve_all_ok'), onPressed: () => Navigator.of(c).pop(true), child: Text(l.scanApproveConfirm)),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => approving = true);
    BulkApproval a;
    try {
      a = await saveGuard.run(() => rv.approve(all: all)); // runs to completion before a subscription lock
    } catch (e) {
      if (mounted) _snack(l.scanApproveNoBook);
      return;
    } finally {
      if (mounted) setState(() => approving = false);
    }
    if (!mounted) return;
    final text = l.scanApprovedSaved(a.saved.length);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      key: const ValueKey('approved_snack'),
      content: Text(text),
      duration: const Duration(seconds: 12),
      action: a.saved.isEmpty
          ? null
          : SnackBarAction(
              key: const ValueKey('approve_undo'),
              label: l.scanApproveUndo,
              onPressed: () async {
                await rv.undoApproval(a);
                if (mounted) _snack(l.scanApproveUndone);
              },
            ),
    ));
  }

  Future<void> _pickCategory(Processed it) async {
    final rv = _review;
    if (rv == null) return;
    final l = AppLocalizations.of(context)!;
    final current = rv.categoryOf(it);
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            ListTile(title: Text(l.scanCategory, style: Theme.of(c).textTheme.titleMedium)),
            for (final (id, label) in displayCategories(l, rv.categoryChoices))
              ListTile(
                key: ValueKey('pick_cat_$id'),
                title: Text(label),
                trailing: id == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(c).pop(id),
              ),
          ]),
        ),
      ),
    );
    if (v != null) rv.setCategory(it, v);
  }

  String _stageText(AppLocalizations l, Processed it) => switch (it.stage) {
        ProcessStage.queued => l.scanStageQueued,
        ProcessStage.reading => l.scanStageReading,
        ProcessStage.understanding => it.waitingForChat ? l.scanWaitingForChat : l.scanStageUnderstanding,
        ProcessStage.checking => l.scanStageChecking,
        ProcessStage.done => switch (it.status) {
            'ask' when it.result?['too_long'] == true => l.scanStageTooLong,
            'ask' when it.result?['no_ai'] == true => l.scanStageNoAi,
            'accept' => l.scanStageAccept,
            'ask' => l.scanStageAsk,
            'not_receipt' => l.scanStageNotReceipt,
            'cancelled' => l.scanStageCancelled,
            _ => l.scanStageError,
          },
      };

  String _secs(int ms) => (ms / 1000).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final blocker = scan.scanBlocker;
    final active = scan.items.where((i) => !i.finished && !i.history).toList().reversed.toList(); // oldest first
    final current = active.where((i) => i.stage != ProcessStage.queued).firstOrNull;
    final toReview = scan.items.where((i) => i.finished && !i.history && i.reviewed == null).toList();
    return Scaffold(
      appBar: AppBar(title: Text(l.scanTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (blocker != null)
            Card(
              key: const ValueKey('scan_blocker'),
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    switch (blocker) { 'ocr' => l.scanNotReadyOcr, 'missing' => l.scanModelMissing, _ => l.scanNotReadyCore },
                    style: TextStyle(color: theme.colorScheme.onErrorContainer),
                  ),
                  if (blocker == 'missing' && widget.onOpenSettings != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(key: const ValueKey('open_settings'), onPressed: widget.onOpenSettings, child: Text(l.scanOpenSettings)),
                    ),
                ]),
              ),
            ),
          if (_packs case final d?) PackReadyBanner(delivery: d),
          if (blocker == null && !scan.aiAvailable && _packs != null && _packs!.aiState != AiModelState.ready && _packs!.aiState != AiModelState.gated)
            AiModelCard(delivery: _packs!, onDelete: scan is AppModel ? (scan as AppModel).deleteModelFiles : null)
          else if (blocker == null && !scan.aiAvailable)
            // no-AI mode: visible, never blocking (photos are still read; the user types the rest)
            Card(
              key: const ValueKey('scan_no_ai'),
              color: theme.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.info_outline, color: theme.colorScheme.onSecondaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                          switch (scan is AppServices ? (scan as AppServices).modelBlock : null) {
                            // too small only on a KNOWN reading below the floor (never while the reading is unknown)
                            'device' when (scan as AppServices).belowMemoryFloor && (scan.modelEnabled || !scan.modelPresent) => l.modelDeviceTooSmall,
                            'failed' when scan.modelEnabled && scan.modelPresent => l.modelLoadFailed,
                            _ => scan.modelPresent ? l.scanNoAiOff : l.scanNoAiMissing,
                          },
                          key: const ValueKey('scan_no_ai_text'),
                          style: TextStyle(color: theme.colorScheme.onSecondaryContainer)),
                    ),
                  ]),
                  if (widget.onOpenSettings != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(key: const ValueKey('no_ai_settings'), onPressed: widget.onOpenSettings, child: Text(l.chatOpenModelSettings)),
                    ),
                ]),
              ),
            ),
          if (scan.modelLoading && !preparing)
            Card(
              key: const ValueKey('model_loading'),
              elevation: 0,
              color: theme.colorScheme.surfaceContainerLow,
              // the normal card outline (as Summary's cards), not the default dark edge
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16), side: BorderSide(color: theme.colorScheme.outlineVariant)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                // a long wait: the mascot, unless the reading card below already shows it
                child: Column(children: [
                  if (current == null) const BrandProgress.long(key: ValueKey('model_loading_mascot')),
                  Row(children: [
                  if (current != null) ...[const BrandProgress.short(size: 24), const SizedBox(width: 16)],
                  Expanded(child: Text(l.scanModelLoading, style: theme.textTheme.titleMedium)),
                  if (scan.modelLoadStarted != null)
                    Text(l.scanElapsed(_secs(DateTime.now().difference(scan.modelLoadStarted!).inMilliseconds)),
                        style: amountStyle(context, base: theme.textTheme.titleMedium)),
                  ]),
                ]),
              ),
            ),
          for (final r in scan.interrupted)
            Card(
              key: ValueKey('interrupted_${r.imagePath}'),
              color: theme.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.scanInterruptedTitle, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSecondaryContainer)),
                  const SizedBox(height: 4),
                  Text(l.scanInterruptedBody(Brand.nameOf(context), r.sourceName ?? r.imagePath.split('/').last),
                      style: TextStyle(color: theme.colorScheme.onSecondaryContainer)),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TextButton(key: const ValueKey('interrupted_dismiss'), onPressed: scan.busy ? null : () => scan.dismiss(r), child: Text(l.scanDismiss)),
                    FilledButton.tonal(
                      key: const ValueKey('interrupted_process'),
                      onPressed: _canStart ? () => _resume(r) : null,
                      child: Text(l.scanProcessAgain),
                    ),
                  ]),
                ]),
              ),
            ),
          if (scan.gpuFallback)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(l.shellGpuFallback, key: const ValueKey('gpu_fallback'), style: theme.textTheme.bodySmall),
            ),
          const SizedBox(height: 8),
          SizedBox(
            height: 56,
            child: FilledButton.icon(
              key: const ValueKey('take_photo'),
              onPressed: _canStart ? _take : null,
              icon: const Icon(Icons.photo_camera),
              label: Text(l.scanTakePhoto),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 56,
            child: OutlinedButton.icon(
              key: const ValueKey('pick'),
              onPressed: _canStart ? _choose : null,
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(l.scanChoosePhotos),
            ),
          ),
          if (preparing && active.isEmpty) ...[
            const SizedBox(height: 16),
            Card(
              key: const ValueKey('scan_progress'),
              elevation: 0,
              color: theme.colorScheme.surfaceContainerLow,
              // the normal card outline (as Summary's cards), not the default dark edge
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16), side: BorderSide(color: theme.colorScheme.outlineVariant)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(children: [
                  const BrandProgress.short(size: 24),
                  const SizedBox(width: 16),
                  Expanded(child: Text(l.scanStagePreparing, key: const ValueKey('scan_stage'), style: theme.textTheme.titleMedium)),
                ]),
              ),
            ),
          ],
          if (active.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(l.scanProcessing(active.length), key: const ValueKey('scan_processing'), style: theme.textTheme.titleSmall),
            Card(
              key: const ValueKey('scan_progress'),
              elevation: 0,
              color: theme.colorScheme.surfaceContainerLow,
              // the normal card outline (as Summary's cards), not the default dark edge
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16), side: BorderSide(color: theme.colorScheme.outlineVariant)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (current != null) ...[
                    // reading a receipt: a long wait with nothing else to look at
                    const Center(child: BrandProgress.long(key: ValueKey('scan_reading_mascot'))),
                    Row(children: [
                      Expanded(child: Text(_stageText(l, current), key: const ValueKey('scan_stage'), style: theme.textTheme.titleMedium)),
                      Text(l.scanElapsed(_secs(current.watch.elapsedMilliseconds)),
                          key: const ValueKey('scan_elapsed'), style: amountStyle(context, base: theme.textTheme.titleMedium)),
                      TextButton(
                        key: const ValueKey('cancel'),
                        onPressed: current.cancelRequested ? null : () => scan.cancelItem(current),
                        child: Text(l.scanCancel),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                  for (final q in active.where((i) => !identical(i, current)))
                    ListTile(
                      key: ValueKey('queued_${q.imagePath}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.hourglass_top),
                      title: Text(l.scanStageQueued),
                      subtitle: Text(q.imagePath.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: IconButton(
                        key: ValueKey('queued_cancel_${q.imagePath}'),
                        tooltip: l.scanCancel,
                        icon: const Icon(Icons.close),
                        onPressed: () => scan.cancelItem(q),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Text(l.scanQueuedNote, style: theme.textTheme.bodySmall),
                  ),
                ]),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (scan.items.isEmpty && scan.history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(l.scanEmpty, key: const ValueKey('scan_empty'), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            )
          else ...[
            if (toReview.isNotEmpty) ...[
              Text(l.scanToReview(toReview.length), key: const ValueKey('scan_to_review'), style: theme.textTheme.titleSmall),
              if (_review != null) _approveBar(l),
              for (final it in toReview) _tile(context, l, it),
            ],
            if (scan.history.isNotEmpty) ...[
              if (toReview.isNotEmpty) const SizedBox(height: 16),
              Text(l.scanHistory, key: const ValueKey('scan_history'), style: theme.textTheme.titleSmall),
              for (final it in scan.history) _tile(context, l, it),
            ],
          ],
        ],
      ),
    );
  }

  /// The two bulk actions with their counts, always above the list.
  Widget _approveBar(AppLocalizations l) {
    final rv = _review!;
    final green = rv.approvable(all: false).length, all = rv.approvable(all: true).length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(
          key: const ValueKey('approve_green'),
          onPressed: green == 0 || approving ? null : () => _approve(all: false),
          icon: const Icon(Icons.check_circle),
          label: Text(l.scanApproveGreen(green)),
        ),
        OutlinedButton.icon(
          key: const ValueKey('approve_all'),
          onPressed: all == 0 || approving ? null : () => _approve(all: true),
          icon: const Icon(Icons.done_all),
          label: Text(l.scanApproveAll(all)),
        ),
      ]),
    );
  }

  /// `<root>/dataset/20261211T093000Z-<sha8>` -> that time (local), or null.
  static DateTime? _folderTime(String? dir) {
    final m = RegExp(r'(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z-[0-9a-f]+$').firstMatch(dir ?? '');
    if (m == null) return null;
    final v = [for (var i = 1; i <= 6; i++) int.parse(m[i]!)];
    return DateTime.utc(v[0], v[1], v[2], v[3], v[4], v[5]).toLocal();
  }

  String _catLabel(Processed it) {
    final rv = _review!;
    final id = rv.categoryOf(it);
    return displayCategories(AppLocalizations.of(context), rv.categoryChoices).firstWhere((c) => c.$1 == id, orElse: () => (id, id)).$2;
  }

  Widget _tile(BuildContext context, AppLocalizations l, Processed it) {
    final theme = Theme.of(context);
    final receipt = (it.result?['receipt'] as Map?) ?? const {};
    final shop = '${receipt['merchant'] ?? receipt['store'] ?? ''}'.trim();
    final total = receipt['total'];
    final (icon, color) = switch (it.status) {
      'accept' => (Icons.check_circle, theme.colorScheme.primary),
      'ask' => (Icons.help, theme.colorScheme.tertiary),
      'error' => (Icons.error, theme.colorScheme.error),
      'cancelled' => (Icons.cancel_outlined, theme.colorScheme.outline),
      'not_receipt' => (Icons.receipt_long_outlined, theme.colorScheme.secondary),
      _ => (Icons.hourglass_top, theme.colorScheme.outline),
    };
    final date = it.result?['date_iso'] as String?;
    // history: the folder's UTC time (meta.json processed_at_utc is in the folder name too)
    final when = it.history ? _folderTime(it.datasetDir) : null;
    final stuck = !it.history && (it.status == 'cancelled' || it.status == 'error');
    final reviewable = !it.history && it.reviewed == null && (it.status == 'accept' || it.status == 'ask') && it.result != null;
    final tile = ListTile(
      key: ValueKey(it.history ? 'history_${it.datasetDir}' : 'item_${it.imagePath}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(shop.isEmpty ? (it.status == 'not_receipt' ? it.imagePath.split('/').last : l.scanUnknownShop) : shop,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text([
          [_stageText(l, it), if (date != null) localDate(context, date)].join(' · '),
          if (when != null) l.scanHistoryProcessed(MaterialLocalizations.of(context).formatShortDate(when)),
          if (it.pausedDuringExtract) l.scanPausedNote,
          // why it failed, in plain words (the raw text stays in meta.json and the log)
          if (!it.history && it.status == 'error' && it.error != null) plainFailure(l, it.error),
        ].join('\n')),
        // the main category: one tap opens the picker (the receipt is not opened)
        if (reviewable && _review != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ActionChip(
              key: ValueKey('cat_${it.imagePath}'),
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.sell_outlined, size: 18),
              label: Text(_catLabel(it)),
              tooltip: l.scanCategory,
              onPressed: () => _pickCategory(it),
            ),
          ),
      ]),
      trailing: total is num ? Text(yen(total), style: amountStyle(context, base: theme.textTheme.titleMedium)) : null,
      onTap: it.finished && (it.result != null || it.error != null) ? () => _open(it) : null,
    );
    if (!stuck) return tile;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      tile,
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        TextButton(
            key: ValueKey('discard_${it.imagePath}'), onPressed: () => scan.markReviewed(it, 'discarded'), child: Text(l.scanDiscardItem)),
        FilledButton.tonal(
            key: ValueKey('retry_${it.imagePath}'), onPressed: _canStart ? () => _retry(it) : null, child: Text(l.scanRetry)),
      ]),
    ]);
  }
}
