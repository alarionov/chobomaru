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

import 'chat_fakes.dart';

final _now = DateTime(2027, 3, 20, 10, 0);

const _status = <String, Object?>{
  'scanning': {
    'processing': 1,
    'waiting_review': 2,
    'saved_today': 3,
    'recent': [
      {'shop': 'Green Mart', 'date': '2027-03-20', 'total': 1280, 'decision': 'ask', 'state': 'waiting'},
      {'shop': 'Corner Bakery', 'date': '2027-03-20', 'total': 640, 'decision': 'accept', 'state': 'saved'},
      {'shop': 'Station Kiosk', 'date': '2027-03-19', 'total': 220, 'decision': 'accept', 'state': 'saved'},
      {'shop': '', 'date': '2027-03-19', 'total': 0, 'decision': 'not_receipt', 'state': 'discarded'},
    ],
  },
  'model': {'state': 'loading', 'addon': 'present'},
  'tasks': [
    {'kind': 'scan', 'state': 'running', 'progress': 0.5},
    {'kind': 'model_load', 'state': 'running'},
  ],
};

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

void main() {
  test('get_app_status: no arguments needed, any given are ignored', () {
    expect(toolCallProblems('get_app_status', const {}, defaultCategories), isEmpty);
    expect(toolCallProblems('get_app_status', const {'period': 'nonsense', 'x': 1}, defaultCategories), isEmpty);
  });

  for (final (lang, title, waiting) in [('en', 'Check the app status', 'Waiting for review'), ('ja', 'アプリの状況を確認', '確認待ち')]) {
    testWidgets('get_app_status ($lang) runs at once without a book; counts and states go back to the model',
        (t) async {
      final b = FakeBackend();
      final services = FakeServices()..status = _status;
      // no book: the app's FakeServices has none and the screen is given none
      await t.pumpWidget(_app(ChatScreen(backend: b, clock: () => _now), services, locale: Locale(lang)));
      await _say(t, 'Are my receipts done?');
      b.finish(calls: [
        ('get_app_status', {'ignored': true})
      ]);
      await t.pump();
      await t.pump();
      expect(services.statusCalls, 1);
      // no confirmation card: the model was called again at once
      expect(b.calls, hasLength(2));
      expect(find.byKey(const ValueKey('chat_confirm')), findsNothing);
      expect(find.text(title), findsOneWidget);
      expect(find.text(waiting), findsOneWidget);
      final tool = b.lastMessages.lastWhere((m) => m['role'] == 'tool');
      final res = jsonDecode(tool['content'] as String) as Map;
      expect(res['model'], {'state': 'loading', 'addon': 'present'});
      expect([for (final x in res['tasks'] as List) (x as Map)['kind']], ['scan', 'model_load']);
      final scan = res['scanning'] as Map;
      expect(scan['processing'], 1);
      expect(scan['waiting_review'], 2);
      expect(scan['saved_today'], 3);
      final recent = (scan['recent'] as List).cast<Map>();
      expect([for (final r in recent) r['state']], ['waiting', 'saved', 'saved', 'discarded']);
      expect(recent.first['shop'], 'Green Mart');
      expect(recent.first['decision'], 'ask');
      b.finish(content: 'Two receipts are waiting for review.');
      await t.pump();
    });
  }

  test('controller: without a appStatus source the tool fails; with one it needs no book', () async {
    final b = FakeBackend();
    final none = ChatController(backend: b, book: null, clock: () => _now);
    final ok = ChatController(backend: FakeBackend(), book: null, clock: () => _now, appStatus: () async => _status);
    Future<Map<String, Object?>> run(ChatController c, FakeBackend fb) async {
      final f = c.send('status?');
      await Future<void>.delayed(Duration.zero);
      fb.finish(calls: [('get_app_status', const {})]);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      fb.finish(content: 'ok');
      await f;
      final tool = fb.calls.last.lastWhere((m) => m['role'] == 'tool');
      return (jsonDecode(tool['content'] as String) as Map).cast<String, Object?>();
    }

    expect(await run(none, b), {'error': 'app status not available'});
    final okBackend = ok.backend! as FakeBackend;
    final res = await run(ok, okBackend);
    expect((res['scanning'] as Map)['waiting_review'], 2);
    final entry = ok.entries.whereType<ToolEntry>().single;
    expect(entry.state, ToolState.done);
    expect(entry.data, _status);
  });
}
