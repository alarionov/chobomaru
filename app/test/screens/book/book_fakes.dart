import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/ledger_source.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:material_ui/material_ui.dart';

/// Fixture-backed ledger: rows and period documents come from test/fixtures/book_*.json (synthetic,
/// trimmed from household-fixtures-v2/H1-y2027-s0.json `expected`).
class FakeLedger implements LedgerSource {
  FakeLedger(Map<String, Object?> fixture)
      : _rows = [for (final r in fixture['ledger'] as List) {...(r as Map).cast<String, Object?>(), 'state': 'live'}],
        _periods = (fixture['periods'] as Map).cast<String, Map<String, Object?>>(),
        _setup = BookSetup(
          categories: [for (final c in (fixture['category_set'] as Map)['categories'] as List) BookCategory((c as Map)['id'] as String, c['label'] as String, c['parent'] as String?)],
          payments: [for (final p in fixture['payment_methods'] as List) BookPayment.fromJson(p as Map)],
        );

  factory FakeLedger.load() => FakeLedger(jsonDecode(File('test/fixtures/book_h1_2027_03_04.json').readAsStringSync()) as Map<String, Object?>);

  final List<Map<String, Object?>> _rows;
  final Map<String, Map<String, Object?>> _periods;
  final BookSetup _setup;

  final applied = <Map<String, Object?>>[];
  final decided = <Map<String, Object?>>[];
  final deleted = <String>[];
  final updated = <(String, Map<String, Object?>)>[];
  final rowsAsked = <(String, String)>[];

  /// update_row fails with this (e.g. a ChoboError with code unsupported) when set.
  Object? updateError;
  var undone = 0;
  final periodAsked = <String>[];

  /// What `apply` answers (default: added).
  Map<String, Object?> applyResult = {'outcome': 'added'};
  List<String> _lastDeleted = [];
  (String, Map<String, Object?>)? _lastEdit; // row id, previous values

  /// The core's `rows {all, start, end}`: rows dated in the window (ISO strings compare as dates).
  @override
  Future<List<Map<String, Object?>>> rows({required DateTime start, required DateTime end}) async {
    final s = isoDate(start), e = isoDate(end);
    rowsAsked.add((s, e));
    return [
      for (final r in _rows)
        if ((r['date'] as String).compareTo(s) >= 0 && (r['date'] as String).compareTo(e) <= 0) {...r}
    ];
  }

  @override
  Future<Map<String, Object?>> updateRow(String rowId, Map<String, Object?> fields) async {
    if (updateError != null) throw updateError!;
    updated.add((rowId, fields));
    final r = _rows.firstWhere((r) => r['row_id'] == rowId);
    _lastEdit = (rowId, {for (final k in fields.keys) k: r[k]});
    _lastDeleted = [];
    r.addAll(fields);
    return {'event_id': 'edit-$rowId-1', 'row_id': rowId, 'outcome': 'applied', 'fields': fields};
  }

  @override
  Future<Map<String, Object?>> period(DateTime month) async {
    final k = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    periodAsked.add(k);
    return _periods[k] ?? {'total': 0, 'refunds': 0, 'pending': {'rows': 0, 'amount': 0}};
  }

  @override
  Future<BookSetup> setup() async => _setup;

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) async {
    applied.add(event);
    return applyResult;
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) async {
    decided.add(decision);
    return {};
  }

  @override
  Future<void> deleteRow(String rowId) async {
    deleted.add(rowId);
    _lastEdit = null;
    _lastDeleted = [rowId];
    for (final r in _rows) {
      if (r['row_id'] == rowId) r['state'] = 'deleted';
    }
  }

  /// Artifacts by row id (schema v6 `artifacts` documents); none by default.
  final artifacts = <String, Map<String, Object?>>{};

  @override
  Future<Map<String, Object?>?> artifactOf({required String rowId, required String eventId, required String date}) async => artifacts[rowId];

  /// set_item_category calls (artifact id, idx, category); answered like the core pass15 (moves, rows, undo),
  /// changing the item in [artifacts]; [undo] puts it back.
  final itemEdits = <(String, int, String)>[];
  (Map<String, Object?>, String)? _lastItem; // the item, its previous category

  @override
  Future<ItemEdit> setItemCategory(String artifactId, int idx, String category) async {
    itemEdits.add((artifactId, idx, category));
    final a = artifacts.values.firstWhere((a) => a['id'] == artifactId);
    final item = (a['items'] as List).cast<Map<String, Object?>>().firstWhere((i) => i['idx'] == idx);
    final from = item['category'] as String;
    if (from == category) return ItemEdit.fromJson({'artifact_id': artifactId, 'idx': idx, 'category': category, 'moves': [], 'rows': [], 'undo': false});
    _lastItem = (item, from);
    _lastEdit = null;
    _lastDeleted = [];
    item['category'] = category;
    return ItemEdit.fromJson({
      'artifact_id': artifactId,
      'idx': idx,
      'category': category,
      'moves': [
        {'from_cat': from, 'to_cat': category, 'amount': item['amount']}
      ],
      'rows': [for (final r in a['rows'] as List? ?? const []) if (r is Map) r],
      'undo': true,
    });
  }

  @override
  Future<void> undo() async {
    undone++;
    if (_lastItem case (final item, final from)) {
      item['category'] = from;
      _lastItem = null;
    }
    final e = _lastEdit;
    if (e != null) {
      _rows.firstWhere((r) => r['row_id'] == e.$1).addAll(e.$2);
      _lastEdit = null;
    }
    for (final r in _rows) {
      if (_lastDeleted.contains(r['row_id'])) r['state'] = 'live';
    }
  }

  /// Makes the first row of [month] ('2027-03') a held possible duplicate; returns it.
  /// A USD manual row posted without a rate (schema v5: amount_jpy null) on [date], and the month's
  /// period document listing it in other_currencies (the yen figures leave it out).
  Map<String, Object?> addUsdRow(String date, num amount) {
    final r = <String, Object?>{
      'row_id': 'usd-1', 'purchase_id': 'usd-1', 'event_id': 'usd-1', 'date': date, 'category': 'food', 'currency': 'USD',
      'amount_original': amount, 'amount_jpy': null, 'fx_rate': null, 'payment_method': 'card', 'payment_parts': null,
      'store': 'Book Depot', 'claim': false, 'note': '', 'status': 'posted', 'source': 'manual', 'state': 'live',
    };
    _rows.add(r);
    final k = date.substring(0, 7);
    _periods[k] = {...?_periods[k], 'other_currencies': [
      {'currency': 'USD', 'rows': 1, 'actual_original': amount, 'budget_original': 0}
    ]};
    return r;
  }

  /// Adds a live row (a copy of [like] with [fields] over it); returns it.
  Map<String, Object?> addRow(Map<String, Object?> like, Map<String, Object?> fields) {
    final r = <String, Object?>{...like, 'state': 'live', ...fields};
    _rows.add(r);
    return r;
  }

  /// The row [rowId] as stored (its `state` shows deletes and undo).
  Map<String, Object?> row(String rowId) => _rows.firstWhere((r) => r['row_id'] == rowId);

  /// Deletes [rowIds] as ONE undo step (what the core's pass15 removal does).
  void deleteRows(List<String> rowIds) {
    deleted.addAll(rowIds);
    _lastEdit = null;
    _lastDeleted = [...rowIds];
    for (final r in _rows) {
      if (rowIds.contains(r['row_id'])) r['state'] = 'deleted';
    }
  }

  Map<String, Object?> holdFirst(String month) {
    final r = firstOf(month);
    r['state'] = 'held';
    r['flag'] = 'possible_duplicate';
    return r;
  }

  /// The row the list shows first for [month] (newest date, then highest row id).
  Map<String, Object?> firstOf(String month) {
    final rs = _rows.where((r) => (r['date'] as String).startsWith(month)).toList()
      ..sort((a, b) => a['date'] != b['date'] ? (b['date'] as String).compareTo(a['date'] as String) : (b['row_id'] as String).compareTo(a['row_id'] as String));
    return rs.first;
  }
}

class FakeServices extends AppServices {
  FakeServices({this.bookStatusText = 'book: not open', this.rootDir});
  final String bookStatusText;
  final Directory? rootDir;
  final revision = ValueNotifier<int>(0);
  @override
  Directory? get root => rootDir;
  @override
  CoreEngine? get engine => null;
  @override
  BookStore? get book => null;
  @override
  String get bookStatus => bookStatusText;
  @override
  bool get modelLoaded => false;
  @override
  bool get modelLoading => false;
  @override
  Future<void> ensureModelLoaded() async {}
  @override
  final ValueNotifier<bool> developer = ValueNotifier(false);
  @override
  ValueNotifier<int> get bookRevision => revision;
}

Widget bookApp(Widget home, {FakeServices? services, Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) {
  final s = services ?? FakeServices();
  return MaterialApp(
    locale: locale,
    themeMode: mode,
    theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
    darkTheme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true, brightness: Brightness.dark),
    localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => AppScope(services: s, child: child!),
    home: home,
  );
}
