// Every iOS simulator integration test that calls testWidgets pins platform semantics off first
// (pinSemanticsOff, integration_test/sim_common.dart). Without it, an accessibility query from iOS during the test
// makes the binding open a SemanticsHandle the test never disposes, and flutter_test fails the run AFTER the test
// body passed ("A SemanticsHandle was active at the end of the test"; M8, packs M5 on the iOS 27.2 simulator).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sim_common.dart defines pinSemanticsOff with the test value', () {
    final s = File('integration_test/sim_common.dart').readAsStringSync();
    expect(s, contains('void pinSemanticsOff(WidgetTester t)'));
    expect(s, contains('semanticsEnabledTestValue = false'));
  });

  test('every integration test that calls testWidgets calls pinSemanticsOff first', () {
    final files = Directory('integration_test').listSync().whereType<File>().where((f) => f.path.endsWith('_test.dart')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final missing = <String>[];
    var checked = 0;
    for (final f in files) {
      final s = f.readAsStringSync();
      final calls = RegExp(r'testWidgets\(').allMatches(s).length;
      if (calls == 0) continue;
      checked++;
      final pins = RegExp(r'^\s*pinSemanticsOff\((\w+)\);', multiLine: true).allMatches(s).length;
      if (pins < calls || !s.contains("import 'sim_common.dart';")) missing.add('${f.path} (testWidgets $calls, pinSemanticsOff $pins)');
      // the pin is the first statement of each test body
      for (final m in RegExp(r'testWidgets\([^\n]*\((\w+)\) async \{\n([^\n]*)\n').allMatches(s)) {
        if (!m.group(2)!.trim().startsWith('pinSemanticsOff(${m.group(1)});')) missing.add('${f.path}: first line of a test body is "${m.group(2)!.trim()}"');
      }
    }
    expect(checked, greaterThan(0));
    expect(missing, isEmpty, reason: 'add pinSemanticsOff(t) as the first line of each testWidgets body');
  });
}
