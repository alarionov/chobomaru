// A fake CORE for Find duplicates, tests ONLY: the real [CoreDuplicatesSource] runs over [FakeDuplicates.coreOp],
// which answers the pass15 store ops (duplicate_groups, duplicates_remove_exact, duplicates_resolve, remove_rows) in
// the core's shapes (test/fixtures/core_pass15/duplicates.json, recorded from the core) from the book fakes' rows and
// artifacts with simple rules. The shipping path has no such rules: what a duplicate is, is decided by the core.
import 'dart:convert';

import 'package:chobomaru/screens/book/duplicates_source.dart';

import 'book_fakes.dart';

class FakeDuplicates extends CoreDuplicatesSource {
  FakeDuplicates(FakeLedger book) : this._(book, FakeDuplicatesCore(book));
  FakeDuplicates._(this.book, this.core) : super.over(op: core.op, ledger: book, now: () => DateTime(2027, 3, 20, 12));
  final FakeLedger book;
  final FakeDuplicatesCore core;

  /// Groups marked "Separate purchases" (remembered by the fake book across openings).
  Set<String> get separate => core.separate;

  /// Each removal's row ids (one entry per core call: one undo step).
  List<List<String>> get removed => core.removed;
  int get finds => core.finds;

  /// The core answers code `unsupported` (an older book before `migrate`).
  set unsupported(bool v) => core.unsupported = v;

  /// Every op the source sent.
  List<Map<String, Object?>> get ops => core.ops;
}

class FakeDuplicatesCore {
  FakeDuplicatesCore(this.ledger);
  final FakeLedger ledger;
  final separate = <String>{};
  final removed = <List<String>>[];
  final ops = <Map<String, Object?>>[];
  var finds = 0;
  var unsupported = false;

  Future<List<(Map<String, Object?>, Map<String, Object?>)>> _receipts() async => [
        for (final r in await ledger.rows(start: DateTime(1900), end: DateTime(9999)))
          if (r['state'] == 'live' && ledger.artifacts[r['row_id']] != null) (r, ledger.artifacts[r['row_id']]!)
      ]..sort((a, b) => '${a.$2['added_at']}'.compareTo('${b.$2['added_at']}'));

  static Map<String, Object?> _entry((Map<String, Object?>, Map<String, Object?>) x) => {
        'row_id': x.$1['row_id'],
        'event_id': x.$1['event_id'],
        'artifact_id': x.$2['id'],
        'date': x.$1['date'],
        'shop': x.$1['store'],
        'amount': x.$1['amount_jpy'],
        'added_at': x.$2['added_at'],
        'row_ids': [...(x.$2['rows'] as List? ?? [x.$1['row_id']])],
      };

  static int _sum(Iterable<(Map<String, Object?>, Map<String, Object?>)> xs) => xs.fold(0, (s, x) => s + (x.$1['amount_jpy'] as num).toInt());

  static String _items(Map<String, Object?> a) => [for (final i in (a['items'] as List? ?? const [])) '${(i as Map)['name']}:${i['amount']}'].join('|');

  Future<Map<String, Object?>> report() async {
    final all = await _receipts();
    final used = <String>{};
    final exact = <Map<String, Object?>>[];
    // exact copies: the same image hash, then the same-receipt key
    for (final (reason, keyOf) in [
      ('same_image', (Map<String, Object?> a) => a['file_sha256'] as String?),
      ('same_receipt', (Map<String, Object?> a) => a['receipt_key'] as String?),
    ]) {
      final by = <String, List<(Map<String, Object?>, Map<String, Object?>)>>{};
      for (final x in all) {
        final k = keyOf(x.$2);
        if (k != null && !used.contains(x.$1['row_id'])) (by[k] ??= []).add(x);
      }
      for (final MapEntry(key: k, value: xs) in by.entries) {
        if (xs.length < 2) continue;
        used.addAll([for (final x in xs) x.$1['row_id'] as String]);
        exact.add({'key': '$reason:$k', 'reason': reason, 'keep': _entry(xs.first), 'remove': [for (final x in xs.skip(1)) _entry(x)], 'amount_leaving': _sum(xs.skip(1))});
      }
    }
    // same content (shop, date, total, items), different images
    final by = <String, List<(Map<String, Object?>, Map<String, Object?>)>>{};
    for (final x in all) {
      if (used.contains(x.$1['row_id'])) continue;
      (by['${x.$1['store']}|${x.$1['date']}|${x.$1['amount_jpy']}|${_items(x.$2)}'] ??= []).add(x);
    }
    final content = <Map<String, Object?>>[];
    for (final xs in by.values) {
      if (xs.length < 2) continue;
      final key = 'content:${[for (final x in xs) x.$1['row_id']].join('+')}';
      if (separate.contains(key)) continue;
      List<Object?> vals(Object? Function((Map<String, Object?>, Map<String, Object?>)) f) => [for (final x in xs) f(x)];
      bool same(List<Object?> v) => v.toSet().length == 1 && v.first != null;
      final fields = [
        ('shop', vals((x) => x.$1['store'])),
        ('date', vals((x) => x.$1['date'])),
        ('total', vals((x) => x.$1['amount_jpy'])),
        // the core's items: [{name, amount}]
        ('items', vals((x) => [for (final i in (x.$2['items'] as List? ?? const [])) {'name': (i as Map)['name'], 'amount': i['amount']}])),
        ('photo', vals((x) => x.$2['file_sha256'])),
        ('time', vals((x) => x.$2['time'])),
        ('receipt_no', vals((_) => null)),
      ];
      content.add({
        'key': key,
        'entries': [for (final x in xs) _entry(x)],
        'fields': [
          for (final (f, v) in fields) {'field': f, 'same': f == 'items' ? same([for (final x in xs) _items(x.$2)]) : same(v), 'values': v}
        ],
        'amount_leaving': _sum(xs.skip(1)),
        'tier': 'weak',
      });
    }
    return {
      'stage': 1,
      'exact_copies': exact,
      'exact_amount_leaving': exact.fold<int>(0, (s, g) => s + (g['amount_leaving'] as int)),
      'same_content': content,
    };
  }

  Map<String, Object?> _removeRows(List<String> ids, int leaving) {
    removed.add(ids);
    ledger.deleteRows(ids);
    return {'removed': ids, 'amount_leaving': leaving, 'undo': true};
  }

  static Never _fail(String code, String message) => throw StateError(jsonEncode({'code': code, 'message': message, 'status': 2}));

  Future<Map<String, Object?>> op(Map<String, Object?> o) async {
    ops.add(o);
    if (unsupported) _fail('unsupported', 'duplicates need schema 8 (run the migration)');
    switch (o['op']) {
      case 'duplicate_groups':
        if (o['stage'] != 1) _fail('unsupported', 'duplicate_groups: only stage 1 is supported');
        finds++;
        return report();
      case 'duplicates_remove_exact':
        final r = await report();
        final groups = (r['exact_copies'] as List).cast<Map>();
        final ids = [for (final g in groups) for (final e in (g['remove'] as List).cast<Map>()) ...(e['row_ids'] as List).cast<String>()];
        return {'groups': groups.length, ..._removeRows(ids, r['exact_amount_leaving'] as int)};
      case 'duplicates_resolve':
        final r = await report();
        final g = [...(r['exact_copies'] as List).cast<Map>(), ...(r['same_content'] as List).cast<Map>()].where((g) => g['key'] == o['key']).firstOrNull;
        if (g == null) _fail('not_found', 'no duplicate group ${o['key']} (the book changed, or it was resolved)');
        final base = {'key': o['key'], 'action': o['action']};
        switch (o['action']) {
          case 'same':
            final extra = g.containsKey('remove') ? (g['remove'] as List).cast<Map>() : (g['entries'] as List).cast<Map>().skip(1).toList();
            return {...base, ..._removeRows([for (final e in extra) ...(e['row_ids'] as List).cast<String>()], g['amount_leaving'] as int)};
          case 'separate':
            separate.add(o['key'] as String);
            return {...base, 'removed': const [], 'amount_leaving': 0, 'undo': true};
          default:
            return {...base, 'removed': const [], 'amount_leaving': 0, 'undo': false};
        }
      case 'remove_rows':
        final ids = (o['row_ids'] as List).cast<String>();
        return _removeRows(ids, 0);
    }
    throw StateError('op ${o['op']}');
  }
}

/// A receipt artifact (schema v6 document) for row [rowId].
Map<String, Object?> receiptArtifact(String rowId, {required String sha, String? receiptKey, required String addedAt, required String shop, required int total}) => {
      'id': rowId,
      'kind': 'receipt_photo',
      'file_sha256': sha,
      'receipt_key': ?receiptKey,
      'added_at': addedAt,
      'image': 'present',
      'image_w': 400,
      'image_h': 300,
      'lines': [
        {'text': shop, 'box': [20, 10, 380, 40]},
        {'text': 'ITEM', 'box': [20, 60, 200, 90]},
        {'text': '¥$total', 'box': [260, 60, 380, 90]},
        {'text': 'TOTAL ¥$total', 'box': [20, 200, 380, 240]},
      ],
      'sources': {'total': [3], 'shop': [0], 'date': []},
      'items': [
        {'idx': 0, 'name': 'ITEM', 'amount': total, 'price_lines': [2], 'name_lines': [1], 'removed': null}
      ],
      'adjustments': [],
      'rows': [rowId],
    };

/// Seeds [l] (the March 2027 fixture) with duplicates:
///  - exact, same image: e00090 (セブン ¥369) saved twice more as dupA1, dupA2;
///  - exact, same receipt key: e00094 (MOS ¥2,142) again as dupB1 from another photo;
///  - same content: e00099 (MOS ¥898) again as dupC1 from another photo (no receipt key).
/// Extra exact copies: 3, leaving ¥369 × 2 + ¥2,142 = ¥2,880. Same content leaves ¥898.
void seedDuplicates(FakeLedger l) {
  Map<String, Object?> base(String id) => l.row(id)..['source'] = 'receipt';
  void art(String id, String sha, String at, {String? key}) {
    final r = l.row(id);
    l.artifacts[id] = receiptArtifact(id, sha: sha, receiptKey: key, addedAt: at, shop: r['store'] as String, total: r['amount_jpy'] as int);
  }

  final a = base('e00090'), b = base('e00094'), c = base('e00099');
  art('e00090', 'a' * 64, '2027-03-02T10:00:00');
  art('e00094', 'b' * 64, '2027-03-05T10:00:00', key: 'rk-mos');
  art('e00099', 'c' * 64, '2027-03-09T10:00:00');
  for (final (id, like) in [('dupA1', a), ('dupA2', a), ('dupB1', b), ('dupC1', c)]) {
    l.addRow(like, {'row_id': id, 'purchase_id': id, 'event_id': id});
  }
  art('dupA1', 'a' * 64, '2027-03-10T10:00:00');
  art('dupA2', 'a' * 64, '2027-03-11T10:00:00');
  art('dupB1', 'e' * 64, '2027-03-12T10:00:00', key: 'rk-mos');
  art('dupC1', 'd' * 64, '2027-03-13T10:00:00');
}
