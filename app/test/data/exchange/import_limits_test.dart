// Import hardening (2026-12-13): the limits of a book file (exchange_limits.dart) are checked before anything is
// inflated, deep JSON is refused by a byte scan (no recursion, no crash), the core's "over a limit" answers map to
// the "too large" refusal, rows.json goes to the core as its own bytes and cannot add keys to the event, and the
// export refuses what the import would refuse. Invented data only.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chobomaru/core/chobo_ffi.dart';
import 'package:chobomaru/core/json_bytes.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/data/exchange/chobo_zip.dart';
import 'package:chobomaru/data/exchange/exchange_limits.dart';
import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';

final now = DateTime(2027, 4, 10, 9, 30);
BookExchange ex(FakeExchangeStore s) => BookExchange(store: s, appVersion: '0.1.0-test', clock: () => now);

Matcher refused(ExchangeProblem p) => throwsA(isA<ExchangeException>().having((e) => e.problem, 'problem', p));

String nested(int depth, {String open = '[', String close = ']', String inner = '1'}) => '${open * depth}$inner${close * depth}';

/// A book file put together by hand: [members] by name (bytes), each listed in the manifest with its sha256
/// unless [unlisted]; [manifest] keys override the defaults.
Uint8List bookZip(Map<String, List<int>> members, {Map<String, Object?> manifest = const {}, Set<String> unlisted = const {}, List<int>? manifestBytes}) {
  final m = <String, Object?>{
    'format': choboBookFormat,
    'format_version': 1,
    'app_version': '0.1.0',
    'created_utc': '2027-04-10T00:30:00Z',
    'members': {
      for (final e in members.entries)
        if (!unlisted.contains(e.key)) e.key: {'sha256': sha256.convert(e.value).toString(), 'bytes': e.value.length},
    },
    ...manifest,
  };
  final a = Archive();
  final mb = manifestBytes ?? utf8.encode(jsonEncode(m));
  a.addFile(ArchiveFile(manifestMember, mb.length, mb));
  for (final e in members.entries) {
    a.addFile(ArchiveFile(e.key, e.value.length, Uint8List.fromList(e.value)));
  }
  return ZipEncoder().encodeBytes(a);
}

final csv = utf8.encode('﻿日付,カテゴリ,金額,支払方法,請求,店舗,メモ\r\n');
final settings = utf8.encode('{}');

/// [b] with the central directory's uncompressed size of [name] set to [size] (a file that claims more than it has).
Uint8List claimSize(Uint8List b, String name, int size) {
  final out = Uint8List.fromList(b);
  final n = utf8.encode(name);
  for (var i = 0; i + 46 < out.length; i++) {
    if (out[i] == 0x50 && out[i + 1] == 0x4b && out[i + 2] == 0x01 && out[i + 3] == 0x02) {
      final len = out[i + 28] | out[i + 29] << 8;
      if (len == n.length && utf8.decode(out.sublist(i + 46, i + 46 + len)) == name) {
        ByteData.sublistView(out).setUint32(i + 24, size, Endian.little);
        return out;
      }
    }
  }
  throw StateError('$name not found');
}

void main() {
  group('json_bytes: byte scans without recursion', () {
    test('depth counts objects and arrays, not brackets inside strings; stops past the limit', () {
      expect(jsonDepth(utf8.encode('1'), limit: 64), 0);
      expect(jsonDepth(utf8.encode('{"a":[{"b":"[[[{{{\\"]]"}]}'), limit: 64), 3);
      expect(jsonDepth(utf8.encode(nested(64)), limit: 64), 64);
      expect(jsonDepth(utf8.encode(nested(65)), limit: 64), 65);
      // a million deep: no stack overflow, stops at once
      expect(jsonDepth(utf8.encode(nested(1000000)), limit: 64), 65);
    });

    test('top-level spans and array length read the root object without decoding it', () {
      final b = utf8.encode('{"format":"chobo-rows-v2", "lines": [{"x":"],"}, 2] ,"held":[ {"a":[1,2]}, {}, "x,y" ],"empty":[]}');
      final s = jsonTopLevelSpans(b);
      expect(s.keys, ['format', 'lines', 'held', 'empty']);
      expect(utf8.decode(b.sublist(s['lines']!.$1, s['lines']!.$2)), '[{"x":"],"}, 2]');
      expect(jsonArrayLength(b, s['held']!), 3);
      expect(jsonArrayLength(b, s['empty']!), 0);
      expect(jsonArrayLength(b, s['format']!), 0);
      expect(jsonTopLevelSpans(utf8.encode('[1,2]')), isEmpty);
    });

    test('one object only: nothing after it, nothing that closes it early (no keys can be added to an event)', () {
      bool one(String s) => jsonIsOneObject(utf8.encode(s));
      expect(one(' {"a":[1,{"b":"}"}]} \n'), isTrue);
      expect(one('{}},"options":{"dry_run":false},"x":{'), isFalse);
      expect(one('{"a":1} {"b":2}'), isFalse);
      expect(one('{"a":"unterminated}'), isFalse);
      expect(one('[1]'), isFalse);
      expect(one('{"a":1}\u0000'), isFalse);
    });

    test('encodeJsonBytes splices the raw document in: the same JSON as the decoded document', () {
      final rows = utf8.encode('{"format":"chobo-rows-v2","lines":[{"note":"「レシート」\\n\\"引用\\""}]}');
      final event = {
        'event_id': 'import-1',
        'options': {'dry_run': true},
        'file': {'csv': 'a,"b"\r\n', 'rows_json': RawJson(Uint8List.fromList(rows)), 'settings': {'x': 1}},
      };
      final out = jsonDecode(utf8.decode(encodeJsonBytes(event))) as Map;
      expect(out['file'], {'csv': 'a,"b"\r\n', 'rows_json': jsonDecode(utf8.decode(rows)), 'settings': {'x': 1}});
      expect(out['options'], {'dry_run': true});
      expect(containsRawJson(event), isTrue);
      // an encoder that cannot splice gets the document as JSON text (the core takes both)
      expect((jsonDecode(jsonEncode(event)) as Map)['file']['rows_json'], utf8.decode(rows));
    });
  });

  group('decode: limits before anything is inflated', () {
    test('a file over the size limit is refused by its size (never read whole)', () async {
      final x = ex(await freshBook());
      await expectLater(x.decode(PickedFile.tooLarge('huge.chobo.zip', ExchangeLimits.fileBytes + 1)), refused(ExchangeProblem.tooLarge));
    });

    test('more entries than the limit: refused from the end record, before the directory is read', () {
      final many = {csvMember: csv, settingsMember: settings, for (var i = 0; i < ExchangeLimits.maxEntries; i++) 'x$i.txt': [1]};
      expect(() => const ChoboZipFormat().decode(bookZip(many)), refused(ExchangeProblem.tooLarge));
    });

    test('a member that claims more than its cap is refused before it is inflated', () {
      final rows = utf8.encode('{"format":"chobo-rows-v2","lines":[]}');
      final z = bookZip({csvMember: csv, rowsJsonMember: rows, settingsMember: settings});
      final lying = claimSize(z, rowsJsonMember, ExchangeLimits.memberCap(rowsJsonMember) + 1);
      expect(() => const ChoboZipFormat().decode(lying), refused(ExchangeProblem.tooLarge));
    });

    test('a member that inflates far more than an honest one (ratio) is refused before it is inflated', () {
      final bomb = Uint8List(8 * ExchangeLimits.mib); // zeros: about 1000:1
      expect(() => const ChoboZipFormat().decode(bookZip({csvMember: bomb, settingsMember: settings})), refused(ExchangeProblem.tooLarge));
    });

    test('a member that holds more than it claims is damaged (archive stops at the declared size)', () {
      final rows = utf8.encode('{"format":"chobo-rows-v2","lines":[${List.filled(200, '{"n":1}').join(',')}]}');
      final z = claimSize(bookZip({csvMember: csv, rowsJsonMember: rows, settingsMember: settings}), rowsJsonMember, 64);
      expect(() => const ChoboZipFormat().decode(z), refused(ExchangeProblem.damaged));
    });

    test('a member the manifest lists but this build does not know is never inflated (a bomb there is ignored)', () {
      final bomb = Uint8List(8 * ExchangeLimits.mib);
      final p = const ChoboZipFormat().decode(bookZip({csvMember: csv, settingsMember: settings, 'extra.bin': bomb}));
      expect(p.memberNames, isNot(contains('extra.bin')));
    });

    test('deep JSON is refused as too large: settings, the manifest, rows.json (no stack overflow at any depth)', () {
      const f = ChoboZipFormat();
      final deepSettings = utf8.encode('{"rules":${nested(ExchangeLimits.jsonDepth)}}');
      expect(() => f.decode(bookZip({csvMember: csv, settingsMember: deepSettings})), refused(ExchangeProblem.tooLarge));
      expect(() => f.decode(bookZip({csvMember: csv, settingsMember: utf8.encode('{"rules":${nested(100000)}}')})), refused(ExchangeProblem.tooLarge));
      final deepManifest = bookZip({csvMember: csv, settingsMember: settings}, manifest: {'app_version': jsonDecode(nested(80, open: '{"v":', close: '}', inner: '1'))});
      expect(() => f.decode(deepManifest), refused(ExchangeProblem.tooLarge));
      final deepRows = utf8.encode('{"lines":${nested(5000)}}');
      expect(() => f.decode(bookZip({csvMember: csv, rowsJsonMember: deepRows, settingsMember: settings})), refused(ExchangeProblem.tooLarge));
    });

    test('at the depth limit a file still reads', () {
      final edge = utf8.encode('{"rules":${nested(ExchangeLimits.jsonDepth - 1)}}');
      final p = const ChoboZipFormat().decode(bookZip({csvMember: csv, settingsMember: edge}));
      expect(p.settings['rules'], isA<List>());
    });

    test('rows.json that is not one object goes to the core as text: it cannot change the event (dry_run stays)', () async {
      const inject = '{}},"options":{"on_reject":"refuse"},"x":{';
      final p = const ChoboZipFormat().decode(bookZip({csvMember: csv, rowsJsonMember: utf8.encode(inject), settingsMember: settings}));
      expect(p.rowsJsonBytes, isNull);
      final event = ex(await freshBook()).importEvent(p);
      expect((event['file'] as Map)['rows_json'], inject);
      final sent = jsonDecode(utf8.decode(encodeJsonBytes({...event, 'options': importOptions(dryRun: true)}))) as Map;
      expect(sent['options'], importOptions(dryRun: true));
    });

    test('a decoded rows.json stays bytes; the held section is counted from them; the core gets the same document', () async {
      final src = await seededBook();
      final file = await ex(src).buildExport();
      final dst = await freshBook();
      final x = ex(dst);
      final p = await x.decode(PickedFile(file.name, file.bytes));
      expect(p.rowsJsonBytes, isNotNull);
      expect(p.heldInFile, (jsonDecode(p.rowsJson!) as Map)['held'] is List ? ((jsonDecode(p.rowsJson!) as Map)['held'] as List).length : 0);
      final event = x.importEvent(p);
      expect((event['file'] as Map)['rows_json'], isA<RawJson>());
      final pv = await x.preview(p);
      expect(pv.rows, greaterThan(0));
      await x.confirm(pv);
      expect(dst.importedCompanions.single, p.rowsJson, reason: 'the fake core gets the document as text through RawJson.toJson');
    });
  });

  group('the core says "over a limit" (status 4 LIMIT): too_deep is "too large", limit is "too large for one file"', () {
    test('a dry-run refusal with status 4 or code too_deep / limit', () {
      expect(ImportRefusal.of({'status': 4, 'code': 'invalid_input'}, const []), ImportRefusal.tooLargeForOneFile);
      expect(ImportRefusal.of({'code': 'too_deep', 'message': 'x'}, const []), ImportRefusal.tooLarge);
      expect(ImportRefusal.of({'status': 4, 'code': 'too_deep'}, const []), ImportRefusal.tooLarge);
      expect(ImportRefusal.of({'code': 'limit'}, const []), ImportRefusal.tooLargeForOneFile);
      expect(isOneFileLimit(ChoboError(4, '{"code":"limit","message":"regex step budget exceeded","status":4}')), isTrue);
      expect(isOneFileLimit(ChoboError(4, '{"code":"too_deep","message":"x","status":4}')), isFalse);
      expect(isOneFileLimit('chobo error 4: {"code":"limit"}'), isTrue);
      expect(isOneFileLimit(StateError('x')), isFalse);
      expect(ChoboStatus.limit, 4);
    });

    test('isLimitError: ChoboError status 4, the codes, their text; nothing else', () {
      expect(isLimitError(ChoboError(4, '{"code":"limit"}')), isTrue);
      expect(isLimitError(ChoboError(2, '{"code":"too_deep"}')), isTrue);
      expect(isLimitError(ChoboError(2, '{"code":"invalid_input"}')), isFalse);
      expect(isLimitError('chobo error 4: {"code":"limit"}'), isTrue);
      expect(isLimitError(FakeStoreError('too_deep', 'x')), isTrue);
      expect(isLimitError(FakeStoreError('invalid_input', 'x')), isFalse);
    });

    test('the protected container: a LIMIT from the core is the "too large" refusal; an oversized sealed file is never written', () async {
      expect(containerProblem('too_deep'), ExchangeProblem.tooLarge);
      expect(containerProblem('limit'), ExchangeProblem.tooLarge);
      var calls = 0;
      final c = CoreProtectedContainer(
          call: (op, pw) async {
            calls++;
            if (op['op'] == 'probe') return '{"protected":true,"supported":true,"version":1}';
            throw ChoboError(4, '{"code":"something_new","status":4}');
          },
          tempDir: () async => throw StateError('no temp dir in this test'));
      expect(() => c.open(Uint8List(ExchangeLimits.fileBytes + 1), 'password1'), refused(ExchangeProblem.tooLarge));
      expect(calls, 0);
    });
  });

  group('symmetry: the app never writes a file it would refuse to import', () {
    test('settings at the depth limit export and import; one level deeper, the export refuses and writes nothing', () async {
      Future<FakeExchangeStore> withRule(int depth) async {
        final s = await seededBook();
        (s.st['rules'] as List).add({
          'rule_id': 'deep', 'classifier': 'household', 'active': true,
          'conditions': {'shop': jsonDecode(nested(depth))}, 'action': {'category': 'food'},
        });
        return s;
      }

      // settings {} → rules [] → rule {} → conditions {} → shop: the document's own levels are 4
      final edge = await withRule(ExchangeLimits.jsonDepth - 4);
      final file = await ex(edge).buildExport();
      final dst = await freshBook();
      final pv = await ex(dst).preview(await ex(dst).decode(PickedFile(file.name, file.bytes)));
      expect(pv.refusal, isNull);

      final over = await withRule(ExchangeLimits.jsonDepth - 3);
      await expectLater(ex(over).buildExport(), refused(ExchangeProblem.tooLarge));
    });

    test('a rows.json over the ratio an import accepts is refused by the export itself', () async {
      final s = _RawAnswerStore(await seededBook(), Uint8List(0));
      // one big run of the same bytes: deflates far past the ratio an honest book file has
      final rows = '{"format":"chobo-rows-v2","lines":[],"pad":"${'0' * (4 * ExchangeLimits.mib)}"}';
      s.answer = Uint8List.fromList(utf8.encode('{"csv":"\\ufeffa\\r\\n","rows_json":$rows}'));
      await expectLater(ex(s).buildExport(), refused(ExchangeProblem.tooLarge));
    });

    test('export_book as bytes (the app\'s store): rows_json is cut out as it is and imports again', () async {
      final src = await seededBook();
      final rows = jsonEncode(src.rowsJson());
      final s = _RawAnswerStore(src, Uint8List.fromList(utf8.encode('{"csv":${jsonEncode(src.exportCsv())},"rows_json":$rows}')));
      final file = await ex(s).buildExport();
      final p = await ex(s).decode(PickedFile(file.name, file.bytes));
      expect(utf8.decode(p.rowsJsonBytes!), rows);
      expect(p.csv, src.exportCsv().replaceFirst('\ufeff', ''), reason: 'the sheet (its BOM aside, as before)');
    });
  });

  // The core takes at most 16 MiB in one call (pass15g chobo.cpp kMaxInputBytes; the whole import event). A file
  // within the byte caps but over that is refused by the app, before the core sees it, as "too large for one file".
  group('the import event over what the core takes in one call: "too large for one file"', () {
    BookPackage sized(int pad) => BookPackage(
          members: {csvMember: '日付,カテゴリ,金額\r\n'},
          rawMembers: {rowsJsonMember: Uint8List.fromList(utf8.encode('{"format":"chobo-rows-v2","lines":[],"pad":"${'x' * pad}"}'))},
          settings: const {'book_start': '2026-01-01'},
          meta: const {},
        );

    test('importArgumentBytes is the exact length of the event as encoded for the core', () {
      final x = ex(FakeExchangeStore());
      for (final p in [sized(0), sized(1000), BookPackage(members: {csvMember: '"a"\n日付'}, settings: const {}, meta: const {})]) {
        final e = x.importEvent(p);
        expect(BookExchange.importArgumentBytes(e), encodeJsonBytes(e).length);
      }
    });

    test('one byte over: refused before the dry run; at the cap: the dry run goes to the core', () async {
      final s = _CountingStore();
      final x = ex(s);
      final base = BookExchange.importArgumentBytes({...x.importEvent(sized(0)), 'options': {...x.importEvent(sized(0))['options'] as Map, 'dry_run': true}});
      final atCap = sized(ExchangeLimits.coreInputBytes - base);
      expect(x.overOneFile(atCap), isFalse);
      await expectLater(x.preview(atCap), throwsA(isA<StateError>()));
      expect(s.applies, 1);
      final over = sized(ExchangeLimits.coreInputBytes - base + 1);
      expect(x.overOneFile(over), isTrue);
      await expectLater(x.preview(over), refused(ExchangeProblem.tooLargeForOneFile));
      expect(s.applies, 1, reason: 'nothing sent to the core');
    });

    test('the core\'s own limit at the dry run or the import is "too large for one file" too', () async {
      final s = _CountingStore()..error = ChoboError(4, '{"code":"limit","message":"regex step budget exceeded","status":4}');
      await expectLater(ex(s).preview(sized(10)), refused(ExchangeProblem.tooLargeForOneFile));
    });

    test('every byte cap of a member is above the core\'s cap: the per-call check is what binds an import', () {
      expect(ExchangeLimits.coreInputBytes, 16 * 1024 * 1024);
      expect(ExchangeLimits.memberBytes[rowsJsonMember]!, greaterThan(ExchangeLimits.coreInputBytes));
    });
  });
}

/// The seeded fake, plus the app store's export_book-as-bytes path ([RawExchangeStore]).
class _RawAnswerStore extends FakeExchangeStore implements RawExchangeStore {
  _RawAnswerStore(FakeExchangeStore from, this.answer) {
    st = from.st;
  }
  Uint8List answer;

  @override
  Future<Uint8List> opBytes(Map<String, Object?> op) async => answer;
}

class _CountingStore extends FakeExchangeStore {
  int applies = 0;
  Object? error;

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    if (e['source'] != 'import') return super.apply(e);
    applies++;
    throw error ?? StateError('reached the core');
  }
}
