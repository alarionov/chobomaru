// A core error after the app's own cancel counts as the cancel: no error banner, no diagnostics error (chat and
// receipt reading). The class: whatever a call the app cancelled comes back with (a result, CANCELLED, or any other
// error, e.g. ERR_INTERNAL decode_failed of a core before 2026-12-13 that failed a cancelled decode), the caller
// sees CANCELLED. A call the app did not cancel keeps its own error.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/chat/chat_backend.dart';
import 'package:chobomaru/chat/chat_controller.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/core/engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../app/app_model_test.dart' show Dirs, FakeRuntime, model, receiptLines;
import '../app/model_switch_test.dart' show CodeRuntime;
import '../screens/chat/chat_fakes.dart';
import '../support/wait.dart';

const _limit = Duration(seconds: 5);
final _decodeFailed = ChoboError(6, '{"code":"decode_failed","message":"llama_process failed: -1"}');

/// Model calls that block until cancelled, then fail with [answer] (as an older core could after a cancel).
({CoreEngine engine, List<int> cancels}) blockingCore(List Function() answer) {
  late CoreEngine engine;
  final cancels = <int>[];
  int? running;
  engine = CoreEngine.wired(
      toModel: (m) {
        final (int id, String op, Object? _) = m as (int, String, Object?);
        scheduleMicrotask(() {
          running = id;
          engine.receive(CoreStarted(id));
        });
      },
      toBook: (_) {},
      coreCancel: () {
        final id = running;
        if (id == null) return;
        running = null;
        cancels.add(id);
        scheduleMicrotask(() => engine.receive((id, false, answer())));
      });
  return (engine: engine, cancels: cancels);
}

void main() {
  group('CallCancel.finished', () {
    CallCancel cc() => CallCancel(coreCancel: () {}, retry: const Duration(hours: 1));

    for (final (name, err) in <(String, Object?)>[
      ('a result', null),
      ('CANCELLED', ChoboError(7, '{"code":"cancelled"}')),
      ('ERR_INTERNAL decode_failed', _decodeFailed),
      ('context_full', ChoboError(4, '{"code":"context_full"}')),
      ('a non-core error', StateError('isolate said no')),
    ]) {
      test('after the app cancelled the call, $name comes back as CANCELLED', () {
        final c = cc()
          ..posted(1, 'chat', null)
          ..started(1)
          ..cancel(1);
        final out = c.finished(1, err);
        expect(out, isA<ChoboError>().having((e) => e.cancelled, 'cancelled', isTrue));
      });
    }

    test('a call the app did not cancel keeps its own error (and its result)', () {
      final c = cc()
        ..posted(1, 'extract', null)
        ..started(1);
      expect(c.finished(1, _decodeFailed), same(_decodeFailed));
      c
        ..posted(2, 'extract', null)
        ..started(2);
      expect(c.finished(2, null), isNull);
    });

    test('a cancel of an earlier call never turns the next call\'s error into a cancel', () {
      final c = cc()
        ..posted(1, 'extract', null)
        ..started(1)
        ..cancel(1);
      c.finished(1, null);
      c.cancel(1); // late: the call is over
      c
        ..posted(2, 'extract', null)
        ..started(2);
      expect(c.finished(2, _decodeFailed), same(_decodeFailed));
    });
  });

  group('through the engine', () {
    test('chat: Stop, then the core fails with decode_failed: the backend reports a cancel (no error)', () async {
      final w = blockingCore(() => [6, '{"code":"decode_failed","message":"llama_process failed: -1"}']);
      final b = EngineChatBackend(w.engine);
      final events = b.turn({'messages': []}).toList();
      await until(() => w.engine.calls.pending == 1);
      await Future<void>.delayed(Duration.zero);
      b.cancel();
      await expectLater(events.timeout(_limit), throwsA(isA<ChatCancelled>()));
      expect(w.cancels, hasLength(1));
    });

    test('extract: Cancel, then the core fails with decode_failed: the caller gets CANCELLED', () async {
      final w = blockingCore(() => [6, '{"code":"decode_failed","message":"llama_process failed: -1"}']);
      final run = w.engine.extract(const [], const {'today': '2026-12-13'});
      await until(() => w.engine.calls.pending == 1);
      await Future<void>.delayed(Duration.zero);
      w.engine.cancel();
      await expectLater(run.timeout(_limit), throwsA(isA<ChoboError>().having((e) => e.cancelled, 'cancelled', isTrue)));
      expect(isCancelError(ChoboError(7, '')), isTrue);
    });
  });

  group('chat controller', () {
    test('Stop, then any core error: the reply shows Stopped, no error entry', () async {
      final b = FakeBackend();
      final c = ChatController(backend: b, book: FakeBook());
      final f = c.send('hello');
      await until(() => b.turns.isNotEmpty);
      b.token('Part');
      c.stop(); // the fake's cancel answers ChatCancelled; a real core may answer an error instead:
      final b2 = _SilentCancel(); // the cancel reaches the core; the core's answer comes below
      final c2 = ChatController(backend: b2, book: FakeBook());
      final f2 = c2.send('hello');
      await until(() => b2.turns.isNotEmpty);
      c2.stop();
      b2.current
        ..addError(_decodeFailed)
        ..close();
      await Future.wait([f, f2]).timeout(_limit);
      for (final x in [c, c2]) {
        expect(x.entries.whereType<ErrorEntry>(), isEmpty);
        expect(x.entries.whereType<AssistantEntry>().single.stopped, isTrue);
        expect(x.busy, isFalse);
      }
    });
  });

  group('receipt reading', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Dirs d;
    setUp(() => d = Dirs());
    tearDown(() {
      try {
        d.base.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<(AppModel, FakeRuntime)> start() async {
      d.modelFile();
      final rt = CodeRuntime()..cancelError = () => _decodeFailed; // the code fill answers too
      final m = model(d, rt, ocr: (p, e) async => {'engine': e, 'lines': receiptLines});
      await m.readSettings();
      await m.init();
      await m.ensureModelLoaded();
      return (m, rt);
    }

    String img(String name) => (File('${d.base.path}/$name')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9])).path;

    test("the user's Cancel, then a core error: Cancelled, no error recorded", () async {
      final (m, rt) = await start();
      final g = Completer<void>();
      rt.gates = [g];
      final run = m.processPaths([img('a.jpg')]);
      await until(() => rt.running);
      m.cancel();
      g.complete(); // the core answers decode_failed instead of CANCELLED
      await run.timeout(_limit);
      final it = m.items.single;
      expect(it.status, 'cancelled');
      expect(it.error, isNull);
      expect((jsonDecode(File('${it.datasetDir}/meta.json').readAsStringSync()) as Map)['status'], 'cancelled');
    });

    test('the switch going off cancels the extract, then a core error: the code fill takes over (no error)', () async {
      final (m, rt) = await start();
      final g = Completer<void>();
      rt.gates = [g];
      final run = m.processPaths([img('a.jpg')]);
      await until(() => rt.running);
      final off = m.setModelEnabled(false);
      await until(() => rt.cancels == 1, what: 'the switch to cancel the extract');
      g.complete();
      await run.timeout(_limit);
      await off.timeout(_limit);
      final it = m.items.single;
      expect(it.status, isNot('error'));
      expect(it.error, isNull);
      expect(it.result!['no_ai'], isTrue);
    });

    test('without a cancel, the same core error is still an error of that receipt', () async {
      final (m, rt) = await start();
      rt.cancelError = () => _decodeFailed;
      final g = Completer<void>();
      rt.gates = [g];
      final run = m.processPaths([img('a.jpg')]);
      await until(() => rt.running);
      rt.failNext = _decodeFailed;
      g.complete();
      await run.timeout(_limit);
      expect(m.items.single.status, 'error');
    });
  });
}

/// A backend whose cancel only reaches the core: the turn ends with whatever the core answers next.
class _SilentCancel extends FakeBackend {
  @override
  void cancel() => cancels++;
}
