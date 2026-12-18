// The opt-in turn fields of core docs/llm-runtime.md "Calls written without the opener":
// tool_call_recovery (a bare `name{…}` reply runs as the call; the core holds such a reply back while
// streaming, so no token arrives before the call) and normalize_user_digits (the core turns full-width digits
// into ASCII for the model; the transcript keeps what the user typed).
import 'dart:convert';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/chat/chat_backend.dart';
import 'package:chobomaru/chat/chat_tools.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/chat/chat_screen.dart';
import 'package:chobomaru/screens/chat/chat_widgets.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_fakes.dart';

final _now = DateTime(2027, 3, 20, 10, 0);

Widget _app(Widget home, FakeServices services, {Locale locale = const Locale('en')}) => AppScope(
      services: services,
      child: MaterialApp(
        locale: locale,
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

Future<void> _say(WidgetTester t, String text) async {
  await t.enterText(find.byKey(const ValueKey('chat_input')), text);
  await t.pump();
  await t.tap(find.byKey(const ValueKey('chat_send')));
  await t.pump();
  await t.pump();
}

/// The model's bubbles on screen (not the user's).
List<String> _modelBubbles(WidgetTester t) => [
      for (final w in t.widgetList<ChatBubble>(find.byType(ChatBubble)))
        if (!w.mine) w.text
    ];

/// A reply the core recovered from a call written without the opener: no content, recovered_call true.
void _finishRecovered(FakeBackend b, String name, Map<String, Object?> args) {
  b.current.add(ChatDone(ChatReply.parse(jsonEncode({
    'content': '',
    'tool_calls': [
      {'id': 'call_rec0', 'name': name, 'arguments': jsonEncode(args)}
    ],
    'finish_reason': 'tool_calls',
    'generated_text': '$name{${args.keys.first}:<|"|>…<|"|>}',
    'recovered_call': true,
    'usage': {'prompt_tokens': 812, 'completion_tokens': 20, 'cached_tokens': 640},
    'timings': {'prompt_ms': 3100, 'gen_ms': 2000},
    'state_restored': true,
  }))));
  b.current.close();
}

bool _thinking() => find.byKey(const ValueKey('chat_thinking')).evaluate().isNotEmpty;

void main() {
  test('householdTurn carries both opt-in fields', () {
    final t = householdTurn(const [
      {'role': 'user', 'content': 'hi'}
    ], defaultCategories, '2027-03-20', locale: 'en');
    expect(t['tool_call_recovery'], 'bare_name');
    expect(t['normalize_user_digits'], true);
  });

  testWidgets('both fields on every turn: first turn, after a tool result, after an ask_user answer', (t) async {
    final b = FakeBackend();
    await t.pumpWidget(_app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now), FakeServices()));
    await _say(t, 'How much this month?');
    b.finish(calls: [
      ('get_period_summary', {'period': 'this_month'})
    ]);
    await t.pump();
    await t.pump();
    b.finish(content: '¥63,965 so far.');
    await t.pump();
    await t.pump();
    await _say(t, 'Add my lunch');
    b.finish(calls: [
      ('ask_user', {'question': 'How much was it?'})
    ]);
    await t.pump();
    await t.pump();
    await _say(t, '900 yen');
    b.finish(content: 'OK.');
    await t.pump();
    await t.pump();
    expect(b.requests, hasLength(4));
    for (final r in b.requests) {
      expect(r['tool_call_recovery'], 'bare_name');
      expect(r['normalize_user_digits'], true);
    }
  });

  testWidgets('a recovered call runs the tool: no empty bubble, thinking until it resolves, then the answer',
      (t) async {
    final b = FakeBackend();
    final book = FakeBook();
    await t.pumpWidget(_app(ChatScreen(backend: b, book: book, clock: () => _now), FakeServices(developer: true),
        locale: const Locale('ja')));
    await _say(t, '今月はいくら使いましたか？');
    // the core holds the reply back: no token arrives
    await t.pump(const Duration(seconds: 2));
    expect(_modelBubbles(t), isEmpty, reason: 'no empty (or "…") bubble while the reply is held back');
    expect(_thinking(), isTrue);
    _finishRecovered(b, 'get_period_summary', {'period': 'this_month'});
    await t.pump();
    await t.pump();
    // the tool ran and its result went back; the next model turn is running
    expect(book.periods, hasLength(1));
    expect(b.calls, hasLength(2));
    expect(b.lastMessages.last['role'], 'tool');
    expect(_modelBubbles(t), isEmpty);
    expect(_thinking(), isTrue);
    expect(find.textContaining('get_period_summary{'), findsNothing);
    expect(find.textContaining('recovered'), findsNothing); // debug log only, even in Developer mode
    b.token('今月は¥63,965です。');
    await t.pump();
    b.finish(content: '今月は¥63,965です。');
    await t.pump();
    await t.pump();
    expect(_modelBubbles(t), ['今月は¥63,965です。']);
    expect(_thinking(), isFalse);
    expect(find.textContaining('recovered'), findsNothing);
  });

  testWidgets('a recovered ask_user: the question shows, no empty bubble, thinking ends', (t) async {
    final b = FakeBackend();
    await t.pumpWidget(_app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now), FakeServices(),
        locale: const Locale('ja')));
    await _say(t, 'まだ処理中ですか？');
    expect(_modelBubbles(t), isEmpty);
    expect(_thinking(), isTrue);
    _finishRecovered(b, 'ask_user', {'question': 'どのレシートのことですか？'});
    await t.pump();
    await t.pump();
    expect(_modelBubbles(t), ['どのレシートのことですか？']);
    expect(find.textContaining('ask_user'), findsNothing);
    expect(_thinking(), isFalse);
  });

  testWidgets('full-width amount: shown as typed; the request carries the original text and the flag', (t) async {
    final b = FakeBackend();
    final book = FakeBook();
    await t.pumpWidget(_app(ChatScreen(backend: b, book: book, clock: () => _now), FakeServices(),
        locale: const Locale('ja')));
    await _say(t, '１，２００円のランチ');
    expect(find.text('１，２００円のランチ'), findsOneWidget);
    expect(b.lastMessages.single, {'role': 'user', 'content': '１，２００円のランチ'}); // the core normalises
    expect(b.requests.single['normalize_user_digits'], true);
    // the model saw "1,200": the call has 1200
    b.finish(calls: [
      ('add_manual_entry', {'date': '2027-03-20', 'amount': 1200, 'category': 'dining_out', 'store': ''})
    ]);
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('１，２００円のランチ'), findsOneWidget); // still as typed after the reply
    expect(find.text('1,200円のランチ'), findsNothing);
    expect(find.text('1200円のランチ'), findsNothing);
  });

  testWidgets('recovered_call goes to the chat debug log line', (t) async {
    final lines = <String>[];
    final orig = debugPrint;
    debugPrint = (String? s, {int? wrapWidth}) {
      if (s != null && s.startsWith('POC chat turn')) lines.add(s);
    };
    try {
      final b = FakeBackend();
      await t.pumpWidget(_app(ChatScreen(backend: b, book: FakeBook(), clock: () => _now), FakeServices()));
      await _say(t, 'How much this month?');
      _finishRecovered(b, 'get_period_summary', {'period': 'this_month'});
      await t.pump();
      await t.pump();
      b.finish(content: '¥63,965 so far.');
      await t.pump();
      await t.pump();
    } finally {
      debugPrint = orig;
    }
    expect(lines, hasLength(2));
    expect(lines[0], contains('recovered_call=true'));
    expect(lines[0], contains('get_period_summary'));
    expect(lines[1], contains('recovered_call=false'));
  });
}
