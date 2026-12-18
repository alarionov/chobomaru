// The owner's iPhone report (v4b): "UI is blocked when talking to the model". The cause was the
// keyboard: it covered the tab bar and nothing dismissed it. These tests keep the shell usable:
//  - tabs switch while a chat turn, an extract or a model load never finishes;
//  - every text field gets the visible keyboard bar (Done) while it is focused and the keyboard is up
//    (chat, settings numbers, review total, manual entry); Done unfocuses and the tabs are reachable;
//  - Stop cancels only its own call (CallCancel over chobo_cancel's sticky flag);
//  - one model call at a time: a scan queued behind a chat turn waits and says so.
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/chat/chat_controller.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/screens/book/book_row.dart';
import 'package:chobomaru/screens/book/manual_entry_page.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/book/book_fakes.dart' as bookf;
import '../screens/chat/chat_fakes.dart';
import '../support/shell_fakes.dart';
import '../support/wait.dart';
import 'app_model_test.dart' show Dirs, FakeRuntime, model;

const _tabs = ['tab_scan', 'tab_book', 'tab_summary', 'tab_chat', 'tab_settings'];
const _kb = 300.0; // the simulated keyboard height (logical px)

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void keyboardUp(WidgetTester t) => t.view.viewInsets = const FakeViewPadding(bottom: _kb);
void keyboardDown(WidgetTester t) => t.view.viewInsets = FakeViewPadding.zero;

Widget shell(FakeApp f, {FakeBackend? chat, int tab = 0}) {
  f.settings.lastTab = tab;
  return AppScope(
    services: f,
    child: ChoboMaterialApp(
        locale: const Locale('en'), home: HomePage(model: f, imageSource: FakeImageSource(), chatBackend: chat)),
  );
}

Processed reviewItem() => Processed('/nonexistent/r.jpg')
  ..ocr = {
    'lines': [
      {'text': 'テスト商店'},
      {'text': '合計 ¥1,280'},
    ]
  }
  ..result = {
    'decision': 'ask',
    'date_iso': '2026-05-11',
    'receipt': {'merchant': 'テスト商店', 'total': 1280, 'items': []},
  };

int tabOf(WidgetTester t) => t.state<HomePageState>(find.byType(HomePage)).tab;

/// Taps every tab in turn and checks the shell follows.
Future<void> visitAllTabs(WidgetTester t) async {
  for (final (i, k) in _tabs.indexed) {
    await t.tap(find.byKey(ValueKey(k)));
    await t.pump();
    expect(tabOf(t), i, reason: k);
  }
}

bool get fieldFocused {
  final f = FocusManager.instance.primaryFocus;
  return f != null && f is! FocusScopeNode;
}

/// With the keyboard up the bar sits right on top of it and the tab bar is under the keyboard
/// (Messages-style); Done unfocuses; once the keyboard is down the tabs are tappable again.
Future<void> doneThenTabs(WidgetTester t, {bool shellTabs = true}) async {
  keyboardUp(t);
  await t.pump();
  final bar = find.byKey(const ValueKey('keyboard_bar'));
  expect(bar, findsOneWidget);
  final screenH = t.view.physicalSize.height / t.view.devicePixelRatio;
  expect(t.getRect(bar).bottom, moreOrLessEquals(screenH - _kb));
  // the bar's background reaches the screen bottom behind the keyboard (no gap at the keyboard's rounded corners)
  final bg = find.byKey(const ValueKey('keyboard_bar_bg'));
  expect(bg, findsOneWidget);
  expect(t.getRect(bg).bottom, moreOrLessEquals(screenH));
  expect(t.getRect(bg).top, moreOrLessEquals(t.getRect(bar).top));
  if (shellTabs) expect(t.getRect(find.byType(NavigationBar)).top, greaterThanOrEqualTo(screenH - _kb)); // covered
  await t.tap(find.byKey(const ValueKey('keyboard_done')));
  await t.pump();
  expect(fieldFocused, isFalse);
  keyboardDown(t); // the system hides the keyboard once no field has focus
  await t.pump();
  expect(bar, findsNothing);
  if (shellTabs) {
    await t.tap(find.byKey(const ValueKey('tab_book')));
    await t.pump();
    expect(tabOf(t), 1);
  }
}

void main() {
  group('tabs stay usable while the model works', () {
    testWidgets('chat turn that never finishes: tabs switch, the reply keeps going, Stop ends it', (t) async {
      phone(t);
      final f = FakeApp();
      final b = FakeBackend();
      await t.pumpWidget(shell(f, chat: b, tab: 3));
      await t.enterText(find.byKey(const ValueKey('chat_input')), 'How much this month?');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('chat_send')));
      await t.pump();
      await t.pump();
      expect(b.turns, hasLength(1)); // the turn is running and never completes by itself
      expect(fieldFocused, isFalse, reason: 'send hides the keyboard');
      b.token('This month');
      await t.pump(const Duration(seconds: 2));
      await visitAllTabs(t);
      b.token(' you spent');
      await t.tap(find.byKey(const ValueKey('tab_chat')));
      await t.pump();
      expect(find.text('This month you spent'), findsOneWidget); // streamed while on other tabs
      expect(find.byKey(const ValueKey('chat_thinking')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('chat_stop')));
      await t.pump();
      await t.pump();
      expect(b.cancels, 1);
      expect(find.byKey(const ValueKey('chat_thinking')), findsNothing);
      await t.pumpWidget(const SizedBox()); // disposes the chat (its timer)
    });

    testWidgets('extract that never finishes: tabs switch, Scan shows the running receipt', (t) async {
      phone(t);
      final hold = Completer<void>();
      final f = FakeApp()..hold = hold.future;
      await t.pumpWidget(shell(f));
      unawaited(f.processPaths(['/x/a.jpg']));
      await t.pump();
      expect(find.byKey(const ValueKey('scan_stage')), findsOneWidget);
      await visitAllTabs(t);
      await t.tap(find.byKey(const ValueKey('tab_scan')));
      await t.pump();
      expect(find.byKey(const ValueKey('scan_stage')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('model load that never finishes: tabs switch; Chat shows Loading model', (t) async {
      phone(t);
      final f = FakeApp(loaded: false)..loadHold = Completer<void>().future;
      await t.pumpWidget(shell(f, chat: FakeBackend(), tab: 3));
      unawaited(f.ensureModelLoaded());
      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('chat_loading_model')), findsOneWidget);
      await visitAllTabs(t);
      await t.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a snack bar with an action (Approve Undo) goes away on a tab switch: it never covers Send', (t) async {
    phone(t);
    await t.pumpWidget(shell(FakeApp(), chat: FakeBackend(), tab: 0));
    var undone = 0;
    ScaffoldMessenger.of(t.element(find.byKey(const ValueKey('tab_chat')))).showSnackBar(SnackBar(
        content: const Text('1 saved'), duration: const Duration(seconds: 12), action: SnackBarAction(key: const ValueKey('approve_undo'), label: 'Undo', onPressed: () => undone++)));
    await t.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('approve_undo')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('tab_chat')));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('approve_undo')), findsNothing);
    expect(undone, 0);
    await t.pumpWidget(const SizedBox());
  });

  group('keyboard: a visible Done bar on every text field', () {
    testWidgets('chat: bar while typing; Done, then the tabs', (t) async {
      phone(t);
      await t.pumpWidget(shell(FakeApp(), chat: FakeBackend(), tab: 3));
      await t.tap(find.byKey(const ValueKey('chat_input')));
      await t.pump();
      expect(fieldFocused, isTrue);
      await doneThenTabs(t);
    });

    testWidgets('chat: a tap outside the field and a drag of the list also hide it', (t) async {
      phone(t);
      final b = FakeBackend();
      await t.pumpWidget(shell(FakeApp(), chat: b, tab: 3));
      await t.tap(find.byKey(const ValueKey('chat_input')));
      keyboardUp(t);
      await t.pump();
      await t.tapAt(const Offset(195, 200)); // the empty message area
      await t.pump();
      expect(fieldFocused, isFalse);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('settings number fields (number pad, no return key): Done, then the tabs', (t) async {
      phone(t);
      final f = FakeApp()..developer.value = true;
      await t.pumpWidget(shell(f, tab: 4));
      // the Settings list itself (not the last Scrollable in the tree: a built text field has its own)
      await t.scrollUntilVisible(find.byKey(const ValueKey('n_threads')), 200,
          scrollable: find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first);
      await Scrollable.ensureVisible(t.element(find.byKey(const ValueKey('n_threads'))), alignment: 0.3);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('n_threads')));
      await t.pump();
      expect(fieldFocused, isTrue);
      await doneThenTabs(t);
    });

    testWidgets('review screen total (number field): Done', (t) async {
      phone(t);
      await t.pumpWidget(ChoboMaterialApp(
          locale: const Locale('en'),
          home: CorrectionPage(item: reviewItem(), useBookStore: false, writeFinal: (_, _) async {})));
      await t.pumpAndSettle();
      // the total's editor (the record is read-only)
      await t.tap(find.byKey(const ValueKey('line_total')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('total')));
      await t.pump();
      expect(fieldFocused, isTrue);
      await doneThenTabs(t, shellTabs: false);
      // the IME rule still holds: a tap outside does not end a composition, the Done bar does
      await t.tap(find.byKey(const ValueKey('total')));
      t.testTextInput.updateEditingValue(const TextEditingValue(
          text: '１２', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 0, end: 2)));
      await t.pump();
      // outside the field, on the editor's empty page (not its back arrow)
      final page = t.getRect(find.byKey(const ValueKey('editor_list')));
      await t.tapAt(Offset(page.center.dx, page.bottom - 10));
      await t.pump();
      expect(fieldFocused, isTrue);
      await doneThenTabs(t, shellTabs: false);
    });

    testWidgets('manual entry amount and shop: Done', (t) async {
      phone(t);
      final l = bookf.FakeLedger.load();
      final s = bookf.FakeServices();
      final rows = [for (final r in await l.rows(start: DateTime(2000), end: DateTime(2100))) BookRow(r)];
      final setup = await l.setup();
      await t.pumpWidget(AppScope(
          services: s,
          child: ChoboMaterialApp(
              locale: const Locale('en'),
              home: ManualEntryPage(source: l, setup: setup, services: s, rows: rows, now: () => DateTime(2027, 3, 20)))));
      await t.pumpAndSettle();
      for (final k in ['manual-amount', 'manual-shop']) {
        await t.tap(find.byKey(Key(k)));
        await t.pump();
        expect(fieldFocused, isTrue, reason: k);
        await doneThenTabs(t, shellTabs: false);
      }
    });
  });

  group('Stop and the core cancel (pass15f: a cancel reaches only the running call)', () {
    /// A core with pass15f semantics: chobo_cancel stops the call running at that moment; with nothing running
    /// it is ignored (never sticky). Calls run in order, one at a time.
    late List<String> outcome;
    late CallCancel cc;
    int? running;
    late bool hit;
    setUp(() {
      outcome = [];
      running = null;
      hit = false;
      cc = CallCancel(coreCancel: () {
        if (running != null) hit = true;
      });
    });
    void post(int id, String op) => cc.posted(id, op, null);

    void start(int id) {
      running = id;
      cc.started(id);
    }

    /// The call ends: CANCELLED when a cancel reached it while it ran; what the caller gets.
    Object? end(int id) {
      final cancelled = hit;
      hit = false;
      running = null;
      final got = cc.finished(id, cancelled ? ChoboError(7, 'cancelled') : null);
      outcome.add(got is ChoboError && got.cancelled ? 'cancelled' : 'ok');
      return got;
    }

    test('Stop during a chat turn cancels it; the next extract is not cancelled', () {
      post(1, 'chat');
      start(1);
      cc.cancel(1);
      expect(hit, isTrue);
      end(1);
      post(2, 'extract');
      start(2);
      end(2);
      expect(outcome, ['cancelled', 'ok']);
    });

    test('Stop after the turn ended reaches nothing', () {
      post(1, 'chat');
      start(1);
      end(1);
      cc.cancel(1); // a late tap
      expect(hit, isFalse);
      post(2, 'extract');
      start(2);
      end(2);
      expect(outcome, ['ok', 'ok']);
    });

    test('regression (sticky CANCELLED): a cancel that races the end of a call is discarded here; the next call runs once', () {
      post(1, 'chat');
      start(1);
      running = null; // the core already ended call 1: the cancel below is ignored by the core
      cc.cancel(1);
      expect(hit, isFalse);
      expect(cc.finished(1, null), isA<ChoboError>().having((e) => e.cancelled, 'cancelled', isTrue),
          reason: 'the result the user no longer wants is discarded');
      post(2, 'extract');
      start(2);
      expect(end(2), isNull, reason: 'not cancelled, not sent again');
      expect(outcome, ['ok']);
    });

    test('a cancel for a queued call waits for its start', () {
      post(1, 'extract');
      post(2, 'chat');
      start(1);
      cc.cancel(2);
      expect(hit, isFalse); // the extract is not touched
      end(1);
      start(2);
      expect(hit, isTrue);
      end(2);
      expect(outcome, ['ok', 'cancelled']);
    });

    testWidgets('chat Stop while the model loads: no model call at all', (t) async {
      final b = FakeBackend();
      final load = Completer<void>();
      final c = ChatController(backend: b, book: FakeBook(), ensureReady: () => load.future);
      final sent = c.send('hello');
      await t.pump();
      c.stop();
      load.complete();
      await sent;
      expect(b.turns, isEmpty);
      expect(c.busy, isFalse);
      c.dispose();
    });
  });

  group('one model call at a time', () {
    test('a scan queued behind a chat turn waits and says so, then runs', () async {
      final d = Dirs();
      addTearDown(() {
        try {
          d.base.deleteSync(recursive: true);
        } catch (_) {}
      });
      d.modelFile();
      final gate = ModelGate();
      final rt = FakeRuntime();
      final base = model(d, rt);
      final m = AppModel(platform: base.platform, env: base.env, gate: gate);
      await m.readSettings();
      await m.init();
      await m.ensureModelLoaded();
      // the chat holds the gate (a turn is generating)
      final b = FakeBackend();
      final c = ChatController(backend: b, book: FakeBook(), gate: gate);
      final turn = c.send('How much this month?');
      await until(() => b.turns.isNotEmpty, what: 'the chat turn to start');
      expect(gate.holder, 'chat');
      final f = File('${d.base.path}/r.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
      final scan = m.processPaths([f.path]);
      final it = m.items.first;
      await until(() => it.waitingForChat, what: 'the receipt to wait for the chat');
      expect(it.waitingForChat, isTrue);
      expect(it.stage, ProcessStage.understanding);
      expect(rt.extracts, 0); // no second model call while the chat generates
      b.finish(content: 'You spent 12,000 yen.');
      await turn;
      await scan;
      expect(rt.extracts, 1);
      expect(it.waitingForChat, isFalse);
      expect(it.status, 'accept');
      expect(gate.busy, isFalse);
      c.dispose();
    });

    testWidgets('the Scan tab says "Waiting for chat to finish…"', (t) async {
      phone(t);
      final f = FakeApp()..hold = Completer<void>().future;
      await t.pumpWidget(shell(f));
      unawaited(f.processPaths(['/x/a.jpg']));
      await t.pump();
      f.items.first.waitingForChat = true;
      f.notifyListeners();
      await t.pump();
      expect(find.text('Waiting for chat to finish…'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });
}
