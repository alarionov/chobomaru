// Waiting for a condition in a host test without a wall-clock budget.
//
// A loop like `for (i = 0; i < 400 && !ok(); i++) await delay(5 ms)` fails whenever the machine is busy
// (a parallel suite, a build) for longer than its budget: the test then breaks for reasons that have
// nothing to do with the code. [until] waits as long as it takes; a real hang is still caught by the test's
// own timeout, and [what] names the condition in that failure.
import 'dart:async';

/// Waits until [ok] holds, re-checking after each turn of the event loop (and a short pause, so real file
/// I/O can progress). No deadline of its own: see the file comment.
Future<void> until(bool Function() ok, {String what = 'condition'}) async {
  var turns = 0;
  while (!ok()) {
    turns++;
    // first a few bare event-loop turns (pure-Dart progress), then short pauses (I/O)
    await (turns < 20 ? Future<void>.delayed(Duration.zero) : Future<void>.delayed(const Duration(milliseconds: 2)));
    if (turns % 5000 == 0) {
      // ~10 s of waiting: say what we wait for, in case the test's own timeout fires next
      // ignore: avoid_print
      print('still waiting for: $what');
    }
  }
}
