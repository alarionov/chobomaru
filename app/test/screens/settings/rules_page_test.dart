// Settings > Categories > Rules: the user's "always file X as Y" rules listed in plain words with their kind,
// one deleted through a visible button and a confirm (the core's rule `remove` event, nothing else), the
// empty state, ja/en, and text size x2 on a small phone without overflow.
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/chat/chat_book.dart';
import 'package:chobomaru/chat/chat_tools.dart' show ChatCategory;
import 'package:chobomaru/screens/settings/rules_page.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/golden.dart';
import '../../support/shell_fakes.dart';

/// The core side as the store behaves: `rules` lists every user rule record (removed ones with
/// `active: false`), a rule `remove` event turns one inactive.
class FakeRulesBook implements ChatBook {
  FakeRulesBook(this.records);
  final List<Map<String, Object?>> records;
  final applied = <Map<String, Object?>>[];
  final ops = <Map<String, Object?>>[];

  @override
  Future<List<ChatCategory>> categories() async => defaultCategories;
  @override
  Future<Map<String, Object?>> op(Map<String, Object?> op) async {
    ops.add(op);
    if (op['op'] == 'rules') return {'rules': [for (final r in records) {...r}]};
    throw StateError('unexpected op $op');
  }

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) async {
    applied.add(event);
    if (event['source'] == 'rule' && event['op'] == 'remove') {
      final r = records.firstWhere((r) => r['rule_id'] == event['rule_id']);
      r['active'] = false;
      r['removed'] = '${event['received']}'.substring(0, 10);
      return {'outcome': 'applied'};
    }
    throw StateError('unexpected event $event');
  }

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async => {};
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) async => {};
}

Map<String, Object?> rule(String id, Map<String, Object?> conditions, String category, {bool? active}) => {
      'rule_id': id,
      'classifier': 'household',
      'conditions': conditions,
      'scope': null,
      'action': {'category': category},
      'origin': 'review',
      'created': '2026-12-01',
      'explanation': '…',
      'active': ?active,
    };

List<Map<String, Object?>> sample() => [
      rule('u1', {'item_word': 'アップルパイ'}, 'treats'),
      rule('u2', {'shop': 'ドラッグモリモリ'}, 'daily_goods'),
      rule('u3', {'item_word': 'ビール', 'shop': 'サカヤマ'}, 'hobbies'),
      rule('u4', {'item_word': 'もう消した'}, 'food', active: false),
    ];

Widget page(ChatBook b, {Locale locale = const Locale('en')}) =>
    ChoboMaterialApp(locale: locale, home: RulesPage(book: b, clock: () => DateTime(2026, 12, 13, 10)));

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('lists the active rules in plain words with their kind (en)', (t) async {
    final b = FakeRulesBook(sample());
    await t.pumpWidget(page(b));
    await t.pumpAndSettle();
    expect(find.text('item name contains “アップルパイ” → Treats & snacks (from now on)'), findsOneWidget);
    expect(find.text('shop “ドラッグモリモリ” → Household goods (from now on)'), findsOneWidget);
    expect(find.text('item name contains “ビール”, shop “サカヤマ” → Hobbies & fun (from now on)'), findsOneWidget);
    expect(find.text('item name contains “もう消した” → Groceries (from now on)'), findsNothing, reason: 'a removed rule is not listed');
    expect(find.descendant(of: find.byKey(const ValueKey('rule_u1')), matching: find.text('Item rule')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('rule_u2')), matching: find.text('Shop rule')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('rule_u3')), matching: find.text('Item rule · only at サカヤマ')), findsOneWidget);
    // every rule has its own visible delete button (no swipe-only path)
    for (final id in ['u1', 'u2', 'u3']) {
      expect(find.byKey(ValueKey('rule_delete_$id')), findsOneWidget);
    }
    expect(b.applied, isEmpty, reason: 'listing writes nothing');
  });

  testWidgets('ja wording', (t) async {
    await t.pumpWidget(page(FakeRulesBook(sample()), locale: const Locale('ja')));
    await t.pumpAndSettle();
    expect(find.text('ルール'), findsOneWidget);
    expect(find.text('品名に「ビール」・店「サカヤマ」 → 趣味娯楽（今後）'), findsOneWidget);
    expect(find.text('品名に「アップルパイ」 → 嗜好品（今後）'), findsOneWidget);
    expect(find.text('品目のルール'), findsOneWidget);
    expect(find.text('お店のルール'), findsOneWidget);
    expect(find.text('品目のルール · サカヤマでだけ'), findsOneWidget);
  });

  testWidgets('delete one: Cancel changes nothing; Delete sends exactly one rule remove and the list updates', (t) async {
    final b = FakeRulesBook(sample());
    await t.pumpWidget(page(b));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('rule_delete_u1')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('rule_delete_dialog')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('rule_delete_dialog')), matching: find.text('item name contains “アップルパイ” → Treats & snacks (from now on)')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('rule_delete_cancel')));
    await t.pumpAndSettle();
    expect(b.applied, isEmpty);
    expect(find.text('item name contains “アップルパイ” → Treats & snacks (from now on)'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('rule_delete_u1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('rule_delete_confirm')));
    await t.pumpAndSettle();
    expect(b.applied, hasLength(1));
    expect(b.applied.single, containsPair('source', 'rule'));
    expect(b.applied.single, containsPair('op', 'remove'));
    expect(b.applied.single, containsPair('rule_id', 'u1'));
    expect(find.text('item name contains “アップルパイ” → Treats & snacks (from now on)'), findsNothing);
    expect(find.text('shop “ドラッグモリモリ” → Household goods (from now on)'), findsOneWidget);
    expect(find.text('Rule deleted.'), findsOneWidget);
  });

  testWidgets('empty state (en and ja); removed rules alone count as none', (t) async {
    await t.pumpWidget(page(FakeRulesBook([rule('u9', {'item_word': 'x'}, 'food', active: false)])));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('rules_empty')), findsOneWidget);
    expect(find.text('No rules yet'), findsOneWidget);
    await t.pumpWidget(page(FakeRulesBook([]), locale: const Locale('ja')));
    await t.pumpAndSettle();
    expect(find.text('ルールはまだありません'), findsOneWidget);
  });

  testWidgets('reached from Settings > Categories > Rules', (t) async {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final f = FakeApp();
    final b = FakeRulesBook(sample());
    await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: SettingsScreen(s: f, rulesBook: b))));
    await t.pumpAndSettle();
    expect(find.text('Categories'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('rules')));
    await t.pumpAndSettle();
    expect(find.byType(RulesPage), findsOneWidget);
    expect(find.text('item name contains “アップルパイ” → Treats & snacks (from now on)'), findsOneWidget);
  });

  for (final locale in const [Locale('en'), Locale('ja')]) {
    testWidgets('text size x2 on a small phone: list, confirm and empty state do not overflow (${locale.languageCode})', (t) async {
      t.view.physicalSize = const Size(375, 667) * 3;
      t.view.devicePixelRatio = 3;
      t.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final errors = <String>[];
      final old = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
      try {
        final long = [
          ...sample(),
          rule('u5', {'item_word': 'とても長い名前の特選国産黒毛和牛すき焼き用ロース肉'}, 'food'),
        ];
        await t.pumpWidget(page(FakeRulesBook(long), locale: locale));
        await t.pumpAndSettle();
        await t.drag(find.byType(Scrollable).first, const Offset(0, -2000), warnIfMissed: false);
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('rule_delete_u5')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('rule_delete_confirm')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('rule_delete_cancel')));
        await t.pumpAndSettle();
        await t.pumpWidget(page(FakeRulesBook([]), locale: locale));
        await t.pumpAndSettle();
      } finally {
        FlutterError.onError = old;
      }
      expect(errors, isEmpty);
    });
  }
}
