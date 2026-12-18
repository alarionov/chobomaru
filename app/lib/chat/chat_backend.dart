// The model side of the chat behind an interface, so the screen is tested without FFI.
import 'dart:async';
import 'dart:convert';

import '../core/chobo_ffi.dart' show ChoboError;
import '../core/engine.dart';

sealed class ChatEvent {}

/// A piece of generated text, as it arrives.
class ChatToken extends ChatEvent {
  ChatToken(this.text);
  final String text;
}

/// The finished turn.
class ChatDone extends ChatEvent {
  ChatDone(this.reply);
  final ChatReply reply;
}

/// The turn was stopped (Stop button).
class ChatCancelled implements Exception {
  @override
  String toString() => 'cancelled';
}

class ChatToolCall {
  ChatToolCall(this.id, this.name, this.args, this.argumentsJson);
  final String id;
  final String name;
  final Map<String, Object?> args;

  /// The arguments as the model wrote them (sent back in the assistant message).
  final String argumentsJson;
}

/// chobo_chat_turn's result: {content, tool_calls: [{id, name, arguments}], finish_reason, usage, timings,
/// state_restored, …}. `arguments` is the JSON text the chat parser produced; `id` is the core's
/// (deterministic; sent back as tool_calls[].id and the tool message's tool_call_id).
class ChatReply {
  ChatReply(this.json, this.toolCalls);
  final Map<String, Object?> json;
  final List<ChatToolCall> toolCalls;

  static int _ids = 0;

  factory ChatReply.parse(String text) {
    final j = (jsonDecode(text) as Map).cast<String, Object?>();
    final calls = <ChatToolCall>[];
    for (final c in (j['tool_calls'] as List?) ?? const []) {
      final m = (c as Map).cast<String, Object?>();
      final a = m['arguments'];
      Map<String, Object?> args = {};
      String raw = '{}';
      if (a is String) {
        raw = a;
        try {
          final d = jsonDecode(a);
          if (d is Map) args = d.cast<String, Object?>();
        } catch (_) {}
      } else if (a is Map) {
        args = a.cast<String, Object?>();
        raw = jsonEncode(a);
      }
      final id = m['id'];
      calls.add(ChatToolCall(id is String && id.isNotEmpty ? id : 'call_${_ids++}', '${m['name']}', args, raw));
    }
    return ChatReply(j, calls);
  }

  String get content => (json['content'] as String?) ?? '';
  Map<String, Object?> get usage => ((json['usage'] as Map?) ?? const {}).cast<String, Object?>();
  Map<String, Object?> get timings => ((json['timings'] as Map?) ?? const {}).cast<String, Object?>();
  int get completionTokens => (usage['completion_tokens'] as num?)?.toInt() ?? 0;
  int get promptTokens => (usage['prompt_tokens'] as num?)?.toInt() ?? 0;
  int get cachedTokens => (usage['cached_tokens'] as num?)?.toInt() ?? 0;
  bool get stateRestored => json['state_restored'] == true;

  /// The core parsed a call the model wrote without the opener (tool_call_recovery); debug log only.
  bool get recoveredCall => json['recovered_call'] == true;
  /// (sampling, decode) shares of sample_ms + decode_ms when the core reports them (timings, or
  /// model.timings), else null.
  (double, double)? get profileShare {
    final t = timings.containsKey('sample_ms')
        ? timings
        : (((json['model'] as Map?)?['timings'] as Map?) ?? const {}).cast<String, Object?>();
    final sm = (t['sample_ms'] as num?)?.toDouble(), dm = (t['decode_ms'] as num?)?.toDouble();
    if (sm == null || dm == null || sm + dm <= 0) return null;
    return (sm / (sm + dm), dm / (sm + dm));
  }

  double? get tokensPerSecond {
    final ms = (timings['gen_ms'] as num?)?.toDouble();
    return ms == null || ms <= 0 ? null : completionTokens * 1000 / ms;
  }
}

/// The ceiling on generated tokens per model call of a chat turn (the household template's own is 512;
/// a reply is one to three short sentences, a tool call 14-59 tokens). At about 19 tok/s on an iPhone 15
/// this bounds a call at ~13 s, and a user message at [ChatController.maxSteps] calls.
const chatMaxTokens = 256;

abstract class ChatBackend {
  /// One model turn for [request] (householdTurn: template, categories, today, messages): [ChatToken]s as
  /// they are generated, then one [ChatDone]. Errors: [ChatCancelled] after [cancel], anything else as it
  /// comes.
  Stream<ChatEvent> turn(Map<String, Object?> request);
  void cancel();
}

/// The real backend: chobo_chat_turn on the engine isolate, mode "chat".
class EngineChatBackend implements ChatBackend {
  EngineChatBackend(this.engine);
  final CoreEngine engine;

  int? _call; // the running turn's engine call

  @override
  Stream<ChatEvent> turn(Map<String, Object?> request) {
    final c = StreamController<ChatEvent>();
    engine
        // "stream": "content": the callback gets only the visible reply (no tool-call syntax, no thinking)
        .chatTurn({'max_tokens': chatMaxTokens, ...request, 'mode': 'chat', 'stream': 'content'},
            onToken: (p) => c.add(ChatToken(p)), onId: (id) => _call = id)
        .then((json) => c.add(ChatDone(ChatReply.parse(json))),
            onError: (Object e, StackTrace s) => c.addError(e is ChoboError && e.cancelled ? ChatCancelled() : e, s))
        .whenComplete(c.close);
    return c.stream;
  }

  /// Stops only this backend's running turn (never another call, never a call that already ended).
  @override
  void cancel() {
    final id = _call;
    if (id != null) engine.cancelCall(id);
  }
}
