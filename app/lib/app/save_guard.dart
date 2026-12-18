// Saves that must run to completion (a receipt into the book and its "To review" item cleared, a bulk approval,
// a manual entry). The subscription lock (lib/app/shell.dart HomePageState) waits for [SaveGuard.idle] before it
// closes the views, so a lapse mid-save never leaves a saved receipt listed in "To review" (a later save would
// add it twice). A save is short: the lock waits for it, never for a dialog the user has to answer.
import 'dart:async';

class SaveGuard {
  int _running = 0;
  final _waiters = <Completer<void>>[];

  bool get busy => _running > 0;

  /// Runs [save]; [idle] waits for it.
  Future<T> run<T>(Future<T> Function() save) async {
    _running++;
    try {
      return await save();
    } finally {
      _running--;
      if (_running == 0) {
        for (final w in _waiters) {
          w.complete();
        }
        _waiters.clear();
      }
    }
  }

  /// Completes when no save is running (at once when none is).
  Future<void> idle() {
    if (_running == 0) return Future.value();
    final w = Completer<void>();
    _waiters.add(w);
    return w.future;
  }
}

/// The app's one guard.
final saveGuard = SaveGuard();
