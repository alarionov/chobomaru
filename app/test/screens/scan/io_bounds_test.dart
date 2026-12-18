// Regression (class) for the Scan journeys' real-time waits (saved_no_flags_test hung for the 10-minute test timeout
// in the full suite, and the next test then failed with "Reentrant call to runAsync() denied"): every real-time wait
// of a widget journey is bounded and fails with a plain message, and a failed wait leaves runAsync free for what
// follows. review_journey_test.dart io / settleUntil / quiet.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'review_journey_test.dart' show io, quiet, settleUntil;

void main() {
  testWidgets('io: work that never finishes fails with its name, and runAsync is free again afterwards', (t) async {
    await expectLater(io(t, 'the never-ending work', () => Completer<void>().future, limit: const Duration(seconds: 1)),
        throwsA(isA<TestFailure>().having((e) => e.message, 'message', 'the never-ending work did not finish within 1 s of real time')));
    expect(await io(t, 'a quick read', () async => 7), 7, reason: 'no "Reentrant call to runAsync()" after a timeout');
    expect(await t.runAsync(() async => 'free'), 'free');
  });

  testWidgets('io: an error of the work is the test\'s error (not swallowed by runAsync)', (t) async {
    await expectLater(io(t, 'a failing read', () => File('${Directory.systemTemp.path}/chobo-no-such-file-${DateTime.now().microsecondsSinceEpoch}').readAsString()),
        throwsA(isA<FileSystemException>()));
  });

  testWidgets('a future of the fake-async zone never completes inside runAsync: io says so; quiet pumps it to completion', (t) async {
    // started in the test's (fake-async) zone, like a save's photo copy started by a tap
    var fired = false;
    final pending = Future<void>.delayed(const Duration(milliseconds: 200), () => fired = true);
    await expectLater(io(t, 'the fake-zone wait', () => pending, limit: const Duration(seconds: 1)),
        throwsA(isA<TestFailure>().having((e) => e.message, 'message', contains('the fake-zone wait did not finish'))));
    expect(fired, isFalse, reason: 'real time passed, fake time did not');
    await quiet(t, 'the fake-zone wait', pending);
    expect(fired, isTrue);
  });

  testWidgets('settleUntil: a state that never comes fails with its name (the test never goes on silently)', (t) async {
    await expectLater(settleUntil(t, () => false, seconds: 1, what: 'the saved row'),
        throwsA(isA<TestFailure>().having((e) => e.message, 'message', 'the saved row: not reached within 1 s of real time')));
    var n = 0;
    await settleUntil(t, () => ++n > 2, what: 'three checks');
    expect(n, greaterThan(2));
  });

  test('the Scan journeys run AppModel.init only through the bounded io()', () {
    for (final f in Directory('test/screens/scan').listSync().whereType<File>().where((f) => f.path.endsWith('_test.dart'))) {
      final src = f.readAsStringSync();
      expect(RegExp(r'runAsync\(\s*m\d*\.init').hasMatch(src), isFalse, reason: '${f.path}: use io(t, what, m.init)');
    }
  });
}
