// "This item -> that category next time" on the review screen: the action appears only after an item is
// moved away from the classifier's category (one at a time), Cancel writes nothing, Confirm writes exactly
// one rule event (past purchases off by default; shop only when ticked), valid:false is said plainly, and
// fixed-cost categories are never offered. All of it only with Settings "Suggest a rule when I change an item's
// category" on; it is off by default, and then moving an item proposes nothing.
import 'package:chobomaru/app/app_model.dart' show Processed;
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/record_nav.dart' show closeEditor;

import '../book/book_fakes.dart' show FakeServices;

class _Services extends FakeServices {
  _Services(this.offer);
  final bool offer;
  @override
  bool get offerItemRules => offer;
}

class _Book implements LedgerApi {
  _Book({this.valid = true});
  final bool valid;
  bool nothingChanges = false;
  final events = <Map<String, Object?>>[]; // written events (dry runs left out)
  final ops = <Map<String, Object?>>[];

  List<Map<String, Object?>> get ruleEvents => [for (final e in events) if (e['source'] == 'rule' || e['source'] == 'category') e];
  List<Map<String, Object?>> get proposals => [for (final o in ops) if (o['op'] == 'propose_item_rule') o];

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    if ((e['options'] as Map?)?['dry_run'] == true) {
      return {
        'allocation': {'mode': 'inclusive', 'parts': [], 'main_category': 'food', 'unallocated': 0}
      };
    }
    events.add(e);
    if (e['op'] == 'apply_to_past') {
      // core pass15c: would_change is exactly what moved; would_skip / skipped what stayed
      return {
        'would_change': [{'row_id': 'r1'}, {'row_id': 'r2'}],
        'would_skip': {'user': 1, 'import': 0, 'migrated': 0, 'split_receipts': 0},
        'skipped': {'user': 1, 'migrated': 0, 'import': 0},
        'skipped_user': 1,
      };
    }
    return {'event_id': e['event_id'], 'outcome': 'added', 'decisions_needed': []};
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};

  Future<Object?> op(Map<String, Object?> o) async {
    ops.add(o);
    switch (o['op']) {
      case 'categories':
        return {
          'categories': [
            for (final (id, label) in defaultCategories) {'id': id, 'label': label},
            {'id': 'housing', 'label': '住居費', 'fixed': true},
            {'id': 'utilities', 'label': '光熱費', 'fixed': true},
          ]
        };
      case 'propose_item_rule':
        final shop = o['shop'];
        return {
          'valid': valid,
          'problems': valid ? [] : ['the word is too short to match safely'],
          'rule': {
            'rule_id': 'u-1', 'origin': 'review', 'category': o['category'], 'store': ?shop,
            // the record's fields the app builds its sentence from (core propose_rule)
            'conditions': {'item_word': 'プリン', 'shop': ?shop},
            'action': {'category': o['category']},
          },
          'explanation': 'Items with "プリン"${shop == null ? '' : ' at $shop'} go to 嗜好品.',
          'would_change': nothingChanges ? [] : (shop == null ? [{'row_id': 'r1'}, {'row_id': 'r2'}] : [{'row_id': 'r1'}]),
          'would_skip': shop == null ? {'user': 1, 'import': 0, 'migrated': 0, 'split_receipts': 1} : {'user': 0, 'import': 0, 'migrated': 0, 'split_receipts': 0},
          'needs_category': null,
          'item_label': o['item_label'],
          'item_word': 'プリン',
        };
    }
    throw StateError('op ${o['op']}');
  }
}

Processed _item() => Processed('/nonexistent/r.jpg')
  ..ocr = {
    'lines': [
      {'text': 'テスト商店'},
      {'text': '合計 ¥500'},
    ]
  }
  ..classifierItems = const ['food', 'food']
  ..result = {
    'decision': 'accept',
    'date_iso': '2026-05-11',
    'receipt': {
      'merchant': 'テスト商店',
      'total': 500,
      'items': [
        {'name': 'ﾌﾟﾘﾝ 3P', 'amount': 300, 'tax_rate': 8},
        {'name': '牛乳 1000ml', 'amount': 200, 'tax_rate': 8},
      ],
    },
  };

Future<void> _open(WidgetTester t, _Book book, {bool offer = true}) async {
  t.view.physicalSize = const Size(1200, 4800);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  final cats = await ReceiptStore(ledger: book, op: book.op).categories();
  final it = _item()..category = 'food';
  await t.pumpWidget(ChoboMaterialApp(
      locale: const Locale('en'),
      home: AppScope(
          services: _Services(offer),
          child: CorrectionPage(item: it, ledger: book, storeOp: book.op, categories: cats, writeFinal: (_, _) async {}))));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

/// Moves [item] to [to] in its editor (opened from the record; the rule offer sits in that editor).
Future<void> _move(WidgetTester t, int item, String to) async {
  if (find.byKey(ValueKey('item_cat_$item')).evaluate().isEmpty) {
    await closeEditor(t);
    await _tap(t, 'item_row_$item');
  }
  await _tap(t, 'item_cat_$item');
  await _tap(t, 'pick_cat_$to');
}

void main() {
  testWidgets('the setting off (the default): an item moved proposes nothing, no action is shown', (t) async {
    final book = _Book();
    await _open(t, book, offer: false);
    await _move(t, 0, 'treats');
    await _move(t, 1, 'daily_goods');
    expect(find.byKey(const ValueKey('item_rule_0')), findsNothing);
    expect(find.byKey(const ValueKey('item_rule_1')), findsNothing);
    expect(book.proposals, isEmpty, reason: 'not even asked of the core');
    expect(FakeServices().offerItemRules, isFalse, reason: 'off by default');
  });

  testWidgets('the action appears only after an item is moved away from the suggestion, one at a time', (t) async {
    final book = _Book();
    await _open(t, book);
    expect(find.byKey(const ValueKey('item_rule_0')), findsNothing);
    await _move(t, 0, 'food'); // the classifier's own category: nothing to learn
    expect(find.byKey(const ValueKey('item_rule_0')), findsNothing);
    await _move(t, 0, 'treats');
    expect(find.byKey(const ValueKey('item_rule_0')), findsOneWidget);
    expect(find.text("Always file 'プリン' as Treats & snacks?"), findsOneWidget); // 嗜好品 in en
    // the next item changed takes the place of the first: at most one action on the screen
    await _move(t, 1, 'daily_goods');
    expect(find.byKey(const ValueKey('item_rule_0')), findsNothing);
    expect(find.byKey(const ValueKey('item_rule_1')), findsOneWidget);
    // moved back to the suggestion: the action goes
    await _move(t, 1, 'food');
    expect(find.byKey(const ValueKey('item_rule_1')), findsNothing);
    expect(book.ruleEvents, isEmpty); // proposing writes nothing
  });

  testWidgets('Cancel writes nothing', (t) async {
    final book = _Book();
    await _open(t, book);
    await _move(t, 0, 'treats');
    await _tap(t, 'item_rule_0');
    expect(find.byKey(const ValueKey('rule_dialog')), findsOneWidget);
    // the app's sentence from the rule's fields; the core's explanation text is never shown
    expect(find.text('item name contains “プリン” → Treats & snacks (from now on)'), findsOneWidget);
    expect(find.textContaining('go to 嗜好品'), findsNothing);
    expect(find.text('Also change 2 past purchases'), findsOneWidget, reason: 'pass15c: the exact number');
    expect(find.text('1 purchase you filed yourself stays as it is.'), findsOneWidget);
    expect(find.text('1 receipt split across categories stays as it is.'), findsOneWidget);
    expect(find.textContaining('imported'), findsNothing, reason: 'a kind with 0 is not said');
    await _tap(t, 'rule_past'); // even ticked, Cancel writes nothing
    expect(find.text('item name contains “プリン” → Treats & snacks (from now on, and past purchases)'), findsOneWidget);
    await _tap(t, 'rule_cancel');
    expect(find.byKey(const ValueKey('rule_dialog')), findsNothing);
    expect(book.events, isEmpty);
    expect(find.byKey(const ValueKey('item_rule_0')), findsOneWidget); // still offered
  });

  testWidgets('Confirm writes exactly one rule event; past purchases and the shop are off by default', (t) async {
    final book = _Book();
    await _open(t, book);
    await _move(t, 0, 'treats');
    await _tap(t, 'item_rule_0');
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('rule_past'))).value, isFalse);
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('rule_only_shop'))).value, isFalse);
    await _tap(t, 'rule_confirm');
    expect(book.events, hasLength(1));
    final e = book.events.single;
    expect(e['source'], 'rule');
    expect(e['op'], 'add');
    expect((e['rule'] as Map)['category'], 'treats');
    expect((e['rule'] as Map).containsKey('store'), isFalse);
    expect(book.proposals.every((o) => !o.containsKey('shop')), isTrue);
    expect(book.proposals.last['item_label'], 'ﾌﾟﾘﾝ 3P');
    expect(find.text("From now on 'プリン' is filed as Treats & snacks."), findsOneWidget);
    expect(find.byKey(const ValueKey('item_rule_0')), findsNothing); // done: the action goes
  });

  testWidgets('"only at <shop>" and "also change past purchases" when ticked', (t) async {
    final book = _Book();
    await _open(t, book);
    await _move(t, 0, 'treats');
    await _tap(t, 'item_rule_0');
    await _tap(t, 'rule_only_shop');
    expect(book.proposals.last['shop'], 'テスト商店');
    expect(find.text('Also change 1 past purchase'), findsOneWidget);
    expect(find.text('item name contains “プリン”, shop “テスト商店” → Treats & snacks (from now on)'), findsOneWidget);
    expect(find.textContaining('stays as it is'), findsNothing, reason: 'nothing stays for this narrower rule');
    await _tap(t, 'rule_past');
    await _tap(t, 'rule_confirm');
    expect([for (final e in book.events) e['op']], ['add', 'apply_to_past']);
    expect((book.events.first['rule'] as Map)['store'], 'テスト商店');
    expect(book.events.last['user_decision'], 'accept');
    // pass15c: changed = the result's would_change (exact); what stayed is said under it
    expect(find.text('Rule added; 2 past purchases changed.\n1 purchase you filed yourself was left as it is.'), findsOneWidget);
  });

  testWidgets('nothing would change: says so, and still lists what stays as it is (would_skip)', (t) async {
    final book = _Book()..nothingChanges = true;
    await _open(t, book);
    await _move(t, 0, 'treats');
    await _tap(t, 'item_rule_0');
    expect(find.byKey(const ValueKey('rule_past_none')), findsOneWidget);
    expect(find.byKey(const ValueKey('rule_past')), findsNothing);
    expect(find.text('1 purchase you filed yourself stays as it is.'), findsOneWidget);
    expect(find.text('1 receipt split across categories stays as it is.'), findsOneWidget);
    await _tap(t, 'rule_cancel');
    expect(book.events, isEmpty);
  });

  testWidgets('valid:false shows the problem plainly and writes nothing', (t) async {
    final book = _Book(valid: false);
    await _open(t, book);
    await _move(t, 0, 'treats');
    await _tap(t, 'item_rule_0');
    expect(find.text('This rule cannot be added: the word is too short to match safely'), findsOneWidget);
    expect(find.byKey(const ValueKey('rule_confirm')), findsNothing);
    expect(find.byKey(const ValueKey('rule_past')), findsNothing);
    await _tap(t, 'rule_cancel');
    expect(book.events, isEmpty);
  });

  testWidgets('fixed-cost categories are never offered for an item or its rule', (t) async {
    final book = _Book();
    await _open(t, book);
    await _tap(t, 'item_row_0');
    await _tap(t, 'item_cat_0');
    expect(find.byKey(const ValueKey('pick_cat_treats')), findsOneWidget);
    expect(find.byKey(const ValueKey('pick_cat_housing')), findsNothing);
    expect(find.byKey(const ValueKey('pick_cat_utilities')), findsNothing);
    expect(find.text('住居費'), findsNothing);
    expect(find.text('光熱費'), findsNothing);
    expect(book.proposals.where((o) => o['category'] == 'housing' || o['category'] == 'utilities'), isEmpty);
  });
}
