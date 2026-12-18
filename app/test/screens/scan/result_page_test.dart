// Review screen (CorrectionPage, step 2) and the shared check -> sentence / field mapping.
import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/l10n/app_localizations_en.dart';
import 'package:chobomaru/screens/scan/not_receipt_page.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/result_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:chobomaru/ui/record/record_view.dart';

import '../../support/golden.dart';
import '../../support/record_nav.dart' show fieldText, closeEditor;
import '../../support/shell_fakes.dart';

Widget review(FakeApp f, Processed item, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) => AppScope(
    services: f,
    child: ChoboMaterialApp(
        locale: locale, themeMode: mode, home: CorrectionPage(item: item, useBookStore: false, writeFinal: (_, _) async {}, onRetake: () {})));

/// synth3-like: the taxi slip whose date the reader could not read (decision ask, date_flagged).
Processed dateItem() => fixtureItem('result_ask')
  ..result = {
    ...fixture('result_ask'),
    'reasons': ['date_flagged'],
    'date_flagged': true,
    'date_iso': null,
    'receipt': {'merchant': 'ひばりタクシー', 'date': null, 'total': 730, 'items': [{'name': '運賃', 'amount': 730, 'tax_rate': 10}]},
    'check': {'checks': {'date_plausible': true}},
  };

TextField field(WidgetTester t, String key) => t.widget<TextField>(find.byKey(ValueKey(key)));

/// The TextField that has the keyboard focus is the one under [key].
bool focused(WidgetTester t, String key) {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  var hit = false;
  ctx.visitAncestorElements((e) {
    if (e.widget.key == ValueKey(key)) hit = true;
    return !hit;
  });
  return hit;
}

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('accept: "Looks right", the record read-only, each line opens its editor, Save in one tap; no debug info', (t) async {
    tall(t);
    final f = FakeApp();
    await t.pumpWidget(review(f, fixtureItem('result_accept')));
    await t.pumpAndSettle();
    expect(find.text('Looks right'), findsOneWidget);
    expect(find.byType(TextField), findsNothing); // read first: no field on the record
    expect(find.text('¥1,569'), findsWidgets);
    expect(find.text('フレッシュマートさくら'), findsOneWidget);
    expect(find.byKey(const ValueKey('category')), findsOneWidget);
    expect(find.byKey(const ValueKey('payment')), findsOneWidget);
    expect(t.widget<RecordRow>(find.byKey(const ValueKey('line_total'))).flagged, isFalse); // nothing flagged
    expect(find.byKey(const ValueKey('item_row_0')), findsOneWidget); // the itemised list
    expect(find.text('Split by category'), findsNothing);
    expect(find.byKey(const ValueKey('save')), findsOneWidget);
    expect(find.byKey(const ValueKey('debug_strip')), findsNothing);
    // the editors start with the current values; the registration number and Retake under More
    expect(await fieldText(t, 'total'), '1,569');
    expect(await fieldText(t, 'date'), '2026-05-28');
    expect(await fieldText(t, 'merchant'), 'フレッシュマートさくら');
    await closeEditor(t);
    await t.tap(find.byKey(const ValueKey('more')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('retake')), findsOneWidget);
    expect(find.byKey(const ValueKey('more_registration')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('sheet_close')));
    await t.pumpAndSettle();
    f.developer.value = true;
    await t.pump();
    await t.scrollUntilVisible(find.byKey(const ValueKey('debug_strip')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('tokens prompt 674 · gen 381 · cached 0 · 3.8 tok/s'), findsOneWidget);
  });

  testWidgets('ask (date unreadable): the banner names the date and opens it; the date line flagged', (t) async {
    tall(t);
    await t.pumpWidget(review(FakeApp(), dateItem()));
    await t.pumpAndSettle();
    expect(find.text('Please check the date'), findsOneWidget);
    expect(find.text('The date could not be read.'), findsWidgets);
    expect(find.textContaining('with certainty'), findsNothing); // said once
    expect(t.widget<RecordRow>(find.byKey(const ValueKey('line_date'))).flagged, isTrue);
    expect(t.widget<RecordRow>(find.byKey(const ValueKey('line_total'))).flagged, isFalse);
    await t.tap(find.byKey(const ValueKey('banner_action')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('date')), findsOneWidget);
  });

  testWidgets('ask (items do not add up): the sentence, the items flagged, the banner opens the first item; tax under More', (t) async {
    tall(t);
    await t.pumpWidget(review(FakeApp(), fixtureItem('result_ask')));
    await t.pumpAndSettle();
    expect(find.textContaining('The items do not add up to the subtotal/total.'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('banner_action')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('item_amount_0')), findsOneWidget);
    await closeEditor(t);
    await t.tap(find.byKey(const ValueKey('more')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('more_tax')));
    await t.pumpAndSettle();
    expect(find.text('8%: ¥680 (tax ¥50)'), findsOneWidget);
  });

  testWidgets('registration number source: Developer strip only', (t) async {
    tall(t);
    final f = FakeApp();
    final it = fixtureItem('result_accept')
      ..result = {
        ...fixture('result_accept'),
        'registration_number_source': 'code',
        'registration_line': 3,
        'registration_candidates': [{'number': 'T1234567890123', 'line': 3, 'anchor': 'T', 'check_digit': true}],
      };
    await t.pumpWidget(review(f, it));
    await t.pumpAndSettle();
    expect(find.textContaining('registration code'), findsNothing);
    f.developer.value = true;
    await t.pump();
    await t.scrollUntilVisible(find.byKey(const ValueKey('debug_strip')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('registration code · line 3 · candidates 1'), findsOneWidget);
    expect(registrationLine(fixture('result_accept')), isNull); // older cores: no line
  });

  testWidgets('a date before the book start gets a plain note (save not blocked)', (t) async {
    await t.pumpWidget(review(FakeApp()..bookStart = '2026-06-01', fixtureItem('result_accept')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('before_book_start')), findsOneWidget);
    await t.pumpWidget(review(FakeApp()..bookStart = '2026-01-01', fixtureItem('result_accept')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('before_book_start')), findsNothing);
  });

  test('every core check name and reason code has its own sentence and a field', () {
    final l = AppLocalizationsEn();
    const names = [
      'schema_valid', 'items_sum_to_subtotals', 'tax_consistent', 'parts_sum_to_total', 'date_plausible', 'registration_format',
      'items_plausible', 'values_printed', 'adjustments_valid', 'tax_null_allowed', 'no_review_reason', 'values_on_lines',
    ];
    final s = {for (final n in names) checkSentence(l, n)};
    expect(s.length, names.length);
    for (final n in names) {
      expect(checkSentence(l, n), isNot(l.resultCheckOther(n)), reason: n);
      expect(reasonField('check:$n'), isNotNull, reason: n);
    }
    expect(reasonField('date_flagged'), ReviewField.date);
    expect(reasonField('check:parts_sum_to_total'), ReviewField.total);
    expect(reasonField('check:registration_format'), ReviewField.registration);
    final r = reasonSentences(l, {
      'reasons': ['check:no_review_reason', 'invalid_json', 'date_flagged'],
      'check': {
        'checks': {'tax_consistent': false},
        'review_reason': ['non_taxable', 'mixed_inclusive_exclusive']
      },
    });
    expect(r, [
      l.resultCheckNoReviewReason, l.resultReviewNonTaxable, l.resultReviewMixed, l.resultReasonInvalidJson,
      l.resultReasonDateFlagged, l.resultCheckTaxConsistent,
    ]);
    // missing values come first, in user words, with their field
    final p = reviewProblems(l, {
      'decision': 'ask',
      'reasons': ['check:parts_sum_to_total'],
      'receipt': {'merchant': '', 'total': null},
      'date_iso': '2026-05-01',
    });
    expect([for (final x in p) x.sentence], [l.reviewTotalMissing, l.reviewShopMissing, l.resultCheckPartsSumToTotal]);
    expect([for (final x in p) x.field], [ReviewField.total, ReviewField.shop, ReviewField.total]);
    expect(reviewProblems(l, fixture('result_accept')), isEmpty);
  });

  testWidgets('golden: review accept / ask (date) / ask (items) and not a receipt', (t) async {
    await shootGoldens(t, 'shell-review-accept', (locale, mode) => review(FakeApp(), fixtureItem('result_accept'), locale: locale, mode: mode));
    await shootGoldens(t, 'shell-review-ask-date', (locale, mode) => review(FakeApp(), dateItem(), locale: locale, mode: mode));
    await shootGoldens(t, 'shell-review-ask-items', (locale, mode) => review(FakeApp(), fixtureItem('result_ask'), locale: locale, mode: mode));
    final n = Processed('/c/page.jpg')
      ..stage = ProcessStage.done
      ..status = 'not_receipt'
      ..result = {'decision': 'not_receipt', 'not_receipt': {'reason': 'no_amount'}};
    await shootGoldens(
        t,
        'shell-not-receipt',
        (locale, mode) => AppScope(
            services: FakeApp(),
            child: ChoboMaterialApp(locale: locale, themeMode: mode, home: NotReceiptPage(item: n, onRetake: () {}))));
  });
}
