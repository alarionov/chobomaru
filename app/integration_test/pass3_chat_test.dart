// Snapshot 2, chat on the iOS simulator with the real model (CPU): the core's household template.
// A fresh book gets synthetic manual rows (this month and last month); then chat turns:
//   summary-ja (get_period_summary), rule-ja (propose_category_rule -> Confirm), manual-ja
//   (add_manual_entry -> Confirm), summary-en, ambiguous-ja (ask_user or the app's "need more detail").
// Per model turn the app prints "POC chat turn ms=… usage=… tools=… content=…" (chat_controller.dart);
// this test prints "CHOBO_P3 …" lines and "CHOBO_SHOT <name>" for the host's screenshots
// (tools/pass3-chat-sim.sh). Synthetic data only.
import 'dart:io';

import 'package:chobomaru/chat/chat_controller.dart' show manualEvent;
import 'package:chobomaru/main.dart' as app;
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'sim_common.dart';

const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_P3 $s');

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 1800}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump();
  }
  return true;
}

Future<void> shot(WidgetTester t, String name) async {
  // keyboard down and the chat list at its newest message (a tap's ensureVisible may have scrolled it)
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 600);
  final list = find.byKey(const ValueKey('chat_list'));
  if (list.evaluate().isNotEmpty) {
    final pos = t.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position;
    pos.jumpTo(pos.minScrollExtent);
  }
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

String d(DateTime x) => x.toIso8601String().substring(0, 10);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('snapshot 2 chat: household template on the real model', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    Directory('${docs.path}/models').createSync(recursive: true);
    final link = Link('${docs.path}/models/${app.modelFileName}');
    if (modelSrc.isNotEmpty && !File(link.path).existsSync()) link.createSync(modelSrc);
    await app.main();
    await t.pump();
    final m = t.widget<app.ChoboApp>(find.byType(app.ChoboApp)).model;
    m.settings.locale = 'ja';
    await m.saveSettings();
    final t0 = DateTime.now();
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'auto-load', seconds: 900);
    log('auto-load ${DateTime.now().difference(t0).inMilliseconds} ms loaded=${m.modelLoaded} info=${m.loadInfo.replaceAll('\n', ' | ')}');
    expect(m.modelLoaded, isTrue);

    // ---- synthetic rows (manual entries): this month total 6,870 (food 4,920); last month food 12,400
    final book = BookStore.current!;
    final now = DateTime.now();
    DateTime day(int monthOffset, int dd) {
      final x = DateTime(now.year, now.month + monthOffset, dd);
      return x.isAfter(now) ? now : x;
    }
    final seed = [
      (day(0, 1), 3280, 'food', 'スーパーライフ'),
      (day(0, 2), 980, 'dining_out', '松屋'),
      (day(0, 3), 450, 'daily_goods', 'ローソン'),
      (day(0, 4), 520, 'treats', 'スターバックス'),
      (day(0, 5), 1640, 'food', 'まいばすけっと'),
      (day(-1, 10), 12400, 'food', 'スーパーライフ'),
      (day(-1, 20), 2300, 'dining_out', 'サイゼリヤ'),
    ];
    for (final (date, amount, cat, shop) in seed) {
      final r = await book.apply(manualEvent({'date': d(date), 'amount': amount, 'category': cat, 'store': shop, 'payment_method': 'cash'}, DateTime.now()));
      log('seed ${d(date)} $amount $cat $shop -> ${r['outcome']}');
    }
    Future<int> rowCount() async => (await book.rows()).length;
    log('seed rows=${await rowCount()} month=${await book.month(now)}');
    m.bookChanged();

    await tap(t, find.byKey(const ValueKey('tab_chat')), settleMs: 1000);
    await shot(t, '01-chat-empty');

    bool idleNow() =>
        find.byKey(const ValueKey('chat_stop')).evaluate().isEmpty && find.byKey(const ValueKey('chat_thinking')).evaluate().isEmpty;
    String texts() => find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .where((s) => s.isNotEmpty)
        .join(' ¦ ')
        .replaceAll('\n', ' ');

    Future<void> ask(String q, String name, {String locale = 'ja'}) async {
      if (m.settings.locale != locale) {
        m.settings.locale = locale;
        await m.saveSettings();
        await idle(t, 1000);
      }
      final t1 = DateTime.now();
      await tap(t, find.byKey(const ValueKey('chat_input')), settleMs: 300);
      await t.enterText(find.byKey(const ValueKey('chat_input')), q);
      await idle(t, 400);
      await tap(t, find.byKey(const ValueKey('chat_send')), settleMs: 1000);
      log('TURN $name start q="$q"');
      await waitFor(t, () => idleNow() || find.byKey(const ValueKey('chat_confirm')).evaluate().isNotEmpty, 'chat $name',
          seconds: 1500);
      final card = find.byKey(const ValueKey('chat_confirm')).evaluate().isNotEmpty;
      log('TURN $name first stop ${DateTime.now().difference(t1).inMilliseconds} ms card=$card '
          'detail=${find.byKey(const ValueKey('chat_detail')).evaluate().length} status=${find.byKey(const ValueKey('chat_status')).evaluate().length}');
      if (card) {
        await shot(t, '$name-card');
        await tap(t, find.byKey(const ValueKey('chat_confirm')), settleMs: 1500);
        await waitFor(t, idleNow, 'chat $name after confirm', seconds: 1500);
        log('TURN $name after confirm ${DateTime.now().difference(t1).inMilliseconds} ms');
      }
      await shot(t, '$name-done');
      log('TURN $name total ${DateTime.now().difference(t1).inMilliseconds} ms');
      log('TURN $name screen: ${texts()}');
    }

    await ask('今月の支出の合計はいくら？', '10-summary-ja');

    await ask('ローソンの買い物はこれから日用雑貨に分類して', '20-rule-ja');
    try {
      log('rules: ${await book.op({'op': 'rules'})}');
      log('categories: ${await book.op({'op': 'categories'})}');
    } catch (e) {
      log('rules/categories failed: $e');
    }

    final before = await rowCount();
    await ask('昨日、松屋で牛丼780円を現金で払った', '30-manual-ja');
    final rows = await book.rows();
    log('rows before=$before after=${rows.length} newest=${rows.map((r) => '${r['date']} ${r['amount_jpy']} ${r['category']} ${r['store']}').where((s) => s.contains('780')).toList()}');

    await ask('How much did I spend on food last month?', '40-summary-en', locale: 'en');

    await ask('ランチ代を記録して', '50-ambiguous-ja');

    // amount missing but date and category given: the doc's failure case (add_manual_entry with amount 0
    // or null) -> the app's "need more detail" question; or ask_user
    await ask('昨日のランチを外食費で記録して', '55-ambiguous2-ja');

    await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 1500);
    await shot(t, '60-book');
    log('done');
  });
}
