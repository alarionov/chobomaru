// The book never waits for the model (simulator fault 2026-12-13: "Approve green" took over 60 s because every
// store op queued behind the background chat prefix build on the one core isolate). CoreEngine over fake
// isolates: the model isolate blocks on each call like the real one (one call at a time; a chat prefix build
// holds it until the test lets it go), the book isolate answers store ops. Tests (a)-(c), (e) of the fix, and
// the prefix build's cancel.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/chat/chat_book.dart' show BookStoreChatBook;
import 'package:chobomaru/chat/chat_prompt_state.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/wait.dart';

/// A blocking isolate: runs one message at a time, in order, through [handle].
class FakeIsolate {
  FakeIsolate(this.name, this.handle);
  final String name;
  final Future<Object?> Function(int id, String op, Object? arg) handle;
  late CoreEngine engine;
  final received = <String>[];
  final _queue = Queue<(int, String, Object?)>();
  bool _running = false;

  void send(Object m) {
    final (int id, String op, Object? arg) = m as (int, String, Object?);
    received.add(op);
    _queue.add((id, op, arg));
    if (!_running) unawaited(_pump());
  }

  Future<void> _pump() async {
    _running = true;
    while (_queue.isNotEmpty) {
      final (id, op, arg) = _queue.removeFirst();
      if (CallCancel.modelOps.contains(op)) engine.receive(CoreStarted(id));
      try {
        engine.receive((id, true, await handle(id, op, arg)));
      } on List catch (e) {
        engine.receive((id, false, e)); // [rc, last-error JSON], as the real isolates send it
      } catch (e) {
        engine.receive((id, false, '$e'));
      }
    }
    _running = false;
  }
}

/// The model isolate: a mode_prepare blocks it until [prepareGo] completes (the real one: ~70 s on the
/// simulator) or chobo_cancel arrives (when [honoursCancel]).
class FakeModel {
  FakeModel({this.honoursCancel = true});
  final bool honoursCancel;
  Completer<void> prepareGo = Completer<void>();
  Completer<void>? _cancel;
  final done = <String>[];
  int cancels = 0;

  void coreCancel() {
    cancels++;
    if (!honoursCancel) return;
    final c = _cancel;
    if (c != null && !c.isCompleted) c.complete(); // pass15f: nothing running = ignored, never sticky
  }

  Future<Object?> handle(int id, String op, Object? arg) async {
    try {
      switch (op) {
        case 'chat':
          final t = jsonDecode(arg as String) as Map;
          if (t['dry_run'] == true) return jsonEncode({'request_json': jsonEncode(t['categories'])});
          return jsonEncode({'content': 'ok', 'tool_calls': []});
        case 'mode_prepare':
          final c = _cancel = Completer<void>();
          await Future.any([prepareGo.future, c.future]);
          _cancel = null;
          if (c.isCompleted) throw [7, '{"code":"cancelled"}'];
          return 70000;
        case 'mode_export':
          return 40;
        case 'extract':
          return ['{"decision":"accept"}', 900];
        case 'load':
          return 1234;
        case 'metrics':
          return '{}';
        default:
          return null;
      }
    } finally {
      done.add(op);
    }
  }
}

/// The book isolate: answers store, ledger and period ops at once (a SQLite write is milliseconds).
class FakeBookCore {
  final ops = <String>[];
  var categories = [
    {'id': 'food', 'label': '食費'},
    {'id': 'daily', 'label': '日用品'},
  ];
  int _undo = 0;

  Future<Object?> handle(int id, String op, Object? arg) async {
    final j = arg is String ? jsonDecode(arg) as Map : null;
    final name = op == 'store_op' ? '${j!['op']}' : op;
    ops.add(name);
    if (op == 'store_op_bytes') return TransferableTypedData.fromList([utf8.encode('{"csv":""}')]);
    switch (name) {
      case 'ledger_apply':
        return jsonEncode({'event_id': j!['event_id'], 'outcome': 'applied', 'row_ids': ['r1']});
      case 'ledger_period':
        return jsonEncode({'period': 'month', 'total': 1569});
      case 'categories':
        return jsonEncode({'categories': categories});
      case 'add_category':
        categories = [...categories, {'id': '${j!['id']}', 'label': '${j['label']}'}];
        _undo++;
        return jsonEncode({'ok': true});
      case 'undo_list':
        return jsonEncode([if (_undo > 0) {'id': _undo, 'label': 'apply_batch 1'}]);
      case 'apply_batch':
        _undo++;
        return jsonEncode({
          'events': [
            for (final e in (j!['events'] as List)) {'event_id': (e as Map)['event_id'], 'result': 'applied', 'outcome': {}}
          ],
          'undo': true,
        });
      case 'container':
        return jsonEncode({'protected': false});
      default:
        return jsonEncode({'ok': true});
    }
  }
}

({CoreEngine engine, FakeIsolate model, FakeIsolate book, FakeModel m, FakeBookCore b}) wiredEngine({bool honoursCancel = true}) {
  final m = FakeModel(honoursCancel: honoursCancel);
  final b = FakeBookCore();
  final model = FakeIsolate('chobo-core', m.handle);
  final book = FakeIsolate('chobo-book', b.handle);
  final e = CoreEngine.wired(toModel: model.send, toBook: book.send, coreCancel: m.coreCancel);
  model.engine = e;
  book.engine = e;
  return (engine: e, model: model, book: book, m: m, b: b);
}

Map<String, Object?> event(String id) => {
      'event_id': id,
      'kind': 'receipt',
      'receipt': {'total': 1569, 'merchant': 'フレッシュマートさくら'},
    };

/// Starts the chat prefix build (prepareChatPrefix: dry run, then mode_prepare) and waits until it holds
/// the model isolate.
Future<Future<String>> prefixRunning(({CoreEngine engine, FakeIsolate model, FakeIsolate book, FakeModel m, FakeBookCore b}) w,
    Directory dir, List<(String, String)> cats, {PrefixStop? stop}) async {
  final f = prepareChatPrefix(w.engine, File('${dir.path}/states/chat.state'), cats, stop: stop);
  await until(() => w.model.received.contains('mode_prepare'), what: 'mode_prepare running');
  return f;
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('engine_lanes'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('(a) a save during a chat prefix build completes in under 1 s', () async {
    final w = wiredEngine();
    final book = BookStore.over(w.engine, '${dir.path}/book.sqlite');
    final prefix = await prefixRunning(w, dir, const [('food', '食費')]);
    final sw = Stopwatch()..start();
    final r = await book.apply(event('ev-1'));
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    expect(r['outcome'], 'applied');
    expect(w.m.done, isNot(contains('mode_prepare'))); // the prefix is still being built
    w.m.prepareGo.complete();
    expect(await prefix, startsWith('chat prefix computed'));
  });

  test('(b) "Approve green" during a chat prefix build completes in under 1 s', () async {
    final w = wiredEngine();
    final book = BookStore.over(w.engine, '${dir.path}/book.sqlite');
    final store = ReceiptStore(ledger: book, op: book.rawOp);
    final prefix = await prefixRunning(w, dir, const [('food', '食費')]);
    final sw = Stopwatch()..start();
    final out = await approveBatch(store, [event('ev-1'), event('ev-2')], DateTime(2026, 12, 13, 10));
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    expect(out.byEvent.keys, ['ev-1', 'ev-2']);
    expect(out.undoId, isNotNull);
    expect(w.b.ops, containsAllInOrder(['undo_list', 'apply_batch', 'undo_list']));
    expect(w.m.done, isNot(contains('mode_prepare')));
    w.m.prepareGo.complete();
    await prefix;
  });

  test('(c) a category change followed at once by a save: the save is not delayed by the prefix rebuild', () async {
    final w = wiredEngine();
    final book = BookStore.over(w.engine, '${dir.path}/book.sqlite');
    // the first prefix is ready
    w.m.prepareGo.complete();
    await prepareChatPrefix(w.engine, File('${dir.path}/states/chat.state'), await BookStoreChatBook(book).categories());
    w.m.prepareGo = Completer<void>();
    // a new category, then the prefix rebuild (what bookChanged starts) and, at once, a save
    await book.op({'op': 'add_category', 'id': 'pet', 'label': 'ペット'});
    final cats = await BookStoreChatBook(book).categories();
    expect(cats.map((c) => c.$1), contains('pet'));
    final rebuild = await prefixRunning(w, dir, cats);
    final sw = Stopwatch()..start();
    await book.apply(event('ev-3'));
    await book.month(DateTime(2026, 12)); // and Summary
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    expect(w.m.done.where((o) => o == 'mode_prepare'), hasLength(1)); // the rebuild still runs
    w.m.prepareGo.complete();
    expect(await rebuild, startsWith('chat prefix computed'));
  });

  test('the book is not delayed even when the core ignores chobo_cancel for a prefix build', () async {
    final w = wiredEngine(honoursCancel: false);
    final book = BookStore.over(w.engine, '${dir.path}/book.sqlite');
    final stop = PrefixStop();
    final prefix = await prefixRunning(w, dir, const [('food', '食費')], stop: stop);
    stop.stop(); // cancel sent (and re-sent while it runs), ignored: mode_prepare keeps the model isolate
    expect(w.m.cancels, greaterThanOrEqualTo(1));
    final sw = Stopwatch()..start();
    await book.apply(event('ev-4'));
    await book.op({'op': 'undo'});
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    w.m.prepareGo.complete();
    await expectLater(prefix, throwsA(isA<PrefixStopped>())); // never kept: no export, no key
    expect(w.model.received, isNot(contains('mode_export')));
    expect(File('${dir.path}/states/chat.state.key').existsSync(), isFalse);
  });

  test('(d, engine) user work preempts a prefix build: chobo_cancel stops it, the extract runs, nothing is kept', () async {
    final w = wiredEngine();
    final gate = ModelGate();
    final stop = PrefixStop();
    final release = await gate.acquire('prepare', background: true, onPreempt: stop.stop);
    final prefix = await prefixRunning(w, dir, const [('food', '食費')], stop: stop);
    final scan = gate.acquire('scan').then((rel) async {
      try {
        return await w.engine.extract(const [], const {});
      } finally {
        rel();
      }
    });
    await expectLater(prefix, throwsA(isA<PrefixStopped>()));
    release();
    final (text, _) = await scan;
    expect(text, contains('accept'));
    expect(w.m.cancels, greaterThanOrEqualTo(1));
    expect(w.model.received, ['chat', 'mode_prepare', 'extract']); // no export of a stopped build
    expect(File('${dir.path}/states/chat.state.key').existsSync(), isFalse);
  });

  group('(e) isolation policy: no store, ledger, period or container op ever goes to the model isolate', () {
    test('every book call of CoreEngine, BookStore and the chat book goes to the book isolate', () async {
      final w = wiredEngine();
      final e = w.engine;
      final book = BookStore.over(e, '${dir.path}/book.sqlite');
      await e.storeOpen({'path': ':memory:'});
      await e.storeOp({'op': 'info'});
      expect(utf8.decode(await e.storeOpBytes({'op': 'export_book'})), '{"csv":""}');
      await e.ledgerApply(event('ev-5'));
      await e.ledgerDecide({'decision': 'x'});
      await e.ledgerPeriod({'period': 'month'});
      await e.container({'op': 'probe', 'path': '/x'}, Uint8List.fromList([1, 2, 3]));
      await e.container({'op': 'probe', 'path': '/x'}, null);
      await book.op({'op': 'undo'});
      await book.rawOp({'op': 'undo_list'});
      await book.month(DateTime(2026, 12));
      await BookStoreChatBook(book).categories();
      await e.storeClose();
      expect(w.model.received, isEmpty);
      expect(w.book.received.toSet(), CoreEngine.bookOps);
    });

    test('model calls go to the model isolate only', () async {
      final w = wiredEngine();
      final e = w.engine;
      w.m.prepareGo.complete();
      await e.loadModel({'model': 'x'});
      await e.modePrepare({'mode': 'extract'});
      await e.modeStateExport('extract', '${dir.path}/x');
      await e.extract(const [], const {});
      await e.chatTurn({'messages': []});
      await e.metrics();
      await e.memoryPressure(1);
      await e.unloadModel();
      expect(w.book.received, isEmpty);
      expect(w.model.received.toSet(), CoreEngine.modelIsolateOps);
    });

    test('the two isolates answer disjoint op sets; the model isolate has no store handle', () {
      expect(CoreEngine.bookOps.intersection(CoreEngine.modelIsolateOps), isEmpty);
      for (final op in ['store_open', 'store_close', 'store_op', 'store_op_bytes', 'ledger_apply', 'ledger_decide', 'ledger_period', 'container']) {
        expect(CoreEngine.bookOps, contains(op));
      }
      // the source: the model isolate's dispatcher has no case for a book op and never touches the store
      final src = File('lib/core/engine.dart').readAsStringSync();
      final model = src.substring(src.indexOf('static void _modelMain'), src.indexOf('static void _bookMain'));
      expect(RegExp(r"case '(store_|ledger_|container)").hasMatch(model), isFalse);
      expect(model, isNot(contains('ChoboStoreT')));
      final bookMain = src.substring(src.indexOf('static void _bookMain'));
      expect(bookMain.substring(0, bookMain.indexOf('\n}\n')), isNot(contains('ChoboT>')));
    });
  });
}
