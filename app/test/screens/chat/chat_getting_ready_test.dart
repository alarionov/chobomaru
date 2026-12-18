// Chat waits for its own prompt prefix (AppServices.ensureChatReady), with a plain "Getting chat ready…"
// state; the model itself is already ready for scanning.
import 'dart:async';

import 'package:chobomaru/screens/chat/chat_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_fakes.dart';
import 'chat_test.dart' show app, say;

class PreparingServices extends FakeServices {
  Completer<void>? prefix = Completer<void>();
  @override
  bool get chatPreparing => prefix != null;
  @override
  Future<void> ensureChatReady() async {
    await ensureModelLoaded();
    await prefix?.future;
  }

  void ready() {
    prefix!.complete();
    prefix = null;
    notifyListeners();
  }
}

void main() {
  testWidgets('the chat prefix is being built: "Getting chat ready…"; the turn starts once it is ready', (t) async {
    final b = FakeBackend();
    final s = PreparingServices();
    await s.ensureModelLoaded(); // the model is ready for scanning
    await t.pumpWidget(app(ChatScreen(backend: b, book: FakeBook(), clock: () => DateTime(2027, 3, 20)), services: s));
    await t.pump();
    expect(find.byKey(const ValueKey('chat_getting_ready')), findsOneWidget);
    expect(find.text('Getting chat ready…'), findsOneWidget);
    await say(t, 'How much on food?');
    expect(b.calls, isEmpty); // waits for its prefix
    s.ready();
    await t.pump();
    await t.pump();
    expect(b.calls, hasLength(1));
    expect(find.byKey(const ValueKey('chat_getting_ready')), findsNothing);
    b.finish(content: 'ok');
    await t.pump();
    await t.pumpWidget(const SizedBox());
  });
}
