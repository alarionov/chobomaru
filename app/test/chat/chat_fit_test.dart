// The chat prompt must fit the model's context (chat_fit.dart): the oldest turns go first, and a turn that cannot
// fit at all ends in a plain state (never a crash, a hang, or a reply cut off by the context). Also the core's own
// "too long" answers (context_full; decode_failed "llama_process failed: 1" of cores before 2026-12-13).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/chat/chat_backend.dart';
import 'package:chobomaru/chat/chat_controller.dart';
import 'package:chobomaru/chat/chat_fit.dart';
import 'package:chobomaru/chat/chat_prompt_state.dart';
import 'package:chobomaru/chat/chat_tools.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories;
import 'package:flutter_test/flutter_test.dart';

import '../screens/chat/chat_fakes.dart';
import '../support/wait.dart';

final _now = DateTime(2026, 12, 13, 10);
const _limit = Duration(seconds: 5); // every path ends: a completion or this timeout fails the test

/// [n] categories in all: the 13 defaults, then invented ones.
List<ChatCategory> cats(int n) => [
      ...defaultCategories.take(n),
      for (var i = defaultCategories.length; i < n; i++) ('user_$i', 'カテゴリ$i'),
    ];

/// Prompt tokens as measured with the Gemma tokenizer through the pass15g core (2026-12-13, invented data;
/// ja labels): the prefix by total category count (linear between the measured points), 13 tokens for the first
/// user message, ~162 per further user turn (6 turns with tool calls: 821). Linear between points, so a threshold
/// can be one category off the bisection (bisect.json: full history at 8192 up to 128; here 127).
int measured(Map<String, Object?> r) {
  const pts = [(13, 1916), (19, 2110), (29, 2512), (39, 2950), (59, 3850), (99, 5672), (139, 7672), (179, 9672)];
  final n = (r['categories'] as List).length;
  var prefix = pts.first.$2;
  for (var i = 1; i < pts.length; i++) {
    final (a, ta) = pts[i - 1];
    final (b, tb) = pts[i];
    if (n <= b) {
      prefix = ta + ((tb - ta) * (n - a) / (b - a)).ceil();
      break;
    }
  }
  final users = (r['messages'] as List).where((m) => (m as Map)['role'] == 'user').length;
  final long = (r['messages'] as List).any((m) => '${(m as Map)['content']}'.length > 5000);
  return prefix + 13 + (users - 1) * 162 + (long ? 6000 : 0);
}

ChatController controller(FakeBackend b, int n, {int? nCtx = 4096, Future<int?> Function(Map<String, Object?>)? count}) =>
    ChatController(
        backend: b, book: FakeBook(tree: cats(n)), clock: () => _now, contextSize: () => nCtx, countTokens: count ?? (r) async => measured(r));

Future<void> turn(ChatController c, FakeBackend b, String text, {String reply = 'ok'}) async {
  final f = c.send(text);
  await pumpUntil(() => b.turns.isNotEmpty && !b.current.isClosed || !c.busy);
  if (c.busy) b.finish(content: reply);
  await f.timeout(_limit);
}

Future<void> pumpUntil(bool Function() ok) => until(ok);

void main() {
  group('pure', () {
    test('a request fits when its prompt plus the reply reserve (the reply ceiling, 256) fit n_ctx', () {
      expect(chatReplyReserve, chatMaxTokens);
      expect(chatFits(4096 - 256, 4096), isTrue);
      expect(chatFits(4096 - 255, 4096), isFalse);
    });

    test("the core's too-long answers: context_full (status 4), and decode_failed llama_process 1 of older cores", () {
      expect(isPromptTooLong(ChoboError(4, '{"code":"context_full","message":"request (4200 tokens) exceeds the available context size (4096 tokens)"}')), isTrue);
      expect(isPromptTooLong(ChoboError(4, '{"code":"context_full","message":"prefix (9000 tokens) exceeds the available context size (8192 tokens)"}')), isTrue);
      expect(isPromptTooLong(ChoboError(6, '{"code":"decode_failed","message":"llama_process failed: 1"}')), isTrue);
      expect(isPromptTooLong(ChoboError(6, '{"code":"decode_failed","message":"llama_process failed: -3"}')), isFalse);
      expect(isPromptTooLong(ChoboError(4, '{"code":"limit","message":"input over 16 MiB"}')), isFalse);
      expect(isPromptTooLong(ChoboError(7, '{"code":"cancelled"}')), isFalse);
      expect(isPromptTooLong(StateError('context_full')), isFalse);
    });

    test("dry run token count: render.tokens when the core gives it, else null", () {
      expect(dryRunTokens({'render': {'tokens': List.filled(12, 1)}}), 12);
      expect(dryRunTokens({'request_json': 'x'}), isNull);
      expect(dryRunTokens(null), isNull);
    });

    test('the fallback estimate is never below the measured counts (1 to 179 categories, with history)', () {
      for (var n = 13; n <= 179; n += 3) {
        final one = householdTurn(const [
          {'role': 'user', 'content': 'A'}
        ], cats(n), '2026-12-13', locale: 'ja');
        expect(estimateChatTokens(one), greaterThanOrEqualTo(measured(one)), reason: '$n categories');
      }
    });
  });

  group('fitChatRequest', () {
    List<Map<String, Object?>> history(int turns) => [
          for (var i = 0; i < turns; i++) ...[
            {'role': 'user', 'content': 'Q$i'},
            {'role': 'assistant', 'content': 'A$i'},
          ],
          {'role': 'user', 'content': 'now'},
        ];

    test('everything fits: the full history (6 turns), nothing dropped', () async {
      final (req, problem, dropped) =
          await fitChatRequest(history(5), cats(20), '2026-12-13', nCtx: 4096, count: (r) async => measured(r), locale: 'en');
      expect(problem, isNull);
      expect(dropped, 0);
      expect((req!['messages'] as List).first, {'role': 'user', 'content': 'Q0'});
    });

    test('a long history that does not fit: the oldest user turns go first, the newest stays', () async {
      final (req, problem, dropped) =
          await fitChatRequest(history(5), cats(50), '2026-12-13', nCtx: 4096, count: (r) async => measured(r), locale: 'en');
      expect(problem, isNull);
      expect(dropped, greaterThan(0));
      final msgs = req!['messages'] as List;
      expect(msgs.last, {'role': 'user', 'content': 'now'});
      expect(msgs.first, {'role': 'user', 'content': 'Q$dropped'});
      expect(chatFits(measured(req), 4096), isTrue);
    });

    test('even the newest turn alone does not fit because of the categories: categories', () async {
      final (req, problem, _) =
          await fitChatRequest(history(2), cats(70), '2026-12-13', nCtx: 4096, count: (r) async => measured(r), locale: 'en');
      expect(req, isNull);
      expect(problem, ChatFitProblem.categories);
    });

    test('the categories fit, this message does not: message', () async {
      final h = [
        {'role': 'user', 'content': 'x' * 6000}
      ];
      final (req, problem, _) =
          await fitChatRequest(h, cats(20), '2026-12-13', nCtx: 4096, count: (r) async => measured(r), locale: 'en');
      expect(req, isNull);
      expect(problem, ChatFitProblem.message);
    });

    test('no count from the core (null or an error): the estimate decides', () async {
      for (final count in <Future<int?> Function(Map<String, Object?>)>[(r) async => null, (r) async => throw StateError('no model')]) {
        final (ok, _, _) = await fitChatRequest(history(0), cats(13), '2026-12-13', nCtx: 4096, count: count, locale: 'en');
        expect(ok, isNotNull);
        final (none, problem, _) = await fitChatRequest(history(0), cats(80), '2026-12-13', nCtx: 4096, count: count, locale: 'en');
        expect(none, isNull);
        expect(problem, ChatFitProblem.categories);
      }
    });

    // The counts the release checklist names (measured token counts, ja labels; en is within one category).
    test('where each state starts at n_ctx 4096 and 8192 (measured counts)', () async {
      Future<ChatFitProblem?> one(int n, int ctx) async =>
          (await fitChatRequest(history(0), cats(n), '2026-12-13', nCtx: ctx, count: (r) async => measured(r), locale: 'ja')).$2;
      Future<int> dropped(int n, int ctx) async =>
          (await fitChatRequest(history(5), cats(n), '2026-12-13', nCtx: ctx, count: (r) async => measured(r), locale: 'ja')).$3;
      // 4096: full 6-turn history up to 40; then the oldest turns go; from 59 the plain state
      expect(await dropped(40, 4096), 0);
      expect(await dropped(41, 4096), greaterThan(0));
      expect(await one(58, 4096), isNull);
      expect(await one(59, 4096), ChatFitProblem.categories);
      // 8192: full history up to 127-128; from 145 the plain state
      expect(await dropped(127, 8192), 0);
      expect(await dropped(129, 8192), greaterThan(0));
      expect(await one(144, 8192), isNull);
      expect(await one(145, 8192), ChatFitProblem.categories);
    });
  });

  group('ChatController', () {
    test('too many categories: the plain state with the count, no model turn, the send completes', () async {
      final b = FakeBackend();
      final c = controller(b, 70);
      await c.send('今月いくら？').timeout(_limit);
      expect(b.turns, isEmpty, reason: 'nothing is sent to the model');
      final e = c.entries.whereType<ErrorEntry>().single;
      expect(e.kind, ChatErrorKind.tooLong);
      expect(e.detail, '70');
      expect(c.entries.whereType<AssistantEntry>(), isEmpty);
      expect(c.busy, isFalse);
      expect(c.canSend, isTrue);
    });

    test('a long conversation: the oldest turns are left out of the request, the chat goes on', () async {
      final b = FakeBackend();
      final c = controller(b, 50);
      for (var i = 0; i < 6; i++) {
        await turn(c, b, 'question $i');
      }
      expect(c.entries.whereType<ErrorEntry>(), isEmpty);
      final msgs = b.lastMessages;
      expect(msgs.last, {'role': 'user', 'content': 'question 5'});
      expect(msgs.first['content'], isNot('question 0'), reason: 'the oldest turn was left out');
      expect(chatFits(measured(b.requests.last), 4096), isTrue);
      expect(c.history.first['content'], 'question 0', reason: 'the conversation itself is kept');
    });

    test('a message too long for the context: its own plain state', () async {
      final b = FakeBackend();
      final c = controller(b, 20);
      await c.send('x' * 6000).timeout(_limit);
      expect(b.turns, isEmpty);
      expect(c.entries.whereType<ErrorEntry>().single.kind, ChatErrorKind.messageTooLong);
    });

    test("the core's context_full answer to a turn: the same plain state, no hang", () async {
      final b = FakeBackend();
      final c = controller(b, 20, nCtx: null); // no check before the turn: only the core's answer
      final f = c.send('hello');
      await pumpUntil(() => b.turns.isNotEmpty);
      b.current
        ..addError(ChoboError(4, '{"code":"context_full","message":"request (4300 tokens) exceeds the available context size (4096 tokens)"}'))
        ..close();
      await f.timeout(_limit);
      final e = c.entries.whereType<ErrorEntry>().single;
      expect(e.kind, ChatErrorKind.tooLong);
      expect(e.detail, '20');
      expect(c.busy, isFalse);
    });

    test("an older core's decode_failed llama_process 1: the same plain state", () async {
      final b = FakeBackend();
      final c = controller(b, 20, nCtx: null);
      final f = c.send('hello');
      await pumpUntil(() => b.turns.isNotEmpty);
      b.current
        ..addError(ChoboError(6, '{"code":"decode_failed","message":"llama_process failed: 1"}'))
        ..close();
      await f.timeout(_limit);
      expect(c.entries.whereType<ErrorEntry>().single.kind, ChatErrorKind.tooLong);
    });

    test('any other core error stays the ordinary model error', () async {
      final b = FakeBackend();
      final c = controller(b, 20);
      final f = c.send('hello');
      await pumpUntil(() => b.turns.isNotEmpty);
      b.current
        ..addError(ChoboError(6, '{"code":"decode_failed","message":"llama_process failed: -3"}'))
        ..close();
      await f.timeout(_limit);
      expect(c.entries.whereType<ErrorEntry>().single.kind, ChatErrorKind.model);
    });

    test('Stop while the core counts the prompt: the turn ends stopped, no model turn starts', () async {
      final b = FakeBackend();
      final never = Completer<int?>();
      final c = controller(b, 20, count: (r) => never.future);
      final f = c.send('hello');
      await pumpUntil(() => c.entries.whereType<AssistantEntry>().isNotEmpty);
      c.stop();
      never.complete(100); // the dry run returns after the Stop
      await f.timeout(_limit);
      expect(b.turns, isEmpty, reason: 'the turn is not started after a Stop');
      expect(c.entries.whereType<ErrorEntry>(), isEmpty);
      expect(c.entries.whereType<AssistantEntry>().single.stopped, isTrue);
    });
  });

  group('the chat prefix build', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('chat_fit'));
    tearDown(() => dir.deleteSync(recursive: true));

    /// A core whose dry run reports [tokens] render tokens; mode_prepare answers [prepareError] or 70.
    (CoreEngine, List<String>) core({required int tokens, List? prepareError}) {
      late CoreEngine engine;
      final ops = <String>[];
      engine = CoreEngine.wired(
          toModel: (m) {
            final (int id, String op, Object? arg) = m as (int, String, Object?);
            ops.add(op);
            scheduleMicrotask(() {
              engine.receive(CoreStarted(id));
              switch (op) {
                case 'chat':
                  engine.receive((id, true, jsonEncode({'request_json': 'x', 'render': {'tokens': List.filled(tokens, 7)}})));
                case 'mode_prepare':
                  engine.receive(prepareError == null ? (id, true, 70) : (id, false, prepareError));
                case 'mode_export':
                  engine.receive((id, true, 5));
                default:
                  engine.receive((id, true, '{}'));
              }
            });
          },
          toBook: (_) {});
      return (engine, ops);
    }

    test('a prefix that cannot fit n_ctx is not prepared (no doomed decode), and no key is written', () async {
      final (e, ops) = core(tokens: 4000);
      final info = await prepareChatPrefix(e, File('${dir.path}/states/chat.state'), cats(70), nCtx: 4096).timeout(_limit);
      expect(info, startsWith('chat prefix not built: 4000 prompt tokens + 256 reply > n_ctx 4096 (70 categories)'));
      expect(ops, ['chat']);
      expect(File('${dir.path}/states/chat.state.key').existsSync(), isFalse);
    });

    test('a prefix that fits is prepared as before', () async {
      final (e, ops) = core(tokens: 2000);
      final info = await prepareChatPrefix(e, File('${dir.path}/states/chat.state'), cats(19), nCtx: 4096).timeout(_limit);
      expect(info, startsWith('chat prefix computed'));
      expect(ops, ['chat', 'mode_prepare', 'mode_export']);
    });

    for (final (name, err) in [
      ('context_full (cores from 2026-12-13)', [4, '{"code":"context_full","message":"prefix (4500 tokens) exceeds the available context size (4096 tokens)"}']),
      ('decode_failed llama_process 1 (older cores)', [6, '{"code":"decode_failed","message":"llama_process failed: 1"}']),
    ]) {
      test("the core's too-long answer to mode_prepare ($name): a plain status line, no key", () async {
        final (e, _) = core(tokens: 2000, prepareError: err); // the count fits, the core still refuses
        final info = await prepareChatPrefix(e, File('${dir.path}/states/chat.state'), cats(19), nCtx: 4096).timeout(_limit);
        expect(info, startsWith('chat prefix not built: too long for the context'));
        expect(File('${dir.path}/states/chat.state.key').existsSync(), isFalse);
      });
    }
  });
}
