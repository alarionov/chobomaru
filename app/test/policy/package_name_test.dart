// The project is no longer a proof of concept (owner, 2026-12-13: "why still poc?"): the Dart package is
// `chobomaru` and no source imports the old `chobo_poc` package. (Bundle ids are separate and unchanged: the store id
// ai.kmgn.chobomaru, and the dev id that stays so the test app on the owner's phone is not replaced.)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the package is chobomaru', () {
    expect(File('pubspec.yaml').readAsLinesSync().first, 'name: chobomaru');
  });

  test('no source imports the old chobo_poc package', () {
    final hits = <String>[];
    for (final dir in ['lib', 'test', 'integration_test', 'tool']) {
      final d = Directory(dir);
      if (!d.existsSync()) continue;
      for (final f in d.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        if (f.readAsStringSync().contains('package:chobo_' 'poc/')) hits.add(f.path);
      }
    }
    expect(hits, isEmpty);
  });
}
