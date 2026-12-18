// Contract tests against the RECORDED answers of the pass15 core (test/fixtures/core_pass15, tool/core_pass15/
// record.sh): the app's readers and the app's calls take exactly the shapes the core gave on invented data. When
// the core snapshot changes, re-record and these say what moved.
import 'dart:convert';

import 'package:chobomaru/app/plain_error.dart' show plainFailure, plainReason;
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/chat/chat_book.dart';
import 'package:chobomaru/chat/chat_controller.dart' show applyRuleProposal;
import 'package:chobomaru/chat/chat_tools.dart' show ChatCategory;
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/core/engine.dart' show CoreEngine;
import 'package:chobomaru/data/exchange/book_exchange.dart'
    show BookExchange, ImportRefusal, SettingsApplied, SkipReason, NotImported, NotImportedCode, ReceiptText, exportBookOp, importOptions, leftOutCount;
import 'package:chobomaru/data/exchange/book_format.dart' show BookPackage;
import 'package:chobomaru/data/exchange/exchange_store.dart' show ExchangeStore;
import 'package:chobomaru/l10n/app_localizations.dart' show AppLocalizations;
import 'package:chobomaru/screens/settings/export_import.dart' show importRefusalText, notImportedWhere, notImportedWhy, settingsAppliedLines;
import 'package:chobomaru/ui/display_names.dart' show categoryName;
import 'package:chobomaru/l10n/app_localizations_en.dart';
import 'package:chobomaru/l10n/app_localizations_ja.dart';
import 'package:chobomaru/screens/book/book_row.dart';
import 'package:chobomaru/screens/book/duplicates_source.dart';
import 'package:chobomaru/screens/book/ledger_source.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/format.dart' show leftByOriginOf, ruleLeftTexts, ruleStaysTexts;
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/core_pass15.dart';

/// A LedgerApi answering with recorded documents; records what the app sent.
class _Ledger implements LedgerApi {
  _Ledger(this.answers);
  final List<Map<String, Object?>> answers;
  final applied = <Map<String, Object?>>[], decided = <Map<String, Object?>>[];
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    applied.add(e);
    return answers.removeAt(0);
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async {
    decided.add(d);
    return {};
  }
}

/// A CoreEngine whose store ops are answered by [answer] (BookStore.over).
class _Engine implements CoreEngine {
  _Engine(this.answer);
  final Object? Function(Map<String, Object?> op) answer;
  final sent = <Map<String, Object?>>[];
  @override
  Future<String> storeOp(Map<String, Object?> op) async {
    sent.add(op);
    return jsonEncode(answer(op));
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// The rule side of a chat book, over recorded answers.
class _RuleBook implements ChatBook {
  _RuleBook(this.past);
  final Map<String, Object?> past;
  final applied = <Map<String, Object?>>[];
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    applied.add(e);
    return e['op'] == 'apply_to_past' ? past : {'outcome': 'applied'};
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};
  @override
  Future<Map<String, Object?>> op(Map<String, Object?> o) async => {};
  @override
  Future<List<ChatCategory>> categories() async => const [];
  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async => {};
}

ConfirmedReceipt _receipt() => ConfirmedReceipt(merchant: 'テスト商店 本町店', date: '2026-12-05', total: 1080, items: const [
      {'name': '牛乳', 'amount': 300}
    ]);

void main() {
  final now = DateTime(2026, 12, 13, 10);
  final en = AppLocalizationsEn(), ja = AppLocalizationsJa();

  group('1. count everything (the core default)', () {
    final c = recorded('count_everything');

    test('recorded: the same photo twice, a manual entry twice, the same receipt from another photo: all added, nothing to decide', () {
      for (final a in [...(c['same_photo_twice'] as List), ...(c['manual_twice'] as List), c['same_receipt_other_photo'], ...(c['same_content'] as List)]) {
        expect(answer(a)['outcome'], 'added');
        expect(answer(a)['decisions_needed'], isEmpty);
      }
    });

    test('a second save of the same receipt: added and counted, no decide, no option sent', () async {
      final l = _Ledger([for (final a in c['same_photo_twice'] as List) answer(a)]);
      final store = ReceiptStore(ledger: l, op: (_) async => throw StateError('no op'));
      for (var i = 0; i < 2; i++) {
        final o = await applyReceipt(store: store, r: _receipt(), ocrLines: const ['テスト商店'], imageSha: 'a' * 64, now: now.add(Duration(minutes: i)));
        expect([o.added, o.counted, o.stored], [true, true, true]);
      }
      expect(l.decided, isEmpty);
      for (final e in l.applied) {
        expect(e.containsKey('options'), isFalse);
      }
    });
  });

  group('2. duplicates (stage 1)', () {
    final d = recorded('duplicates');

    test('the recorded report reads whole: entries carry row_ids, groups their tier, the extra fields are kept', () {
      final r = DuplicatesReport.fromJson(answer(d['groups']));
      expect(r.exact, hasLength(1));
      expect(r.exact.single.remove.map((e) => e.allRowIds), [
        ['rcpt-20261205T150000000-aaaa0001'],
        ['rcpt-20261205T160000000-bbbb0002']
      ]);
      expect(r.exactAmountLeaving, 2160);
      expect(r.sameContent, hasLength(2));
      expect(r.sameContent.map((g) => g.tier), everyElement(isNotNull));
      expect(r.sameContent.first.fields.map((f) => f.field), containsAll(['shop', 'date', 'total', 'items', 'photo', 'time', 'receipt_no']));
    });

    test('the source sends the core ops: remove_exact, resolve same / separate, remove_rows; reads their answers', () async {
      final sent = <Map<String, Object?>>[];
      final answers = {
        'duplicate_groups': d['groups'],
        'duplicates_remove_exact': d['remove_exact'],
        'remove_rows': d['remove_rows'],
      };
      final src = CoreDuplicatesSource.over(
          op: (o) async {
            sent.add(o);
            if (o['op'] == 'duplicates_resolve') return answer(o['action'] == 'same' ? d['resolve_same'] : d['resolve_separate']);
            return answer(answers[o['op']]);
          },
          ledger: _NoLedger(),
          now: () => now);
      final r = await src.find();
      final x = await src.removeExact();
      expect([x.removed.length, x.amountLeaving, x.undo], [2, 2160, true]);
      final s = await src.removeSame(r.exact.single.key);
      expect([s.amountLeaving, s.undo], [2160, true]);
      await src.markSeparate(r.sameContent.first.key);
      final rr = await src.remove([for (final e in r.exact.single.remove) ...e.allRowIds]);
      expect(rr.amountLeaving, 2160);
      expect(sent.map((o) => o['op']), ['duplicate_groups', 'duplicates_remove_exact', 'duplicates_resolve', 'duplicates_resolve', 'remove_rows']);
      expect(sent[1]['at'], isoLocal(now));
      expect(sent[2], containsPair('action', 'same'));
      expect(sent[3], containsPair('action', 'separate'));
      expect(sent[4]['row_ids'], ['rcpt-20261205T150000000-aaaa0001', 'rcpt-20261205T160000000-bbbb0002']);
    });

    test('the core refusing (a resolved group, a row gone, another stage) is a plain message, never raw text', () {
      for (final k in ['resolve_unknown', 'remove_rows_again', 'bad_stage']) {
        final e = recordedError(d[k]);
        for (final l in [en, ja]) {
          final text = plainFailure(l, e);
          expect(text, isNot(contains('not_found')), reason: k);
          expect(text, isNot(contains('{')), reason: k);
        }
      }
    });

    test('a book not migrated yet: DuplicatesUnavailable', () async {
      final mig = recorded('migration');
      final src = CoreDuplicatesSource.over(op: (_) async => throw recordedError(mig['duplicates_before']), ledger: _NoLedger());
      await expectLater(src.find(), throwsA(isA<DuplicatesUnavailable>()));
    });
  });

  group('4. item edits and rules', () {
    final it = recorded('items');

    test('set_item_category / move_entries / update_row category: moves, rows, undo read from the recorded answers', () async {
      final eng = _Engine((o) => switch (o['op']) {
            'set_item_category' => it['set_item_category'],
            'move_entries' => it['move_entries'],
            _ => {},
          });
      final b = BookStore.over(eng, 'x');
      final s = await b.setItemCategory('rcpt-20261209T100000000-ffff0006', 1, 'treats', now);
      expect(s.moves, [(from: 'food', to: 'treats', amount: 300)]);
      expect(s.rows.map((r) => r['row_id']), ['rcpt-20261209T100000000-ffff0006', 'rcpt-20261209T100000000-ffff0006-c1']);
      expect(s.undo, isTrue);
      final m = await b.moveEntries([
        {'artifact_id': 'rcpt-20261208T100000000-eeee0005', 'idx': 0}
      ], 'treats', now);
      expect([m.moved, m.undo, m.moves.single.amount], [1, true, 300]);
      expect(eng.sent.first, {'op': 'set_item_category', 'artifact_id': 'rcpt-20261209T100000000-ffff0006', 'idx': 1, 'category': 'treats', 'at': isoLocal(now)});
      expect(ItemEdit.fromJson(answer(it['set_item_category_same'])).undo, isFalse);
      expect(ItemEdit.fromJson(answer(it['update_row_category'])).moves.single.to, 'other');
    });

    test('apply_to_past: the user\'s own rows are left (skipped_user) and said plainly; changed counts only what moved', () async {
      final past = answer(it['apply_to_past_shop']);
      expect(skippedRowsOf(past), 1);
      final book = _RuleBook(past);
      final r = await applyRuleProposal(book, answer(it['propose_shop_rule']), now, applyToPast: true);
      expect(r, {
        'rule_added': true,
        'past_purchases_changed': 1,
        'past_purchases_left_as_filed': 1,
        'past_purchases_left_by_origin': {'user': 1},
      });
      expect(skippedByOrigin(past), {'user': 1}, reason: 'pass15b: skipped per origin (user, import, migrated), zeros left out');
      expect(en.ruleLeftAsFiled(1), '1 purchase you filed yourself was left as it is.');
      expect(en.ruleLeftAsFiled(3), '3 purchases you filed yourself were left as they are.');
      expect(ja.ruleLeftAsFiled(3), contains('3件'));
    });

    test('skipped counts read tolerantly: a plain number, a per-origin map (summed), absent or malformed = 0', () {
      expect(skippedRowsOf({'skipped_user': 2}), 2);
      expect(skippedRowsOf({'skipped_user': {'user': 2, 'import': 1}}), 3);
      expect(skippedRowsOf({'skipped': {'user': 2, 'fixed': 1, 'x': 'y'}, 'skipped_user': 2}), 3, reason: 'per origin wins, never counted twice');
      expect(skippedRowsOf({'skipped': 4}), 4);
      for (final v in <Object?>[null, 'two', -1, [1, 2]]) {
        expect(skippedRowsOf({'skipped_user': v}), 0, reason: '$v');
      }
      expect(skippedRowsOf(const {}), 0);
    });

    test('per-origin wording: one plain sentence per origin; an older answer (skipped_user only) still reads', () {
      expect(ruleLeftTexts(en, {'user': 2, 'import': 1, 'migrated': 3}), [
        '2 purchases you filed yourself were left as they are.',
        '1 imported purchase was left as it is.',
        '3 purchases from before the book update were left as they are.',
      ]);
      expect(ruleLeftTexts(en, {'fixed': 2}), ['2 other purchases were left as they are.']);
      expect(ruleLeftTexts(en, const {}, total: 1), ['1 purchase you filed yourself was left as it is.']);
      expect(ruleLeftTexts(en, const {}), isEmpty);
      expect(ruleLeftTexts(ja, {'import': 2}), ['読み込んだ2件の買い物は、そのままにしました。']);
      expect(leftByOriginOf({'user': 1, 'import': 0, 'x': 'y'}), {'user': 1});
      expect(leftByOriginOf('nope'), isEmpty);
    });

    // pass15c: would_change is exactly what will change (the protected rows are no longer in it) and would_skip
    // says what stays per kind; so the preview says the exact number and lists what stays, never "up to" or "all"
    test('the apply-to-past preview says the exact number and lists what stays (would_skip)', () {
      final p = answer(it['propose_shop_rule']);
      final wc = (p['would_change'] as List).length;
      final moved = (answer(it['apply_to_past_shop'])['would_change'] as List).length;
      expect(wc, moved, reason: 'recorded: the preview lists exactly the rows the apply moved');
      expect(wc, 1);
      expect(en.chatPastApply(wc), 'Also re-file 1 past purchase');
      expect(en.reviewRulePast(wc), 'Also change 1 past purchase');
      expect(en.reviewRulePast(3), 'Also change 3 past purchases');
      expect(ja.reviewRulePast(3), '過去の買い物も変更する（3件）');
      expect(ja.chatPastApply(3), '過去の買い物も分類し直す（3件）');
      for (final t in [en.chatPastApply(3), en.reviewRulePast(3), ja.chatPastApply(3), ja.reviewRulePast(3)]) {
        expect(t, isNot(anyOf(contains('up to'), contains('最大'))), reason: t);
      }
      expect(wouldSkipOf(p), {'user': 1});
      expect(ruleStaysTexts(en, ruleStaysOf(p)), ['1 purchase you filed yourself stays as it is.']);
      final all = RegExp(r'\ball (your |the )?past purchases\b|every past purchase', caseSensitive: false);
      for (final t in [en.chatPastApply(wc), en.reviewRulePast(wc), en.chatPastApplyHint, en.reviewRulePastHint, en.chatPastNone, en.reviewRulePastNone]) {
        expect(all.hasMatch(t), isFalse, reason: t);
      }
      expect(en.reviewRuleSavedPast(1), 'Rule added; 1 past purchase changed.');
    });

    test('would_skip per kind, recorded: own choices, imports, split receipts; one plain sentence each (en, ja)', () {
      final ws = recorded('would_skip');
      final p = answer(ws['propose']);
      expect(wouldSkipOf(p), {'user': 1, 'import': 1});
      expect(ruleStaysTexts(en, ruleStaysOf(p)), ['1 purchase you filed yourself stays as it is.', '1 imported purchase stays as it is.']);
      expect(ruleStaysTexts(ja, ruleStaysOf(p)), ['ご自身で分類した1件の買い物はそのままです。', '読み込んだ1件の買い物はそのままです。']);
      final split = answer(it['propose_rule_split_shop']);
      expect(split['would_change'], isEmpty);
      // pass15e: split_receipts counts the split receipt's ROWS (2); split_purchases the receipts (1), for the words
      expect(wouldSkipOf(split), {'split_receipts': 2});
      expect(split['split_purchases'], 1);
      expect(ruleStaysOf(split), {'split_purchases': 1});
      expect(ruleStaysTexts(en, ruleStaysOf(split)), ['1 receipt split across categories stays as it is.']);
      expect(ruleStaysTexts(ja, {'split_purchases': 2}), ['分類ごとに分けた2枚のレシートはそのままです。']);
      expect(ruleStaysTexts(en, {'migrated': 2}), ['2 purchases from before the book update stay as they are.']);
      // the rows the apply moved are exactly the preview's; the protected ones kept their category
      final moved = {for (final w in answer(ws['apply_to_past'])['would_change'] as List) (w as Map)['row_id']};
      expect(moved, {for (final w in p['would_change'] as List) (w as Map)['row_id']});
      for (final r in ws['rows_after'] as List) {
        final row = r as Map;
        expect(row['category'], moved.contains(row['row_id']) ? 'other' : 'food', reason: '$row');
      }
      // include_user: everything listed; would_skip is present (pass15d: always) with zeros, so nothing stays
      final inc = answer(ws['propose_include_user']);
      expect((inc['would_change'] as List).length, 3);
      expect(inc['would_skip'], {'user': 0, 'import': 0, 'migrated': 0, 'split_receipts': 0});
      expect(wouldSkipOf(inc), isEmpty);
      for (final k in ['propose', 'apply_to_past']) {
        expect((answer(ws[k])['would_skip'] as Map).keys.toSet(), {'user', 'import', 'migrated', 'split_receipts'}, reason: k);
        expect(answer(ws[k])['split_purchases'], 0, reason: '$k: pass15e split_purchases sits next to would_skip');
      }
    });

    test('apply_to_past result (pass15c): changed = would_change (exact), left per origin with split receipts', () async {
      final ws = recorded('would_skip');
      final r = await applyRuleProposal(_RuleBook(answer(ws['apply_to_past'])), answer(ws['propose']), now, applyToPast: true);
      expect(r, {
        'rule_added': true,
        'past_purchases_changed': 1,
        'past_purchases_left_as_filed': 2,
        'past_purchases_left_by_origin': {'user': 1, 'import': 1},
      });
      // pass15e: 5 rows of 2 split purchases: the words count the purchases
      final s = await applyRuleProposal(
          _RuleBook({...answer(ws['apply_to_past']), 'would_skip': {'user': 0, 'split_receipts': 5}, 'split_purchases': 2, 'skipped': {'user': 0}}
            ..remove('would_skip_purchases')), // a pass15e answer
          answer(ws['propose']), now,
          applyToPast: true);
      expect(s['past_purchases_left_by_origin'], {'split_purchases': 2});
      expect(s.containsKey('past_purchases_left_as_filed'), isFalse);
      expect(ruleLeftTexts(en, leftByOriginOf(s['past_purchases_left_by_origin'])), ['2 receipts split across categories were left as they are.']);
      // a pass15d answer (no split_purchases; its split_receipts counted purchases): that count is used
      final d = await applyRuleProposal(
          _RuleBook({...answer(ws['apply_to_past']), 'would_skip': {'user': 0, 'split_receipts': 2}, 'skipped': {'user': 0}}..remove('split_purchases')
            ..remove('would_skip_purchases')),
          answer(ws['propose']), now,
          applyToPast: true);
      expect(d['past_purchases_left_by_origin'], {'split_purchases': 2});
      // pass15d: would_change is always exact, also without would_skip (no "older shape" subtraction); the
      // per-origin `skipped` is read only when would_skip is absent
      final old = await applyRuleProposal(
          _RuleBook({'would_change': [1, 2, 3], 'skipped_user': 1}), answer(ws['propose']), now, applyToPast: true);
      expect(old['past_purchases_changed'], 3);
      expect(old['past_purchases_left_by_origin'], {'user': 1});
      // would_skip.user counts rows `skipped` does not (items re-filed by hand): the result follows would_skip
      final hand = await applyRuleProposal(
          _RuleBook({...answer(ws['apply_to_past']), 'would_skip': {'user': 2, 'import': 1, 'migrated': 0, 'split_receipts': 0}}
            ..remove('would_skip_purchases')), answer(ws['propose']), now,
          applyToPast: true);
      expect([hand['past_purchases_left_as_filed'], hand['past_purchases_left_by_origin']], [3, {'user': 2, 'import': 1}]);
    });

    test('the shop rule leaves out the split receipt after an item edit (recorded; contract §7)', () {
      final ids = [for (final w in answer(it['propose_rule_split_shop'])['would_change'] as List) (w as Map)['row_id']];
      final split = [for (final r in answer(it['set_item_category'])['rows'] as List) (r as Map)['row_id']];
      expect(ids.toSet().intersection(split.toSet()), isEmpty, reason: 'no row of a receipt split across categories is offered');
    });

    test('refusals of item edits are plain: a bad item or category never shows raw text', () {
      for (final k in ['set_item_category_bad_idx', 'set_item_category_bad_cat']) {
        expect(plainFailure(en, recordedError(it[k])), isNot(contains('{')));
      }
    });
  });

  group('5. photos', () {
    final p = recorded('photos');
    test('artifact_photo answers the new image state; orphan_photos lists hash, artifacts and since', () async {
      final b = BookStore.over(_Engine((o) => o['op'] == 'artifact_photo' ? p['artifact_photo_off'] : p['orphans_after_delete']), 'x');
      expect(await b.setArtifactPhoto('rcpt-20261205T143200000-aaaa0001', present: false), 'absent');
      final o = (await b.orphanPhotos()).single;
      expect(o.sha, hasLength(64));
      expect(o.artifacts, ['rcpt-20261207T090000000-cccc0003']);
      expect(DateTime.tryParse(o.since!), isNotNull, reason: 'since is a time the sweep can compare');
      expect(answer(p['orphans_after_undo'])['photos'], isEmpty, reason: 'an undone delete: no orphan');
    });
  });

  group('6. export', () {
    final x = recorded('export');
    test('masked is the core default and the app\'s; full keeps the text; none empties it; the app never masks', () {
      expect(exportBookOp(ReceiptText.masked), {'op': 'export_book', 'lines': 'masked'});
      expect(exportBookOp(ReceiptText.full)['lines'], 'full');
      expect(exportBookOp(ReceiptText.none)['lines'], 'none');
      final masked = ((x['masked'] as Map)['lines'] as List).join('\n'), full = ((x['full'] as Map)['lines'] as List).join('\n');
      expect((x['default'] as Map)['lines'], (x['masked'] as Map)['lines']);
      expect(masked, isNot(contains('1234-5678-9012-3456')));
      expect(full, contains('1234-5678-9012-3456'));
      expect(masked, contains('T1234567890123'), reason: 'registration numbers are never masked');
      expect(((x['none'] as Map)['lines'] as List).every((t) => t == ''), isTrue);
    });
  });

  group('7. receipt time, orientation, rows.artifact_id, the unallocated remainder', () {
    final u = recorded('unallocated');
    test('the event sends orientation 0 and no time; the core extracted the time (a sent one is ignored)', () {
      final a = receiptArtifact({
        'lines': [
          {'text': 'a', 'box': [0, 0, 1, 1]}
        ],
        'image_size': [600, 1200]
      }, photoKept: true);
      expect(a['image'], {'w': 600, 'h': 1200, 'present': true, 'orientation': 0});
      expect(a.containsKey('time'), isFalse);
      final art = answer((u['artifacts'] as List).single);
      expect([art['time'], art['orientation'], art['printed_total']], ['09:05', 0, 1100]);
      expect(plainFailure(en, recordedError(u['orientation_bad'])), isNot(contains('orientation')));
    });

    test('rows carry artifact_id; the Book row reads it', () {
      for (final r in u['rows'] as List) {
        expect(BookRow(answer(r)).artifactId, 'rcpt-20261210T100000000-1111aaaa');
      }
    });

    test('the unallocated adjustment: the drawn receipt builds from the artifact, marks the total line, adds no total of its own', () {
      final art = answer((u['artifacts'] as List).single);
      final adj = (art['adjustments'] as List).cast<Map>().single;
      expect([adj['kind'], adj['amount']], ['unallocated', 20]);
      final layout = ReceiptLayout.fromArtifact(art);
      expect(layout, isNotNull);
      expect(layout!.lines, hasLength((art['lines'] as List).length));
      final marks = ReceiptMarks.fromArtifact(art);
      expect(marks.items.keys, [0, 1, 2]);
      expect(marks.fields[ReceiptField.total], isNotEmpty);
      expect(u['artifact_check'], isEmpty, reason: 'recorded: items + adjustments + unallocated == printed total == rows');
    });
  });

  group('8. import leaves out what does not fit (pass15d not_imported {location, code, reason})', () {
    final imp = recorded('imports');
    final d15 = recorded('pass15d');
    List<(String?, int?, String?, int?, NotImportedCode)> shape(Object? v) =>
        [for (final n in NotImported.listOf(v)) (n.file, n.line, n.section, n.index, n.code)];

    test('recorded: the file is imported, the entries that do not fit are listed by location and code', () {
      final res = answer(imp['not_imported_import']);
      expect(res['outcome'], 'added');
      expect(shape(res['not_imported']), [
        ('csv', 4, null, null, NotImportedCode.badDate),
        ('rows_json', null, 'pending', 0, NotImportedCode.doesNotFit),
        ('rows_json', null, 'pending', 1, NotImportedCode.malformedEntry),
        ('rows_json', null, 'pending', 2, NotImportedCode.malformedEntry),
        ('rows_json', null, 'pending', 3, NotImportedCode.unknownCurrency),
        ('rows_json', null, 'held', 0, NotImportedCode.doesNotFit),
      ]);
      expect(res.containsKey('rejected'), isFalse, reason: 'pass15d: the apply result has no `rejected` list');
      // the good pending entry (index 4) came in; nothing refused the file
      expect([for (final r in imp['not_imported_rows_after'] as List) (r as Map)['row_id']], contains('import-ni-p5'));
      expect(answer(replay(imp['not_imported_default']))['not_imported'], hasLength(6), reason: 'our own export, no on_reject: same');
      // a plain CSV still refuses an unreadable line by default; the app always sends on_reject skip
      expect(() => replay(imp['plain_csv_refused']), throwsA(isA<ChoboError>()));
    });

    test('a plain CSV with one unreadable line: the dry run (same options as the import) lists it; the import leaves out exactly it', () {
      final dry = NotImported.listOf(answer(imp['plain_dry_run'])['not_imported']);
      expect([for (final n in dry) (n.file, n.line, n.code)], [('csv', 4, NotImportedCode.badDate)]);
      expect(leftOutCount(dry), 1);
      expect(en.exchangePreviewNotImported(leftOutCount(dry)), '1 entry will not be imported.');
      expect(answer(imp['plain_import'])['not_imported'], answer(imp['plain_dry_run'])['not_imported']);
      expect(imp['plain_rows_before'], 0);
      expect([for (final r in imp['plain_rows_after'] as List) (r as Map)['row_id']], ['import-plain-2', 'import-plain-3']);
      // pass15e (recorded): a dry run without on_reject previews the plain CSV's default refusal (the real import
      // with on_reject skip goes through): why the app sends the dry run and the import the same options
      final noOpt = answer(replay(imp['plain_dry_run_no_on_reject']));
      expect([noOpt['will_refuse'], noOpt['not_imported'] as List], [true, hasLength(1)]);
      expect(answer(imp['plain_dry_run']).containsKey('will_refuse'), isFalse);
    });

    test('the dry run gives exactly the list the import gives, and writes nothing', () {
      expect(answer(imp['not_imported_dry_run'])['not_imported'], answer(imp['not_imported_import'])['not_imported']);
      expect(imp['not_imported_rows_before'], 0);
      // pass15e: the dry run is the real result, whose not_imported is absent when nothing is left out
      expect(answer(imp['dry_run']).containsKey('not_imported'), isFalse);
      expect(NotImported.listOf(answer(imp['dry_run'])['not_imported']), isEmpty);
      expect(answer(d15['damaged_dry_run'])['not_imported'], answer(d15['damaged_import'])['not_imported']);
      expect([d15['dry_equals_real'], d15['damaged_rows_before']], [true, 0]);
    });

    test('a damaged export (round 5): eleven of the twelve codes, each at its place in the file', () {
      final ni = NotImported.listOf(answer(d15['damaged_import'])['not_imported']);
      expect([for (final n in ni) (n.file, n.line, n.section, n.index, n.code)], [
        ('rows_json', null, 'pending', 1, NotImportedCode.duplicateEntry),
        ('rows_json', null, 'lines', 1, NotImportedCode.missingCsvLine),
        ('csv', 5, null, null, NotImportedCode.badDate),
        ('csv', 6, null, null, NotImportedCode.badAmount),
        ('csv', 7, null, null, NotImportedCode.badClaim),
        ('csv', 8, null, null, NotImportedCode.badPayment),
        ('rows_json', null, 'pending', 2, NotImportedCode.unknownCurrency),
        ('rows_json', null, 'pending', 3, NotImportedCode.malformedEntry),
        ('rows_json', null, 'pending', 4, NotImportedCode.doesNotFit),
        ('rows_json', null, 'held', null, NotImportedCode.malformedSection),
        ('rows_json', null, 'artifacts', 0, NotImportedCode.artifactDetailsInvalid),
      ]);
      // every code the core documents is known to the app (not_placed cannot be made on invented data)
      expect({for (final c in NotImportedCode.values) c.code}..remove(''), {
        'bad_date', 'bad_amount', 'bad_claim', 'bad_payment', 'missing_csv_line', 'malformed_section', 'malformed_entry',
        'unknown_currency', 'does_not_fit', 'not_placed', 'duplicate_entry', 'artifact_details_invalid',
      });
      // the purchase whose details did not fit came in (without them): it is listed but not left out
      expect(leftOutCount(ni), 10);
      expect(answer(d15['damaged_import'])['details'], containsPair('restored_without_details', 1));
      expect((d15['damaged_rows_after'] as List).length, 4);
    });

    test('the plain words: where and why per code, en and ja, never the core text', () {
      final ni = [
        ...NotImported.listOf(answer(imp['not_imported_import'])['not_imported']),
        ...NotImported.listOf(answer(d15['damaged_import'])['not_imported']),
      ];
      final raw = [for (final e in [...answer(imp['not_imported_import'])['not_imported'] as List, ...answer(d15['damaged_import'])['not_imported'] as List]) (e as Map)['reason'] as String];
      for (final l in [en, ja]) {
        for (final n in ni) {
          final t = '${notImportedWhere(l, n)} ${notImportedWhy(l, n.code)}';
          for (final bad in ['rows_json', 'import-', 'nope', 'XXX', 'must be', "'", '2026-13-45', 'abc', 'maybe', 'pending', 'held', 'artifacts']) {
            expect(t, isNot(contains(bad)), reason: t);
          }
          for (final r in raw) {
            expect(t, isNot(contains(r)), reason: t);
          }
        }
      }
      String where(NotImportedCode c, AppLocalizations l) => notImportedWhere(l, ni.lastWhere((n) => n.code == c));
      expect(where(NotImportedCode.badClaim, en), 'Line 7 of the sheet');
      expect(where(NotImportedCode.badClaim, ja), '表の7行目');
      expect(where(NotImportedCode.duplicateEntry, en), 'Entry not counted yet (no. 2)');
      expect(where(NotImportedCode.missingCsvLine, en), 'Line details in the file (no. 2)');
      expect(where(NotImportedCode.artifactDetailsInvalid, en), 'Receipt details (no. 1)');
      expect(where(NotImportedCode.artifactDetailsInvalid, ja), 'レシートの明細（1件目）');
      expect(where(NotImportedCode.malformedSection, en), 'All possible duplicates');
      expect(where(NotImportedCode.malformedSection, ja), '重複の可能性がある項目すべて');
      expect(notImportedWhere(en, ni[5]), 'Possible duplicate (no. 1)');
      // one plain reason per code, all different; an unknown code gets the generic one
      for (final l in [en, ja]) {
        final whys = {for (final c in NotImportedCode.values) notImportedWhy(l, c)};
        expect(whys, hasLength(NotImportedCode.values.length));
      }
      expect(notImportedWhy(en, NotImportedCode.of('a_new_code')), en.exchangeWhyOther);
      expect(notImportedWhy(en, NotImportedCode.badClaim), 'The claim mark (請求) cannot be read.');
      expect(notImportedWhy(ja, NotImportedCode.missingCsvLine), contains('表にこの行がありません'));
      expect(en.exchangeNotImported(6), '6 entries were not imported.');
      expect(en.exchangeNotImported(1), '1 entry was not imported.');
      expect(ja.exchangeNotImported(6), '6件は読み込みませんでした。');
      expect(en.exchangePreviewNotImported(10), '10 entries will not be imported.');
      expect(en.exchangePreviewNotImported(1), '1 entry will not be imported.');
      expect(ja.exchangePreviewNotImported(10), '10件は読み込みません。');
    });

    test('a deferred (not updated) book refuses a file that needs a newer schema, before writing: plain words', () {
      final e = recordedError(d15['deferred_v6_import']);
      expect(isNotMigratedYet(e), isTrue);
      expect(replay(d15['deferred_v6_rows_after']), isEmpty, reason: 'nothing was written');
      for (final l in [en, ja]) {
        expect(plainReason(l, e), isNot(contains('schema')));
      }
    });
  });

  group('9. origins (pass15d): an answered "ask" and an item re-filed by hand are the user\'s', () {
    final d15 = recorded('pass15d');
    test('the core asked; the user filed it: origin user, a shop rule leaves it (would_skip.user)', () {
      expect(answer(d15['ask_classify'])['label'], 'ask');
      expect([for (final i in d15['ask_artifact_items'] as List) (i as Map)['origin']], ['user']);
      final p = answer(d15['ask_propose_shop_rule']);
      expect(p['would_change'], isEmpty);
      expect(wouldSkipOf(p), {'user': 1});
      expect(ruleStaysTexts(en, ruleStaysOf(p)), ['1 purchase you filed yourself stays as it is.']);
      expect(ruleStaysTexts(ja, ruleStaysOf(p)), ['ご自身で分類した1件の買い物はそのままです。']);
    });

    test('an item rule leaves the item the user re-filed by hand, counted in would_skip.user', () {
      final p = answer(d15['hand_propose_item_rule']);
      expect(p['would_change'], isEmpty);
      expect(p['would_skip'], {'user': 1, 'import': 0, 'migrated': 0, 'split_receipts': 0});
      expect(p['split_purchases'], 0);
      expect(ruleStaysTexts(en, ruleStaysOf(p)), ['1 purchase you filed yourself stays as it is.']);
    });
  });

  group('10. pass15e: the dry run is the import (rolled back), refusals, rule counts in rows', () {
    final imp = recorded('imports');
    final d15 = recorded('pass15d');
    final e15 = recorded('pass15e');
    final pkg = BookPackage(members: {'book.csv': ''}, settings: const {}, meta: const {});


    test('the dry run = the real result + dry_run + preview; pass15d keys gone', () {
      final dry = answer(imp['dry_run']);
      expect(dry['dry_run'], true);
      for (final gone in ['rows', 'same_file_as', 'summary', 'unmapped', 'ignored_columns', 'header_line', 'columns']) {
        expect(dry.containsKey(gone), isFalse, reason: gone);
      }
      final pv = answer(dry['preview']);
      expect(pv.keys.toSet(), containsAll(['same_file_as', 'header_line', 'columns', 'rows']));
      for (final r in pv['rows'] as List) {
        expect((r as Map).containsKey('details'), isFalse, reason: 'pass15e: no per-line details flag');
      }
      expect(dry['details'], {'restored': 2, 'restored_without_details': 0, 'pending': 0});
      // the whole result equals the real import's (event id aside) on a damaged own export
      final own = answer(e15['own_dry_run']);
      expect({...own}..remove('dry_run')..remove('preview'), answer(e15['own_import']));
      expect(e15['dry_equals_real'], true);
      expect(answer(d15['damaged_dry_run'])['details'], answer(d15['damaged_import'])['details'], reason: 'the pass15d mismatch is gone');
    });

    test('the preview reads its lines from preview.rows, details from details, the same file from preview.same_file_as', () async {
      final pv = await BookExchange(store: _Recorded(answer(imp['dry_run'])), appVersion: 't').preview(pkg);
      expect([pv.rows, pv.held, pv.rejected, pv.total, pv.firstDate, pv.lastDate], [2, 0, 0, 1020, '2026-12-06', '2026-12-07']);
      expect([pv.restored, pv.restoredWithoutDetails, pv.pending, pv.sameFile, pv.refusal], [2, 0, 0, false, null]);
      final again = await BookExchange(store: _Recorded(answer(replay(imp['again_dry_run']))), appVersion: 't').preview(pkg);
      expect([again.sameFile, again.rows, again.refusal], [true, 2, null]);
      final damaged = await BookExchange(store: _Recorded(answer(d15['damaged_dry_run'])), appVersion: 't').preview(pkg);
      expect([damaged.restored, damaged.restoredWithoutDetails, damaged.pending, leftOutCount(damaged.notImported)], [2, 1, 1, 10]);
      expect(damaged.rejected, 4, reason: 'the four unreadable lines, read as rejected in preview.rows');
    });

    test('a refusal is rc 0 with will_refuse and the real error; read as a plain reason, never the message', () async {
      final cases = {
        'plain_refuse': (e15['plain_refuse_dry_run'], e15['plain_refuse_import'], ImportRefusal.unreadableLines),
        'deferred_v6': (d15['deferred_v6_dry_run'], d15['deferred_v6_import'], ImportRefusal.notUpdated),
        'used_event_id': (imp['used_event_id_dry_run'], null, ImportRefusal.usedEventId),
      };
      for (final MapEntry(key: k, value: (dryCall, realCall, kind)) in cases.entries) {
        final dry = answer(replay(dryCall));
        expect([dry['dry_run'], dry['will_refuse']], [true, true], reason: k);
        final refusal = answer(dry['refusal']);
        if (realCall != null) expect(refusal, (realCall as Map)['error'], reason: '$k: exactly the real error, status = the real rc');
        final pv = await BookExchange(store: _Recorded(dry), appVersion: 't').preview(pkg);
        expect(pv.refusal, kind, reason: k);
        for (final l in [en, ja]) {
          final t = importRefusalText(l, kind);
          for (final bad in ['${refusal['message']}', 'schema', 'import-', 'on_reject', '2026-13-45', '"']) {
            expect(t, isNot(contains(bad)), reason: '$k: $t');
          }
        }
      }
      expect(importRefusalText(en, ImportRefusal.notUpdated), 'This file cannot be imported yet: your book has not finished updating. Nothing was saved.');
      expect(importRefusalText(ja, ImportRefusal.unreadableLines), '読み取れない行があるため、このファイルは読み込めません。何も保存していません。');
      // on_reject refusal: not_imported lists the line behind it; nothing was written by the dry run or the import
      expect(shapeOf(answer(replay(e15['plain_refuse_dry_run']))['not_imported']), [('csv', 4, NotImportedCode.badDate)]);
      expect(e15['plain_refuse_rows_after'], 0);
      // the deferred book: the dry run now says what the import does (pass15d previewed a success)
      expect(answer(replay(d15['deferred_v6_dry_run']))['not_imported'], isEmpty);
      expect(replay(d15['deferred_v6_rows_after']), isEmpty);
    });

    test('the app sends the dry run and the import the same options (only dry_run added)', () {
      expect({...importOptions(dryRun: true)}..remove('dry_run'), importOptions());
      expect(importOptions(dryRun: true)['dry_run'], true);
    });

    test('would_skip counts rows: matched rows == would_change + Σ would_skip; split_purchases words the receipts', () async {
      final p = answer(e15['split_propose']);
      expect(p['would_skip'], {'user': 1, 'import': 0, 'migrated': 0, 'split_receipts': 6});
      expect(p['split_purchases'], 2);
      final matched = (e15['split_rows'] as List).length; // every row of the shop: 2 receipts x 3 rows + 1 manual entry
      expect(matched, 7);
      expect((p['would_change'] as List).length + wouldSkipOf(p).values.fold(0, (a, n) => a + n), matched);
      expect(ruleStaysOf(p), {'user': 1, 'split_purchases': 2});
      expect(ruleStaysTexts(en, ruleStaysOf(p)),
          ['1 purchase you filed yourself stays as it is.', '2 receipts split across categories stay as they are.']);
      expect(ruleStaysTexts(ja, ruleStaysOf(p)), ['ご自身で分類した1件の買い物はそのままです。', '分類ごとに分けた2枚のレシートはそのままです。']);
      final past = answer(e15['split_apply_to_past']);
      expect([past['would_skip'], past['split_purchases']], [p['would_skip'], 2]);
      // the chat's apply-to-past result words the split purchases, not their rows
      final r = await applyRuleProposal(_RuleBook(past), {...p, 'would_change': [{'row_id': 'x'}]}, now, applyToPast: true);
      expect(r['past_purchases_left_by_origin'], {'user': 1, 'split_purchases': 2});
      expect(r['past_purchases_left_as_filed'], 1);
      expect(ruleLeftTexts(en, leftByOriginOf(r['past_purchases_left_by_origin'])),
          ['1 purchase you filed yourself was left as it is.', '2 receipts split across categories were left as they are.']);
    });
  });

  group('11. pass15f: build id, the import brings the file\'s settings, details per line, purchases, checked facts', () {
    final f15 = recorded('pass15f');
    final e15 = recorded('pass15e');

    test('every recording names the pass15g build (build_id: name and source hash, asserted before recording)', () {
      final meta = recorded('meta');
      final id = {'name': 'pass15g', 'source_hash': 'd41fa45e9b4a7af7'};
      expect(meta['snapshot'], 'pass15g');
      expect(meta['build_id'], id);
      expect(meta['source_hash'], id['source_hash']);
      for (final f in ['artifacts', 'count_everything', 'duplicates', 'export', 'imports', 'items', 'migration', 'pass15d', 'pass15e', 'pass15f',
        'pass15g', 'photos', 'query_entries', 'rows', 'unallocated', 'would_skip']) {
        expect(recorded(f)['_build_id'], id, reason: f);
      }
      expect((recorded('count_everything')['info'] as Map)['schema_version'], 10);
    });

    test('apply_settings: the dry run equals the import, one undo step, settings and lines together', () {
      final dry = answer(f15['dry_run']), real = answer(f15['import']);
      expect(f15['dry_equals_real'], true);
      expect({...dry}..remove('dry_run')..remove('preview'), real);
      // per-line details: the fixed cost's line keeps its link because the file's fixed item came first
      expect([for (final l in real['lines'] as List) (l as Map)['details']], [true, true, true]);
      expect(real['details'], {'restored': 3, 'restored_without_details': 0, 'pending': 0});
      expect(answer(f15['dry_run_without_settings'])['details'], {'restored': 2, 'restored_without_details': 1, 'pending': 0},
          reason: 'without the settings the fixed line had no fixed item to link to (what the Dart estimate guessed)');
      expect([for (final c in answer(f15['categories_after'])['categories'] as List) (c as Map)['id']], contains('pets'));
      expect(answer(f15['categories_after'])['deleted'], [
        {'id': 'treats', 'label': '嗜好品', 'reassigned_to': 'food'}
      ]);
      expect(answer(f15['budgets_after'])['budgets'], contains(equals({'category': 'food', 'monthly': null, 'from': '2026-12'})));
      expect(f15['rules_after'] as List, hasLength(1));
      final undo = f15['undo_list_after'] as List;
      expect((undo.first as Map)['label'], 'apply import f15-import');
      expect(undo, hasLength(2), reason: 'the book\'s setup + the import: no separate setup / category / rule steps');
      expect(f15['categories_after_undo'], f15['categories_before'], reason: 'one undo takes the settings back too');
      expect(f15['rows_after_undo'], 0);
    });

    test('a refused import leaves no settings; apply_settings without settings is refused', () {
      final dry = answer(replay(f15['refuse_dry_run']));
      expect([dry['will_refuse'], answer(dry['refusal'])['code']], [true, 'invalid_input']);
      expect(f15['refuse_categories_after'], ['food', 'treats', 'dining_out', 'daily_goods', 'other']);
      expect(answer(replay(f15['apply_settings_without_settings']))['will_refuse'], true);
    });

    test('the app\'s preview reads the recorded pass15f dry run: details from the lines, no estimate', () async {
      final pkg = BookPackage(members: {'book.csv': '', 'rows.json': '{"lines": []}'}, settings: answer(f15['settings']), meta: const {});
      final store = _Recorded(answer(f15['dry_run']));
      final pv = await BookExchange(store: store, appVersion: 't').preview(pkg);
      expect([pv.rows, pv.held, pv.restored, pv.restoredWithoutDetails, pv.pending, pv.refusal], [3, 0, 3, 0, 0, null]);
      // pass15g: the dry run reports what the settings do (a book that uses nothing: the delete applies)
      expect([pv.settings.categoriesAdded, pv.settings.categoriesDeleted, pv.settings.deletesSkipped, pv.settings.budgetsAdded,
        pv.settings.fixedItemsAdded, pv.settings.rulesAdded], [['pets'], [('treats', 'food')], isEmpty, 3, 1, 1]);
      // the event the app sends: the file's settings, apply_settings, the real run's on_reject, dry_run
      final sent = store.sent.single;
      expect(sent['options'], {'apply_settings': true, 'on_reject': 'skip', 'dry_run': true});
      expect((sent['file'] as Map)['settings'], f15['settings']);
      expect({...pv.event, 'options': {...pv.event['options'] as Map, 'dry_run': true}}, sent, reason: 'confirm sends the same event');
    });

    test('rule sentences count distinct purchases (would_skip_purchases); would_skip stays rows for the invariant', () {
      final p = answer(e15['split_propose']);
      expect(p['would_skip'], {'user': 1, 'import': 0, 'migrated': 0, 'split_receipts': 6});
      expect(p['would_skip_purchases'], {'user': 1, 'import': 0, 'migrated': 0, 'split_receipts': 2});
      expect((p['would_change'] as List).length + wouldSkipOf(p).values.fold(0, (a, n) => a + n), (e15['split_rows'] as List).length);
      expect(ruleStaysOf(p), {'user': 1, 'split_purchases': 2});
      expect(ruleStaysTexts(en, ruleStaysOf(p)),
          ['1 purchase you filed yourself stays as it is.', '2 receipts split across categories stay as they are.']);
      // a pass15e answer (no would_skip_purchases) is still read as before
      final old = {...p}..remove('would_skip_purchases');
      expect(ruleStaysOf(old), {'user': 1, 'split_purchases': 2});
    });

    test('item_suspects checked facts: reader per item and per value, confirmed, every printed date', () {
      final agree = ItemSuspects.fromJson(answer(f15['suspects_alt_agree']));
      final c = agree.checked!;
      expect([c.secondReader, c.dateCount, c.date.value, c.date.reader, c.total.value, c.total.reader, c.shop.value],
          [true, 2, '2026-12-05', ReaderCheck.agree, 1080, ReaderCheck.agree, 'テスト商店 本町店']);
      expect([c.itemsAgree, c.itemsDiffer, c.itemsNotChecked, c.confirmed, c.items], [3, 0, 0, 3, 3]);
      expect(c.dates.map((d) => d.$1), ['2026-12-05', '2027-01-31']);
      expect(agree.items.map((i) => (i.reader, i.confirmed)), List.filled(3, (ReaderCheck.agree, true)));
      final differ = ItemSuspects.fromJson(answer(f15['suspects_alt_differ']));
      expect(differ.items[1].reader, ReaderCheck.differ);
      expect([differ.items[1].confirmed, differ.items[1].suspect], [false, true], reason: 'confirmed implies not suspect');
      final none = ItemSuspects.fromJson(answer(f15['suspects_no_alt'])).checked!;
      expect([none.secondReader, none.itemsAgree, none.itemsNotChecked, none.date.reader], [false, 0, 3, ReaderCheck.notChecked],
          reason: 'never agree without a second reader');
      final q = ItemSuspects.fromJson(answer(f15['suspects_suspect']));
      expect(q.items.last.confirmed, isFalse);
      expect(q.checked!.confirmed, 3);
      expect(ItemSuspects.fromJson(const {'sum': 0, 'sum_holds': true}).checked, isNull, reason: 'an older core: no block');
    });
  });

  group('12. pass15g: what the file\'s settings do, as the core reports it (deletes skipped when in use)', () {
    final g15 = recorded('pass15g');
    final pkg = BookPackage(members: {'book.csv': ''}, settings: answer(g15['settings']), meta: const {});

    test('the recorded `settings`: the same in the dry run and the import; every part read', () {
      expect(g15['dry_equals_real'], true);
      final s = SettingsApplied.of(answer(g15['import'])['settings']);
      expect(s.categoriesAdded, ['pets']);
      expect(s.categoriesDeleted, [('daily_goods', 'other')], reason: 'unused here: applied');
      expect([for (final d in s.deletesSkipped) (d.id, d.reason, d.uses.join('+'))], [
        ('hobby', SkipReason.notInBook, ''),
        ('treats', SkipReason.inUse, 'budgets'),
        ('dining_out', SkipReason.inUse, 'rows+items'),
      ]);
      expect([s.rowsRefiled, s.budgetsAdded, s.budgetsReplaced, s.budgetsRemoved, s.paymentMethodsAdded, s.fixedItemsAdded, s.rulesAdded],
          [0, 1, 1, 0, 1, 1, 1]);
      // the book's own data stays: treats and dining_out kept, the treats budget and the dining_out row untouched
      final cats = [for (final c in answer(g15['categories_after'])['categories'] as List) (c as Map)['id']];
      expect(cats, containsAll(['treats', 'dining_out', 'pets']));
      expect(cats, isNot(contains('daily_goods')));
      expect(answer(g15['budgets_after'])['budgets'], contains(equals({'category': 'treats', 'monthly': 3000, 'from': '2026-11'})));
      // the file's own lines follow its deletes: 日用雑貨 (deleted) -> other; 外食費 (delete skipped) stays
      final rows = [for (final r in g15['rows_after'] as List) (r as Map)];
      expect(rows.firstWhere((r) => r['store'] == 'ドラッグストア')['category'], 'other');
      expect(rows.firstWhere((r) => r['store'] == '定食屋')['category'], 'dining_out');
      expect(rows.firstWhere((r) => r['store'] == '喫茶店')['category'], 'dining_out');
      // force (the app never sends it): budgets_removed and rows_refiled; a book only set up uses nothing
      final force = SettingsApplied.of(answer(g15['force_dry_run'])['settings']);
      expect([force.rowsRefiled, force.budgetsRemoved, force.deletesSkipped.map((d) => d.id)], [1, 1, ['hobby']]);
      final fresh = SettingsApplied.of(answer(g15['fresh_dry_run'])['settings']);
      expect(fresh.categoriesDeleted.map((d) => d.$1), ['treats', 'dining_out', 'daily_goods']);
    });

    for (final (lang, l, lines) in [
      ('en', en as AppLocalizations, [
        ('pv_set_categories_added', '1 category added: ペット'),
        ('pv_set_deleted_daily_goods',
            "Category Household goods is deleted (the file deletes it and this book does not use it). The file's entries in it go to Other."),
        ('pv_set_kept_hobby', 'Category 趣味 was deleted in the file; this book does not have it.'),
        ('pv_set_kept_treats', 'Category Treats & snacks was deleted in the file but is used in this book: kept.'),
        ('pv_set_kept_dining_out', 'Category Dining out was deleted in the file but is used in this book: kept.'),
        ('pv_set_budgets_added', '1 budget added'),
        ('pv_set_budgets_replaced', '1 budget replaced'),
        ('pv_set_payment_methods_added', '1 payment method added'),
        ('pv_set_fixed_items_added', '1 fixed cost added'),
        ('pv_set_rules_added', '1 rule added'),
      ]),
      ('ja', ja as AppLocalizations, [
        ('pv_set_categories_added', '分類を1件追加します：ペット'),
        ('pv_set_deleted_daily_goods', '分類「日用雑貨」を削除します（ファイルで削除されていて、この家計簿では使われていません）。ファイルのその分類の記録は「その他」に入ります。'),
        ('pv_set_kept_hobby', '分類「趣味」はファイルで削除されていますが、この家計簿にはありません。'),
        ('pv_set_kept_treats', '分類「嗜好品」はファイルでは削除されていますが、この家計簿で使われているため残します。'),
        ('pv_set_kept_dining_out', '分類「外食費」はファイルでは削除されていますが、この家計簿で使われているため残します。'),
        ('pv_set_budgets_added', '予算を1件追加します'),
        ('pv_set_budgets_replaced', '予算を1件置き換えます'),
        ('pv_set_payment_methods_added', '支払い方法を1件追加します'),
        ('pv_set_fixed_items_added', '固定費を1件追加します'),
        ('pv_set_rules_added', 'ルールを1件追加します'),
      ]),
    ]) {
      test('the preview lines from the recorded dry run ($lang): one plain sentence per part, display names, no ids', () async {
        final pv = await BookExchange(store: _Recorded(answer(g15['dry_run'])), appVersion: 't').preview(pkg);
        final shown = settingsAppliedLines(l, pv.settings, (id) => categoryName(l, id, pv.categoryLabels[id] ?? id));
        expect(shown, lines);
        for (final (_, text) in shown) {
          for (final id in ['daily_goods', 'dining_out', 'treats', 'hobby', 'pets']) {
            expect(text, isNot(contains(id)), reason: 'never an id');
          }
        }
      });
    }
  });

  test('plain reasons stay plain for every recorded refusal', () {
    for (final f in ['duplicates', 'items', 'photos', 'query_entries', 'migration', 'unallocated', 'export', 'imports', 'would_skip', 'pass15d', 'pass15e', 'pass15f', 'pass15g']) {
      void visit(Object? v) {
        if (v is Map && v.containsKey('error') && v.containsKey('rc')) {
          final e = recordedError(v);
          expect(e, isA<ChoboError>());
          for (final l in [en, ja]) {
            final s = plainReason(l, e);
            expect(s, isNot(contains('"')), reason: '$f $v');
          }
        } else if (v is Map) {
          v.values.forEach(visit);
        } else if (v is List) {
          v.forEach(visit);
        }
      }

      visit(recorded(f));
    }
  });

  test('query_entries pages with page.after = the previous next; totals read', () async {
    final q = recorded('query_entries');
    final b = BookStore.over(_Engine((o) => (o['page'] as Map)['after'] == null ? q['row_page1'] : q['row_page2']), 'x');
    final p1 = await b.queryEntries(filters: {'from': '2026-12-01', 'to': '2026-12-31'}, size: 3);
    expect(p1.entries, hasLength(3));
    expect(p1.next, isNotNull);
    final p2 = await b.queryEntries(filters: {'from': '2026-12-01', 'to': '2026-12-31'}, size: 3, after: p1.next);
    expect(p2.entries, isNotEmpty);
    expect(p2.entries.first['row_id'], isNot(p1.entries.last['row_id']));
    final items = EntriesPage.fromJson(answer(q['item_level']));
    expect(items.totals['count'], 3);
    expect(items.totals.containsKey('unallocated'), isTrue);
  });
}

class _NoLedger implements LedgerSource {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

List<(String?, int?, NotImportedCode)> shapeOf(Object? v) => [for (final n in NotImported.listOf(v)) (n.file, n.line, n.code)];

/// An ExchangeStore answering the import dry run with one recorded answer (and an empty book otherwise).
class _Recorded implements ExchangeStore {
  _Recorded(this.dry);
  final Map<String, Object?> dry;
  final sent = <Map<String, Object?>>[];
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    expect((e['options'] as Map)['dry_run'], true);
    sent.add(e);
    return dry;
  }

  @override
  Future<Object?> op(Map<String, Object?> o) async => <String, Object?>{};
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};
}
