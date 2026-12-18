import 'dart:convert';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/chat/chat_controller.dart';
import 'package:chobomaru/chat/chat_tools.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/chat/chat_screen.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/golden.dart';
import 'chat_fakes.dart';

final _now = DateTime(2027, 3, 20, 10, 0);

Widget app(Widget home, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light, FakeServices? services}) =>
    AppScope(
      services: services ?? FakeServices(),
      child: MaterialApp(
        locale: locale,
        themeMode: mode,
        theme: lightTheme,
        darkTheme: darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

Future<void> say(WidgetTester t, String text) async {
  await t.enterText(find.byKey(const ValueKey('chat_input')), text);
  await t.pump();
  await t.tap(find.byKey(const ValueKey('chat_send')));
  await t.pump();
  await t.pump();
}

Map<String, Object?> _lastTool(FakeBackend b) => b.lastMessages.lastWhere((m) => m['role'] == 'tool');

void main() {
  testWidgets('streamed text appears as it arrives; thinking + elapsed while busy', (t) async {
    final b = FakeBackend();
    final s = FakeServices(developer: true);
    await t.pumpWidget(app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now), services: s));
    await say(t, 'How much on food this month?');
    expect(s.loads, 1); // the model is loaded before the first turn
    expect(b.calls, hasLength(1));
    expect(b.lastMessages.single, {'role': 'user', 'content': 'How much on food this month?'});
    expect(b.requests.single['reply_language'], 'en'); // the core adds the hint (llm-runtime.md)
    expect(find.byKey(const ValueKey('chat_thinking')), findsOneWidget);
    expect(find.text('Thinking… 0 s'), findsOneWidget);
    b.token('You spent ');
    await t.pump();
    expect(find.text('You spent '), findsOneWidget);
    b.token('¥12,000 on food.');
    await t.pump();
    expect(find.text('You spent ¥12,000 on food.'), findsOneWidget);
    b.finish(content: 'You spent ¥12,000 on food.');
    await t.pump();
    await t.pump();
    expect(find.text('You spent ¥12,000 on food.'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat_thinking')), findsNothing);
    // developer strip from the reply's usage
    expect(find.textContaining('24 tokens'), findsOneWidget);
    expect(find.textContaining('state restored: true'), findsOneWidget);
  });

  testWidgets('household template request: conversation, live tree and today only; tools on without Developer',
      (t) async {
    final b = FakeBackend();
    final s = FakeServices(); // Developer off
    final tree = [('food', '食費'), ('user_1', 'コーヒー'), ('other', 'その他')];
    await t.pumpWidget(app(ChatScreen(backend: b, book: FakeBook(tree: tree), clock: () => _now), services: s));
    expect(find.text('Chat (Experimental)'), findsOneWidget);
    expect(find.textContaining('Experimental:'), findsOneWidget);
    expect(find.textContaining('propose changes'), findsOneWidget);
    await say(t, 'How much this month?');
    expect(b.requests.single, {
      'template': 'household',
      'categories': [
        {'id': 'food', 'label': '食費'},
        {'id': 'user_1', 'label': 'コーヒー'},
        {'id': 'other', 'label': 'その他'},
      ],
      'today': '2027-03-20',
      'messages': [
        {'role': 'user', 'content': 'How much this month?'}
      ],
      'reply_language': 'en', // householdTurn's reply language; the core puts the hint in the date prefix
      'tool_call_recovery': 'bare_name', // opt-in turn fields (llm-runtime.md "Calls written without the opener")
      'normalize_user_digits': true,
    });
    b.finish(calls: [
      ('get_period_summary', {'period': 'this_month'})
    ]);
    await t.pump();
    await t.pump();
    // the round trip: the core's call id, OpenAI-form assistant message, tool result; still no system message
    final m = b.requests.last['messages'] as List;
    expect([for (final x in m) (x as Map)['role']], ['user', 'assistant', 'tool']);
    expect((((m[1] as Map)['tool_calls'] as List).single as Map)['id'], 'call_test0');
    expect((m[2] as Map)['tool_call_id'], 'call_test0');
    expect(b.requests.last['today'], '2027-03-20');
  });

  testWidgets('a tool-call marker in the stream is not shown', (t) async {
    expect(visibleStreamText('OK <|tool_call>call:x{}'), 'OK ');
    expect(visibleStreamText('{"name": "ask_user"'), '');
    expect(visibleStreamText('普通の返事'), '普通の返事');
  });

  testWidgets('IME: Enter while composing does not send', (t) async {
    final b = FakeBackend();
    await t.pumpWidget(app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now)));
    await t.tap(find.byKey(const ValueKey('chat_input')));
    await t.pump();
    t.testTextInput.updateEditingValue(const TextEditingValue(
        text: 'きょうの', selection: TextSelection.collapsed(offset: 4), composing: TextRange(start: 0, end: 4)));
    await t.pump();
    // send button disabled while composing
    expect(t.widget<IconButton>(find.byKey(const ValueKey('chat_send'))).onPressed, isNull);
    // Enter (send action) commits the composition only
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pump();
    expect(b.calls, isEmpty);
    // composition committed: now it sends
    t.testTextInput.updateEditingValue(const TextEditingValue(text: '今日の', selection: TextSelection.collapsed(offset: 3)));
    await t.pump();
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pump();
    await t.pump();
    expect(b.calls, hasLength(1));
  });

  testWidgets('add_manual_entry: nothing until Confirm; Cancel sends a decline', (t) async {
    final b = FakeBackend();
    final book = FakeBook();
    final s = FakeServices();
    await t.pumpWidget(app(ChatScreen(backend: b, book: book, clock: () => _now), services: s));
    await say(t, 'Lunch 1280 yen yesterday at Matsuya');
    b.finish(calls: [
      ('add_manual_entry', {'date': '2027-03-19', 'amount': 1280, 'category': 'dining_out', 'store': '松屋'})
    ]);
    await t.pump();
    await t.pump();
    expect(find.text('Add a purchase'), findsOneWidget);
    expect(find.text('¥1,280'), findsOneWidget);
    expect(find.text('Dining out'), findsOneWidget); // 外食費 by its English name in en
    expect(find.text('松屋'), findsOneWidget);
    expect(find.text('Cash'), findsOneWidget);
    expect(find.textContaining('{'), findsNothing); // no raw JSON without the developer switch
    expect(find.byKey(const ValueKey('chat_confirm')), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(book.applied, isEmpty);
    expect(b.calls, hasLength(1));
    expect(t.widget<IconButton>(find.byKey(const ValueKey('chat_send'))).onPressed, isNull);

    await t.tap(find.byKey(const ValueKey('chat_cancel')));
    await t.pump();
    await t.pump();
    expect(book.applied, isEmpty);
    expect(s.bookRevision.value, 0);
    expect(find.text('Cancelled'), findsOneWidget); // the app's status line
    expect(b.calls, hasLength(2));
    final tool = _lastTool(b);
    expect(jsonDecode(tool['content'] as String), containsPair('declined', true));
    final asst = b.lastMessages.lastWhere((m) => m['role'] == 'assistant');
    expect(tool['tool_call_id'], ((asst['tool_calls'] as List).first as Map)['id']);
    b.finish(content: 'OK, not recorded.');
    await t.pump();
    await t.pump();
    expect(find.text('OK, not recorded.'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
  });

  testWidgets('add_manual_entry: Confirm writes one manual row and bumps the book', (t) async {
    final b = FakeBackend();
    final book = FakeBook();
    final s = FakeServices();
    await t.pumpWidget(app(ChatScreen(backend: b, book: book, clock: () => _now), services: s));
    await say(t, 'Lunch 1280 yen yesterday');
    b.finish(calls: [
      ('add_manual_entry', {'date': '2027-03-19', 'amount': 1280, 'category': 'dining_out', 'payment_method': 'card'})
    ]);
    await t.pump();
    await t.pump();
    await t.tap(find.byKey(const ValueKey('chat_confirm')));
    await t.pump();
    await t.pump();
    expect(book.applied, hasLength(1));
    final ev = book.applied.single;
    expect(ev['source'], 'manual');
    final row = (ev['rows'] as List).single as Map;
    expect(row['amount_jpy'], 1280);
    expect(row['date'], '2027-03-19');
    expect(row['payment_method'], 'card');
    expect(s.bookRevision.value, 1);
    expect(find.text('Saved'), findsOneWidget);
    expect(jsonDecode(_lastTool(b)['content'] as String), containsPair('saved', true));
    b.finish(content: 'Recorded.');
    await t.pump();
    await t.pump();
    // the status line moves under the model's reply
    expect(t.getTopLeft(find.byKey(const ValueKey('chat_status'))).dy,
        greaterThan(t.getTopLeft(find.text('Recorded.')).dy));
  });

  testWidgets('propose_category_rule: preview, then rule add on Confirm (past rows only when asked)', (t) async {
    final b = FakeBackend();
    final book = FakeBook()
      ..proposal = {
        'op': 'add',
        'valid': true,
        'problems': [],
        'rule': {'rule_id': 'u1', 'conditions': {'item_type': 'coffee'}, 'action': {'category': 'food'}},
        'explanation': '品目「コーヒー」 → 食費（今後）',
        'needs_category': null,
        'would_change': [
          {'row_id': 'r1', 'from': 'treats', 'to': 'food'},
          {'row_id': 'r2', 'from': 'treats', 'to': 'food'},
        ],
        'would_skip': {'user': 0, 'import': 2, 'migrated': 0, 'split_receipts': 1},
      };
    final s = FakeServices();
    await t.pumpWidget(app(ChatScreen(backend: b, book: book, clock: () => _now), services: s));
    await say(t, 'コーヒーは食費にして');
    b.finish(calls: [
      ('propose_category_rule', {'op': 'add', 'item_type': 'coffee', 'category': 'food', 'explanation': 'コーヒーを食費に'})
    ]);
    await t.pump();
    await t.pump();
    expect(book.ops.single['op'], 'propose_rule');
    expect(book.applied, isEmpty);
    // the app's own sentence from the rule record (the core's Japanese explanation is not shown in en)
    expect(find.text('item type: coffee → Groceries (from now on)'), findsOneWidget);
    expect(find.text('品目「コーヒー」 → 食費（今後）'), findsNothing);
    expect(find.text('Also re-file 2 past purchases'), findsOneWidget, reason: 'pass15c: the exact number');
    // what stays as it is (would_skip), one plain sentence per kind; a kind with 0 is not said
    expect(find.text('2 imported purchases stay as they are.'), findsOneWidget);
    expect(find.text('1 receipt split across categories stays as it is.'), findsOneWidget);
    expect(find.textContaining('filed yourself'), findsNothing);
    await t.tap(find.byKey(const ValueKey('chat_apply_past')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('chat_confirm')));
    await t.pump();
    await t.pump();
    expect([for (final e in book.applied) '${e['source']}/${e['op']}'], ['rule/add', 'rule/apply_to_past']);
    expect(book.applied.last['user_decision'], 'accept');
    expect(s.bookRevision.value, 1);
    b.finish(content: 'Done.');
    await t.pump();
  });

  testWidgets('get_period_summary runs at once and goes back to the model', (t) async {
    final b = FakeBackend();
    final book = FakeBook();
    await t.pumpWidget(app(ChatScreen(backend: b, book: book, clock: () => _now)));
    await say(t, 'This month total?');
    b.finish(calls: [
      ('get_period_summary', {'period': 'this_month'})
    ]);
    await t.pump();
    await t.pump();
    expect(book.periods.single, {'kind': 'month', 'start': '2027-03-01', 'end': '2027-03-31', 'as_of': '2027-03-20'});
    expect(find.text('Look up totals'), findsOneWidget);
    expect(find.text('¥63,965'), findsOneWidget);
    expect(b.calls, hasLength(2));
    final res = jsonDecode(_lastTool(b)['content'] as String) as Map;
    expect(res['total_yen'], 63965);
    b.finish(content: '¥63,965 so far.');
    await t.pump();
  });

  testWidgets('ask_user: question bubble, the answer goes back as its tool result', (t) async {
    final b = FakeBackend();
    await t.pumpWidget(app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now)));
    await say(t, 'Add my lunch');
    b.finish(calls: [
      ('ask_user', {'question': 'How much was it?', 'missing': 'amount'})
    ]);
    await t.pump();
    await t.pump();
    expect(find.text('How much was it?'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat_thinking')), findsNothing);
    expect(b.calls, hasLength(1)); // waits for the user
    await say(t, '900 yen');
    expect(b.calls, hasLength(2));
    final tool = _lastTool(b);
    expect(tool['name'], 'ask_user');
    expect(jsonDecode(tool['content'] as String), {'answer': '900 yen'});
    expect(b.lastMessages.last['role'], 'tool');
    b.finish(content: 'Thanks.');
    await t.pump();
  });

  testWidgets('Stop cancels the running turn', (t) async {
    final b = FakeBackend();
    await t.pumpWidget(app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now)));
    await say(t, 'Tell me about this year');
    b.token('This year you');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('chat_stop')));
    await t.pump();
    await t.pump();
    expect(b.cancels, 1);
    expect(find.text('This year you\nStopped.'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat_thinking')), findsNothing);
    expect(t.widget<IconButton>(find.byKey(const ValueKey('chat_send'))).onPressed, isNull); // empty input
    await t.enterText(find.byKey(const ValueKey('chat_input')), 'again');
    await t.pump();
    expect(t.widget<IconButton>(find.byKey(const ValueKey('chat_send'))).onPressed, isNotNull);
  });

  testWidgets('model loading: spinner with elapsed time; no model: points to Settings', (t) async {
    final s = FakeServices()..loadStarted = _now.subtract(const Duration(seconds: 7));
    await t.pumpWidget(app(ChatScreen(backend: FakeBackend(), book: FakeBook(), clock: () => _now), services: s));
    await t.pump();
    expect(find.text('Loading model… 7 s'), findsOneWidget);
    final s2 = FakeServices()..present = false;
    await t.pumpWidget(app(ChatScreen(backend: FakeBackend(), book: FakeBook(), clock: () => _now), services: s2));
    await t.pump();
    expect(find.byKey(const ValueKey('chat_no_model')), findsOneWidget);
  });

  test('history keeps the last turns only', () {
    final h = [
      for (var i = 0; i < 9; i++) ...[
        {'role': 'user', 'content': 'q$i'},
        {'role': 'assistant', 'content': 'a$i'},
      ]
    ];
    final r = trimHistory(h);
    expect(r.where((m) => m['role'] == 'user'), hasLength(chatHistoryTurns));
    expect(r.first['content'], 'q3');
  });

  testWidgets('status line: not saved yet while the card waits, even if the model says it recorded', (t) async {
    final b = FakeBackend();
    await t.pumpWidget(app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now), locale: const Locale('ja')));
    await say(t, '昨日ランチ1280円');
    b.finish(content: '記録しました。', calls: [
      ('add_manual_entry', {'date': '2027-03-19', 'amount': 1280, 'category': 'dining_out'})
    ]);
    await t.pump();
    await t.pump();
    expect(find.text('記録しました。'), findsOneWidget);
    expect(find.text('まだ保存されていません — 上で確定してください'), findsOneWidget);
    expect(t.getTopLeft(find.byKey(const ValueKey('chat_status'))).dy,
        greaterThan(t.getTopLeft(find.byKey(const ValueKey('chat_confirm'))).dy));
    await t.tap(find.byKey(const ValueKey('chat_confirm')));
    await t.pump();
    await t.pump();
    expect(find.text('保存しました'), findsOneWidget);
    expect(find.text('まだ保存されていません — 上で確定してください'), findsNothing);
    b.finish(content: '記録しました。');
    await t.pump();
  });

  test('tool call validation: each rule', () {
    const cats = defaultCategories;
    List<String> p(String name, Map<String, Object?> a) => [for (final x in toolCallProblems(name, a, cats)) x.name];
    const entry = {'date': '2027-03-19', 'amount': 1280, 'category': 'dining_out'};
    expect(p('add_manual_entry', entry), isEmpty);
    expect(p('add_manual_entry', {...entry, 'amount': 1280.0}), isEmpty);
    expect(p('add_manual_entry', {...entry, 'amount': -500}), isEmpty); // non-zero: a refund
    expect(p('add_manual_entry', {...entry, 'amount': 0}), ['amount']);
    expect(p('add_manual_entry', {...entry, 'amount': null}), ['amount']);
    expect(p('add_manual_entry', {...entry, 'amount': '1280'}), ['amount']);
    expect(p('add_manual_entry', {...entry, 'amount': 12.5}), ['amount']);
    expect(p('add_manual_entry', {...entry, 'category': 'groceries'}), ['category']);
    expect(p('add_manual_entry', {...entry, 'category': false}), ['category']);
    expect(p('add_manual_entry', {...entry, 'date': '2027-02-30'}), ['date']);
    expect(p('add_manual_entry', {...entry, 'date': 'yesterday'}), ['date']);
    expect(p('add_manual_entry', {...entry, 'payment_method': 'paypay'}), ['payment']);
    expect(p('add_manual_entry', {'amount': 0}), ['amount', 'category', 'date']); // required fields missing
    expect(p('get_period_summary', {'period': 'this_month'}), isEmpty);
    expect(p('get_period_summary', {'period': 'last_year'}), isEmpty);
    expect(p('get_period_summary', {'period': 'last_week'}), ['period']);
    expect(p('get_period_summary', {}), ['period']);
    expect(p('get_period_summary', {'period': 'month', 'month': '2027-13'}), ['month']);
    expect(p('get_period_summary', {'period': 'month'}), ['month']);
    expect(p('get_period_summary', {'period': 'year'}), ['year']);
    expect(p('get_period_summary', {'period': 'year', 'year': 2026}), isEmpty);
    expect(p('get_period_summary', {'period': 'this_month', 'category': 'food'}), isEmpty);
    expect(p('get_period_summary', {'period': 'this_month', 'category': 'pets'}), ['category']);
    const rule = {'op': 'add', 'item_type': 'coffee', 'category': 'food', 'explanation': 'x'};
    expect(p('propose_category_rule', rule), isEmpty);
    expect(p('propose_category_rule', {'op': 'add', 'shop': 'セブン', 'new_category_label': 'コンビニ', 'explanation': 'x'}), isEmpty);
    expect(p('propose_category_rule', {'op': 'add', 'shop': 'セブン', 'explanation': 'x'}), ['category']);
    expect(p('propose_category_rule', {...rule, 'category': 'snacks'}), ['category']);
    expect(p('propose_category_rule', {...rule, 'op': 'replace'}), ['ruleOp']);
    expect(p('propose_category_rule', {'op': 'add', 'category': 'food', 'explanation': 'x'}), ['condition']);
    expect(p('propose_category_rule', {...rule, 'item_type': 'wine'}), ['condition']);
    expect(p('propose_category_rule', {...rule, 'tax_rate': 5}), ['condition']);
    expect(p('propose_category_rule', {...rule, 'valid_from': '2027-04-31'}), ['date']);
    expect(p('propose_category_rule', {...rule, 'new_category_parent': 'nope'}), ['category']);
    expect(p('ask_user', {'question': 'How much?'}), isEmpty);
    expect(p('ask_user', {'question': ' ', 'missing': 'amount'}), ['amount']);
    expect(p('ask_user', {'question': ''}), ['question']);
  });

  for (final (lang, said, shown) in [
    ('en', 'Add my lunch', 'I need more detail: the amount in yen'),
    ('ja', 'ランチを記録して', 'もう少し詳しく教えてください：金額（円）'),
  ]) {
    testWidgets('invalid call ($lang): the app asks for detail, no card, the model gets an invalid result', (t) async {
      final b = FakeBackend();
      final book = FakeBook();
      await t.pumpWidget(app(ChatScreen(backend: b, book: book, clock: () => _now), locale: Locale(lang)));
      await say(t, said);
      b.finish(calls: [
        ('add_manual_entry', {'date': '2027-03-20', 'amount': 0, 'category': 'dining_out'})
      ]);
      await t.pump();
      await t.pump();
      expect(find.text(shown), findsOneWidget);
      expect(find.byKey(const ValueKey('chat_confirm')), findsNothing);
      expect(find.byKey(const ValueKey('chat_status')), findsNothing);
      expect(find.byKey(const ValueKey('chat_thinking')), findsNothing);
      expect(b.calls, hasLength(1)); // the turn ends here
      expect(book.applied, isEmpty);
      await say(t, '900');
      final m = b.lastMessages;
      expect([for (final x in m) x['role']], ['user', 'assistant', 'tool', 'assistant', 'user']);
      final res = jsonDecode(m[2]['content'] as String) as Map;
      expect(res['error'], 'invalid_arguments');
      expect((res['problems'] as List).single, contains('amount'));
      expect(m[3]['content'], shown);
      expect(m[4], {'role': 'user', 'content': '900'});
      expect(b.requests.last['reply_language'], lang);
    });
  }

  testWidgets('invalid category and date name both; a valid call in the same turn is not run', (t) async {
    final b = FakeBackend();
    final book = FakeBook();
    await t.pumpWidget(app(ChatScreen(backend: b, book: book, clock: () => _now)));
    await say(t, 'Lunch 900 and show this month');
    b.finish(calls: [
      ('get_period_summary', {'period': 'this_month'}),
      ('add_manual_entry', {'date': 'yesterday', 'amount': 900, 'category': 'lunch'}),
    ]);
    await t.pump();
    await t.pump();
    expect(find.text('I need more detail: which category, the date'), findsOneWidget);
    expect(book.periods, isEmpty);
    expect(b.calls, hasLength(1));
    await say(t, 'yesterday, dining out');
    final m = b.lastMessages;
    expect([for (final x in m) x['role']], ['user', 'assistant', 'tool', 'tool', 'assistant', 'user']);
    expect(jsonDecode(m[2]['content'] as String), containsPair('skipped', true));
    expect(jsonDecode(m[3]['content'] as String), containsPair('error', 'invalid_arguments'));
  });

  test('period specs', () {
    expect(periodSpec({'period': 'last_month'}, DateTime(2027, 1, 5)), {'kind': 'month', 'start': '2026-12-01', 'end': '2026-12-31'});
    expect(periodSpec({'period': 'month', 'month': '2027-02'}, _now)?['end'], '2027-02-28');
    expect(periodSpec({'period': 'month', 'month': 'Feb'}, _now), isNull);
    expect(periodSpec({'period': 'last_year'}, _now), {'kind': 'year', 'start': '2026-01-01', 'end': '2026-12-31'});
  });

  testWidgets('golden: streamed answer and a confirmation card', (t) async {
    late FakeBackend b;
    await shootGoldens(t, 'chat', (locale, mode) {
      b = FakeBackend();
      return app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now), locale: locale, mode: mode);
    }, afterPump: (t) async {
      final ja = Localizations.localeOf(t.element(find.byType(ChatScreen))).languageCode == 'ja';
      await say(t, ja ? '今月の外食費はいくら？' : 'How much did I spend eating out this month?');
      final answer = ja ? '今月の外食費は¥28,390です。予算¥25,000を¥3,390超えています。' : 'Eating out this month: ¥28,390, which is ¥3,390 over the ¥25,000 budget.';
      b.token(answer.substring(0, 12));
      await t.pump();
      b.token(answer.substring(12));
      b.finish(content: answer);
      await t.pump();
      await t.pump();
      await say(t, ja ? '昨日、松屋で1280円' : 'Lunch at Matsuya yesterday, 1280 yen');
      b.finish(calls: [
        ('add_manual_entry', {'date': '2027-03-19', 'amount': 1280, 'category': 'dining_out', 'store': '松屋', 'payment_method': 'card'})
      ]);
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
    });
  });
}
