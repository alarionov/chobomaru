// Settings > Categories: the list by group with the fixed-cost group read-only, add (a new id the book never
// used; the core's refusal as a plain sentence), rename, delete with a target (the count shown before the one
// confirm, the entries moved, one Undo restores everything), the link to the Budgets screen (budgets are edited
// there, from this month on; budgets_page_test.dart), the Rules link. Text x2.0 on a 375 pt phone, en and ja: nothing overflows.
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/settings/categories_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_category_core.dart';

final _clock = DateTime(2027, 3, 20, 10);

List<Map<String, Object?>> _rows() => [
      for (var i = 0; i < 3; i++) {'row_id': 'd$i', 'date': '2027-03-0${i + 1}', 'category': 'dining_out', 'amount': 1000 + i},
      {'row_id': 'f1', 'date': '2027-03-02', 'category': 'food', 'amount': 500},
    ];

Future<(FakeCategoryCore, List<int>)> _pump(WidgetTester t,
    {FakeCategoryCore? core, Locale locale = const Locale('en'), Size size = const Size(393, 1400), double scale = 1.0}) async {
  final c = core ?? FakeCategoryCore(rows: _rows());
  final changes = <int>[];
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(MaterialApp(
    locale: locale,
    theme: lightTheme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: CategoriesPage(store: c.store, clock: () => _clock, onChanged: () => changes.add(1)),
  ));
  await t.pumpAndSettle();
  return (c, changes);
}

Future<void> _open(WidgetTester t, String id) async {
  await t.scrollUntilVisible(find.byKey(ValueKey('cat_$id')), 150,
      scrollable: find.descendant(of: find.byKey(const Key('cat-list')), matching: find.byType(Scrollable)).first);
  await t.ensureVisible(find.byKey(ValueKey('cat_$id')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(ValueKey('cat_$id')));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('the list: variable categories, the fixed group read-only, the Budgets and Rules links', (t) async {
    final core = FakeCategoryCore();
    core.st['budgets'] = [
      {'category': 'food', 'monthly': 30000, 'from': '2027-01'}
    ];
    await _pump(t, core: core);
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('¥30,000 a month'), findsNothing, reason: 'budgets live on the Budgets screen');
    expect(find.byKey(const Key('cat-budgets')), findsOneWidget);
    expect(find.text('Fixed costs'), findsOneWidget); // the group's header
    expect(find.byKey(const Key('cat-fixed-section-note')), findsOneWidget);
    expect(find.text('Housing'), findsOneWidget);
    expect(find.byKey(const Key('cat-rules')), findsOneWidget);
    // a fixed-cost category: only the plain sentence and Close
    await _open(t, 'housing');
    expect(find.byKey(const Key('cat-fixed-note')), findsOneWidget);
    expect(find.byKey(const Key('cat-action-budget')), findsNothing);
    expect(find.byKey(const Key('cat-action-delete')), findsNothing);
    await _tap(t, 'cat-sheet-close');
    expect(find.byKey(const Key('cat-sheet')), findsNothing);
  });

  testWidgets('add: a name and a group, a new id (ids never reused), one Undo', (t) async {
    final core = FakeCategoryCore();
    core.st['deleted'] = [
      {'id': 'user_1', 'label': 'old', 'reassigned_to': 'other'}
    ];
    final (_, changes) = await _pump(t, core: core);
    await _tap(t, 'cat-add');
    await _tap(t, 'cat-name-ok');
    expect(find.text('Type a name.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('cat-name')), 'groceries ');
    await _tap(t, 'cat-name-ok');
    expect(find.text('There is already a category with this name.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('cat-name')), 'Pets');
    await _tap(t, 'cat-group');
    await t.tap(find.text('Hobbies & fun').last);
    await t.pumpAndSettle();
    await _tap(t, 'cat-name-ok');
    expect(core.cats.last, {'id': 'user_2', 'label': 'Pets', 'parent': 'hobbies'});
    expect(find.text('Added Pets.'), findsOneWidget);
    expect(find.byKey(const ValueKey('cat_user_2')), findsOneWidget);
    expect(changes, isNotEmpty);
    await _tap(t, 'cat-undo');
    expect(core.cats.any((c) => c['id'] == 'user_2'), isFalse);
    expect(find.byKey(const ValueKey('cat_user_2')), findsNothing);
  });

  testWidgets('add refused by the core (the id is taken): a plain sentence, nothing added', (t) async {
    final core = FakeCategoryCore()..listDeleted = false;
    core.st['deleted'] = [
      {'id': 'user_1', 'label': 'old', 'reassigned_to': 'other'}
    ];
    await _pump(t, core: core);
    await _tap(t, 'cat-add');
    await t.enterText(find.byKey(const Key('cat-name')), 'Pets');
    await _tap(t, 'cat-name-ok');
    expect(find.text('This category could not be added. Please try again.'), findsOneWidget);
    expect(find.textContaining('reused'), findsNothing, reason: 'no raw core text');
    expect(core.cats.any((c) => c['label'] == 'Pets'), isFalse);
  });

  testWidgets('rename (ja): the label changes; Undo puts it back', (t) async {
    final (core, _) = await _pump(t, locale: const Locale('ja'));
    await _open(t, 'dining_out');
    await _tap(t, 'cat-action-rename');
    expect(t.widget<TextField>(find.byKey(const Key('cat-name'))).controller!.text, '外食費');
    await t.enterText(find.byKey(const Key('cat-name')), '外食');
    await _tap(t, 'cat-name-ok');
    expect(core.cats.firstWhere((c) => c['id'] == 'dining_out')['label'], '外食');
    expect(find.text('外食に変更しました。'), findsOneWidget);
    await _tap(t, 'cat-undo');
    expect(core.cats.firstWhere((c) => c['id'] == 'dining_out')['label'], '外食費');
    expect(find.text('外食費'), findsOneWidget);
  });

  testWidgets('delete: pick the target, the count shown before the one confirm, entries moved, one Undo restores', (t) async {
    final core = FakeCategoryCore(rows: _rows());
    core.st['budgets'] = [
      {'category': 'dining_out', 'monthly': 12000, 'from': '2027-01'}
    ];
    await _pump(t, core: core);
    await _open(t, 'dining_out');
    await _tap(t, 'cat-action-delete');
    expect(find.text('Delete Dining out?'), findsOneWidget);
    expect(find.text('3 entries will move to Other.'), findsOneWidget);
    await _tap(t, 'cat-delete-target');
    await t.tap(find.text('Groceries').last);
    await t.pumpAndSettle();
    expect(find.text('3 entries will move to Groceries.'), findsOneWidget);
    // counted with the existing query_entries op by category, no new core field
    expect(core.calls.where((c) => c['op'] == 'query_entries').single['filters'], {'category': 'dining_out'});
    await _tap(t, 'cat-delete-confirm');
    final ev = core.calls.whereType<Map<String, Object?>>().lastWhere((c) => c['source'] == 'category');
    expect(ev['op'], 'delete');
    expect(ev['category'], {'id': 'dining_out', 'reassign_to': 'food'});
    expect(core.rows.where((r) => r['category'] == 'food').length, 4);
    expect(core.cats.any((c) => c['id'] == 'dining_out'), isFalse);
    expect(core.budgetRecords, isEmpty);
    expect(find.text('Deleted Dining out. 3 entries moved.'), findsOneWidget);
    expect(find.byKey(const ValueKey('cat_dining_out')), findsNothing);
    await _tap(t, 'cat-undo');
    expect(core.rows.where((r) => r['category'] == 'dining_out').length, 3);
    expect(core.cats.any((c) => c['id'] == 'dining_out'), isTrue);
    expect(core.budgetRecords, [
      {'category': 'dining_out', 'monthly': 12000, 'from': '2027-01'}
    ]);
    expect(find.byKey(const ValueKey('cat_dining_out')), findsOneWidget);
  });

  testWidgets('delete: Cancel changes nothing', (t) async {
    final (core, _) = await _pump(t);
    await _open(t, 'food');
    await _tap(t, 'cat-action-delete');
    expect(find.text('1 entry will move to Other.'), findsOneWidget);
    await _tap(t, 'cat-delete-cancel');
    expect(core.cats.any((c) => c['id'] == 'food'), isTrue);
    expect(core.calls.where((c) => c['source'] == 'category'), isEmpty);
  });

  testWidgets('budgets: the link opens the Budgets screen, from this month on; Undo', (t) async {
    final (core, changes) = await _pump(t);
    await _open(t, 'hobbies');
    expect(find.byKey(const Key('cat-action-budget')), findsNothing);
    await _tap(t, 'cat-sheet-close');
    await t.ensureVisible(find.byKey(const Key('cat-budgets')));
    await t.pumpAndSettle();
    await _tap(t, 'cat-budgets');
    expect(find.text('From March 2027 on. Earlier months keep their budget.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('budgets-amount-hobbies')), '8000');
    await t.pumpAndSettle();
    await _tap(t, 'budgets-save');
    expect(core.budgetRecords, [
      {'category': 'hobbies', 'monthly': 8000, 'from': '2027-03'}
    ]);
    expect(changes, isNotEmpty);
    await _tap(t, 'budgets-undo');
    expect(core.budgetRecords, isEmpty);
  });

  for (final locale in const [Locale('en'), Locale('ja')]) {
    testWidgets('text x2.0 at 375 pt (${locale.languageCode}): the page, the sheets and the dialogs fit', (t) async {
      final core = FakeCategoryCore(rows: _rows());
      core.st['budgets'] = [
        {'category': 'food', 'monthly': 1234567, 'from': '2027-01'}
      ];
      await _pump(t, core: core, locale: locale, size: const Size(375, 667), scale: 2.0);
      await t.drag(find.byKey(const Key('cat-list')), const Offset(0, -2000));
      await t.pumpAndSettle();
      await t.drag(find.byKey(const Key('cat-list')), const Offset(0, 2000));
      await t.pumpAndSettle();
      await _open(t, 'food');
      await _tap(t, 'cat-sheet-close');
      await _open(t, 'dining_out');
      await _tap(t, 'cat-action-delete');
      expect(find.byKey(const Key('cat-delete-confirm')), findsOneWidget);
      await _tap(t, 'cat-delete-cancel');
      await _open(t, 'dining_out');
      await _tap(t, 'cat-action-rename');
      await _tap(t, 'cat-name-cancel');
      await _tap(t, 'cat-add');
      await _tap(t, 'cat-name-ok'); // the error line
      await _tap(t, 'cat-name-cancel');
      await _open(t, 'housing');
      await _tap(t, 'cat-sheet-close');
      expect(t.takeException(), isNull);
    });
  }
}
