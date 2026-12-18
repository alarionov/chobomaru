// Class test (fixed bug 2026-12-13): a failed or refused import never changes the undo stack or the book. Before
// the fix, when the first undo_list read failed the step "before the import" was unknown (null) and the clean-up
// of a failed import undid the newest step, the user's previous unrelated one. Every failure path of
// preview/confirm is driven here through a store that fails where it is told to; after each, the book and the
// undo stack are exactly as before. Invented data only.
import 'dart:convert';

import 'package:chobomaru/core/chobo_ffi.dart';
import 'package:chobomaru/core/json_read.dart' show CoreAnswerError;
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/store/book_store.dart' show defaultSetup;
import 'package:flutter_test/flutter_test.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';

final now = DateTime(2027, 4, 10, 9, 30);

/// The fake core with failures where a test asks for them.
class FailingStore extends FakeExchangeStore {
  /// Fail the dry run (an import event with dry_run).
  Object? dryRunError;

  /// Fail the real import BEFORE the core makes it (a core error: nothing written).
  Object? applyError;

  /// Make the real import, then fail reading its answer (the core wrote it; the app cannot read the answer).
  Object? answerError;

  /// undo_list calls that fail (counted down), from the first one.
  int undoListFailures = 0;

  @override
  Future<Object?> op(Map<String, Object?> o) async {
    if (o['op'] == 'undo_list' && undoListFailures > 0) {
      undoListFailures--;
      throw CoreAnswerError('undo_list: not JSON');
    }
    return super.op(o);
  }

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    if (e['source'] == 'import') {
      final dry = (e['options'] as Map?)?['dry_run'] == true;
      if (dry && dryRunError != null) throw dryRunError!;
      if (!dry && applyError != null) throw applyError!;
      if (!dry && answerError != null) {
        await super.apply(e);
        throw answerError!;
      }
    }
    return super.apply(e);
  }
}

BookExchange ex(FakeExchangeStore s) => BookExchange(store: s, appVersion: 'test', clock: () => now);

/// A book with the user's own previous step on top of the undo stack (a manual entry), and a file to import.
Future<(FailingStore, BookPackage)> setUp() async {
  final src = await seededBook();
  final file = await ex(src).buildExport();
  final dst = FailingStore();
  await dst.op({'op': 'setup', ...defaultSetup(DateTime(2027, 4, 10))});
  await dst.apply({'event_id': 'mine-1', 'received': at, 'source': 'manual', 'rows': [
    {'date': '2027-04-01', 'category': 'food', 'currency': 'JPY', 'amount_jpy': 640, 'payment_method': 'cash', 'store': 'パン屋', 'claim': false, 'note': '', 'status': 'posted'}
  ]});
  final pkg = await ex(dst).decode(PickedFile(file.name, file.bytes));
  return (dst, pkg);
}

/// The book's state and its undo stack (id and label of each step), as one list.
List<String> snap(FakeExchangeStore s) => [jsonEncode(s.st), for (final u in s.undo) '${u.$1} ${u.$2}'];

void main() {
  final cases = <String, Future<void> Function(FailingStore s, BookPackage p)>{
    'the dry run fails (a core error)': (s, p) async {
      s.dryRunError = FakeStoreError('invalid_input', 'bad file');
      await expectLater(ex(s).preview(p), throwsA(isA<FakeStoreError>()));
    },
    'the dry run fails as over a limit (status 4, too_deep)': (s, p) async {
      s.dryRunError = ChoboError(ChoboStatus.limit, '{"code":"too_deep","message":"nested too deeply","status":4}');
      await expectLater(ex(s).preview(p), throwsA(isA<ExchangeException>().having((e) => e.problem, 'problem', ExchangeProblem.tooLarge)));
    },
    'the dry run refuses the file; a confirm of the refused preview fails and undoes nothing': (s, p) async {
      s.importNeedsSchema = 7;
      final pv = await ex(s).preview(p);
      expect(pv.refusal, ImportRefusal.notUpdated);
      await expectLater(ex(s).confirm(pv), throwsA(isA<FakeStoreError>()));
    },
    'the import throws a core error': (s, p) async {
      final pv = await ex(s).preview(p);
      s.applyError = FakeStoreError('internal', 'disk I/O');
      await expectLater(ex(s).confirm(pv), throwsA(isA<FakeStoreError>()));
    },
    'the import throws ChoboError over a limit (status 4 limit: too large for one file)': (s, p) async {
      final pv = await ex(s).preview(p);
      s.applyError = ChoboError(4, '{"code":"limit","message":"too big","status":4}');
      await expectLater(ex(s).confirm(pv), throwsA(isA<ExchangeException>().having((e) => e.problem, 'problem', ExchangeProblem.tooLargeForOneFile)));
    },
    'the undo_list read fails, then the import throws a core error (the bug: it undid the user\'s step)': (s, p) async {
      final pv = await ex(s).preview(p);
      s.undoListFailures = 1;
      s.applyError = FakeStoreError('internal', 'disk I/O');
      await expectLater(ex(s).confirm(pv), throwsA(isA<FakeStoreError>()));
    },
    'every undo_list read fails, then the import throws a core error': (s, p) async {
      final pv = await ex(s).preview(p);
      s.undoListFailures = 99;
      s.applyError = ChoboError(2, '{"code":"invalid_input","message":"x","status":2}');
      await expectLater(ex(s).confirm(pv), throwsA(isA<ChoboError>()));
    },
    'the core makes the import but its answer cannot be read: only the import\'s own step is undone': (s, p) async {
      final pv = await ex(s).preview(p);
      s.answerError = CoreAnswerError('ledger_apply: not JSON');
      await expectLater(ex(s).confirm(pv), throwsA(isA<CoreAnswerError>()));
    },
    'the undo_list read fails first, then the answer cannot be read: the import\'s own step (by its label) is undone': (s, p) async {
      final pv = await ex(s).preview(p);
      s.undoListFailures = 1;
      s.answerError = const FormatException('answer cut short');
      await expectLater(ex(s).confirm(pv), throwsA(isA<FormatException>()));
    },
  };

  for (final MapEntry(key: name, value: run) in cases.entries) {
    test('a failed or refused import leaves the book and the undo stack unchanged: $name', () async {
      final (s, p) = await setUp();
      final before = snap(s);
      expect(before[1], endsWith('apply manual mine-1'), reason: 'the user\'s own step is on top');
      await run(s, p);
      s.undoListFailures = 0;
      expect(snap(s).first, before.first, reason: 'the book');
      expect(snap(s).skip(1), before.skip(1), reason: 'the undo stack');
    });
  }

  test('undoImport undoes only the import\'s own step: after the user\'s next step it does nothing', () async {
    final (s, p) = await setUp();
    final x = ex(s);
    final r = await x.confirm(await x.preview(p));
    expect(r.eventLabel, startsWith('apply import '));
    await s.apply({'event_id': 'mine-2', 'received': at, 'source': 'manual', 'rows': [
      {'date': '2027-04-02', 'category': 'food', 'currency': 'JPY', 'amount_jpy': 300, 'payment_method': 'cash', 'store': '八百屋', 'claim': false, 'note': '', 'status': 'posted'}
    ]});
    final after = snap(s);
    expect(await x.undoImport(r), 0);
    expect(snap(s), after);
  });

  test('undoImport with an unknown step before the import still undoes the import itself (its label), nothing else', () async {
    final (s, p) = await setUp();
    final before = snap(s);
    final x = ex(s);
    final pv = await x.preview(p);
    s.undoListFailures = 1; // the read before the import fails
    final r = await x.confirm(pv);
    expect(r.undoBefore, isNull);
    expect(await x.undoImport(r), 1);
    expect(snap(s), before);
    expect(await x.undoImport(r), 0, reason: 'the user\'s own step is never undone');
    expect(snap(s), before);
  });
}
