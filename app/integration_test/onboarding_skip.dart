// The introduction (lib/screens/onboarding, kOnboarding) covers the tabs on a first launch, and on any
// launch whose settings.json has no `onboarding_done` (an old-version layout too). Every journey calls
// [skipOnboarding] right after its start's init wait: it taps Skip when the introduction shows, and does
// nothing when the tabs already show.
import 'package:chobomaru/app/shell.dart' show HomePage;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Waits up to [seconds] for the introduction or the tab shell; taps Skip if the introduction shows and
/// waits for the tabs. Returns true when the introduction was shown (and skipped).
Future<bool> skipOnboarding(WidgetTester t, {int seconds = 20}) async {
  bool shown() => find.byKey(const ValueKey('onboarding_skip')).evaluate().isNotEmpty;
  bool home() => find.byType(HomePage).evaluate().isNotEmpty;
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!shown() && !home() && DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 200));
  }
  if (!shown()) return false;
  await t.tap(find.byKey(const ValueKey('onboarding_skip')).first);
  final end2 = DateTime.now().add(Duration(seconds: seconds));
  while (!home() && DateTime.now().isBefore(end2)) {
    await t.pump(const Duration(milliseconds: 200));
  }
  // the onboarding-done write is unawaited in the app: give it a moment before a journey reads settings.json
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  // ignore: avoid_print
  print('CHOBO_ONBOARDING skipped (tabs ${home() ? 'shown' : 'NOT shown'})');
  return true;
}
