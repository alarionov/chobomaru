// The monthly budget of one category: a small sheet (Summary > Budget, a category row or its budget cell;
// Settings > Categories). The amount applies from [month] on (core `setup {budgets:[{category, monthly,
// from}]}`, `from` = that month; earlier months keep theirs). Save / Clear / Close; after Save or Clear a snack
// bar offers Undo (the core's undo: one step). Clear = no budget from that month (lib/store/category_store.dart
// clearBudget, the pass15f contract; never 0, which is a real budget). Refusals are plain sentences in the
// sheet: a fixed-cost category (`fixed_category`) points to Summary > Fixed; a core that cannot clear yet says so
// and leaves the budget as it was.
import 'package:material_ui/material_ui.dart';

import '../../app/plain_error.dart' show logRaw;
import '../../l10n/app_localizations.dart';
import '../../store/category_store.dart';
import '../../ui/amount_field.dart';
import '../../ui/format.dart';

/// Opens the sheet; [onChanged] runs after a change and after its Undo (the Summary and the page reload).
Future<void> openBudgetSheet(
  BuildContext context, {
  required CategoryStore store,
  required String category,
  required String name,
  required DateTime month,
  required int? current,
  required VoidCallback onChanged,
  DateTime Function() clock = DateTime.now,
}) async {
  final l = AppLocalizations.of(context)!;
  final messenger = ScaffoldMessenger.of(context);
  final done = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (c) => BudgetSheet(store: store, category: category, name: name, month: month, current: current, clock: clock),
  );
  if (done == null) return;
  onChanged();
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Text(done == 'cleared' ? l.budgetCleared : l.budgetSaved),
    action: SnackBarAction(
      key: const Key('budget-undo'),
      label: l.catUndo,
      onPressed: () async {
        try {
          await store.undo();
          messenger.showSnackBar(SnackBar(content: Text(l.catUndone)));
        } catch (e) {
          logRaw('budget undo', e);
          messenger.showSnackBar(SnackBar(content: Text(l.catUndoFailed)));
        }
        onChanged();
      },
    ),
  ));
}

class BudgetSheet extends StatefulWidget {
  const BudgetSheet({super.key, required this.store, required this.category, required this.name, required this.month, required this.current, this.clock = DateTime.now});
  final CategoryStore store;
  final String category;
  final String name;
  final DateTime month;
  final int? current;
  final DateTime Function() clock;

  @override
  State<BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends State<BudgetSheet> {
  late final _amount = TextEditingController(text: widget.current == null ? '' : AmountFit.group(widget.current!));
  String? _problem;
  bool _working = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() change, String result) async {
    final l = AppLocalizations.of(context)!;
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      await change();
      if (mounted) Navigator.of(context).pop(result);
      return;
    } on BudgetClearUnavailable {
      _problem = l.budgetCantClear;
    } on CategoryRefused catch (e) {
      logRaw('budget', e);
      _problem = e.code == 'fixed_category' ? l.budgetFixed : l.catFailed;
    } catch (e) {
      logRaw('budget', e);
      _problem = l.catFailed;
    }
    if (mounted) setState(() => _working = false);
  }

  void _save() {
    final l = AppLocalizations.of(context)!;
    final v = AmountFit.parse(_amount.text)?.toInt();
    if (v == null) {
      setState(() => _problem = l.budgetErrAmount);
      return;
    }
    _run(() => widget.store.setBudget(widget.category, v, monthKey(widget.month), widget.clock()), 'saved');
  }

  void _clear() => _run(() => widget.store.clearBudget(widget.category, monthKey(widget.month), widget.clock()), 'cleared');

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final style = amountStyle(context, base: t.textTheme.bodyLarge);
    return Padding(
      key: const Key('budget-sheet'),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l.budgetSheetTitle(widget.name), style: t.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(l.budgetFrom(MaterialLocalizations.of(context).formatMonthYear(widget.month)), key: const Key('budget-from')),
          const SizedBox(height: 16),
          // never narrower than its digits: shrunk to fit, not cut (lib/ui/amount_field.dart)
          AmountFit(
            controller: _amount,
            style: style,
            fill: true,
            child: TextField(
              key: const ValueKey('budget-amount'),
              controller: _amount,
              enabled: !_working,
              style: style,
              decoration: InputDecoration(labelText: l.budgetAmount, prefixText: '¥ '),
              keyboardType: TextInputType.number,
              inputFormatters: [AmountFit.formatter()],
              onSubmitted: (_) => _save(),
            ),
          ),
          if (_problem != null) ...[
            const SizedBox(height: 12),
            Text(_problem!, key: const Key('budget-problem'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error)),
          ],
          const SizedBox(height: 16),
          Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            TextButton(
              key: const Key('budget-close'),
              style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l.budgetClose),
            ),
            if (widget.current != null)
              OutlinedButton(
                key: const Key('budget-clear'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: _working ? null : _clear,
                child: Text(l.budgetClear),
              ),
            FilledButton(
              key: const Key('budget-save'),
              style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: _working ? null : _save,
              child: Text(l.budgetSave),
            ),
          ]),
        ]),
      ),
    );
  }
}
