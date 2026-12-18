// Review shots of the Budgets screen (owner order v9) for the coordinator (not committed goldens; the
// test/support/golden.dart pattern, as record_shots_test.dart): a 375 pt wide phone (375 x 812 at 3x), the app's
// light theme, real glyphs from the build machine's Noto Sans JP when present. Writes to CHOBO_BUDGETS_SHOTS
// (default build/budgets_shots):
//   budgets-screen-<lang>        the shared screen, some budgets typed (the live total, Clear, Save on)
//   budgets-screen-large-ja      the same at text x2.0
//   budgets-discard-<lang>       leaving with unsaved changes
//   budgets-group-other-<lang>   a budget already on the group 生活費 (e.g. imported): its "(other)" row
//   summary-budget-<lang>        Summary > Budget: "Edit budgets" at the top, the rows' chevrons, "— Set"
//   summary-empty-<lang>         Summary > Budget with no budgets (top), and -bottom: the sentence and "Set budgets"
//   settings-entry-<lang>        Settings > Categories section: Budgets above Categories
//   categories-link-<lang>       Settings > Categories: the link to the Budgets screen
// Synthetic categories and amounts only (test/support/fake_category_core.dart).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/screens/settings/budgets_page.dart';
import 'package:chobomaru/screens/settings/categories_page.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/summary/fakes.dart' as sumf;
import '../support/fake_category_core.dart';
import '../support/golden.dart';
import '../support/shell_fakes.dart';

const _phone = Size(375, 812);
final _clock = DateTime(2027, 3, 20, 10);
String get _out => Platform.environment['CHOBO_BUDGETS_SHOTS'] ?? 'build/budgets_shots';

List<Map<String, Object?>> _rows() => [
      {'row_id': 'r1', 'date': '2027-03-02', 'category': 'food', 'amount': 18400},
      {'row_id': 'r2', 'date': '2027-03-05', 'category': 'dining_out', 'amount': 9600},
      {'row_id': 'r3', 'date': '2027-03-08', 'category': 'hobbies', 'amount': 4200},
      {'row_id': 'r4', 'date': '2027-03-11', 'category': 'daily_goods', 'amount': 3100},
    ];

/// The fake core with a user-made group (生活費; in the en shots the user typed "Living": a group is not a default
/// category, so its name is shown as typed) with default categories moved under it.
FakeCategoryCore _core({bool budgets = true, String lang = 'ja'}) {
  final c = FakeCategoryCore(rows: _rows());
  c.st['categories'] = [
    {'id': 'living', 'label': lang == 'en' ? 'Living' : '生活費', 'parent': null},
    {'id': 'food', 'label': '食費', 'parent': 'living'},
    {'id': 'daily_goods', 'label': '日用雑貨', 'parent': 'living'},
    {'id': 'dining_out', 'label': '外食費', 'parent': null},
    {'id': 'hobbies', 'label': '趣味娯楽', 'parent': null},
    {'id': 'transport', 'label': '交通費', 'parent': null},
    {'id': 'other', 'label': 'その他', 'parent': null}, // the default name (shown as Other in en)
    {'id': 'fixed_costs', 'label': '固定費', 'parent': null},
    {'id': 'housing', 'label': '住居費', 'parent': 'fixed_costs'},
    {'id': 'utilities', 'label': '光熱費', 'parent': 'fixed_costs'},
  ];
  if (budgets) {
    c.st['budgets'] = [
      {'category': 'food', 'monthly': 30000, 'from': '2027-01'},
      {'category': 'dining_out', 'monthly': 8000, 'from': '2027-01'},
      {'category': 'daily_goods', 'monthly': 5000, 'from': '2027-01'},
    ];
  }
  return c;
}

Future<void> _shot(WidgetTester t, GlobalKey key, String name) async {
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 3);
    File('$_out/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
  });
}

Future<GlobalKey> _pump(WidgetTester t, Widget home, String lang, {double scale = 1.0}) async {
  t.platformDispatcher.textScaleFactorTestValue = scale;
  final key = GlobalKey();
  await t.pumpWidget(const SizedBox.shrink());
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: AppScope(services: sumf.FakeServices(), child: ChoboMaterialApp(locale: Locale(lang), home: home)),
  ));
  await t.pumpAndSettle();
  return key;
}

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, String id, String v) async {
  await t.enterText(find.byKey(ValueKey('budgets-amount-$id')), v);
  await t.pumpAndSettle();
  FocusManager.instance.primaryFocus?.unfocus();
  await t.pumpAndSettle();
}

void main() {
  setUp(() {
    WidgetsApp.debugAllowBannerOverride = false;
    summarySpecStore.current = null;
  });
  tearDown(() => WidgetsApp.debugAllowBannerOverride = true);

  for (final lang in ['ja', 'en']) {
    testWidgets('budgets shots ($lang)', (t) async {
      await loadGoldenFonts();
      t.view.physicalSize = _phone * 3;
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      Directory(_out).createSync(recursive: true);

      // Summary > Budget with budgets: the button and the rows' cue
      var core = _core(lang: lang);
      var k = await _pump(t, SummaryScreen(key: UniqueKey(), source: core, categoryStore: core.store, clock: () => _clock), lang);
      await _shot(t, k, 'summary-budget-$lang');

      // the shared screen, opened from there, some budgets typed
      await _tap(t, 'summary-budgets-edit');
      await _type(t, 'food', '32000');
      await _type(t, 'hobbies', '6000');
      await _shot(t, k, 'budgets-screen-$lang');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await _shot(t, k, 'budgets-discard-$lang');
      await _tap(t, 'budgets-discard');

      if (lang == 'ja') {
        core = _core(lang: lang);
        k = await _pump(
            t,
            Builder(
                builder: (ctx) => Scaffold(
                    body: Center(
                        child: TextButton(
                            key: const Key('open'),
                            onPressed: () => openBudgetsPage(ctx, store: core.store, month: _clock, onChanged: () {}, clock: () => _clock),
                            child: const Text('open'))))),
            lang,
            scale: 2.0);
        await _tap(t, 'open');
        expect(find.byType(BudgetsPage), findsOneWidget);
        await _type(t, 'food', '10000000');
        await _shot(t, k, 'budgets-screen-large-$lang');
        t.platformDispatcher.textScaleFactorTestValue = 1.0;
      }

      // a budget on the group itself
      core = _core(lang: lang);
      core.st['budgets'] = [...core.budgetRecords, {'category': 'living', 'monthly': 20000, 'from': '2027-01'}];
      k = await _pump(t, BudgetsPage(store: core.store, month: _clock, clock: () => _clock), lang);
      await _shot(t, k, 'budgets-group-other-$lang');

      // the empty state
      core = _core(budgets: false, lang: lang);
      k = await _pump(t, SummaryScreen(key: UniqueKey(), source: core, categoryStore: core.store, clock: () => _clock), lang);
      await _shot(t, k, 'summary-empty-$lang');
      await t.drag(find.byType(Scrollable).last, const Offset(0, -400));
      await t.pumpAndSettle();
      await _shot(t, k, 'summary-empty-bottom-$lang');

      // Settings: Budgets in the Categories section
      final f = FakeApp();
      core = _core(lang: lang);
      final key = GlobalKey();
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpWidget(RepaintBoundary(
        key: key,
        child: AppScope(services: f, child: ChoboMaterialApp(locale: Locale(lang), home: SettingsScreen(s: f, categoryStore: core.store))),
      ));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const ValueKey('budgets')), 200, scrollable: find.byType(Scrollable).first);
      await t.drag(find.byType(Scrollable).first, const Offset(0, 300));
      await t.pumpAndSettle();
      await _shot(t, key, 'settings-entry-$lang');

      // Settings > Categories: the link
      k = await _pump(t, CategoriesPage(store: core.store, clock: () => _clock), lang);
      await t.ensureVisible(find.byKey(const Key('cat-budgets')));
      await t.pumpAndSettle();
      await _shot(t, k, 'categories-link-$lang');
    });
  }
}
