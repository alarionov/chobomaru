// The reply language in householdTurn: the messages go unchanged and `reply_language` ("en" | "ja") is
// decided by the last user message's script, then earlier user messages, then the app locale; the core
// turns "en" into its hint (core docs/llm-runtime.md). The prefix spec is untouched.
import 'package:chobomaru/chat/chat_tools.dart';
import 'package:flutter_test/flutter_test.dart';

const cats = [('food', '食費'), ('dining_out', '外食費')];

void main() {
  test('detection: kana/kanji -> ja, Latin -> en, no letters -> locale', () {
    expect(replyLanguage('今月いくら使った？', 'en'), 'ja');
    expect(replyLanguage('コーヒー 500 yen', 'en'), 'ja');
    expect(replyLanguage('How much did I spend?', 'ja'), 'en');
    expect(replyLanguage('1280', 'ja'), 'ja');
    expect(replyLanguage('1280', 'en'), 'en');
    expect(replyLanguage('?!', 'de'), 'en');
    expect(replyLanguage('', 'ja'), 'ja');
  });

  test('mixed sentences: the share of letters decides (kana/kanji count double), the UI language breaks a tie', () {
    // English with one Japanese word (a category or shop name) stays English, in either UI language
    expect(replyLanguage('how much for 外食 this month?', 'ja'), 'en');
    expect(replyLanguage('What did I spend at ライフ last week?', 'ja'), 'en');
    expect(replyLanguage('Is the receipt from セブンイレブン in my book?', 'ja'), 'en');
    // Japanese with one English word (a shop or brand) stays Japanese
    expect(replyLanguage('Amazonで買ったものはいくら？', 'en'), 'ja');
    expect(replyLanguage('今月のStarbucksはいくら？', 'en'), 'ja');
    expect(replyLanguage('先月 Uber にいくら使った？', 'en'), 'ja');
    // a tie goes to the UI language
    expect(replyLanguage('ab 外', 'ja'), 'ja');
    expect(replyLanguage('ab 外', 'en'), 'en');
    // the conversation language uses the last user message the same way
    expect(conversationLanguage([
      {'role': 'user', 'content': '今月はいくら？'},
      {'role': 'assistant', 'content': '48,210円です。'},
      {'role': 'user', 'content': 'and how much for 外食?'},
    ], 'ja'), 'en');
  });

  test('English question: reply_language en, messages sent unchanged', () {
    final history = [
      {'role': 'user', 'content': '今月は？'},
      {'role': 'assistant', 'content': '48,210円です。'},
      {'role': 'user', 'content': 'there is only pie chart for my spendings, can I see table as well?'},
    ];
    final t = householdTurn(history, cats, '2026-12-12', locale: 'ja');
    expect(t['messages'], history);
    expect(t['reply_language'], 'en');
    expect(t['template'], 'household');
    expect(t['today'], '2026-12-12');
    // no app-side hint text anywhere in the request
    expect('$t', isNot(contains('Reply in English')));
  });

  test('the language follows the last user message across tool results', () {
    final history = [
      {'role': 'user', 'content': 'How much this month?'},
      {'role': 'assistant', 'content': '', 'tool_calls': []},
      {'role': 'tool', 'tool_call_id': 'c1', 'name': 'get_period_summary', 'content': '{"total_yen": 100}'},
    ];
    final t = householdTurn(history, cats, '2026-12-12', locale: 'ja');
    expect(t['reply_language'], 'en');
    expect(t['messages'], history);
  });

  test('Japanese question: reply_language ja (the core adds no hint), messages unchanged', () {
    final history = [
      {'role': 'user', 'content': '先月の外食費はいくら？'},
    ];
    final t = householdTurn(history, cats, '2026-12-12', locale: 'en');
    expect(t['messages'], history);
    expect(t['reply_language'], 'ja');
  });

  test('no letters: the app locale decides', () {
    final history = [
      {'role': 'user', 'content': '1280'},
    ];
    expect(householdTurn(history, cats, '2026-12-12', locale: 'ja')['reply_language'], 'ja');
    expect(householdTurn(history, cats, '2026-12-12', locale: 'en')['reply_language'], 'en');
  });

  test('no letters: an earlier user message decides before the locale', () {
    final ja = [
      {'role': 'user', 'content': 'ランチを記録して'},
      {'role': 'assistant', 'content': 'いくらでしたか？'},
      {'role': 'user', 'content': '900'},
    ];
    expect(householdTurn(ja, cats, '2026-12-12', locale: 'en')['reply_language'], 'ja');
    final en = [
      {'role': 'user', 'content': 'Log my lunch'},
      {'role': 'assistant', 'content': 'How much was it?'},
      {'role': 'user', 'content': '900'},
    ];
    final t = householdTurn(en, cats, '2026-12-12', locale: 'ja');
    expect(t['reply_language'], 'en');
    expect(t['messages'], en);
  });

  test('no user message: the locale', () {
    final t = householdTurn(const [], cats, '2026-12-12', locale: 'en');
    expect(t['messages'], isEmpty);
    expect(t['reply_language'], 'en');
  });

  test('the prefix spec does not carry the language (prefix stays reusable)', () {
    expect(chatPrefixSpec(cats), {
      'mode': 'chat',
      'template': 'household',
      'categories': [
        {'id': 'food', 'label': '食費'},
        {'id': 'dining_out', 'label': '外食費'},
      ],
    });
  });

  test('add_manual_entry result: saved only when added; a row an old-rules book held is not saved and says what to do', () {
    expect(manualEntryResult({'outcome': 'added', 'event_id': 'm-1'}), {'saved': true, 'outcome': 'added'});
    // the auto-keep workaround is gone (pass15 counts every entry): a held answer is never reported as saved
    final held = manualEntryResult({'outcome': 'flagged_possible_duplicate', 'duplicate_of': 'm-0', 'decisions_needed': [], 'counted_at_once': true});
    expect(held['saved'], false);
    expect(held['held'], 'possible_duplicate');
    expect('${held['user_action']}', contains('Keep or Drop'));
    expect(manualEntryResult({'outcome': 'rejected_same_receipt'}), {'saved': false, 'outcome': 'rejected_same_receipt'});
  });

}
