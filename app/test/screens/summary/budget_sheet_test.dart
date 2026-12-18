// Summary > Budget: a category row (or its "— Set" cell) opens the monthly budget sheet. Set applies from the shown
// month on (an earlier month keeps its budget); Clear = no budget from that month (the pass15f contract, through the
// fake core's null semantics; a pass15e core refuses it and the sheet says so plainly, nothing changes); Undo after
// each; the Summary follows every change. A fixed-cost category is refused with a sentence pointing to Summary >
// Fixed. The total row is not editable. With no budgets, one sentence and "Set budgets" (the Budgets screen).
// Text x2.0 on a 375 pt phone, en and ja: nothing overflows.
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/settings/budgets_page.dart';
import 'package:chobomaru/screens/summary/budget_sheet.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_category_core.dart';
import 'fakes.dart';

final _clock = DateTime(2027, 3, 20);

List<Map<String, Object?>> _rows() => [
      {'row_id': 'r1', 'date': '2027-03-02', 'category': 'food', 'amount': 1200},
      {'row_id': 'r2', 'date': '2027-03-05', 'category': 'dining_out', 'amount': 800},
      {'row_id': 'r3', 'date': '2027-02-10', 'category': 'food', 'amount': 900},
    ];

Widget _app(Widget home, {Locale locale = const Locale('en'), FakeServices? services}) => AppScope(
      services: services ?? FakeServices(),
      child: MaterialApp(
        locale: locale,
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

Future<FakeCategoryCore> _pump(WidgetTester t, {FakeCategoryCore? core, Locale locale = const Locale('en'), Size size = const Size(393, 1200), double scale = 1.0}) async {
  final c = core ?? FakeCategoryCore(rows: _rows());
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(_app(SummaryScreen(key: UniqueKey(), source: c, categoryStore: c.store, clock: () => _clock), locale: locale));
  await t.pumpAndSettle();
  return c;
}

Finder _inTable(Finder f) => find.descendant(of: find.byKey(const ValueKey('table-variable')), matching: f);

Future<void> _openRow(WidgetTester t, String text) async {
  await t.tap(_inTable(find.text(text)).first);
  await t.pumpAndSettle();
  expect(find.byKey(const Key('budget-sheet')), findsOneWidget);
}

Future<void> _undo(WidgetTester t) async {
  await t.tap(find.byKey(const Key('budget-undo')));
  await t.pumpAndSettle();
}

Future<void> _prevMonth(WidgetTester t) async {
  await t.tap(find.byTooltip('Previous period'));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => summarySpecStore.current = null);

  testWidgets('Set: "— Set" cell opens the sheet; saved from the shown month; the Summary follows; Undo restores', (t) async {
    final core = await _pump(t);
    expect(_inTable(find.byKey(const ValueKey('budget-set-food'))), findsOneWidget);
    expect(_inTable(find.text('— Set')), findsNWidgets(2)); // food and dining_out have no budget
    await t.tap(find.byKey(const ValueKey('budget-set-food')));
    await t.pumpAndSettle();
    expect(find.text('Budget for Groceries'), findsOneWidget);
    expect(find.text('From March 2027 on. Earlier months keep their budget.'), findsOneWidget);
    expect(find.byKey(const Key('budget-clear')), findsNothing, reason: 'nothing to clear');
    expect(find.byKey(const Key('budget-close')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('budget-amount')), '30000');
    await t.tap(find.byKey(const Key('budget-save')));
    await t.pumpAndSettle();
    expect(core.budgetRecords, [
      {'category': 'food', 'monthly': 30000, 'from': '2027-03'}
    ]);
    expect(find.text('Budget saved.'), findsOneWidget);
    expect(_inTable(find.text('¥30,000')), findsNWidgets(2)); // the row and the total
    expect(_inTable(find.byKey(const ValueKey('budget-set-food'))), findsNothing);
    await _undo(t);
    expect(core.budgetRecords, isEmpty);
    expect(_inTable(find.byKey(const ValueKey('budget-set-food'))), findsOneWidget);
    expect(_inTable(find.text('¥30,000')), findsNothing);
  });

  testWidgets('from the shown month on: an earlier month keeps its budget', (t) async {
    final core = FakeCategoryCore(rows: _rows());
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ];
    await _pump(t, core: core);
    await _openRow(t, 'Groceries');
    expect(t.widget<TextField>(find.byKey(const ValueKey('budget-amount'))).controller!.text, '20,000');
    await t.enterText(find.byKey(const ValueKey('budget-amount')), '25000');
    await t.tap(find.byKey(const Key('budget-save')));
    await t.pumpAndSettle();
    expect(core.budgetOf('food', '2027-03'), 25000);
    expect(core.budgetOf('food', '2027-02'), 20000);
    expect(_inTable(find.text('¥25,000')), findsWidgets);
    await _prevMonth(t);
    expect(_inTable(find.text('¥20,000')), findsWidgets, reason: 'February keeps what it had');
    expect(_inTable(find.text('¥25,000')), findsNothing);
  });

  testWidgets('Clear (pass15f null semantics): no budget from the shown month, "—"; earlier months kept; Undo', (t) async {
    final core = FakeCategoryCore(rows: _rows());
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ];
    await _pump(t, core: core);
    await _openRow(t, 'Groceries');
    await t.tap(find.byKey(const Key('budget-clear')));
    await t.pumpAndSettle();
    final sent = core.calls.lastWhere((c) => c['op'] == 'setup');
    expect(sent['budgets'], [
      {'category': 'food', 'monthly': null, 'from': '2027-03'}
    ], reason: 'null, never 0');
    expect(core.budgetOf('food', '2027-03'), isNull);
    expect(core.budgetOf('food', '2027-02'), 20000);
    expect(find.text('Budget cleared.'), findsOneWidget);
    expect(_inTable(find.byKey(const ValueKey('budget-set-food'))), findsOneWidget);
    await _undo(t);
    expect(core.budgetOf('food', '2027-03'), 20000);
    expect(_inTable(find.text('¥20,000')), findsWidgets);
    await _prevMonth(t);
    expect(_inTable(find.text('¥20,000')), findsWidgets);
  });

  testWidgets('Clear on a core that refuses null (pass15e): a plain sentence, the budget unchanged', (t) async {
    final core = FakeCategoryCore(rows: _rows(), nullClears: false);
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ];
    await _pump(t, core: core);
    await _openRow(t, 'Groceries');
    await t.tap(find.byKey(const Key('budget-clear')));
    await t.pumpAndSettle();
    expect(find.text('Clearing a budget is not possible yet. The budget was left as it was.'), findsOneWidget);
    expect(find.textContaining('monthly'), findsNothing, reason: 'no raw core text');
    expect(core.budgetRecords, [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ]);
    expect(find.byKey(const Key('budget-sheet')), findsOneWidget, reason: 'the sheet stays open');
    await t.tap(find.byKey(const Key('budget-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('budget-sheet')), findsNothing);
    expect(_inTable(find.text('¥20,000')), findsWidgets);
  });

  testWidgets('a fixed-cost category is refused (fixed_category) with a sentence pointing to Summary > Fixed', (t) async {
    final core = FakeCategoryCore();
    t.view.physicalSize = const Size(393, 800) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    var changed = 0;
    await t.pumpWidget(_app(Scaffold(
      body: Builder(
        builder: (c) => TextButton(
          onPressed: () => openBudgetSheet(c, store: core.store, category: 'utilities', name: 'Utilities', month: DateTime(2027, 3), current: null, onChanged: () => changed++),
          child: const Text('open'),
        ),
      ),
    )));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('budget-amount')), '9000');
    await t.tap(find.byKey(const Key('budget-save')));
    await t.pumpAndSettle();
    expect(find.text('This is a fixed cost. Set it under Summary → Fixed.'), findsOneWidget);
    expect(core.budgetRecords, isEmpty);
    expect(changed, 0);
  });

  testWidgets('the total row is not editable; an amount is needed to save', (t) async {
    await _pump(t);
    await t.tap(_inTable(find.text('Total')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('budget-sheet')), findsNothing);
    await _openRow(t, 'Dining out');
    await t.tap(find.byKey(const Key('budget-save')));
    await t.pumpAndSettle();
    expect(find.text('Type an amount, or tap Clear for no budget.'), findsOneWidget);
  });

  testWidgets('no budgets: one sentence and "Set budgets", which opens the Budgets screen; gone once one is set', (t) async {
    final core = await _pump(t);
    expect(find.byKey(const Key('summary-budgets-empty')), findsOneWidget);
    expect(find.text('No budgets yet. Set a monthly budget per category to see what is left.'), findsOneWidget);
    await t.tap(find.byKey(const Key('summary-budgets-set')));
    await t.pumpAndSettle();
    expect(find.byType(BudgetsPage), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ];
    await _pump(t, core: core);
    expect(find.byKey(const Key('summary-budgets-empty')), findsNothing);
  });

  testWidgets('quarter and year: the budget is set from a month, so rows are not editable there', (t) async {
    await _pump(t);
    await t.tap(find.text('Quarter'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('budget-set-food')), findsNothing);
  });

  for (final locale in const [Locale('en'), Locale('ja')]) {
    testWidgets('text x2.0 at 375 pt (${locale.languageCode}): the table, the empty state and the sheet fit', (t) async {
      final core = FakeCategoryCore(rows: _rows());
      core.st['budgets'] = [
        {'category': 'food', 'monthly': 1234567, 'from': '2027-01'}
      ];
      await _pump(t, core: core, locale: locale, size: const Size(375, 667), scale: 2.0);
      await t.tap(find.byKey(const ValueKey('budget-set-dining_out')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('budget-sheet')), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('budget-save')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('budget-save')));
      await t.pumpAndSettle(); // the error sentence
      await t.ensureVisible(find.byKey(const Key('budget-close')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('budget-close')));
      await t.pumpAndSettle();
      await _openRow(t, locale.languageCode == 'en' ? 'Groceries' : '食費');
      expect(find.byKey(const Key('budget-clear'), skipOffstage: false), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('budget-close')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('budget-close')));
      await t.pumpAndSettle();
      // the empty state at x2.0
      await _pump(t, locale: locale, size: const Size(375, 667), scale: 2.0);
      await t.scrollUntilVisible(find.byKey(const Key('summary-budgets-set')), 100, scrollable: find.byType(Scrollable).last);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
