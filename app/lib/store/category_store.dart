// Settings > Categories and the category budgets (core docs/store-and-periods.md "Categories, rules and the
// classifier" and "Fixed costs, budgets and rates"): the category tree from the `categories` op, add / rename /
// delete as `category` ledger events (each one undo step), the entries a delete moves counted with the existing
// `query_entries` op, and the monthly budget per category through `setup {budgets:[{category, monthly, from}]}`
// (insert or replace for that month; the latest `from` <= month is in force; one undo step). Undo is the core's
// `undo`. Nothing here computes a figure the summary shows: budgets and actuals come back in the period document.
import '../core/json_read.dart';
import '../core/chobo_ffi.dart' show ChoboError;
import 'book_store.dart';

/// One live category of the book (`categories` op; `fixed` = the fixed-cost group 固定費 or under it).
class CategoryEntry {
  const CategoryEntry({required this.id, required this.label, this.parent, this.fixed = false});
  final String id;
  final String label;
  final String? parent;
  final bool fixed;
}

/// The book's categories in the core's pre-order, and every id the book has used (live and deleted): ids are
/// never reused.
class CategoryTree {
  const CategoryTree({this.live = const [], this.usedIds = const {}});
  final List<CategoryEntry> live;
  final Set<String> usedIds;

  CategoryEntry? byId(String id) => live.where((c) => c.id == id).firstOrNull;
  bool hasChildren(String id) => live.any((c) => c.parent == id);
}

/// One budget record (`budgets` op): [monthly] null = no budget from [from] on (pass15f contract).
typedef BudgetRecord = ({String category, int? monthly, String from});

/// What a category delete did (the core's `rows_changed`, `rules_retargeted`).
typedef CategoryDeleted = ({int rows, int rules});

/// The core refused a category or budget change; [code] is the core's (`conflict`, `fixed_category`, …).
class CategoryRefused implements Exception {
  const CategoryRefused(this.code);
  final String? code;
  @override
  String toString() => 'category change refused: $code';
}

/// The core cannot clear a budget yet (pass15e reads `monthly` as a required integer): nothing changed.
class BudgetClearUnavailable implements Exception {
  const BudgetClearUnavailable();
}

/// `YYYY-MM` of [t].
String monthKey(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}';

/// The monthly budget of [category] in force in [month] (`YYYY-MM`): the record with the latest `from` <= month;
/// null when there is none or that record has no amount (cleared).
int? budgetInForce(List<BudgetRecord> budgets, String category, String month) {
  BudgetRecord? best;
  for (final b in budgets) {
    if (b.category != category || b.from.compareTo(month) > 0) continue;
    if (best == null || b.from.compareTo(best.from) > 0) best = b;
  }
  return best?.monthly;
}

/// A new category id: `user_<n>`, one past every `user_<n>` the book has used (live or deleted).
String nextCategoryId(Set<String> used) {
  var n = 0;
  for (final id in used) {
    final m = RegExp(r'^user_(\d+)$').firstMatch(id);
    if (m != null) n = n > int.parse(m[1]!) ? n : int.parse(m[1]!);
  }
  var id = 'user_${n + 1}';
  while (used.contains(id)) {
    id = 'user_${++n + 1}';
  }
  return id;
}

/// The `code` of a core refusal (`{"code":"conflict",…}` in the error detail), or null.
String? refusalCode(Object e) =>
    RegExp(r'"code"\s*:\s*"([a-z_]+)"').firstMatch(e is ChoboError ? e.detail : '$e')?.group(1); // raw-ok: reads the code, never shown

abstract class CategoryStore {
  Future<CategoryTree> categories();

  /// Throws [CategoryRefused] (`conflict`: the id is taken; `not_found`: no such group).
  Future<void> add({required String id, required String label, String? parent, required DateTime at});
  Future<void> setLabel(String id, String label, DateTime at);

  /// The core's category delete: the entries move to [reassignTo], rules retarget, the budget goes. One undo step.
  Future<CategoryDeleted> delete(String id, String reassignTo, DateTime at);

  /// How many entries (rows) are filed under exactly [id]: what a delete moves.
  Future<int> entriesIn(String id, {bool hasChildren = false});

  Future<List<BudgetRecord>> budgets();

  /// [monthly] from [from] (`YYYY-MM`) on. Throws [CategoryRefused] `fixed_category` for a fixed-cost category.
  Future<void> setBudget(String category, int monthly, String from, DateTime at);

  /// No budget for [category] from [from] on. Throws [BudgetClearUnavailable] while the core cannot do it.
  Future<void> clearBudget(String category, String from, DateTime at);

  /// Several budgets from [from] on in ONE `setup` (one undo step; the Budgets screen's Save): category -> amount,
  /// null = no budget from [from] on. Throws [CategoryRefused] (`fixed_category`, …) and, for a null on a core
  /// that cannot clear yet, [BudgetClearUnavailable]; a refusal changes nothing.
  Future<void> setBudgets(Map<String, int?> monthly, String from, DateTime at);

  /// The core's undo (the last change).
  Future<void> undo();
}

/// [CategoryStore] over the core's store ops and ledger events (the open book, or a fake core in tests).
class CoreCategoryStore implements CategoryStore {
  CoreCategoryStore({required this.op, required this.apply});
  CoreCategoryStore.book(BookStore b) : this(op: b.op, apply: b.apply);

  final Future<Map<String, Object?>> Function(Map<String, Object?> op) op;
  final Future<Map<String, Object?>> Function(Map<String, Object?> event) apply;

  static int _seq = 0;

  Map<String, Object?> _event(String o, Map<String, Object?> category, DateTime at) => {
        'event_id': 'cat-${at.toIso8601String().replaceAll(RegExp(r'[-:.]'), '').substring(0, 18)}-${_seq++}',
        'received': isoLocal(at),
        'source': 'category',
        'op': o,
        'category': category,
        'rows': const <Object?>[],
      };

  Future<Map<String, Object?>> _refusable(Future<Map<String, Object?>> Function() f) async {
    try {
      return await f();
    } on Exception catch (e) {
      if (e is CategoryRefused) rethrow;
      throw CategoryRefused(refusalCode(e));
    }
  }

  @override
  Future<CategoryTree> categories() async {
    final r = await op({'op': 'categories'});
    final live = [
      for (final c in r.objs('categories'))
        if (c.str('id') != null) CategoryEntry(id: c.str('id')!, label: c.str('label') ?? c.str('id')!, parent: c.str('parent'), fixed: c['fixed'] == true)
    ];
    return CategoryTree(live: live, usedIds: {for (final c in live) c.id, for (final d in r.objs('deleted')) ?d.str('id')});
  }

  @override
  Future<void> add({required String id, required String label, String? parent, required DateTime at}) =>
      _refusable(() => apply(_event('add', {'id': id, 'label': label, 'parent': parent}, at)));

  @override
  Future<void> setLabel(String id, String label, DateTime at) => _refusable(() => apply(_event('rename', {'id': id, 'label': label}, at)));

  @override
  Future<CategoryDeleted> delete(String id, String reassignTo, DateTime at) async {
    final r = await _refusable(() => apply(_event('delete', {'id': id, 'reassign_to': reassignTo}, at)));
    return (rows: r.list_('rows_changed').length, rules: r.list_('rules_retargeted').length);
  }

  @override
  Future<int> entriesIn(String id, {bool hasChildren = false}) async {
    // query_entries' category filter is the subtree: for a leaf its total count is exact; a group's own rows are
    // counted page by page (only the rows filed under the group itself move, its children are reparented)
    if (!hasChildren) {
      final p = await op({'op': 'query_entries', 'level': 'row', 'filters': {'category': id}, 'sort': 'date_desc', 'page': {'size': 1}});
      return p.obj('totals').int_('count') ?? 0;
    }
    var n = 0;
    Object? after;
    for (var guard = 0; guard < 10000; guard++) {
      final p = await op({
        'op': 'query_entries',
        'level': 'row',
        'filters': {'category': id},
        'sort': 'date_desc',
        'page': {'size': 100, 'after': ?after},
      });
      n += p.objs('entries').where((e) => e['category'] == id).length;
      after = p['next'];
      if (after == null) break;
    }
    return n;
  }

  @override
  Future<List<BudgetRecord>> budgets() async => [
        for (final b in (await op({'op': 'budgets'})).objs('budgets'))
          if (b.str('category') != null && b.str('from') != null) (category: b.str('category')!, monthly: b.int_('monthly'), from: b.str('from')!)
      ];

  Future<Map<String, Object?>> _setBudget(String category, int? monthly, String from, DateTime at) => _setup({category: monthly}, from, at);

  Future<Map<String, Object?>> _setup(Map<String, int?> monthly, String from, DateTime at) => op({
        'op': 'setup',
        'budgets': [
          for (final e in monthly.entries) {'category': e.key, 'monthly': e.value, 'from': from}
        ],
        'at': isoLocal(at),
      });

  @override
  Future<void> setBudget(String category, int monthly, String from, DateTime at) => _refusable(() => _setBudget(category, monthly, from, at));

  // TODO(pass15f): the core's `monthly: null` (no budget from that month) is ordered for pass15f. pass15e reads
  // `monthly` as a required integer and refuses null with invalid_input "'monthly' must be an integer"; that
  // refusal is [BudgetClearUnavailable] and the budget stays as it was. Never sent as 0: 0 is a real budget.
  @override
  Future<void> clearBudget(String category, String from, DateTime at) => setBudgets({category: null}, from, at);

  @override
  Future<void> setBudgets(Map<String, int?> monthly, String from, DateTime at) async {
    if (monthly.isEmpty) return;
    try {
      await _setup(monthly, from, at);
    } on Exception catch (e) {
      final code = refusalCode(e);
      final detail = e is ChoboError ? e.detail : '$e'; // raw-ok: reads the refusal, never shown
      if (code == 'invalid_input' && detail.contains("'monthly'") && monthly.containsValue(null)) throw const BudgetClearUnavailable();
      throw CategoryRefused(code);
    }
  }

  @override
  Future<void> undo() => op({'op': 'undo'});
}
