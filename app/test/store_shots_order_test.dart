// The App Store shots: the journey (integration_test/store_screens_test.dart) and the Mac script that takes and
// checks the PNGs (tools/store-screens-sim.sh) list the same shots in the same order. The order changed on
// 2026-12-13: the Scan list with green and amber results is the first shot, the introduction the last.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/held_back.dart';

const _expected = [
  '01-scan-list', '02-review', '03-book', '04-budget', '05-charts', '06-rules', '07-duplicates', '08-export', '09-onboarding', //
];

void main() {
  test('the store journey lists the shots in the expected order', () {
    final journey = File('integration_test/store_screens_test.dart').readAsStringSync();
    final shots = {
      for (final m in RegExp(r"(?:storeShot\(t, |skipShot\()'(\d\d)', '([a-z-]+)'").allMatches(journey)) '${m[1]}-${m[2]}',
    }.toList()
      ..sort();
    expect(shots, _expected);
    // every shot is also listed in the journey's header comment
    for (final s in _expected) {
      expect(journey.contains('//   $s'), isTrue, reason: s);
    }
  });

  test('the sim script takes the same shots in the same order', () {
    final script = File('tools/store-screens-sim.sh').readAsStringSync();
    final line = RegExp(r'^SHOTS="([^"]*)"', multiLine: true).firstMatch(script);
    expect(line, isNotNull);
    expect(line![1]!.split(' '), _expected);
  }, skip: heldBack(['tools/store-screens-sim.sh']));
}
