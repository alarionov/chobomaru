// ModelGate: user work (scan, chat, unload) goes ahead of background work (the chat prefix build) and
// preempts it while it holds the gate; FIFO among user work is kept.
import 'package:chobomaru/core/model_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('user waiters go ahead of a queued background waiter; FIFO among users', () async {
    final g = ModelGate();
    final order = <String>[];
    final first = await g.acquire('scan');
    // each holder records itself and releases at once
    Future<void> take(String who, {bool background = false}) async {
      final r = await g.acquire(who, background: background);
      order.add(who);
      r();
    }

    final waits = [take('prepare', background: true), take('chat'), take('scan')];
    first();
    await Future.wait(waits);
    expect(order, ['chat', 'scan', 'prepare']);
    expect(g.busy, isFalse);
  });

  test('user work preempts a background holder once; a user holder is never preempted', () async {
    final g = ModelGate();
    var preempts = 0;
    final rel = await g.acquire('prepare', background: true, onPreempt: () => preempts++);
    expect(g.holderIsBackground, isTrue);
    final chat = g.acquire('chat');
    final scan = g.acquire('scan');
    expect(preempts, 1);
    rel();
    final relChat = await chat;
    expect(g.holder, 'chat');
    expect(g.holderIsBackground, isFalse);
    var bgPreempts = 0;
    final bg = g.acquire('prepare', background: true, onPreempt: () => bgPreempts++);
    relChat();
    (await scan)();
    (await bg)();
    expect(bgPreempts, 0);
    expect(g.busy, isFalse);
  });
}
