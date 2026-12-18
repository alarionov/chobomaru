// Book tab: month switcher, the month's rows (list on phones, table on wide screens), the core's totals
// for the month, row detail (edit, delete, undo), manual entry. Rows come from the core's `rows` date
// window, totals from chobo_ledger_period; Dart only hides discarded / deleted rows and sorts. The month bar's
// menu opens Find duplicates (find_duplicates_page.dart).
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/storage_full.dart';
import '../../l10n/app_localizations.dart';
import '../../store/money.dart';
import '../../ui/brand_progress.dart';
import '../../ui/format.dart';
import 'book_row.dart';
import 'duplicate_dialog.dart';
import 'duplicates_source.dart';
import 'find_duplicates_page.dart';
import 'ledger_source.dart';
import 'manual_entry_page.dart';
import 'row_detail_page.dart';
import '../../app/plain_error.dart';
import '../../core/json_read.dart' show JsonRead;

class BookScreen extends StatefulWidget {
  /// [source], [duplicates], [initialMonth] and [now] are test hooks; the app uses the defaults.
  const BookScreen({super.key, this.source, this.duplicates, this.initialMonth, this.now});
  final LedgerSource? source;

  /// Find duplicates' groups (default: the core's, [CoreDuplicatesSource]).
  final DuplicatesSource? duplicates;
  final DateTime? initialMonth;
  final DateTime Function()? now;

  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  AppServices? _services;
  late DateTime _month;
  LedgerSource? _src;
  Object? _src0; // the BookStore the current source wraps

  List<BookRow> _rows = const [];
  Map<String, Object?>? _period;

  /// The month [_rows] and [_period] were read for (null: no read has completed yet). Rows, totals and the empty
  /// sentence show only for a completed read of the month on screen: a pending read is never an empty month.
  DateTime? _loadedMonth;
  bool get _loaded => _loadedMonth == _month;
  BookSetup? _setup;

  /// [_setup] with display names (display_names.dart).
  BookSetup? get _shown => _setup?.display(AppLocalizations.of(context));
  Object? _error;
  bool _loading = false;
  bool _slow = false; // loading for more than 300 ms: only then show a spinner
  Timer? _slowTimer;
  bool _prefsRead = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    final n = (widget.now ?? DateTime.now)();
    final m = widget.initialMonth ?? n;
    _month = DateTime(m.year, m.month);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    if (!_prefsRead) {
      _prefsRead = true;
      final saved = widget.initialMonth == null ? RegExp(r'^(\d{4})-(\d{2})$').firstMatch('${s.prefs['book_month']}') : null;
      if (saved != null) {
        final m = int.parse(saved[2]!);
        if (m >= 1 && m <= 12) _month = DateTime(int.parse(saved[1]!), m);
      }
    }
    if (!identical(s, _services)) {
      _services?.bookRevision.removeListener(_reload);
      _services = s..bookRevision.addListener(_reload);
    }
    final book = s.book;
    if (widget.source != null) {
      _src = widget.source;
    } else if (!identical(book, _src0)) {
      _src0 = book;
      _src = book == null ? null : BookLedgerSource(book);
    }
    _reload();
  }

  @override
  void dispose() {
    _services?.bookRevision.removeListener(_reload);
    _slowTimer?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    final src = _src;
    if (src == null) return;
    final gen = ++_gen;
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted && _loading) setState(() => _slow = true);
    });
    setState(() => _loading = true);
    final month = _month;
    try {
      final rows = await src.rows(start: month, end: DateTime(month.year, month.month + 1, 0));
      final period = await src.period(month);
      final setup = _setup ?? await src.setup();
      if (!mounted || gen != _gen) return;
      setState(() {
        _rows = [for (final r in rows) BookRow(r)]
            .where((r) => r.visible)
            .toList()
          ..sort((a, b) => b.date != a.date ? b.date.compareTo(a.date) : b.id.compareTo(a.id));
        _period = period;
        _loadedMonth = month;
        _setup = setup;
        _error = null;
        _loading = false;
        _slow = false;
        _slowTimer?.cancel();
      });
    } catch (e) {
      logRaw('book load', e);
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = e;
        _loading = false;
        _slow = false;
        _slowTimer?.cancel();
      });
    }
  }

  static String _ym(DateTime m) => '${m.year.toString().padLeft(4, '0')}-${m.month.toString().padLeft(2, '0')}';

  void _go(DateTime m) {
    _month = DateTime(m.year, m.month);
    _services?.setPref('book_month', _ym(_month));
    _reload();
  }

  Future<void> _pickMonth() async {
    final picked = await showDialog<DateTime>(context: context, builder: (_) => _MonthPickerDialog(initial: _month));
    if (picked != null) _go(picked);
  }

  Future<void> _open(BookRow r) async {
    final done = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => RowDetailPage(row: r, source: _src!, setup: _shown!, services: _services!, rows: _rows, now: widget.now)));
    if (!mounted) return;
    final l = AppLocalizations.of(context)!;
    if (done == RowDetailPage.deleted) _showUndo(l.bookDeleted);
    if (done == RowDetailPage.edited) _showUndo(l.bookEdited);
  }

  /// "Deleted" / "Changes saved" with Undo (store op `undo`: the delete or the edit is one step).
  void _showUndo(String text) {
    final l = AppLocalizations.of(context)!;
    final m = ScaffoldMessenger.of(context);
    m.clearSnackBars();
    m.showSnackBar(SnackBar(
      content: Text(text),
      action: SnackBarAction(
          label: l.bookUndo,
          onPressed: () async {
            try {
              await _src!.undo();
              _services?.bookChanged();
              m.showSnackBar(SnackBar(content: Text(l.bookUndone)));
            } catch (e) {
              m.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookUndoFailed))));
            }
          }),
    ));
  }

  Future<void> _add() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ManualEntryPage(source: _src!, setup: _shown!, services: _services!, rows: _rows, now: widget.now)));
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.bookSaved)));
    }
  }

  Future<void> _findDuplicates() async {
    final book = _services?.book;
    final src = widget.duplicates ?? (book == null ? null : CoreDuplicatesSource(book));
    if (src == null) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => FindDuplicatesPage(source: src, services: _services!)));
  }

  Future<void> _decide(BookRow r, bool keep) async {
    await decideDuplicate(context, _src!, r.eventId, keep, _services!.bookChanged);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final s = AppScope.of(context);
    if (_src == null) return _NoBook(status: s.bookStatus);
    return Scaffold(
      // Add lives in the month bar, not floating over the list: a floating button covered the amounts of the
      // rows under it (App Store shot 03, 2026-12-13). The totals sit in the bottom bar slot.
      bottomNavigationBar: _period == null || !_loaded || _error != null ? null : _TotalsBar(period: _period!),
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          _MonthBar(
              month: _month,
              onPrev: () => _go(DateTime(_month.year, _month.month - 1)),
              onNext: () => _go(DateTime(_month.year, _month.month + 1)),
              onPick: _pickMonth,
              onAdd: _setup == null ? null : _add,
              onFindDuplicates: _findDuplicates),
          if (_slow) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
          Expanded(child: _body(l)),
        ]),
      ),
    );
  }

  Widget _body(AppLocalizations l) {
    if (_error != null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(l.bookLoadFailed(plainReason(l, _error)), textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(onPressed: _reload, child: Text(l.bookRetry)),
              ])));
    }
    // loading (first read, or another month): a quiet indicator, never the empty sentence or ¥0
    if (_setup == null || !_loaded) {
      return const Center(child: BrandProgress.short(key: Key('book-loading'), size: 24));
    }
    if (_rows.isEmpty) return Center(child: Text(l.bookEmptyMonth, key: const Key('book-empty')));
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 840;
      return wide
          ? _RowsTable(rows: _rows, setup: _shown!, onOpen: _open, onDecide: _decide)
          : _RowsList(rows: _rows, setup: _shown!, onOpen: _open, onDecide: _decide);
    });
  }
}

class _NoBook extends StatelessWidget {
  const _NoBook({required this.status});
  final String status;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    return Center(
        child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.menu_book_outlined, size: 48, color: t.colorScheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(l.bookNoBook, style: t.textTheme.titleMedium),
              const SizedBox(height: 8),
              // the store's status line is for the log; the user gets the reason in plain words
              if (status.startsWith('book failed')) ...[Text(plainFailure(l, status), textAlign: TextAlign.center), const SizedBox(height: 8)],
              Text(l.bookNoBookHint, textAlign: TextAlign.center, style: t.textTheme.bodySmall),
            ])));
  }
}

class _MonthBar extends StatelessWidget {
  const _MonthBar(
      {required this.month, required this.onPrev, required this.onNext, required this.onPick, required this.onAdd, required this.onFindDuplicates});
  final DateTime month;
  final VoidCallback onPrev, onNext, onPick, onFindDuplicates;

  /// New manual entry; null while the book's setup is loading (the button is then not shown).
  final VoidCallback? onAdd;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final label = MaterialLocalizations.of(context).formatMonthYear(month);
    return Row(children: [
      IconButton(tooltip: l.bookPrevMonth, iconSize: 28, constraints: const BoxConstraints(minWidth: 48, minHeight: 48), onPressed: onPrev, icon: const Icon(Icons.chevron_left)),
      Expanded(
        child: Tooltip(
          message: l.bookPickMonth,
          child: InkWell(
            key: const Key('book-month-label'),
            onTap: onPick,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Center(child: Text(label, style: Theme.of(context).textTheme.titleLarge)),
            ),
          ),
        ),
      ),
      IconButton(tooltip: l.bookNextMonth, iconSize: 28, constraints: const BoxConstraints(minWidth: 48, minHeight: 48), onPressed: onNext, icon: const Icon(Icons.chevron_right)),
      // Add: one tap, always visible, never over a row
      if (onAdd != null)
        IconButton.filledTonal(
            key: const Key('book-add'),
            tooltip: l.bookAddEntry,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onAdd,
            icon: const Icon(Icons.add)),
      // the Book's menu (provisional home of Find duplicates)
      PopupMenuButton<String>(
        key: const Key('book-menu'),
        onSelected: (v) {
          if (v == 'find_duplicates') onFindDuplicates();
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            key: const Key('book-menu-find-duplicates'),
            value: 'find_duplicates',
            child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.content_copy_outlined), title: Text(l.dupMenuItem)),
          ),
        ],
      ),
    ]);
  }
}

class _TotalsBar extends StatelessWidget {
  const _TotalsBar({required this.period});
  final Map<String, Object?> period;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final pending = period.obj('pending');
    final pRows = pending.int_('rows') ?? 0;
    final other = otherCurrenciesText(period);
    Widget cell(String label, String value, {Key? key}) => Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(label, style: t.textTheme.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(value, key: key, style: amountStyle(context, base: t.textTheme.titleSmall), maxLines: 1),
          ]),
        );
    return Material(
      key: const Key('book-totals'),
      color: t.colorScheme.surfaceContainerHighest,
      child: SafeArea(
        top: false,
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          cell(l.bookTotal, yen(period.num_('total')), key: const Key('book-total')),
          const SizedBox(width: 12),
          cell(l.bookRefunds, yen(period.num_('refunds')), key: const Key('book-refunds')),
          const SizedBox(width: 12),
          cell(l.bookPendingRows(pRows), yen(pending.num_('amount')), key: const Key('book-pending')),
        ]),
          // the yen figures count JPY rows only; what is in other currencies is listed, never converted
          if (other != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(l.bookNotConverted(other), key: const Key('book-other-currencies'), style: t.textTheme.labelMedium, textAlign: TextAlign.end),
            ),
        ]),
        ),
      ),
    );
  }
}

class _RowsList extends StatelessWidget {
  const _RowsList({required this.rows, required this.setup, required this.onOpen, required this.onDecide});
  final List<BookRow> rows;
  final BookSetup setup;
  final void Function(BookRow) onOpen;
  final void Function(BookRow, bool) onDecide;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 8),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final r = rows[i];
        final neg = r.negative;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            key: ValueKey('book-row-${r.id}'),
            onTap: () => onOpen(r),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(children: [
                  SourceIcon(r.source),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.store.isEmpty ? '—' : r.store, key: const Key('book-row-shop'), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyLarge),
                      Text('${localDate(context, r.date)} · ${setup.categoryLabel(r.category)} · ${paymentText(l, setup.paymentLabel, r.payment)}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Text(r.amountText,
                      key: const Key('book-row-amount'),
                      textAlign: TextAlign.right,
                      style: amountStyle(context, base: t.textTheme.bodyLarge?.copyWith(color: neg ? t.colorScheme.tertiary : null))),
                ]),
              ),
            ),
          ),
          if (r.held)
            Padding(
              padding: const EdgeInsets.fromLTRB(52, 0, 16, 8),
              child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 4, children: [
                Text(l.bookPossibleDuplicate, style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.error)),
                KeepDropButtons(onKeep: () => onDecide(r, true), onDrop: () => onDecide(r, false)),
              ]),
            ),
        ]);
      },
    );
  }
}

/// The wide-screen table: a sticky header row and a lazily built list of rows (only the rows on screen are
/// built, so a 5,000-row month costs what a 20-row one does). Same columns as before: source, date, shop,
/// category, payment, amount (right-aligned), and Keep / Drop for a possible duplicate. A tap opens the row.
/// Column widths follow the text size; the table scrolls sideways when it is wider than the screen.
class _RowsTable extends StatelessWidget {
  const _RowsTable({required this.rows, required this.setup, required this.onOpen, required this.onDecide});
  final List<BookRow> rows;
  final BookSetup setup;
  final void Function(BookRow) onOpen;
  final void Function(BookRow, bool) onDecide;

  static const _pad = 12.0; // each cell's horizontal padding (both sides)

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context);
    double w(double base) => scale.scale(base) + 2 * _pad;
    // fixed columns; the shop takes what is left (at least its own minimum)
    final icon = 48.0 + 2 * _pad, date = w(110), cat = w(140), pay = w(140), amount = w(110), held = w(250), shopMin = w(180);
    final fixed = icon + date + cat + pay + amount + held;
    return LayoutBuilder(builder: (context, c) {
      final width = math.max(c.maxWidth, fixed + shopMin);
      final shop = width - fixed;
      Widget cell(double width, Widget child, {bool end = false}) => SizedBox(
            width: width,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: _pad, vertical: 8),
              child: Align(alignment: end ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart, child: child),
            ),
          );
      final head = t.textTheme.titleSmall;
      Widget label(String s) => Text(s, style: head, maxLines: 2, overflow: TextOverflow.ellipsis);
      final header = Semantics(
        container: true,
        child: ConstrainedBox(
          key: const Key('book-table-header'),
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(children: [
            cell(icon, const SizedBox.shrink()),
            cell(date, label(l.bookColDate)),
            cell(shop, label(l.bookColShop)),
            cell(cat, label(l.bookColCategory)),
            cell(pay, label(l.bookColPayment)),
            cell(amount, label(l.bookColAmount), end: true),
            cell(held, const SizedBox.shrink()),
          ]),
        ),
      );
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          height: c.maxHeight,
          child: Column(children: [
            header,
            Divider(height: 1, thickness: 1, color: t.dividerColor),
            Expanded(
              child: ListView.separated(
                key: const Key('book-table'),
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: rows.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final r = rows[i];
                  return InkWell(
                    key: ValueKey('book-row-${r.id}'),
                    onTap: () => onOpen(r),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 52),
                      child: Row(children: [
                        cell(icon, SourceIcon(r.source)),
                        cell(date, Text(localDate(context, r.date))),
                        // a long shop name is cut here; the row's page (one tap) shows all of it
                        cell(shop, Text(r.store, key: const Key('book-row-shop'), maxLines: 1, overflow: TextOverflow.ellipsis)),
                        cell(cat, Text(setup.categoryLabel(r.category), maxLines: 2, overflow: TextOverflow.ellipsis)),
                        cell(pay, Text(paymentText(l, setup.paymentLabel, r.payment), maxLines: 2, overflow: TextOverflow.ellipsis)),
                        cell(
                            amount,
                            Text(r.amountText,
                                textAlign: TextAlign.right,
                                style: amountStyle(context, base: t.textTheme.bodyMedium?.copyWith(color: r.negative ? t.colorScheme.tertiary : null))),
                            end: true),
                        cell(
                            held,
                            r.held
                                ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(l.bookPossibleDuplicate, style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.error)),
                                    KeepDropButtons(onKeep: () => onDecide(r, true), onDrop: () => onDecide(r, false)),
                                  ])
                                : const SizedBox.shrink()),
                      ]),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      );
    });
  }
}

class _MonthPickerDialog extends StatefulWidget {
  const _MonthPickerDialog({required this.initial});
  final DateTime initial;
  @override
  State<_MonthPickerDialog> createState() => _MonthPickerDialogState();
}

class _MonthPickerDialogState extends State<_MonthPickerDialog> {
  late int _year = widget.initial.year;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final loc = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Row(children: [
        IconButton(tooltip: l.bookPrevYear, onPressed: () => setState(() => _year--), icon: const Icon(Icons.chevron_left)),
        Expanded(child: Center(child: Text(loc.formatYear(DateTime(_year)), key: const Key('book-picker-year')))),
        IconButton(tooltip: l.bookNextYear, onPressed: () => setState(() => _year++), icon: const Icon(Icons.chevron_right)),
      ]),
      content: SizedBox(
        width: 300,
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (var m = 1; m <= 12; m++)
            SizedBox(
              width: 84,
              height: 48,
              child: (_year == widget.initial.year && m == widget.initial.month ? FilledButton.new : OutlinedButton.new)(
                key: Key('book-picker-m$m'),
                onPressed: () => Navigator.pop(context, DateTime(_year, m)),
                child: Text(l.bookMonthShort('$m')),
              ),
            ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel))],
    );
  }
}
