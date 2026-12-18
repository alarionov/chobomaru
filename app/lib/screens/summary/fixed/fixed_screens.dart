// The fixed-cost editor: a list with edit and delete on every item (both visible buttons), and a form
// for one item. Saving sends `setup {fixed_items:[…]}`; deleting asks first, then sends
// `fixed_item_delete`. Amounts are typed in the currency's minor units (JPY none, USD 2). The keyboard
// "Done" bar is app-wide (lib/ui/keyboard.dart).
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/plain_error.dart';
import '../../../app/storage_full.dart';
import '../../../l10n/app_localizations.dart';
import '../../../store/money.dart';
import '../../../ui/display_names.dart';
import '../../../ui/amount_field.dart';
import '../../../ui/brand_progress.dart';
import '../../../ui/format.dart';
import 'fixed_store.dart';

/// Currencies the form offers (owner ruling: JPY and USD); an item in another currency keeps its own.
const fixedCurrencies = ['JPY', 'USD'];

String ym(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

DateTime _ymDate(String s) {
  final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(s);
  return m == null ? DateTime(2000) : DateTime(int.parse(m[1]!), int.parse(m[2]!), 1);
}

String _monthText(BuildContext context, String s) => MaterialLocalizations.of(context).formatMonthYear(_ymDate(s));

String fixedAmountText(FixedItem i) => i.currency == 'JPY' ? yen(i.amount) : foreignAmount(i.amount, i.currency);

/// The amount as the field shows it: no decimals for JPY, the currency's minor digits otherwise.
String _amountField(num v, String currency) => AmountFit.group(currency == 'JPY' ? '${v.round()}' : v.toStringAsFixed(digitsOf(currency)));

/// Opens the list of fixed costs. [onChanged] runs after every save or delete.
Future<void> openFixedCostList(BuildContext context, FixedCostStore store, {required VoidCallback onChanged, DateTime Function()? clock}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => FixedCostListScreen(store: store, onChanged: onChanged, clock: clock ?? DateTime.now)));

/// Opens the form for a new item ([id] null) or for item [id]. Returns true when saved.
Future<bool> openFixedCostForm(BuildContext context, FixedCostStore store,
    {String? id, required VoidCallback onChanged, DateTime Function()? clock}) async {
  final saved = await Navigator.of(context).push(MaterialPageRoute<bool>(
      builder: (_) => FixedCostFormScreen(store: store, id: id, clock: clock ?? DateTime.now)));
  if (saved == true) onChanged();
  return saved == true;
}

class FixedCostListScreen extends StatefulWidget {
  const FixedCostListScreen({super.key, required this.store, required this.onChanged, required this.clock});
  final FixedCostStore store;
  final VoidCallback onChanged;
  final DateTime Function() clock;

  @override
  State<FixedCostListScreen> createState() => _FixedCostListScreenState();
}

class _FixedCostListScreenState extends State<FixedCostListScreen> {
  List<FixedItem>? _items;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// After a failed read: back to loading (never the empty sentence), then read again.
  void _retry() {
    setState(() {
      _error = false;
      _items = null;
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.store.list();
      if (mounted) {
        setState(() {
          _items = r.items;
          _error = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  Future<void> _edit(String? id) async {
    if (await openFixedCostForm(context, widget.store, id: id, onChanged: widget.onChanged, clock: widget.clock)) await _load();
  }

  Future<void> _delete(FixedItem i) async {
    final l = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l.fixedDeleteTitle(i.label)),
        content: Text(l.fixedDeleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l.fixedCancel)),
          FilledButton(
            key: const Key('fixed-delete-confirm'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error, foregroundColor: Theme.of(c).colorScheme.onError),
            onPressed: () => Navigator.pop(c, true),
            child: Text(l.fixedDelete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.store.delete(i.id, widget.clock());
      widget.onChanged();
      await _load();
    } on FixedInUse {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          key: const Key('fixed-in-use'),
          content: Text(l.fixedInUse),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(MaterialLocalizations.of(c).okButtonLabel))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failText(l, e, l.fixedSaveError))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(l.fixedListTitle)),
      body: SafeArea(
        // three states: failed (one plain sentence and Retry), loading (the coin, never the empty sentence),
        // loaded (the items, or the empty sentence only after a read that returned none)
        child: _error
            ? Center(
                key: const Key('fixed-load-failed'),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(l.fixedLoadError, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.tonal(key: const Key('fixed-retry'), onPressed: _retry, child: Text(l.summaryRetry)),
                  ]),
                ),
              )
            : items == null
                ? const Center(child: BrandProgress.short(key: Key('fixed-loading'), size: 24))
                : ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      if (items.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(l.summaryNoFixed))),
                      for (final i in items)
                        ListTile(
                          key: ValueKey('fixed-item-${i.id}'),
                          title: Text(i.label),
                          subtitle: Text(l.fixedRowSummary(fixedAmountText(i), i.day, _monthText(context, i.from),
                              i.to == null ? l.fixedOpenEnded : _monthText(context, i.to!))),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(
                              key: ValueKey('fixed-edit-${i.id}'),
                              tooltip: l.fixedEdit,
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _edit(i.id),
                            ),
                            IconButton(
                              key: ValueKey('fixed-delete-${i.id}'),
                              tooltip: l.fixedDelete,
                              icon: Icon(Icons.delete_outline, color: t.colorScheme.error),
                              onPressed: () => _delete(i),
                            ),
                          ]),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                        child: FilledButton.icon(
                          key: const Key('fixed-add'),
                          onPressed: () => _edit(null),
                          icon: const Icon(Icons.add),
                          label: Text(l.fixedAdd),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

class FixedCostFormScreen extends StatefulWidget {
  const FixedCostFormScreen({super.key, required this.store, this.id, required this.clock});
  final FixedCostStore store;

  /// null = a new item.
  final String? id;
  final DateTime Function() clock;

  @override
  State<FixedCostFormScreen> createState() => _FixedCostFormScreenState();
}

class _FixedCostFormScreenState extends State<FixedCostFormScreen> {
  final _form = GlobalKey<FormState>();
  final _label = TextEditingController();
  final _amount = TextEditingController();
  final _day = TextEditingController(text: '1');
  bool _ready = false;
  bool _saving = false;
  bool _loadError = false;
  String? _saveError;
  late String _id;
  String _currency = 'JPY';
  String? _category;
  String? _payment;
  late String _from;
  String? _to;
  List<Map<String, Object?>> _categories = const [];
  List<Map<String, Object?>> _methods = const [];
  List<Map<String, Object?>> _budgets = const [];

  @override
  void initState() {
    super.initState();
    _from = ym(widget.clock());
    _load();
  }

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    _day.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await widget.store.list();
      final cats = await widget.store.categories();
      final methods = await widget.store.paymentMethods();
      List<Map<String, Object?>> budgets;
      try {
        budgets = await widget.store.budgets();
      } catch (_) {
        budgets = const [];
      }
      if (!mounted) return;
      setState(() {
        // only fixed-cost categories (固定費 and under it): they take no category budget (decision 10)
        _categories = [for (final c in cats) if (c['fixed'] == true) c];
        _methods = methods;
        _budgets = budgets;
        _id = r.nextId;
        final hit = widget.id == null ? null : r.items.where((i) => i.id == widget.id).firstOrNull;
        if (hit != null) {
          _id = hit.id;
          _label.text = hit.label;
          _currency = hit.currency;
          _amount.text = _amountField(hit.amount, hit.currency);
          _day.text = '${hit.day}';
          _category = hit.category;
          _payment = hit.paymentMethod;
          _from = hit.from;
          _to = hit.to;
        }
        _ready = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = true);
    }
  }

  num? _parsedAmount() {
    final s = _amount.text.replaceAll(',', '').trim();
    final d = digitsOf(_currency);
    final ok = RegExp(d == 0 ? r'^\d+$' : '^\\d+(\\.\\d{1,$d})?\$').hasMatch(s);
    if (!ok) return null;
    final v = d == 0 ? int.parse(s) : num.parse(s);
    return v > 0 ? v : null;
  }

  Future<void> _save() async {
    setState(() => _saveError = null);
    if (!_form.currentState!.validate()) return;
    final item = FixedItem(
      id: _id,
      label: _label.text.trim(),
      category: _category!,
      paymentMethod: _payment!,
      day: int.parse(_day.text.trim()),
      currency: _currency,
      amount: _parsedAmount()!,
      from: _from,
      to: _to,
    );
    setState(() => _saving = true);
    try {
      await widget.store.save(item, widget.clock());
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = plainReason(AppLocalizations.of(context)!, e);
          logRaw('fixed save', e);
        });
      }
    }
  }

  String _label2(Map<String, Object?> m) => '${m['label'] ?? m['id']}';

  /// A category / payment method name for the dropdowns (display_names.dart).
  String _catName(Map<String, Object?> m) => displayCategory(context, '${m['id']}', _label2(m));
  String _payName(Map<String, Object?> m) => displayPayment(context, '${m['id']}', _label2(m));

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final currencies = {...fixedCurrencies, _currency}.toList();
    final overlap = _category != null && hasCategoryBudget(_budgets, _category!);
    final digits = digitsOf(_currency);
    return Scaffold(
      appBar: AppBar(title: Text(widget.id == null ? l.fixedNewTitle : l.fixedEditTitle)),
      body: SafeArea(
        child: _loadError
            ? Center(child: Text(l.fixedLoadError))
            : !_ready
                ? const SizedBox.shrink()
                : Form(
                    key: _form,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      children: [
                        TextFormField(
                          key: const Key('fixed-label'),
                          controller: _label,
                          decoration: InputDecoration(labelText: l.fixedLabel),
                          textInputAction: TextInputAction.next,
                          validator: (v) => (v ?? '').trim().isEmpty ? l.fixedErrLabel : null,
                        ),
                        const SizedBox(height: 16),
                        Text(l.fixedCurrency, style: t.textTheme.labelLarge),
                        const SizedBox(height: 6),
                        SegmentedButton<String>(
                          key: const Key('fixed-currency'),
                          showSelectedIcon: false,
                          segments: [for (final c in currencies) ButtonSegment(value: c, label: Text(c))],
                          selected: {_currency},
                          onSelectionChanged: (s) => setState(() {
                            _currency = s.first;
                            final v = AmountFit.parse(_amount.text);
                            if (v != null) _amount.text = _amountField(v, _currency);
                          }),
                        ),
                        const SizedBox(height: 16),
                        // never narrower than its digits: shrunk to fit, not cut (lib/ui/amount_field.dart)
                        AmountFit(
                          controller: _amount,
                          style: amountStyle(context, base: t.textTheme.bodyLarge),
                          fill: true,
                          child: TextFormField(
                            key: const Key('fixed-amount'),
                            controller: _amount,
                            decoration: InputDecoration(
                              labelText: l.fixedAmount,
                              prefixText: _currency == 'JPY' ? '¥ ' : '$_currency ',
                            ),
                            style: amountStyle(context, base: t.textTheme.bodyLarge),
                            keyboardType: TextInputType.numberWithOptions(decimal: digits > 0),
                            inputFormatters: [AmountFit.formatter(decimals: digits)],
                            validator: (_) => _parsedAmount() == null ? l.fixedErrAmount : null,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          key: const Key('fixed-day'),
                          controller: _day,
                          decoration: InputDecoration(labelText: l.fixedDay),
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                          validator: (v) {
                            final d = int.tryParse((v ?? '').trim());
                            return d == null || d < 1 || d > 31 ? l.fixedErrDay : null;
                          },
                        ),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<String>(
                          key: const Key('fixed-category'),
                          initialValue: _categories.any((c) => c['id'] == _category) ? _category : null,
                          isExpanded: true,
                          decoration: InputDecoration(labelText: l.fixedCategory),
                          items: [
                            for (final c in _categories) DropdownMenuItem(value: '${c['id']}', child: Text(_catName(c)))
                          ],
                          onChanged: (v) => setState(() => _category = v),
                          validator: (v) => v == null ? l.fixedErrChoose : null,
                        ),
                        if (overlap)
                          Padding(
                            key: const Key('fixed-overlap'),
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Icon(Icons.info_outline, size: 18, color: t.colorScheme.tertiary),
                              const SizedBox(width: 8),
                              Expanded(child: Text(l.fixedOverlap, style: t.textTheme.bodySmall)),
                            ]),
                          ),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<String>(
                          key: const Key('fixed-payment'),
                          initialValue: _methods.any((m) => m['id'] == _payment) ? _payment : null,
                          isExpanded: true,
                          decoration: InputDecoration(labelText: l.fixedPayment),
                          items: [for (final m in _methods) DropdownMenuItem(value: '${m['id']}', child: Text(_payName(m)))],
                          onChanged: (v) => setState(() => _payment = v),
                          validator: (v) => v == null ? l.fixedErrChoose : null,
                        ),
                        const SizedBox(height: 16),
                        _MonthField(
                          key: const Key('fixed-from'),
                          label: l.fixedFrom,
                          value: _from,
                          onChanged: (v) => setState(() => _from = v),
                        ),
                        SwitchListTile(
                          key: const Key('fixed-has-end'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(l.fixedHasEnd),
                          value: _to != null,
                          onChanged: (v) => setState(() => _to = v ? _from : null),
                        ),
                        if (_to != null) ...[
                          _MonthField(
                            key: const Key('fixed-to'),
                            label: l.fixedTo,
                            value: _to!,
                            onChanged: (v) => setState(() => _to = v),
                          ),
                          if (_to!.compareTo(_from) < 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(l.fixedErrTo, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error)),
                            ),
                        ],
                        if (_saveError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(l.fixedSaveError(_saveError!), style: TextStyle(color: t.colorScheme.error)),
                          ),
                        const SizedBox(height: 24),
                        FilledButton(
                          key: const Key('fixed-save'),
                          onPressed: _saving || (_to != null && _to!.compareTo(_from) < 0) ? null : _save,
                          child: Text(l.fixedSave),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }
}

/// A month (YYYY-MM) with visible previous / next buttons.
class _MonthField extends StatelessWidget {
  const _MonthField({super.key, required this.label, required this.value, required this.onChanged});
  final String label;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final d = _ymDate(value);
    return InputDecorator(
      decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4)),
      child: Row(children: [
        IconButton(
          tooltip: l.fixedPrevMonth,
          icon: const Icon(Icons.chevron_left),
          onPressed: () => onChanged(ym(DateTime(d.year, d.month - 1, 1))),
        ),
        Expanded(child: Text(_monthText(context, value), textAlign: TextAlign.center)),
        IconButton(
          tooltip: l.fixedNextMonth,
          icon: const Icon(Icons.chevron_right),
          onPressed: () => onChanged(ym(DateTime(d.year, d.month + 1, 1))),
        ),
      ]),
    );
  }
}
