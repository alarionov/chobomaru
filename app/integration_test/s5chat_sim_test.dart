// Step 5 (owner's iPhone report: "UI is blocked when talking to the model"), iOS simulator, real model on
// the CPU with the v3b adapter (tools/s5chat-sim.sh). Synthetic data only (synth1).
// The REAL software keyboard is used (the test text input is unregistered; the simulator has no hardware
// keyboard attached), because a hardware keyboard hides the bug: the keyboard covered the tab bar and
// nothing dismissed it.
//  1. chat: keyboard up -> the Done bar; Done -> keyboard down, tabs reachable;
//  2. a chat turn: switch tabs during the reply (screenshots);
//  3. Stop a turn; the next turn is not cancelled;
//  4. a receipt queued behind a chat turn ("Waiting for chat to finish…"), then processed;
//  5. the review screen's total field (number pad + Done bar) and manual entry (Done bar).
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const adapterSrc = String.fromEnvironment('CHOBO_ADAPTER_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_S5 $s');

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

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 900}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 400);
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

HomePageState home(WidgetTester t) => t.state<HomePageState>(find.byType(HomePage));

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

bool get fieldFocused {
  final f = FocusManager.instance.primaryFocus;
  return f != null && f is! FocusScopeNode;
}

/// Focus [field] with the real keyboard, check the bar, tap Done, check the keyboard went down.
Future<void> keyboardRound(WidgetTester t, Finder field, String name, {bool tabs = true}) async {
  await tap(t, field, settleMs: 300);
  await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard ($name)', seconds: 20);
  await idle(t, 800);
  final bar = find.byKey(const ValueKey('keyboard_bar')).evaluate().isNotEmpty;
  final navTop = tabs ? t.getRect(find.byType(NavigationBar)).top : null;
  final screenH = t.view.physicalSize.height / t.view.devicePixelRatio;
  log('KEYBOARD $name up: inset=${keyboardInset(t).toStringAsFixed(0)} bar=$bar navTop=$navTop '
      'tabs_covered=${navTop == null ? null : navTop >= screenH - keyboardInset(t)}');
  await shot(t, '$name-keyboard-up');
  await tap(t, find.byKey(const ValueKey('keyboard_done')), settleMs: 300);
  await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down ($name)', seconds: 20);
  await idle(t, 600);
  log('KEYBOARD $name done: focused=$fieldFocused inset=${keyboardInset(t)}');
  await shot(t, '$name-keyboard-done');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('step 5: tabs, keyboard, Stop, queue behind chat', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    Directory('${docs.path}/models').createSync(recursive: true);
    final modelLink = Link('${docs.path}/models/$modelFileName');
    if (!modelLink.existsSync()) modelLink.createSync(modelSrc);
    File(adapterSrc).copySync('${docs.path}/models/$adapterFileName');
    final tmp = Directory('${(await getTemporaryDirectory()).path}/s5')..createSync(recursive: true);
    String copy(String n, String as) => (File('$imagesDir/$n.jpg').copySync('${tmp.path}/$as')).path;

    t.testTextInput.unregister(); // the real iOS keyboard from here on
    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    await m.setPref('last_tab', 3);
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
    await skipOnboarding(t);
    // ---- tabs while the model LOADS
    await idle(t, 500);
    if (m.modelLoading) {
      for (final (i, k) in ['tab_book', 'tab_summary', 'tab_chat'].indexed) {
        await tap(t, find.byKey(ValueKey(k)), settleMs: 300);
        log('TAB during load: $k -> tab=${home(t).tab} loading=${m.modelLoading}');
        if (i == 0) await shot(t, '00-book-during-load');
      }
    }
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load');
    log('load: ${m.loadInfo.split('\n').take(3).join(' / ')}');

    final input = find.byKey(const ValueKey('chat_input'));
    final gate = ModelGate.instance;
    TextEditingController ctl() => t.widget<TextField>(input).controller!;
    Future<void> say(String q) async {
      ctl().text = q;
      await idle(t, 200);
      await tap(t, find.byKey(const ValueKey('chat_send')), settleMs: 200);
    }

    bool thinking() => find.byKey(const ValueKey('chat_thinking')).evaluate().isNotEmpty;

    // ---- 1. chat keyboard
    await tap(t, find.byKey(const ValueKey('tab_chat')), settleMs: 300);
    await keyboardRound(t, input, '01-chat');
    await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 300);
    log('TAB after Done: tab=${home(t).tab}');
    await tap(t, find.byKey(const ValueKey('tab_chat')), settleMs: 300);

    // ---- 2. a chat turn; tabs during the reply
    final sw = Stopwatch()..start();
    await say('How much did I spend this month?');
    log('after send: keyboard inset=${keyboardInset(t)} focused=$fieldFocused thinking=${thinking()}');
    await shot(t, '02-chat-thinking');
    for (final k in ['tab_book', 'tab_summary', 'tab_scan']) {
      await tap(t, find.byKey(ValueKey(k)), settleMs: 300);
      log('TAB during reply: $k -> tab=${home(t).tab} chat_busy=${gate.holder == 'chat'} t=${sw.elapsedMilliseconds}');
      await shot(t, '03-during-reply-${k.substring(4)}');
    }
    await tap(t, find.byKey(const ValueKey('tab_chat')), settleMs: 300);
    await waitFor(t, () => !thinking(), 'turn 1', seconds: 600);
    log('TURN1 done in ${sw.elapsedMilliseconds} ms');
    await shot(t, '04-chat-reply');

    // ---- 3. Stop, then a turn that must not be cancelled
    await say('Tell me in detail about my spending on food, drinks and transport this year, every category please.');
    await waitFor(t, () => thinking(), 'turn 2 start', seconds: 30);
    await idle(t, 2500);
    await shot(t, '05-before-stop');
    await tap(t, find.byKey(const ValueKey('chat_stop')), settleMs: 300);
    await waitFor(t, () => !thinking(), 'stopped', seconds: 120);
    final c = find.byType(Text).evaluate().map((e) => (e.widget as Text).data ?? '').where((s) => s.contains('Stopped')).toList();
    log('STOP: stopped bubbles=${c.length}');
    await shot(t, '06-stopped');
    sw.reset();
    await say('hello');
    await waitFor(t, () => !thinking(), 'turn after stop', seconds: 600);
    final err = find.byIcon(Icons.error_outline).evaluate().length;
    final stoppedAfter = find.byIcon(Icons.stop_circle_outlined).evaluate().length;
    log('AFTER STOP: next turn done in ${sw.elapsedMilliseconds} ms, stop icons=$stoppedAfter (1 = only the stopped one), errors=$err');
    await shot(t, '07-next-turn-ok');

    // ---- 4. a receipt queued behind a chat turn
    await say('How much did I spend last month?');
    await waitFor(t, () => gate.holder == 'chat', 'chat holds the gate', seconds: 60);
    await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 300);
    src.next.add(copy('synth1', 'synth1.jpg'));
    await tap(t, find.byKey(const ValueKey('take_photo')));
    await tap(t, find.byKey(const ValueKey('scan_done')));
    var sawWaiting = false;
    String? waitingText;
    await waitFor(t, () {
      if (m.items.isNotEmpty && m.items.first.waitingForChat && !sawWaiting) {
        sawWaiting = true;
        waitingText = find.text('Waiting for chat to finish…').evaluate().isNotEmpty ? 'shown' : 'not on screen';
      }
      return sawWaiting || (m.items.isNotEmpty && m.items.first.finished) || gate.holder != 'chat';
    }, 'receipt waits or chat ends', seconds: 300);
    log('QUEUE: waitingForChat seen=$sawWaiting text=$waitingText gate=${gate.holder}');
    if (sawWaiting) await shot(t, '08-scan-waiting-for-chat');
    await waitFor(t, () => m.items.isNotEmpty && m.items.first.finished, 'receipt', seconds: 900);
    final it = m.items.first;
    log('RECEIPT: status=${it.status} extract_ms=${it.extractMs} total_ms=${it.totalMs} error=${it.error}');
    await shot(t, '09-receipt-done');

    // ---- 5. review total (number pad) and manual entry
    await tap(t, find.byKey(ValueKey('item_${it.imagePath}')), settleMs: 1500);
    FocusManager.instance.primaryFocus?.unfocus();
    await idle(t, 800);
    await reveal(t, 'total'); // the total's line editor (the review screen itself has no text field)
    await keyboardRound(t, find.byKey(const ValueKey('total')), '10-review-total', tabs: false);
    while (find.byType(BackButton).evaluate().isNotEmpty) {
      await tap(t, find.byType(BackButton));
    }
    await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 500);
    await tap(t, find.byKey(const Key('book-add')), settleMs: 1200);
    await keyboardRound(t, find.byKey(const Key('manual-amount')), '11-manual-amount', tabs: false);
    while (find.byType(BackButton).evaluate().isNotEmpty) {
      await tap(t, find.byType(BackButton));
    }
    // a "discard this entry?" dialog may be up after Back on manual entry: dismiss it, then the tabs
    for (var i = 0; i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
      await tap(t, find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton)).first);
    }
    log('END dialogs=${find.byType(AlertDialog).evaluate().length} tab=${find.byType(HomePage).evaluate().isEmpty ? null : home(t).tab}');
  });
}
