// What the chat sends to the model, and the app's checks on what comes back.
//
// The core owns the chat request (core docs/llm-runtime.md "Household chat request template",
// data/llm/household_chat.json): the app sends only the conversation, the live category tree and
// today's date; the core builds the system prompt, the four tools (get_period_summary,
// add_manual_entry, propose_category_rule, ask_user) and puts "Today is …" before the last user
// message, so the system message and tools do not depend on the date and the saved prefix stays valid.
//
// The tool grammar checks keys, not values (same doc, "Values are not checked against the schema"), so
// every call goes through [toolCallProblems] before the app shows a card or runs it.

import 'dart:ui' as ui;


/// (id, label) of a category as the book lists it.
typedef ChatCategory = (String id, String label);

const chatHistoryTurns = 6;

/// The core's request template (core data/llm/household_chat.json).
const chatTemplate = 'household';

const itemTypes = ['non_alcoholic', 'cooking_alcohol', 'alcohol', 'tobacco', 'medicine', 'baby', 'coffee', 'sweets_snacks'];
const shopTypes = [
  'convenience', 'supermarket', 'drugstore', 'department_store', 'restaurant_cafe', 'bakery', 'hundred_yen',
  'home_center', 'electronics', 'bookshop', 'clothing', 'hobby_venue', 'leisure', 'hotel', 'beauty_salon',
  'personal_care', 'fuel_station', 'parking', 'taxi', 'rail_bus_air', 'sweets_gift', 'liquor_shop', 'food_shop',
];
const paymentMethodIds = ['cash', 'card', 'qr', 'emoney'];
const periodIds = ['this_month', 'last_month', 'month', 'this_year', 'last_year', 'year'];

List<Map<String, Object?>> _cats(List<ChatCategory> categories) => [
      for (final (id, label) in categories) {'id': id, 'label': label}
    ];

final _jaScript = RegExp(r'[぀-ヿ㐀-鿿ｦ-ﾟ]');
final _latinLetter = RegExp(r'[A-Za-z]');

/// The reply language ('ja' | 'en') for [text], by the share of its letters: kana/kanji vs Latin letters
/// (an English question with one Japanese shop or category name stays English, and the other way round).
/// A kana or kanji counts as two Latin letters (it carries about as much: 外食 ~ "dining", で買った ~ "bought
/// at"), so "Amazonで買った" stays Japanese. A tie, or no letters at all, goes to [locale] (the app locale's
/// language code; anything but ja is en).
String replyLanguage(String text, String locale) {
  final ja = 2 * _jaScript.allMatches(text).length, latin = _latinLetter.allMatches(text).length;
  if (ja > latin) return 'ja';
  if (latin > ja) return 'en';
  return locale == 'ja' ? 'ja' : 'en';
}

/// The reply language of a conversation: that of the last user message with letters (so "900" answering a
/// Japanese question stays Japanese), else [locale].
String conversationLanguage(List<Map<String, Object?>> messages, String locale) {
  for (final m in messages.reversed) {
    if (m['role'] != 'user') continue;
    final text = '${m['content'] ?? ''}';
    if (_jaScript.hasMatch(text) || _latinLetter.hasMatch(text)) return replyLanguage(text, locale);
  }
  return replyLanguage('', locale);
}

/// What `add_manual_entry` tells the model, truthful about where the entry is: `saved: true` only when the
/// book counts it. The core counts every new entry at once (pass15 default `duplicates: count`); a possible
/// duplicate is tidied later in Book > Find duplicates. A book set to the old rules (`duplicates: hold`) may
/// still HOLD it: it counts in no figure until the user opens it in the Book and chooses Keep or Drop.
Map<String, Object?> manualEntryResult(Map<String, Object?> res) => switch (res['outcome']) {
      'added' => {'saved': true, 'outcome': 'added'},
      'flagged_possible_duplicate' => {
          'saved': false,
          'outcome': 'flagged_possible_duplicate',
          'held': 'possible_duplicate',
          'user_action': 'It looks like an entry already in the book. It is not counted until the user opens it in the Book and chooses Keep or Drop.',
        },
      final o => {'saved': false, 'outcome': '$o'},
    };

/// The chobo_chat_turn body of a chat turn (the backend adds mode and stream).
/// [messages]: the conversation, without a system message. [locale]: the app locale's language code, used
/// when no user message has letters (default: the platform locale, which the app's UI follows).
///
/// `reply_language` (core docs/llm-runtime.md "Household chat request template"): the core puts its hint
/// into the date prefix of the last user message, so the saved system/tools prefix is unchanged. The
/// template's "Reply in the user's language" alone is not enough: base Gemma-4 E2B answers English
/// questions in Japanese. "en" adds " Reply in English."; "ja" adds nothing on purpose (a Japanese hint cost
/// tool accuracy), so a "ja" turn is byte-identical to one without the field.
Map<String, Object?> householdTurn(List<Map<String, Object?>> messages, List<ChatCategory> categories, String today,
        {String? locale}) =>
    {
      'template': chatTemplate,
      'categories': _cats(categories),
      'today': today,
      'messages': messages,
      'reply_language': conversationLanguage(messages, locale ?? ui.PlatformDispatcher.instance.locale.languageCode),
      ...chatTurnOptions,
    };

/// Opt-in turn fields every chat turn carries (core docs/llm-runtime.md "Calls written without the opener"):
///  - `tool_call_recovery: bare_name`: a reply that is a whole declared tool call written without the opener
///    (`ask_user{…}`) runs as the call; the result says `recovered_call: true`. In content streaming the core
///    holds such a reply back, so its text is never streamed.
///  - `normalize_user_digits`: full-width digits, commas and ￥ in the user's messages reach the model as
///    ASCII (the core does it; the transcript keeps what the user typed).
const chatTurnOptions = <String, Object?>{'tool_call_recovery': 'bare_name', 'normalize_user_digits': true};

/// The chobo_mode_prepare spec of the chat prefix: the same template and categories as the turns.
Map<String, Object?> chatPrefixSpec(List<ChatCategory> categories) => {
      'mode': 'chat',
      'template': chatTemplate,
      'categories': _cats(categories),
    };

/// The last [turns] user turns of [history] (a turn starts at a user message), so prompts stay short.
List<Map<String, Object?>> trimHistory(List<Map<String, Object?>> history, {int turns = chatHistoryTurns}) {
  final starts = [for (var i = 0; i < history.length; i++) if (history[i]['role'] == 'user') i];
  if (starts.length <= turns) return history;
  return history.sublist(starts[starts.length - turns]);
}

/// What is missing or wrong in a tool call, as the user is asked about it.
enum ChatProblem { amount, category, date, period, month, year, condition, ruleOp, payment, question }

/// The same, in the tool result for the model.
const chatProblemForModel = {
  ChatProblem.amount: 'amount must be a non-zero whole number of yen that the user said',
  ChatProblem.category: 'category must be one of the given category ids (or new with new_category_label)',
  ChatProblem.date: 'dates must be real dates YYYY-MM-DD',
  ChatProblem.period: 'period must be this_month, last_month, month, this_year, last_year or year',
  ChatProblem.month: 'period=month needs month YYYY-MM',
  ChatProblem.year: 'period=year needs year (2000-2100)',
  ChatProblem.condition:
      'a rule needs at least one valid condition (item_word, item_type, shop, shop_type, tax_rate, amount_min, amount_max)',
  ChatProblem.ruleOp: 'op must be add or remove',
  ChatProblem.payment: 'payment_method must be cash, card, qr or emoney',
  ChatProblem.question: 'question must not be empty',
};

bool _isDate(Object? v) {
  if (v is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) return false;
  final d = DateTime.tryParse(v);
  return d != null && d.toIso8601String().substring(0, 10) == v;
}

/// A whole number (the JSON may carry 1280.0).
int? wholeNumber(Object? v) => v is int ? v : (v is double && v.isFinite && v == v.roundToDouble() ? v.toInt() : null);

bool _text(Object? v) => v is String && v.trim().isNotEmpty;

/// The read-only status tool: `{scanning, model, tasks}` (AppServices.appStatus); no arguments.
const appStatusTool = 'get_app_status';

/// What is wrong with a tool call's arguments; empty: it can be shown or run. Unknown tool names are
/// not checked here (the controller reports them).
List<ChatProblem> toolCallProblems(String name, Map<String, Object?> a, List<ChatCategory> categories) {
  final p = <ChatProblem>{};
  bool known(Object? id) => id is String && categories.any((c) => c.$1 == id);
  switch (name) {
    case 'get_period_summary':
      final period = a['period'];
      if (!periodIds.contains(period)) {
        p.add(ChatProblem.period);
      } else if (period == 'month') {
        final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch('${a['month'] ?? ''}');
        final mo = m == null ? 0 : int.parse(m[2]!);
        if (mo < 1 || mo > 12) p.add(ChatProblem.month);
      } else if (period == 'year') {
        final y = wholeNumber(a['year']);
        if (y == null || y < 2000 || y > 2100) p.add(ChatProblem.year);
      }
      if (a['category'] != null && !known(a['category'])) p.add(ChatProblem.category);
    case 'add_manual_entry':
      final amount = wholeNumber(a['amount']);
      if (amount == null || amount == 0) p.add(ChatProblem.amount);
      if (!known(a['category'])) p.add(ChatProblem.category);
      if (!_isDate(a['date'])) p.add(ChatProblem.date);
      final pm = a['payment_method'];
      if (pm != null && !paymentMethodIds.contains(pm)) p.add(ChatProblem.payment);
    case 'propose_category_rule':
      final op = a['op'];
      if (op != 'add' && op != 'remove') p.add(ChatProblem.ruleOp);
      final cat = a['category'];
      // the core drops category "new" (contract 1.1 shape): then the new category's label is needed
      if (cat == null ? op != 'remove' && !_text(a['new_category_label']) : !known(cat)) p.add(ChatProblem.category);
      if (a['new_category_parent'] != null && !known(a['new_category_parent'])) p.add(ChatProblem.category);
      final conditions = [
        if (a['item_word'] != null) _text(a['item_word']),
        if (a['item_type'] != null) itemTypes.contains(a['item_type']),
        if (a['shop'] != null) _text(a['shop']),
        if (a['shop_type'] != null) shopTypes.contains(a['shop_type']),
        if (a['tax_rate'] != null) a['tax_rate'] == 8 || a['tax_rate'] == 10,
        if (a['amount_min'] != null) (wholeNumber(a['amount_min']) ?? -1) >= 0,
        if (a['amount_max'] != null) (wholeNumber(a['amount_max']) ?? -1) >= 0,
      ];
      if (conditions.isEmpty || conditions.contains(false)) p.add(ChatProblem.condition);
      if (a['valid_from'] != null && !_isDate(a['valid_from'])) p.add(ChatProblem.date);
    case appStatusTool:
      break; // no arguments; any given are ignored
    case 'ask_user':
      // an empty question: ask about what the call says is missing
      if (!_text(a['question'])) {
        p.add(switch (a['missing']) {
          'amount' => ChatProblem.amount,
          'date' => ChatProblem.date,
          'category' => ChatProblem.category,
          'period' => ChatProblem.period,
          'shop' || 'item' => ChatProblem.condition,
          _ => ChatProblem.question,
        });
      }
  }
  return p.toList();
}
