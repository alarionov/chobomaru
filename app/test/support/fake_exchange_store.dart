// A faithful in-memory stand-in for the core store ops Export/Import uses (the host cannot load the
// core). Output shapes are copied from the real core (Python binding, 2026-12-12): setup merges partial
// documents (category_set with the same id merges labels/parents, payment methods/fixed items by id,
// budgets by category+from, fx rates by currency+month), export_csv {csv} with BOM and the formula
// guard, import with dry_run / held / same_file / on_reject, duplicate flags (same store key, same
// total, ≤ 3 days), decide, schema-v5 foreign rows without a rate (CSV cell `9.99 USD`, read back in that
// currency as core_pass9 does), and snapshot undo with the core's labels. Errors throw [FakeStoreError].
// export_book / file.rows_json follow core/docs/store-and-periods.md "Export for restore" (2026-12-13):
// the companion restores source, fixed links (fixed_item + month) and converted rates, adds pending rows,
// and counts details {restored, restored_without_details, pending}. Core pass15e: the dry run IS the import, rolled
// back (the whole state, undo list included): the real result plus `dry_run: true` and `preview` {same_file_as,
// header_line, columns, rows}; a refusal is `{dry_run, will_refuse, refusal: {status, code, message}, not_imported,
// preview?}` (shapes as recorded: test/fixtures/core_pass15/pass15e.json, imports.json).
// Schema v6 ([schema6], "Artifacts and items" Export / import): export_book writes `chobo-rows-v2` (each
// lines[] / pending[] entry names its row's `artifact`; `artifacts` holds those artifacts' documents without
// rows / derived); import of a v2 file regroups the restored rows that name the same artifact under the first
// such row's intake key with the exported document; a v1 file imports as before (one artifact per line).
import 'dart:convert';

import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:crypto/crypto.dart' show sha256;

class FakeStoreError implements Exception {
  FakeStoreError(this.code, this.message, {this.notImported = const []});
  final String code, message;

  /// The lines behind an on_reject refusal (a dry run lists them in `not_imported`).
  final List<Map<String, Object?>> notImported;
  @override
  String toString() => 'chobo error 2: {"code":"$code","message":"$message"}';
}

Map<String, Object?> _m(Object? v) => (v as Map).cast<String, Object?>();
List<Map<String, Object?>> _l(Object? v) => [for (final e in (v as List? ?? const [])) _m(e)];
Object? _copy(Object? v) => jsonDecode(jsonEncode(v));

class FakeExchangeStore implements ExchangeStore {
  FakeExchangeStore({this.schema6 = false});

  /// A v6 book: artifacts exist, export_book writes rows.json v2.
  final bool schema6;

  /// The book's setup key `duplicates` (core pass15b): `count` (the default, for every book) never holds an
  /// imported line; `hold` (the old v1 rules) flags lines that look like a live purchase.
  String duplicatesMode = 'count';

  /// A deferred (not yet updated) book: every import refuses with "this file needs schema N" (core pass15d/e), the
  /// dry run says so as `will_refuse`.
  int? importNeedsSchema;

  /// The import events' `file.rows_json` exactly as the app sent it.
  final importedCompanions = <Object?>[];

  /// The whole book state (deep-copied for undo).
  Map<String, Object?> st = {
    'book_start': null,
    'classifier': null,
    'set_id': null,
    'categories': <Object?>[], // {id,label,parent}
    'deleted': <Object?>[], // {id,label,reassigned_to}
    'payment_methods': <Object?>[],
    'rules': <Object?>[],
    'budgets': <Object?>[],
    'fx_rates': <String, Object?>{},
    'fixed_items': <Object?>[],
    'rows': <Object?>[],
    'files': <String, Object?>{}, // csv sha256 -> event id
    'decisions': <String, Object?>{}, // key -> row_id
    'artifacts': <String, Object?>{}, // schema6: artifact id -> document (as the artifacts op, without rows / derived)
    'seq': 0,
  };
  final undo = <(int, String, String, String)>[]; // (id, label, at, state json)
  var _undoId = 0;
  final calls = <String>[];

  void _push(String label, String at) => undo.insert(0, (++_undoId, label, at, jsonEncode(st)));

  List<Map<String, Object?>> get _cats => _l(st['categories']);
  List<Map<String, Object?>> get _pms => _l(st['payment_methods']);
  List<Map<String, Object?>> get _rows => _l(st['rows']);

  Map<String, Object?> _info() => {
        'schema_version': schema6 ? 6 : 4,
        'book_start': st['book_start'],
        'category_set': st['set_id'],
        'rows_live': _rows.where((r) => r['state'] == 'live').length,
        'rows_held': _rows.where((r) => r['state'] == 'held').length,
        'payment_methods': _pms,
        'undo_depth': undo.length,
      };

  @override
  Future<Object?> op(Map<String, Object?> o) async {
    o = _m(_copy(o));
    calls.add('op:${o['op']}');
    switch (o['op']) {
      case 'setup':
        final before = jsonEncode(st);
        try {
          _setup(o);
        } catch (_) {
          st = _m(jsonDecode(before));
          rethrow;
        }
        undo.insert(0, (++_undoId, 'setup', '${o['at'] ?? ''}', before));
        return _info();
      case 'info':
        return _info();
      case 'categories':
        return {
          'category_set': st['set_id'],
          'classifier': st['classifier'],
          'categories': _cats,
          'groups': [for (final c in _cats) if (_cats.any((x) => x['parent'] == c['id'])) c['id']],
          'deleted': _l(st['deleted']),
        };
      case 'rules':
        return {'rules': _l(st['rules'])};
      case 'budgets':
        return {'budgets': _l(st['budgets'])};
      case 'payment_methods':
        return {'payment_methods': _pms};
      case 'fixed_items':
        final f = _l(st['fixed_items']);
        return {
          'fixed_items': [
            for (final i in f) {...i, 'account': _pms.firstWhere((p) => p['id'] == i['payment_method'], orElse: () => {})['label']}
          ],
          'next_id': 'fixed-${f.length + 1}',
        };
      case 'rows':
        return [
          for (final r in _rows)
            if (o['all'] == true || r['state'] == 'live') r
        ];
      case 'export_csv':
        return {'csv': exportCsv()};
      case 'export_book':
        return {'csv': exportCsv(), 'rows_json': rowsJson()};
      case 'artifacts':
        if (!schema6) throw FakeStoreError('unsupported', 'artifacts need schema 6');
        return [
          for (final e in _m(st['artifacts']).entries)
            {..._m(e.value), 'rows': [for (final r in _rows) if (_artifactOf(r) == e.key && (r['state'] == 'live' || r['state'] == 'held')) r['row_id']]}
        ];
      case 'undo_list':
        return [for (final u in undo) {'id': u.$1, 'label': u.$2, 'at': u.$3}];
      case 'undo':
        if (undo.isEmpty) throw FakeStoreError('nothing_to_undo', 'nothing to undo');
        final u = undo.removeAt(0);
        st = _m(jsonDecode(u.$4));
        return {'undone': u.$2};
    }
    throw FakeStoreError('invalid_input', 'unknown op ${o['op']}');
  }

  void _setup(Map<String, Object?> o) {
    if (o.containsKey('book_start')) st['book_start'] = o['book_start'];
    if (o.containsKey('classifier')) st['classifier'] = o['classifier'];
    if (o['category_set'] != null) {
      final cs = _m(o['category_set']);
      if (st['set_id'] != null && st['set_id'] != cs['id']) {
        st['categories'] = <Object?>[]; // another set becomes active
        st['deleted'] = <Object?>[];
      }
      st['set_id'] = cs['id'];
      final cats = _cats;
      for (final c in _l(cs['categories'])) {
        if (!RegExp(r'^[a-z0-9_]+$').hasMatch('${c['id']}')) throw FakeStoreError('invalid_input', 'category id ${c['id']}');
        final p = c['parent'];
        if (p != null && !cats.any((x) => x['id'] == p)) throw FakeStoreError('invalid_input', 'unknown parent $p');
        final i = cats.indexWhere((x) => x['id'] == c['id']);
        final e = {'id': c['id'], 'label': c['label'], 'parent': p};
        i < 0 ? cats.add(e) : cats[i] = e;
      }
      st['categories'] = cats;
    }
    if (o['payment_methods'] != null) {
      final pms = _pms;
      for (final p in _l(o['payment_methods'])) {
        final i = pms.indexWhere((x) => x['id'] == p['id']);
        final e = {'id': p['id'], 'label': p['label'], 'class': p['class']};
        i < 0 ? pms.add(e) : pms[i] = e;
      }
      st['payment_methods'] = pms;
    }
    bool hasCat(Object? id) => _cats.any((c) => c['id'] == id);
    if (o['budgets'] != null) {
      final b = _l(st['budgets']);
      for (final x in _l(o['budgets'])) {
        if (!hasCat(x['category'])) throw FakeStoreError('invalid_input', 'budget: unknown category ${x['category']}');
        final i = b.indexWhere((y) => y['category'] == x['category'] && y['from'] == x['from']);
        final e = {'category': x['category'], 'monthly': x['monthly'], 'from': x['from']};
        i < 0 ? b.add(e) : b[i] = e;
      }
      st['budgets'] = b;
    }
    if (o['fx_rates'] != null) {
      final fx = _m(st['fx_rates']);
      for (final e in _m(o['fx_rates']).entries) {
        final cur = _m(fx[e.key] ?? <String, Object?>{});
        for (final m in _m(e.value).entries) {
          if (m.value is! num) throw FakeStoreError('invalid_input', 'fx rate must be a number');
          cur[m.key] = m.value;
        }
        fx[e.key] = cur;
      }
      st['fx_rates'] = fx;
    }
    if (o['fixed_items'] != null) {
      final f = _l(st['fixed_items']);
      for (final x in _l(o['fixed_items'])) {
        if (!hasCat(x['category'])) throw FakeStoreError('invalid_input', "fixed item: category '${x['category']}' is not in the active category set");
        if (!_pms.any((p) => p['id'] == x['payment_method'])) throw FakeStoreError('invalid_input', 'fixed item: payment method');
        final cur = x['currency'] ?? 'JPY';
        final e = {
          'id': x['id'], 'label': x['label'], 'category': x['category'], 'payment_method': x['payment_method'], 'day': x['day'],
          'currency': cur, if (cur == 'JPY') 'amount': x['amount'] else 'amount_foreign': x['amount_foreign'],
          'from': x['from'], 'to': x['to'],
        };
        final i = f.indexWhere((y) => y['id'] == x['id']);
        i < 0 ? f.add(e) : f[i] = e;
      }
      st['fixed_items'] = f;
    }
  }

  static String storeKey(String s) => s.replaceAll(RegExp(r'\s'), '').toLowerCase();

  /// Duplicate candidate among live purchases (not for fixed rows).
  Map<String, Object?>? _dupOf(String store, int total, String date) {
    if (total <= 0) return null;
    final d = DateTime.parse(date);
    for (final r in _rows) {
      if (r['state'] != 'live' || r['source'] == 'fixed') continue;
      if (storeKey('${r['store']}') == storeKey(store) && r['amount_jpy'] == total &&
          DateTime.parse('${r['date']}').difference(d).inDays.abs() <= 3) {
        return r;
      }
    }
    return null;
  }

  String _label(List<Map<String, Object?>> l, Object? id) => '${l.firstWhere((x) => x['id'] == id, orElse: () => {'label': id})['label']}';

  String exportCsv() {
    String cell(String s, {bool guard = false}) {
      if (guard && (RegExp(r"^[=+\-@\t\r]").hasMatch(s) || RegExp(r"^'[=+\-@\t\r']").hasMatch(s))) s = "'$s";
      return RegExp(r'[",\n\r]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    final live = _posted();
    final b = StringBuffer('\ufeff日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n');
    for (final r in live) {
      b.write([
        '${r['date']}'.replaceAll('-', '/'),
        cell(_label(_cats, r['category']), guard: true),
        r['amount_jpy'] != null
            ? '${r['amount_jpy']}'
            : '${(r['amount_original'] as num).toStringAsFixed(minorDigits[r['currency']] ?? 2)} ${r['currency']}',
        cell(_label(_pms, r['payment_method']), guard: true),
        r['claim'] == true ? '1' : '0',
        cell('${r['store'] ?? ''}', guard: true),
        cell('${r['note'] ?? ''}', guard: true),
      ].join(','));
      b.write('\n');
    }
    return b.toString();
  }

  /// Live posted rows in CSV order (date, then the order they were added).
  List<Map<String, Object?>> _posted() {
    final live = _rows.where((r) => r['state'] == 'live' && r['status'] == 'posted').toList();
    final order = {for (var i = 0; i < live.length; i++) live[i]['row_id']: i};
    live.sort((a, b) {
      final c = '${a['date']}'.compareTo('${b['date']}');
      return c != 0 ? c : order[a['row_id']]!.compareTo(order[b['row_id']]!);
    });
    return live;
  }

  static String? _dec(Object? v) => v == null ? null : '$v';

  /// The artifact a row is a view of (schema6): its own `artifact`, else its intake key (the event id).
  String? _artifactOf(Map<String, Object?> r) => schema6 ? (r['artifact'] as String? ?? r['event_id'] as String?) : null;

  /// export_book's companion: one entry per CSV data line (record number; the header is 1) and the
  /// pending rows, which are never in the CSV. Amounts and rates as exact decimal strings. Schema6: v2.
  Map<String, Object?> rowsJson() {
    final doc = _rowsJsonV1();
    if (!schema6) return doc;
    final posted = _posted();
    final pend = [for (final r in _rows) if (r['state'] == 'live' && r['status'] == 'pending') r];
    final lines = [for (final (i, e) in _l(doc['lines']).indexed) {...e, 'artifact': _artifactOf(posted[i])}];
    final pending = [for (final (i, e) in _l(doc['pending']).indexed) {...e, 'artifact': _artifactOf(pend[i])}];
    final ids = <String>{for (final e in [...lines, ...pending]) if (e['artifact'] != null) e['artifact'] as String};
    final arts = _m(st['artifacts']);
    return {
      'format': 'chobo-rows-v2',
      'lines': lines,
      'pending': pending,
      // pass15b: the held rows, so an import brings them back held
      'held': [
        for (final r in _rows)
          if (r['state'] == 'held')
            {
              'date': r['date'], 'category': r['category'], 'currency': r['currency'] ?? 'JPY', 'amount_jpy': r['amount_jpy'],
              // as the core exports it (recorded imports.json rows_json_held): the amount as exact text too
              'amount_original': r['amount_original'] == null ? '${r['amount_jpy']}' : '${r['amount_original']}',
              'payment_method': r['payment_method'], 'store': r['store'], 'claim': r['claim'], 'note': r['note'], 'source': r['source'],
              'event_id': r['event_id'], 'artifact': _artifactOf(r),
            }
      ],
      'artifacts': [for (final id in ids) if (arts[id] != null) arts[id]],
    };
  }

  Map<String, Object?> _rowsJsonV1() {
    final live = _posted();
    return {
      'format': 'chobo-rows-v1',
      'lines': [
        for (final (i, r) in live.indexed)
          {
            'line': i + 2, 'date': r['date'], 'currency': r['currency'], 'amount_original': _dec(r['amount_original']),
            'amount_jpy': r['amount_jpy'], 'fx_rate': _dec(r['fx_rate']), 'source': r['source'],
            'fixed_item': r['fixed_item'], 'month': r['month'],
          }
      ],
      'pending': [
        for (final r in _rows)
          if (r['state'] == 'live' && r['status'] == 'pending')
            {
              'date': r['date'], 'category': r['category'], 'currency': r['currency'], 'amount_original': _dec(r['amount_original']),
              'amount_jpy': r['amount_jpy'], 'fx_rate': _dec(r['fx_rate']), 'payment_method': r['payment_method'],
              'payment_parts': null, 'store': r['store'], 'claim': r['claim'], 'note': r['note'], 'source': r['source'],
              'fixed_item': r['fixed_item'], 'month': r['month'],
            }
      ],
    };
  }

  static const knownSources = {'manual', 'receipt', 'chat', 'import', 'fixed'};

  /// Whether a companion entry still fits its CSV line (core rule): same date and yen amount; a foreign
  /// cell: same currency and original amount, no yen amount; a converted row: original x rate gives the
  /// line's yen again; a known source; a fixed row's item exists in this book.
  bool _fits(Map<String, Object?> en, Map<String, Object?> v) {
    if (en['date'] != v['date']) return false;
    if (!knownSources.contains(en['source'])) return false;
    if (en['fixed_item'] != null && !_l(st['fixed_items']).any((f) => f['id'] == en['fixed_item'])) return false;
    final cur = v['currency'] as String?;
    final orig = num.tryParse('${en['amount_original']}');
    if (cur != null) return en['currency'] == cur && en['amount_jpy'] == null && orig == v['amount'];
    if (en['amount_jpy'] != v['amount']) return false;
    if ((en['currency'] ?? 'JPY') == 'JPY') return true;
    final rate = num.tryParse('${en['fx_rate']}');
    return orig != null && rate != null && (orig * rate).round() == v['amount'];
  }

  static List<List<String>> parseCsv(String text) {
    if (text.startsWith('\ufeff')) text = text.substring(1);
    final out = <List<String>>[];
    var row = <String>[];
    final f = StringBuffer();
    var q = false;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (q) {
        if (c == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            f.write('"');
            i++;
          } else {
            q = false;
          }
        } else {
          f.write(c);
        }
      } else if (c == '"') {
        q = true;
      } else if (c == ',') {
        row.add(f.toString());
        f.clear();
      } else if (c == '\n' || c == '\r') {
        if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(f.toString());
        f.clear();
        out.add(row);
        row = [];
      } else {
        f.write(c);
      }
    }
    if (f.isNotEmpty || row.isNotEmpty) {
      row.add(f.toString());
      out.add(row);
    }
    return out;
  }

  String _unguard(String s) => RegExp(r"^'[=+\-@\t\r']").hasMatch(s) ? s.substring(1) : s;

  static const minorDigits = {'JPY': 0, 'USD': 2, 'EUR': 2};

  /// A foreign row posted in a month with a rate gets its yen amount; without one it is kept in its
  /// own currency (schema v5): amount_jpy and fx_rate null. No yen amount is made up.
  Map<String, Object?> _row(Map<String, Object?> src, String id, String source, String eventId, {String state = 'live'}) {
    final cur = src['currency'] ?? 'JPY';
    int? jpy;
    Object? rate;
    if (cur == 'JPY') {
      jpy = (src['amount_jpy'] as num).toInt();
    } else {
      final month = '${src['date']}'.substring(0, 7);
      rate = src['keep_currency'] == true ? null : _m(_m(st['fx_rates'])[cur] ?? {})[month];
      if (rate is num) jpy = ((src['amount_original'] as num) * rate).round();
    }
    return {
      'row_id': id, 'date': src['date'], 'category': src['category'], 'currency': cur,
      'amount_original': cur == 'JPY' ? jpy : src['amount_original'], 'amount_jpy': jpy, 'fx_rate': rate,
      'payment_method': src['payment_method'], 'store': src['store'] ?? '', 'claim': src['claim'] == true,
      'note': src['note'] ?? '', 'status': src['status'] ?? 'posted', 'source': source, 'event_id': eventId,
      'flag': null, 'state': state, 'fixed_item': src['fixed_item'], 'month': src['month'],
    };
  }

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    e = _m(_copy(e));
    calls.add('apply:${e['source']}');
    final id = '${e['event_id']}';
    final at = '${e['received']}';
    switch (e['source']) {
      case 'manual':
        _push('apply manual $id', at);
        final rows = _rows;
        for (final r in _l(e['rows'])) {
          if (!_cats.any((c) => c['id'] == r['category'])) throw FakeStoreError('invalid_input', 'category');
          rows.add(_row(r, _l(e['rows']).length == 1 ? id : '$id-${rows.length}', 'manual', id));
        }
        st['rows'] = rows;
        return {'event_id': id, 'outcome': 'added', 'duplicate_of': null, 'decisions_needed': []};
      case 'fixed':
        final item = _l(st['fixed_items']).firstWhere((f) => f['id'] == e['fixed_item']);
        _push('apply fixed $id', at);
        final month = '${e['month']}';
        final row = _row({
          'date': '$month-${'${item['day']}'.padLeft(2, '0')}', 'category': item['category'], 'currency': item['currency'],
          'amount_jpy': item['amount'], 'amount_original': item['amount_foreign'], 'payment_method': item['payment_method'],
          'store': item['label'], 'fixed_item': item['id'], 'month': month,
        }, id, 'fixed', id);
        st['rows'] = [..._rows, row];
        return {'event_id': id, 'outcome': 'added', 'duplicate_of': null, 'decisions_needed': []};
      case 'category':
        if (e['op'] == 'delete') {
          final c = _m(e['category']);
          final cats = _cats;
          final i = cats.indexWhere((x) => x['id'] == c['id']);
          if (i < 0) throw FakeStoreError('not_found', 'no category ${c['id']}');
          _push('apply category $id', at);
          final gone = cats.removeAt(i);
          st['categories'] = cats;
          st['deleted'] = [..._l(st['deleted']), {'id': gone['id'], 'label': gone['label'], 'reassigned_to': c['reassign_to']}];
          st['rows'] = [for (final r in _rows) r['category'] == c['id'] ? {...r, 'category': c['reassign_to']} : r];
          return {'event_id': id, 'outcome': 'applied', 'rows_changed': [], 'decisions_needed': []};
        }
        final c = _m(e['category']);
        _push('apply category $id', at);
        st['categories'] = [..._cats, {'id': c['id'], 'label': c['label'], 'parent': c['parent']}];
        return {'event_id': id, 'outcome': 'applied', 'decisions_needed': []};
      case 'rule':
        final r = _m(e['rule']);
        if (_l(st['rules']).any((x) => x['rule_id'] == r['rule_id'])) throw FakeStoreError('conflict', 'rule ${r['rule_id']} already exists');
        final cat = _m(r['action'] ?? {})['category'];
        if (!_cats.any((c) => c['id'] == cat)) throw FakeStoreError('invalid_input', 'rule: unknown category $cat');
        _push('apply rule $id', at);
        st['rules'] = [..._l(st['rules']), {...r, 'active': true}];
        return {'event_id': id, 'outcome': 'applied', 'decisions_needed': []};
      case 'import':
        return await _import(e, id, at);
    }
    throw FakeStoreError('invalid_input', 'source ${e['source']}');
  }

  /// The last import's file as read (the dry run's `preview`), null until the header was read.
  Map<String, Object?>? _read;

  /// Core pass15f `options.apply_settings`: the file's book-settings.json comes into the book first (one partial
  /// setup, then the deleted categories whose id and target are both live, then the active rules the book lacks),
  /// in the same undo step as the lines; a refused import leaves no settings behind. What the app did with its
  /// own calls before pass15f (book_exchange.dart settingsSetup / confirm), moved here as the core does it.
  Future<Map<String, Object?>> _importWithSettings(Map<String, Object?> e, String id, String at) async {
    final opts = _m(e['options'] ?? {});
    if (opts['apply_settings'] != true) return _importReal(e, id, at);
    final f = _m(e['file']);
    if (f['settings'] == null) throw FakeStoreError('invalid_input', "options.apply_settings needs file.settings (the export's book-settings.json)");
    final raw = f['settings'];
    final s = _m(raw is String ? jsonDecode(raw) : raw);
    final before = jsonEncode(st), undoLen = undo.length, undoId = _undoId, nCalls = calls.length;
    importsWithSettings++;
    try {
      final here = st['book_start'] as String?, there = s['book_start'] as String?;
      final cs = s['category_set'] is Map ? _m(s['category_set']) : const <String, Object?>{};
      final doc = <String, Object?>{
        'op': 'setup',
        'at': at,
        if (there != null && (here == null || there.compareTo(here) < 0)) 'book_start': there,
        if (st['classifier'] == null && s['classifier'] != null) 'classifier': s['classifier'],
        'category_set': {
          'id': st['set_id'] ?? cs['id'],
          'categories': [for (final c in _l(cs['categories'])) {'id': c['id'], 'label': c['label'], 'parent': c['parent']}],
        },
        'payment_methods': _l(s['payment_methods']),
        'budgets': _l(s['budgets']),
        'fx_rates': s['fx_rates'] is Map ? s['fx_rates'] : const {},
        'fixed_items': [
          for (final x in _l(s['fixed_items'])) {for (final en in x.entries) if (en.key != 'account') en.key: en.value},
        ],
      };
      doc.removeWhere((k, v) => (v is List && v.isEmpty) || (v is Map && v.isEmpty));
      if (_l(_m(doc['category_set'] ?? {'categories': []})['categories']).isEmpty) doc.remove('category_set');
      if (doc.length > 2) await op(doc);
      final live = {for (final c in _cats) c['id']};
      for (final d in _l(s['deleted_categories'])) {
        final to = d['reassigned_to'];
        if (!live.contains(d['id']) || !live.contains(to)) continue;
        await apply({'event_id': '$id-catdel-${d['id']}', 'received': at, 'source': 'category', 'op': 'delete',
            'category': {'id': d['id'], 'reassign_to': to}});
        live.remove(d['id']);
      }
      final have = {for (final r in _l(st['rules'])) r['rule_id']};
      for (final r in _l(s['rules'])) {
        if (r['active'] == false || have.contains(r['rule_id'])) continue;
        final rule = {for (final en in r.entries) if (en.key != 'active' && en.key != 'removed') en.key: en.value};
        await apply({'event_id': '$id-rule-${r['rule_id']}', 'received': at, 'source': 'rule', 'op': 'add', 'rule': rule});
      }
      calls.length = nCalls; // the core's own steps, not the app's calls
      final res = _importReal(e, id, at);
      // one undo step: the settings and the lines together, back to the book before the import
      undo.removeRange(0, undo.length - undoLen);
      _undoId = undoId;
      undo.insert(0, (++_undoId, 'apply import $id', at, before));
      // pass15g: `settings` only with apply_settings, the same in the dry run and the import
      return {...res, 'settings': ?settingsApplied};
    } catch (_) {
      st = _m(jsonDecode(before));
      undo.removeRange(0, undo.length - undoLen);
      _undoId = undoId;
      calls.length = nCalls;
      rethrow;
    }
  }

  /// Imports that brought the file's settings (core pass15f apply_settings), dry runs included.
  int importsWithSettings = 0;

  /// What the settings did, as a pass15g core reports it (the import answer's `settings`, with apply_settings
  /// only); null = not reported (pass15f). Set by tests of the preview's settings lines.
  Map<String, Object?>? settingsApplied;

  Future<Map<String, Object?>> _import(Map<String, Object?> e, String id, String at) async {
    final opts = _m(e['options'] ?? {});
    if (opts['dry_run'] != true) return _importWithSettings(e, id, at);
    // core pass15e: the real import inside a savepoint, rolled back
    final saved = jsonEncode(st), undoLen = undo.length, undoId = _undoId, companions = importedCompanions.length;
    _read = null;
    try {
      final real = await _importWithSettings({...e, 'options': {...opts}..remove('dry_run')}, id, at);
      return {...real, 'dry_run': true, 'preview': _read};
    } on FakeStoreError catch (x) {
      return {
        'dry_run': true, 'will_refuse': true, 'refusal': {'status': 2, 'code': x.code, 'message': x.message},
        'not_imported': x.notImported, if (_read != null) 'preview': _read,
      };
    } finally {
      st = _m(jsonDecode(saved));
      undo.removeRange(0, undo.length - undoLen);
      _undoId = undoId;
      importedCompanions.length = companions;
    }
  }

  Map<String, Object?> _importReal(Map<String, Object?> e, String id, String at) {
    final csv = '${_m(e['file'])['csv']}';
    final rj = _m(e['file'])['rows_json'];
    importedCompanions.add(rj);
    final companion = rj == null ? null : _m(rj is String ? jsonDecode(rj) : rj);
    final entries = {for (final x in _l(companion?['lines'])) x['line']: x};
    // core pass15d: an entry of the companion that does not fit is left out and listed in not_imported as
    // {location, code, reason} (codes and reason texts as recorded: test/fixtures/core_pass15/imports.json,
    // pass15d.json); never the whole file. The dry run gives the same list.
    final notImported = <Map<String, Object?>>[];
    Map<String, Object?> ni(Map<String, Object?> location, String code, String reason) => {'location': location, 'code': code, 'reason': reason};
    // (index in the section, entry): row ids keep the entry's index in the file (`<id>-p5`), as the core's do
    List<(int, Map<String, Object?>)> fitting(String section) {
      final out = <(int, Map<String, Object?>)>[];
      final v = companion?[section];
      if (v != null && v is! List) {
        notImported.add(ni({'file': 'rows_json', 'section': section, 'index': null}, 'malformed_section', 'rows_json.$section must be an array'));
        return out;
      }
      for (final (i, x) in ((v as List?) ?? const []).indexed) {
        final where = 'rows_json.$section[$i]';
        String? why, code;
        if (x is! Map) {
          (why, code) = ('$where must be an object', 'malformed_entry');
        } else {
          final pr = _m(x);
          final cur = pr['currency'] ?? 'JPY';
          final agree = cur != 'JPY' || num.tryParse('${pr['amount_original']}') == pr['amount_jpy'];
          if (pr['date'] is! String) {
            (why, code) = ("'date' must be a string", 'malformed_entry');
          } else if (!_cats.any((c) => c['id'] == pr['category'])) {
            why = "row $id-${section == 'pending' ? 'p' : 'h'}${i + 1}: category '${pr['category']}' is not in the active category set";
            code = 'does_not_fit';
          } else if (!agree) {
            (why, code) = ('$where: its amounts, rate, source or fixed item do not fit this book', 'does_not_fit');
          } else {
            out.add((i, pr));
          }
        }
        if (why != null) notImported.add(ni({'file': 'rows_json', 'section': section, 'index': i}, code!, why));
      }
      return out;
    }

    final pendingIn = fitting('pending');
    final heldIn = fitting('held');
    final opts = _m(e['options'] ?? {});
    final grid = parseCsv(csv).where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
    const need = ['日付', 'カテゴリ', '金額', '支払方法', '店舗'];
    if (grid.isEmpty || !need.every(grid.first.contains)) {
      throw FakeStoreError('invalid_input', 'import: the header row (line 1) has no column for date, category, amount, payment_method, store');
    }
    final h = grid.first;
    String col(List<String> r, String n) => h.contains(n) && h.indexOf(n) < r.length ? r[h.indexOf(n)] : '';
    final sha = sha256.convert(utf8.encode(csv)).toString();
    final same = _m(st['files'])[sha];
    final lines = <Map<String, Object?>>[];
    for (var i = 1; i < grid.length; i++) {
      final r = grid[i];
      final dm = RegExp(r'^(\d{4})[/-](\d{2})[/-](\d{2})$').firstMatch(col(r, '日付').trim());
      // core_pass9: a `9.99 USD` cell is read back as that row in its own currency (no yen amount)
      final fm = RegExp(r'^(-?\d+(?:\.\d+)?) ([A-Z]{3})$').firstMatch(col(r, '金額').trim());
      final foreignCur = fm == null || fm[2] == 'JPY' ? null : fm[2];
      final num? amount = foreignCur != null ? num.parse(fm![1]!) : int.tryParse(col(r, '金額').trim());
      final catL = _unguard(col(r, 'カテゴリ')), pmL = _unguard(col(r, '支払方法'));
      final cat = _cats.firstWhere((c) => c['label'] == catL || c['id'] == catL, orElse: () => {})['id'];
      final pm = _pms.firstWhere((p) => p['label'] == pmL || p['id'] == pmL, orElse: () => {})['id'];
      final reasons = [if (dm == null) 'unrecognised date: ${col(r, '日付')}', if (amount == null) 'unrecognised amount: ${col(r, '金額')}'];
      final unmapped = {
        if (cat == null) 'category': [catL],
        if (pm == null) 'payment_method': [pmL],
      };
      lines.add({
        'line': i + 1,
        'status': reasons.isNotEmpty ? 'rejected' : (unmapped.isNotEmpty ? 'held' : 'ok'),
        'reasons': reasons,
        'values': {
          'date': dm == null ? null : '${dm[1]}-${dm[2]}-${dm[3]}', 'category': catL, 'amount': amount, 'currency': ?foreignCur, 'payment_method': pmL,
          'claim': col(r, '請求').trim() == '1', 'store': _unguard(col(r, '店舗')), 'note': _unguard(col(r, 'メモ')),
        },
        'category_id': cat,
        'payment_method_id': pm,
        'unmapped': unmapped,
      });
    }
    _read = {
      'same_file_as': same, 'header_line': 1,
      'columns': {for (final (k, n) in const [('date', '日付'), ('category', 'カテゴリ'), ('amount', '金額'), ('payment_method', '支払方法'), ('claim', '請求'), ('store', '店舗'), ('note', 'メモ')]) if (h.contains(n)) k: n},
      'rows': _copy(lines),
    };
    if (importNeedsSchema != null) throw FakeStoreError('unsupported', 'this file needs schema $importNeedsSchema (run the migration)');
    // the core lists the unreadable CSV lines before the companion's entries
    for (final l in lines.reversed) {
      if (l['status'] != 'rejected') continue;
      final why = (l['reasons'] as List).cast<String>();
      notImported.insert(0, ni({'file': 'csv', 'line': l['line']}, why.first.contains('date') ? 'bad_date' : 'bad_amount', why.join('; ')));
    }
    if (companion != null) {
      for (final l in lines) {
        if (l['status'] == 'rejected') continue;
        final en = entries[l['line']];
        l['details'] = en != null && _fits(en, _m(l['values']));
      }
    }
    // held lines count too: they keep their entry and get the details when resolved
    Map<String, Object?> details() => {
          'restored': lines.where((l) => l['details'] == true).length,
          'restored_without_details': lines.where((l) => l['details'] == false).length,
          'pending': pendingIn.length,
        };
    if (same != null) {
      _push('apply import $id', at);
      return {'event_id': id, 'outcome': 'rejected_same_file', 'duplicate_of': same, 'lines': [], 'decisions_needed': []};
    }
    // our own export (with its companion, no on_reject) never refuses for a line; a plain CSV does by default
    final ownExport = companion != null && !opts.containsKey('on_reject');
    if (opts['on_reject'] != 'skip' && !ownExport && lines.any((l) => l['status'] == 'rejected')) {
      throw FakeStoreError('invalid_input', 'import: unreadable line',
          notImported: [for (final x in notImported) if (_m(x['location'])['file'] == 'csv') x]);
    }
    _push('apply import $id', at);
    st['files'] = {..._m(st['files']), sha: id};
    final out = <Map<String, Object?>>[], decisions = <Map<String, Object?>>[], held = <Map<String, Object?>>[];
    for (final l in lines) {
      final key = '$id/${l['line']}';
      if (l['status'] == 'rejected') continue;
      if (l['status'] == 'held') {
        held.add({'line': l['line'], 'key': key, 'unmapped': l['unmapped'], if (companion != null) 'details': l['details'] == true});
        continue;
      }
      final v = _m(l['values']);
      final cur = v['currency'] as String?;
      // count mode (pass15b default): no imported line is held as a duplicate
      final dup = cur != null || duplicatesMode != 'hold' ? null : _dupOf('${v['store']}', (v['amount'] as num).toInt(), '${v['date']}');
      final en = l['details'] == true ? entries[l['line']] : null;
      var row = _row({
        'date': v['date'], 'category': l['category_id'], 'payment_method': l['payment_method_id'],
        if (cur == null) 'amount_jpy': v['amount'] else ...{'currency': cur, 'amount_original': v['amount'], 'keep_currency': true},
        'store': v['store'], 'claim': v['claim'], 'note': v['note'],
      }, '$id-${l['line']}', en == null ? 'import' : '${en['source']}', key, state: dup == null ? 'live' : 'held');
      if (en != null) {
        // the fixed link is skipped when that month is already posted in this book
        final posted = en['fixed_item'] != null &&
            _rows.any((r) => r['state'] == 'live' && r['fixed_item'] == en['fixed_item'] && r['month'] == en['month']);
        row = {
          ...row,
          if (!posted) ...{'fixed_item': en['fixed_item'], 'month': en['month']},
          if (cur == null && (en['currency'] ?? 'JPY') != 'JPY') ...{
            'currency': en['currency'], 'amount_original': num.parse('${en['amount_original']}'), 'fx_rate': num.parse('${en['fx_rate']}'),
          },
        };
      }
      st['rows'] = [..._rows, row];
      if (dup == null) {
        out.add({'line': l['line'], 'key': key, 'outcome': 'added', 'duplicate_of': null, if (companion != null) 'details': l['details'] == true});
      } else {
        out.add({'line': l['line'], 'key': key, 'outcome': 'flagged_possible_duplicate', 'duplicate_of': dup['row_id'],
          if (companion != null) 'details': l['details'] == true});
        decisions.add({'key': key, 'duplicate_of': dup['row_id'], 'choices': ['keep', 'delete', 'replace']});
        st['decisions'] = {..._m(st['decisions']), key: row['row_id']};
      }
    }
    for (final (n, (i, pr)) in pendingIn.indexed) {
      final cur = '${pr['currency'] ?? 'JPY'}';
      st['rows'] = [
        ..._rows,
        {
          ..._row({
            ...pr, 'currency': cur, 'status': 'pending',
            'amount_original': cur == 'JPY' ? null : num.parse('${pr['amount_original']}'), 'keep_currency': pr['amount_jpy'] == null,
          }, '$id-p${i + 1}', '${pr['source'] ?? 'import'}', '$id/p${n + 1}'),
          if (cur != 'JPY' && pr['amount_jpy'] != null) ...{'amount_jpy': pr['amount_jpy'], 'fx_rate': num.tryParse('${pr['fx_rate']}')},
        }
      ];
    }
    // rows.json `held` (pass15b): rows held in the source book come back held, each a decision for later
    for (final (n, (i, h)) in heldIn.indexed) {
      final key = '$id/h${n + 1}';
      final row = _row({
        'date': h['date'], 'category': h['category'], 'payment_method': h['payment_method'], 'amount_jpy': h['amount_jpy'],
        'store': h['store'], 'claim': h['claim'], 'note': h['note'],
      }, '$id-h${i + 1}', '${h['source'] ?? 'import'}', key, state: 'held');
      st['rows'] = [..._rows, row];
      decisions.add({'key': key, 'outcome': 'flagged_possible_duplicate', 'duplicate_of': null, 'choices': ['keep', 'delete', 'replace']});
      st['decisions'] = {..._m(st['decisions']), key: row['row_id']};
    }
    if (schema6) _restoreArtifacts(companion, id);
    return {
      'event_id': id, 'outcome': 'added', 'duplicate_of': null, 'lines': out, 'decisions_needed': decisions,
      if (held.isNotEmpty) 'held': held,
      if (companion != null) 'details': details(),
      // core pass15d: the result's `rejected` list is gone; not_imported is the one list, absent when empty
      if (notImported.isNotEmpty) 'not_imported': notImported,
    };
  }

  /// Schema6 import: every new row gets its own artifact (`<event>/<line>`); with a v2 companion the restored
  /// rows naming the same exported artifact share one again, under the first such row's key, with the exported
  /// document (kind, image facts, lines, items, ...). A v1 companion (or none) leaves one artifact per line.
  void _restoreArtifacts(Map<String, Object?>? companion, String id) {
    final arts = _m(st['artifacts']);
    final exported = {for (final a in _l(companion?['artifacts'])) a['id']: a};
    final entries = {for (final x in _l(companion?['lines'])) x['line']: x};
    final byExported = <Object?, String>{};
    final rows = _rows;
    for (final r in rows) {
      final key = '${r['event_id']}';
      if (!key.startsWith('$id/') || r['artifact'] != null) continue;
      final line = int.tryParse(key.substring(id.length + 1));
      final ex = entries[line]?['artifact'];
      if (r['source'] != 'import' && ex != null && exported[ex] != null) {
        final aid = byExported.putIfAbsent(ex, () => key);
        r['artifact'] = aid;
        arts[aid] = {...exported[ex]!, 'id': aid};
      } else {
        r['artifact'] = key;
        arts[key] = {'id': key, 'kind': 'import', 'lines': [], 'items': [], 'adjustments': []};
      }
    }
    st['rows'] = rows;
    st['artifacts'] = arts;
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async {
    calls.add('decide:${d['decision']}');
    final rowId = _m(st['decisions'])[d['key']];
    if (rowId == null) throw FakeStoreError('not_found', 'no decision ${d['key']}');
    _push('decide ${d['key']} ${d['decision']}', '${d['at'] ?? ''}');
    st['rows'] = [
      for (final r in _rows)
        r['row_id'] == rowId ? {...r, 'state': d['decision'] == 'keep' ? 'live' : 'discarded', 'flag': 'possible_duplicate'} : r
    ];
    st['decisions'] = {..._m(st['decisions'])}..remove(d['key']);
    return {'key': d['key'], 'decision': d['decision']};
  }
}
