import 'package:material_ui/material_ui.dart';

import '../../app/storage_full.dart';
import '../../l10n/app_localizations.dart';
import '../../store/book_store.dart' show isoLocal;
import 'ledger_source.dart';

/// Keep / Drop for a held possible duplicate (chobo_ledger_decide). Returns true if the core accepted.
/// Never silent: the result is shown in a snackbar.
Future<bool> decideDuplicate(BuildContext context, LedgerSource source, String key, bool keep, VoidCallback changed) async {
  final l = AppLocalizations.of(context)!;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await source.decide({'key': key, 'decision': keep ? 'keep' : 'delete', 'at': isoLocal(DateTime.now())});
    changed();
    messenger.showSnackBar(SnackBar(content: Text(keep ? l.bookKeptSnack : l.bookDroppedSnack)));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookActionFailed))));
    return false;
  }
}

class KeepDropButtons extends StatelessWidget {
  const KeepDropButtons({super.key, required this.onKeep, required this.onDrop});
  final VoidCallback onKeep;
  final VoidCallback onDrop;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    const size = Size(64, 48);
    return Wrap(spacing: 8, children: [
      FilledButton.tonal(style: FilledButton.styleFrom(minimumSize: size), onPressed: onKeep, child: Text(l.bookKeep)),
      OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: size), onPressed: onDrop, child: Text(l.bookDrop)),
    ]);
  }
}
