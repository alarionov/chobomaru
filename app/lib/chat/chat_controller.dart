// The chat conversation without widgets: model turns, tool execution and confirmations.
//
// Flow per user message: model turn (tokens stream into an assistant bubble) -> tool calls, if any.
// Every call is checked first (toolCallProblems: the grammar checks keys, not values). If any call of
// the turn is invalid, nothing runs: each call gets a tool result (invalid / skipped), the app asks
// "I need more detail: …" as the assistant (also kept in the history), and the turn ends without
// another model call; the user's next message is a normal user message. Valid calls:
//  - get_period_summary: read-only, runs at once (chobo_ledger_period), result back to the model;
//  - add_manual_entry / propose_category_rule: a confirmation card; nothing is written until Confirm.
//    propose_category_rule first runs the store's propose_rule op (validates, renders, would_change;
//    writes nothing). Cancel sends a tool result saying the user declined;
//  - ask_user: the question is shown as a bubble; the user's next message is the tool result.
// Calls that change data get the app's own status line under the reply (Not saved yet / Saved /
// Cancelled), so the model's wording is never the only claim.
// After tool results the model is called again (at most [maxSteps] model turns per user message).
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../core/model_gate.dart';
import '../store/book_store.dart' show defaultCategories, isoLocal, ruleStaysOf, skippedByOrigin;
import '../store/money.dart' show foreignAmount, otherCurrencies;
import 'chat_backend.dart';
import 'chat_book.dart';
import 'chat_fit.dart';
import 'chat_tools.dart';
import '../core/json_read.dart' show CoreAnswerError, JsonRead;

sealed class ChatEntry {}

class UserEntry extends ChatEntry {
  UserEntry(this.text);
  final String text;
}

class AssistantEntry extends ChatEntry {
  String text = '';
  bool streaming = true;
  bool stopped = false;
}

/// The app's question after an invalid tool call ("I need more detail: …").
class DetailEntry extends ChatEntry {
  DetailEntry(this.problems);
  final List<ChatProblem> problems;
}

/// The app's status line of a data-changing call, kept under the latest reply of that user turn.
class StatusEntry extends ChatEntry {
  StatusEntry(this.tool);
  final ToolEntry tool;
}

/// A question the model asked with ask_user.
class QuestionEntry extends ChatEntry {
  QuestionEntry(this.question, this.callId);
  final String question;
  final String callId;
  bool answered = false;
}

enum ToolState { running, awaiting, applying, done, declined, failed }

class ToolEntry extends ChatEntry {
  ToolEntry(this.call);
  final ChatToolCall call;
  ToolState state = ToolState.running;

  /// propose_rule's answer (propose_category_rule), the period document (get_period_summary), or the
  /// ledger's answer (add_manual_entry), for the card.
  Map<String, Object?>? data;
  String? error;

  /// propose_category_rule: also re-file the past rows in would_change (off unless the user turns it on).
  bool applyToPast = false;
  Completer<bool>? _decision;

  bool get needsConfirmation => chatToolChangesData(call.name);
}

/// tooLong: the prompt does not fit the model's context (detail: the number of categories), chat_fit.dart;
/// messageTooLong: the categories fit, this message (with its tool results) does not.
enum ChatErrorKind { notAvailable, model, parse, tooLong, messageTooLong }

class ErrorEntry extends ChatEntry {
  ErrorEntry(this.kind, this.detail);
  final ChatErrorKind kind;
  final String detail;
}

bool chatToolChangesData(String name) => name == 'add_manual_entry' || name == 'propose_category_rule';

class ChatController extends ChangeNotifier {
  ChatController({
    required this.backend,
    required this.book,
    this.ensureReady,
    this.onBookChanged,
    this.gate,
    this.appStatus,
    this.contextSize,
    this.countTokens,
    String Function(List<ChatProblem>)? detailText,
    DateTime Function()? clock,
  })  : clock = clock ?? DateTime.now,
        detailText = detailText ?? _detailEn;

  /// null: no engine (the screen says the chat is not available).
  final ChatBackend? backend;
  final ChatBook? book;

  /// Loads the model before a turn (AppServices.ensureModelLoaded); throws a user-readable message.
  final Future<void> Function()? ensureReady;
  final VoidCallback? onBookChanged;
  final DateTime Function() clock;

  /// One model call at a time with the Scan queue (ModelGate.instance in the app); null in unit tests.
  final ModelGate? gate;
  void Function()? _release;

  /// get_app_status: scanning, model and running tasks (AppServices.appStatus); read-only, needs no
  /// open book. null: the tool fails with "app status not available".
  final Future<Map<String, Object?>> Function()? appStatus;

  /// The loaded model's n_ctx (read at each turn); null: unknown, no check before the turn (the core's own
  /// "too long" answer still leads to the plain state).
  final int? Function()? contextSize;

  /// The prompt tokens of a turn as the core counts them (a dry run, chat_fit.dart engineChatTokens); null, or a
  /// null answer: [estimateChatTokens].
  final Future<int?> Function(Map<String, Object?> request)? countTokens;

  /// The "I need more detail" question as shown (the screen localises it); it also goes into the
  /// history as the assistant's words.
  final String Function(List<ChatProblem>) detailText;

  static String _detailEn(List<ChatProblem> p) => 'I need more detail: ${p.map((x) => x.name).join(', ')}';

  static const maxSteps = 4;

  final entries = <ChatEntry>[];
  final _history = <Map<String, Object?>>[];
  List<ChatCategory>? _categories;

  bool busy = false;

  /// When the running model turn started (the "thinking" timer).
  DateTime? turnStarted;
  ChatReply? lastReply;
  QuestionEntry? _question;
  final _statuses = <StatusEntry>[]; // this user turn's status lines
  bool _stopRequested = false;
  bool _disposed = false;

  bool get awaitingConfirmation => entries.any((e) => e is ToolEntry && e.state == ToolState.awaiting);
  bool get canSend => !busy && !awaitingConfirmation;
  List<ChatCategory> get categories => _categories ?? defaultCategories;
  String categoryLabel(String? id) => categories.firstWhere((c) => c.$1 == id, orElse: () => (id ?? '', id ?? '')).$2;

  /// The messages of the conversation as the model sees them (for tests and the developer view).
  List<Map<String, Object?>> get history => List.unmodifiable(_history);

  String get _today => clock().toIso8601String().substring(0, 10);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _release?.call();
    _release = null;
    for (final e in entries) {
      if (e is ToolEntry && e._decision != null && !e._decision!.isCompleted) e._decision!.complete(false);
    }
    super.dispose();
  }

  Future<void> send(String text) async {
    text = text.trim();
    if (text.isEmpty || !canSend) return;
    entries.add(UserEntry(text));
    final q = _question;
    if (q != null) {
      q.answered = true;
      _question = null;
      _history.add(_toolMessage(q.callId, 'ask_user', {'answer': text}));
    } else {
      _history.add({'role': 'user', 'content': text}); // the core puts today's date before it
    }
    _statuses.clear();
    busy = true;
    _stopRequested = false;
    turnStarted = clock();
    _changed();
    try {
      if (backend == null) {
        entries.add(ErrorEntry(ChatErrorKind.notAvailable, ''));
        return;
      }
      try {
        await ensureReady?.call();
      } catch (e) {
        entries.add(ErrorEntry(ChatErrorKind.notAvailable, '$e'));
        return;
      }
      if (_stopRequested) return; // Stop while the model was loading
      // the live tree each message (a confirmed rule may have added a category)
      _categories = book == null ? defaultCategories : await book!.categories();
      await _run();
    } finally {
      busy = false;
      turnStarted = null;
      _changed();
    }
  }

  /// Stop button: cancels the running model turn (chobo_cancel on that call only, so a late Stop never
  /// cancels the next extract or turn) and ends this user turn (no further model call).
  void stop() {
    if (!busy) return;
    _stopRequested = true;
    backend?.cancel();
  }

  void confirm(ToolEntry e) {
    if (e.state == ToolState.awaiting) e._decision?.complete(true);
  }

  void decline(ToolEntry e) {
    if (e.state == ToolState.awaiting) e._decision?.complete(false);
  }

  void setApplyToPast(ToolEntry e, bool v) {
    e.applyToPast = v;
    _changed();
  }

  Future<void> _run() async {
    for (var step = 0; step < maxSteps; step++) {
      if (_stopRequested) return;
      final reply = await _modelTurn();
      if (reply == null) return;
      if (reply.toolCalls.isEmpty) {
        _history.add({'role': 'assistant', 'content': reply.content});
        return;
      }
      _history.add({
        'role': 'assistant',
        'content': reply.content,
        'tool_calls': [
          for (final c in reply.toolCalls)
            {
              'id': c.id,
              'type': 'function',
              'function': {'name': c.name, 'arguments': c.argumentsJson},
            }
        ],
      });
      final problems = [for (final c in reply.toolCalls) toolCallProblems(c.name, c.args, categories)];
      if (problems.any((p) => p.isNotEmpty)) {
        _askForDetail(reply.toolCalls, problems);
        return;
      }
      for (final c in reply.toolCalls) {
        if (c.name != 'ask_user') entries.add(ToolEntry(c));
      }
      _changed();
      ChatToolCall? ask;
      for (final c in reply.toolCalls) {
        if (c.name == 'ask_user' && ask == null) {
          ask = c;
          continue;
        }
        final result = c.name == 'ask_user'
            ? {'error': 'one question at a time'}
            : await _execute(c);
        _history.add(_toolMessage(c.id, c.name, result));
        if (_disposed) return;
      }
      if (ask != null) {
        final q = '${ask.args['question'] ?? ''}'.trim();
        _question = QuestionEntry(q.isEmpty ? '?' : q, ask.id);
        entries.add(_question!);
        _changed();
        return; // the user's next message answers it
      }
      busy = true;
      turnStarted = clock();
      _changed();
    }
  }

  /// An invalid call: a tool result for each call of the turn, then the app's question (shown and kept
  /// as the assistant's words). No further model call in this turn.
  void _askForDetail(List<ChatToolCall> calls, List<List<ChatProblem>> problems) {
    final all = <ChatProblem>{for (final p in problems) ...p}.toList();
    for (var i = 0; i < calls.length; i++) {
      final p = problems[i];
      _history.add(_toolMessage(
          calls[i].id,
          calls[i].name,
          p.isEmpty
              ? {'skipped': true, 'message': 'Not run: another call in this turn was invalid.'}
              : {'error': 'invalid_arguments', 'problems': [for (final x in p) chatProblemForModel[x]], 'done': false}));
    }
    final text = detailText(all);
    _history.add({'role': 'assistant', 'content': text});
    entries.add(DetailEntry(all));
    debugPrint('POC chat invalid call: ${[for (var i = 0; i < calls.length; i++) '${calls[i].name}${problems[i].map((x) => x.name).toList()}']}');
    _changed();
  }

  /// One model turn with streaming; null when stopped or failed (an entry says so).
  Future<ChatReply?> _modelTurn() async {
    final bubble = AssistantEntry();
    entries.add(bubble);
    turnStarted = clock();
    _changed();
    var request = householdTurn(trimHistory(_history), categories, _today);
    final raw = StringBuffer();
    ChatReply? reply;
    try {
      if (gate != null) {
        _release = await gate!.acquire('chat'); // waits while a receipt's extract runs
        if (_disposed) {
          _release?.call();
          return null;
        }
        if (_stopRequested) throw ChatCancelled();
      }
      final nCtx = contextSize?.call();
      if (nCtx != null) {
        // the prompt plus the reply's room must fit n_ctx: the oldest turns go first, else the plain state
        final (fitted, problem, dropped) = await fitChatRequest(_history, categories, _today, nCtx: nCtx, count: countTokens);
        if (_disposed) return null;
        if (_stopRequested) throw ChatCancelled();
        if (fitted == null) {
          debugPrint('POC chat prompt does not fit n_ctx $nCtx (${categories.length} categories): ${problem!.name}');
          entries
            ..remove(bubble)
            ..add(ErrorEntry(problem == ChatFitProblem.categories ? ChatErrorKind.tooLong : ChatErrorKind.messageTooLong,
                '${categories.length}'));
          _changed();
          return null;
        }
        if (dropped > 0) debugPrint('POC chat prompt: $dropped oldest turns left out to fit n_ctx $nCtx');
        request = fitted;
      }
      await for (final ev in backend!.turn(request)) {
        switch (ev) {
          case ChatToken(:final text):
            raw.write(text);
            bubble.text = visibleStreamText(raw.toString());
            _changed();
          case ChatDone(reply: final r):
            reply = r;
        }
      }
    } on ChatCancelled {
      bubble
        ..streaming = false
        ..stopped = true;
      _changed();
      return null;
    } catch (e) {
      bubble.streaming = false;
      if (_stopRequested) {
        bubble.stopped = true;
      } else {
        if (bubble.text.isEmpty) entries.remove(bubble);
        final s = '$e';
        entries.add(isPromptTooLong(e)
            ? ErrorEntry(ChatErrorKind.tooLong, '${categories.length}') // the core's own "does not fit"
            : ErrorEntry(s.contains('parse_failed') ? ChatErrorKind.parse : ChatErrorKind.model, s));
      }
      _changed();
      return null;
    } finally {
      _release?.call();
      _release = null;
    }
    if (reply == null) {
      entries.remove(bubble);
      _changed();
      return null;
    }
    lastReply = reply;
    // one line per model turn for device logs (tokens, timings, tool calls); never shown in the UI
    debugPrint('POC chat turn ms=${turnStarted == null ? null : clock().difference(turnStarted!).inMilliseconds} reply_language=${request['reply_language']} usage=${reply.usage} timings_gen_ms=${reply.json['timings'] is Map ? (reply.json['timings'] as Map)['gen_ms'] : null} '
        'tools=${[for (final c in reply.toolCalls) '${c.name}(${c.argumentsJson})']} recovered_call=${reply.recoveredCall} content=${jsonEncode(reply.content)}');
    bubble
      ..text = reply.content.trim()
      ..streaming = false;
    if (bubble.text.isEmpty) {
      entries.remove(bubble);
    } else {
      // the status lines stay under the latest reply of this user turn
      for (final st in _statuses) {
        entries
          ..remove(st)
          ..add(st);
      }
    }
    _changed();
    return reply;
  }

  ToolEntry? _entryFor(ChatToolCall c) {
    for (final e in entries) {
      if (e is ToolEntry && identical(e.call, c)) return e;
    }
    return null;
  }

  Future<Map<String, Object?>> _execute(ChatToolCall c) async {
    final e = _entryFor(c) ?? (ToolEntry(c)..state = ToolState.running);
    Map<String, Object?> fail(String msg) {
      e
        ..state = ToolState.failed
        ..error = msg;
      _changed();
      return {'error': msg};
    }

    if (c.name == appStatusTool) return _appStatus(e, fail);
    if (book == null) return fail('the book is not open');
    try {
      switch (c.name) {
        case 'get_period_summary':
          final spec = periodSpec(c.args, clock());
          if (spec == null) return fail('unknown period');
          final doc = await book!.period(spec);
          e
            ..data = {'spec': spec, 'doc': doc}
            ..state = ToolState.done;
          _changed();
          return summaryForModel(spec, doc, categoryLabel, category: c.args['category'] as String?);
        case 'add_manual_entry':
          if (!await _confirm(e)) return _declined(e);
          // counted at once (the core's default, pass15); duplicates are resolved later in Book > Find duplicates
          final res = await book!.apply(manualEvent(c.args, clock()));
          e
            ..data = res
            ..state = ToolState.done;
          onBookChanged?.call();
          _changed();
          return manualEntryResult(res);
        case 'propose_category_rule':
          final p = await book!.op({'op': 'propose_rule', 'args': c.args, 'created': _today, 'origin': 'chat'});
          e.data = p;
          if (p['valid'] != true) return fail(((p['problems'] as List?) ?? const ['invalid rule']).join('; '));
          if (!await _confirm(e)) return _declined(e);
          final res = await applyRuleProposal(book!, p, clock(), applyToPast: e.applyToPast);
          e
            ..data = {...p, 'applied': res}
            ..state = ToolState.done;
          onBookChanged?.call();
          _changed();
          return res;
        default:
          return fail('unknown tool ${c.name}');
      }
    } catch (err) {
      return fail('$err');
    }
  }

  /// The app-status tool, all in one place (read-only, runs at once, no book needed).
  Future<Map<String, Object?>> _appStatus(ToolEntry e, Map<String, Object?> Function(String) fail) async {
    if (appStatus == null) return fail('app status not available');
    try {
      final status = await appStatus!();
      e
        ..data = status
        ..state = ToolState.done;
      _changed();
      return status;
    } catch (err) {
      return fail('$err');
    }
  }

  Future<bool> _confirm(ToolEntry e) async {
    final st = StatusEntry(e);
    _statuses.add(st);
    entries.add(st);
    e
      ..state = ToolState.awaiting
      .._decision = Completer<bool>();
    busy = false;
    turnStarted = null;
    _changed();
    final ok = await e._decision!.future;
    busy = true;
    if (ok) e.state = ToolState.applying;
    _changed();
    return ok;
  }

  Map<String, Object?> _declined(ToolEntry e) {
    e.state = ToolState.declined;
    _changed();
    return {'declined': true, 'message': 'The user declined. Nothing was changed.'};
  }

  Map<String, Object?> _toolMessage(String id, String name, Map<String, Object?> result) =>
      {'role': 'tool', 'tool_call_id': id, 'name': name, 'content': jsonEncode(result)};
}

/// Streamed text up to the first tool-call marker (the raw pieces include the call's own syntax; the
/// parsed reply replaces the bubble at the end).
String visibleStreamText(String raw) {
  final m = RegExp(r'<\|?tool_call|<\||\[TOOL_CALLS\]|```tool|\{\s*"name"\s*:').firstMatch(raw);
  return (m == null ? raw : raw.substring(0, m.start)).trimLeft();
}

/// get_period_summary arguments -> chobo_ledger_period spec, or null.
Map<String, Object?>? periodSpec(Map<String, Object?> args, DateTime now) {
  String d(DateTime t) => t.toIso8601String().substring(0, 10);
  final today = d(now);
  Map<String, Object?> month(int y, int m, {bool toDate = false}) =>
      {'kind': 'month', 'start': d(DateTime(y, m, 1)), 'end': d(DateTime(y, m + 1, 0)), if (toDate) 'as_of': today};
  switch (args['period']) {
    case 'this_month':
      return month(now.year, now.month, toDate: true);
    case 'last_month':
      return month(now.year, now.month - 1); // DateTime normalises month 0 to December of the year before
    case 'month':
      final m = RegExp(r'^(\d{4})-(\d{2})$').firstMatch('${args['month'] ?? ''}');
      if (m == null) return null;
      final mo = int.parse(m[2]!);
      if (mo < 1 || mo > 12) return null;
      return month(int.parse(m[1]!), mo, toDate: true);
    case 'this_year':
      return {'kind': 'year', 'start': '${now.year}-01-01', 'end': '${now.year}-12-31', 'as_of': today};
    case 'last_year':
      return {'kind': 'year', 'start': '${now.year - 1}-01-01', 'end': '${now.year - 1}-12-31'};
    case 'year':
      final y = wholeNumber(args['year']) ?? now.year;
      return {'kind': 'year', 'start': '$y-01-01', 'end': '$y-12-31', 'as_of': today};
  }
  return null;
}

/// A short version of the period document for the model (few tokens): totals, categories by label,
/// budget, top shops; with [category], that category's total first.
Map<String, Object?> summaryForModel(
    Map<String, Object?> spec, Map<String, Object?> doc, String Function(String?) label, {String? category}) {
  final byCat = <String, Object?>{};
  final cats = doc['by_category'];
  if (cats is Map) {
    for (final MapEntry(:key, :value) in cats.entries) {
      if (value is Map) byCat[label('$key')] = value['actual'];
    }
  }
  final shops = [
    for (final s in (doc['top_shops'] as List?) ?? const [])
      if (s is Map) {'shop': s['store'] ?? s['name'] ?? s['store_key'], 'amount': s['amount']},
  ];
  final catDoc = category == null || cats is! Map ? null : cats[category];
  return {
    if (category != null) 'category': label(category),
    if (category != null) 'category_total_yen': catDoc is Map ? (catDoc['actual'] ?? 0) : 0,
    'from': spec['start'],
    'to': spec['as_of'] != null && '${spec['as_of']}'.compareTo('${spec['end']}') < 0 ? spec['as_of'] : spec['end'],
    'total_yen': doc['total'],
    'purchases': doc['rows'],
    'by_category_yen': byCat,
    if ((doc['budget_total'] as num? ?? 0) > 0) 'budget_yen': doc['budget_total'],
    if ((doc['over_categories'] as List?)?.isNotEmpty ?? false)
      'over_budget': [for (final c in doc['over_categories'] as List) label('$c')],
    'top_shops': shops,
    // currencies are kept apart: the yen total leaves these out (not converted)
    if (otherCurrencies(doc).isNotEmpty)
      'other_currencies_not_converted': [for (final (c, a) in otherCurrencies(doc)) foreignAmount(a, c)],
  };
}

int _eventSeq = 0;
String _eventId(String prefix, DateTime now) =>
    '$prefix-${now.toIso8601String().replaceAll(RegExp(r'[-:.]'), '').substring(0, 18)}-${_eventSeq++}';

/// The chobo_ledger_apply event of a confirmed add_manual_entry (source manual).
Map<String, Object?> manualEvent(Map<String, Object?> a, DateTime now) => {
      'event_id': _eventId('chat', now),
      'received': isoLocal(now),
      'source': 'manual',
      'rows': [
        {
          'date': a['date'],
          'category': a['category'],
          'currency': 'JPY',
          'amount_jpy': wholeNumber(a['amount']),
          'payment_method': a['payment_method'] ?? 'cash',
          'store': '${a['store'] ?? ''}',
          'claim': false,
          'note': '${a['note'] ?? ''}',
          'status': 'posted',
        }
      ],
    };

/// After Confirm on a propose_rule answer: category add (needs_category), rule add, and apply_to_past
/// with the user's decision when [applyToPast] and would_change is not empty. op remove: rule remove
/// for each listed id. Returns the tool result for the model.
Future<Map<String, Object?>> applyRuleProposal(ChatBook book, Map<String, Object?> p, DateTime now,
    {bool applyToPast = false}) async {
  Map<String, Object?> ev(Map<String, Object?> m) =>
      {'event_id': _eventId('chat-rule', now), 'received': isoLocal(now), ...m, 'rows': const []};
  if (p['op'] == 'remove') {
    final ids = [for (final id in p.list_('rule_ids')) '$id'];
    for (final id in ids) {
      await book.apply(ev({'source': 'rule', 'op': 'remove', 'rule_id': id}));
    }
    return {'removed_rules': ids.length};
  }
  final needs = p['needs_category'];
  if (needs is Map) await book.apply(ev({'source': 'category', 'op': 'add', 'category': needs}));
  // a proposal without its rule is not one to apply (nothing is written)
  final rule = p.objOrNull('rule') ?? (throw CoreAnswerError('proposal without a rule'));
  await book.apply(ev({'source': 'rule', 'op': 'add', 'rule': rule}));
  final wc = p.list_('would_change');
  var changed = 0, kept = 0;
  var byOrigin = const <String, int>{};
  if (applyToPast && wc.isNotEmpty) {
    final r = await book.apply(
        ev({'source': 'rule', 'op': 'apply_to_past', 'rule_id': rule['rule_id'], 'user_decision': 'accept'}));
    // the core leaves the rows whose category the user chose (also items re-filed by hand and answered "ask"s),
    // imported rows and rows from before the book update as they are, and never changes a receipt split across
    // categories (category contract §7): core pass15d `would_skip: {user, import, migrated, split_receipts}`, always
    // present (pass15e: every key counts rows; the split purchases are `split_purchases`, read by ruleStaysOf);
    // `skipped` per origin is read only when it is not (an older answer)
    byOrigin = r['would_skip'] is Map ? ruleStaysOf(r) : skippedByOrigin(r);
    kept = byOrigin.entries.where((e) => e.key != 'split_purchases').fold(0, (a, e) => a + e.value);
    // would_change is exactly what changed (the protected rows are not in it)
    changed = (r['would_change'] is List ? r.list_('would_change') : wc).length;
  }
  final left = byOrigin.values.fold(0, (a, n) => a + n);
  return {
    'rule_added': true,
    'past_purchases_changed': changed,
    if (kept > 0) 'past_purchases_left_as_filed': kept,
    if (left > 0) 'past_purchases_left_by_origin': byOrigin,
  };
}
