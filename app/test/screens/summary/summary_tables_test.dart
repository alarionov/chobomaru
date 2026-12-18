// The Summary as the owner's 家計簿 tables (STEP 4): Budget | Fixed | Payment | Charts pages from one
// synthetic period document, the page segments and their pref, the fixed-cost editor, phone width.
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_store.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/golden.dart';
import 'fakes.dart';

final _clock = DateTime(2027, 3, 20);

Widget _app(Widget home, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light, FakeServices? services}) =>
    AppScope(
      services: services ?? FakeServices(),
      child: MaterialApp(
        locale: locale,
        themeMode: mode,
        theme: lightTheme,
        darkTheme: darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

FixedItem _item(String id, String label, String currency, num amount, {String category = 'utilities'}) => FixedItem(
    id: id, label: label, category: category, paymentMethod: 'card', day: 27, currency: currency, amount: amount, from: '2027-01');

Future<void> _pump(WidgetTester t,
    {Map<String, Object?>? doc,
    Map<String, Object?>? info,
    FakeServices? services,
    FakeFixedStore? store,
    Locale locale = const Locale('en'),
    ThemeMode mode = ThemeMode.light,
    Size size = const Size(393, 1600)}) async {
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(_app(
      SummaryScreen(
          key: UniqueKey(),
          source: MapPeriodSource(doc ?? kakeiboDoc(), info ?? kakeiboInfo()),
          fixedStore: store ?? FakeFixedStore(),
          clock: () => _clock),
      locale: locale,
      mode: mode,
      services: services));
  await t.pumpAndSettle();
}

Future<void> _page(WidgetTester t, String label) async {
  await t.tap(find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(label)));
  await t.pumpAndSettle();
}

/// The text widget showing [text] inside the table [id].
Text _cell(WidgetTester t, String id, String text) =>
    t.widget<Text>(find.descendant(of: find.byKey(ValueKey('table-$id')), matching: find.text(text)).first);

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => summarySpecStore.current = null);

  testWidgets('budget page: variable table, over budget in red, budget-only row, totals, not-converted line', (t) async {
    await _pump(t);
    expect(find.byKey(const Key('summary-pages')), findsOneWidget);
    for (final s in ['Budget', 'Fixed', 'Payment', 'Charts']) {
      expect(find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(s)), findsOneWidget);
    }
    expect(find.text('Variable costs'), findsOneWidget);
    for (final h in ['Category', 'Budget', 'Actual', 'Remaining']) {
      expect(find.descendant(of: find.byKey(const ValueKey('table-variable')), matching: find.text(h)), findsOneWidget);
    }
    // rows from variable_by_category: food over budget, dining_out under, beauty budget only (no spending);
    // utilities holds only the fixed row, so it is in the Fixed table, not here
    // en: default categories by their English names (the book keeps 食費, 美容理容, ...)
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Beauty & haircuts'), findsOneWidget);
    expect(find.text('Utilities'), findsNothing);
    expect(find.text('Treats & snacks'), findsNothing);
    expect(find.textContaining(RegExp('[\u3040-\u30ff\u4e00-\u9fff]')), findsNothing);
    final err = Theme.of(t.element(find.byType(SummaryScreen))).colorScheme.error;
    expect(_cell(t, 'variable', '¥32,000').style?.color, err);
    expect(_cell(t, 'variable', '−¥2,000').style?.color, err);
    expect(_cell(t, 'variable', '¥8,000').style?.color, isNot(err));
    expect(find.descendant(of: find.byKey(const ValueKey('table-variable')), matching: find.text('¥0')), findsOneWidget);
    // total row from the document: variable_budget / variable_actual / variable_remaining
    expect(find.text('Total'), findsOneWidget);
    expect(_cell(t, 'variable', '¥47,000').style?.fontWeight, FontWeight.w700);
    expect(_cell(t, 'variable', '¥40,000').style?.fontWeight, FontWeight.w700);
    expect(_cell(t, 'variable', '¥7,000').style?.fontWeight, FontWeight.w700);
    // 支出計: budget_all / actual_all, yen only, and what is outside
    expect(find.text('Spending total'), findsOneWidget);
    expect(find.text('¥56,000'), findsOneWidget);
    expect(find.text('¥52,000'), findsOneWidget); // actual_all (fixed rows included)
    expect(find.text('plus USD 1,800.50, not converted'), findsOneWidget);
    expect(find.byType(PieChart), findsNothing);
  });

  testWidgets('budget page in Japanese: the sheet\'s words', (t) async {
    await _pump(t, locale: const Locale('ja'));
    expect(find.text('やりくり費'), findsOneWidget);
    expect(find.text('合計'), findsOneWidget);
    expect(find.text('支出計'), findsOneWidget);
    expect(find.text('ほかに USD 1,800.50（円に換算していません）'), findsOneWidget);
    for (final s in ['予算', '固定費', '支払方法', 'グラフ']) {
      expect(find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(s)), findsOneWidget);
    }
  });

  testWidgets('fixed page: yen table with subtotal, a USD block in USD only, entry points', (t) async {
    await _pump(t);
    await _page(t, 'Fixed');
    expect(find.text('Fixed costs'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('table-fixed')), matching: find.text('電気代')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('table-fixed')), matching: find.text('Rent')), findsNothing);
    expect(find.text('¥9,000'), findsNWidgets(2)); // item budget and subtotal (fixed.total_budget)
    expect(find.text('Subtotal'), findsNWidgets(2));
    final usd = find.byKey(const ValueKey('table-foreign'));
    expect(find.text('Fixed costs in other currencies'), findsOneWidget);
    expect(find.descendant(of: usd, matching: find.text('USD')), findsOneWidget);
    expect(find.descendant(of: usd, matching: find.text('Rent')), findsOneWidget);
    expect(find.descendant(of: usd, matching: find.text('USD 1,800.00')), findsNWidgets(2)); // item and subtotal
    expect(find.descendant(of: usd, matching: find.text('USD 1,800.50')), findsNWidgets(2));
    expect(find.descendant(of: usd, matching: find.textContaining('¥')), findsNothing); // no yen column
    expect(find.textContaining('rate'), findsNothing);
    expect(find.byKey(const Key('summary-fixed-add')), findsOneWidget);
    expect(find.byKey(const Key('summary-fixed-manage')), findsOneWidget);
  });

  testWidgets('payment page: method labels, amounts, total row', (t) async {
    await _pump(t);
    await _page(t, 'Payment');
    final tbl = find.byKey(const ValueKey('table-payment'));
    expect(find.descendant(of: tbl, matching: find.text('Cash')), findsOneWidget); // 現金, a default method
    expect(find.descendant(of: tbl, matching: find.text('現金')), findsNothing);
    expect(find.descendant(of: tbl, matching: find.text('JCBカード')), findsOneWidget);
    expect(find.descendant(of: tbl, matching: find.text('QR payment')), findsNothing); // nothing paid that way
    expect(find.descendant(of: tbl, matching: find.text('¥20,000')), findsOneWidget);
    expect(find.descendant(of: tbl, matching: find.text('¥32,000')), findsOneWidget);
    expect(find.descendant(of: tbl, matching: find.text('Total')), findsOneWidget);
    expect(find.descendant(of: tbl, matching: find.text('¥52,000')), findsOneWidget);
  });

  testWidgets('charts page: donut legend with percentages, no tables', (t) async {
    await _pump(t);
    await _page(t, 'Charts');
    expect(find.text('By category'), findsOneWidget);
    expect(find.text('61.5%'), findsOneWidget); // 32000 / 52000
    expect(find.text('23.1%'), findsOneWidget); // 12000 / 52000
    expect(find.text('15.4%'), findsOneWidget); // 8000 / 52000
    expect(find.text('By payment method'), findsOneWidget);
    expect(find.byType(Table), findsNothing);
  });

  testWidgets('empty states', (t) async {
    await _pump(t, doc: {
      'kind': 'month',
      'total': 0,
      'rows': 0,
      'by_category': {},
      'by_payment_method': {},
      'fixed': {'items': [], 'total_budget': 0, 'total_actual': 0},
      'foreign': [],
      'other_currencies': [],
      'budget_all': 0,
      'actual_all': 0,
    });
    expect(find.byKey(const ValueKey('table-variable')), findsNothing);
    expect(find.byKey(const Key('summary-other-currencies')), findsNothing);
    await _page(t, 'Fixed');
    expect(find.text('No fixed costs yet.'), findsOneWidget);
    expect(find.byKey(const Key('summary-fixed-add')), findsOneWidget);
    await _page(t, 'Payment');
    expect(find.text('Nothing recorded in this period.'), findsOneWidget);
    await _page(t, 'Charts');
    expect(find.text('Nothing recorded in this period.'), findsOneWidget);
  });

  testWidgets('the selected page is saved as summary_page and restored; swipe is an extra', (t) async {
    final svc = FakeServices();
    await _pump(t, services: svc);
    await _page(t, 'Payment');
    expect(svc.prefs['summary_page'], 'payment');
    await t.pumpWidget(const SizedBox());
    await _pump(t, services: svc);
    expect(find.byKey(const ValueKey('table-payment')), findsOneWidget);
    expect(find.byKey(const ValueKey('table-variable')), findsNothing);
    await t.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await t.pumpAndSettle();
    expect(svc.prefs['summary_page'], 'charts');
    expect(find.text('61.5%'), findsOneWidget);
  });

  testWidgets('a version-1 spec shows as one page without segments', (t) async {
    summarySpecStore.current = ViewSpec.fromJson({
      'version': 1,
      'blocks': [
        {'type': 'totals', 'fields': [{'path': 'total', 'label': 'total', 'format': 'yen'}]},
      ]
    });
    await _pump(t);
    expect(find.byKey(const Key('summary-pages')), findsNothing);
    expect(find.text('¥52,000'), findsOneWidget);
  });

  testWidgets('fixed costs: add in USD with the overlap tip, saved through the store', (t) async {
    final svc = FakeServices();
    final store = FakeFixedStore(budgetList: [
      // a budget set before its category moved into 固定費 (the core keeps it; new ones are refused)
      {'category': 'utilities', 'monthly': 8000, 'from': '2027-01'}
    ]);
    await _pump(t, services: svc, store: store);
    await _page(t, 'Fixed');
    await t.tap(find.byKey(const Key('summary-fixed-add')));
    await t.pumpAndSettle();
    expect(find.text('New fixed cost'), findsOneWidget);
    await t.enterText(find.byKey(const Key('fixed-label')), 'Rent');
    await t.tap(find.descendant(of: find.byKey(const Key('fixed-currency')), matching: find.text('USD')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('fixed-amount')), '1800.555');
    await t.pumpAndSettle();
    expect(find.text('1,800.55'), findsOneWidget); // USD has 2 decimals: the third is not taken; grouped
    await t.enterText(find.byKey(const Key('fixed-amount')), '');
    await t.enterText(find.byKey(const Key('fixed-day')), '27');
    await t.tap(find.byKey(const Key('fixed-category')));
    await t.pumpAndSettle();
    expect(find.text('Groceries'), findsNothing); // only fixed-cost categories are offered
    expect(find.text('Fixed costs'), findsWidgets); // 固定費 by its English name
    await t.tap(find.text('Utilities').last);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('fixed-overlap')), findsOneWidget); // utilities still has a category budget
    await t.tap(find.byKey(const Key('fixed-category')));
    await t.pumpAndSettle();
    await t.tap(find.text('Housing').last);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('fixed-overlap')), findsNothing);
    await t.tap(find.byKey(const Key('fixed-payment')));
    await t.pumpAndSettle();
    await t.tap(find.text('JCBカード').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('fixed-save')));
    await t.tap(find.byKey(const Key('fixed-save')));
    await t.pumpAndSettle();
    expect(find.text('Enter an amount.'), findsOneWidget);
    expect(store.saved, isEmpty);
    await t.enterText(find.byKey(const Key('fixed-amount')), '1800.5');
    await t.ensureVisible(find.byKey(const Key('fixed-save')));
    await t.tap(find.byKey(const Key('fixed-save')));
    await t.pumpAndSettle();
    expect(store.saved.single, {
      'id': 'fixed-1',
      'label': 'Rent',
      'category': 'housing',
      'payment_method': 'card',
      'day': 27,
      'currency': 'USD',
      'amount_foreign': 1800.5,
      'from': '2027-03',
    });
    expect(svc.bookRevision.value, 1); // the summary reloads
    expect(find.text('New fixed cost'), findsNothing);
  });

  testWidgets('fixed costs: JPY amounts take no decimals; an end month before the start blocks saving', (t) async {
    final store = FakeFixedStore();
    await _pump(t, store: store);
    await _page(t, 'Fixed');
    await t.tap(find.byKey(const Key('summary-fixed-add')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('fixed-amount')), '12.5');
    expect(find.text('125'), findsOneWidget); // the dot is filtered out for JPY
    await t.ensureVisible(find.byKey(const Key('fixed-has-end')));
    await t.tap(find.byKey(const Key('fixed-has-end')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('fixed-to')));
    await t.tap(find.descendant(of: find.byKey(const Key('fixed-to')), matching: find.byTooltip('Previous month')));
    await t.pumpAndSettle();
    expect(find.text('The end month cannot be before the start month.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('fixed-save'))).onPressed, isNull);
  });

  testWidgets('fixed costs: edit and delete from the list; in_use is refused with a plain message', (t) async {
    final svc = FakeServices();
    final store = FakeFixedStore(items: [_item('fixed-1', '電気代', 'JPY', 9000), _item('fixed-2', 'Rent', 'USD', 1800)], inUse: {'fixed-1'});
    await _pump(t, services: svc, store: store);
    await _page(t, 'Fixed');
    await t.tap(find.byKey(const Key('summary-fixed-manage')));
    await t.pumpAndSettle();
    expect(find.text('¥9,000 · day 27 · January 2027–open-ended'), findsOneWidget);
    expect(find.text('USD 1,800.00 · day 27 · January 2027–open-ended'), findsOneWidget);
    // edit: the form is filled from fixed_items, the same id goes back
    await t.tap(find.byKey(const ValueKey('fixed-edit-fixed-2')));
    await t.pumpAndSettle();
    expect(find.text('Edit fixed cost'), findsOneWidget);
    expect(find.text('1,800.00'), findsOneWidget);
    await t.enterText(find.byKey(const Key('fixed-amount')), '1850');
    await t.ensureVisible(find.byKey(const Key('fixed-save')));
    await t.tap(find.byKey(const Key('fixed-save')));
    await t.pumpAndSettle();
    expect(store.saved.single['id'], 'fixed-2');
    expect(store.saved.single['amount_foreign'], 1850);
    expect(find.text('USD 1,850.00 · day 27 · January 2027–open-ended'), findsOneWidget);
    // delete asks first; cancel changes nothing
    await t.tap(find.byKey(const ValueKey('fixed-delete-fixed-2')));
    await t.pumpAndSettle();
    expect(find.text('Delete “Rent”?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(store.deleted, isEmpty);
    // in use: plain message, item stays
    await t.tap(find.byKey(const ValueKey('fixed-delete-fixed-1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fixed-delete-confirm')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('fixed-in-use')), findsOneWidget);
    expect(find.textContaining('cannot be deleted'), findsOneWidget);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('fixed-item-fixed-1')), findsOneWidget);
    // a free item is deleted after the confirm
    await t.tap(find.byKey(const ValueKey('fixed-delete-fixed-2')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fixed-delete-confirm')));
    await t.pumpAndSettle();
    expect(store.deleted, ['fixed-2']);
    expect(find.byKey(const ValueKey('fixed-item-fixed-2')), findsNothing);
    expect(svc.bookRevision.value, 2); // one save, one delete
  });

  testWidgets('tapping a fixed row opens its editor (an extra to the list)', (t) async {
    final store = FakeFixedStore(items: [_item('fixed-1', '電気代', 'JPY', 9000)]);
    await _pump(t, store: store);
    await _page(t, 'Fixed');
    await t.tap(find.descendant(of: find.byKey(const ValueKey('table-fixed')), matching: find.text('電気代')));
    await t.pumpAndSettle();
    expect(find.text('Edit fixed cost'), findsOneWidget);
    expect(find.text('9,000'), findsOneWidget);
  });

  testWidgets('every page fits a 375-pt-wide phone in ja and en without overflow', (t) async {
    const long = 'とても長い名前のテスト用ラベル';
    final doc = kakeiboDoc(longLabel: long);
    (doc['variable_by_category'] as Map)['food'] = {'actual': 12345678, 'budget': 9999999, 'remaining': -2345679, 'over': true};
    doc['variable_budget'] = 123456789;
    doc['variable_actual'] = 987654321;
    doc['variable_remaining'] = -864197532;
    for (final locale in const [Locale('ja'), Locale('en')]) {
      await _pump(t, doc: doc, info: kakeiboInfo(longLabel: long), locale: locale, size: const Size(375, 812));
      final pages = locale.languageCode == 'ja' ? ['予算', '固定費', '支払方法', 'グラフ'] : ['Budget', 'Fixed', 'Payment', 'Charts'];
      for (final p in pages) {
        await _page(t, p);
        expect(t.takeException(), isNull, reason: '$p ($locale)');
        await t.drag(find.byType(Scrollable).last, const Offset(0, -2000));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$p ($locale) scrolled');
      }
    }
  });

  testWidgets('goldens: each page, light/dark, ja/en', (t) async {
    final svc = FakeServices();
    for (final page in ['budget', 'fixed', 'payment', 'charts']) {
      svc.prefs['summary_page'] = page;
      await shootGoldens(
        t,
        'summary-$page',
        (locale, mode) => _app(
            SummaryScreen(
                key: UniqueKey(),
                source: MapPeriodSource(kakeiboDoc(), kakeiboInfo()),
                fixedStore: FakeFixedStore(),
                clock: () => _clock),
            locale: locale,
            mode: mode,
            services: svc),
      );
    }
    expect(File('$goldenOut/summary-charts-dark-ja.png').existsSync(), isTrue);
  });
}
