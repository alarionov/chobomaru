// A malformed core answer (a key missing, a wrong type, null, a list where an object belongs, text that is
// not JSON) never crashes the app with a cast error and never leaves an action half done. Every
// core-facing call is fed a set of malformed answers through a fake core (the engine's string answers, as
// the FFI returns them): it either reads the answer tolerantly or throws CoreAnswerError, which the UI shows
// as the plain "Something went wrong reading the book. Nothing was changed." (lib/app/plain_error.dart).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/plain_error.dart';
import 'package:chobomaru/app/receipt_photos.dart' show sweepOrphanPhotos;
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/app/storage_full.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/core/json_read.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/data/exchange/chobo_zip.dart';
import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/book_row.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/duplicates_source.dart';
import 'package:chobomaru/screens/book/ledger_source.dart';
import 'package:chobomaru/screens/settings/export_import.dart' show notImportedWhere, notImportedWhy;
import 'package:chobomaru/screens/summary/fixed/fixed_store.dart';
import 'package:chobomaru/screens/summary/period_source.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/store/money.dart';
import 'package:chobomaru/ui/format.dart' show ruleStaysTexts;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';
import '../summary/summary_test.dart' as summary;
import 'book_fakes.dart';

/// The engine, answering every store / ledger call with [answer] (the core's JSON text), or a store op /
/// `period` with its own answer from [byOp].
class FakeCore implements CoreEngine {
  FakeCore(this.answer, [this.byOp = const {}]);
  String answer;
  final Map<String, String> byOp;

  @override
  Future<String> storeOp(Map<String, Object?> op) async => byOp[op['op']] ?? answer;
  @override
  Future<String> ledgerApply(Map<String, Object?> event) async => answer;
  @override
  Future<String> ledgerDecide(Map<String, Object?> decision) async => answer;
  @override
  Future<String> ledgerPeriod(Map<String, Object?> spec) async => byOp['period'] ?? answer;
  @override
  Future<void> storeOpen(Map<String, Object?> config) async {}
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('FakeCore: ${i.memberName}');
}

/// Every key the app reads from a JSON document (lib/), so a "wrong type everywhere" answer reaches them all.
Set<String> appKeys() {
  final keys = <String>{};
  final re = RegExp(r"""(?:\[\s*'|\.(?:str|num_|int_|bool_|obj|objOrNull|list_|objs)\(\s*')([a-z_0-9]+)'""");
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart') || f.path.replaceAll('\\', '/').contains('lib/l10n/')) continue;
    keys.addAll(re.allMatches(f.readAsStringSync()).map((m) => m[1]!));
  }
  return keys;
}

/// Malformed answers: not JSON, scalars, empty or odd lists, and objects whose every known key has a wrong
/// type (null, text, a number, a bool, a list, an object, nested wrong objects).
List<String> malformed() {
  final keys = appKeys();
  Map<String, Object?> all(Object? v) => {for (final k in keys) k: v};
  return [
    '', 'null', 'not json {', '42', '"text"', 'true', '[]', '{}', '[1,"a",null,true]', '[[]]', '[{}]', '[null]',
    for (final v in <Object?>[null, 'x', -7.5, 3, true, [], {}, [1, 'x', null], [{}], ['x']]) jsonEncode(all(v)),
    jsonEncode(all(all('x'))),
    jsonEncode(all([all(3)])),
    jsonEncode([all('x')]),
    jsonEncode([all(null), all({})]),
  ];
}

final now = DateTime(2027, 3, 20, 12);

ConfirmedReceipt receipt() => ConfirmedReceipt(
    merchant: 'Shop', date: '2027-03-20', total: 1200, items: const [{'name': 'a', 'amount': 1200, 'tax_rate': 8}], category: 'food', paymentMethod: 'cash');

/// Each core-facing call, and what the app then does with the answer (reads every field it shows).
Map<String, Future<Object?> Function(BookStore b)> calls() {
  LedgerSource src(BookStore b) => BookLedgerSource(b);
  ReceiptStore rs(BookStore b) => ReceiptStore(ledger: b, op: b.rawOp);
  BookExchange ex(BookStore b) => BookExchange(store: BookStoreExchange(b), appVersion: 't', container: const PendingCoreContainer(), clock: () => now);
  Object? readRow(Map<String, Object?> j) {
    final r = BookRow(j);
    return [r.id, r.eventId, r.date, r.store, r.category, r.payment, r.amount, r.amountJpy, r.amountOriginal, r.amountText, r.negative, r.note,
        r.source, r.status, r.state, r.claim, r.currency, r.fileSha256, r.editable, r.flag, r.held, r.visible];
  }

  return {
    'op info': (b) => b.op({'op': 'info'}),
    'rawOp undo_list': (b) => b.rawOp({'op': 'undo_list'}),
    'rows': (b) async => (await b.rows()).map(readRow).toList(),
    'artifacts': (b) => b.artifacts(ids: ['e1']),
    'paymentMethods': (b) => b.paymentMethods(),
    'month + totals': (b) async => otherCurrenciesText(await b.month(DateTime(2027, 3))),
    'apply': (b) => b.apply({'event_id': 'e1'}),
    'decide': (b) => b.decide({'key': 'e1', 'decision': 'keep'}),
    'updateRow': (b) => b.updateRow('r1', {'store': 'x'}, now),
    'backup': (b) => b.backup(now.toUtc()),
    'migration (store_open + migration_status + migrate + info)': (b) async {
      final d = await Directory.systemTemp.createTemp('fz');
      try {
        final (info, m) = await openAndMigrate(d, storeOpen: b.engine.storeOpen, op: b.op, nowUtc: now.toUtc());
        return [classifierSetup(info, info, now), m, BookStore.latestSchema];
      } finally {
        d.deleteSync(recursive: true);
      }
    },
    // pass15 ops
    'migrateBook': (b) => migrateBook(b.op, '/nowhere/pre.sqlite'),
    'fillSources (never throws)': (b) => b.fillSources(),
    'duplicates find': (b) async {
      final r = await CoreDuplicatesSource(b).find();
      return [
        r.exactAmountLeaving,
        for (final g in r.exact) [g.key, g.reason, g.amountLeaving, g.keep.allRowIds, for (final e in g.remove) [e.rowId, e.allRowIds, e.amount, e.date]],
        for (final g in r.sameContent) [g.key, g.tier, g.amountLeaving, for (final f in g.fields) [f.field, f.same, f.values], for (final e in g.entries) e.allRowIds],
      ];
    },
    'duplicates removeExact': (b) async {
      final r = await CoreDuplicatesSource(b).removeExact();
      return [r.removed, r.amountLeaving, r.undo];
    },
    'duplicates removeSame': (b) async => (await CoreDuplicatesSource(b).removeSame('c-1')).removed,
    'duplicates remove': (b) async => (await CoreDuplicatesSource(b).remove(['r1'])).amountLeaving,
    'duplicates markSeparate': (b) => CoreDuplicatesSource(b).markSeparate('c-1'),
    'setItemCategory': (b) async {
      final e = await b.setItemCategory('e1', 0, 'food', now);
      return [e.moves, e.rows, e.undo, e.moved];
    },
    'moveEntries': (b) async => (await b.moveEntries(const [{'row_id': 'r1'}], 'food', now)).moves,
    'queryEntries': (b) async {
      final p = await b.queryEntries(after: 'x');
      return [p.level, p.entries, p.totals, p.next];
    },
    'setArtifactPhoto': (b) => b.setArtifactPhoto('e1', present: false),
    'orphanPhotos': (b) async => [for (final o in await b.orphanPhotos()) [o.sha, o.since, o.artifacts]],
    'orphan sweep': (b) async {
      final d = await Directory.systemTemp.createTemp('fz');
      try {
        return await sweepOrphanPhotos(d, before: now, orphans: b.orphanPhotos, markAbsent: (a) => b.setArtifactPhoto(a, present: false));
      } finally {
        d.deleteSync(recursive: true);
      }
    },
    'skippedRowsOf (apply_to_past)': (b) async => skippedRowsOf(await b.apply({'event_id': 'r'})),
    'ledger rows': (b) async => (await src(b).rows(start: DateTime(2027, 3), end: DateTime(2027, 3, 31))).map(readRow).toList(),
    'ledger setup': (b) async {
      final s = await src(b).setup();
      return [for (final c in s.categories) s.categoryLabel(c.id), for (final p in s.payments) s.paymentLabel(p.id)];
    },
    'ledger deleteRow': (b) => src(b).deleteRow('r1'),
    'ledger undo': (b) => src(b).undo(),
    'ledger artifactOf': (b) => src(b).artifactOf(rowId: 'r1', eventId: 'e1', date: '2027-03-20'),
    'loadBookPayments': (b) => loadBookPayments(b),
    'receipt preview': (b) async {
      final a = await rs(b).preview({'event_id': 'e1', 'item_categories': []});
      return [a.mode, a.main, a.unallocated, for (final p in a.parts) [p.category, p.amount, p.items], a.rateAssumed, a.rateUnknown];
    },
    'receipt undoTop': (b) => rs(b).undoTop(),
    'receipt classify': (b) => rs(b).classify({'store': 'x'}),
    'receipt categories': (b) => rs(b).categories(),
    'receipt proposeItemRule': (b) => rs(b).proposeItemRule(itemLabel: 'a', category: 'food', now: now),
    'receipt itemSuspects': (b) async {
      final s = await rs(b).itemSuspects(receipt: const {}, lines: const []);
      return [s.sum, s.sumHolds, s.targets, for (final i in s.items) [i.amount, i.reasons, i.amountLines], s.removeMarked?.remove];
    },
    'receipt confirmItemRule': (b) => rs(b).confirmItemRule({'valid': true, 'rule': {'rule_id': 'x'}, 'would_change': [1]}, now, applyToPast: true),
    'approveBatch': (b) async {
      final o = await approveBatch(rs(b), [{'event_id': 'e1'}], now);
      return [o.byEvent, o.undoId];
    },
    'undoBatch': (b) => undoBatch(rs(b), 3, ['r1'], now),
    'applyReceipt (never throws)': (b) async {
      final o = await applyReceipt(store: rs(b), r: receipt(), ocrLines: const ['a'], now: now, itemCategories: const [{'index': 0, 'category': 'treats'}]);
      return [o.outcome, o.added, o.counted, o.stored, o.splitRefused];
    },
    'duplicates undo': (b) => CoreDuplicatesSource(b).undo(),
    'duplicates artifactOf': (b) => CoreDuplicatesSource(b).artifactOf(const DupEntry(rowId: 'r1', eventId: 'e1', date: '2027-03-20', shop: 's', amount: 1)),
    'summary period': (b) => BookStorePeriodSource(b).period({'kind': 'month', 'start': '2027-03-01', 'end': '2027-03-31'}),
    'summary bookInfo': (b) => BookStorePeriodSource(b).bookInfo(),
    'fixed list': (b) async {
      final l = await BookFixedCostStore(b).list();
      return [l.nextId, for (final i in l.items) i.toJson()];
    },
    'fixed budgets': (b) async => hasCategoryBudget(await BookFixedCostStore(b).budgets(), 'food'),
    'fixed categories': (b) => BookFixedCostStore(b).categories(),
    'fixed save': (b) => BookFixedCostStore(b)
        .save(FixedItem(id: 'f1', label: 'rent', category: 'housing', paymentMethod: 'cash', day: 1, currency: 'JPY', amount: 1, from: '2027-01'), now),
    'fixed delete': (b) => BookFixedCostStore(b).delete('f1', now),
    'export members': (b) => ex(b).coreMembers(),
    'export build': (b) async => (await ex(b).buildExport(csvOnly: true)).rows,
    'import preview': (b) async {
      final p = await ex(b).preview(BookPackage(members: const {csvMember: 'a'}, settings: const {}, meta: const {}));
      return [p.rows, p.held, p.total, p.settingsCounts, p.restored, p.firstDate, p.refusal, for (final n in p.notImported) n.code];
    },
    // pass15c
    'import confirm (not_imported)': (b) async {
      final pkg = BookPackage(members: const {csvMember: 'a'}, settings: const {}, meta: const {});
      final r = await ex(b).confirm(ImportPreview(
          package: pkg, rows: 1, held: 0, rejected: 0, firstDate: null, lastDate: null, total: 0, possibleDuplicates: 0, sameFile: false, settingsCounts: const {}));
      return [r.added, for (final n in r.notImported) [n.file, n.line, n.section, n.index, n.code]];
    },
    // pass15f: the checked block and per-item reader / confirmed (replaces the removed import settings setup call)
    'itemSuspects checked': (b) async {
      final s = await rs(b).itemSuspects(receipt: const {}, lines: const []);
      final c = s.checked;
      return [c?.secondReader, c?.dateCount, c?.date.value, c?.total.reader, c?.confirmed, c?.items, for (final i in s.items) [i.reader, i.confirmed]];
    },
    'proposeItemRule would_skip': (b) async {
      final p = await rs(b).proposeItemRule(itemLabel: 'a', category: 'food', now: now);
      return wouldSkipOf(p);
    },
  };
}

void expectPlain(Object e, String why) {
  expect(e, isA<CoreAnswerError>(), reason: why);
  for (final lang in ['en', 'ja']) {
    final l = lookupAppLocalizations(Locale(lang));
    expect(plainFailure(l, e), l.errBookAnswer, reason: why);
    expect(failText(l, e, l.bookActionFailed), l.bookActionFailed(l.errReasonBookAnswer), reason: why);
  }
}

void main() {
  test('a row with every field missing reads as blanks', () {
    final r = BookRow(const {});
    expect([r.id, r.eventId, r.date, r.store, r.category, r.payment, r.amount, r.currency], ['', '', '', '', '', '', 0, 'JPY']);
    expect(r.amountText, isNotEmpty);
  });

  test('a payment method without id or label', () {
    final p = BookPayment.fromJson(const {'id': null});
    expect(p.id, '');
  });

  test('fuzz: every core-facing call, every malformed answer: read tolerantly or a plain message, never a crash', () async {
    final answers = malformed();
    final all = calls();
    final problems = <String>[];
    for (final MapEntry(key: name, value: call) in all.entries) {
      for (final a in answers) {
        final b = BookStore.over(FakeCore(a), '/nowhere/book.sqlite');
        try {
          await call(b);
        } catch (e, st) {
          if (e is! CoreAnswerError) {
            problems.add('$name <- ${a.length > 60 ? '${a.substring(0, 60)}…' : a}: ${e.runtimeType}: ${'$e'.split('\n').first}\n'
                '${'$st'.split('\n').take(3).join('\n')}');
          } else {
            expectPlain(e, '$name <- $a');
          }
        }
      }
    }
    expect(problems, isEmpty, reason: '${problems.length} problems:\n${problems.take(15).join('\n\n')}');
    expect(all.length, greaterThan(55)); // 41 before pass15 + 13 pass15 ops + 2 pass15c (pass15f: import settings setup out, item_suspects checked in): a call removed by accident shows here
  });

  test('not_imported read tolerantly: not a list = nothing; a bad entry still counts (it was left out); odd fields ignored', () {
    for (final v in [null, 'x', 3, {'a': 1}]) {
      expect(NotImported.listOf(v), isEmpty, reason: '$v');
    }
    final n = NotImported.listOf([
      1, // not an object: still left out, generic reason, no place
      null,
      {'code': 'a_code_from_a_newer_core', 'location': {'file': 'csv', 'line': 3}}, // unknown code: generic reason
      {'code': 'bad_date'}, // no location
      {'code': 'bad_amount', 'location': 'line 4'}, // location of the wrong type
      {'code': 7, 'location': {'file': 3, 'line': 'x', 'section': [], 'index': 'a'}}, // every field of the wrong type
      {'code': 'does_not_fit', 'location': {'file': 'rows_json', 'section': 'pending', 'index': 2.0}, 'reason': 'x', 'extra': true},
      // the pass15c shape (top-level line / reason) is no longer read: no place, generic reason
      {'line': 9, 'reason': ['amount in USD cannot be read: x']},
      {'code': 'artifact_details_invalid', 'location': {'file': 'rows_json', 'section': 'artifacts', 'index': null}},
    ]);
    expect([for (final e in n) (e.file, e.line, e.section, e.index, e.code)], [
      (null, null, null, null, NotImportedCode.unknown),
      (null, null, null, null, NotImportedCode.unknown),
      ('csv', 3, null, null, NotImportedCode.unknown),
      (null, null, null, null, NotImportedCode.badDate),
      (null, null, null, null, NotImportedCode.badAmount),
      (null, null, null, null, NotImportedCode.unknown),
      ('rows_json', null, 'pending', 2, NotImportedCode.doesNotFit),
      (null, null, null, null, NotImportedCode.unknown),
      ('rows_json', null, 'artifacts', null, NotImportedCode.artifactDetailsInvalid),
    ]);
    expect(leftOutCount(n), 8, reason: 'only the purchase that kept its rows is not counted as left out');
    for (final lang in ['en', 'ja']) {
      final l = lookupAppLocalizations(Locale(lang));
      for (final e in n) {
        expect(notImportedWhere(l, e), isNotEmpty);
        expect(notImportedWhy(l, e.code), isNotEmpty);
      }
      expect(notImportedWhy(l, n[2].code), l.exchangeWhyOther, reason: 'an unknown code: the generic plain reason');
      expect(notImportedWhere(l, n[3]), l.exchangeNotImportedEntry, reason: 'no location: "an entry of the file"');
      expect(notImportedWhere(l, n[2]), l.exchangeNotImportedLine(3));
      expect(notImportedWhere(l, n.last), l.exchangeNotImportedSection('artifacts'));
    }
  });

  test('would_skip read tolerantly: absent, not a map, or a value that is not a positive number = not listed', () {
    for (final v in [null, 'x', 3, [1], <String, Object?>{}]) {
      expect(wouldSkipOf({'would_skip': v}), isEmpty, reason: '$v');
    }
    expect(wouldSkipOf(const {}), isEmpty);
    expect(wouldSkipOf({'would_skip': {'user': '2', 'import': -1, 'migrated': 1.0, 'split_receipts': null, 'x': true, 'other': 2}}), {'migrated': 1, 'other': 2});
    for (final lang in ['en', 'ja']) {
      final l = lookupAppLocalizations(Locale(lang));
      expect(ruleStaysTexts(l, {'other': 2}), isEmpty, reason: 'a kind the app does not know is not said');
    }
  });

  test('split_purchases (pass15e) read tolerantly: present but not a positive number = no split sentence; absent = the pass15d count', () {
    const ws = {'user': 0, 'import': 0, 'migrated': 0, 'split_receipts': 4};
    for (final v in [null, 'x', -1, 0, [1], true]) {
      expect(ruleStaysOf({'would_skip': ws, 'split_purchases': v}), isEmpty, reason: '$v');
    }
    expect(ruleStaysOf({'would_skip': ws, 'split_purchases': 2.0}), {'split_purchases': 2});
    expect(ruleStaysOf({'would_skip': ws}), {'split_purchases': 4}, reason: 'a pass15d answer counted purchases');
    expect(ruleStaysOf(const {}), isEmpty);
    expect(ruleStaysOf({'would_skip': 'x', 'split_purchases': 3}), {'split_purchases': 3});
  });

  test('applyReceipt: an unreadable answer is a save error in plain words (never thrown)', () async {
    for (final a in ['not json', '[1]', 'null', '"x"']) {
      final b = BookStore.over(FakeCore(a), '/nowhere');
      final o = await applyReceipt(store: ReceiptStore(ledger: b, op: b.rawOp), r: receipt(), ocrLines: const ['a'], now: now);
      expect(o.storeResult['error'], isNotNull, reason: a);
      final l = lookupAppLocalizations(const Locale('en'));
      expect(plainFailure(l, o.storeResult['error']), l.errBookAnswer, reason: a);
    }
  });

  group('no half state', () {
    test('Approve: a batch whose answer cannot be read is undone (nothing changed), then a plain message', () async {
      for (final bad in <Object?>[
        'x',
        null,
        <String, Object?>{'undo': true},
        {'events': 'x', 'undo': true},
        {'events': [{'event_id': 'e1'}], 'undo': true},
      ]) {
        final undo = <Map<String, Object?>>[{'id': 1, 'label': 'setup'}];
        var undone = 0;
        Future<Object?> op(Map<String, Object?> o) async {
          switch (o['op']) {
            case 'undo_list':
              return [...undo];
            case 'undo':
              undo.removeAt(0);
              undone++;
              return {};
            case 'apply_batch':
              undo.insert(0, {'id': 2, 'label': 'apply_batch 2'}); // the core applied it ...
              return bad; // ... but its answer cannot be read
          }
          throw StateError('op ${o['op']}');
        }

        Object? err;
        try {
          await approveBatch(ReceiptStore(ledger: _NoLedger(), op: op), [{'event_id': 'e1'}, {'event_id': 'e2'}], now);
        } catch (e) {
          err = e;
        }
        expectPlain(err!, '$bad');
        expect(undone, 1, reason: '$bad: the batch was undone');
        expect(undo, [{'id': 1, 'label': 'setup'}], reason: '$bad: the earlier action is kept');
      }
    });

    test('Approve: an unreadable answer when the core applied nothing undoes nothing', () async {
      var undone = 0;
      Future<Object?> op(Map<String, Object?> o) async => switch (o['op']) {
            'undo_list' => [{'id': 1, 'label': 'apply_batch 3'}],
            'undo' => {'n': undone++},
            _ => 'x',
          };
      await expectLater(approveBatch(ReceiptStore(ledger: _NoLedger(), op: op), [{'event_id': 'e1'}], now), throwsA(isA<CoreAnswerError>()));
      expect(undone, 0, reason: "the user's earlier batch stays");
    });

    test('Import: an import whose answer cannot be read is undone (settings included); the book is as it was', () async {
      final src = await seededBook();
      final file = await BookExchange(store: src, appVersion: 't', container: const PendingCoreContainer(), clock: () => now).buildExport();
      final dst = _ImportAnswerBroken();
      await dst.op({'op': 'setup', ...defaultSetup(DateTime(2027, 4, 10))});
      final before = jsonEncode(dst.st), undoBefore = dst.undo.length;
      final x = BookExchange(store: dst, appVersion: 't', container: const PendingCoreContainer(), clock: () => now);
      final pv = await x.preview(await x.decode(PickedFile(file.name, file.bytes)));
      Object? err;
      try {
        await x.confirm(pv);
      } catch (e) {
        err = e;
      }
      expectPlain(err!, 'import');
      expect(jsonEncode(dst.st), before, reason: 'the import (with the file\'s settings) was undone');
      expect(dst.undo.length, undoBefore);
    });
  });

  group('screens: a malformed answer shows plain words, never a crash or raw text', () {
    bool rawOnScreen() => find
        .byWidgetPredicate((w) =>
            w is Text &&
            RegExp(r'unexpected core answer|is not a subtype|TypeError|FormatException|Null check|NoSuchMethod')
                .hasMatch(w.data ?? w.textSpan?.toPlainText() ?? ''))
        .evaluate()
        .isNotEmpty;

    for (final a in [
      'not json',
      '[1]',
      '{"rows": "x", "total": "x", "pending": [], "other_currencies": {"a": 1}}',
      jsonEncode([{'row_id': 5, 'date': 3, 'amount_jpy': 'x', 'state': []}]),
      jsonEncode([{'row_id': 'r1', 'date': '2027-03-02', 'amount_jpy': 'x', 'store': 7, 'currency': 3, 'state': 'live'}]),
    ]) {
      testWidgets('Book <- $a', (t) async {
        t.view.physicalSize = const Size(393 * 3, 852 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final b = BookStore.over(FakeCore(a), '/nowhere');
        await t.pumpWidget(bookApp(BookScreen(source: BookLedgerSource(b), initialMonth: DateTime(2027, 3), now: () => now)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(rawOnScreen(), isFalse);
      });

      testWidgets('Summary <- $a', (t) async {
        final b = BookStore.over(FakeCore(a), '/nowhere');
        await t.pumpWidget(summary.app(SummaryScreen(source: BookStorePeriodSource(b), clock: () => now)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(rawOnScreen(), isFalse);
      });
    }

    // rows the Book shows, each field of the wrong type, with a period / categories answer of wrong types
    for (final bad in malformed().where((a) => a.startsWith('{'))) {
      testWidgets('Book: odd rows and totals ${bad.length > 40 ? bad.substring(0, 40) : bad}', (t) async {
        t.view.physicalSize = const Size(1280, 800); // the wide table too
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final rows = jsonEncode([
          {...jsonDecode(bad) as Map, 'row_id': 'r1', 'state': 'live'},
          {'row_id': 'r2', 'state': 'held', 'date': 5, 'store': [], 'amount_jpy': 'x', 'currency': 'USD', 'amount_original': {}},
        ]);
        final b = BookStore.over(FakeCore(bad, {'rows': rows}), '/nowhere');
        await t.pumpWidget(bookApp(BookScreen(source: BookLedgerSource(b), initialMonth: DateTime(2027, 3), now: () => now)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(rawOnScreen(), isFalse);
        expect(find.byKey(const ValueKey('book-row-r1')), findsOneWidget);
      });
    }

    for (final bad in malformed().where((a) => a.startsWith('{'))) {
      testWidgets('Summary: a period document of wrong types ${bad.length > 40 ? bad.substring(0, 40) : bad}', (t) async {
        final b = BookStore.over(FakeCore(bad), '/nowhere');
        await t.pumpWidget(summary.app(SummaryScreen(source: BookStorePeriodSource(b), clock: () => now)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(rawOnScreen(), isFalse);
      });
    }

    testWidgets('Book: an unreadable rows answer says so in plain words', (t) async {
      final b = BookStore.over(FakeCore('not json'), '/nowhere');
      await t.pumpWidget(bookApp(BookScreen(source: BookLedgerSource(b), initialMonth: DateTime(2027, 3), now: () => now)));
      await t.pumpAndSettle();
      final l = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l.bookLoadFailed(l.errReasonBookAnswer)), findsOneWidget);
    });
  });
}

class _NoLedger implements LedgerApi {
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) => throw UnimplementedError();
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) => throw UnimplementedError();
}

/// A faithful store whose `rules` answer cannot be read: the import fails after its settings step.
/// The core makes the import (settings and lines, one step) but its answer cannot be read (core pass15f: the import
/// is one call; the app undoes it rather than leave the book half-known).
class _ImportAnswerBroken extends FakeExchangeStore {
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    final r = await super.apply(e);
    if (e['source'] == 'import' && (e['options'] as Map?)?['dry_run'] != true) throw CoreAnswerError('import: unreadable');
    return r;
  }
}

