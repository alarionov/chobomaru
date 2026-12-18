// Guards against the two causes of the old queue_test flake (5 tests failing only in loaded / parallel
// runs), for every host test, not only that file:
// 1. a wall-clock budget in a wait ("poll every 5 ms, at most 400 times"): a busy machine runs out of it.
//    Use test/support/wait.dart `until` (no deadline; the test timeout still catches a real hang).
// 2. an AppModel built on the process-wide ModelGate.instance: a test that fails while an extract holds
//    the gate leaves it held, and every later test of the file then hangs until its timeout.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

List<File> _testFiles() => Directory('test')
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart') && !f.path.replaceAll('\\', '/').endsWith('policy/test_hygiene_test.dart'))
    .toList();

void main() {
  test('no wait loop with a wall-clock budget (poll N times, then give up)', () {
    final budgetLoop = RegExp(r'for \(var \w+ = 0; \w+ < \d+ && [^{]*\{\s*await [^;]*delayed\(', multiLine: true);
    final bad = [
      for (final f in _testFiles())
        if (budgetLoop.hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(bad, isEmpty, reason: 'use until() from test/support/wait.dart');
  });

  test('every AppModel built in a test has its own ModelGate', () {
    final bad = <String>[];
    for (final f in _testFiles()) {
      final s = f.readAsStringSync();
      for (final m in RegExp(r'(?<![\w.])AppModel\(').allMatches(s)) {
        var depth = 1, k = m.end;
        while (depth > 0 && k < s.length) {
          final c = s[k++];
          if (c == '(') depth++;
          if (c == ')') depth--;
        }
        if (!s.substring(m.start, k).contains('gate:')) bad.add('${f.path}: ${s.substring(m.start, m.end + 40).split('\n').first}');
      }
    }
    expect(bad, isEmpty, reason: 'pass gate: ModelGate() (never the app-wide ModelGate.instance)');
  });
}
