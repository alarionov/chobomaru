// v7 journey 11: a rule from one item ("Always file '<word>' as <category>?"), iOS simulator, real core and
// model (tools/v7-sim.sh j11). Synthetic receipts j11a / j11b (integration_test/assets/v7): the same item
// (マスキングテープ) at two invented shops.
//  1. j11a read; review: the item moved to another category -> the "Always file…" button (item_rule_0) ->
//     the confirm dialog (Cancel / Confirm) -> Confirm -> the rule is in the book (store op rules) -> Save.
//  2. j11b read: the classifier now files the item (and so the one-item receipt) under the new category:
//     its To review category, the review screen's item chip, and after Save the book row's category.
import 'dart:convert';

import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J11';

  testWidgets('journey 11: always file an item as another category', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j11');
    final src = ScriptedSource();
    final m = await startV7(t, src);
    await wipeAll(t, m);
    final book = BookStore.current!;
    final rulesBefore = await book.op({'op': 'rules'});
    final nRulesBefore = ((rulesBefore['rules'] as List?) ?? const []).length;

    // ---- 1. j11a: move the item, confirm the rule
    final a = (await pickAndRead(t, m, src, [await copyV7('j11a', 'j11a.jpg')])).single;
    check(a.status == 'accept' || a.status == 'ask', 'j11a read as a receipt (${a.status})');
    final main = m.categoryOf(a);
    final other = otherThan(main);
    log('j11a main=$main other=$other classifier_items=${a.classifierItems}');
    await shot(t, '01-j11a-to-review');
    await openReview(t, a);
    final n = itemIndex(t, 'テープ');
    final itemName = n < 0 ? '' : fieldText(t, 'item_name_$n');
    log('j11a item index=$n name="$itemName" items=${itemCount()}');
    check(n >= 0, 'j11a: the item マスキングテープ is on the review screen');
    final rowsBefore = (await liveRows()).length;
    // the offer is opt-in since v8 (Settings "Suggest a rule when I change an item's category", off by default;
    // v8_j22 checks the default): this journey is about the offer, so it turns the setting on. No wait for the chat
    // prefix: with the book isolate (p15e) the offer's core op never queues behind it (v8b j9/j11 app latency).
    if (!m.offerItemRules) await m.setOfferItemRules(true);
    log('offer_item_rules on: ${m.offerItemRules}');
    await moveItem(t, n < 0 ? 0 : n, other, keepEditor: true); // the offer is in the item's editor
    final k = 'item_rule_${n < 0 ? 0 : n}';
    await waitFor(t, () => has(k), 'the "Always file" offer', seconds: 30, must: false);
    final offer = has(k) ? find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join() : '';
    log('offer: "$offer"');
    check(has(k) && offer.startsWith("Always file '") && offer.endsWith('?'), 'item moved: "Always file \'<word>\' as <category>?" shown ($k)');
    check(offer.contains('テープ'), 'the offer names the item word');
    await shot(t, '02-j11a-always-file-offer');
    await tapKey(t, k, settleMs: 1500);
    check(has('rule_dialog') && has('rule_confirm') && has('rule_cancel'), 'the confirm dialog with Cancel / Confirm');
    log('rule dialog: ${dialogText()}');
    check((await liveRows()).length == rowsBefore, 'nothing written before Confirm');
    final rulesMid = ((await book.op({'op': 'rules'}))['rules'] as List?) ?? const [];
    check(rulesMid.length == nRulesBefore, 'no rule before Confirm');
    await shot(t, '03-j11a-rule-dialog');
    await tapKey(t, 'rule_confirm', settleMs: 2000);
    await waitFor(t, () => has('rule_saved') || has('rule_failed'), 'rule snackbar', seconds: 30, must: false);
    check(has('rule_saved'), 'Confirm: "From now on … is filed as …" snackbar');
    await shot(t, '04-j11a-rule-saved');
    final rules = (((await book.op({'op': 'rules'}))['rules'] as List?) ?? const []).cast<Map>();
    log('RULES ${jsonEncode(rules)}');
    final newRules = rules.where((r) => jsonEncode(r).contains(other) && jsonEncode(r).contains('テープ')).toList();
    check(rules.length == nRulesBefore + 1 && newRules.length == 1, 'the book has one new rule: テープ -> $other');
    check(!has(k), 'the offer is gone after Confirm');
    final s1 = await saveAndClose(t, '05-j11a-saved');
    check(s1.contains('Saved'), 'j11a saved');
    final rowsA = await rowsOfItem(a);
    log('j11a rows ${rowsText(rowsA)}');
    check(rowsA.length == 1 && rowsA.single['amount_jpy'] == 385, 'j11a: one ¥385 row in the book');

    // ---- 2. j11b: the same item at another shop lands in the new category
    final b = (await pickAndRead(t, m, src, [await copyV7('j11b', 'j11b.jpg')])).single;
    log('j11b category=${m.categoryOf(b)} classifier_items=${b.classifierItems}');
    check(b.classifierItems.contains(other), 'j11b: the classifier files the item under $other (the rule)');
    check(m.categoryOf(b) == other, 'j11b: the receipt\'s category is $other (got ${m.categoryOf(b)})');
    await shot(t, '06-j11b-to-review');
    await openReview(t, b);
    final nb = itemIndex(t, 'テープ');
    if (nb >= 0) await reveal(t, 'item_cat_$nb'); // the item's chip is in its editor
    final chip = nb < 0
        ? ''
        : find.descendant(of: find.byKey(ValueKey('item_cat_$nb')), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join();
    final label = defaultCategories.firstWhere((c) => c.$1 == other, orElse: () => (other, other)).$2;
    log('j11b item=$nb chip="$chip" label=$label');
    // the chip shows the category's display name in the app's language (en here: "Hobbies & fun", the same name
    // the offer used), not the book's Japanese label
    final shown = RegExp(r" as (.+)\?$").firstMatch(offer)?.group(1);
    check(nb >= 0 && (chip.contains(label) || (shown != null && chip.contains(shown))), 'j11b review: the item chip shows $label / ${shown ?? '?'}');
    await closeEditor(t);
    await shot(t, '07-j11b-review');
    final s2 = await saveAndClose(t, '08-j11b-saved');
    check(s2.contains('Saved'), 'j11b saved');
    final rowsB = await rowsOfItem(b);
    log('j11b rows ${rowsText(rowsB)}');
    check(rowsB.length == 1 && rowsB.single['category'] == other && rowsB.single['amount_jpy'] == 440,
        'j11b: the book row is ¥440 in $other');
    check((await liveRows()).length == 2, 'the book has exactly 2 rows');
    await showBookAndSummary(t, '09');
    endRun('j11');
    expect(failures, isEmpty);
  });
}
