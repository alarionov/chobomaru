// Release checklist: the Summary pages check, rerun of s9summary_sim_test.dart on the core_pass12 build
// (tools/rc3-sim.sh). Everything s9 checks, plus (pass12):
//  - the variable-only やりくり費合計 / "Variable total" row of the Budget table: variable_budget /
//    variable_actual / variable_remaining in that row, fixed rows left out (checked against the seed), in
//    English and in Japanese;
//  - fixed-cost categories offered only in the fixed-cost form, never in the receipt or item pickers (scan list
//    chip, review category, item category); the receipt is synth1 read by the model with the student add-on.
// Original header (s9):
// Step 4 (Summary as the 家計簿 tables), iOS simulator. Synthetic only.
// Test seeding through the core (there is no budgets UI yet): budgets for food / dining_out / daily_goods
// (+ beauty, budget only), manual rows
// in 3 categories (food over budget) paid by cash and card, one JPY and one USD fixed item, both posted
// for this month (the USD one in USD: no rate). Then each Summary page is shown, screenshotted and its
// numbers are checked against the core's own period document; the fixed-cost form with the software
// keyboard and its Done bar.
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/screens/summary/blocks.dart' show percentText, shareTenths;
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/store/money.dart';
import 'package:chobomaru/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);
const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');

class ScriptedSource implements ImageSource {
  final next = <String>[];
  @override
  Future<List<String>> capture() async => next.isEmpty ? const [] : [next.removeAt(0)];
  @override
  Future<List<String>> choose() async {
    final all = [...next];
    next.clear();
    return all;
  }
}

/// The ids of every pick_cat_* row of the open picker sheet, scrolled to its end (the list is lazy).
Future<Set<String>> pickerIds(WidgetTester t) async {
  final ids = <String>{};
  Set<String> now() => {
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('pick_cat_')).evaluate())
          (e.widget.key as ValueKey<String>).value.substring(9)
      };
  for (var i = 0; i < 20; i++) {
    final n = ids.length;
    ids.addAll(now());
    if (i > 0 && ids.length == n) break;
    await t.drag(find.byType(ListView).last, const Offset(0, -250));
    await idle(t, 400);
  }
  return ids;
}

List<String> dropdownValues(WidgetTester t, String key) => [
      for (final i in t.widget<DropdownButton<String>>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(DropdownButton<String>))).items ?? const <DropdownMenuItem<String>>[])
        '${i.value}'
    ];

// ignore: avoid_print
void log(String s) => print('CHOBO_RC3S $s');

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 300, bool must = true}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      if (must) fail('timeout waiting for $what');
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump();
  }
  return true;
}

Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 500);
  // ignore: avoid_print
  print('CHOBO_SHOT $name');
  await idle(t, holdSec * 1000);
}

Future<void> tap(WidgetTester t, Finder f, {int settleMs = 800}) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
  await idle(t, settleMs);
}

Future<void> backToTabs(WidgetTester t) async {
  for (var i = 0; i < 6 && find.byType(BackButton).evaluate().isNotEmpty; i++) {
    await tap(t, find.byType(BackButton));
  }
  await dismissDialogs(t);
}

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

Future<void> dismissDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
    final ok = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
    if (ok.evaluate().isEmpty) break;
    await tap(t, ok.last);
  }
}

final failures = <String>[];

/// Every [texts] must be on screen (in the visible page); logs each check.
void expectShown(String page, Iterable<String> texts) {
  for (final s in texts) {
    final n = find.text(s).evaluate().length;
    log('CHECK $page "$s" -> ${n > 0 ? 'ok' : 'MISSING'}');
    if (n == 0) failures.add('$page: $s');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('rc3 summary pages (s9 on core_pass12)', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    // the model + student add-on, pushed by the host (owner's path), for the receipt pickers at the end
    final docs = await getApplicationDocumentsDirectory();
    final pushed = File('${docs.path}/rc3-push-summary.txt');
    // ignore: avoid_print
    print('CHOBO_PUSH summary model_adapter');
    await waitFor(t, () => pushed.existsSync(), 'host push', seconds: 900);
    log('host push: ${pushed.readAsStringSync().trim()}');
    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => !m.bookOpening && m.root != null && m.book != null, 'init + book', seconds: 300);
    await skipOnboarding(t);
    await idle(t, 1500);
    await dismissDialogs(t);
    final book = m.book!;
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    String day(int d) => '$month-${d.toString().padLeft(2, '0')}';
    final at = isoLocal(now);

    // ---- seed (synthetic; budgets through setup: there is no budgets UI in this step)
    final pms = [for (final p in await book.paymentMethods()) p['id']];
    log('payment methods $pms');
    await book.op({
      'op': 'setup',
      'budgets': [
        {'category': 'food', 'monthly': 30000, 'from': month},
        {'category': 'dining_out', 'monthly': 10000, 'from': month},
        {'category': 'daily_goods', 'monthly': 5000, 'from': month},
        {'category': 'beauty', 'monthly': 3000, 'from': month},
      ],
      'at': at,
    });
    final fi = await book.op({'op': 'fixed_items'});
    log('fixed_items before ${jsonEncode(fi)}');
    await book.op({
      'op': 'setup',
      'fixed_items': [
        {'id': 'fixed-1', 'label': '電気代', 'category': 'utilities', 'payment_method': 'card', 'day': 5, 'currency': 'JPY', 'amount': 9000, 'from': month},
        {'id': 'fixed-2', 'label': 'Rent', 'category': 'housing', 'payment_method': 'card', 'day': 1, 'currency': 'USD', 'amount_foreign': 1800.5, 'from': month},
      ],
      'at': at,
    });
    log('fixed_items after ${jsonEncode(await book.op({'op': 'fixed_items'}))}');
    var n = 0;
    Future<void> manual(int d, String cat, int amount, String pm, String shop) async {
      final r = await book.apply({
        'event_id': 's9-manual-${++n}',
        'received': at,
        'source': 'manual',
        'rows': [
          {'date': day(d), 'category': cat, 'currency': 'JPY', 'amount_jpy': amount, 'payment_method': pm, 'store': shop, 'claim': false, 'note': '', 'status': 'posted'}
        ],
      });
      log('manual $cat $amount $pm -> ${r['outcome']}');
    }

    await manual(1, 'food', 20000, 'cash', 'スーパーA');
    await manual(2, 'food', 12000, 'card', 'スーパーB');
    await manual(2, 'dining_out', 8000, 'card', '食堂C');
    await manual(3, 'daily_goods', 1500, 'cash', '薬局D');
    for (final id in ['fixed-1', 'fixed-2']) {
      final r = await book.apply({'event_id': 's9-$id-$month', 'received': at, 'source': 'fixed', 'fixed_item': id, 'month': month});
      log('fixed post $id -> ${r['outcome']}');
    }
    m.bookChanged();
    final doc = await book.month(DateTime(now.year, now.month, 1));
    log('PERIOD ${jsonEncode(doc)}');
    log('budgets op ${jsonEncode(await book.op({'op': 'budgets'}).catchError((Object e) => {'error': '$e'}))}');

    // ---- Summary
    await tap(t, find.byKey(const ValueKey('tab_summary')), settleMs: 2000);
    final l = AppLocalizations.of(t.element(find.byKey(const Key('summary-pages'))))!;
    Future<void> page(String label) => tap(t, find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(label)), settleMs: 1500);

    // Budget
    await page(l.summaryPageBudget);
    final cats = (doc['variable_by_category'] as Map).cast<String, Map>();
    log('variable_by_category has beauty (budget, no spending): ${cats.containsKey('beauty')}');
    expectShown('budget', [
      for (final e in cats.values) ...[
        if (e['budget'] != null) yen(e['budget'] as num),
        if ((e['actual'] as num) != 0 || e['budget'] != null) yen(e['actual'] as num),
        if (e['remaining'] != null) yen(e['remaining'] as num),
      ],
      yen(doc['variable_budget'] as num),
      yen(doc['variable_actual'] as num),
      yen(doc['variable_remaining'] as num),
      yen(doc['budget_all'] as num),
      yen(doc['actual_all'] as num),
      if (otherCurrenciesText(doc) != null) l.bookNotConverted(otherCurrenciesText(doc)!),
    ]);
    // pass12: the variable-only total row (やりくり費合計), and fixed rows left out of it
    Future<void> variableRow(String label, String lang) async {
      final texts = find
          .descendant(of: find.byKey(const ValueKey('table-variable')), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data ?? '')
          .toList();
      final i = texts.indexOf(label);
      final row = i < 0 ? const <String>[] : texts.sublist(i, (i + 4).clamp(0, texts.length));
      final want = [label, yen(doc['variable_budget'] as num), yen(doc['variable_actual'] as num), yen(doc['variable_remaining'] as num)];
      log('VARIABLE_ROW $lang ${jsonEncode(row)} want ${jsonEncode(want)}');
      if (jsonEncode(row) != jsonEncode(want)) failures.add('variable total row ($lang): ${jsonEncode(row)} != ${jsonEncode(want)}');
    }

    await variableRow(l.summaryLabelVariableTotal, 'en');
    final seededVariable = 20000 + 12000 + 8000 + 1500;
    final checks = <String, bool>{
      'variable_actual = the seeded non-fixed rows (41,500)': doc['variable_actual'] == seededVariable,
      'variable_budget = budget_total (48,000)': doc['variable_budget'] == doc['budget_total'] && doc['variable_budget'] == 48000,
      'variable_remaining = budget - actual (6,500)': doc['variable_remaining'] == 48000 - seededVariable,
      'total = variable_actual + JPY fixed (50,500)': doc['total'] == seededVariable + 9000,
      'fixed row not in variable_by_category (utilities)': !cats.containsKey('utilities'),
    };
    for (final e in checks.entries) {
      log('CHECK variable ${e.key} -> ${e.value ? 'ok' : 'MISSING'}');
      if (!e.value) failures.add('variable: ${e.key}');
    }
    final over = find.byKey(const ValueKey('over')).evaluate().length;
    log('over-budget cells (red) $over, over_categories ${doc['over_categories']}');
    await shot(t, '01-budget');

    // Fixed
    await page(l.summaryPageFixed);
    final fixed = (doc['fixed'] as Map);
    expectShown('fixed', [
      for (final i in (fixed['items'] as List).cast<Map>())
        if (i['currency'] == 'JPY') ...[i['label'] as String, yen(i['budget'] as num), yen(i['actual'] as num)],
      yen(fixed['total_budget'] as num),
      yen(fixed['total_actual'] as num),
      for (final b in (doc['foreign'] as List).cast<Map>()) ...[
        b['currency'] as String,
        foreignAmount(b['budget_original'] as num, b['currency'] as String),
        foreignAmount(b['actual_original'] as num, b['currency'] as String),
        for (final i in (b['items'] as List).cast<Map>()) i['label'] as String,
      ],
    ]);
    await shot(t, '02-fixed');

    // Payment
    await page(l.summaryPagePayment);
    final pm = (doc['by_payment_method'] as Map).cast<String, num>();
    expectShown('payment', [for (final v in pm.values) if (v != 0) yen(v), yen(doc['total'] as num)]);
    await shot(t, '03-payment');

    // Charts
    await page(l.summaryPageCharts);
    final all = (doc['by_category'] as Map).cast<String, Map>(); // the donut: every source
    final spent = [for (final e in all.values) if ((e['actual'] as num) > 0) e['actual'] as num];
    final whole = spent.fold<num>(0, (a, b) => a + b);
    expectShown('charts', [for (final v in spent) percentText(shareTenths(v, whole))]);
    await shot(t, '04-charts');

    // The fixed-cost form: software keyboard and its Done bar on the amount field
    await page(l.summaryPageFixed);
    await tap(t, find.byKey(const Key('summary-fixed-add')), settleMs: 1500);
    await tap(t, find.byKey(const Key('fixed-amount')), settleMs: 300);
    await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard', seconds: 20, must: false);
    await idle(t, 800);
    log('KEYBOARD inset=${keyboardInset(t).toStringAsFixed(0)} bar=${find.byKey(const ValueKey('keyboard_bar')).evaluate().isNotEmpty}');
    if (keyboardInset(t) == 0) failures.add('fixed form: software keyboard did not come up');
    final allCats = ((await book.op({'op': 'categories'}))['categories'] as List).cast<Map>();
    final fixedIds = {for (final c in allCats) if (c['fixed'] == true) '${c['id']}'};
    log('CATEGORIES fixed=$fixedIds variable=${[for (final c in allCats) if (c['fixed'] != true) c['id']]}');
    if (fixedIds.isEmpty) failures.add('no fixed-cost categories in the book (pass12 default set)');
    final formCats = dropdownValues(t, 'fixed-category');
    log('PICKER fixed-form ${jsonEncode(formCats)}');
    if (!(formCats.isNotEmpty && formCats.every(fixedIds.contains) && fixedIds.every(formCats.contains))) {
      failures.add('fixed-cost form offers exactly the fixed-cost categories: $formCats vs $fixedIds');
    }
    await shot(t, '05-fixed-form-keyboard');
    if (find.byKey(const ValueKey('keyboard_done')).evaluate().isNotEmpty) {
      await tap(t, find.byKey(const ValueKey('keyboard_done')), settleMs: 300);
      await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down', seconds: 20, must: false);
    }
    log('KEYBOARD after Done inset=${keyboardInset(t)}');
    await tap(t, find.byType(BackButton), settleMs: 800);

    // The list: edit / delete buttons; deleting a posted item is refused (in_use)
    await tap(t, find.byKey(const Key('summary-fixed-manage')), settleMs: 1500);
    await shot(t, '06-fixed-list');
    await tap(t, find.byKey(const ValueKey('fixed-delete-fixed-1')), settleMs: 800);
    await tap(t, find.byKey(const Key('fixed-delete-confirm')), settleMs: 1500);
    final inUse = find.byKey(const Key('fixed-in-use')).evaluate().isNotEmpty;
    log('delete posted fixed-1: in_use message shown=$inUse');
    if (!inUse) failures.add('in_use message');
    await shot(t, '07-fixed-in-use');
    await dismissDialogs(t);
    final fb = find.descendant(of: find.byKey(const Key('fixed-in-use')), matching: find.byType(FilledButton));
    if (fb.evaluate().isNotEmpty) await tap(t, fb);

    // The Budget page in Japanese: the やりくり費合計 row
    await m.setPref('locale', 'ja');
    await idle(t, 1500);
    await backToTabs(t);
    await tap(t, find.byKey(const ValueKey('tab_summary')), settleMs: 2000);
    final lj = AppLocalizations.of(t.element(find.byKey(const Key('summary-pages'))))!;
    await tap(t, find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(lj.summaryPageBudget)), settleMs: 1500);
    await variableRow(lj.summaryLabelVariableTotal, 'ja');
    // the copy is plain 合計 since the Summary rework (app_ja.arb; en "Total")
    if (lj.summaryLabelVariableTotal != '合計') failures.add('ja label: ${lj.summaryLabelVariableTotal}');
    await shot(t, '08-budget-ja');
    await m.setPref('locale', 'en');
    await idle(t, 1500);

    // Receipt and item pickers: never a fixed-cost category (synth1 read by the model)
    await waitFor(t, () => (m.modelLoaded && !m.modelLoading) || m.loadInfo.contains('fail'), 'model load', seconds: 1200);
    log('LOAD ${m.loadInfo.split('\n').first} adapter=${m.adapterInfo} format=${m.extractFormat}');
    final tmp = Directory('${(await getTemporaryDirectory()).path}/rc3s')..createSync(recursive: true);
    src.next.add(File('$imagesDir/synth1.jpg').copySync('${tmp.path}/synth1.jpg').path);
    await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 800);
    await tap(t, find.byKey(const ValueKey('pick')), settleMs: 1500);
    await waitFor(t, () => m.items.isNotEmpty && m.items.every((i) => i.finished) && !m.busy, 'synth1 read', seconds: 1200);
    final it = m.items.first;
    log('SYNTH1 ${it.status} format=${it.format} items=${((it.result?['receipt'] as Map?)?['items'] as List?)?.length}');
    final choices = [for (final (id, _) in m.categoryChoices) id];
    log('PICKER categoryChoices ${jsonEncode(choices)}');
    if (choices.isEmpty || choices.any(fixedIds.contains)) failures.add('receipt category choices include a fixed-cost category: $choices');
    await tap(t, find.byKey(ValueKey('cat_${it.imagePath}')), settleMs: 1200);
    final chipIds = await pickerIds(t);
    log('PICKER scan-chip ${jsonEncode(chipIds.toList())}');
    await shot(t, '09-picker-scan-chip');
    if (chipIds.isEmpty || chipIds.any(fixedIds.contains)) failures.add('scan list category picker offers a fixed-cost category: $chipIds');
    await t.tapAt(const Offset(30, 80));
    await idle(t, 1000);
    await tap(t, find.byKey(ValueKey('item_${it.imagePath}')), settleMs: 1500);
    await tap(t, find.byKey(const ValueKey('category')), settleMs: 1200); // the receipt category chip opens its editor with a card per category
    final reviewCats = [
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('cat_choice_')).evaluate())
        (e.widget.key as ValueKey<String>).value.substring(11)
    ];
    await closeEditor(t);
    log('PICKER review-category ${jsonEncode(reviewCats)}');
    if (reviewCats.isEmpty || reviewCats.any(fixedIds.contains)) failures.add('review category offers a fixed-cost category: $reviewCats');
    FocusManager.instance.primaryFocus?.unfocus();
    await reveal(t, 'item_cat_0'); // opens the first item's editor
    await tap(t, find.byKey(const ValueKey('item_cat_0')), settleMs: 1200);
    final itemIds = await pickerIds(t);
    log('PICKER item-category ${jsonEncode(itemIds.toList())}');
    await shot(t, '10-picker-item');
    if (itemIds.isEmpty || itemIds.any(fixedIds.contains)) failures.add('item category picker offers a fixed-cost category: $itemIds');
    await t.tapAt(const Offset(30, 80));
    await idle(t, 1000);
    await backToTabs(t);

    log('FAILURES ${failures.length} $failures');
    expect(failures, isEmpty);
  });
}
