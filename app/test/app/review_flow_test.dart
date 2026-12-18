// Save regression (finished receipts survive a relaunch in "To review"), bulk approvals ("Approve green" /
// "Approve all", Undo, every arrival counted), main categories, the split by category, and get_app_status.
// AppModel without FFI: a fake book behind ReceiptStore.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/dataset/dataset.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime;

/// A small in-memory book like the core's review flow: receipts become rows (row id = event id); every arrival
/// counts (pass15 default `duplicates: count`: no refusal, no hold; [duplicates] = 'hold' is the old v1 rule:
/// possible duplicates (same store, same total) held, the same receipt refused); `item_categories` split one event into `<id>-c<n>` rows
/// (parts in proportion to the item amounts, remainder to the main = largest part); the dry run answers the
/// allocation; `apply_batch` is one undo action and stores nothing for held ones; an undo journal.
class FakeBook implements LedgerApi {
  final rows = <Map<String, Object?>>[];
  final undo = <(int, String, List<Map<String, Object?>>, Set<String>)>[]; // (id, label, rows before, keys before)
  final events = <Map<String, Object?>>[];
  final ops = <Map<String, Object?>>[];
  final seenReceipts = <String>{};
  bool inBatch = false;
  int _ids = 0;

  /// Makes every split refused with this code (unsupported | unallocatable).
  String? refuseSplit;

  /// The book's setup key `duplicates` (core pass15): 'count' (default) or 'hold' (the v1 rules).
  String duplicates = 'count';

  List<Map<String, Object?>> _snap() => [for (final r in rows) {...r}];
  List<Map<String, Object?>> get live => rows.where((r) => r['state'] == 'live').toList();
  void _action(String label) => inBatch ? null : undo.insert(0, (++_ids, label, _snap(), {...seenReceipts}));

  static List<int> alloc(int total, List<int> w) {
    final sum = w.fold(0, (a, b) => a + b);
    final out = [for (final x in w) (x * total * 2 + sum) ~/ (2 * sum)];
    var big = 0;
    for (var i = 1; i < w.length; i++) {
      if (w[i] > w[big]) big = i;
    }
    out[big] += total - out.fold(0, (a, b) => a + b);
    return out;
  }

  /// The allocation of an event (items by category; no tax / discount handling here).
  Map<String, Object?> allocation(Map<String, Object?> e) {
    final row = ((e['rows'] as List).first as Map).cast<String, Object?>();
    final items = (((e['receipt'] as Map)['classify'] as Map)['items'] as List).cast<Map>();
    final cats = <String, (int, List<int>)>{};
    final ic = {for (final x in (e['item_categories'] as List? ?? const []).cast<Map>()) x['index'] as int: x['category'] as String};
    for (final (i, it) in items.indexed) {
      final c = ic[i] ?? row['category'] as String;
      final (a, l) = cats[c] ?? (0, <int>[]);
      cats[c] = (a + ((it['amount'] as num?) ?? 0).toInt(), [...l, i]);
    }
    final keys = cats.keys.toList();
    final total = row['amount_jpy'] as int;
    final itemSum = cats.values.fold(0, (a, v) => a + v.$1);
    final amounts = alloc(itemSum, [for (final k in keys) cats[k]!.$1]);
    var main = 0;
    for (var i = 1; i < keys.length; i++) {
      if (amounts[i] > amounts[main]) main = i;
    }
    amounts[main] += total - itemSum;
    // the core's step 0 for items without a tax rate: the receipt's only rate is assumed, else "rate unknown"
    final rates = {for (final it in items) if (it['tax_rate'] is num) (it['tax_rate'] as num).toInt()};
    final noRate = [for (final (i, it) in items.indexed) if (it['tax_rate'] == null) i];
    return {
      'mode': 'inclusive',
      'parts': [for (final (i, k) in keys.indexed) {'category': k, 'amount': amounts[i], 'items': cats[k]!.$2}],
      'main_category': keys[main],
      'unallocated': total - itemSum,
      if (noRate.isNotEmpty && rates.length == 1) 'rate_assumed': [for (final i in noRate) {'index': i, 'tax_rate': rates.single}],
      if (noRate.isNotEmpty && rates.length != 1) 'rate_unknown': noRate,
    };
  }

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    if (e['item_categories'] != null && refuseSplit != null) throw StateError('{"code":"$refuseSplit","message":"refused"}');
    if ((e['options'] as Map?)?['dry_run'] == true) return {'dry_run': true, 'event_id': e['event_id'], 'allocation': allocation(e)};
    events.add(e);
    final id = e['event_id'] as String;
    _action('apply ${e['source']} $id');
    final key = jsonEncode((e['receipt'] as Map?)?['ocr_lines']);
    final row = ((e['rows'] as List).first as Map).cast<String, Object?>();
    if (e['receipt'] != null && !seenReceipts.add(key) && duplicates == 'hold') return {'event_id': id, 'outcome': 'rejected_same_receipt', 'decisions_needed': []};
    final dup = duplicates != 'hold' ? null : live.where((r) => r['store'] == row['store'] && r['amount_jpy'] == row['amount_jpy']).firstOrNull;
    final state = dup == null ? 'live' : 'held';
    final split = e['item_categories'] == null ? null : allocation(e);
    final parts = (split?['parts'] as List?)?.cast<Map>() ?? const [];
    if (parts.length > 1) {
      for (final (i, p) in parts.indexed) {
        rows.add({...row, 'row_id': '$id-c${i + 1}', 'event_id': id, 'category': p['category'], 'amount_jpy': p['amount'], 'state': state});
      }
    } else {
      rows.add({...row, 'row_id': id, 'event_id': id, 'state': state, if (parts.length == 1) 'category': parts.single['category']});
    }
    if (dup != null) {
      return {
        'event_id': id,
        'outcome': 'flagged_possible_duplicate',
        'duplicate_of': dup['row_id'],
        'decisions_needed': [
          {'key': id, 'candidate': dup}
        ]
      };
    }
    return {'event_id': id, 'outcome': 'added', 'decisions_needed': [], 'allocation': ?split};
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async {
    _action('decide ${d['key']}');
    for (final r in rows.where((r) => r['event_id'] == d['key'])) {
      r['state'] = d['decision'] == 'keep' ? 'live' : 'discarded';
    }
    return {'outcome': 'applied'};
  }

  Future<Object?> op(Map<String, Object?> o) async {
    ops.add(o);
    switch (o['op']) {
      case 'undo_list':
        return [for (final (id, label, _, _) in undo) {'id': id, 'label': label}];
      case 'undo':
        final (_, _, before, keys) = undo.removeAt(0);
        rows
          ..clear()
          ..addAll(before);
        seenReceipts
          ..clear()
          ..addAll(keys);
        return {};
      case 'delete_row':
        _action('delete ${o['row_id']}');
        rows.firstWhere((r) => r['row_id'] == o['row_id'])['state'] = 'deleted';
        return {};
      case 'apply_batch':
        final evs = (o['events'] as List).cast<Map<String, Object?>>();
        final snap = _snap(), keys = {...seenReceipts};
        inBatch = true;
        final out = <Map<String, Object?>>[];
        var applied = 0;
        try {
          for (final e in evs) {
            final before = _snap(), k = {...seenReceipts};
            final r = await apply(e);
            if (r['outcome'] == 'added') {
              applied++;
              out.add({'event_id': e['event_id'], 'result': 'applied', 'outcome': r});
            } else {
              rows
                ..clear()
                ..addAll(before); // nothing stored for a held or rejected one
              seenReceipts
                ..clear()
                ..addAll(k);
              out.add({'event_id': e['event_id'], 'result': r['outcome'] == 'flagged_possible_duplicate' ? 'held' : 'rejected', 'outcome': r});
            }
          }
        } finally {
          inBatch = false;
        }
        if (applied > 0) undo.insert(0, (++_ids, 'apply_batch ${evs.length}', snap, keys));
        return {'applied': applied, 'held': out.where((x) => x['result'] == 'held').length, 'rejected': out.where((x) => x['result'] == 'rejected').length, 'events': out, 'undo': applied > 0};
      case 'classify':
        final store = '${(o['receipt'] as Map)['store']}';
        return {'label': store.contains('パン') ? 'dining_out' : 'daily_goods', 'dominant': 'daily_goods', 'items': [{'index': 0, 'category': 'daily_goods', 'set': 'builtin', 'rule': 'b1'}]};
      case 'categories':
        return {
          'categories': [
            for (final (id, label) in defaultCategories) {'id': id, 'label': label},
            {'id': 'housing', 'label': '住居費', 'fixed': true},
            {'id': 'utilities', 'label': '光熱費', 'fixed': true},
          ]
        };
    }
    throw StateError('op ${o['op']}');
  }

  ReceiptStore get store => ReceiptStore(ledger: this, op: op);
}

const _accept = 'test/fixtures/result_accept.json';
const _ask = 'test/fixtures/result_ask.json';

/// An earlier session's data-set folder.
Directory folder(Dirs d, String name, {String? result, String status = 'accept', Map<String, Object?>? fin, String merchant = ''}) {
  final dir = Directory('${d.root.path}/dataset/$name')..createSync(recursive: true);
  File('${dir.path}/original.jpg').writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9, ...utf8.encode(name)]);
  File('${dir.path}/ocr-ppocr.json').writeAsStringSync(jsonEncode({'engine': 'ppocr', 'lines': [{'text': name}, {'text': '合計 ¥1,569'}]}));
  if (result != null) {
    final r = jsonDecode(File(result).readAsStringSync()) as Map<String, Object?>;
    if (merchant.isNotEmpty) (r['receipt'] as Map)['merchant'] = merchant;
    File('${dir.path}/result.json').writeAsStringSync(jsonEncode(r));
  }
  if (fin != null) File('${dir.path}/final.json').writeAsStringSync(jsonEncode(fin));
  File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({
    'status': status,
    'processed_at_utc': '${name.substring(0, 4)}-${name.substring(4, 6)}-${name.substring(6, 8)}T${name.substring(9, 11)}:00:00.000Z',
    'ocr': {'engine': 'ppocr'},
  }));
  return dir;
}

AppModel launch(Dirs d, FakeBook book) => AppModel(gate: ModelGate(), 
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => FakeRuntime(),
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {'engine': e, 'lines': []},
        receiptStore: () => book.store,
        // the working copies live in this test's own folder, never the shared system temp (chobo-scans/ there is
        // swept at every launch) and without path_provider's platform channel
        tempDirs: () async => [Directory('${d.base.path}/tmp')..createSync(recursive: true)],
      ),
    );

String name(Processed p) => p.datasetDir!.split(RegExp(r'[/\\]')).last;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('relaunch: finished unsaved receipts return to "To review"; saved / discarded stay read-only history', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept); // accept, never saved
    folder(d, '20261202T090000Z-bbbbbbbb', result: _ask, status: 'ask'); // ask, never saved
    folder(d, '20261203T090000Z-cccccccc', status: 'not_receipt', result: null); // no result.json: history (error)
    final nr = folder(d, '20261204T090000Z-dddddddd', status: 'not_receipt');
    File('${nr.path}/result.json').writeAsStringSync(jsonEncode({'decision': 'not_receipt', 'receipt': null}));
    folder(d, '20261205T090000Z-eeeeeeee', result: _accept, fin: {'discarded': false, 'confirmed_at': '2026-12-05T10:00:00+09:00'});
    folder(d, '20261206T090000Z-ffffffff', result: _accept, fin: {'discarded': true});
    folder(d, '20261207T090000Z-99999999', status: 'processing'); // killed mid-reading: "Process again"
    // the same receipt again: final.json written, but the book did not take it (never reported as saved)
    folder(d, '20261205T100000Z-12121212', result: _accept, fin: {'discarded': false, 'store_result': {'outcome': 'rejected_same_receipt'}});
    final m = launch(d, FakeBook());
    await m.init();
    expect(m.items.map(name), ['20261204T090000Z-dddddddd', '20261202T090000Z-bbbbbbbb', '20261201T090000Z-aaaaaaaa']);
    for (final it in m.items) {
      expect(it.history, isFalse);
      expect(it.finished, isTrue);
      expect(it.reviewed, isNull);
    }
    expect([for (final it in m.items) it.status], ['not_receipt', 'ask', 'accept']);
    expect(m.history.map(name), ['20261206T090000Z-ffffffff', '20261205T100000Z-12121212', '20261205T090000Z-eeeeeeee', '20261203T090000Z-cccccccc']);
    expect([for (final it in m.history) it.finalState], ['discarded', 'not_saved', 'saved', null]);
    expect(m.interrupted.single.folder, endsWith('20261207T090000Z-99999999'));
  });

  test('relaunch -> save -> Book row; the next launch shows it as saved history', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    final it = m.items.single;
    expect(m.categoryOf(it), 'daily_goods'); // the classifier's label is the main category
    final a = await m.approve(all: false);
    expect(a.saved.single.$1, same(it));
    expect(book.live.single['amount_jpy'], 1569);
    expect(book.live.single['category'], 'daily_goods');
    final fin = jsonDecode(File('${it.datasetDir}/final.json').readAsStringSync()) as Map;
    expect(fin['discarded'], isFalse);
    expect((fin['store_result'] as Map)['outcome'], 'added');
    expect(it.reviewed, 'saved');
    final m2 = launch(d, book);
    await m2.init();
    expect(m2.items, isEmpty);
    expect(m2.history.single.finalState, 'saved');
  });

  test('count everything (core default): Approve green counts a possible duplicate in the same batch, one undo action, no decide', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
    folder(d, '20261202T090000Z-bbbbbbbb', result: _accept); // same shop, same total: a possible duplicate
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    final g = await m.approve(all: false);
    expect(book.undo.single.$2, 'apply_batch 2', reason: 'both in the one batch: no second apply, no keep');
    expect(book.undo.where((u) => u.$2.startsWith('decide')), isEmpty);
    expect(g.saved.map((s) => name(s.$1)), containsAll(['20261201T090000Z-aaaaaaaa', '20261202T090000Z-bbbbbbbb']));
    expect(book.rows.where((r) => r['state'] == 'live' || r['state'] == 'held' || r['state'] == null).length, 2);
    for (final (it, _) in g.saved) {
      expect(it.reviewed, 'saved');
      expect(File('${it.datasetDir}/final.json').existsSync(), isTrue);
    }
    expect(m.approvable(all: false), isEmpty);
  });

  test('Approve green saves accept only; Approve all includes the questioned', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
    folder(d, '20261203T090000Z-cccccccc', result: _ask, status: 'ask');
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    expect(m.approvable(all: false).length, 1);
    expect(m.approvable(all: true).length, 2);
    final g = await m.approve(all: false);
    expect(name(g.saved.single.$1), '20261201T090000Z-aaaaaaaa');
    expect(book.undo.single.$2, 'apply_batch 1'); // the whole approval is one undo action
    expect(m.approvable(all: false), isEmpty);
    final all = await m.approve(all: true);
    expect(all.saved.map((s) => name(s.$1)), ['20261203T090000Z-cccccccc']);
    expect(book.live.map((r) => r['amount_jpy']), [1569, 680]);
    expect(book.live.last['category'], 'dining_out');
  });

  test('fixed-cost categories (住居費, 光熱費, ...) are never offered for a receipt or an item', () async {
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    final ids = [for (final (id, _) in m.categoryChoices) id];
    expect(ids, [for (final (id, _) in defaultCategories) id]);
    expect(ids, isNot(contains('housing')));
    expect(await book.store.categories(), isNot(contains(('utilities', '光熱費'))));
  });

  test('the main-category chip: the approval files the receipt under it', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    m.setCategory(m.items.single, 'hobbies');
    await m.approve(all: false);
    expect(book.live.single['category'], 'hobbies');
  });

  test('Undo of an approval: the batch is ONE store undo; the receipts are back in "To review", saveable again', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
    folder(d, '20261203T090000Z-cccccccc', result: _ask, status: 'ask');
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    final a = await m.approve(all: true);
    expect(book.live.length, 2);
    expect(book.undo.map((u) => u.$2), ['apply_batch 2']);
    expect(await m.undoApproval(a), 2);
    expect(book.rows, isEmpty);
    expect(book.undo, isEmpty);
    expect(book.ops.where((o) => o['op'] == 'undo').length, 1);
    for (final it in m.items) {
      expect(it.reviewed, isNull);
      expect(File('${it.datasetDir}/final.json').existsSync(), isFalse);
    }
    expect((await m.approve(all: true)).saved.length, 2);
  });

  test('Undo after another write: delete_row instead of undoing someone else\'s step', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    final a = await m.approve(all: false);
    await book.apply({'event_id': 'manual-1', 'source': 'manual', 'rows': [{'store': 'x', 'amount_jpy': 5}]});
    await m.undoApproval(a);
    expect(book.rows.firstWhere((r) => r['row_id'] == a.saved.single.$2)['state'], 'deleted');
    expect(book.live.single['row_id'], 'manual-1');
    expect(a.saved.single.$1.reviewed, 'discarded');
  });

  test('split by category: item_categories in the receipt event; the core posts the parts as ONE event and ONE undo', () async {
    final book = FakeBook();
    final s = book.store;
    final r = ConfirmedReceipt(merchant: 'A', date: '2026-05-28', total: 1000, category: 'daily_goods', items: [
      {'name': '歯ブラシ', 'amount': 198, 'tax_rate': 10},
      {'name': '乾電池', 'amount': 548, 'tax_rate': 10},
      {'name': 'ノート', 'amount': 165, 'tax_rate': 10},
    ]);
    final ic = itemCategoriesOf(['daily_goods', 'hobbies', 'daily_goods'], 'daily_goods');
    expect(ic, [
      {'index': 1, 'category': 'hobbies'}
    ]);
    expect(itemCategoriesOf(['food', 'food'], 'food'), isEmpty); // one category: no split at all
    const lines = ['A', '合計 1000'];
    // the preview: the same event as a dry run, nothing written
    final pv = await s.preview(reviewEvent(r: r, ocrLines: lines, eventId: 'preview', now: DateTime(2026, 5, 28), itemCategories: ic));
    expect([for (final p in pv.parts) (p.category, p.amount)], [('daily_goods', 363), ('hobbies', 637)]);
    expect(pv.unallocated, 89);
    expect(pv.main, 'hobbies');
    expect(book.rows, isEmpty);
    Map<String, Object?>? fin;
    final o = await saveReceipt(
        store: s, r: r, original: const {}, ocrLines: lines, imageSha: null, now: DateTime(2026, 5, 28, 10), writeFinal: (f) async => fin = f, itemCategories: ic);
    expect(o.added, isTrue);
    expect([for (final r in book.live) (r['row_id'], r['category'], r['amount_jpy'])],
        [('${o.eventId}-c1', 'daily_goods', 363), ('${o.eventId}-c2', 'hobbies', 637)]);
    expect(book.undo.map((u) => u.$2), ['apply receipt ${o.eventId}']); // one undo step
    expect(book.events.single['item_categories'], ic);
    expect(((book.events.single['receipt'] as Map)['classify'] as Map)['items'], hasLength(3));
    expect(fin!['item_categories'], ic);
  });

  test('a split the core refuses (unallocatable / unsupported): saved unsplit, and the app says so', () async {
    final book = FakeBook()..refuseSplit = 'unallocatable';
    final r = ConfirmedReceipt(merchant: 'A', date: '2026-05-28', total: 500, category: 'food', items: [
      {'name': 'x', 'amount': 300, 'tax_rate': 8},
      {'name': 'y', 'amount': 200, 'tax_rate': 8},
    ]);
    final o = await saveReceipt(
        store: book.store,
        r: r,
        original: const {},
        ocrLines: const ['A'],
        imageSha: null,
        now: DateTime(2026, 5, 28),
        writeFinal: (_) async {},
        itemCategories: const [
          {'index': 1, 'category': 'treats'}
        ]);
    expect(o.added, isTrue);
    expect(o.splitRefused, 'unallocatable');
    expect(o.storeResult['split_refused'], 'unallocatable');
    expect([for (final r in book.live) (r['category'], r['amount_jpy'])], [('food', 500)]);
    expect(book.events.single.containsKey('item_categories'), isFalse);
  });

  test('get_app_status: counts, recent states (waiting, saved, discarded), model and tasks', () async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: _accept, merchant: 'A店');
    folder(d, '20261202T090000Z-bbbbbbbb', result: _ask, status: 'ask', merchant: 'B店');
    final today = DateTime.now().toIso8601String();
    folder(d, '20261203T090000Z-cccccccc', result: _accept, merchant: 'C店', fin: {'discarded': false, 'confirmed_at': today});
    folder(d, '20261204T090000Z-dddddddd', result: _accept, merchant: 'D店', fin: {'discarded': true});
    folder(d, '20261130T090000Z-eeeeeeee', result: _accept, merchant: 'E店', fin: {'discarded': false, 'confirmed_at': '2026-11-30T10:00:00+09:00'});
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    await m.approve(all: false); // A: approved now
    final s = await m.appStatus();
    final sc = s['scanning'] as Map;
    expect(sc['processing'], 0);
    expect(sc['waiting_review'], 1); // B
    expect(sc['saved_today'], 2); // A (now) and C (confirmed today)
    final recent = (sc['recent'] as List).cast<Map>();
    expect([for (final r in recent) (r['shop'], r['decision'], r['state'])], [
      ('B店', 'ask', 'waiting'),
      ('A店', 'accept', 'saved'),
      ('D店', 'accept', 'discarded'),
      ('C店', 'accept', 'saved'),
      ('E店', 'accept', 'saved'),
    ]);
    expect(recent[1]['total'], 1569);
    expect(recent[1]['date'], '2026-05-28');
    expect(s['model'], {'state': 'missing', 'addon': 'absent'});
    expect(s['tasks'], isEmpty);
  });

  test('an item with no tax rate typed: left out of the event (the core refuses a null), split still previews', () {
    final r = ConfirmedReceipt(merchant: 'A', date: '2026-05-28', total: 1000, category: 'transport', items: [
      {'name': 'タクシー', 'amount': 800, 'tax_rate': 10},
      {'name': '手数料', 'amount': 200, 'tax_rate': null},
    ]);
    final e = reviewEvent(r: r, ocrLines: const ['A'], eventId: 'preview', now: DateTime(2026, 5, 28),
        itemCategories: itemCategoriesOf(['transport', 'other'], 'transport'));
    final items = ((e['receipt'] as Map)['classify'] as Map)['items'] as List;
    expect(items[1], {'name': '手数料', 'amount': 200});
    expect(items[0], {'name': 'タクシー', 'amount': 800, 'tax_rate': 10});
    expect(jsonEncode(e).contains('null'), isFalse);
    // a refusal for an unusable item value is said plainly and saves unsplit, like the other two
    expect(splitRefusal(StateError('{"code":"invalid_input","message":"\'tax_rate\' must be an integer"}')), 'invalid_input');
    expect(splitRefusal(StateError('{"code":"io_error"}')), isNull);
  });

  test('allocation without tax rates: rate_assumed / rate_unknown are read (absent keys: empty)', () {
    final a = Allocation.fromJson({
      'mode': 'inclusive', 'parts': [], 'main_category': 'food', 'unallocated': 0,
      'rate_assumed': [{'index': 1, 'tax_rate': 8}], 'rate_unknown': [2, 3],
    });
    expect(a.rateAssumed, {1: 8});
    expect(a.rateUnknown, [2, 3]);
    final b = Allocation.fromJson({'mode': 'inclusive', 'parts': [], 'main_category': 'food', 'unallocated': 0});
    expect(b.rateAssumed, isEmpty);
    expect(b.rateUnknown, isEmpty);
  });

  test('same photo read in both OCR line modes: identical event ocr_lines (same-receipt key input) and classifier lines', () async {
    final ocr = File('test/fixtures/ocr_ppocr_synth1.json').readAsStringSync();
    final perBox = ocrLinesOf(jsonDecode(ocr) as Map<String, Object?>);
    final items = <String, Processed>{};
    for (final (n, join) in [('20261201T090000Z-aaaaaaaa', false), ('20261202T090000Z-bbbbbbbb', true)]) {
      final dir = folder(d, n, result: _accept);
      File('${dir.path}/ocr-ppocr.json').writeAsStringSync(ocr);
      final meta = jsonDecode(File('${dir.path}/meta.json').readAsStringSync()) as Map;
      (meta['ocr'] as Map)['join_rows'] = join;
      File('${dir.path}/meta.json').writeAsStringSync(jsonEncode(meta));
    }
    final book = FakeBook();
    final m = launch(d, book);
    await m.init();
    for (final it in m.items) {
      items[name(it)] = it;
    }
    final off = items['20261201T090000Z-aaaaaaaa']!, on = items['20261202T090000Z-bbbbbbbb']!;
    expect([off.ocrJoinRows, on.ocrJoinRows], [false, true]);
    expect(on.modelLines.length, lessThan(off.modelLines.length)); // the model input differs
    expect(on.ocrLines, perBox); // the correction page's event lines
    expect(off.ocrLines, perBox);
    await m.approve(all: true);
    final evLines = [for (final e in book.events) if (e['receipt'] != null) (e['receipt'] as Map)['ocr_lines']];
    expect(evLines, hasLength(2));
    expect(evLines[0], perBox);
    expect(evLines[1], evLines[0]);
    final clfLines = [for (final o in book.ops) if (o['op'] == 'classify') (o['receipt'] as Map)['lines']];
    expect(clfLines, hasLength(2));
    expect(clfLines[1], clfLines[0]);
    expect(clfLines[0], perBox);
  });

  test('final.json of a refused save (same receipt) names no event: event_id null, state rejected_same_receipt, in step with meta', () {
    final r = ConfirmedReceipt(merchant: 'A', date: '2026-05-28', total: 1569, category: 'daily_goods', items: const []);
    final now = DateTime(2026, 12, 12, 19, 50);
    final rejected = finalJson(r: r, original: const {}, confirmedAt: now, eventId: 'rcpt-20261212T195007812-9fe47eb6', storeResult: {
      'event_id': 'rcpt-20261212T195007812-9fe47eb6',
      'outcome': 'rejected_same_receipt',
      'duplicate_of': 'rcpt-20261212T194917209-9fe47eb6-1',
      'decisions_needed': <Object?>[],
    });
    expect(rejected['event_id'], isNull);
    expect(rejected['state'], 'rejected_same_receipt');
    expect((rejected['store_result'] as Map).containsKey('event_id'), isFalse);
    expect((rejected['store_result'] as Map)['duplicate_of'], 'rcpt-20261212T194917209-9fe47eb6-1');
    expect(finalSaveFields(rejected), {'saved': false, 'event_id': null});
    final added = finalJson(r: r, original: const {}, confirmedAt: now, eventId: 'rcpt-x-1', storeResult: {'event_id': 'rcpt-x-1', 'outcome': 'added'});
    expect([added['event_id'], added['state']], ['rcpt-x-1', 'saved']);
    expect(finalSaveFields(added), {'saved': true, 'event_id': 'rcpt-x-1'});
    final held = finalJson(r: r, original: const {}, confirmedAt: now, eventId: 'rcpt-x-2', storeResult: {'event_id': 'rcpt-x-2', 'outcome': 'flagged_possible_duplicate'});
    expect([held['event_id'], held['state']], ['rcpt-x-2', 'held_possible_duplicate']);
    final err = finalJson(r: r, original: const {}, confirmedAt: now, storeResult: {'error': 'store not open'});
    expect([err['event_id'], err['state']], [null, 'error']);
  });

  group('meta.json saved / event_id (eval private_set.py reads event_id)', () {
    Map meta(String dir) => jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map;

    test('plain save (approval): the event id and saved true; other meta fields kept', () async {
      final dir = folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
      final m = launch(d, FakeBook());
      await m.init();
      final a = await m.approve(all: false);
      final id = a.saved.single.$2;
      expect(id, startsWith('rcpt-'));
      expect(meta(dir.path)['event_id'], id);
      expect(meta(dir.path)['saved'], isTrue);
      expect(meta(dir.path)['status'], 'accept');
      expect((jsonDecode(File('${dir.path}/final.json').readAsStringSync()) as Map)['event_id'], id); // final.json as before
    });

    test('split save: one event id for the receipt, not one per row', () async {
      final dir = folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
      final book = FakeBook();
      final r = ConfirmedReceipt(merchant: 'A', date: '2026-05-28', total: 1000, category: 'daily_goods', items: [
        {'name': '歯ブラシ', 'amount': 198, 'tax_rate': 10},
        {'name': '乾電池', 'amount': 548, 'tax_rate': 10},
      ]);
      final o = await saveReceipt(
          store: book.store,
          r: r,
          original: const {},
          ocrLines: const ['A', '合計 1000'],
          imageSha: null,
          now: DateTime(2026, 5, 28, 10),
          writeFinal: DatasetFolder.at(dir).writeFinal,
          itemCategories: itemCategoriesOf(['daily_goods', 'hobbies'], 'daily_goods'));
      expect(book.live, hasLength(2)); // two rows
      expect(meta(dir.path)['event_id'], o.eventId); // one id, a string
      expect(meta(dir.path)['saved'], isTrue);
    });

    test('re-save updates: undo clears it, the next save records the new id', () async {
      final dir = folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
      final m = launch(d, FakeBook());
      await m.init();
      final a = await m.approve(all: true);
      expect(meta(dir.path)['event_id'], a.saved.single.$2);
      await m.undoApproval(a);
      expect([meta(dir.path)['saved'], meta(dir.path)['event_id']], [false, null]);
      await Future<void>.delayed(const Duration(milliseconds: 10)); // a later save time: a new event id
      final b = await m.approve(all: true);
      expect(b.saved.single.$2, isNot(a.saved.single.$2));
      expect([meta(dir.path)['saved'], meta(dir.path)['event_id']], [true, b.saved.single.$2]);
      // a held duplicate decided later: final.json rewritten, meta follows
      final held = {'discarded': false, 'event_id': 'rcpt-x', 'store_result': {'event_id': 'rcpt-x', 'outcome': 'flagged_possible_duplicate'}};
      await DatasetFolder.at(dir).writeFinal(held);
      expect([meta(dir.path)['saved'], meta(dir.path)['event_id']], [false, 'rcpt-x']);
      await DatasetFolder.at(dir).writeFinal({...held, 'store_result': {...held['store_result'] as Map, 'decision': 'keep'}});
      expect([meta(dir.path)['saved'], meta(dir.path)['event_id']], [true, 'rcpt-x']);
    });

    test('not saved: discarded, rejected as the same receipt, store error -> saved false, no event id', () async {
      final dir = folder(d, '20261201T090000Z-aaaaaaaa', result: _accept);
      final m = launch(d, FakeBook());
      await m.init();
      await m.markReviewed(m.items.single, 'discarded');
      expect([meta(dir.path)['saved'], meta(dir.path)['event_id']], [false, null]);
      expect(finalSaveFields({'discarded': false, 'event_id': 'rcpt-y', 'store_result': {'outcome': 'rejected_same_receipt'}}),
          {'saved': false, 'event_id': null});
      expect(finalSaveFields({'discarded': false, 'event_id': null, 'store_result': {'error': 'store not open'}}), {'saved': false, 'event_id': null});
      expect(finalSaveFields(null), {'saved': false, 'event_id': null});
    });
  });
}
