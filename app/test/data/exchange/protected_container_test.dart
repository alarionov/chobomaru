// The real container wiring (CoreProtectedContainer) without the native library: a scripted
// chobo_container stands in for the core (it is NOT encryption). Checks the op JSON, the temp-file flow,
// that the password bytes are zeroed and never in the op, and the core error -> problem mapping.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/exchange_fixtures.dart';

/// A stand-in for chobo_container with the core's file behaviour: `CHOBOENC` + version + password +
/// '|' + plain; output through `<out>.tmp` renamed on success; errors as the core reports them.
class ScriptedCore {
  ScriptedCore();
  final ops = <Map<String, Object?>>[];
  final passwords = <Uint8List?>[];
  String? failWith; // a core error code for the next encrypt/decrypt
  int version = 1;

  static ChoboError err(String code) =>
      ChoboError(3, jsonEncode({'code': code, 'status': 'CHOBO_ERR_INVALID_INPUT', 'message': code}));

  Future<String> call(Map<String, Object?> op, Uint8List? password) async {
    ops.add(op);
    passwords.add(password);
    final magic = ascii.encode('CHOBOENC');
    switch (op['op']) {
      case 'probe':
        final b = File(op['path'] as String).readAsBytesSync();
        final prot = b.length >= 9 && ascii.decode(b.sublist(0, 8), allowInvalid: true) == 'CHOBOENC';
        return jsonEncode(prot ? {'protected': true, 'supported': b[8] == 1, 'version': b[8]} : {'protected': false});
      case 'encrypt' || 'decrypt':
        final f = failWith;
        failWith = null;
        if (f != null) throw err(f);
        if (password == null || password.isEmpty) throw err('empty_password');
        final pw = Uint8List.fromList(password); // the caller zeroes its buffer after the call
        final input = File(op['in'] as String).readAsBytesSync();
        final tmp = File('${op['out']}.tmp');
        if (op['op'] == 'encrypt') {
          tmp.writeAsBytesSync([...magic, version, ...pw, 0x7c, ...input]);
        } else {
          if (input.length < 9 || ascii.decode(input.sublist(0, 8), allowInvalid: true) != 'CHOBOENC') throw err('not_protected');
          final head = [...magic, input[8], ...pw, 0x7c];
          if (input.length < head.length || !_same(input.sublist(0, head.length), head)) throw err('wrong_password_or_damaged');
          tmp.writeAsBytesSync(input.sublist(head.length));
        }
        tmp.renameSync(op['out'] as String);
        return jsonEncode({'out': op['out']});
      default:
        throw err('invalid_op');
    }
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

final now = DateTime(2027, 4, 10, 9, 30);

void main() {
  late Directory tmp;
  late ScriptedCore core;
  late CoreProtectedContainer c;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chobo_container_test');
    core = ScriptedCore();
    c = CoreProtectedContainer(call: core.call, tempDir: () async => tmp);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  List<String> leftovers() => tmp.listSync(recursive: true).whereType<File>().map((f) => f.path).toList();
  Matcher problem(ExchangeProblem p) => throwsA(isA<ExchangeException>().having((e) => e.problem, 'problem', p));
  BookExchange ex(store) => BookExchange(store: store, appVersion: '0.1.0-test', container: c, clock: () => now);

  test('every core error code maps to one plain problem', () {
    expect(containerProblem('wrong_password_or_damaged'), ExchangeProblem.wrongPassword);
    expect(containerProblem('not_protected'), ExchangeProblem.damaged);
    expect(containerProblem('empty_password'), ExchangeProblem.emptyPassword);
    expect(containerProblem('invalid_password'), ExchangeProblem.invalidPassword);
    expect(containerProblem('no_memory'), ExchangeProblem.noMemory);
    expect(containerProblem('cannot_open'), ExchangeProblem.fileAccess);
    expect(containerProblem('io_error'), ExchangeProblem.fileAccess);
    expect(containerProblem('random_failed'), isNull); // -> containerFailed
  });

  test('round trip through the exchange: .chobo.enc, password asked, wrong refused, right opens', () async {
    final f = await ex(await seededBook()).buildExport(password: 'synthetic-pass-1');
    expect(f.name, endsWith('.chobo.enc'));
    expect(c.probe(f.bytes), isTrue);
    expect(core.ops.single, {'op': 'encrypt', 'in': core.ops.single['in'], 'out': core.ops.single['out']});
    final x = ex(await freshBook());
    final picked = PickedFile(f.name, f.bytes);
    expect(x.isProtected(picked), isTrue);
    await expectLater(x.decode(picked), throwsA(isA<NeedsPassword>()));
    await expectLater(x.decode(picked, password: 'wrong-pass'), problem(ExchangeProblem.wrongPassword));
    expect((await x.decode(picked, password: 'synthetic-pass-1')).rowCount, 5);
    expect([for (final o in core.ops) o['op']], ['encrypt', 'probe', 'decrypt', 'probe', 'decrypt']);
    expect(leftovers(), isEmpty, reason: 'plain zip and container are deleted from temp');
  });

  test('password: UTF-8 bytes, zeroed after the call, never in the op JSON; probe gets none', () async {
    await c.seal(Uint8List.fromList([1, 2, 3]), 'パスワード-é');
    final pw = core.passwords.single!;
    expect(pw.length, utf8.encode('パスワード-é').length);
    expect(pw.every((b) => b == 0), isTrue);
    expect(jsonEncode(core.ops), isNot(contains('パスワード')));
    final sealed = await c.seal(Uint8List.fromList([4, 5]), 'synthetic-pass-1');
    await c.open(sealed, 'synthetic-pass-1');
    expect(core.passwords[2], isNull); // probe
  });

  test('core errors: retryable password problems, memory, file access, unknown; nothing left in temp', () async {
    final sealed = await c.seal(Uint8List.fromList([1, 2, 3]), 'synthetic-pass-1');
    await expectLater(c.open(sealed, ''), problem(ExchangeProblem.emptyPassword));
    for (final (code, p) in [
      ('invalid_password', ExchangeProblem.invalidPassword),
      ('no_memory', ExchangeProblem.noMemory),
      ('io_error', ExchangeProblem.fileAccess),
      ('cannot_open', ExchangeProblem.fileAccess),
      ('random_failed', ExchangeProblem.containerFailed),
      ('wrong_password_or_damaged', ExchangeProblem.wrongPassword),
    ]) {
      core.failWith = code;
      await expectLater(c.open(sealed, 'synthetic-pass-1'), problem(p), reason: code);
      core.failWith = code;
      await expectLater(c.seal(Uint8List.fromList([9]), 'synthetic-pass-1'), problem(p), reason: 'seal $code');
    }
    expect(leftovers(), isEmpty);
  });

  test('a newer container version is "made by a newer Chobo"; a renamed plain file is damaged', () async {
    core.version = 2;
    final sealed = await c.seal(Uint8List.fromList([1, 2, 3]), 'synthetic-pass-1');
    expect(c.probe(sealed), isTrue);
    await expectLater(c.open(sealed, 'synthetic-pass-1'), problem(ExchangeProblem.newerFormat));
    final x = ex(await freshBook());
    await expectLater(x.decode(PickedFile('b.chobo.enc', Uint8List.fromList([1, 2, 3])), password: 'synthetic-pass-1'),
        problem(ExchangeProblem.damaged));
    expect(leftovers(), isEmpty);
  });

  test('default container: the core one only when the linked core has chobo_container', () {
    expect(defaultProtectedContainer(), isA<PendingCoreContainer>());
    expect(defaultProtectedContainer(hasCore: false, call: core.call, tempDir: () async => tmp), isA<PendingCoreContainer>());
    final d = defaultProtectedContainer(hasCore: true, call: core.call, tempDir: () async => tmp);
    expect(d, isA<CoreProtectedContainer>());
    expect(d.available, isTrue);
  });
}
