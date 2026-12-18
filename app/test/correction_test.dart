import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/main.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/ime.dart';
import 'package:chobomaru/l10n/app_localizations_en.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/record_nav.dart';

Processed _item() => Processed('/nonexistent/r.jpg')
  ..ocr = {
    'lines': [
      {'text': 'テスト商店'},
      {'text': '合計 ¥1,280'},
    ]
  }
  ..result = {
    'decision': 'ask',
    'date_iso': '2026-05-11',
    'receipt': {
      'merchant': 'テスト商店',
      'total': 1280,
      'registration_number': 'T1234567890123',
      'items': [
        {'name': 'おにぎり', 'amount': 150, 'tax_rate': 8},
        {'name': '弁当', 'amount': 1130, 'tax_rate': 8},
      ],
    },
  };

class _FakeLedger implements LedgerApi {
  _FakeLedger(this.outcome);
  final String outcome;
  final applied = <Map<String, Object?>>[];
  final decided = <Map<String, Object?>>[];
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) async {
    applied.add(event);
    return {
      'event_id': event['event_id'],
      'outcome': outcome,
      'duplicate_of': outcome == 'added' ? null : 'rcpt-earlier',
      'decisions_needed': outcome == 'flagged_possible_duplicate'
          ? [
              {
                'key': event['event_id'],
                'outcome': outcome,
                'candidate': {'key': 'rcpt-earlier', 'date': '2026-05-10', 'total': 1280, 'store': 'テスト商店', 'source': 'receipt'},
                'choices': ['keep', 'delete', 'replace'],
              }
            ]
          : [],
    };
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async {
    decided.add(d);
    return {'key': d['key'], 'decision': d['decision']};
  }
}

TextEditingController _ctl(WidgetTester t, String key) => t.widget<TextField>(find.byKey(ValueKey(key))).controller!;

/// The form on a pushed route (Save/Discard pop it back to "host").
Future<void> _open(WidgetTester t, Widget page) async {
  await t.pumpWidget(const ChoboMaterialApp(locale: Locale('en'), home: Scaffold(body: Text('host'))));
  Navigator.of(t.element(find.text('host'))).push(MaterialPageRoute<Object?>(builder: (_) => page));
  await t.pumpAndSettle();
}

/// Frames without waiting to settle (the progress bar animates while a dialog is open).
Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('correction form is prefilled from the receipt', (t) async {
    t.view.physicalSize = const Size(1200, 4800); // the itemised list makes the screen long
    addTearDown(t.view.reset);
    await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: CorrectionPage(item: _item(), useBookStore: false, writeFinal: (_, _) async {})));
    await t.pumpAndSettle();
    // the record reads the receipt; each line's editor starts with its value
    expect(find.text('テスト商店'), findsOneWidget);
    expect(find.text('¥1,280'), findsWidgets);
    expect(await fieldText(t, 'merchant'), 'テスト商店');
    expect(await fieldText(t, 'date'), '2026-05-11');
    expect(await fieldText(t, 'total'), '1,280', reason: 'a stored amount opens grouped (AmountFit.group)');
    expect(await fieldText(t, 'item_name_0'), 'おにぎり');
    expect(await fieldText(t, 'item_amount_1'), '1,130');
    expect(t.widget<SegmentedButton<String>>(find.byKey(const ValueKey('item_tax_1'))).selected, {'8'});
    // the item's delete in its editor: back to the record, the next item moves up
    await closeEditor(t);
    await openFieldOf(t, 'item_delete_0');
    await t.tap(find.byKey(const ValueKey('item_delete_0')));
    await t.pumpAndSettle();
    await closeEditor(t);
    expect(await fieldText(t, 'item_name_0'), '弁当');
    await closeEditor(t);
    // Add item at the end of the list opens the new item's editor
    await revealOnRecord(t, 'item_add');
    await t.tap(find.byKey(const ValueKey('item_add')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('item_name_1')), findsOneWidget);
    await closeEditor(t);
    // the registration number under More
    expect(await fieldText(t, 'registration'), 'T1234567890123');
  });

  testWidgets('IME: nothing is reformatted or validated while composing', (t) async {
    await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: CorrectionPage(item: _item(), useBookStore: false, writeFinal: (_, _) async {})));
    await t.pumpAndSettle();
    await openFieldOf(t, 'total');
    final total = _ctl(t, 'total');
    await t.tap(find.byKey(const ValueKey('total')));
    await t.pump();
    // the IME is composing full-width digits: the text must stay exactly as typed, with no error
    const composing = TextEditingValue(
        text: '１，２８０', selection: TextSelection.collapsed(offset: 5), composing: TextRange(start: 0, end: 5));
    t.testTextInput.updateEditingValue(composing);
    await t.pump();
    expect(total.text, '１，２８０');
    expect(total.value.composing.isValid, isTrue);
    expect(find.text('whole yen amount'), findsNothing);
    // invalid while composing (kana before conversion): still untouched, no error
    t.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'せん', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 0, end: 2)));
    await t.pump();
    expect(total.text, 'せん');
    expect(find.text('whole yen amount'), findsNothing);
    // (Save is not reachable while composing: the line's editor covers the record until Done or back)
    // composition committed: now it is normalised
    t.testTextInput.updateEditingValue(const TextEditingValue(text: '１，２８０', selection: TextSelection.collapsed(offset: 5)));
    await t.pump();
    expect(total.text, '1280');
  });

  testWidgets('save writes final.json: the core adds the receipt at once (count everything, pass15); no question, no decide', (t) async {
    final ledger = _FakeLedger('added');
    Map<String, Object?>? written;
    await _open(t, CorrectionPage(item: _item(), ledger: ledger, writeFinal: (_, d) async => written = d));
    await enterField(t, 'merchant', 'テスト商店 本店');
    await closeEditor(t);
    await t.tap(find.byKey(const ValueKey('save')));
    await _frames(t);
    expect(find.byKey(const ValueKey('dup_dialog')), findsNothing);
    expect(find.text('Saved'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ok')));
    await _frames(t);
    expect(find.text('host'), findsOneWidget); // the form closed

    final ev = ledger.applied.single;
    expect(ev['source'], 'receipt');
    expect((ev['receipt'] as Map)['ocr_lines'], ['テスト商店', '合計 ¥1,280']);
    expect((ev['rows'] as List).single, containsPair('amount_jpy', 1280));
    expect(ev.containsKey('options'), isFalse, reason: 'the app passes nothing for count everything (core default)');
    expect(ledger.decided, isEmpty);
    expect(written!['discarded'], false);
    expect((written!['receipt'] as Map)['merchant'], 'テスト商店 本店');
    expect(written!['changed'], ['merchant']);
    expect((written!['store_result'] as Map)['outcome'], 'added');
  });

  // regression (class): an amount typed with separators ("1,130", the review editors' formatter groups as you type)
  // must save as a number: validate() used int.parse, which throws on a grouped value.
  testWidgets('grouped amounts in the review editors save as numbers', (t) async {
    final ledger = _FakeLedger('added');
    Map<String, Object?>? written;
    await _open(t, CorrectionPage(item: _item(), ledger: ledger, writeFinal: (_, d) async => written = d));
    await enterField(t, 'item_amount_1', '1,130');
    expect(await fieldText(t, 'item_amount_1'), '1,130');
    await closeEditor(t);
    await enterField(t, 'total', '1,280');
    expect(await fieldText(t, 'total'), '1,280');
    await closeEditor(t);
    await t.tap(find.byKey(const ValueKey('save')));
    await _frames(t);
    expect(t.takeException(), isNull);
    expect((written!['receipt'] as Map)['total'], 1280);
    expect(((written!['receipt'] as Map)['items'] as List)[1], containsPair('amount', 1130));
  });

  // regression (class): stored amounts open grouped (1,280; coordinator ruling 2026-12-13). final.json `changed`
  // compares the parsed values with the receipt as read, never the field text: opening and saving untouched
  // reports no change, and the amounts are saved as the same numbers.
  testWidgets('grouped on open, saved untouched: final.json reports no change', (t) async {
    final ledger = _FakeLedger('added');
    Map<String, Object?>? written;
    await _open(t, CorrectionPage(item: _item(), ledger: ledger, writeFinal: (_, d) async => written = d));
    expect(await fieldText(t, 'total'), '1,280');
    await closeEditor(t);
    expect(await fieldText(t, 'item_amount_1'), '1,130');
    await closeEditor(t);
    await t.tap(find.byKey(const ValueKey('save')));
    await _frames(t);
    expect(t.takeException(), isNull);
    expect(written!['changed'], isEmpty, reason: 'grouping is how the field shows the value, not an edit');
    expect((written!['receipt'] as Map)['total'], 1280);
    expect([for (final i in (written!['receipt'] as Map)['items'] as List) (i as Map)['amount']], [150, 1130]);
    expect((ledger.applied.single['rows'] as List).single, containsPair('amount_jpy', 1280));
  });

  // regression (class): the auto-keep workaround and the "Saved before" / held-at-save question are gone. Whatever
  // the core answers, a save never asks a duplicate question and never calls decide; an outcome other than added
  // is a plain "could not save", never "Saved", "Already in the book" or "Saved before".
  for (final outcome in ['flagged_possible_duplicate', 'rejected_same_receipt', 'something_new']) {
    testWidgets('a save never decides a duplicate: $outcome is a plain failure', (t) async {
      final ledger = _FakeLedger(outcome);
      Map<String, Object?>? written;
      await _open(t, CorrectionPage(item: _item(), ledger: ledger, writeFinal: (_, d) async => written = d));
      await t.tap(find.byKey(const ValueKey('save')));
      await _frames(t);
      expect(find.byKey(const ValueKey('dup_dialog')), findsNothing);
      for (final s in ['Saved', 'Already in the book', 'Saved before', 'This looks already saved']) {
        expect(find.text(s), findsNothing, reason: s);
      }
      expect(find.text(AppLocalizationsEn().correctionSaveFailedTitle), findsOneWidget);
      expect(ledger.decided, isEmpty);
      expect((written!['store_result'] as Map)['outcome'], outcome);
    });
  }

  testWidgets('never saved without a tap: opening the review screen applies nothing', (t) async {
    final ledger = _FakeLedger('added');
    await _open(t, CorrectionPage(item: _item(), ledger: ledger, writeFinal: (_, _) async {}));
    await _frames(t);
    expect(ledger.applied, isEmpty);
    await t.tap(find.byKey(const ValueKey('save')));
    await _frames(t);
    expect(ledger.applied, hasLength(1));
  });

  testWidgets('discard writes {"discarded": true}', (t) async {
    t.view.physicalSize = const Size(1200, 4800); // the itemised list makes the screen long
    addTearDown(t.view.reset);
    Map<String, Object?>? written;
    await _open(t, CorrectionPage(item: _item(), useBookStore: false, writeFinal: (_, d) async => written = d));
    // under More: one Discard row
    await t.tap(find.byKey(const ValueKey('more')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('discard')));
    await _frames(t);
    expect(written, {'discarded': true});
    expect(find.text('host'), findsOneWidget);
  });

  testWidgets('a save bumps bookRevision so the Book and Summary tabs reload', (t) async {
    final services = _Services();
    await t.pumpWidget(AppScope(services: services, child: const ChoboMaterialApp(locale: Locale('en'), home: Scaffold(body: Text('host')))));
    Navigator.of(t.element(find.text('host')))
        .push(MaterialPageRoute<Object?>(builder: (_) => CorrectionPage(item: _item(), ledger: _FakeLedger('added'), writeFinal: (_, _) async {})));
    await t.pumpAndSettle();
    expect(services.bookRevision.value, 0);
    await t.tap(find.byKey(const ValueKey('save')));
    await _frames(t);
    await t.tap(find.byKey(const ValueKey('ok')));
    await _frames(t);
    expect(services.bookRevision.value, 1);
  });

  test('final.json lands in the data-set folder, skipped without one or with the flag off', () async {
    final tmp = await Directory.systemTemp.createTemp('poc');
    final it = _item()..datasetDir = tmp.path;
    await writeFinalToDataset(it, {'discarded': true});
    expect(jsonDecode(File('${tmp.path}/final.json').readAsStringSync()), {'discarded': true});
    File('${tmp.path}/final.json').deleteSync();
    await writeFinalToDataset(it, {'discarded': true}, enabled: false);
    expect(File('${tmp.path}/final.json').existsSync(), isFalse);
    await writeFinalToDataset(_item(), {'discarded': true}); // no folder: nothing happens
    await tmp.delete(recursive: true);
  });

  test('a migrated pre-v4 book gets the default classifier, nothing else', () {
    final now = DateTime(2026, 12, 12, 10);
    const info = {'schema_version': 4, 'book_start': '2026-01-01', 'category_set': 'household-v1'};
    expect(classifierSetup(info, {'classifier': null}, now), {'op': 'setup', 'classifier': 'household', 'at': isoLocal(now)});
    expect(classifierSetup(info, {'classifier': 'household'}, now), isNull);
    expect(classifierSetup({...info, 'schema_version': 3}, {'classifier': null}, now), isNull);
    expect(classifierSetup({...info, 'book_start': null}, {'classifier': null}, now), isNull);
  });

  test('parsers and event builder', () {
    expect(parseYen('￥１，２８０円'), 1280);
    expect(parseYen('12a'), isNull);
    expect(parseIsoDate('2026/5/1'), '2026-05-01');
    expect(parseIsoDate('2026-02-30'), isNull);
    expect(parseTaxRate('８%'), 8);
    expect(isoLocal(DateTime(2026, 12, 11, 20, 5, 9)), startsWith('2026-12-11T20:05:09'));
    expect(monthSpec(DateTime(2026, 2)), {'kind': 'month', 'start': '2026-02-01', 'end': '2026-02-28'});
    final ev = buildReceiptEvent(
        r: ConfirmedReceipt(merchant: 'A', date: '2026-05-11', total: 100),
        ocrLines: const [],
        eventId: 'e1',
        received: DateTime(2026, 5, 11));
    expect(ev['source'], 'manual');
    expect(ev.containsKey('receipt'), isFalse);
  });
}

class _Services extends AppServices {
  @override
  Directory? get root => null;
  @override
  CoreEngine? get engine => null;
  @override
  BookStore? get book => null;
  @override
  String get bookStatus => '';
  @override
  bool get modelLoaded => false;
  @override
  bool get modelLoading => false;
  @override
  Future<void> ensureModelLoaded() async {}
  @override
  final developer = ValueNotifier<bool>(false);
  @override
  final bookRevision = ValueNotifier<int>(0);
}
