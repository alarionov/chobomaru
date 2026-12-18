// Does the chat prompt fit the model's context (n_ctx)? Until the core's template takes the categories out of
// the prompt, every category costs about 45-50 prompt tokens (Gemma tokenizer, pass15g core, measured
// 2026-12-13 with invented labels), so a book with many categories can outgrow n_ctx.
//
// The rule: a request is sent only when its prompt tokens plus [chatReplyReserve] (the reply's ceiling,
// [chatMaxTokens]) fit n_ctx. The count is the core's own (a dry run's `render.tokens`, the real tokenizer);
// [estimateChatTokens] is the fallback when the core gives no count. When a long history does not fit, the
// oldest user turns go first; when even the newest turn alone does not fit, the chat says so plainly.
// The core's own "too long" answer ([isPromptTooLong]) leads to the same plain state.
import 'dart:convert';

import '../core/chobo_ffi.dart' show ChoboError, ChoboStatus;
import '../core/engine.dart';
import 'chat_backend.dart' show chatMaxTokens;
import 'chat_tools.dart';

/// Room kept free for the reply: the reply's own ceiling, so a reply never runs out of context.
const chatReplyReserve = chatMaxTokens;

/// Whether [promptTokens] plus the reply reserve fit [nCtx].
bool chatFits(int promptTokens, int nCtx) => promptTokens + chatReplyReserve <= nCtx;

/// The core's answer that the prompt does not fit: CHOBO_ERR_LIMIT `context_full` (chat turn: "request (N tokens)
/// exceeds the available context size"; mode_prepare in cores from 2026-12-13: "prefix (N tokens) ..."), and what
/// a core before 2026-12-13 answered for a prefix decoded until the KV cache was full: CHOBO_ERR_INTERNAL
/// `decode_failed` "llama_process failed: 1" (core docs/llm-runtime.md, round 9 follow-ups).
bool isPromptTooLong(Object? e) =>
    e is ChoboError &&
    (e.code == 'context_full' ||
        (e.status == ChoboStatus.limit && e.detail.contains('context size')) ||
        (e.code == 'decode_failed' && e.detail.contains('llama_process failed: 1')));

/// The prompt token count of a dry run's answer (`render.tokens`, present when a model is loaded), or null.
int? dryRunTokens(Object? dry) {
  final r = dry is Map ? dry['render'] : null;
  final t = r is Map ? r['tokens'] : null;
  return t is List ? t.length : null;
}

/// The prompt tokens of the chat turn [request] as the core counts them (a dry run of the same turn the backend
/// sends), or null when the core gives no count.
Future<int?> engineChatTokens(CoreEngine engine, Map<String, Object?> request) async {
  final dry = jsonDecode(await engine.chatTurn({'max_tokens': chatMaxTokens, ...request, 'mode': 'chat', 'dry_run': true}));
  return dryRunTokens(dry);
}

/// A deliberately high estimate of a household chat turn's prompt tokens, for when the core gives no count:
/// the fixed part, about 48 tokens per category (measured: 32-50), and per message its text (a kana or kanji up
/// to one token, ASCII about a third). Measured real counts: 13 categories 1 916, 19: 2 110, 59: ~3 850,
/// 139: ~7 650 (prefix); 6 history turns ~810.
int estimateChatTokens(Map<String, Object?> request) {
  final cats = (request['categories'] as List?)?.length ?? 0;
  var n = 1350 + 48 * cats;
  for (final m in (request['messages'] as List?) ?? const []) {
    n += 8;
    var ascii = 0;
    for (final r in jsonEncode(m is Map ? (Map<Object?, Object?>.of(m)..remove('role')) : m).runes) {
      if (r < 128) {
        ascii++;
      } else {
        n++;
      }
    }
    n += (ascii + 2) ~/ 3;
  }
  return n;
}

/// Why a chat turn was not sent.
enum ChatFitProblem {
  /// The categories alone (with the shortest message) leave no room: chat cannot start.
  categories,

  /// The categories fit, but the newest message (with its tool results) does not.
  message,
}

/// The request to send for [history] (the oldest user turns dropped as needed), or the problem.
/// [count]: the prompt tokens of a request (the core's dry run); null answers fall back to [estimateChatTokens].
Future<(Map<String, Object?>?, ChatFitProblem?, int dropped)> fitChatRequest(
  List<Map<String, Object?>> history,
  List<ChatCategory> categories,
  String today, {
  required int nCtx,
  Future<int?> Function(Map<String, Object?> request)? count,
  String? locale,
}) async {
  Future<int> tokens(Map<String, Object?> r) async {
    int? n;
    try {
      n = await count?.call(r);
    } catch (_) {
      n = null; // no count from the core: the estimate decides; the turn's own error still maps
    }
    return n ?? estimateChatTokens(r);
  }

  final all = trimHistory(history);
  final total = _userTurns(all);
  var turns = total < 1 ? 1 : total;
  while (true) {
    final req = householdTurn(trimHistory(all, turns: turns), categories, today, locale: locale);
    if (chatFits(await tokens(req), nCtx)) return (req, null, total - _userTurns(req['messages'] as List));
    if (turns <= 1) break;
    turns--;
  }
  // even the newest turn alone does not fit: the categories, or this message?
  final probe = householdTurn(const [
    {'role': 'user', 'content': 'A'}
  ], categories, today, locale: locale);
  return (null, chatFits(await tokens(probe), nCtx) ? ChatFitProblem.message : ChatFitProblem.categories, 0);
}

int _userTurns(List h) => h.where((m) => m is Map && m['role'] == 'user').length;
