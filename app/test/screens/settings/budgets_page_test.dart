// The shared Budgets screen (owner order v9): Summary > Budget ("Edit budgets" and the empty state's button),
// Settings > Budgets and Settings > Categories open the SAME screen; Summary uses the month on screen as `from`,
// Settings this month. Every variable category is listed (fixed costs are not; one sentence points to Summary >
// Fixed); the total follows the typing; Save sends ONE setup (one undo step) with only what changed; an emptied
// field (Clear) is `monthly: null` (pass15f), refused plainly by a pass15e core; leaving with changes asks first.
// A Summary budget row shows a chevron and still opens the quick single-category sheet. Text x2.0 on a 375 pt
// phone, en and ja: nothing overflows. Synthetic data only (test/support/fake_category_core.dart).
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/screens/settings/budgets_page.dart';
import 'package:chobomaru/screens/settings/categories_page.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/store/category_store.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_category_core.dart';
import '../../support/shell_fakes.dart';
import '../summary/fakes.dart' as sumf;

final _clock = DateTime(2027, 3, 20, 10);

List<Map<String, Object?>> _rows() => [
      {'row_id': 'r1', 'date': '2027-03-02', 'category': 'food', 'amount': 1200},
      {'row_id': 'r2', 'date': '2027-03-05', 'category': 'dining_out', 'amount': 800},
      {'row_id': 'r3', 'date': '2027-02-10', 'category': 'food', 'amount': 900},
    ];

void _view(WidgetTester t, {Size size = const Size(393, 1000), double scale = 1.0}) {
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Widget _app(Widget home, {Locale locale = const Locale('en'), sumf.FakeServices? services}) =>
    AppScope(services: services ?? sumf.FakeServices(), child: ChoboMaterialApp(locale: locale, home: home));

Future<FakeCategoryCore> _summary(WidgetTester t, {FakeCategoryCore? core, Locale locale = const Locale('en'), Size size = const Size(393, 1000), double scale = 1.0}) async {
  final c = core ?? FakeCategoryCore(rows: _rows());
  _view(t, size: size, scale: scale);
  await t.pumpWidget(_app(SummaryScreen(key: UniqueKey(), source: c, categoryStore: c.store, clock: () => _clock), locale: locale));
  await t.pumpAndSettle();
  return c;
}

/// The Budgets screen on its own (as every entry point pushes it).
Future<FakeCategoryCore> _page(WidgetTester t, {FakeCategoryCore? core, Locale locale = const Locale('en'), Size size = const Size(393, 1000), double scale = 1.0, DateTime? month}) async {
  final c = core ?? FakeCategoryCore(rows: _rows());
  _view(t, size: size, scale: scale);
  await t.pumpWidget(_app(
    Scaffold(
      body: Builder(
        builder: (ctx) => Center(
          child: TextButton(
            key: const Key('open'),
            onPressed: () => openBudgetsPage(ctx, store: c.store, month: month ?? _clock, onChanged: () {}, clock: () => _clock),
            child: const Text('open'),
          ),
        ),
      ),
    ),
    locale: locale,
  ));
  await t.tap(find.byKey(const Key('open')));
  await t.pumpAndSettle();
  expect(find.byType(BudgetsPage), findsOneWidget);
  return c;
}

Finder _amount(String id) => find.byKey(ValueKey('budgets-amount-$id'));
String _text(WidgetTester t, String id) => t.widget<TextField>(_amount(id)).controller!.text;
String _total(WidgetTester t) => t.widget<Text>(find.byKey(const Key('budgets-total'))).data!;

Future<void> _reveal(WidgetTester t, Finder f) async {
  if (f.evaluate().isNotEmpty) return;
  await t.drag(find.byKey(const Key('budgets-list')), const Offset(0, 5000)); // from the top
  await t.pumpAndSettle();
  await t.scrollUntilVisible(f, 120, scrollable: find.descendant(of: find.byKey(const Key('budgets-list')), matching: find.byType(Scrollable)).first);
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, String id, String v) async {
  await _reveal(t, _amount(id));
  await t.ensureVisible(_amount(id));
  await t.pumpAndSettle();
  await t.enterText(_amount(id), v);
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  if (key.startsWith('budgets-clear-')) await _reveal(t, find.byKey(Key(key)));
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

List<Map<String, Object?>> _setups(FakeCategoryCore c) => [for (final x in c.calls) if (x['op'] == 'setup') x];

void main() {
  setUp(() => summarySpecStore.current = null);

  group('the three entry points open the same screen', () {
    testWidgets('Summary > Budget: "Edit budgets" at the top, from the month on screen', (t) async {
      final core = await _summary(t);
      expect(find.byKey(const Key('summary-budgets-edit')), findsOneWidget);
      await t.tap(find.byTooltip('Previous period'));
      await t.pumpAndSettle();
      await _tap(t, 'summary-budgets-edit');
      expect(find.byType(BudgetsPage), findsOneWidget);
      expect(find.text('From February 2027 on. Earlier months keep their budget.'), findsOneWidget);
      await _type(t, 'hobbies', '5000');
      await _tap(t, 'budgets-save');
      expect(core.budgetRecords, [
        {'category': 'hobbies', 'monthly': 5000, 'from': '2027-02'}
      ]);
      expect(find.byType(BudgetsPage), findsNothing);
      expect(find.text('Budgets saved.'), findsOneWidget);
    });

    testWidgets('Summary > Budget, no budgets: the empty state\'s button', (t) async {
      await _summary(t);
      expect(find.byKey(const Key('summary-budgets-empty')), findsOneWidget);
      await _tap(t, 'summary-budgets-set');
      expect(find.byType(BudgetsPage), findsOneWidget);
      expect(find.text('From March 2027 on. Earlier months keep their budget.'), findsOneWidget);
    });

    testWidgets('Summary > Budget, a quarter: the button sets from this month', (t) async {
      await _summary(t);
      await t.tap(find.text('Quarter'));
      await t.pumpAndSettle();
      await _tap(t, 'summary-budgets-edit');
      expect(find.text('From March 2027 on. Earlier months keep their budget.'), findsOneWidget);
    });

    testWidgets('Settings > Budgets, from this month', (t) async {
      final core = FakeCategoryCore(rows: _rows());
      t.view.physicalSize = const Size(800, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final f = FakeApp();
      await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: SettingsScreen(s: f, categoryStore: core.store))));
      await t.pumpAndSettle();
      expect(find.text('Budgets'), findsOneWidget);
      await _tap(t, 'budgets');
      expect(find.byType(BudgetsPage), findsOneWidget);
      await _type(t, 'food', '100');
      await _tap(t, 'budgets-save');
      expect(core.budgetRecords.single['from'], monthKey(DateTime.now()));
    });

    testWidgets('Settings > Categories links to it (no budget editor of its own)', (t) async {
      final core = FakeCategoryCore(rows: _rows());
      _view(t, size: const Size(393, 1400));
      await t.pumpWidget(_app(CategoriesPage(store: core.store, clock: () => _clock)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('cat_food')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('cat-action-budget')), findsNothing);
      await _tap(t, 'cat-sheet-close');
      await _tap(t, 'cat-budgets');
      expect(find.byType(BudgetsPage), findsOneWidget);
      expect(find.text('From March 2027 on. Earlier months keep their budget.'), findsOneWidget);
    });
  });

  testWidgets('a Summary budget row looks tappable (chevron) and opens the quick single-category sheet', (t) async {
    await _summary(t);
    final table = find.byKey(const ValueKey('table-variable'));
    expect(find.descendant(of: table, matching: find.byKey(const ValueKey('budget-row-cue-food'))), findsOneWidget);
    expect(find.descendant(of: table, matching: find.byKey(const ValueKey('budget-row-cue-dining_out'))), findsOneWidget);
    await t.tap(find.descendant(of: table, matching: find.text('Groceries')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('budget-sheet')), findsOneWidget);
    expect(find.byType(BudgetsPage), findsNothing);
  });

  testWidgets('the quick sheet\'s Clear sends monthly: null', (t) async {
    final core = FakeCategoryCore(rows: _rows());
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ];
    await _summary(t, core: core);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('table-variable')), matching: find.text('Groceries')));
    await t.pumpAndSettle();
    await _tap(t, 'budget-clear');
    expect(_setups(core).single['budgets'], [
      {'category': 'food', 'monthly': null, 'from': '2027-03'}
    ]);
  });

  testWidgets('every variable category, prefilled with the budget in force; fixed costs not listed; one sentence', (t) async {
    final core = FakeCategoryCore(rows: _rows());
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'},
      {'category': 'food', 'monthly': 25000, 'from': '2027-04'}, // later: not in force in March
    ];
    await _page(t, core: core);
    for (final id in ['food', 'dining_out', 'hobbies', 'other']) {
      expect(_amount(id), findsOneWidget, reason: id);
    }
    for (final id in ['fixed_costs', 'housing', 'utilities']) {
      expect(_amount(id), findsNothing, reason: id);
    }
    expect(find.byKey(const Key('budgets-fixed-note')), findsOneWidget);
    expect(find.text('Fixed costs are not listed here. Set them under Summary → Fixed.'), findsOneWidget);
    expect(_text(t, 'food'), '20,000', reason: 'grouped');
    expect(_text(t, 'hobbies'), '');
    expect(_total(t), '¥20,000');
    final save = t.widget<FilledButton>(find.byKey(const Key('budgets-save')));
    expect(save.onPressed, isNull, reason: 'nothing changed, nothing to save');
  });

  /// The default set's shape: 生活費 (living) with 食費 and 日用雑貨 under it.
  FakeCategoryCore grouped() {
    final c = FakeCategoryCore(rows: _rows());
    c.st['categories'] = [
      {'id': 'living', 'label': '生活費', 'parent': null},
      {'id': 'food', 'label': '食費', 'parent': 'living'},
      {'id': 'daily_goods', 'label': '日用雑貨', 'parent': 'living'},
      {'id': 'dining_out', 'label': '外食費', 'parent': null},
      {'id': 'fixed_costs', 'label': '固定費', 'parent': null},
      {'id': 'housing', 'label': '住居費', 'parent': 'fixed_costs'},
    ];
    return c;
  }

  testWidgets('a group is a header with the live subtotal (no field); its own budget is the "(other)" row', (t) async {
    final core = grouped();
    await _page(t, core: core);
    expect(find.byKey(const ValueKey('budgets-group-living')), findsOneWidget);
    expect(find.text('生活費 (other)'), findsOneWidget, reason: 'shown even with no budget: a group can have rows of its own');
    expect(_amount('living'), findsOneWidget, reason: 'the (other) row');
    expect(find.descendant(of: find.byKey(const ValueKey('budgets-group-living')), matching: find.byType(TextField)), findsNothing);
    String sub() => t.widget<Text>(find.byKey(const ValueKey('budgets-subtotal-living'))).data!;
    expect(sub(), '¥0');
    await _type(t, 'food', '30000');
    await _type(t, 'daily_goods', '5000');
    expect(sub(), '¥35,000');
    await _type(t, 'dining_out', '8000');
    expect(sub(), '¥35,000', reason: 'not in the group');
    expect(_total(t), '¥43,000');
  });

  testWidgets('a budget already on a group (e.g. imported): its (other) row, counted once; ja label', (t) async {
    final core = grouped();
    core.st['budgets'] = [
      {'category': 'living', 'monthly': 50000, 'from': '2027-01'},
      {'category': 'food', 'monthly': 30000, 'from': '2027-01'},
    ];
    await _page(t, core: core, locale: const Locale('ja'));
    expect(find.text('生活費（その他）'), findsOneWidget);
    expect(_text(t, 'living'), '50,000');
    expect(t.widget<Text>(find.byKey(const ValueKey('budgets-subtotal-living'))).data, '¥80,000');
    expect(_total(t), '¥80,000', reason: 'the group budget once, not again through the header');
    await _tap(t, 'budgets-clear-living');
    expect(_total(t), '¥30,000');
    await _tap(t, 'budgets-save');
    expect(_setups(core).single['budgets'], [
      {'category': 'living', 'monthly': null, 'from': '2027-03'}
    ]);
  });

  testWidgets('the total follows the typing; 10,000,000 fits', (t) async {
    await _page(t);
    expect(_total(t), '¥0');
    await _type(t, 'food', '30000');
    expect(_total(t), '¥30,000');
    await _type(t, 'dining_out', '1');
    expect(_total(t), '¥30,001');
    await _type(t, 'dining_out', '10000000');
    expect(_total(t), '¥10,030,000');
    await _tap(t, 'budgets-clear-food');
    expect(_text(t, 'food'), '');
    expect(_total(t), '¥10,000,000');
    expect(t.takeException(), isNull);
  });

  testWidgets('Save: ONE setup with only the changes (null = cleared); one Undo restores them all', (t) async {
    final core = FakeCategoryCore(rows: _rows());
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'},
      {'category': 'hobbies', 'monthly': 3000, 'from': '2027-01'},
    ];
    final before = [...core.budgetRecords];
    await _page(t, core: core);
    await _type(t, 'food', '22000');
    await _type(t, 'dining_out', '8000');
    await _tap(t, 'budgets-clear-hobbies');
    await _tap(t, 'budgets-save');
    final sent = _setups(core);
    expect(sent, hasLength(1), reason: 'one setup = one undo step');
    expect(sent.single['budgets'], unorderedEquals([
      {'category': 'food', 'monthly': 22000, 'from': '2027-03'},
      {'category': 'dining_out', 'monthly': 8000, 'from': '2027-03'},
      {'category': 'hobbies', 'monthly': null, 'from': '2027-03'},
    ]));
    expect(core.budgetOf('food', '2027-03'), 22000);
    expect(core.budgetOf('hobbies', '2027-03'), isNull, reason: 'null clears, never 0');
    expect(core.budgetOf('hobbies', '2027-02'), 3000, reason: 'earlier months keep theirs');
    expect(core.budgetOf('food', '2027-02'), 20000);
    await _tap(t, 'budgets-undo');
    expect(core.budgetRecords, before);
    expect(find.text('Undone.'), findsOneWidget);
  });

  testWidgets('the Summary follows a Save and its Undo', (t) async {
    final core = await _summary(t);
    await _tap(t, 'summary-budgets-edit');
    await _type(t, 'food', '30000');
    await _type(t, 'dining_out', '10000');
    await _tap(t, 'budgets-save');
    final table = find.byKey(const ValueKey('table-variable'));
    expect(find.descendant(of: table, matching: find.text('¥40,000')), findsOneWidget, reason: 'the total row');
    expect(find.byKey(const Key('summary-budgets-empty')), findsNothing);
    await _tap(t, 'budgets-undo');
    expect(core.budgetRecords, isEmpty);
    expect(find.byKey(const Key('summary-budgets-empty')), findsOneWidget);
  });

  testWidgets('Clear on a core that refuses null (pass15e): a plain sentence, nothing changed, the screen stays', (t) async {
    final core = FakeCategoryCore(rows: _rows(), nullClears: false);
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ];
    await _page(t, core: core);
    await _tap(t, 'budgets-clear-food');
    await _type(t, 'hobbies', '4000');
    await _tap(t, 'budgets-save');
    expect(find.text('Clearing a budget is not possible yet. The budget was left as it was.'), findsOneWidget);
    expect(find.textContaining("'monthly'"), findsNothing, reason: 'no raw core text');
    expect(core.budgetRecords, [
      {'category': 'food', 'monthly': 20000, 'from': '2027-01'}
    ]);
    expect(find.byType(BudgetsPage), findsOneWidget);
  });

  testWidgets('unsaved changes: Back asks; Keep editing stays; Discard leaves and saves nothing', (t) async {
    final core = await _page(t);
    await _type(t, 'food', '5000');
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('budgets-discard-dialog')), findsOneWidget);
    await _tap(t, 'budgets-keep');
    expect(find.byType(BudgetsPage), findsOneWidget);
    expect(_text(t, 'food'), '5,000');
    await t.pageBack();
    await t.pumpAndSettle();
    await _tap(t, 'budgets-discard');
    expect(find.byType(BudgetsPage), findsNothing);
    expect(_setups(core), isEmpty);
    // no change: Back leaves without asking
    await t.tap(find.byKey(const Key('open')));
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('budgets-discard-dialog')), findsNothing);
    expect(find.byType(BudgetsPage), findsNothing);
  });

  testWidgets('the keyboard Done bar is there while a budget is typed', (t) async {
    await _page(t);
    await t.showKeyboard(_amount('food'));
    t.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(t.view.resetViewInsets);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('keyboard_done')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('keyboard_done')));
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context?.widget is EditableText, isFalse);
  });

  testWidgets('a read failure says so plainly, with Try again', (t) async {
    final core = FakeCategoryCore(rows: _rows());
    final store = _FailingOnce(core.store);
    _view(t);
    await t.pumpWidget(_app(BudgetsPage(store: store, month: _clock, clock: () => _clock)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('budgets-failed')), findsOneWidget);
    await _tap(t, 'budgets-retry');
    expect(_amount('food'), findsOneWidget);
  });

  for (final locale in const [Locale('en'), Locale('ja')]) {
    testWidgets('text x2.0 at 375 pt (${locale.languageCode}): the screen, the Summary button and the guard fit', (t) async {
      final core = FakeCategoryCore(rows: _rows());
      core.st['budgets'] = [
        {'category': 'food', 'monthly': 1234567, 'from': '2027-01'}
      ];
      await _summary(t, core: core, locale: locale, size: const Size(375, 667), scale: 2.0);
      await _tap(t, 'summary-budgets-edit');
      expect(find.byType(BudgetsPage), findsOneWidget);
      await _type(t, 'other', '10000000');
      await _tap(t, 'budgets-clear-food');
      expect(_total(t), '¥10,000,000');
      await t.tap(find.byType(BackButton)); // pageBack looks for the English tooltip
      await t.pumpAndSettle();
      expect(find.byKey(const Key('budgets-discard-dialog')), findsOneWidget);
      await _tap(t, 'budgets-discard');
      expect(t.takeException(), isNull);
    });
  }
}

/// The first read fails (the error state), the next one works.
class _FailingOnce implements CategoryStore {
  _FailingOnce(this.inner);
  final CategoryStore inner;
  bool _failed = false;

  @override
  Future<CategoryTree> categories() {
    if (!_failed) {
      _failed = true;
      return Future.error(StateError('read failed'));
    }
    return inner.categories();
  }

  @override
  Future<List<BudgetRecord>> budgets() => inner.budgets();
  @override
  Future<void> setBudgets(Map<String, int?> monthly, String from, DateTime at) => inner.setBudgets(monthly, from, at);
  @override
  Future<void> undo() => inner.undo();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
