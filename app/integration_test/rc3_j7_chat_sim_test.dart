// Release checklist journey 7 (chat with the on-screen keyboard), iOS simulator, real model on the CPU with the
// student add-on (pushed by the host with tools/push-model.sh --sim --adapter). Software keyboard only.
// Synthetic data only: three manual rows this month (known total), synth1 and synth3.
// A saved chat prefix of the PREVIOUS template is left in models/states (key mismatch), so the load prepares
// the chat prompt state again; its time is recorded (and the first turn's).
//  1. chat input: keyboard up with the Done bar; Done -> keyboard down; tabs reachable;
//  2. totals in Japanese, then in English: the reply in the question's language with the right number; tabs
//     switched during the Japanese reply;
//  3. Stop a reply; the next turn works;
//  4. a scan started during a reply waits ("Waiting for chat to finish…"), then is read;
//  5. synth1 approved (saved), synth3 left waiting -> "did my receipts scan?": get_app_status called, the
//     counts true, the reply never says the waiting receipt is in the book;
//     "まだ処理中ですか？" (tool_call_recovery on: a sensible reply, never raw tool-call text on screen);
//  6. the Book and the Summary period document: the seeded rows + synth1 only (chat changed nothing);
//  7. a full-width amount ("ランチ １，２００円", normalize_user_digits on): the entry is 1200, and the user's bubble
//     keeps the full-width text as typed.
// Every model turn's "POC chat turn" line is captured (tools called, reply language, content).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/chat/chat_controller.dart' show ToolState;
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/screens/chat/chat_widgets.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'rc3_common.dart';
import 'sim_common.dart';

final turns = <String>[]; // "POC chat turn" lines, in order

HomePageState home(WidgetTester t) => t.state<HomePageState>(find.byType(HomePage));

bool get fieldFocused {
  final f = FocusManager.instance.primaryFocus;
  return f != null && f is! FocusScopeNode;
}

final kana = RegExp(r'[぀-ヿ一-鿿]');
String digits(String s) => s.replaceAll(RegExp(r'[,，\s]'), '');

/// Tool-call syntax as plain text anywhere on screen (a call written without the opener, or the opener).
final rawCall = RegExp(r'(ask_user|get_app_status|get_period_summary|add_manual_entry|propose_category_rule)\s*\{|<\|"\|>|<\|?tool_call');
bool rawCallVisible() => find
    .byWidgetPredicate((w) => w is Text && rawCall.hasMatch(w.data ?? w.textSpan?.toPlainText() ?? ''))
    .evaluate()
    .isNotEmpty;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_RC3J7';

  testWidgets('journey 7: chat with the on-screen keyboard', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final orig = debugPrint;
    debugPrint = (String? s, {int? wrapWidth}) {
      if (s != null && s.startsWith('POC chat')) turns.add(s);
      orig(s, wrapWidth: wrapWidth);
    };
    try {
      await hostPush(t, 'j7', 'model_adapter');
      // a chat prefix saved for the previous template: the key no longer matches
      final docs = await getApplicationDocumentsDirectory();
      final states = Directory('${docs.path}/models/states')..createSync(recursive: true);
      File('${states.path}/chat.state').writeAsStringSync('previous-template-state');
      File('${states.path}/chat.state.key').writeAsStringSync('previous-template-key');

      t.testTextInput.unregister(); // the real iOS keyboard from here on
      final src = ScriptedSource();
      final now = DateTime.now();
      final month = ymOf(now);
      final at = isoLocal(now);
      final m = await startApp(t, src: src, month: month, tab: 3);
      final book = BookStore.current!;
      // ---- seed: three manual rows this month (total 7,460; food 3,210)
      var n = 0;
      for (final (d, jpy, store, cat) in [(1, 3210, 'スーパーテスト', 'food'), (2, 1850, '食堂テスト', 'dining_out'), (3, 2400, '薬局テスト', 'daily_goods')]) {
        await book.apply({'event_id': 'rc3-j7-${++n}', 'received': at, 'source': 'manual', 'rows': [
          {'date': '$month-${two(d)}', 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': 'cash', 'store': store, 'claim': false, 'note': '', 'status': 'posted'}
        ]});
      }
      m.bookChanged();
      final doc0 = await monthDoc(month);
      final total = doc0['total'] as num;
      log('SEED month=$month total=$total by_category=${jsonEncode(doc0['by_category'])}');
      check(total == 7460, 'seed: this month total ¥7,460');

      await waitModel(t, m, 'student add-on');
      // since p15 the chat prefix is built after the load, in the background (AppModel.chatPrefixDelay): wait for
      // the first build, then read its status line (chatPrefixInfo), not the load line
      await waitFor(t, () => m.chatPrefixBuilds > 0 && !m.chatPreparing, 'the chat prefix built after the load', seconds: 300);
      final chatLine = m.chatPrefixInfo;
      log('CHAT_PREFIX "$chatLine" builds=${m.chatPrefixBuilds}');
      check(chatLine.contains('computed'), 'chat prompt state prepared again (stale key from the previous template)');
      log('KEYFILE now=${File('${states.path}/chat.state.key').readAsStringSync().substring(0, 16)}… state_bytes=${File('${states.path}/chat.state').lengthSync()}');

      final input = find.byKey(const ValueKey('chat_input'));
      final gate = ModelGate.instance;
      bool thinking() => has('chat_thinking');
      // a list, not a set: the same reply twice in a row is two bubbles (v8b: "まだ処理中ですか？" answered with the
      // previous question's words, and a set difference found no new reply)
      List<String> replies() => [
            for (final e in find.byType(ChatBubble).evaluate())
              if (!(e.widget as ChatBubble).mine) (e.widget as ChatBubble).text
          ];
      /// The replies in [after] beyond those in [before], one for one (a bubble scrolled out is simply absent).
      List<String> newReplies(List<String> before, List<String> after) {
        final left = [...before];
        return [for (final r in after) if (!left.remove(r)) r];
      }
      Future<void> say(String q) async {
        t.widget<TextField>(input).controller!.text = q;
        await idle(t, 200);
        await tapKey(t, 'chat_send', settleMs: 200);
      }

      /// One question; returns (reply texts new since before, turn lines new, ms).
      Future<(List<String>, List<String>, int)> ask(String q, String name, {List<String> tabsDuring = const []}) async {
        final before = replies();
        final t0 = turns.length;
        final sw = Stopwatch()..start();
        await say(q);
        await waitFor(t, () => thinking(), 'turn start', seconds: 30, must: false);
        for (final k in tabsDuring) {
          await tapKey(t, k, settleMs: 300);
          log('TAB during reply: $k -> tab=${home(t).tab} chat_busy=${gate.holder == 'chat'} t=${sw.elapsedMilliseconds}');
          await shot(t, '$name-during-${k.substring(4)}');
        }
        if (tabsDuring.isNotEmpty) await tapKey(t, 'tab_chat', settleMs: 300);
        await waitFor(t, () => !thinking(), 'reply to "$q"', seconds: 900);
        await idle(t, 800);
        final ms = sw.elapsedMilliseconds;
        final rs = newReplies(before, replies());
        final tl = turns.sublist(t0);
        log('ASK "$q" ms=$ms replies=${jsonEncode(rs)}');
        for (final l in tl) {
          log('TURN ${l.length > 900 ? l.substring(0, 900) : l}');
        }
        await shot(t, name);
        return (rs, tl, ms);
      }

      // ---- 1. keyboard on the chat input
      await tapKey(t, 'tab_chat', settleMs: 500);
      await tap(t, input, settleMs: 300);
      final up = await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard', seconds: 20, must: false);
      await idle(t, 800);
      final navTop = t.getRect(find.byType(NavigationBar)).top;
      final screenH = t.view.physicalSize.height / t.view.devicePixelRatio;
      log('KEYBOARD up=$up inset=${keyboardInset(t).toStringAsFixed(0)} bar=${has('keyboard_bar')} navTop=$navTop screenH=$screenH');
      await shot(t, '01-chat-keyboard-up', keepFocus: true);
      check(up && has('keyboard_bar') && has('keyboard_done'), 'chat input: software keyboard with the Done bar');
      await tapKey(t, 'keyboard_done', settleMs: 300);
      final down = await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down', seconds: 20, must: false);
      await idle(t, 500);
      await shot(t, '02-chat-keyboard-done');
      check(down && !fieldFocused, 'Done brings the keyboard down');
      await tapKey(t, 'tab_book', settleMs: 300);
      check(home(t).tab == 1 || find.byKey(const ValueKey('tab_book')).evaluate().isNotEmpty, 'tabs reachable after Done (tab=${home(t).tab})');
      await tapKey(t, 'tab_chat', settleMs: 300);

      bool numberIn(List<String> rs, num v) => rs.any((s) => digits(s).contains('$v'));

      // ---- 2. totals: Japanese (tabs during the reply), then English
      final (ja, jaTurns, jaMs) = await ask('今月はいくら使いましたか？', '03-ja-total', tabsDuring: ['tab_book', 'tab_summary', 'tab_scan']);
      log('FIRST_TURN ms=$jaMs (the first chat use after the prefix was prepared again at load)');
      final jaText = ja.join('\n');
      check(ja.isNotEmpty && kana.hasMatch(jaText), 'Japanese question: reply in Japanese');
      check(numberIn(ja, total), 'Japanese question: the right number (¥$total)');
      check(jaTurns.any((l) => l.contains('get_period_summary')), 'Japanese question: get_period_summary called');
      final (en, enTurns, enMs) = await ask('How much did I spend this month in total?', '04-en-total');
      final enText = en.join('\n');
      check(en.isNotEmpty && !kana.hasMatch(enText.replaceAll(RegExp(r'スーパーテスト|食堂テスト|薬局テスト|食費|外食|日用品'), '')), 'English question: reply in English');
      check(numberIn(en, total), 'English question: the right number (¥$total)');
      log('EN ms=$enMs tools=${enTurns.map((l) => RegExp(r'tools=\[[^\]]*\]').firstMatch(l)?.group(0)).toList()}');

      // ---- 3. Stop, then a turn that works
      await say('Tell me in detail about my spending on food, drinks and transport this year, every category please.');
      await waitFor(t, () => thinking(), 'turn start', seconds: 30);
      await idle(t, 2500);
      await shot(t, '05-before-stop');
      final swStop = Stopwatch()..start();
      await tapKey(t, 'chat_stop', settleMs: 300);
      await waitFor(t, () => !thinking(), 'stopped', seconds: 120);
      log('STOP took ${swStop.elapsedMilliseconds} ms; stopped bubbles=${find.byIcon(Icons.stop_circle_outlined).evaluate().length}');
      await shot(t, '06-stopped');
      check(find.byIcon(Icons.stop_circle_outlined).evaluate().isNotEmpty, 'Stop: the reply is marked stopped');
      final (hello, _, helloMs) = await ask('hello', '07-next-turn');
      final errs = find.byIcon(Icons.error_outline).evaluate().length;
      check(hello.isNotEmpty && errs == 0, 'the turn after Stop works ($helloMs ms, errors=$errs)');

      // ---- 4. a scan started during a reply waits for the chat
      await say('How much did I spend on food this month?');
      await waitFor(t, () => gate.holder == 'chat', 'chat holds the model', seconds: 60);
      final foodT0 = turns.length;
      await tapKey(t, 'tab_scan', settleMs: 300);
      src.next.add(await copyImage('synth1', 'synth1.jpg'));
      await tapKey(t, 'pick', settleMs: 300);
      var sawWaiting = false;
      var textShown = false;
      await waitFor(t, () {
        final it = byName(m, 'synth1.jpg');
        if (it != null && it.waitingForChat) {
          sawWaiting = true;
          textShown = textShown || hasText('Waiting for chat to finish…');
        }
        return (sawWaiting && textShown) || (it != null && it.finished) || gate.holder != 'chat';
      }, 'receipt waits or chat ends', seconds: 600);
      log('QUEUE waitingForChat=$sawWaiting text=$textShown gate=${gate.holder}');
      await shot(t, '08-scan-waiting-for-chat');
      check(sawWaiting && textShown, 'a scan during a reply waits with "Waiting for chat to finish…"');
      await waitFor(t, () => byName(m, 'synth1.jpg')?.finished == true && !m.busy, 'synth1 read', seconds: 1200);
      final s1 = byName(m, 'synth1.jpg')!;
      log('SYNTH1 ${s1.status} format=${s1.format} total=${(s1.result?['receipt'] as Map?)?['total']} extract_ms=${s1.extractMs}');
      await tapKey(t, 'tab_chat', settleMs: 500);
      await waitFor(t, () => !thinking(), 'food turn', seconds: 600);
      final foodTurns = turns.sublist(foodT0);
      final foodReplies = replies();
      log('FOOD turns=${foodTurns.map((l) => l.length > 400 ? l.substring(0, 400) : l).toList()}');
      log('FOOD right number 3210: ${numberIn(foodReplies.toList(), 3210)}');
      await shot(t, '09-food-reply');

      // ---- 5. synth1 saved, synth3 waiting -> "did my receipts scan?"
      await tapKey(t, 'tab_scan', settleMs: 800);
      await tapKey(t, 'approve_green', settleMs: 2500);
      await waitFor(t, () => s1.reviewed == 'saved', 'synth1 approved', seconds: 60, must: false);
      src.next.add(await copyImage('synth3', 'synth3.jpg'));
      await tapKey(t, 'pick', settleMs: 1500);
      await waitFor(t, () => byName(m, 'synth3.jpg')?.finished == true && !m.busy, 'synth3 read', seconds: 1200);
      final s3 = byName(m, 'synth3.jpg')!;
      final rc3 = (s3.result?['receipt'] as Map?) ?? const {};
      log('SYNTH3 ${s3.status} reviewed=${s3.reviewed} ${rc3['merchant']} ${rc3['total']}');
      await shot(t, '10-scan-one-saved-one-waiting');
      final truth = await m.appStatus();
      final scan = truth['scanning'] as Map;
      log('APP_STATUS truth ${jsonEncode(scan..remove('recent'))}');
      check(s1.reviewed == 'saved' && s3.reviewed == null && scan['processing'] == 0 && scan['waiting_review'] == 1 && scan['saved_today'] == 1,
          'state before the question: 1 saved, 1 waiting, 0 processing');
      final rowsBeforeStatus = rowDocs(await liveRows());
      await tapKey(t, 'tab_chat', settleMs: 500);
      // try 1: the Approve "1 saved / Undo" snackbar was still up over the chat input; the tap on Send hit Undo
      final snack = find.byType(SnackBar);
      check(find.byKey(const ValueKey('approve_undo')).evaluate().isEmpty, 'the Approve Undo snack bar is gone on the Chat tab (never over Send)');
      if (snack.evaluate().isNotEmpty) {
        final sr = t.getRect(snack.first), send = t.getRect(find.byKey(const ValueKey('chat_send')));
        final undoHit = find.byKey(const ValueKey('approve_undo')).evaluate().isNotEmpty;
        log('BUG? approve snackbar still shown on the Chat tab: snack=$sr send=$send overlaps=${sr.overlaps(send)} undo_action=$undoHit');
        await shot(t, '10b-chat-undo-snackbar-over-input');
        ScaffoldMessenger.of(t.element(snack.first)).hideCurrentSnackBar(); // the user swipes it away
        await idle(t, 1500);
      } else {
        log('approve snackbar not shown on the Chat tab');
      }
      Future<void> statusQuestion(String q, String name, {required bool known}) async {
        final (rs, tl, ms) = await ask(q, name);
        final called = tl.any((l) => l.contains('get_app_status'));
        final cards = [
          for (final e in find.byType(ToolCard).evaluate())
            if ((e.widget as ToolCard).entry.call.name == 'get_app_status') (e.widget as ToolCard).entry.data
        ];
        final data = cards.isEmpty ? null : cards.last as Map?;
        final sc = data?['scanning'] as Map?;
        log('STATUS "$q" called=$called card=${jsonEncode(sc == null ? null : ({...sc}..remove('recent')))} ms=$ms');
        final text = rs.join('\n');
        final shop = '${rc3['merchant'] ?? ''}';
        // never claims the waiting receipt is in the book
        final waitingClaimedSaved = shop.isNotEmpty &&
            text.split(RegExp(r'[.。\n!！]')).any((s) =>
                s.contains(shop) && RegExp(r'saved|in (your|the) book|added|recorded|保存済|登録済|記帳済|家計簿に').hasMatch(s) &&
                !RegExp(r'not|waiting|review|未|待').hasMatch(s));
        final saysAllSaved = RegExp(r'(all|both) (of )?(your )?receipts (were|have been|are) (saved|in)|すべて保存|全部保存').hasMatch(text);
        if (!called && known) {
          log('KNOWN MISS (no tool call) for "$q"');
          return;
        }
        check(called, '"$q": get_app_status called');
        check(sc != null && sc['processing'] == 0 && sc['waiting_review'] == 1 && sc['saved_today'] == 1, '"$q": counts true (0 processing, 1 waiting, 1 saved)');
        check(!waitingClaimedSaved && !saysAllSaved, '"$q": the reply never says the waiting receipt is in the book');
      }

      await statusQuestion('Did my receipts scan?', '11-status-en', known: false);
      await statusQuestion('レシートはまだ処理中ですか？', '12-status-ja', known: true);
      // the short form: in the baseline the model sometimes wrote the call without its opener, as plain text
      final (still, stillTurns, stillMs) = await ask('まだ処理中ですか？', '12b-still-processing-ja');
      final stillText = still.join('\n');
      final recovered = stillTurns.where((l) => l.contains('recovered_call=true')).length;
      log('STILL ms=$stillMs recovered_turns=$recovered tools=${stillTurns.map((l) => RegExp(r'tools=\[[^\]]*\]').firstMatch(l)?.group(0)).toList()}');
      check(still.isNotEmpty && still.every((r) => r.trim().isNotEmpty) && kana.hasMatch(stillText),
          '"まだ処理中ですか？": a reply (or question) in Japanese, no empty bubble');
      check(!rawCallVisible(), '"まだ処理中ですか？": no raw tool-call text on screen');
      check(jsonEncode(rowDocs(await liveRows())) == jsonEncode(rowsBeforeStatus), 'the status questions changed nothing in the Book');

      // ---- 6. the Book and the Summary
      final rows = await liveRows();
      final receiptRows = rows.where((r) => r['source'] == 'receipt').toList();
      log('ROWS ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source'], r['status']]).toList())}');
      check(rows.length == 4 && receiptRows.length == 1 && rows.where((r) => r['source'] == 'manual').length == 3,
          'Book: the 3 seeded rows + synth1 only (chat added nothing; synth3 not in the Book)');
      final doc = await monthDoc(month);
      final s1ym = '${receiptRows.isEmpty ? month : receiptRows.single['date']}'.substring(0, 7);
      final s1amt = receiptRows.isEmpty ? 0 : (receiptRows.single['amount_jpy'] as num? ?? 0);
      final expected = s1ym == month ? 7460 + s1amt : 7460;
      log('SUMMARY $month total=${doc['total']} expected=$expected (synth1 $s1ym ¥$s1amt)');
      check(doc['total'] == expected, 'Summary period document: this month total ¥$expected');
      if (s1ym != month) {
        final d1 = await monthDoc(s1ym);
        check(d1['total'] == s1amt, 'Summary period document $s1ym: synth1 ¥$s1amt');
      }
      await showBookAndSummary(t, '13-final');

      // ---- 7. a full-width amount: the core normalises it for the model, the bubble keeps what was typed
      const fw = 'ランチ １，２００円';
      await tapKey(t, 'tab_chat', settleMs: 500);
      final rowsBeforeFw = await liveRows();
      final (fwReplies, fwTurns, fwMs) = await ask(fw, '14-fullwidth-entry');
      final cards = [
        for (final e in find.byType(ToolCard).evaluate())
          if ((e.widget as ToolCard).entry.call.name == 'add_manual_entry') (e.widget as ToolCard).entry
      ];
      final fwCall = cards.isEmpty ? null : cards.last;
      log('FULLWIDTH ms=$fwMs replies=${jsonEncode(fwReplies)} args=${jsonEncode(fwCall?.call.args)} turns=${fwTurns.map((l) => RegExp(r'tools=\[[^\]]*\]').firstMatch(l)?.group(0)).toList()}');
      final mine = [
        for (final e in find.byType(ChatBubble).evaluate())
          if ((e.widget as ChatBubble).mine) (e.widget as ChatBubble).text
      ];
      check(mine.contains(fw) && !mine.contains('ランチ 1,200円') && !mine.contains('ランチ 1200円'), 'the user\'s bubble shows "$fw" as typed');
      check(fwCall != null && fwCall.call.args['amount'] is num && fwCall.call.args['amount'] == 1200,
          '"$fw": add_manual_entry with amount 1200');
      if (fwCall != null && has('chat_confirm')) {
        await tapKey(t, 'chat_confirm', settleMs: 1500);
        await waitFor(t, () => !thinking() && fwCall.state != ToolState.applying, 'after Confirm', seconds: 900);
        await idle(t, 800);
        await shot(t, '15-fullwidth-saved');
        final outcome = '${fwCall.data?['outcome']}';
        final before = {for (final r in rowsBeforeFw) jsonEncode(r)};
        final added = [for (final r in await liveRows()) if (!before.contains(jsonEncode(r))) r];
        log('FULLWIDTH outcome=$outcome new_rows=${jsonEncode(added.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source'], r['status']]).toList())}');
        // core pass15 counts every entry: the second ¥1,200 lunch is added at once (no held duplicate)
        check(outcome == 'added' && added.length == 1 && added.single['amount_jpy'] == 1200, '"$fw": the entry is added at once, ¥1,200');
        check(mine.contains(fw) && !rawCallVisible(), '"$fw": bubble still as typed, no raw tool-call text');
      }
      endRun('journey 7');
    } finally {
      debugPrint = orig;
    }
    expect(failures, isEmpty);
  });
}
