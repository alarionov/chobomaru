// Every simulator journey that starts the app must get past the introduction (kOnboarding): on a fresh
// install, or with an old layout's settings.json, the introduction covers the tabs and every tap fails with
// "Bad state: No element" (the v7c checklist, 2026-12-13: almost every journey failed that way). A journey
// that runs ChoboApp therefore calls skipOnboarding (integration_test/onboarding_skip.dart) or handles the
// `onboarding_skip` key itself.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every integration journey that runs ChoboApp gets past the introduction', () {
    final missing = <String>[];
    for (final f in Directory('integration_test').listSync().whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      final runs = 'runApp(ChoboApp('.allMatches(s).length;
      if (runs == 0) continue;
      final skips = 'await skipOnboarding(t)'.allMatches(s).length;
      final handled = s.contains("'onboarding_skip'");
      if (skips < runs && !handled) missing.add('${f.path}: runApp $runs, skipOnboarding $skips');
    }
    expect(missing, isEmpty);
  });

  test('journeys that start through a shared helper use one that skips the introduction', () {
    for (final name in ['rc1_common.dart', 'rc3_common.dart', 'v7_common.dart']) {
      final s = File('integration_test/$name').readAsStringSync();
      expect(s.contains('await skipOnboarding(t)'), isTrue, reason: name);
    }
  });
}
