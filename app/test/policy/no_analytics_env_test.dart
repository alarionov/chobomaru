// Regression (class), 2026-12-13: the Mac sim scripts exported FLUTTER_SUPPRESS_ANALYTICS=1, which overrode the
// project env's `true`; flutter wrote telemetry events (~/.dart-tool) during those builds. Every script in this
// tree that sets the variable sets it to `true`, and none turns analytics on or calls --disable-analytics (the owner
// forbids that command; suppression is by the variable only).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scripts suppress Flutter analytics with FLUTTER_SUPPRESS_ANALYTICS=true only', () {
    final bad = <String>[];
    var seen = 0;
    for (final root in ['tools', 'tool', 'integration_test']) {
      final d = Directory(root);
      if (!d.existsSync()) continue;
      for (final f in d.listSync(recursive: true).whereType<File>()) {
        if (!(f.path.endsWith('.sh') || f.path.endsWith('.bat'))) continue;
        final lines = f.readAsLinesSync();
        for (final (i, l) in lines.indexed) {
          if (l.trimLeft().startsWith('#')) continue;
          for (final m in RegExp(r'FLUTTER_SUPPRESS_ANALYTICS=(\S*)').allMatches(l)) {
            seen++;
            if (m[1] != 'true') bad.add('${f.path}:${i + 1}: $l');
          }
          if (l.contains('--disable-analytics') || l.contains('--enable-analytics') || l.contains('config --analytics')) {
            bad.add('${f.path}:${i + 1}: $l');
          }
        }
      }
    }
    expect(seen, greaterThan(0), reason: 'the sim scripts set it');
    expect(bad, isEmpty);
  });
}
