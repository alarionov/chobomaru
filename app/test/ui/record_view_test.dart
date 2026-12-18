// The review record of design A ("read first, tap to edit", design/review-redesign/A.html): the editor round
// trip per field type (amount, date, text, category), Previous / Next between flagged lines with the flag
// staying until a choice or an edit, a split with a remainder, the no-photo and no-AI states, the More sheet
// (Discard, no Delete, on an unsaved scan), and the "Checked" block built only from the core's facts.
// Invented receipts (test/support/record_fixtures.dart), a fake core; nothing is saved before Save.
import 'package:chobomaru/app/receipt_save.dart' show ItemSuspects;
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/record/record_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/record_fixtures.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

/// Brings [key] into the built part of the review list (it is lazy) when it is not built yet.
Future<void> _reveal(WidgetTester t, String key) async {
  if (_k(key).evaluate().isNotEmpty) return;
  final list = find.descendant(of: _k('review_form'), matching: find.byType(Scrollable)).first;
  // back to the top, then down until it is built
  await t.fling(list, const Offset(0, 4000), 4000);
  await t.pumpAndSettle();
  await t.scrollUntilVisible(_k(key), 200, scrollable: list);
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  if (_k('line_editor').evaluate().isEmpty && _k('review_form').evaluate().isNotEmpty) await _reveal(t, key);
  await t.ensureVisible(_k(key));
  await t.pumpAndSettle();
  await t.tap(_k(key));
  await t.pumpAndSettle();
}

Future<bool> _flagged(WidgetTester t, String rowKey) async {
  await _reveal(t, rowKey);
  return t.widget<RecordRow>(_k(rowKey)).flagged;
}

String _text(WidgetTester t, String key) => t.widget<TextField>(_k(key)).controller!.text;

void main() {
  late RecordCore core;
  late List<Map<String, Object?>> written;

  Future<void> open(WidgetTester t, RecordReceipt r,
      {List<String> reasons = const [],
      Map<String, Object?> extra = const {},
      Set<String> marked = const {},
      bool noAi = false,
      String category = 'food',
      Map<String, Object?>? checked,
      Set<String> differ = const {}}) async {
    t.view.physicalSize = const Size(402, 874) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    core = RecordCore(marked: marked, checked: checked, differ: differ);
    written = [];
    await t.pumpWidget(ChoboMaterialApp(
      locale: const Locale('en'),
      home: CorrectionPage(
        item: recordScan(r, reasons: reasons, extra: extra, noAi: noAi, category: category),
        ledger: core,
        storeOp: core.op,
        writeFinal: (_, f) async => written.add(f),
        onRetake: () {},
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('amount: the choice card sets the price, the flag goes, nothing is saved before Save', (t) async {
    await open(t, recordC, reasons: const ['check:items_sum_to_subtotals'], marked: const {'ヨーグルト 4P'});
    expect(await _flagged(t, 'item_row_6'), isTrue);
    await _tap(t, 'banner_action');
    expect(_k('line_editor'), findsOneWidget);
    expect(_text(t, 'item_amount_6'), '1,280'); // the field starts with the current value, grouped
    // the reason in plain words, and the cards that say what they mean
    expect(find.textContaining('text reader'), findsNothing);
    expect(find.text('¥128: then the 8 items add up to ¥10,668'), findsOneWidget);
    await _tap(t, 'item_choice_fix_6');
    expect(_text(t, 'item_amount_6'), '128');
    await _tap(t, 'editor_done');
    expect(_k('line_editor'), findsNothing);
    expect(await _flagged(t, 'item_row_6'), isFalse);
    expect(find.text('¥128'), findsWidgets);
    expect(core.applied, isEmpty);
    expect(written, isEmpty);
  });

  testWidgets('amount typed by hand: the field edits the record', (t) async {
    await open(t, recordA);
    await _tap(t, 'item_row_1');
    await t.enterText(_k('item_amount_1'), '200');
    await t.pumpAndSettle();
    await _tap(t, 'editor_done');
    expect(t.widget<RecordRow>(_k('item_row_1')).amount, '¥200');
  });

  testWidgets('date: a printed date is a choice card; the calendar field starts with the current date', (t) async {
    await open(t, recordB, reasons: const ['date_flagged'], extra: recordBDate());
    expect(await _flagged(t, 'line_date'), isTrue);
    await _tap(t, 'banner_action');
    expect(_text(t, 'date'), '2026-05-28');
    expect(find.textContaining('2026/05/29 09:02 発行'), findsWidgets); // the candidate's printed line, its role
    await _tap(t, 'date_choice_2026-05-29');
    expect(_text(t, 'date'), '2026-05-29');
    await _tap(t, 'editor_done');
    expect(await _flagged(t, 'line_date'), isFalse);
    expect(find.text('May 29, 2026'), findsOneWidget);
  });

  testWidgets('text: the shop name typed in its editor', (t) async {
    await open(t, recordA);
    await _tap(t, 'line_shop');
    expect(_text(t, 'merchant'), recordA.shop);
    await t.enterText(_k('merchant'), 'さくら商店');
    await t.pumpAndSettle();
    await _tap(t, 'editor_done');
    expect(find.text('さくら商店'), findsOneWidget);
  });

  testWidgets('category: the item category from its editor, the receipt category from the chip', (t) async {
    await open(t, recordA, category: 'daily_goods');
    await _tap(t, 'item_row_0');
    await _tap(t, 'item_cat_0');
    await _tap(t, 'pick_cat_food');
    await _tap(t, 'editor_done');
    // the item moved away from the receipt's category: the record groups it under its own category
    await _reveal(t, 'split_group_food');
    expect(find.descendant(of: _k('split_group_food'), matching: find.textContaining('Groceries')), findsOneWidget);
    await _tap(t, 'category');
    await _tap(t, 'cat_choice_food');
    if (_k('line_editor').evaluate().isNotEmpty) await _tap(t, 'editor_done');
    expect(find.descendant(of: _k('category'), matching: find.textContaining('Groceries')), findsOneWidget);
  });

  testWidgets('tax rate: a choice of 8% / 10% / none, not a free number', (t) async {
    await open(t, recordA);
    await _tap(t, 'item_row_2');
    expect(find.descendant(of: _k('item_tax_2'), matching: find.byType(EditableText)), findsNothing);
    await _tap(t, 'item_tax_2_8');
    final s = t.widget<SegmentedButton<String>>(_k('item_tax_2'));
    expect(s.selected, {'8'});
  });

  testWidgets('Previous / Next walk the flagged lines; a flag stays until a choice or an edit', (t) async {
    await open(t, recordC, reasons: const ['check:items_sum_to_subtotals'], marked: const {'食パン 6枚', 'ヨーグルト 4P'});
    expect(await _flagged(t, 'item_row_1'), isTrue);
    expect(await _flagged(t, 'item_row_6'), isTrue);
    await _tap(t, 'banner_action');
    expect(find.text('Item 2 of 8'), findsOneWidget);
    expect(t.widget<OutlinedButton>(_k('editor_previous')).onPressed, isNull);
    // Next without a change: the first keeps its flag
    await _tap(t, 'editor_next');
    expect(find.text('Item 7 of 8'), findsOneWidget);
    await _tap(t, 'editor_previous');
    expect(find.text('Item 2 of 8'), findsOneWidget);
    await _tap(t, 'editor_done');
    expect(await _flagged(t, 'item_row_1'), isTrue);
    expect(await _flagged(t, 'item_row_6'), isTrue);
    // an edit on the second clears its flag only; the walk keeps its place after the flag goes
    await _tap(t, 'banner_action');
    await _tap(t, 'editor_next');
    await t.enterText(_k('item_amount_6'), '128');
    await t.pumpAndSettle();
    expect(t.widget<OutlinedButton>(_k('editor_previous')).onPressed, isNotNull);
    await _tap(t, 'editor_done');
    expect(await _flagged(t, 'item_row_1'), isTrue);
    expect(await _flagged(t, 'item_row_6'), isFalse);
  });

  testWidgets('a split shows its groups and the unmatched remainder as its own row', (t) async {
    await open(t, recordD, category: 'daily_goods');
    for (var n = 0; n < 4; n++) {
      await _tap(t, 'item_row_$n');
      await _tap(t, 'item_cat_$n');
      await _tap(t, 'pick_cat_food');
      await _tap(t, 'editor_done');
    }
    await t.pumpAndSettle();
    await _reveal(t, 'split_group_food');
    expect(_k('split_group_food'), findsOneWidget);
    expect(t.widget<Text>(_k('split_food')).data, '¥1,250');
    await _reveal(t, 'split_group_daily_goods');
    expect(_k('split_group_daily_goods'), findsOneWidget);
    await _reveal(t, 'split_unallocated');
    expect(_k('split_unallocated'), findsOneWidget);
    expect(find.descendant(of: _k('split_unallocated'), matching: find.text('¥30')), findsOneWidget);
    await t.scrollUntilVisible(find.text('Saved as 2 entries, one per category'), -200,
        scrollable: find.descendant(of: _k('review_form'), matching: find.byType(Scrollable)).first);
    expect(find.text('Saved as 2 entries, one per category'), findsOneWidget);
    expect(core.applied, isEmpty); // the dry run only
  });

  testWidgets('no photo kept: the strip draws the read text, without a Photo control', (t) async {
    await open(t, recordA);
    expect(_k('photo_strip'), findsOneWidget);
    expect(_k('receipt_mode'), findsNothing);
    expect(_k('strip_whole'), findsOneWidget);
  });

  testWidgets('too long to read fully: the plain note, the code fill to complete', (t) async {
    await open(t, recordE, noAi: true, extra: {'too_long': true, 'reasons': ['too_long']}, category: 'daily_goods');
    expect(_k('decision_too_long'), findsOneWidget);
    expect(_k('decision_no_ai'), findsNothing);
    expect(find.text('This receipt is too long to read fully. Please check and complete it.'), findsOneWidget);
    await _tap(t, 'line_total');
    expect(_text(t, 'total'), isEmpty);
  });

  testWidgets('no AI: the fill-in note, the shop and total to type', (t) async {
    await open(t, recordE, noAi: true, category: 'daily_goods');
    expect(_k('decision_no_ai'), findsOneWidget);
    expect(find.textContaining('Read without AI'), findsNothing);
    expect(_k('checked'), findsNothing); // no core checks, nothing invented
    await _tap(t, 'line_total');
    expect(_text(t, 'total'), isEmpty);
    await t.enterText(_k('total'), '1234567');
    await t.pumpAndSettle();
    await _tap(t, 'editor_done');
    expect(find.text('¥1,234,567'), findsWidgets);
  });

  testWidgets('More on an unsaved scan: one Discard, no Delete; every sheet has Close', (t) async {
    await open(t, recordA);
    await _tap(t, 'more');
    expect(_k('discard'), findsOneWidget);
    expect(_k('detail-delete'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(_k('retake'), findsOneWidget);
    await _tap(t, 'sheet_close');
    expect(_k('more_sheet'), findsNothing);
  });

  testWidgets('the Checked block: one collapsed line with the real count, then only the core facts a person checks', (t) async {
    await open(t, recordC, reasons: const ['check:items_sum_to_subtotals'], marked: const {'ヨーグルト 4P'});
    final l = lookupAppLocalizations(const Locale('en'));
    // collapsed by default even when something is flagged: the chips and items stay on the first screen
    expect(find.byKey(const ValueKey('checked_fact_0')), findsNothing);
    expect(t.widget<Text>(_k('checked_text')).data, l.recordCheckedOthers(4)); // tax, total, date, registration
    expect(t.widget<Text>(_k('checked_text')).data, '4 other checks passed ✓');
    await _tap(t, 'checked_toggle');
    final shown = [
      for (final e in find.descendant(of: _k('checked'), matching: find.byType(Text)).evaluate()) (e.widget as Text).data ?? '',
    ];
    expect(shown, [
      l.recordCheckedOthers(4),
      l.checkLineItemsNo,
      l.checkLineTax,
      l.checkLineTotal,
      l.checkLineDate,
      l.checkLineRegistration,
    ]);
    for (final n in kInternalChecks) {
      expect(shown, isNot(contains(checkOkSentence(l, n))));
    }
    expect(kPersonChecks.toSet().intersection(kInternalChecks), isEmpty);
  });

  // core pass15f: the item_suspects `checked` block and per-item reader / confirmed add their lines after the fixed
  // ones; nothing is derived in Dart (kInternalChecks stay out)
  Map<String, Object?> checkedBlock({bool secondReader = true, int dateCount = 2, String dateReader = 'agree'}) => {
        'second_reader': secondReader,
        'dates': [
          {'date': '2026-05-28', 'lines': [1]},
          if (dateCount > 1) {'date': '2026-06-30', 'lines': [12]},
        ],
        'date_count': dateCount,
        'date': {'value': '2026-05-28', 'lines': [1], 'reader': dateReader},
        'total': {'value': 10668, 'lines': [10], 'reader': secondReader ? 'agree' : 'not_checked'},
        'shop': {'value': 'スーパーみどり', 'lines': [0]},
        'items': {'agree': 7, 'differ': 1, 'not_checked': 0},
        'confirmed': 6,
      };

  testWidgets('the Checked block from the core\'s checked facts: prices on their lines, the second reading, several dates', (t) async {
    await open(t, recordC,
        reasons: const ['check:items_sum_to_subtotals'], marked: const {'ヨーグルト 4P'}, checked: checkedBlock(), differ: const {'鶏もも肉'});
    final l = lookupAppLocalizations(const Locale('en'));
    await _tap(t, 'checked_toggle');
    final shown = [
      for (final e in find.descendant(of: _k('checked'), matching: find.byType(Text)).evaluate()) (e.widget as Text).data ?? '',
    ];
    expect(shown.skip(1), [
      l.checkLineItemsNo,
      l.checkLineTax,
      l.checkLineTotal,
      l.checkLineDate,
      l.checkLineRegistration,
      '6 of 8 prices are on their item\'s line', // per-item confirmed: not the suspect one, not the one read differently
      'A second reading differs on 1 value',
      '2 dates are printed; the purchase date was taken',
    ]);
    expect(t.widget<Text>(_k('checked_text')).data, l.recordCheckedOthers(5), reason: 'the passed lines, core facts included');
    // the alt_ocr item_suspects got is the one the extract was given (none here: no second reader on this scan)
    expect(core.suspectCalls.every((c) => !c.containsKey('alt_ocr')), isTrue);
  });

  testWidgets('Checked from the core, ja; all agree; no second reader = no reader line (never "agrees" without one)', (t) async {
    await open(t, recordA, checked: checkedBlock(dateCount: 1));
    final ja = lookupAppLocalizations(const Locale('ja'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(coreCheckedFacts(ja, ItemSuspects.fromJson(await core.op({'op': 'item_suspects', 'receipt': {'items': [{'name': 'a', 'amount': 1}], 'total': 1}, 'lines': []}) as Map<String, Object?>)).map((f) => f.sentence),
        ['すべての価格が品名と同じ行にあります', '2回目の読み取りと一致しました']);
    final none = RecordCore(checked: checkedBlock(secondReader: false, dateCount: 3, dateReader: 'not_checked'));
    final s = ItemSuspects.fromJson(await none.op({'op': 'item_suspects', 'receipt': {'items': [{'name': 'a', 'amount': 1}], 'total': 1}, 'lines': []}) as Map<String, Object?>);
    expect(coreCheckedFacts(en, s).map((f) => (f.sentence, f.ok)), [
      ('Every price is on its item\'s line', true),
      ('3 dates are printed; the purchase date was taken', true),
    ]);
    expect(coreCheckedFacts(en, ItemSuspects.fromJson(const {'sum': 0, 'sum_holds': true})), isEmpty, reason: 'an older core: no lines');
  });

  testWidgets('a flagged line keeps its "?" but not the reason sentence (the banner says it once)', (t) async {
    await open(t, recordB, reasons: const ['date_flagged'], extra: recordBDate());
    final row = t.widget<RecordRow>(_k('line_date'));
    expect(row.flagged, isTrue);
    expect(row.note, isNull);
  });

  testWidgets('date editor: each printed date\'s crop sits inside its own card; "Another date" with the calendar', (t) async {
    await open(t, recordB, reasons: const ['date_flagged'], extra: recordBDate());
    await _tap(t, 'banner_action');
    for (final k in const ['date_choice_2026-05-28', 'date_choice_2026-05-29']) {
      expect(find.descendant(of: _k(k), matching: find.byKey(const ValueKey('receipt_crop'))), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('receipt_crop')), findsNWidgets(2)); // no crop outside the cards
    expect(find.text('Another date'), findsOneWidget);
    expect(_k('date_calendar'), findsOneWidget);
  });

  // every choice-card editor: nothing chosen until a tap; Done without a choice keeps the flag; a tap chooses and
  // clears it
  bool selected(WidgetTester t, String key) => t.widget<ChoiceCard>(_k(key)).selected;
  List<bool> allSelected(WidgetTester t) => [for (final e in find.byType(ChoiceCard).evaluate()) (e.widget as ChoiceCard).selected];

  testWidgets('choice cards, date: none selected; Done keeps the flag; a tap selects and clears it', (t) async {
    await open(t, recordB, reasons: const ['date_flagged'], extra: recordBDate());
    await _tap(t, 'banner_action');
    expect(allSelected(t), [false, false]);
    await _tap(t, 'editor_done');
    expect(await _flagged(t, 'line_date'), isTrue);
    await _tap(t, 'banner_action');
    await _tap(t, 'date_choice_2026-05-28'); // the date as read is still a choice to make
    expect(selected(t, 'date_choice_2026-05-28'), isTrue);
    expect(selected(t, 'date_choice_2026-05-29'), isFalse);
    await _tap(t, 'editor_done');
    expect(await _flagged(t, 'line_date'), isFalse);
  });

  testWidgets('choice cards, item price: none selected; Done keeps the flag; a tap selects and clears it', (t) async {
    await open(t, recordC, reasons: const ['check:items_sum_to_subtotals'], marked: const {'ヨーグルト 4P'});
    await _tap(t, 'banner_action');
    expect(allSelected(t), [false, false]);
    await _tap(t, 'editor_done');
    expect(await _flagged(t, 'item_row_6'), isTrue);
    await _tap(t, 'banner_action');
    await _tap(t, 'item_choice_read_6'); // keeping the price as read is a choice too
    expect(selected(t, 'item_choice_read_6'), isTrue);
    expect(selected(t, 'item_choice_fix_6'), isFalse);
    await _tap(t, 'editor_done');
    expect(await _flagged(t, 'item_row_6'), isFalse);
  });

  testWidgets('choice cards, category: none selected on opening; a tap chooses', (t) async {
    await open(t, recordA);
    await _tap(t, 'category');
    expect(allSelected(t).every((s) => !s), isTrue);
    await _tap(t, 'cat_choice_daily_goods');
    expect(_k('line_editor'), findsNothing); // a category card chooses and goes back
    await _tap(t, 'category');
    expect(selected(t, 'cat_choice_daily_goods'), isTrue);
  });

  testWidgets('date editor: "Another date" once (the heading), the field keeps only its hint', (t) async {
    await open(t, recordB, reasons: const ['date_flagged'], extra: recordBDate());
    await _tap(t, 'banner_action');
    expect(find.text('Another date'), findsOneWidget);
    final d = t.widget<InputDecorator>(find.descendant(of: _k('date'), matching: find.byType(InputDecorator))).decoration;
    expect(d.labelText, isNull);
    expect(d.hintText, 'YYYY-MM-DD');
  });
}
