// Manual entry form (chobo_ledger_apply, source "manual"); with [ManualEntryPage.edit] the same form
// edits a row (store op update_row with the changed fields only: one undo step). Fields are validated on
// save only, never while an IME composition is in progress (lib/ui/ime.dart).
import 'package:material_ui/material_ui.dart';

import '../../app/save_guard.dart';
import '../../app/app_scope.dart';
import '../../app/storage_full.dart';
import '../../l10n/app_localizations.dart';
import '../../store/book_store.dart' show isoLocal, isUnsupportedEdit;
import '../../ui/amount_field.dart';
import '../../ui/brand_progress.dart';
import '../../ui/format.dart';
import '../../ui/ime.dart';
import 'book_row.dart';
import 'ledger_source.dart';
import '../../core/json_read.dart' show CoreAnswerError;
import '../../app/plain_error.dart';

/// The chobo_ledger_apply event for a manual row (fixture format, source `manual`).
Map<String, Object?> buildManualEvent({
  required String eventId,
  required DateTime received,
  required String date,
  required int amount,
  required String category,
  required String payment,
  required String shop,
  required String note,
}) =>
    {
      'event_id': eventId,
      'received': isoLocal(received),
      'source': 'manual',
      'rows': [
        {
          'date': date,
          'category': category,
          'currency': 'JPY',
          'amount_jpy': amount,
          'payment_method': payment,
          'store': shop,
          'claim': false,
          'note': note,
          'status': 'posted',
        }
      ],
    };

class ManualEntryPage extends StatefulWidget {
  const ManualEntryPage({super.key, required this.source, required this.setup, required this.services, required this.rows, this.now, this.edit});
  final LedgerSource source;
  final BookSetup setup;
  final AppServices services;

  /// Rows already loaded: their stores feed the shop suggestions.
  final List<BookRow> rows;
  final DateTime Function()? now;

  /// The row to edit (prefilled; Save sends update_row), or null for a new entry.
  final BookRow? edit;

  /// What the edit page pops after its Delete (store op delete_row, one undo step).
  static const deleted = 'deleted';

  @override
  State<ManualEntryPage> createState() => _ManualEntryPageState();
}

class _ManualEntryPageState extends State<ManualEntryPage> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  TextEditingController? _shop; // owned by the Autocomplete
  late DateTime _date;
  String? _category;
  String? _payment;
  String? _amountError, _categoryError, _paymentError;
  bool _saving = false;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final e = widget.edit;
    if (e != null) {
      _date = DateTime.tryParse(e.date) ?? _now;
      _amount.text = AmountFit.group(e.amount);
      _note.text = e.note;
      _category = widget.setup.categories.any((c) => c.id == e.category) ? e.category : null;
      _payment = widget.setup.payments.any((p) => p.id == e.payment) ? e.payment : null;
      return;
    }
    final n = _now;
    _date = DateTime(n.year, n.month, n.day);
    final p = widget.setup.payments;
    if (p.isNotEmpty) _payment = p.first.id;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  static String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Iterable<String> _shops(String q) {
    final seen = <String>{};
    final out = <String>[];
    final needle = q.trim().toLowerCase();
    for (final r in widget.rows) {
      final s = r.store;
      if (s.isEmpty || !seen.add(s)) continue;
      if (needle.isEmpty || s.toLowerCase().contains(needle)) out.add(s);
      if (out.length >= 8) break;
    }
    return out;
  }

  Future<void> _pickDate() async {
    final n = _now;
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime(n.year + 1, 12, 31));
    if (d != null) setState(() => _date = d);
  }

  Future<void> _save() async {
    final l = AppLocalizations.of(context)!;
    // Never validate while an IME composition is open: the tap normally commits it first.
    if (isComposing(_amount.value) || isComposing(_note.value) || (_shop != null && isComposing(_shop!.value))) return;
    final amount = parseYen(_amount.text);
    setState(() {
      _amountError = _amount.text.trim().isEmpty ? l.bookAmountRequired : (amount == null || amount == 0 ? l.bookAmountInvalid : null);
      _categoryError = _category == null ? l.bookCategoryRequired : null;
      _paymentError = _payment == null ? l.bookPaymentRequired : null;
    });
    if (_amountError != null || _categoryError != null || _paymentError != null) return;
    if (widget.edit != null) return _saveEdit(widget.edit!, amount!);

    final now = _now;
    final ts = now.toIso8601String().replaceAll(RegExp(r'[-:.]'), '');
    final event = buildManualEvent(
      eventId: 'man-${ts.substring(0, 18)}',
      received: now,
      date: _iso(_date),
      amount: amount!,
      category: _category!,
      payment: _payment!,
      shop: (_shop?.text ?? '').trim(),
      note: _note.text.trim(),
    );
    setState(() => _saving = true);
    final nav = Navigator.of(context);
    try {
      // counted at once (the core's default, pass15): a duplicate is resolved later in Book > Find duplicates
      final r = await saveGuard.run(() => widget.source.apply(event)); // a subscription lock waits for it
      widget.services.bookChanged();
      if (!mounted) return;
      final outcome = r['outcome'];
      if (outcome == 'added') {
        nav.pop(true);
      } else {
        logRaw('manual entry outcome', r);
        await _info(l.bookNotSavedTitle, plainFailure(l, CoreAnswerError('outcome $outcome')));
        if (mounted) setState(() => _saving = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failText(l, e, l.bookSaveFailed))));
    }
  }

  /// The changed fields of [row] (update_row sends only these).
  Map<String, Object?> _changes(BookRow row, int amount) {
    final shop = (_shop?.text ?? row.store).trim();
    return {
      if (_iso(_date) != row.date) 'date': _iso(_date),
      if (amount != row.amount) 'amount_jpy': amount,
      if (_category != row.category) 'category': _category,
      if (_payment != row.payment) 'payment_method': _payment,
      if (shop != row.store) 'store': shop,
      if (_note.text.trim() != row.note) 'note': _note.text.trim(),
    };
  }

  /// Delete on the edit page: a confirm, then store op delete_row; pops [ManualEntryPage.deleted] so the
  /// Book offers Undo.
  Future<void> _deleteRow() async {
    final l = AppLocalizations.of(context)!;
    final nav = Navigator.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l.bookEditDeleteTitle),
        content: Text(l.bookEditDeleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(MaterialLocalizations.of(c).cancelButtonLabel)),
          FilledButton(
            key: const Key('manual-delete-confirm'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error, foregroundColor: Theme.of(c).colorScheme.onError),
            onPressed: () => Navigator.pop(c, true),
            child: Text(l.bookDelete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.source.deleteRow(widget.edit!.id);
      widget.services.bookChanged();
      nav.pop(ManualEntryPage.deleted);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failText(l, e, l.bookActionFailed))));
    }
  }

  Future<void> _saveEdit(BookRow row, int amount) async {
    final l = AppLocalizations.of(context)!;
    final fields = _changes(row, amount);
    final nav = Navigator.of(context);
    if (fields.isEmpty) {
      nav.pop(false);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.source.updateRow(row.id, fields);
      widget.services.bookChanged();
      if (mounted) nav.pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      if (isUnsupportedEdit(e)) {
        await _info(l.bookEditUnsupportedTitle, row.payment == 'mixed' ? l.bookEditUnsupportedMixed : l.bookEditUnsupportedForeign);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failText(l, e, l.bookSaveFailed))));
      }
    }
  }

  Future<void> _info(String title, String body) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(title: Text(title), content: Text(body), actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(MaterialLocalizations.of(ctx).okButtonLabel)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    const gap = SizedBox(height: 16);
    return Scaffold(
      appBar: AppBar(title: Text(widget.edit == null ? l.bookAddEntry : l.bookEditTitle)),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          InkWell(
            key: const Key('manual-date'),
            onTap: _pickDate,
            child: InputDecorator(
              decoration: InputDecoration(labelText: l.bookColDate, border: const OutlineInputBorder(), suffixIcon: const Icon(Icons.calendar_today_outlined)),
              child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 24), child: Text(localDate(context, _iso(_date)))),
            ),
          ),
          gap,
          // never narrower than its digits: shrunk to fit, not cut (lib/ui/amount_field.dart)
          AmountFit(
            controller: _amount,
            style: amountStyle(context, base: Theme.of(context).textTheme.titleMedium),
            fill: true,
            child: TextField(
              key: const Key('manual-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              inputFormatters: [AmountFit.formatter(signed: true)],
              textAlign: TextAlign.right,
              style: amountStyle(context, base: Theme.of(context).textTheme.titleMedium),
              decoration: InputDecoration(
                  labelText: l.bookColAmount, prefixText: '¥ ', helperText: l.bookAmountHelp, errorText: _amountError, border: const OutlineInputBorder()),
            ),
          ),
          gap,
          _treeDropdown(l),
          gap,
          DropdownButtonFormField<String>(
            key: const Key('manual-payment'),
            initialValue: _payment,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.bookColPayment, errorText: _paymentError, border: const OutlineInputBorder()),
            items: [for (final p in widget.setup.payments) DropdownMenuItem(value: p.id, child: Text(p.label))],
            onChanged: (v) => setState(() {
              _payment = v;
              _paymentError = null;
            }),
          ),
          gap,
          Autocomplete<String>(
            initialValue: widget.edit == null ? null : TextEditingValue(text: widget.edit!.store),
            optionsBuilder: (v) => _shops(v.text),
            fieldViewBuilder: (context, controller, focus, onSubmit) {
              _shop = controller;
              return TextField(
                key: const Key('manual-shop'),
                controller: controller,
                focusNode: focus,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: l.bookColShop, border: const OutlineInputBorder()),
              );
            },
          ),
          gap,
          TextField(
            key: const Key('manual-note'),
            controller: _note,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(labelText: l.bookFieldNote, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('manual-save'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: _saving ? null : _save,
            child: _saving ? const BrandProgress.short(size: 20) : Text(l.bookSave),
          ),
          if (widget.edit != null && !widget.edit!.held) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('manual-delete'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 52), foregroundColor: Theme.of(context).colorScheme.error),
              onPressed: _saving ? null : _deleteRow,
              icon: const Icon(Icons.delete_outline),
              label: Text(l.bookDelete),
            ),
          ],
        ]),
      ),
    );
  }

  /// Category dropdown in the core's tree order; children of a group are indented.
  Widget _treeDropdown(AppLocalizations l) {
    final cats = widget.setup.categories;
    final ids = {for (final c in cats) c.id};
    int depth(BookCategory c) {
      var d = 0;
      var p = c.parent;
      while (p != null && ids.contains(p) && d < 8) {
        d++;
        p = cats.firstWhere((x) => x.id == p, orElse: () => const BookCategory('', '')).parent;
      }
      return d;
    }

    return DropdownButtonFormField<String>(
      key: const Key('manual-category'),
      initialValue: _category,
      isExpanded: true,
      decoration: InputDecoration(labelText: l.bookColCategory, errorText: _categoryError, border: const OutlineInputBorder()),
      items: [
        for (final c in cats)
          DropdownMenuItem(value: c.id, child: Padding(padding: EdgeInsets.only(left: 16.0 * depth(c)), child: Text(c.label))),
      ],
      onChanged: (v) => setState(() {
        _category = v;
        _categoryError = null;
      }),
    );
  }
}
