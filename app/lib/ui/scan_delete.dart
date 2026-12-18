// Delete for one scan (Scan history result page, review screen): a confirm in plain words, the linked book
// row question (default yes), then AppModel.deleteScan; a snack bar with Undo for the book row (the photo
// deletion itself cannot be undone and the dialog says so).
import 'package:material_ui/material_ui.dart';

import '../app/app_model.dart' show Processed, ScanDeleteServices;
import '../app/app_scope.dart';
import '../app/model_files.dart' show ScanLink;
import '../app/storage_full.dart';
import '../l10n/app_localizations.dart';
import 'format.dart';

/// The scan Delete service of the app in scope, or null (tests without it, the data set off).
ScanDeleteServices? scanDeleteOf(BuildContext context, Processed it) {
  final s = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
  return s is ScanDeleteServices && it.datasetDir != null ? s as ScanDeleteServices : null;
}

/// Asks, deletes, and shows the result (with Undo for a removed book row). True when the scan was deleted
/// (the caller closes its page).
Future<bool> confirmAndDeleteScan(BuildContext context, ScanDeleteServices svc, Processed it) async {
  final l = AppLocalizations.of(context)!;
  final messenger = ScaffoldMessenger.of(context);
  if (!it.finished) {
    messenger.showSnackBar(SnackBar(content: Text(l.scanDeleteBusy)));
    return false;
  }
  final link = await svc.scanLink(it);
  if (!context.mounted) return false;
  final removeRow = await showDialog<bool>(context: context, builder: (c) => _DeleteScanDialog(link: link));
  if (removeRow == null) return false;
  try {
    final r = await svc.deleteScan(it, link: link, removeRow: removeRow);
    messenger.showSnackBar(SnackBar(
      content: Text(r.rowDeleted ? l.scanDeletedWithRow : l.scanDeleted),
      duration: const Duration(seconds: 8),
      action: r.rowDeleted
          ? SnackBarAction(
              key: const ValueKey('scan_delete_undo'),
              label: l.bookUndo,
              onPressed: () async {
                try {
                  await svc.undoRowDelete();
                  messenger.showSnackBar(SnackBar(content: Text(l.scanUndoneRow)));
                } catch (e) {
                  messenger.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookUndoFailed))));
                }
              })
          : null,
    ));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookActionFailed))));
    return false;
  }
}

/// Pops null (cancel) or whether the book row goes too.
class _DeleteScanDialog extends StatefulWidget {
  const _DeleteScanDialog({required this.link});
  final ScanLink link;
  @override
  State<_DeleteScanDialog> createState() => _DeleteScanDialogState();
}

class _DeleteScanDialogState extends State<_DeleteScanDialog> {
  bool alsoRow = true;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final k = widget.link;
    return AlertDialog(
      key: const ValueKey('scan_delete_dialog'),
      title: Text(l.scanDeleteTitle),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l.scanDeleteBody),
          if (k.linked) ...[
            const SizedBox(height: 12),
            Text(l.scanDeleteLinked(k.store ?? '', yen(k.amount), k.date == null ? '' : localDate(context, k.date!)), key: const ValueKey('scan_delete_linked')),
            CheckboxListTile(
              key: const ValueKey('scan_delete_row'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: alsoRow,
              onChanged: (v) => setState(() => alsoRow = v ?? false),
              title: Text(l.scanDeleteAlsoRow),
              subtitle: Text(l.scanDeleteAlsoRowNote),
            ),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        FilledButton(
          key: const ValueKey('scan_delete_confirm'),
          style: FilledButton.styleFrom(backgroundColor: t.colorScheme.error, foregroundColor: t.colorScheme.onError),
          onPressed: () => Navigator.pop(context, k.linked && alsoRow),
          child: Text(l.scanDelete),
        ),
      ],
    );
  }
}

/// The Delete button of a scan page.
class ScanDeleteButton extends StatelessWidget {
  const ScanDeleteButton({super.key, required this.item, this.onDeleted});
  final Processed item;

  /// After a delete (default: close the page with `{'deleted': true}`).
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final svc = scanDeleteOf(context, item);
    if (svc == null) return const SizedBox.shrink();
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextButton.icon(
        key: const ValueKey('scan_delete'),
        style: TextButton.styleFrom(foregroundColor: t.colorScheme.error, minimumSize: const Size(0, 48)),
        onPressed: () async {
          if (await confirmAndDeleteScan(context, svc, item) && context.mounted) {
            onDeleted != null ? onDeleted!() : Navigator.of(context).pop(const {'deleted': true});
          }
        },
        icon: const Icon(Icons.delete_forever_outlined),
        label: Text(AppLocalizations.of(context)!.scanDelete),
      ),
    );
  }
}
