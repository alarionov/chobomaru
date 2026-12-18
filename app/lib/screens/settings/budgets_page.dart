// The Monthly Budgets screen (予算設定 / "Budgets", owner order v9): ONE screen, opened the same way from Summary >
// Budget ("Edit budgets" and the empty state's button), from Settings > Budgets and from Settings > Categories.
// Every variable category in the core's order, each with an amount field (AmountFit) and a Clear. A group (a
// category with children, e.g. 生活費) is a header with the live subtotal of its rows, not a field of its own, so
// the total never counts a budget twice; the group's own budget (a group can have rows of its own: core
// jev/docs/category-rules-contract.md §6) is the row "<group>（その他）" / "<group> (other)" under it (the entries filed on the group itself); the total of what is typed, live, at the top; fixed-cost categories are not
// listed (one sentence points to Summary > Fixed). Nothing is saved until Save: Save sends the changed categories in
// ONE `setup {budgets:[…]}` (one undo step; a snack bar offers Undo), each from [month] on (`from` = the month the
// Summary shows, or this month from Settings); an emptied field is `monthly: null`, no budget from that month (core
// pass15f, never 0: 0 is a real budget). Earlier months keep theirs (the core's effective-from-month). Leaving with
// unsaved changes asks first. Core calls: lib/store/category_store.dart.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/plain_error.dart' show logRaw;
import '../../l10n/app_localizations.dart';
import '../../store/category_store.dart';
import '../../ui/amount_field.dart';
import '../../ui/brand_progress.dart';
import '../../ui/display_names.dart';
import '../../ui/format.dart';

/// Opens the Budgets screen for budgets from [month] on. After a Save, [onChanged] runs (and again after its Undo)
/// and a snack bar offers Undo.
Future<void> openBudgetsPage(
  BuildContext context, {
  required CategoryStore store,
  required DateTime month,
  required VoidCallback onChanged,
  DateTime Function() clock = DateTime.now,
}) async {
  final l = AppLocalizations.of(context)!;
  final messenger = ScaffoldMessenger.of(context);
  final saved = await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(
    builder: (_) => BudgetsPage(store: store, month: DateTime(month.year, month.month), clock: clock),
  ));
  if (saved != true) return;
  onChanged();
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Text(l.budgetsSaved),
    action: SnackBarAction(
      key: const Key('budgets-undo'),
      label: l.catUndo,
      onPressed: () async {
        try {
          await store.undo();
          messenger.showSnackBar(SnackBar(content: Text(l.catUndone)));
        } catch (e) {
          logRaw('budgets undo', e);
          messenger.showSnackBar(SnackBar(content: Text(l.catUndoFailed)));
        }
        onChanged();
      },
    ),
  ));
}

class BudgetsPage extends StatefulWidget {
  const BudgetsPage({super.key, required this.store, required this.month, this.clock = DateTime.now});
  final CategoryStore store;

  /// The first month the budgets apply to.
  final DateTime month;
  final DateTime Function() clock;

  @override
  State<BudgetsPage> createState() => _BudgetsPageState();
}

class _BudgetsPageState extends State<BudgetsPage> {
  CategoryTree? _tree;
  bool _failed = false;
  bool _working = false;
  bool _saved = false;
  String? _problem;

  /// The variable categories (pre-order) and their depth.
  List<(CategoryEntry, int)> _rows = const [];

  /// The budget in force for [widget.month] when the screen read it (null: none).
  final _initial = <String, int?>{};
  final _fields = <String, TextEditingController>{};
  Listenable _any = const _Never();

  String get _from => monthKey(widget.month);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _failed = false;
      _tree = null;
    });
    try {
      final tree = await widget.store.categories();
      final budgets = await widget.store.budgets();
      if (!mounted) return;
      int depth(CategoryEntry c) {
        var d = 0;
        for (var p = c.parent; p != null && d < 20; p = tree.byId(p)?.parent) {
          d++;
        }
        return d;
      }

      for (final c in _fields.values) {
        c.dispose();
      }
      _fields.clear();
      _initial.clear();
      final rows = [for (final c in tree.live) if (!c.fixed) (c, depth(c))];
      for (final (c, _) in rows) {
        final b = budgetInForce(budgets, c.id, _from);
        _initial[c.id] = b;
        _fields[c.id] = TextEditingController(text: b == null ? '' : AmountFit.group(b));
      }
      setState(() {
        _tree = tree;
        _rows = rows;
        _any = Listenable.merge(_fields.values.toList());
      });
    } catch (e) {
      logRaw('budgets', e);
      if (mounted) setState(() => _failed = true);
    }
  }

  int? _value(String id) => AmountFit.parse(_fields[id]!.text)?.toInt();

  /// What Save sends: every category whose field differs from the budget in force (null = cleared).
  Map<String, int?> get _changes => {
        for (final id in _fields.keys)
          if (_value(id) != _initial[id]) id: _value(id),
      };

  bool get _dirty => _tree != null && _changes.isNotEmpty;

  int get _total => _fields.keys.fold(0, (s, id) => s + (_value(id) ?? 0));

  Future<void> _save() async {
    final l = AppLocalizations.of(context)!;
    final changes = _changes;
    if (changes.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      await widget.store.setBudgets(changes, _from, widget.clock());
      _saved = true;
      if (mounted) Navigator.of(context).pop(true);
      return;
    } on BudgetClearUnavailable {
      _problem = l.budgetCantClear;
    } on CategoryRefused catch (e) {
      logRaw('budgets save', e);
      _problem = e.code == 'fixed_category' ? l.budgetFixed : l.catFailed;
    } catch (e) {
      logRaw('budgets save', e);
      _problem = l.catFailed;
    }
    if (mounted) setState(() => _working = false);
  }

  /// Leaving with unsaved changes: Keep editing (default) or Discard.
  Future<void> _confirmLeave() async {
    final l = AppLocalizations.of(context)!;
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('budgets-discard-dialog'),
        title: Text(l.budgetsDiscardTitle),
        content: Text(l.budgetsDiscardBody),
        scrollable: true,
        actions: [
          TextButton(key: const Key('budgets-discard'), onPressed: () => Navigator.of(c).pop(true), child: Text(l.budgetsDiscard)),
          FilledButton(key: const Key('budgets-keep'), onPressed: () => Navigator.of(c).pop(false), child: Text(l.budgetsKeepEditing)),
        ],
      ),
    );
    if (discard == true && mounted) {
      _saved = true; // nothing to keep (Navigator.pop does not ask PopScope again)
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: _any,
      builder: (context, _) {
        final dirty = _dirty;
        return PopScope<bool>(
          canPop: !dirty || _saved,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !_working) _confirmLeave();
          },
          child: Scaffold(
            appBar: AppBar(
              title: Text(l.budgetsTitle),
              actions: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: _working
                      ? const Padding(padding: EdgeInsets.all(12), child: BrandProgress.short(size: 24))
                      : FilledButton(
                          key: const Key('budgets-save'),
                          style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
                          onPressed: dirty ? _save : null,
                          child: Text(l.budgetSave),
                        ),
                ),
              ],
            ),
            body: _body(l),
          ),
        );
      },
    );
  }

  Widget _body(AppLocalizations l) {
    final t = Theme.of(context);
    if (_failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(l.budgetsLoadFailed, key: const Key('budgets-failed'), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            FilledButton(key: const Key('budgets-retry'), onPressed: _load, child: Text(l.summaryRetry)),
          ]),
        ),
      );
    }
    if (_tree == null) return const Center(child: BrandProgress.short(key: Key('budgets-loading'), size: 24));
    final month = MaterialLocalizations.of(context).formatMonthYear(widget.month);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // the live total stays in sight while typing
      Material(
        color: t.colorScheme.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text(l.budgetsTotal, style: t.textTheme.titleMedium),
              Text(yen(_total), key: const Key('budgets-total'), style: amountStyle(context, base: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
            ],
          ),
        ),
      ),
      Expanded(
        child: ListView(
          key: const Key('budgets-list'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(bottom: 120),
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 0), child: Text(l.budgetFrom(month), key: const Key('budgets-from'))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(l.budgetsFixedNote, key: const Key('budgets-fixed-note'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(_problem!, key: const Key('budgets-problem'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error)),
              ),
            const SizedBox(height: 8),
            if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(l.budgetsNoCategories)),
            for (final (i, (c, depth)) in _rows.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
              if (_tree!.hasChildren(c.id)) ...[
                _groupHeader(c, depth),
                _row(l, c, depth + 1, last: false, groupOther: true),
              ] else
                _row(l, c, depth, last: i == _rows.length - 1),
            ],
          ],
        ),
      ),
    ]);
  }

  /// [id] and every category under it.
  Set<String> _members(String id) {
    final out = {id};
    for (var grew = true; grew;) {
      grew = false;
      for (final c in _tree!.live) {
        if (c.parent != null && out.contains(c.parent) && _fields.containsKey(c.id) && out.add(c.id)) grew = true;
      }
    }
    return out;
  }

  /// A group: its name and the live subtotal of its rows (its own and its categories'); no field.
  Widget _groupHeader(CategoryEntry c, int depth) {
    final t = Theme.of(context);
    final name = displayCategory(context, c.id, c.label);
    final sub = _members(c.id).fold<int>(0, (s, id) => s + (_value(id) ?? 0));
    return Padding(
      key: ValueKey('budgets-group-${c.id}'),
      padding: EdgeInsetsDirectional.fromSTEB(16.0 + 16 * depth, 14, 16, 4),
      child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, children: [
        Text(name, style: t.textTheme.titleSmall?.copyWith(color: t.colorScheme.primary)),
        Text(yen(sub), key: ValueKey('budgets-subtotal-${c.id}'), style: amountStyle(context, base: t.textTheme.titleSmall)),
      ]),
    );
  }

  Widget _row(AppLocalizations l, CategoryEntry c, int depth, {required bool last, bool groupOther = false}) {
    final t = Theme.of(context);
    final ctl = _fields[c.id]!;
    final group = displayCategory(context, c.id, c.label);
    final name = groupOther ? l.budgetsGroupOther(group) : group;
    final style = amountStyle(context, base: t.textTheme.bodyLarge);
    final empty = ctl.text.trim().isEmpty;
    final field = Semantics(
      label: name,
      child: AmountFit(
      controller: ctl,
      style: style,
      fill: true,
      child: TextField(
        key: ValueKey('budgets-amount-${c.id}'),
        controller: ctl,
        enabled: !_working,
        style: style,
        textAlign: TextAlign.end,
        decoration: const InputDecoration(isDense: true, prefixText: '¥ ', border: OutlineInputBorder()),
        keyboardType: TextInputType.number,
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        inputFormatters: [AmountFit.formatter(maxDigits: 10)],
      ),
    ));
    final clear = Semantics(
      label: l.budgetsClearFor(name),
      excludeSemantics: true,
      button: true,
      child: TextButton(
        key: ValueKey('budgets-clear-${c.id}'),
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: _working || empty ? null : () => ctl.clear(),
        child: Text(l.budgetClear),
      ),
    );
    final label = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(name, style: t.textTheme.bodyLarge),
      if (empty) Text(l.budgetsNone, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
    ]);
    return Padding(
      key: ValueKey('budgets-row-${c.id}'),
      padding: EdgeInsetsDirectional.fromSTEB(16.0 + 16 * depth, 6, 8, 6),
      child: LayoutBuilder(builder: (context, box) {
        final fieldWidth = amountFieldWidth(context, style: style, decoration: 44);
        final clearWidth = math.max(48.0, AmountFit.textWidth(l.budgetClear, t.textTheme.labelLarge!, MediaQuery.textScalerOf(context)) + 24);
        // one line when the name keeps a fair share; else the field goes under the name
        if (box.maxWidth - fieldWidth - clearWidth >= 72) {
          return Row(children: [
            Expanded(child: label),
            const SizedBox(width: 8),
            SizedBox(width: fieldWidth, child: field),
            clear,
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [Expanded(child: label), clear]),
          Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: field),
        ]);
      }),
    );
  }
}

/// A listenable that never fires (before the fields exist).
class _Never implements Listenable {
  const _Never();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}
