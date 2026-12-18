// Step 4 (Summary as the 家計簿 tables), iOS simulator, no model (tools/s9summary-sim.sh). Synthetic only.
// Test seeding through the core (there is no budgets UI yet): budgets for food / dining_out / daily_goods
// (+ beauty, budget only), manual rows
// in 3 categories (food over budget) paid by cash and card, one JPY and one USD fixed item, both posted
// for this month (the USD one in USD: no rate). Then each Summary page is shown, screenshotted and its
// numbers are checked against the core's own period document; the fixed-cost form with the software
// keyboard and its Done bar.
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:convert';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/summary/blocks.dart' show percentText, shareTenths;
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/store/money.dart';
import 'package:chobomaru/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'onboarding_skip.dart';
import 'sim_common.dart';

const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_S9 $s');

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

  testWidgets('step 4 summary tables', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final m = AppModel();
    await m.readSettings();
    runApp(ChoboApp(model: m));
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

    log('FAILURES ${failures.length} $failures');
    expect(failures, isEmpty);
  });
}
