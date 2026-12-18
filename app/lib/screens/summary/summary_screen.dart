// Summary tab: ONE period document from the core, drawn by the view spec (lib/viewspec). The screen
// computes nothing but layout: it picks the period window (dates), asks the core, and hands the
// document to the blocks. The month trend asks the core for the 12 month documents of the year
// (the year document has no per-month breakdown), so it needs no arithmetic either.
// Under the period switcher, a visible segmented control picks one page of the spec (default: Budget |
// Fixed | Payment | Charts; one kind of content per page); swiping between pages is an extra. The page
// is saved as the pref `summary_page` (its id).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../store/category_store.dart';
import '../settings/budgets_page.dart';
import 'budget_sheet.dart';
import '../../l10n/app_localizations.dart';
import '../../viewspec/default_spec.dart';
import '../../viewspec/view_spec.dart';
import '../../ui/brand_progress.dart';
import '../../ui/display_names.dart';
import 'blocks.dart';
import 'fixed/fixed_screens.dart';
import 'fixed/fixed_store.dart';
import 'period_source.dart';
import '../../app/plain_error.dart' show logRaw;

class SummaryScreen extends StatefulWidget {
  const SummaryScreen({super.key, this.source, this.fixedStore, this.categoryStore, this.clock, this.initialKind = 'month'});

  /// Tests inject a fake; default = the open book of [AppScope].
  final PeriodSource? source;

  /// The fixed-cost editor's store; tests inject a fake; default = the open book.
  final FixedCostStore? fixedStore;

  /// The category budgets (the budget sheet, the Budgets screen); tests inject a fake; default = the open book.
  final CategoryStore? categoryStore;
  final DateTime Function()? clock;

  /// month | quarter | year_to_date | year.
  final String initialKind;

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

/// The core spec `{kind, start, end, as_of?}` for [kind] around [anchor] (dates only).
Map<String, Object?> periodSpec(String kind, DateTime anchor, DateTime now) {
  String d(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  switch (kind) {
    case 'month':
      return {'kind': kind, 'start': d(DateTime(anchor.year, anchor.month, 1)), 'end': d(DateTime(anchor.year, anchor.month + 1, 0))};
    case 'quarter':
      final m = ((anchor.month - 1) ~/ 3) * 3 + 1;
      return {'kind': kind, 'start': d(DateTime(anchor.year, m, 1)), 'end': d(DateTime(anchor.year, m + 3, 0))};
    case 'year_to_date':
      return {
        'kind': kind,
        'start': d(DateTime(anchor.year, 1, 1)),
        'end': d(DateTime(anchor.year, 12, 31)),
        if (anchor.year == now.year) 'as_of': d(now),
      };
    default:
      return {'kind': 'year', 'start': d(DateTime(anchor.year, 1, 1)), 'end': d(DateTime(anchor.year, 12, 31))};
  }
}

class _SummaryScreenState extends State<SummaryScreen> {
  late String _kind = widget.initialKind;
  bool _restored = false;
  bool _slow = false;
  Timer? _slowTimer;
  late DateTime _anchor;
  late DateTime _now;
  AppServices? _services;
  PeriodSource? _source;
  int _token = 0;
  bool _loading = true;
  Object? _error;
  Map<String, Object?>? _doc;

  /// The period (kind and start) [_doc] was read for. The document shows only when it is the period on screen: a
  /// pending read is never an empty period or ¥0.
  String? _docKey;
  String get _key => '$_kind ${periodSpec(_kind, _anchor, _now)['start']}';
  List<Map<String, Object?>?>? _months;
  Map<String, Object?> _info = const {};
  int _lastRevision = -1;
  int _page = 0;
  String? _savedPage;
  PageController? _pages;

  @override
  void initState() {
    super.initState();
    _now = (widget.clock ?? DateTime.now)();
    _anchor = DateTime(_now.year, _now.month, 1);
    summarySpecStore.addListener(_reload);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    if (!identical(s, _services)) {
      _services?.bookRevision.removeListener(_onRevision);
      _services = s;
      s.bookRevision.addListener(_onRevision);
      if (!_restored) {
        _restored = true;
        final sp = s.prefs['summary_page'];
        if (sp is String) _savedPage = sp;
        final p = s.prefs['summary_period'];
        if (p is Map && widget.initialKind == 'month') {
          final k = p['kind'];
          final a = DateTime.tryParse('${p['anchor']}-01');
          if (periodKinds.contains(k) && a != null && !a.isAfter(_now)) {
            _kind = k as String;
            _anchor = a;
          }
        }
      }
      final root = s.root;
      if (root != null) summarySpecStore.attach(root);
    }
    final book = s.book;
    final src = widget.source ?? (book == null ? null : BookStorePeriodSource(book));
    final changed = widget.source == null ? (src == null) != (_source == null) || (book != null && _bookOf != book) : _source == null;
    _source = src;
    _bookOf = book;
    if (changed || _lastRevision < 0) _load();
  }

  Object? _bookOf;

  @override
  void dispose() {
    _services?.bookRevision.removeListener(_onRevision);
    summarySpecStore.removeListener(_reload);
    _slowTimer?.cancel();
    _pages?.dispose();
    super.dispose();
  }

  void _onRevision() {
    if (_services!.bookRevision.value != _lastRevision) _load();
  }

  void _reload() {
    _savedPage ??= _pageIds.elementAtOrNull(_page);
    _load();
  }

  ViewSpec get _spec => currentSummarySpec ?? defaultSummarySpec;
  List<String> get _pageIds => [for (final p in _spec.pages) p.id];

  /// The page index to show: the saved page id when the spec has it, else the current index (clamped).
  int _pageIndex() {
    final ids = _pageIds;
    final saved = _savedPage;
    if (saved != null) {
      final i = ids.indexOf(saved);
      _savedPage = null;
      if (i >= 0) return _page = i;
    }
    return _page = _page.clamp(0, ids.isEmpty ? 0 : ids.length - 1);
  }

  void _selectPage(int i, {bool fromSwipe = false}) {
    if (i == _page) return;
    setState(() => _page = i);
    _services?.setPref('summary_page', _pageIds[i]);
    if (!fromSwipe && _pages != null && _pages!.hasClients) _pages!.jumpToPage(i);
  }

  FixedCostStore? get _fixedStore {
    if (widget.fixedStore != null) return widget.fixedStore;
    final b = _services?.book;
    return b == null ? null : BookFixedCostStore(b);
  }

  void _fixedChanged() => _services?.bookChanged();

  CategoryStore? get _categoryStore {
    if (widget.categoryStore != null) return widget.categoryStore;
    final b = _services?.book;
    return b == null ? null : CoreCategoryStore.book(b);
  }

  /// Summary > Budget, a category row: its monthly budget from the shown month on.
  void _openBudget(String category, num? budget, String name) {
    final st = _categoryStore;
    if (st == null) return;
    openBudgetSheet(context,
        store: st,
        category: category,
        name: name,
        month: DateTime(_anchor.year, _anchor.month),
        current: budget?.toInt(),
        onChanged: _fixedChanged,
        clock: widget.clock ?? DateTime.now);
  }

  /// The Budgets screen (lib/screens/settings/budgets_page.dart), from the month on screen (a quarter or a year:
  /// from this month).
  void _openBudgets() {
    final st = _categoryStore;
    if (st == null) return;
    openBudgetsPage(context,
        store: st, month: _kind == 'month' ? _anchor : _now, onChanged: _fixedChanged, clock: widget.clock ?? DateTime.now);
  }

  /// No category has a budget in this period's variable-cost table.
  bool _noBudgets(Map<String, Object?> doc) {
    final v = doc['variable_by_category'];
    return v is! Map || !v.values.any((r) => r is Map && r['budget'] is num);
  }

  void _openFixedItem(String id) {
    final st = _fixedStore;
    if (st != null) openFixedCostForm(context, st, id: id, onChanged: _fixedChanged, clock: widget.clock);
  }

  Future<void> _load() async {
    final src = _source;
    _lastRevision = _services?.bookRevision.value ?? 0;
    if (src == null) {
      setState(() => _loading = false);
      return;
    }
    final token = ++_token;
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted && _loading) setState(() => _slow = true);
    });
    setState(() {
      _loading = true;
      _slow = false;
      _error = null;
    });
    final key = _key;
    try {
      final spec = periodSpec(_kind, _anchor, _now);
      final wantMonths = _spec.needsMonths(_kind);
      final results = await Future.wait([
        src.period(spec),
        src.bookInfo(),
        if (wantMonths)
          Future.wait([
            for (var m = 1; m <= 12; m++) src.period(periodSpec('month', DateTime(_anchor.year, m, 1), _now)),
          ]),
      ]);
      if (!mounted || token != _token) return;
      setState(() {
        _doc = results[0] as Map<String, Object?>;
        _docKey = key;
        _info = results[1] as Map<String, Object?>;
        _months = wantMonths ? (results[2] as List).cast<Map<String, Object?>?>() : null;
        _loading = false;
        _slow = false;
      });
    } catch (e) {
      logRaw('summary load', e);
      if (!mounted || token != _token) return;
      setState(() {
        _error = e;
        _loading = false;
        _slow = false;
      });
    }
  }

  void _setKind(String k) {
    if (k == _kind) return;
    _kind = k;
    _savePeriod();
    _load();
  }

  void _shift(int dir) {
    final a = _anchor;
    _anchor = switch (_kind) {
      'month' => DateTime(a.year, a.month + dir, 1),
      'quarter' => DateTime(a.year, a.month + 3 * dir, 1),
      _ => DateTime(a.year + dir, a.month, 1),
    };
    _savePeriod();
    _load();
  }

  void _savePeriod() => _services?.setPref('summary_period',
      {'kind': _kind, 'anchor': '${_anchor.year.toString().padLeft(4, '0')}-${_anchor.month.toString().padLeft(2, '0')}'});

  bool get _canNext {
    final next = switch (_kind) {
      'month' => DateTime(_anchor.year, _anchor.month + 1, 1),
      'quarter' => DateTime(_anchor.year, ((_anchor.month - 1) ~/ 3) * 3 + 4, 1),
      _ => DateTime(_anchor.year + 1, 1, 1),
    };
    return !next.isAfter(_now);
  }

  String _title(AppLocalizations l) {
    switch (_kind) {
      case 'month':
        return MaterialLocalizations.of(context).formatMonthYear(_anchor);
      case 'quarter':
        return l.summaryPeriodQuarter('${_anchor.year}', (_anchor.month - 1) ~/ 3 + 1);
      case 'year_to_date':
        return l.summaryPeriodYtd('${_anchor.year}');
      default:
        return l.summaryPeriodYear('${_anchor.year}');
    }
  }

  Map<String, String> _labels(Object? list) => {
        if (list is List)
          for (final c in list)
            if (c is Map && c['id'] != null) '${c['id']}': '${c['label'] ?? c['id']}'
      };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    if (_source == null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.menu_book_outlined, size: 48, color: t.colorScheme.onSurfaceVariant),
                const SizedBox(height: 12),
                Text(l.summaryEmptyNoBook, textAlign: TextAlign.center, style: t.textTheme.bodyLarge),
              ]),
            ),
          ),
        ),
      );
    }
    final kinds = {
      'month': l.summaryKindMonth,
      'quarter': l.summaryKindQuarter,
      'year_to_date': l.summaryKindYtd,
      'year': l.summaryKindYear,
    };
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [for (final e in kinds.entries) ButtonSegment(value: e.key, label: Text(e.value, maxLines: 1))],
                selected: {_kind},
                onSelectionChanged: (s) => _setKind(s.first),
              ),
            ),
          ),
          Row(children: [
            IconButton(
              tooltip: l.summaryPrev,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => _shift(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(child: Text(_title(l), textAlign: TextAlign.center, style: t.textTheme.titleMedium)),
            IconButton(
              tooltip: l.summaryNext,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: _canNext ? () => _shift(1) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ]),
          ..._pageBar(l),
          Expanded(child: _body(l, t)),
        ]),
      ),
    );
  }

  Widget _body(AppLocalizations l, ThemeData t) {
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(l.summaryLoadError),
          const SizedBox(height: 8),
          FilledButton(onPressed: _load, child: Text(l.summaryRetry)),
        ]),
      );
    }
    final doc = _doc;
    // loading (first read, or another period): a quiet indicator, never "Nothing recorded" or ¥0
    if (doc == null || _docKey != _key) {
      return const Center(child: BrandProgress.short(key: Key('summary-loading'), size: 24));
    }
    final cats = _labels(_info['categories']);
    final names = displayCategoryMap(l, cats);
    final data = BlockData(
      doc: doc,
      months: _months,
      categoryLabels: names,
      categoryOrder: cats.keys.toList(),
      paymentLabels: displayPaymentMap(l, _labels(_info['payment_methods'])),
      onFixedItem: _fixedStore == null ? null : _openFixedItem,
      // a budget is set from one month on: only the month view edits it
      onBudget: _kind == 'month' && _categoryStore != null ? (id, b) => _openBudget(id, b, names[id] ?? id) : null,
    );
    final pages = _spec.pages;
    final index = _pageIndex();
    final controller = _pages ??= PageController(initialPage: index);
    if (controller.hasClients && controller.page?.round() != index) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.hasClients && controller.page?.round() != _page) controller.jumpToPage(_page);
      });
    }
    return Stack(children: [
      PageView(
        controller: controller,
        onPageChanged: (i) => _selectPage(i, fromSwipe: true),
        children: [for (final p in pages) _pageView(context, l, p, data)],
      ),
      if (_loading && _slow) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator()),
    ]);
  }

  /// The page segments (hidden for a one-page spec).
  List<Widget> _pageBar(AppLocalizations l) {
    final pages = _spec.pages;
    if (pages.length < 2 || _source == null) return const [];
    final index = _pageIndex();
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: SizedBox(
          width: double.infinity,
          child: Semantics(
            label: l.summaryPagesLabel,
            child: SegmentedButton<int>(
              key: const Key('summary-pages'),
              showSelectedIcon: false,
              segments: [
                for (final (i, p) in pages.indexed)
                  ButtonSegment(
                    value: i,
                    label: Text(specLabel(l, p.title, p.id), maxLines: 1, softWrap: false, overflow: TextOverflow.fade),
                  )
              ],
              selected: {index},
              onSelectionChanged: (s) => _selectPage(s.first),
            ),
          ),
        ),
      ),
    ];
  }

  Widget _pageView(BuildContext context, AppLocalizations l, ViewPage page, BlockData data) {
    final widgets = <Widget>[
      for (final b in page.blocks)
        if (b.shownFor(_kind)) ?buildBlock(context, b, data),
    ];
    final fixed = page.actions.contains('fixed_costs');
    final budgetTable = page.blocks.any((b) => b.type == 'table' && b.str('path') == 'variable_by_category');
    final emptyBudgets = budgetTable && _categoryStore != null && _noBudgets(data.doc);
    return ListView(
      key: PageStorageKey('summary-page-${page.id}'),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (budgetTable && _categoryStore != null) _budgetsEdit(l),
        if (widgets.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(child: Text(fixed ? l.summaryNoFixed : l.summaryNoData, textAlign: TextAlign.center)),
          ),
        ...widgets,
        if (emptyBudgets) _budgetsEmpty(l),
        if (fixed && _fixedStore != null) _fixedActions(l),
      ],
    );
  }

  /// Under the budget table when no category has a budget: one sentence and the way to set them.
  Widget _budgetsEmpty(AppLocalizations l) => Padding(
        key: const Key('summary-budgets-empty'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l.budgetEmpty),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const Key('summary-budgets-set'),
            style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
            onPressed: _openBudgets,
            icon: const Icon(Icons.savings_outlined),
            label: Text(l.budgetEmptyButton),
          ),
        ]),
      );

  /// At the top of Summary > Budget: the Budgets screen (every category at once).
  Widget _budgetsEdit(AppLocalizations l) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: OutlinedButton.icon(
            key: const Key('summary-budgets-edit'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
            onPressed: _openBudgets,
            icon: const Icon(Icons.edit_outlined),
            label: Text(l.budgetsEdit),
          ),
        ),
      );

  Widget _fixedActions(AppLocalizations l) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Wrap(spacing: 12, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            key: const Key('summary-fixed-add'),
            onPressed: () => openFixedCostForm(context, _fixedStore!, onChanged: _fixedChanged, clock: widget.clock),
            icon: const Icon(Icons.add),
            label: Text(l.fixedAdd),
          ),
          OutlinedButton.icon(
            key: const Key('summary-fixed-manage'),
            onPressed: () => openFixedCostList(context, _fixedStore!, onChanged: _fixedChanged, clock: widget.clock),
            icon: const Icon(Icons.edit_outlined),
            label: Text(l.fixedManage),
          ),
        ]),
      );
}
