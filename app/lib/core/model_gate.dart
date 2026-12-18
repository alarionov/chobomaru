// One model call at a time, in the app's own order: a chat turn and a receipt's extract take the gate
// (FIFO between them), so a scan started while the chat is generating waits behind it, and the Scan tab can
// say so. The core's model isolate would serialise the calls anyway; the gate makes the wait visible and
// keeps a cancel aimed at one call from reaching another.
//
// Background work (the chat prefix build, nobody asked for it at that moment) takes the gate with
// `background: true`: user work (a scan's extract, a chat turn, an unload) always goes ahead of it in the
// queue, and when user work arrives while background work holds the gate, the holder's `onPreempt` is called
// (once) so it stops (chobo_cancel) and gives the gate back; it is rescheduled afterwards. Core pass15f ignores a
// cancel that races a call's start or end, so the background holder never starts a call once preempted, checks
// again right after each call returns, and discards a result that arrives after the preempt (chat_prompt_state.dart
// PrefixStop); CallCancel sends chobo_cancel only while the call runs.
// Book work never takes this gate: it runs on its own isolate (CoreEngine).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

class ModelGate extends ChangeNotifier {
  /// The app's gate (one core per process).
  static final instance = ModelGate();

  /// Who holds the gate now ('chat' | 'scan' | 'unload' | 'prepare'), or null.
  String? holder;

  /// The holder is background work (it yields to user work).
  bool get holderIsBackground => holder != null && _holderBackground;
  bool _holderBackground = false;
  void Function()? _holderPreempt;
  final _waiters = <_Waiter>[];

  bool get busy => holder != null;

  /// Who gave the gate back last ('chat' | 'scan' | 'unload' | 'prepare'), or null before any release.
  String? lastReleased;

  /// User work is waiting for the gate (background work never starts a call then).
  bool get userWaiting => _waiters.any((w) => !w.background);

  /// Waits for the gate; call the returned function once to release it. [background]: queued after every
  /// user waiter, and [onPreempt] is called when user work wants the gate while this one holds it.
  Future<void Function()> acquire(String who, {bool background = false, void Function()? onPreempt}) async {
    if (holder == null) {
      _take(who, background, onPreempt);
      notifyListeners();
    } else {
      final w = _Waiter(who, background, onPreempt);
      if (background) {
        _waiters.add(w);
      } else {
        // ahead of every background waiter, behind the user waiters already queued (FIFO among users)
        final i = _waiters.indexWhere((x) => x.background);
        i < 0 ? _waiters.add(w) : _waiters.insert(i, w);
        _preemptHolder();
      }
      await w.done.future; // the releaser made us the holder
    }
    var released = false;
    return () {
      if (released) return;
      released = true;
      lastReleased = holder;
      if (_waiters.isEmpty) {
        holder = null;
        _holderBackground = false;
        _holderPreempt = null;
      } else {
        final w = _waiters.removeAt(0);
        _take(w.who, w.background, w.onPreempt);
        w.done.complete();
      }
      notifyListeners();
    };
  }

  void _take(String who, bool background, void Function()? onPreempt) {
    holder = who;
    _holderBackground = background;
    _holderPreempt = onPreempt;
  }

  void _preemptHolder() {
    if (!_holderBackground) return;
    final p = _holderPreempt;
    _holderPreempt = null; // once
    p?.call();
  }
}

class _Waiter {
  _Waiter(this.who, this.background, this.onPreempt);
  final String who;
  final bool background;
  final void Function()? onPreempt;
  final done = Completer<void>();
}
