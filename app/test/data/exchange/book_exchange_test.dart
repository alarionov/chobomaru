// Export / Import round trip and refusals with the faithful fake store (test/support/fake_exchange_store.dart).
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/data/exchange/chobo_zip.dart';
import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/l10n/app_localizations_en.dart';
import 'package:chobomaru/l10n/app_localizations_ja.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/core_pass15.dart';
import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';

final now = DateTime(2027, 4, 10, 9, 30);

BookExchange ex(FakeExchangeStore s, {ProtectedContainer container = const PendingCoreContainer()}) => BookExchange(
    store: s, appVersion: '0.1.0-test', coreVersion: '{"core":"0.4.0"}', container: container, clock: () => now);

List<String> rowKeys(FakeExchangeStore s) => [
      for (final r in s.st['rows'] as List)
        if ((r as Map)['state'] == 'live' && r['status'] == 'posted')
          '${r['date']}|${r['category']}|${r['amount_jpy']}|${r['payment_method']}|${r['store']}|${r['claim']}|${r['note']}'
    ]..sort();

/// The package as a file from before rows.json.
BookPackage withoutRowsJson(BookPackage p) =>
    BookPackage(members: {...p.members}..remove(rowsJsonMember), settings: p.settings, meta: p.meta);

/// A store whose core has no export_book (core_pass9).
class NoExportBookStore extends FakeExchangeStore {
  @override
  Future<Object?> op(Map<String, Object?> o) async {
    if (o['op'] == 'export_book') {
      calls.add('op:export_book');
      throw FakeStoreError('invalid_input', 'unknown op export_book');
    }
    return super.op(o);
  }
}

void main() {
  test('round trip: export -> fresh book (after delete all) -> preview -> confirm restores rows and settings', () async {
    final src = await seededBook();
    final file = await ex(src).buildExport();
    expect(file.name, 'chobomaru-book-2027-04-10.chobo.zip');
    expect(file.rows, 5); // 4 posted manual rows (the pending one is left out) + the fixed month

    final dst = await freshBook();
    final x = ex(dst);
    final pkg = await x.decode(PickedFile(file.name, file.bytes));
    final pv = await x.preview(pkg);
    expect(pv.rows, 5);
    expect(pv.held, 0);
    expect(pv.firstDate, '2027-03-01');
    expect(pv.lastDate, '2027-03-27');
    expect(pv.total, 1200 + 800 + 3000 - 500 + 80000);
    expect(pv.foreignTotals, isEmpty);
    expect(pv.possibleDuplicates, 0);
    expect(pv.settingsCounts, {'categories': 14, 'rules': 1, 'budgets': 2, 'payment_methods': 5, 'fixed_items': 2, 'fx_rates': 0});
    expect(rowKeys(dst), isEmpty, reason: 'preview writes nothing');

    final r = await x.confirm(pv);
    expect(r.added, 5);
    expect(r.duplicates, 0);
    expect(r.undoLabel, startsWith('apply import import-20270410T'));
    expect(rowKeys(dst), rowKeys(src));

    final cs = (await dst.op({'op': 'categories'}))! as Map;
    final want = ((await src.op({'op': 'categories'}))! as Map);
    expect(cs['categories'], want['categories']);
    expect((cs['deleted'] as List).map((d) => (d as Map)['id']), ['children']);
    for (final o in ['rules', 'budgets', 'payment_methods']) {
      expect(await dst.op({'op': o}), await src.op({'op': o}), reason: o);
    }
    expect(((await dst.op({'op': 'fixed_items'}))! as Map)['fixed_items'], ((await src.op({'op': 'fixed_items'}))! as Map)['fixed_items']);
    expect(dst.st['fx_rates'], isEmpty); // currencies stay separate: no rates travel (optional member, empty)
    expect(dst.st['book_start'], '2026-10-01');
  });

  test('an older file without rows.json still imports, as the CSV alone (source and pending not carried)', () async {
    final src = await seededBook();
    final file = await ex(src).buildExport();
    final dst = await freshBook();
    final x = ex(dst);
    final pkg = withoutRowsJson(await x.decode(PickedFile(file.name, file.bytes)));
    final pv = await x.preview(pkg);
    expect((pv.restored, pv.restoredWithoutDetails, pv.pending), (0, 0, 0));
    final r = await x.confirm(pv);
    expect(r.added, 5);
    expect(rowKeys(dst), rowKeys(src));
    final rows = [for (final r in dst.st['rows'] as List) (r as Map).cast<String, Object?>()];
    expect(rows.map((r) => r['source']).toSet(), {'import'});
    expect(rows.any((r) => r['store'] == '未確定の店'), isFalse);
    expect(rows.any((r) => r['fixed_item'] != null), isFalse);
    expect(dst.undo.length, lessThan(src.undo.length + 10)); // history is the import's own steps, not the source's
    final event = dst.calls.where((c) => c == 'apply:import');
    expect(event, isNotEmpty);
  });

  test('rows.json round trip: source, pending rows, fixed months and converted rates survive', () async {
    final src = await seededBook();
    await src.op({'op': 'setup', 'fx_rates': {'USD': {'2027-03': 150.5}}});
    await src.apply({'event_id': 'conv', 'received': at, 'source': 'manual', 'rows': [
      {'date': '2027-03-12', 'category': 'other', 'currency': 'USD', 'amount_original': 9.99, 'payment_method': 'card', 'store': 'Example Shop', 'claim': false, 'note': '', 'status': 'posted'}
    ]});
    final file = await ex(src).buildExport();
    final dst = await freshBook();
    final x = ex(dst);
    final pkg = await x.decode(PickedFile(file.name, file.bytes));
    expect(pkg.rowsJson, isNotNull);
    final pv = await x.preview(pkg);
    expect((pv.restored, pv.restoredWithoutDetails, pv.pending), (6, 0, 1));
    expect(rowKeys(dst), isEmpty, reason: 'preview writes nothing');
    final r = await x.confirm(pv);
    expect((r.restored, r.restoredWithoutDetails, r.pending), (6, 0, 1));
    expect(dst.st['fx_rates'], isEmpty, reason: 'the rate travels on the row, not as a book rate');

    // identical rows documents apart from ids, event_id and flag
    List<Map<String, Object?>> docs(FakeExchangeStore s) => [
          for (final r in s.st['rows'] as List)
            if ((r as Map)['state'] == 'live')
              {for (final e in r.cast<String, Object?>().entries) if (!{'row_id', 'event_id', 'flag'}.contains(e.key)) e.key: e.value}
        ]..sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
    expect(docs(dst), docs(src));
    final rows = [for (final r in dst.st['rows'] as List) (r as Map).cast<String, Object?>()];
    expect(rows.map((r) => r['source']).toSet(), {'manual', 'fixed'});
    final fixed = rows.singleWhere((r) => r['source'] == 'fixed');
    expect((fixed['fixed_item'], fixed['month']), ('fixed-1', '2027-03'));
    final pending = rows.singleWhere((r) => r['status'] == 'pending');
    expect(pending['store'], '未確定の店');
    final conv = rows.singleWhere((r) => r['store'] == 'Example Shop');
    expect((conv['currency'], conv['amount_original'], conv['fx_rate'], conv['amount_jpy']), ('USD', 9.99, 150.5, 1503));

    // re-exporting gives the same CSV and the same companion
    final again = await ex(dst).coreMembers();
    final first = await ex(src).coreMembers();
    expect(again[csvMember], first[csvMember]);
    expect(jsonDecode(again[rowsJsonMember]!), jsonDecode(first[rowsJsonMember]!));
  });

  test('rows.json: a changed entry is restored without details; a pending row that does not fit is left out, the rest imported', () async {
    final src = await seededBook();
    final file = await ex(src).buildExport();
    final pkg = await ex(src).decode(PickedFile(file.name, file.bytes));
    final rj = (jsonDecode(pkg.rowsJson!) as Map).cast<String, Object?>();
    final lines = [for (final l in rj['lines'] as List) (l as Map).cast<String, Object?>()];
    lines[0] = {...lines[0], 'amount_jpy': 1}; // no longer the line's yen amount
    lines[1] = {...lines[1], 'source': 'nonsense'};
    final changed = BookPackage(members: {...pkg.members, rowsJsonMember: jsonEncode({...rj, 'lines': lines})}, settings: pkg.settings, meta: pkg.meta);
    final dst = await freshBook();
    final x = ex(dst);
    final pv = await x.preview(changed);
    expect((pv.restored, pv.restoredWithoutDetails, pv.pending), (3, 2, 1));
    final r = await x.confirm(pv);
    expect(r.restoredWithoutDetails, 2);
    expect([for (final r in dst.st['rows'] as List) (r as Map)['source']].where((s) => s == 'import'), hasLength(2));

    final bad = (jsonDecode(pkg.rowsJson!) as Map).cast<String, Object?>();
    final pend = [for (final p in bad['pending'] as List) {...(p as Map).cast<String, Object?>(), 'category': 'no_such'}];
    final partly = BookPackage(members: {...pkg.members, rowsJsonMember: jsonEncode({...bad, 'pending': pend})}, settings: pkg.settings, meta: pkg.meta);
    final dst2 = await freshBook();
    // core pass15c: never the whole file for one entry; the preview counts only the pending rows that fit
    final pv2 = await ex(dst2).preview(partly);
    expect(pv2.pending, 0);
    expect(pv2.rows, 5);
    final r2 = await ex(dst2).confirm(pv2);
    expect(r2.added, 5, reason: 'every line came in');
    expect([for (final n in r2.notImported) (n.section, n.index, n.code)], [('pending', 0, NotImportedCode.doesNotFit)]);
    expect([for (final r in dst2.st['rows'] as List) (r as Map)['status']], isNot(contains('pending')));
  });

  test('not_imported: unreadable lines of our own export and entries that do not fit are listed, nothing refused', () async {
    final src = await seededBook();
    final file = await ex(src).buildExport();
    final pkg = await ex(src).decode(PickedFile(file.name, file.bytes));
    final rj = (jsonDecode(pkg.rowsJson!) as Map).cast<String, Object?>();
    final pend = [for (final p in rj['pending'] as List) (p as Map).cast<String, Object?>()];
    final good = pend.first;
    final csv = '${pkg.csv.trimRight()}\r\nsomeday,食費,100,現金,,店,\r\n';
    final damaged = BookPackage(members: {
      ...pkg.members,
      csvMember: csv,
      rowsJsonMember: jsonEncode({
        ...rj,
        'pending': ['garbage', {...good}..remove('date'), good],
        'held': [{...good, 'category': 'no_such'}],
      }),
    }, settings: pkg.settings, meta: pkg.meta);
    final dst = await freshBook();
    final before = dst.undo.length;
    final pv = await ex(dst).preview(damaged);
    expect(pv.rejected, 1, reason: 'the preview already says the unreadable line will not come in');
    // core pass15d: the dry run lists exactly what the import will leave out, before anything is saved
    final listed = [
      ('csv', 7, null, null, NotImportedCode.badDate),
      ('rows_json', null, 'pending', 0, NotImportedCode.malformedEntry),
      ('rows_json', null, 'pending', 1, NotImportedCode.malformedEntry),
      ('rows_json', null, 'held', 0, NotImportedCode.doesNotFit),
    ];
    expect([for (final n in pv.notImported) (n.file, n.line, n.section, n.index, n.code)], listed);
    expect(dst.undo.length, before, reason: 'the preview saved nothing');
    final r = await ex(dst).confirm(pv);
    expect(r.added, 5);
    expect([for (final n in r.notImported) (n.file, n.line, n.section, n.index, n.code)], listed);
    expect([for (final r in dst.st['rows'] as List) if ((r as Map)['status'] == 'pending') r['row_id']], ['${r.undoLabel!.split(' ').last}-p3'],
        reason: 'the good pending entry came in, under its own index in the file');
    expect(dst.undo.length, greaterThan(before));
    expect(await ex(dst).undoImport(r), r.undoSteps, reason: 'one Undo still takes the whole import back');
  });

  // the dry run and the import send the SAME options (only dry_run added): a plain CSV defaults to on_reject refuse
  // in the core, so a dry run without on_reject could disagree with the import (pass15e requires the same options)
  test('a plain CSV with one unreadable line: the preview says 1 entry will not be imported; the import leaves out exactly that line', () async {
    final dst = await freshBook();
    final events = <Map<String, Object?>>[];
    final spy = _SpyStore(dst, events);
    const csv = '日付,カテゴリ,金額,支払方法,請求,店舗,メモ\r\n2027-03-01,食費,640,現金,,八百屋,\r\nsomeday,食費,380,現金,,パン屋,\r\n2027-03-03,食費,920,現金,,魚屋,\r\n';
    final pkg = BookPackage(members: const {csvMember: csv}, settings: const {}, meta: const {});
    final rowsBefore = (dst.st['rows'] as List).length;
    final pv = await BookExchange(store: spy, appVersion: 'test').preview(pkg);
    expect([for (final n in pv.notImported) (n.file, n.line, n.code)], [('csv', 3, NotImportedCode.badDate)]);
    expect(leftOutCount(pv.notImported), 1);
    expect(AppLocalizationsEn().exchangePreviewNotImported(leftOutCount(pv.notImported)), '1 entry will not be imported.');
    expect(AppLocalizationsJa().exchangePreviewNotImported(leftOutCount(pv.notImported)), '1件は読み込みません。');
    expect((dst.st['rows'] as List).length, rowsBefore, reason: 'the preview saved nothing');
    final r = await BookExchange(store: spy, appVersion: 'test').confirm(pv);
    expect([for (final n in r.notImported) (n.file, n.line, n.code)], [('csv', 3, NotImportedCode.badDate)], reason: 'the preview equals the import');
    expect(r.added, 2);
    expect([for (final row in (dst.st['rows'] as List).skip(rowsBefore)) (row as Map)['store']], ['八百屋', '魚屋']);
    // policy: the two import calls differ only by dry_run
    final imports = [for (final e in events) if (e['source'] == 'import') e];
    expect(imports, hasLength(2));
    final dry = Map.of(imports.first['options'] as Map), real = Map.of(imports.last['options'] as Map);
    expect(dry.remove('dry_run'), isTrue);
    expect(real.containsKey('dry_run'), isFalse);
    expect(dry, real);
    expect(real, {'on_reject': 'skip'});
  });

  // core pass15e: the dry run is the import, rolled back: the result plus dry_run and preview (the fake follows the
  // recorded shape); the preview's lines are read from preview.rows
  test('pass15e dry run shape: the fake answers like the recorded core; the preview reads preview.rows', () async {
    final dst = await freshBook();
    const csv = '日付,カテゴリ,金額,支払方法,請求,店舗,メモ\r\n2027-03-01,食費,640,現金,,八百屋,\r\n2027-03-02,不明,380,現金,,パン屋,\r\n';
    final dry = await dst.apply({'event_id': 'p', 'received': 'x', 'source': 'import', 'file': {'csv': csv}, 'options': importOptions(dryRun: true)});
    final rec = (recorded('imports')['dry_run'] as Map).cast<String, Object?>();
    for (final gone in ['rows', 'same_file_as', 'summary']) {
      expect([dry.containsKey(gone), rec.containsKey(gone)], [false, false], reason: gone);
    }
    expect(dry['dry_run'], true);
    expect((dry['preview'] as Map).keys.toSet(), containsAll((rec['preview'] as Map).keys));
    final pkg = BookPackage(members: const {csvMember: csv}, settings: const {}, meta: const {});
    final pv = await BookExchange(store: dst, appVersion: 'test').preview(pkg);
    expect([pv.rows, pv.held, pv.total, pv.firstDate, pv.lastDate, pv.refusal], [1, 1, 640, '2027-03-01', '2027-03-01', null]);
    // the same lines straight from a store that answers only the pass15e shape (no top-level rows)
    final only = await BookExchange(store: _Answer({...dry, 'rows': [{'line': 9, 'status': 'ok', 'values': {'amount': 99999, 'date': '1999-01-01'}}]}), appVersion: 't')
        .preview(pkg);
    expect([only.rows, only.total], [1, 640], reason: 'a top-level rows (the pass15d place) is not read');
  });

  test('a deferred book ("needs schema" in the dry run): refusal notUpdated, nothing saved; the import still refuses and undoes', () async {
    final dst = await freshBook();
    dst.importNeedsSchema = 7;
    final src = await seededBook();
    final file = await ex(src).buildExport();
    final x = BookExchange(store: dst, appVersion: 'test');
    final pkg = await x.decode(PickedFile(file.name, file.bytes));
    final before = jsonEncode(dst.st), undo = dst.undo.length;
    final pv = await x.preview(pkg);
    expect(pv.refusal, ImportRefusal.notUpdated);
    expect(jsonEncode(dst.st), before);
    expect(dst.undo.length, undo);
    await expectLater(BookExchange(store: dst, appVersion: 'test').confirm(pv), throwsA(isA<FakeStoreError>()));
    expect(jsonEncode(dst.st), before, reason: 'the settings step was undone');
  });

  test('refusal kinds are read from the code, not the message text', () {
    expect(ImportRefusal.of({'code': 'unsupported', 'message': 'this file needs schema 7 (run the migration)'}, const []), ImportRefusal.notUpdated);
    expect(ImportRefusal.of({'code': 'unsupported', 'message': 'something else'}, const []), ImportRefusal.other);
    expect(ImportRefusal.of({'code': 'duplicate_event', 'message': ''}, const []), ImportRefusal.usedEventId);
    const line = NotImported(file: 'csv', line: 4, code: NotImportedCode.badDate);
    expect(ImportRefusal.of({'code': 'invalid_input', 'message': 'x'}, const [line]), ImportRefusal.unreadableLines);
    expect(ImportRefusal.of({'code': 'invalid_input', 'message': 'x'}, const []), ImportRefusal.other);
    expect(ImportRefusal.of(const {}, const []), ImportRefusal.other);
  });

  test('policy: importOptions differ only by dry_run', () {
    final dry = importOptions(dryRun: true), real = importOptions();
    expect({...dry}..remove('dry_run'), real);
    expect(dry['dry_run'], isTrue);
    expect(real['on_reject'], 'skip');
  });

  test('a core without export_book (core_pass9): the zip carries book.csv alone', () async {
    final src = NoExportBookStore();
    await seededBook(store: src);
    final members = await ex(src).coreMembers();
    expect(members.keys, [csvMember]);
    expect(src.calls, containsAllInOrder(['op:export_book', 'op:export_csv']));
  });

  test('the zip opens in any zip tool: four members, manifest with sha256, BOM sheet, no photos', () async {
    final file = await ex(await seededBook()).buildExport();
    final a = ZipDecoder().decodeBytes(file.bytes);
    expect(a.files.map((f) => f.name).toList()..sort(), ['book-settings.json', 'book.csv', 'manifest.json', 'rows.json']);
    final m = jsonDecode(utf8.decode(a.findFile('manifest.json')!.readBytes()!)) as Map;
    expect(m['format'], 'chobo-book');
    expect(m['format_version'], 1);
    expect(m['app_version'], '0.1.0-test');
    expect(m['core_version'], {'core': '0.4.0'});
    expect(m['created_utc'], now.toUtc().toIso8601String());
    expect(m['row_count'], 5);
    expect((m['members'] as Map).keys.toSet(), {'book.csv', 'rows.json', 'book-settings.json'});
    final rj = jsonDecode(utf8.decode(a.findFile('rows.json')!.readBytes()!)) as Map;
    expect(rj['format'], 'chobo-rows-v1');
    expect([for (final l in rj['lines'] as List) (l as Map)['line']], [2, 3, 4, 5, 6]);
    expect(rj['pending'], hasLength(1));
    final csv = a.findFile('book.csv')!.readBytes()!;
    expect(csv.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
    expect(utf8.decode(csv), contains('日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n'));
    expect(utf8.decode(csv), contains('\'=HYPERLINK'));
    final settings = jsonDecode(utf8.decode(a.findFile('book-settings.json')!.readBytes()!)) as Map;
    expect(settings.keys, containsAll(['category_set', 'rules', 'budgets', 'payment_methods', 'fixed_items', 'fx_rates']));
  });

  test('CSV-only export is the sheet alone', () async {
    final f = await ex(await seededBook()).buildExport(csvOnly: true);
    expect(f.name, 'chobomaru-book-2027-04-10.csv');
    expect(f.mimeType, 'text/csv');
    expect(f.bytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
    expect(utf8.decode(f.bytes), startsWith('日付,カテゴリ')); // utf8.decode drops the BOM
    expect(utf8.decode(f.bytes), isNot(contains('chobo-rows-v1')));
  });

  group('refused files', () {
    Uint8List rezip(Uint8List zip, {Map<String, Object?> Function(Map<String, Object?>)? manifest, String? csv, bool dropManifest = false}) {
      final a = ZipDecoder().decodeBytes(zip);
      final out = Archive();
      for (final f in a.files) {
        var b = f.readBytes()!;
        if (f.name == manifestMember) {
          if (dropManifest) continue;
          if (manifest != null) b = utf8.encode(jsonEncode(manifest((jsonDecode(utf8.decode(b)) as Map).cast())));
        }
        if (f.name == csvMember && csv != null) b = utf8.encode(csv);
        out.addFile(ArchiveFile(f.name, b.length, b));
      }
      return ZipEncoder().encodeBytes(out);
    }

    Future<ExchangeProblem?> problem(Uint8List bytes, {String name = 'x.chobo.zip'}) async {
      try {
        await ex(await freshBook()).decode(PickedFile(name, bytes));
        return null;
      } on ExchangeException catch (e) {
        return e.problem;
      }
    }

    test('wrong file, newer version, damaged member, no manifest', () async {
      final good = (await ex(await seededBook()).buildExport()).bytes;
      expect(await problem(Uint8List.fromList(utf8.encode('just text')), name: 'notes.txt'), ExchangeProblem.notABook);
      expect(await problem(Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3])), ExchangeProblem.notABook);
      expect(await problem(rezip(good, manifest: (m) => {...m, 'format_version': 2})), ExchangeProblem.newerFormat);
      expect(await problem(rezip(good, manifest: (m) => {...m, 'format': 'other'})), ExchangeProblem.notABook);
      expect(await problem(rezip(good, csv: '\ufeff日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n2027/03/01,食費,999999,現金,0,x,\n')),
          ExchangeProblem.damaged);
      expect(await problem(rezip(good, dropManifest: true)), ExchangeProblem.notABook);
      expect(await problem(good.sublist(0, good.length ~/ 2)), anyOf(ExchangeProblem.damaged, ExchangeProblem.notABook));
      expect(await problem(good), isNull);
    });
  });

  // core pass15b: in count mode (every book) no imported line is held as a duplicate. The app used to guess
  // "possible duplicates" in Dart and decide them all on confirm (default: delete): that guess and question are
  // gone; duplicates are resolved later in Find duplicates.
  test('import into a book that has the same rows: every line counted, no question, nothing decided', () async {
    final src = await seededBook();
    final file = await ex(src).buildExport();
    final x = ex(src);
    final pv = await x.preview(await x.decode(PickedFile(file.name, file.bytes)));
    expect(pv.rows, 5);
    expect(pv.possibleDuplicates, 0, reason: 'not guessed: only entries the file itself marks');
    final before = rowKeys(src).length;
    final r = await x.confirm(pv);
    expect(r.duplicates, 0);
    expect(src.calls.where((c) => c.startsWith('decide:')), isEmpty);
    expect(rowKeys(src).length, before + 5);
  });

  test('the same file imported twice: preview says so, nothing is added', () async {
    final src = await seededBook();
    final file = await ex(src).buildExport();
    final dst = await freshBook();
    final x = ex(dst);
    await x.confirm(await x.preview(await x.decode(PickedFile(file.name, file.bytes))));
    final pv2 = await x.preview(await x.decode(PickedFile(file.name, file.bytes)));
    expect(pv2.sameFile, isTrue);
  });

  test('core pass15f: the file\'s settings and its lines are ONE undo step; undoImport returns the book to before the import', () async {
    final src = await seededBook();
    final file = await ex(src).buildExport();
    final dst = await freshBook();
    final before = jsonEncode(dst.st);
    dst.calls.clear();
    final x = ex(dst);
    final r = await x.confirm(await x.preview(await x.decode(PickedFile(file.name, file.bytes))));
    // one import event (apply_settings): settings, category delete, rule and lines in one step; no calls of the app's own
    expect(r.undoSteps, 1);
    expect(dst.undo.first.$2, startsWith('apply import '));
    expect(dst.calls.where((c) => c == 'op:setup' || c == 'apply:category' || c == 'apply:rule'), isEmpty);
    expect(dst.calls.where((c) => c == 'apply:import'), hasLength(2), reason: 'the dry run, then the same event');
    expect(await x.undoImport(r), 1);
    expect(jsonEncode(dst.st), before);
  });

  test('a USD row kept in USD (no rate) round-trips as USD (core_pass9 CSV rule)', () async {
    final src = await seededBook();
    await addUsdRow(src);
    final file = await ex(src).buildExport();
    expect(file.rows, 6);
    final pkg = await ex(src).decode(PickedFile(file.name, file.bytes));
    expect(pkg.csv, contains('2027/03/10,その他,10.50 USD,'));
    final dst = await freshBook();
    final x = ex(dst);
    final pv = await x.preview(pkg);
    expect(pv.rejected, 0);
    expect(pv.foreignTotals, {'USD': '10.50'});
    await x.confirm(pv);
    final usd = [for (final r in dst.st['rows'] as List) (r as Map)].where((r) => r['store'] == 'Example US').toList();
    expect(usd, hasLength(1));
    expect((usd.single['currency'], usd.single['amount_original'], usd.single['amount_jpy']), ('USD', 10.5, null));
  });

  test('preview totals: yen over JPY lines only, each foreign currency apart and never converted', () {
    expect(BookExchange.lineAmount({'amount': 1200}), ('JPY', 1200));
    expect(BookExchange.lineAmount({'amount': 9.99, 'currency': 'USD'}), ('USD', '9.99'));
    expect(BookExchange.withMinorDigits('10.5', 'USD'), '10.50');
    expect(BookExchange.withMinorDigits('5000', 'KRW'), '5000');
    expect(BookExchange.lineAmount({'amount': '9.99 USD'}), ('USD', '9.99'));
    expect(BookExchange.lineAmount({'currency': 'USD', 'amount_original': 12.34, 'amount': null}), ('USD', '12.34'));
    expect(BookExchange.lineAmount({'amount': null}), (null, null));
  });

  group('password (fake container; the real one comes from the core)', () {
    test('protected export is .chobo.enc; import needs the password; wrong one is refused', () async {
      const c = FakeProtectedContainer();
      final f = await ex(await seededBook(), container: c).buildExport(password: 'correct horse');
      expect(f.name, endsWith('.chobo.enc'));
      expect(ChoboZipFormat.looksLikeZip(f.bytes), isFalse);
      final x = ex(await freshBook(), container: c);
      final picked = PickedFile(f.name, f.bytes);
      expect(x.isProtected(picked), isTrue);
      await expectLater(x.decode(picked), throwsA(isA<NeedsPassword>()));
      await expectLater(x.decode(picked, password: 'wrong pass'),
          throwsA(isA<ExchangeException>().having((e) => e.problem, 'problem', ExchangeProblem.wrongPassword)));
      expect((await x.decode(picked, password: 'correct horse')).rowCount, 5);
    });

    test('a plain zip is not protected; until the core lands nothing is sealed or opened', () async {
      final plain = await ex(await seededBook(), container: const FakeProtectedContainer()).buildExport();
      expect(ex(await freshBook(), container: const FakeProtectedContainer()).isProtected(PickedFile(plain.name, plain.bytes)), isFalse);
      await expectLater(ex(await seededBook()).buildExport(password: 'long enough'),
          throwsA(isA<ExchangeException>().having((e) => e.problem, 'problem', ExchangeProblem.protectedUnsupported)));
      final x = ex(await freshBook());
      expect(x.isProtected(PickedFile('book.chobo.enc', Uint8List.fromList([1, 2, 3]))), isTrue);
      await expectLater(x.decode(PickedFile('book.chobo.enc', Uint8List.fromList([1, 2, 3])), password: 'whatever1'),
          throwsA(isA<ExchangeException>().having((e) => e.problem, 'problem', ExchangeProblem.protectedUnsupported)));
    });

    test('strength hint is length only', () {
      expect(passwordStrength('1234567'), PasswordStrength.tooShort);
      expect(passwordStrength('abcdefgh'), PasswordStrength.fair);
      expect(passwordStrength('abcdefghijkl'), PasswordStrength.good);
      expect(passwordStrength('a' * 16), PasswordStrength.strong);
    });
  });
}

/// Records every event the exchange sends, then forwards it to the fake store.
class _SpyStore implements ExchangeStore {
  _SpyStore(this.inner, this.events);
  final FakeExchangeStore inner;
  final List<Map<String, Object?>> events;
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) {
    events.add(e);
    return inner.apply(e);
  }

  @override
  Future<Object?> op(Map<String, Object?> o) => inner.op(o);

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) => inner.decide(d);
}

/// A store that answers the dry run with [dry] (an empty book otherwise).
class _Answer implements ExchangeStore {
  _Answer(this.dry);
  final Map<String, Object?> dry;
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async => dry;
  @override
  Future<Object?> op(Map<String, Object?> o) async => <String, Object?>{};
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};
}
