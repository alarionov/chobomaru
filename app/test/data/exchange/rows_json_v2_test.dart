// rows.json v2 (core store-and-periods.md "Export / import (chobo-rows-v2)", schema v6): the app writes the
// core's companion into the export unchanged (format, per-entry `artifact`, the `artifacts` documents with
// their lines and boxes), hands it back to the core unchanged on import, still reads v1 files, and the
// password flow is the same. Fake store: test/support/fake_exchange_store.dart (schema6).
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/chobo_zip.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/store/book_store.dart' show defaultSetup;
import 'package:flutter_test/flutter_test.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';

final now = DateTime(2027, 4, 10, 9, 30);

BookExchange ex(FakeExchangeStore s, {ProtectedContainer container = const PendingCoreContainer()}) => BookExchange(
    store: s, appVersion: '0.1.0-test', coreVersion: '{"core":"0.5.0"}', container: container, clock: () => now);

/// The receipt-like artifact of event m1: lines with boxes, image facts, items, an adjustment, sources.
Map<String, Object?> receiptArtifactDoc(String id) => {
      'id': id,
      'kind': 'receipt_photo',
      'file_sha256': 'ab' * 32,
      'image': 'present',
      'image_w': 1200,
      'image_h': 2400,
      'orientation': null,
      'added_at': at,
      'scan_date': '2027-03-01',
      'purchase_date': '2027-03-01',
      'time': null,
      'shop': 'スーパーA',
      'currency': 'JPY',
      'printed_total': 1200,
      'tax_8': 88,
      'tax_10': null,
      'main_category': 'food',
      'itemised': true,
      'lines': [
        {'text': 'スーパーA', 'box': [100, 50, 900, 150], 'row': 0, 'score': 0.99},
        {'text': '牛乳 ¥1,220', 'box': [100, 300, 700, 360], 'row': 1},
        {'text': '値引 -20', 'box': [100, 400, 700, 460], 'row': 2},
        {'text': '合計 ¥1,200', 'box': [100, 500, 700, 560], 'row': 3},
      ],
      'sources': {'total': [3], 'shop': [0], 'date': []},
      'items': [
        {'idx': 0, 'name': '牛乳', 'amount': 1220, 'qty': null, 'tax_rate': 8, 'category': 'food', 'origin': 'app', 'removed': null, 'price_lines': [1], 'name_lines': [1]}
      ],
      'adjustments': [
        {'idx': 0, 'label': '値引', 'amount': 20, 'tax_rate': 8, 'item_idx': 0, 'category': 'food', 'kind': 'receipt'}
      ],
    };

Future<FakeExchangeStore> v6Book() async {
  final s = await seededBook(store: FakeExchangeStore(schema6: true));
  (s.st['artifacts'] as Map)['m1'] = receiptArtifactDoc('m1');
  return s;
}

Map<String, Object?> rj(String text) => (jsonDecode(text) as Map).cast<String, Object?>();

void main() {
  test('export: rows.json is the core companion v2, unchanged (artifact per entry, artifacts with lines and boxes)', () async {
    final s = await v6Book();
    final f = await ex(s).buildExport();
    final a = ZipDecoder().decodeBytes(f.bytes);
    final member = utf8.decode(a.findFile(rowsJsonMember)!.readBytes()!);
    expect(jsonDecode(member), jsonDecode(jsonEncode(s.rowsJson())));
    final doc = rj(member);
    expect(doc['format'], 'chobo-rows-v2');
    final lines = (doc['lines'] as List).cast<Map>();
    expect(lines.every((l) => l.containsKey('artifact')), isTrue);
    expect(lines.firstWhere((l) => l['artifact'] == 'm1')['line'], 2);
    expect(((doc['pending'] as List).single as Map)['artifact'], 'm5');
    final art = ((doc['artifacts'] as List).single as Map).cast<String, Object?>();
    expect(art, receiptArtifactDoc('m1'));
    expect(art.containsKey('rows'), isFalse);
    expect(art.containsKey('derived'), isFalse);
    // the CSV member stays the spreadsheet CSV
    expect(utf8.decode(a.findFile(csvMember)!.readBytes()!).replaceFirst('\ufeff', ''), s.exportCsv().replaceFirst('\ufeff', ''));
  });

  test('import of a v2 file: the core gets the member text unchanged; the artifact comes back; re-export is the same', () async {
    final src = await v6Book();
    final file = await ex(src).buildExport();
    final dst = FakeExchangeStore(schema6: true);
    await dst.op({'op': 'setup', ...defaultSetup(DateTime(2027, 4, 10))});
    final x = ex(dst);
    final pkg = await x.decode(PickedFile(file.name, file.bytes));
    expect(rj(pkg.rowsJson!)['format'], 'chobo-rows-v2');
    final pv = await x.preview(pkg);
    expect((pv.restored, pv.restoredWithoutDetails, pv.pending), (5, 0, 1));
    await x.confirm(pv);
    expect(dst.importedCompanions.single, pkg.rowsJson, reason: 'passed through as the member JSON text');
    final arts = (await dst.op({'op': 'artifacts'}) as List).cast<Map>();
    final back = arts.singleWhere((a) => a['kind'] == 'receipt_photo');
    Map<String, Object?> strip(Map a) => {for (final e in a.cast<String, Object?>().entries) if (!{'id', 'added_at', 'rows'}.contains(e.key)) e.key: e.value};
    expect(strip(back), strip(receiptArtifactDoc('m1')));
    expect(back['rows'], hasLength(1));
    // re-exporting: the same companion apart from the artifact ids (the import's own keys)
    Map<String, Object?> noIds(Map<String, Object?> d) => jsonDecode(jsonEncode(d).replaceAllMapped(RegExp(r'"(artifact|id)":"[^"]*"'), (m) => '"${m[1]}":"x"')) as Map<String, Object?>;
    final again = rj((await ex(dst).coreMembers())[rowsJsonMember]!);
    final first = rj((await ex(src).coreMembers())[rowsJsonMember]!);
    expect(again['format'], 'chobo-rows-v2');
    List<Object?> receipts(Map<String, Object?> d) => [for (final a in (noIds(d)['artifacts'] as List).cast<Map>()) if (a['kind'] == 'receipt_photo') a];
    expect(receipts(again), receipts(first));
    expect(receipts(again), hasLength(1));
    expect((again['lines'] as List).length, (first['lines'] as List).length);
  });

  test('a v1 file still imports into a v6 book: details restored, one artifact per line', () async {
    final src = await seededBook(); // schema 4 fake: rows.json v1
    final file = await ex(src).buildExport();
    final dst = FakeExchangeStore(schema6: true);
    await dst.op({'op': 'setup', ...defaultSetup(DateTime(2027, 4, 10))});
    final x = ex(dst);
    final pkg = await x.decode(PickedFile(file.name, file.bytes));
    expect(rj(pkg.rowsJson!)['format'], 'chobo-rows-v1');
    expect(rj(pkg.rowsJson!).containsKey('artifacts'), isFalse);
    final pv = await x.preview(pkg);
    expect((pv.restored, pv.restoredWithoutDetails, pv.pending), (5, 0, 1));
    final r = await x.confirm(pv);
    expect(r.restored, 5);
    expect(dst.importedCompanions.single, pkg.rowsJson);
    final arts = (await dst.op({'op': 'artifacts'}) as List).cast<Map>();
    expect(arts.every((a) => a['kind'] == 'import' && (a['rows'] as List).length == 1), isTrue);
    expect(arts, hasLength(6));
  });

  test('password flow unchanged: a protected v2 export opens to the same rows.json', () async {
    const c = FakeProtectedContainer();
    final s = await v6Book();
    final f = await ex(s, container: c).buildExport(password: 'correct horse');
    expect(f.name, endsWith('.chobo.enc'));
    final x = ex(FakeExchangeStore(schema6: true), container: c);
    final picked = PickedFile(f.name, f.bytes);
    await expectLater(x.decode(picked), throwsA(isA<NeedsPassword>()));
    final pkg = await x.decode(picked, password: 'correct horse');
    expect(jsonDecode(pkg.rowsJson!), jsonDecode(jsonEncode(s.rowsJson())));
  });

  // core pass15b: rows.json has a `held` section; rows held in the source come back held. The app must not decide
  // them on confirm (it used to answer every decisions_needed with delete, dropping rows the file restores).
  test('rows held in the source come back held: counted in the preview, never decided by the import', () async {
    final s = await seededBook(store: FakeExchangeStore(schema6: true));
    final rows = (s.st['rows'] as List).cast<Map<String, Object?>>();
    final i = rows.indexWhere((r) => r['state'] == 'live' && r['source'] != 'fixed' && r['status'] != 'pending');
    rows[i] = {...rows[i], 'state': 'held', 'flag': 'possible_duplicate'};
    final file = await ex(s).buildExport();
    final dst = FakeExchangeStore(schema6: true);
    await dst.op({'op': 'setup', ...defaultSetup(DateTime(2027, 4, 10))});
    final x = ex(dst);
    final pv = await x.preview(await x.decode(PickedFile(file.name, file.bytes)));
    expect(pv.possibleDuplicates, 1);
    final r = await x.confirm(pv);
    expect(r.duplicates, 1);
    expect(dst.calls.where((c) => c.startsWith('decide:')), isEmpty);
    final back = (dst.st['rows'] as List).cast<Map>().where((r) => r['state'] == 'held').toList();
    expect(back, hasLength(1));
    expect(back.single['amount_jpy'], rows[i]['amount_jpy']);
  });
}
