// v9 Budgets + Categories journeys, iOS simulator, real core pass15g (tmp/v9-scripts/v9-sim.sh stage budgets).
// No model needed. Japanese UI. A synthetic book: a group 生活費 (id living) holding food and daily_goods, a few
// manual rows this month.
// Budgets (owner order v9): the three entries (Summary > Budget "予算設定", Settings > 予算, Settings > カテゴリ >
// 予算) open the SAME screen (BudgetsPage); Save sends ONE setup (one undo step) and the snack bar's Undo restores
// all; Clear stores `monthly: null` (no budget from this month, never 0); the rows have separators (Divider); the
// group is a header with its subtotal and its own row 生活費（その他） (budgets-amount-living).
// Categories: add (ペット), rename (ペット用品), delete with a target (other), Undo of the delete; checked through the
// core's `categories` op. Synthetic entries only.
import 'dart:convert';

import 'package:chobomaru/screens/settings/budgets_page.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'lazy_list.dart';
import 'rc3_common.dart';
import 'sim_common.dart';

String ym(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

Future<List<Map>> budgetsNow() async {
  final b = await BookStore.current!.rawOp({'op': 'budgets'});
  return [for (final x in (b is Map ? b['budgets'] : b) as List) (x as Map)];
}

Future<int> undoLen() async => (await BookStore.current!.rawOp({'op': 'undo_list'}) as List).length;

Future<List<Map>> catsNow() async => [for (final c in (await BookStore.current!.op({'op': 'categories'}))['categories'] as List) c as Map];

Future<void> typeAmount(WidgetTester t, String key, String text) async {
  if (find.byKey(ValueKey(key)).evaluate().isEmpty) await reveal(t, key);
  await t.tap(find.byKey(ValueKey(key)));
  await t.pump(const Duration(milliseconds: 300));
  await t.enterText(find.byKey(ValueKey(key)), text);
  await t.pump(const Duration(milliseconds: 500));
}

Future<bool> openSummaryBudgets(WidgetTester t) async {
  await tapKey(t, 'tab_summary', settleMs: 1500);
  for (var i = 0; i < 6 && !has('summary-budgets-edit') && !has('summary-budgets-set'); i++) {
    final segs = find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.byType(Text));
    if (i >= segs.evaluate().length) break;
    await tap(t, segs.at(i), settleMs: 1200);
  }
  final k = has('summary-budgets-edit') ? 'summary-budgets-edit' : (has('summary-budgets-set') ? 'summary-budgets-set' : null);
  log('SUMMARY entry key=$k');
  if (k == null) return false;
  await tapKey(t, k, settleMs: 1500);
  return true;
}

Future<void> leavePage(WidgetTester t) async {
  await backToRoot(t);
  if (has('budgets-discard')) await tapKey(t, 'budgets-discard', settleMs: 800);
  await backToRoot(t);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V9BUD';

  testWidgets('v9 budgets and categories', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final now = DateTime.now();
    final month = ym(now);
    final m = await startApp(t, locale: 'ja', month: month);
    final book = BookStore.current!;
    final at = isoLocal(now);

    // ---- the book: group 生活費 (living) over food and daily_goods, and a few rows this month
    final cdoc = await book.op({'op': 'categories'});
    final set = [
      for (final c in cdoc['categories'] as List)
        {'id': (c as Map)['id'], 'label': c['label'], 'parent': (c['id'] == 'food' || c['id'] == 'daily_goods') ? 'living' : c['parent']},
      {'id': 'living', 'label': '生活費', 'parent': null},
    ];
    log('setup group -> ${jsonEncode((await book.op({'op': 'setup', 'at': at, 'category_set': {'id': cdoc['category_set'], 'categories': set}}))['category_set'])}');
    var i = 0;
    for (final (cat, jpy) in [('food', 1280), ('daily_goods', 2200), ('living', 900), ('hobbies', 1500)]) {
      await book.apply({'event_id': 'bud-m${++i}', 'received': at, 'source': 'manual', 'rows': [
        {'date': '$month-0${i + 1}', 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': 'cash', 'store': '予算テスト店$i', 'claim': false, 'note': 'synthetic', 'status': 'posted'}
      ]});
    }
    m.bookChanged();
    await idle(t, 1000);

    // ---- three entries, one screen
    final opened = <String, bool>{};
    opened['summary'] = await openSummaryBudgets(t) && find.byType(BudgetsPage).evaluate().isNotEmpty;
    await shot(t, '01-from-summary');
    await leavePage(t);
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'budgets', settleMs: 1500);
    opened['settings'] = find.byType(BudgetsPage).evaluate().isNotEmpty;
    await shot(t, '02-from-settings');
    await leavePage(t);
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'categories', settleMs: 1500);
    await tapKey(t, 'cat-budgets', settleMs: 1500);
    opened['categories'] = find.byType(BudgetsPage).evaluate().isNotEmpty;
    await shot(t, '03-from-categories');
    log('ENTRIES ${jsonEncode(opened)}');
    check(opened.values.every((v) => v), 'Summary, Settings > 予算 and Settings > カテゴリ > 予算 open the same Budgets screen');

    // ---- the screen: group header, 生活費（その他）, separators, fixed costs not listed
    await waitFor(t, () => has('budgets-list'), 'budgets list', seconds: 30);
    if (!has('budgets-group-living')) await reveal(t, 'budgets-group-living'); // the list builds lazily: scroll to it
    check(has('budgets-group-living') && has('budgets-subtotal-living'), 'the group 生活費 is a header with its subtotal');
    await shot(t, '04a-group');
    final otherRow = find.textContaining('生活費（その他）').evaluate().isNotEmpty;
    if (!otherRow) await reveal(t, 'budgets-amount-living');
    check(find.textContaining('生活費（その他）').evaluate().isNotEmpty && find.byKey(const ValueKey('budgets-amount-living')).evaluate().isNotEmpty,
        'the group\'s own row 生活費（その他） with its field');
    final dividers = find.descendant(of: find.byKey(const Key('budgets-list')), matching: find.byType(Divider)).evaluate().length;
    log('SEPARATORS dividers=$dividers');
    check(dividers > 0, 'the rows have separators ($dividers)');
    check(!has('budgets-amount-housing'), 'fixed-cost categories are not listed');
    await shot(t, '04-screen');

    // ---- Save: one setup, one undo step
    final u0 = await undoLen();
    await typeAmount(t, 'budgets-amount-food', '30000');
    await typeAmount(t, 'budgets-amount-living', '5000');
    final total = t.widget<Text>(find.byKey(const Key('budgets-total'))).data;
    log('TOTAL after typing: $total');
    check('$total'.contains('35,000') || '$total'.contains('35000'), 'the total follows the typing ($total)');
    await shot(t, '05-typed');
    await tapKey(t, 'budgets-save', settleMs: 2500);
    final b1 = await budgetsNow();
    final u1 = await undoLen();
    log('SAVE budgets=${jsonEncode(b1)} undo $u0 -> $u1');
    check(b1.any((b) => b['category'] == 'food' && b['monthly'] == 30000 && b['from'] == month) &&
        b1.any((b) => b['category'] == 'living' && b['monthly'] == 5000 && b['from'] == month), 'Save stored food 30000 and 生活費（その他） 5000 from $month');
    check(u1 == u0 + 1, 'one undo step for the Save ($u0 -> $u1)');
    await shot(t, '06-saved-snackbar');
    final undoShown = has('budgets-undo');
    check(undoShown, 'the snack bar offers Undo');
    if (undoShown) {
      await tapKey(t, 'budgets-undo', settleMs: 2500);
      final b2 = await budgetsNow();
      log('UNDO budgets=${jsonEncode(b2)}');
      check(!b2.any((b) => b['category'] == 'food' && b['monthly'] == 30000) && !b2.any((b) => b['category'] == 'living'), 'Undo restores all (both budgets gone)');
    }
    await backToRoot(t);

    // ---- Clear: monthly null
    await book.op({'op': 'setup', 'at': at, 'budgets': [{'category': 'hobbies', 'monthly': 8000, 'from': month}]});
    m.bookChanged();
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'budgets', settleMs: 1500);
    await waitFor(t, () => has('budgets-list'), 'budgets list', seconds: 30);
    if (!has('budgets-clear-hobbies')) await reveal(t, 'budgets-clear-hobbies');
    await tapKey(t, 'budgets-clear-hobbies', settleMs: 800);
    await shot(t, '07-cleared');
    await tapKey(t, 'budgets-save', settleMs: 2500);
    final b3 = await budgetsNow();
    final hob = [for (final b in b3) if (b['category'] == 'hobbies' && b['from'] == month) b];
    log('CLEAR hobbies=${jsonEncode(hob)}');
    check(hob.isNotEmpty && hob.every((b) => b['monthly'] == null), 'Clear stores monthly: null (not 0) from $month');
    final doc = await monthDoc(month);
    final hv = ((doc['variable_by_category'] as Map?)?['hobbies'] as Map?)?['budget'];
    check(hv == null, 'the Summary shows no hobbies budget this month (budget $hv)');
    await backToRoot(t);

    // ---- Categories: add, rename, delete with a target, undo
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'categories', settleMs: 1500);
    await tapKey(t, 'cat-add', settleMs: 1200);
    await t.enterText(find.byKey(const Key('cat-name')), 'ペット');
    await t.pump(const Duration(milliseconds: 400));
    await shot(t, '08-cat-add');
    await tapKey(t, 'cat-name-ok', settleMs: 2000);
    var cats = await catsNow();
    final pet = cats.where((c) => c['label'] == 'ペット').firstOrNull;
    log('CAT added ${jsonEncode(pet)}');
    check(pet != null, 'add: ペット is in the book');
    if (pet != null) {
      final id = '${pet['id']}';
      await tapKey(t, 'cat_$id', settleMs: 1200);
      await tapKey(t, 'cat-action-rename', settleMs: 1200);
      await t.enterText(find.byKey(const Key('cat-name')), 'ペット用品');
      await t.pump(const Duration(milliseconds: 400));
      await tapKey(t, 'cat-name-ok', settleMs: 2000);
      cats = await catsNow();
      check(cats.any((c) => c['id'] == id && c['label'] == 'ペット用品'), 'rename: ペット用品');
      await shot(t, '09-cat-renamed');
      await tapKey(t, 'cat_$id', settleMs: 1200);
      await tapKey(t, 'cat-action-delete', settleMs: 1500);
      await shot(t, '10-cat-delete-dialog');
      await tapKey(t, 'cat-delete-confirm', settleMs: 2500);
      cats = await catsNow();
      check(!cats.any((c) => c['id'] == id), 'delete: ペット用品 gone');
      final undoCat = has('cat-undo');
      log('CAT delete undo offered=$undoCat');
      if (undoCat) {
        await tapKey(t, 'cat-undo', settleMs: 2500);
        cats = await catsNow();
        check(cats.any((c) => c['id'] == id), 'Undo brings ペット用品 back');
      }
      await shot(t, '11-cat-after-undo');
    }
    await backToRoot(t);
    endRun('budgets');
    expect(failures, isEmpty);
  });
}
