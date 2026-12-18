import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_store.dart';
import 'package:chobomaru/screens/summary/period_source.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> fx(String n) => (jsonDecode(File('test/fixtures/$n.json').readAsStringSync()) as Map).cast<String, Object?>();

/// Serves the trimmed fixture period documents by kind; month 2027-03 is the full document, other
/// months only carry their total.
class FixturePeriodSource implements PeriodSource {
  final calls = <Map<String, Object?>>[];

  /// Merged into every document (e.g. other_currencies).
  Map<String, Object?> extra = const {};
  final months = (jsonDecode(File('test/fixtures/summary_months.json').readAsStringSync()) as List)
      .map((e) => (e as Map).cast<String, Object?>())
      .toList();

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async => {...await _period(spec), ...extra};

  Future<Map<String, Object?>> _period(Map<String, Object?> spec) async {
    calls.add(spec);
    switch (spec['kind']) {
      case 'month':
        final m = int.parse((spec['start'] as String).substring(5, 7));
        return m == 3 ? fx('summary_month') : months[m - 1];
      case 'quarter':
        return fx('summary_quarter');
      case 'year_to_date':
        return fx('summary_ytd');
      default:
        return fx('summary_year');
    }
  }

  @override
  Future<Map<String, Object?>> bookInfo() async => fx('summary_info');
}

class FakeServices extends ChangeNotifier implements AppServices {
  @override
  final ValueNotifier<int> bookRevision = ValueNotifier(0);
  @override
  final ValueNotifier<bool> developer = ValueNotifier(false);
  @override
  void bookChanged() => bookRevision.value++;
  @override
  BookStore? get book => null;
  @override
  String get bookStatus => 'book: not open';
  @override
  CoreEngine? get engine => null;
  @override
  Future<void> ensureModelLoaded() async {}
  @override
  bool get modelLoaded => false;
  @override
  bool get modelLoading => false;
  @override
  final Map<String, Object?> prefs = {};
  @override
  Future<void> setPref(String key, Object? value) async => prefs[key] = value;
  @override
  bool get modelPresent => true;
  @override
  String? get bookStart => null;
  @override
  DateTime? get modelLoadStarted => null;
  @override
  Directory? get root => null;
  @override
  bool get modelEnabled => true;
  @override
  bool get aiAvailable => true;
  @override
  final ValueNotifier<int?> tabRequest = ValueNotifier(null);

  /// Members the Summary never uses (scan / app status, ...): forwarded here instead of each fake keeping up.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Serves one period document for every spec (and empty months), with the given labels.
class MapPeriodSource implements PeriodSource {
  MapPeriodSource(this.doc, this.info);
  Map<String, Object?> doc;
  final Map<String, Object?> info;
  final calls = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async {
    calls.add(spec);
    return doc;
  }

  @override
  Future<Map<String, Object?>> bookInfo() async => info;
}

/// In-memory fixed costs: `fixed_items`, `setup {fixed_items}`, `fixed_item_delete` (refused `in_use`
/// for the ids in [inUse]) and `budgets`.
class FakeFixedStore implements FixedCostStore {
  FakeFixedStore({List<FixedItem>? items, this.budgetList = const [], this.inUse = const {}}) : items = items ?? [];
  final List<FixedItem> items;
  final List<Map<String, Object?>> budgetList;
  final Set<String> inUse;
  final saved = <Map<String, Object?>>[];
  final deleted = <String>[];

  @override
  Future<({List<FixedItem> items, String nextId})> list() async => (items: List.of(items), nextId: 'fixed-${items.length + 1}');

  @override
  Future<List<Map<String, Object?>>> budgets() async => budgetList;

  @override
  Future<List<Map<String, Object?>>> categories() async => [
        {'id': 'food', 'label': '食費'},
        {'id': 'fixed_costs', 'label': '固定費', 'fixed': true},
        {'id': 'housing', 'label': '住居費', 'fixed': true},
        {'id': 'utilities', 'label': '光熱費', 'fixed': true},
      ];

  @override
  Future<List<Map<String, Object?>>> paymentMethods() async => [
        {'id': 'cash', 'label': '現金'},
        {'id': 'card', 'label': 'JCBカード'},
      ];

  @override
  Future<void> save(FixedItem item, DateTime at) async {
    saved.add(item.toJson());
    final i = items.indexWhere((x) => x.id == item.id);
    if (i >= 0) {
      items[i] = item;
    } else {
      items.add(item);
    }
  }

  @override
  Future<void> delete(String id, DateTime at) async {
    if (inUse.contains(id)) throw const FixedInUse();
    deleted.add(id);
    items.removeWhere((x) => x.id == id);
  }
}

/// A synthetic month with every table of the 家計簿 (with_fixed, currencies kept apart).
Map<String, Object?> kakeiboDoc({String longLabel = ''}) => {
      'kind': 'month',
      'start': '2027-03-01',
      'end': '2027-03-31',
      'total': 52000,
      'refunds': 0,
      'rows': 9,
      'pending': {'rows': 0, 'amount': 0},
      'by_category': {
        'food': {'actual': 32000, 'budget': 30000, 'remaining': -2000, 'over': true},
        'dining_out': {'actual': 8000, 'budget': 12000, 'remaining': 4000, 'over': false},
        'beauty': {'actual': 0, 'budget': 5000, 'remaining': 5000, 'over': false},
        'utilities': {'actual': 12000, 'budget': null, 'remaining': null, 'over': false},
        'treats': {'actual': 0, 'budget': null, 'remaining': null, 'over': false},
      },
      // the Budget table: without the fixed row (電気代 ¥12,000 in utilities)
      'variable_by_category': {
        'food': {'actual': 32000, 'budget': 30000, 'remaining': -2000, 'over': true},
        'dining_out': {'actual': 8000, 'budget': 12000, 'remaining': 4000, 'over': false},
        'beauty': {'actual': 0, 'budget': 5000, 'remaining': 5000, 'over': false},
      },
      'variable_budget': 47000,
      'variable_actual': 40000,
      'variable_remaining': 7000,
      'budget_total': 47000,
      'budgeted_actual': 40000,
      'by_payment_method': {'cash': 20000, 'card': 32000, 'qr': 0},
      'other_currencies': [
        {'currency': 'USD', 'rows': 1, 'actual_original': 1800.5, 'budget_original': 1800}
      ],
      'fixed': {
        'items': [
          {'id': 'fixed-1', 'label': '電気代$longLabel', 'currency': 'JPY', 'budget': 9000, 'actual': 12000, 'payment_method': 'card', 'account': 'JCBカード'},
          {'id': 'fixed-2', 'label': 'Rent', 'currency': 'USD', 'budget': null, 'actual': null, 'budget_original': 1800, 'actual_original': 1800.5, 'payment_method': 'card', 'account': 'JCBカード'},
        ],
        'total_budget': 9000,
        'total_actual': 12000,
      },
      'foreign': [
        {
          'currency': 'USD',
          'items': [
            {'id': 'fixed-2', 'label': 'Rent', 'currency': 'USD', 'budget': null, 'actual': null, 'budget_original': 1800, 'actual_original': 1800.5, 'payment_method': 'card', 'account': 'JCBカード'},
          ],
          'budget_original': 1800,
          'actual_original': 1800.5,
        }
      ],
      'budget_all': 56000,
      'actual_all': 52000,
      'yoy': null,
    };

Map<String, Object?> kakeiboInfo({String longLabel = ''}) => {
      'categories': [
        {'id': 'food', 'label': '食費$longLabel'},
        {'id': 'dining_out', 'label': '外食費'},
        {'id': 'beauty', 'label': '美容理容'},
        {'id': 'utilities', 'label': '光熱費'},
        {'id': 'treats', 'label': '嗜好品'},
      ],
      'payment_methods': [
        {'id': 'cash', 'label': '現金'},
        {'id': 'card', 'label': 'JCBカード$longLabel'},
        {'id': 'qr', 'label': 'QR決済'},
      ],
    };
