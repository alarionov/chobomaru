// Fixed costs (固定費) as the core keeps them (core docs/store-and-periods.md "Fixed costs, budgets and
// rates for the summary tables"): list with `fixed_items`, add or edit with `setup {fixed_items:[…]}`
// (the id decides), delete with `fixed_item_delete` (refused `in_use` while the item has a live row).
// The app computes nothing: budgets and actuals come back in the period document.
import '../../../core/chobo_ffi.dart' show ChoboError;
import '../../../store/book_store.dart';
import '../../../core/json_read.dart' show JsonRead;

class FixedItem {
  FixedItem({
    required this.id,
    required this.label,
    required this.category,
    required this.paymentMethod,
    required this.day,
    required this.currency,
    required this.amount,
    required this.from,
    this.to,
  });

  final String id;
  final String label;
  final String category;
  final String paymentMethod;
  final int day;
  final String currency;

  /// Yen (int) for JPY, else the amount in the currency's own units (e.g. 1800.5 USD).
  final num amount;

  /// YYYY-MM.
  final String from;
  final String? to;

  factory FixedItem.fromJson(Map<String, Object?> j) => FixedItem(
        id: '${j['id']}',
        label: '${j['label'] ?? ''}',
        category: '${j['category'] ?? ''}',
        paymentMethod: '${j['payment_method'] ?? ''}',
        day: j.int_('day') ?? 1,
        currency: j.str('currency') ?? 'JPY',
        amount: (j['currency'] == null || j['currency'] == 'JPY' ? j.num_('amount') : j.num_('amount_foreign')) ?? 0,
        from: '${j['from'] ?? ''}',
        to: j.str('to'),
      );

  /// The entry `setup {fixed_items:[…]}` takes.
  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'category': category,
        'payment_method': paymentMethod,
        'day': day,
        'currency': currency,
        if (currency == 'JPY') 'amount': amount.round() else 'amount_foreign': amount,
        'from': from,
        'to': ?to,
      };
}

/// The core refused to delete a fixed item that still has a live row.
class FixedInUse implements Exception {
  const FixedInUse();
}

/// The `code` of a core refusal (`{"code":"in_use",…}` in the error detail), or null.
String? coreRefusalCode(Object e) {
  final m = RegExp(r'"code"\s*:\s*"([a-z_]+)"').firstMatch(e is ChoboError ? e.detail : '$e'); // raw-ok: reads the code, never shown
  return m?.group(1);
}

abstract class FixedCostStore {
  /// `fixed_items` → the items in setup order and the id a new item should get.
  Future<({List<FixedItem> items, String nextId})> list();

  /// `budgets` → `[{category, monthly, from}]` (decision 10: warn when a fixed item's category has one).
  Future<List<Map<String, Object?>>> budgets();

  /// `[{id, label, fixed?}]` of the live categories (`fixed: true` = the fixed-cost group 固定費 and its
  /// children) and `[{id, label}]` of the payment methods, in the book's order.
  Future<List<Map<String, Object?>>> categories();
  Future<List<Map<String, Object?>>> paymentMethods();

  /// Add or edit (the id decides).
  Future<void> save(FixedItem item, DateTime at);

  /// Throws [FixedInUse] when the core refuses with `in_use`.
  Future<void> delete(String id, DateTime at);
}

List<Map<String, Object?>> _maps(Object? v) => [if (v is List) for (final e in v) if (e is Map) e.cast<String, Object?>()];

class BookFixedCostStore implements FixedCostStore {
  BookFixedCostStore(this.book);
  final BookStore book;

  @override
  Future<({List<FixedItem> items, String nextId})> list() async {
    final r = await book.op({'op': 'fixed_items'});
    final items = [for (final m in _maps(r['fixed_items'])) FixedItem.fromJson(m)];
    return (items: items, nextId: '${r['next_id'] ?? 'fixed-${items.length + 1}'}');
  }

  @override
  Future<List<Map<String, Object?>>> budgets() async => _maps((await book.op({'op': 'budgets'}))['budgets']);

  @override
  Future<List<Map<String, Object?>>> categories() async => _maps((await book.op({'op': 'categories'}))['categories']);

  @override
  Future<List<Map<String, Object?>>> paymentMethods() => book.paymentMethods();

  @override
  Future<void> save(FixedItem item, DateTime at) => book.op({'op': 'setup', 'fixed_items': [item.toJson()], 'at': isoLocal(at)});

  @override
  Future<void> delete(String id, DateTime at) async {
    try {
      await book.op({'op': 'fixed_item_delete', 'id': id, 'at': isoLocal(at)});
    } catch (e) {
      if (coreRefusalCode(e) == 'in_use') throw const FixedInUse();
      rethrow;
    }
  }
}

/// Decision 10: does [category] also have a category budget (any entry with a monthly amount)?
bool hasCategoryBudget(List<Map<String, Object?>> budgets, String category) =>
    budgets.any((b) => b['category'] == category && (b.num_('monthly') ?? 0) != 0);
