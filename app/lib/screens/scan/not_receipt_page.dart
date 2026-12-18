// "This does not look like a receipt": the code gate (receipt_gate.dart) stopped the photo after OCR,
// before any model call. Retake, Enter manually (the Book tab's manual entry form) or Discard.
import 'package:material_ui/material_ui.dart';

import '../../app/app_model.dart' show Processed;
import '../../app/app_scope.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/result_page.dart' show DebugStrip;
import '../book/ledger_source.dart';
import '../book/manual_entry_page.dart';

/// The gate's reason (result.json `not_receipt.reason`) in words.
String notReceiptWhy(AppLocalizations l, String? reason) => switch (reason) {
      'too_few_lines' => l.notReceiptTooFewLines,
      'no_amount' => l.notReceiptNoAmount,
      _ => l.notReceiptNoTotal,
    };

class NotReceiptPage extends StatelessWidget {
  const NotReceiptPage({super.key, required this.item, this.onRetake, this.onManualSaved});
  final Processed item;
  final VoidCallback? onRetake;

  /// A manual entry was saved from here (the Scan tab then marks the photo done).
  final VoidCallback? onManualSaved;

  /// Pops this page with this value on Discard.
  static const discarded = 'discarded';

  Future<void> _manual(BuildContext context) async {
    final services = AppScope.of(context);
    final book = services.book;
    final l = AppLocalizations.of(context)!;
    if (book == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.notReceiptNoBook)));
      return;
    }
    final src = BookLedgerSource(book);
    final setup = await src.setup();
    if (!context.mounted) return;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        fullscreenDialog: true, builder: (_) => ManualEntryPage(source: src, setup: setup.display(l), services: services, rows: const [])));
    if (saved == true && context.mounted) {
      onManualSaved?.call();
      Navigator.of(context).pop('manual');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final developer = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier?.developer;
    final gate = (item.result?['not_receipt'] as Map?) ?? const {};
    return Scaffold(
      appBar: AppBar(title: Text(l.scanStageNotReceipt)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Card(
            key: const ValueKey('not_receipt'),
            color: theme.colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.receipt_long_outlined, color: theme.colorScheme.onSecondaryContainer),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(l.notReceiptTitle,
                          style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSecondaryContainer))),
                ]),
                const SizedBox(height: 8),
                Text(l.notReceiptBody(notReceiptWhy(l, gate['reason'] as String?)),
                    key: const ValueKey('not_receipt_body'), style: TextStyle(color: theme.colorScheme.onSecondaryContainer)),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          if (onRetake != null) ...[
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                key: const ValueKey('retake'),
                onPressed: onRetake,
                icon: const Icon(Icons.photo_camera),
                label: Text(l.reviewRetake),
              ),
            ),
            const SizedBox(height: 8),
          ],
          SizedBox(
            height: 52,
            child: OutlinedButton.icon(
              key: const ValueKey('manual'),
              onPressed: () => _manual(context),
              icon: const Icon(Icons.edit_note),
              label: Text(l.notReceiptManual),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('discard'),
            onPressed: () => Navigator.of(context).pop(discarded),
            child: Text(l.correctionDiscard),
          ),
          if (developer != null)
            ValueListenableBuilder<bool>(
              valueListenable: developer,
              builder: (context, on, _) => on ? DebugStrip(item: item) : const SizedBox.shrink(),
            ),
        ],
      ),
    );
  }
}
