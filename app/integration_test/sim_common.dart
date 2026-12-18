// Shared by every iOS simulator integration test (integration_test/*_test.dart); test-only, never imported by lib/.
// test/policy/integration_semantics_policy_test.dart checks that each test that calls testWidgets calls
// pinSemanticsOff first.
import 'package:flutter_test/flutter_test.dart';

/// iOS can switch platform semantics on in the middle of a test (an accessibility query from the system). The
/// binding then opens its own SemanticsHandle, which the test never disposes, and flutter_test fails the test AFTER
/// its body passed: "A SemanticsHandle was active at the end of the test" (M8, packs M5 on the iOS 27.2 simulator,
/// out/packs-m8/m5x5 on the Mac). An explicit tester.ensureSemantics() does not help: the binding's handle is a
/// second one. Hide the platform value for the test instead, so the binding never opens a handle of its own.
void pinSemanticsOff(WidgetTester t) => t.platformDispatcher.semanticsEnabledTestValue = false;
