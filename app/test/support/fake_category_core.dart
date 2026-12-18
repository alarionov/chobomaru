// An in-memory stand-in for the core calls Settings > Categories and the budget sheet make (the host cannot load
// the core): `categories` (pre-order, `fixed` on the fixed-cost group, `deleted`), the `category` ledger events add
// (refused `conflict` for a used id: ids are never reused) / rename / delete (rows move, rules retarget, the budget
// goes; `rows_changed`), `query_entries` (category = subtree, totals.count over all pages), `budgets`, `setup
// {budgets}` (insert or replace per category + from; refused `fixed_category`) and `undo` (one step each). It also
// serves the Summary's period documents for a month, built from its rows and budgets (variable_by_category with
// the budget in force), so a test sees the Summary follow a change.
//
// Budget clear: [nullClears] true = the pass15f contract (`monthly: null` is no budget from that month); false =
// pass15e, which refuses null exactly as the core does (invalid_input "'monthly' must be an integer").
import 'dart:convert';

import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/screens/summary/period_source.dart';
import 'package:chobomaru/store/category_store.dart';

ChoboError _refuse(String code, String message) => ChoboError(2, jsonEncode({'code': code, 'message': message, 'status': 2}));

class FakeCategoryCore implements PeriodSource {
  FakeCategoryCore({this.nullClears = true, List<Map<String, Object?>>? rows}) {
    st['rows'] = rows ?? [];
  }

  bool nullClears;

  /// false: `categories` leaves out the deleted ids (so the app proposes a used id and the core refuses it).
  bool listDeleted = true;
  final calls = <Map<String, Object?>>[];

  Map<String, Object?> st = {
    'categories': <Object?>[
      for (final (id, label) in [('food', '食費'), ('dining_out', '外食費'), ('hobbies', '趣味娯楽'), ('other', 'その他')])
        {'id': id, 'label': label, 'parent': null},
      {'id': 'fixed_costs', 'label': '固定費', 'parent': null},
      {'id': 'housing', 'label': '住居費', 'parent': 'fixed_costs'},
      {'id': 'utilities', 'label': '光熱費', 'parent': 'fixed_costs'},
    ],
    'deleted': <Object?>[],
    'budgets': <Object?>[],
    'rules': <Object?>[
      {'rule_id': 'u1', 'action': {'category': 'dining_out'}},
    ],
    'rows': <Object?>[],
  };
  final _undo = <String>[];

  CoreCategoryStore get store => CoreCategoryStore(op: op, apply: apply);

  List<Map<String, Object?>> _l(String k) => [for (final e in st[k] as List) (e as Map).cast<String, Object?>()];
  List<Map<String, Object?>> get cats => _l('categories');
  List<Map<String, Object?>> get rows => _l('rows');
  List<Map<String, Object?>> get budgetRecords => _l('budgets');

  bool _fixed(String? id) {
    for (var c = id, n = 0; c != null && n < 50; n++) {
      if (c == 'fixed_costs') return true;
      c = cats.where((x) => x['id'] == c).firstOrNull?['parent'] as String?;
    }
    return false;
  }

  Set<String> _subtree(String id) {
    final out = {id};
    var grew = true;
    while (grew) {
      grew = false;
      for (final c in cats) {
        if (out.contains(c['parent']) && out.add(c['id'] as String)) grew = true;
      }
    }
    return out;
  }

  void _push() => _undo.add(jsonEncode(st));

  Future<Map<String, Object?>> op(Map<String, Object?> o) async {
    calls.add(o);
    switch (o['op']) {
      case 'categories':
        return {
          'category_set': 'household-v1',
          'classifier': 'household',
          'categories': [for (final c in cats) {...c, if (_fixed(c['id'] as String)) 'fixed': true}],
          'groups': [for (final c in cats) if (cats.any((x) => x['parent'] == c['id'])) c['id']],
          'deleted': listDeleted ? _l('deleted') : const [],
        };
      case 'budgets':
        return {'budgets': budgetRecords};
      case 'setup':
        final b = budgetRecords;
        for (final x in [for (final e in o['budgets'] as List) (e as Map).cast<String, Object?>()]) {
          if (!cats.any((c) => c['id'] == x['category'])) throw _refuse('invalid_input', "budget: category '${x['category']}' is not in the active category set");
          if (_fixed(x['category'] as String)) throw _refuse('fixed_category', "budget: category '${x['category']}' is a fixed-cost category");
          if (x['monthly'] is! int && !(nullClears && x['monthly'] == null)) throw _refuse('invalid_input', "'monthly' must be an integer");
        }
        _push();
        for (final x in [for (final e in o['budgets'] as List) (e as Map).cast<String, Object?>()]) {
          final i = b.indexWhere((y) => y['category'] == x['category'] && y['from'] == x['from']);
          final e = {'category': x['category'], 'monthly': x['monthly'], 'from': x['from']};
          i < 0 ? b.add(e) : b[i] = e;
        }
        st['budgets'] = b;
        return {'rows_live': rows.length};
      case 'query_entries':
        final f = (o['filters'] as Map).cast<String, Object?>();
        final sub = _subtree(f['category'] as String);
        final hits = [for (final r in rows) if (sub.contains(r['category'])) r];
        final page = (o['page'] as Map).cast<String, Object?>();
        final size = page['size'] as int;
        final start = page['after'] == null ? 0 : int.parse('${page['after']}');
        final end = (start + size).clamp(0, hits.length);
        return {
          'level': 'row',
          'entries': hits.sublist(start, end),
          'totals': {'count': hits.length, 'amount': hits.fold<int>(0, (a, r) => a + (r['amount'] as int))},
          'next': end < hits.length ? '$end' : null,
        };
      case 'undo':
        if (_undo.isEmpty) throw _refuse('nothing_to_undo', 'nothing to undo');
        st = (jsonDecode(_undo.removeLast()) as Map).cast<String, Object?>();
        return {'undone': 'x'};
    }
    throw _refuse('invalid_input', 'unknown op ${o['op']}');
  }

  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    calls.add(e);
    final c = (e['category'] as Map).cast<String, Object?>();
    final id = c['id'] as String;
    final live = cats.any((x) => x['id'] == id);
    switch (e['op']) {
      case 'add':
        if (live || _l('deleted').any((d) => d['id'] == id)) throw _refuse('conflict', 'category $id exists or was deleted (ids are never reused)');
        _push();
        st['categories'] = [...cats, {'id': id, 'label': c['label'], 'parent': c['parent']}];
        return {'event_id': e['event_id'], 'outcome': 'applied'};
      case 'rename':
        if (!live) throw _refuse('not_found', 'no category $id');
        _push();
        st['categories'] = [for (final x in cats) x['id'] == id ? {...x, 'label': c['label']} : x];
        return {'event_id': e['event_id'], 'outcome': 'applied'};
      case 'delete':
        final to = c['reassign_to'] as String;
        if (!live || !cats.any((x) => x['id'] == to) || to == id) throw _refuse('invalid_input', 'reassign_to must be another existing category');
        _push();
        final parent = cats.firstWhere((x) => x['id'] == id)['parent'];
        final moved = [for (final r in rows) if (r['category'] == id) r['row_id']];
        final rules = [for (final r in _l('rules')) if ((r['action'] as Map)['category'] == id) r['rule_id']];
        st['rows'] = [for (final r in rows) r['category'] == id ? {...r, 'category': to} : r];
        st['rules'] = [for (final r in _l('rules')) (r['action'] as Map)['category'] == id ? {...r, 'action': {'category': to}} : r];
        st['budgets'] = [for (final b in budgetRecords) if (b['category'] != id) b];
        st['deleted'] = [..._l('deleted'), {'id': id, 'label': cats.firstWhere((x) => x['id'] == id)['label'], 'reassigned_to': to}];
        st['categories'] = [
          for (final x in cats)
            if (x['id'] != id) x['parent'] == id ? {...x, 'parent': parent} : x
        ];
        return {'event_id': e['event_id'], 'outcome': 'applied', 'rows_changed': moved, 'rules_retargeted': rules, 'reparented': []};
    }
    throw _refuse('invalid_input', 'unknown category op ${e['op']}');
  }

  /// The budget in force for [category] in [month] (null semantics included).
  int? budgetOf(String category, String month) => budgetInForce(
      [for (final b in budgetRecords) (category: b['category'] as String, monthly: b['monthly'] as int?, from: b['from'] as String)], category, month);

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async {
    final start = spec['start'] as String, end = spec['end'] as String;
    final month = start.substring(0, 7);
    final variable = <String, Object?>{};
    var budget = 0, actual = 0;
    var anyBudget = false;
    for (final c in cats) {
      final id = c['id'] as String;
      if (_fixed(id)) continue;
      final a = rows
          .where((r) => r['category'] == id && '${r['date']}'.compareTo(start) >= 0 && '${r['date']}'.compareTo(end) <= 0)
          .fold<int>(0, (s, r) => s + (r['amount'] as int));
      final b = budgetOf(id, month);
      if (a == 0 && b == null) continue;
      if (b != null) {
        anyBudget = true;
        budget += b;
      }
      actual += a;
      variable[id] = {'actual': a, 'budget': b, 'remaining': b == null ? null : b - a, 'over': b != null && a > b};
    }
    return {
      'kind': spec['kind'],
      'start': start,
      'end': end,
      'total': actual,
      'variable_by_category': variable,
      'variable_budget': anyBudget ? budget : null,
      'variable_actual': actual,
      'variable_remaining': anyBudget ? budget - actual : null,
      'budget_all': anyBudget ? budget : null,
      'actual_all': actual,
    };
  }

  @override
  Future<Map<String, Object?>> bookInfo() async => {'categories': (await op({'op': 'categories'}))['categories'], 'payment_methods': const []};
}
