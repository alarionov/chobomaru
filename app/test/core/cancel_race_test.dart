// Core pass15f cancel semantics ("Threads and cancel"): chobo_cancel reaches only the call running at that moment;
// a cancel while nothing runs, or one that races the start or the end of a call, is ignored and never reaches the
// next call. The app's side (CallCancel, ModelGate, prepareChatPrefix): a cancel is sent only once its call runs,
// re-sent while that call still runs (one that landed before the core entered the call was ignored), and a result
// that comes back after a cancel is discarded by the app itself. The fake core below has exactly those semantics,
// plus a gap between "the isolate reports the start" and "the core is inside the call" in which a cancel is lost.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/chat/chat_prompt_state.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/wait.dart';

/// A model isolate over a pass15f core: one call at a time; [CoreStarted] is reported [startGap] before the core
/// is inside the call (a cancel in that gap is ignored, as the real core ignores a cancel that races the start).
class Pass15fModel {
  Pass15fModel({this.startGap = const Duration(milliseconds: 5)});
  final Duration startGap;
  late CoreEngine engine;
  final received = <String>[];
  final _queue = Queue<(int, String, Object?)>();
  bool _pumping = false;

  /// The call the core is inside now (a cancel reaches only this one).
  Completer<void>? _inside;
  String? insideOp;
  int ignoredCancels = 0, honouredCancels = 0;

  /// mode_prepare / chat block until this completes (or a cancel stops them).
  Completer<void> go = Completer<void>();

  /// Per op: the cancels that reached it.
  final cancelledOps = <String>[];

  void coreCancel() {
    final c = _inside;
    if (c == null || c.isCompleted) {
      ignoredCancels++; // nothing running (or the call already ending): ignored, never sticky
      return;
    }
    honouredCancels++;
    cancelledOps.add(insideOp!);
    c.complete();
  }

  void send(Object m) {
    final (int id, String op, Object? arg) = m as (int, String, Object?);
    received.add(op);
    _queue.add((id, op, arg));
    if (!_pumping) unawaited(_pump());
  }

  Future<void> _pump() async {
    _pumping = true;
    while (_queue.isNotEmpty) {
      final (id, op, arg) = _queue.removeFirst();
      engine.receive(CoreStarted(id));
      await Future<void>.delayed(startGap); // reported, not inside yet: a cancel now is lost
      final cancel = _inside = Completer<void>();
      insideOp = op;
      Object? result;
      List? error;
      try {
        result = await _run(op, arg, cancel);
      } on List catch (e) {
        error = e;
      }
      _inside = null;
      insideOp = null;
      engine.receive(error == null ? (id, true, result) : (id, false, error));
    }
    _pumping = false;
  }

  Future<Object?> _run(String op, Object? arg, Completer<void> cancel) async {
    Future<void> block() async {
      await Future.any([go.future, cancel.future]);
      if (cancel.isCompleted) throw [7, '{"code":"cancelled"}'];
    }

    switch (op) {
      case 'chat':
        final t = jsonDecode(arg as String) as Map;
        if (t['dry_run'] == true) return jsonEncode({'request_json': jsonEncode(t['categories'])});
        await block();
        return jsonEncode({'content': 'ok', 'tool_calls': []});
      case 'mode_prepare':
        await block();
        return 70000;
      case 'mode_export':
        return 40;
      case 'extract':
        if (cancel.isCompleted) throw [7, '{"code":"cancelled"}'];
        return ['{"decision":"accept"}', 900];
      default:
        return null;
    }
  }
}

({CoreEngine engine, Pass15fModel m}) wired({Duration startGap = const Duration(milliseconds: 5)}) {
  final m = Pass15fModel(startGap: startGap);
  final e = CoreEngine.wired(toModel: m.send, toBook: (_) {}, coreCancel: m.coreCancel);
  m.engine = e;
  return (engine: e, m: m);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cancel_race'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('user work arriving between "prefix scheduled" and "call started" still runs within ~100 ms', () async {
    final w = wired(startGap: const Duration(milliseconds: 20));
    final gate = ModelGate();
    final stop = PrefixStop();
    final release = await gate.acquire('prepare', background: true, onPreempt: stop.stop);
    final prefix = prepareChatPrefix(w.engine, File('${dir.path}/states/chat.state'), const [('food', '食費')], stop: stop)
        .whenComplete(release);
    // mode_prepare is posted; the core has not entered it yet (its start is still in the gap)
    await until(() => w.m.received.contains('mode_prepare'), what: 'mode_prepare posted');
    expect(w.m.insideOp, isNull);
    final sw = Stopwatch()..start();
    final scan = gate.acquire('scan').then((rel) async {
      try {
        return await w.engine.extract(const [], const {});
      } finally {
        rel();
      }
    });
    await expectLater(prefix, throwsA(isA<PrefixStopped>()));
    final (text, _) = await scan;
    final ms = sw.elapsedMilliseconds;
    expect(text, contains('accept'));
    expect(ms, lessThan(150), reason: 'the user call waited $ms ms');
    expect(w.m.cancelledOps, ['mode_prepare'], reason: 'only the prefix call was cancelled, never the extract');
    expect(w.m.received, ['chat', 'mode_prepare', 'extract']); // no export of a stopped build
    expect(File('${dir.path}/states/chat.state.key').existsSync(), isFalse);
  });

  test('the prefix never starts a call while user work is queued', () async {
    final w = wired();
    final gate = ModelGate();
    final stop = PrefixStop();
    final scanHolds = await gate.acquire('scan');
    final release = gate.acquire('prepare', background: true, onPreempt: stop.stop);
    final chat = gate.acquire('chat'); // queued ahead of the prefix
    scanHolds();
    (await chat)();
    final rel = await release;
    // user work queued while the prefix holds the gate, before its first call
    final more = gate.acquire('scan');
    expect(stop.stopped, isTrue);
    await expectLater(prepareChatPrefix(w.engine, File('${dir.path}/states/chat.state'), const [('food', '食費')], stop: stop),
        throwsA(isA<PrefixStopped>()));
    rel();
    (await more)();
    expect(w.m.received, isEmpty, reason: 'no model call was started for the prefix');
  });

  test('regression (sticky CANCELLED): a result after a cancel is discarded; the next user call is not affected', () async {
    final w = wired();
    // a chat turn is running; Stop is tapped just as the core finishes it: the core ignores the cancel and answers
    String? turnId;
    final turn = w.engine.chatTurn({'messages': []}, onId: (id) => turnId = '$id');
    await until(() => w.m.insideOp == 'chat', what: 'turn running');
    w.m.go.complete(); // the core finishes the turn ...
    w.engine.cancelCall(int.parse(turnId!)); // ... while the cancel is on its way
    await expectLater(turn, throwsA(isA<ChoboError>().having((e) => e.cancelled, 'cancelled', isTrue)),
        reason: 'the unwanted result is discarded: the caller sees CANCELLED');
    // the next user call runs normally, once (no re-send, no stale flag)
    final (text, _) = await w.engine.extract(const [], const {});
    expect(text, contains('accept'));
    expect(w.m.received.where((o) => o == 'extract'), hasLength(1));
    expect(w.m.cancelledOps, isNot(contains('extract')));
  });

  test('an idle cancel is ignored by the core and never sent again', () async {
    final w = wired();
    final (_, _) = await w.engine.extract(const [], const {});
    w.engine.cancel(); // the Scan tab's Cancel after the extract ended: the call is over, nothing is sent
    expect(w.m.ignoredCancels + w.m.honouredCancels, 0);
    final (text, _) = await w.engine.extract(const [], const {});
    expect(text, contains('accept'));
    expect(w.m.received.where((o) => o == 'extract'), hasLength(2));
  });

  // core pass15g: mode_prepare reloads the model after memory pressure, so `no_model` is no longer an expected
  // answer and has no special case (the interim "retry after the next request" is gone): any error of mode_prepare
  // is the ordinary failure line, and no key vouches for a state that was not written.
  test('prepareChatPrefix: an error of mode_prepare (no_model included) is the ordinary failure line, no key written', () async {
    late CoreEngine engine;
    engine = CoreEngine.wired(
        toModel: (m) {
          final (int id, String op, Object? arg) = m as (int, String, Object?);
          scheduleMicrotask(() {
            engine.receive(CoreStarted(id));
            if (op == 'chat') {
              engine.receive((id, true, jsonEncode({'request_json': 'x'})));
            } else {
              engine.receive((id, false, [1, '{"code":"no_model","message":"no model is loaded"}']));
            }
          });
        },
        toBook: (_) {});
    final info = await prepareChatPrefix(engine, File('${dir.path}/states/chat.state'), const [('food', '食費')]);
    expect(info, startsWith('chat prefix state failed: '));
    expect(info, contains('no_model'));
    expect(File('${dir.path}/states/chat.state.key').existsSync(), isFalse);
  });
}
