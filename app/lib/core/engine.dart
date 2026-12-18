import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'chobo_ffi.dart';
import 'json_bytes.dart';

/// The core on two long-lived background isolates, so the book never waits for the model:
/// - "chobo-core" (the model isolate) owns the chobo_t handle: model load, mode_prepare, extract, chat turns,
///   memory pressure, metrics, unload. Each call blocks that isolate (a chat prefix build: about a minute).
/// - "chobo-book" (the book isolate) owns the store handle (chobo_store_t, separate from chobo_t; core
///   store-and-periods.md: "one thread at a time per handle"): every store, ledger, period and container op.
///   chobo_container takes no chobo_t (files and a password only), so it runs there too.
/// No book op is ever sent to the model isolate ([bookOps]; test/core/engine_lanes_test.dart). The UI isolate
/// never waits on the core. Cancel calls chobo_cancel (thread-safe) directly with the handle's address.
/// A NUL-terminated UTF-8 JSON document in native memory at [address] ([length] bytes without the NUL), owned
/// by the caller until the call returns (CoreEngine.ledgerApply).
class NativeJson {
  const NativeJson(this.address, this.length);
  final int address, length;
}

class CoreEngine {
  CoreEngine._(this._toModel, this._toBook, this._coreCancel, this.version, this.specHash, this.hasContainer);

  /// A CoreEngine over two message sinks instead of isolates (host tests: fake model and book isolates that
  /// answer through [receive]). Production uses [start].
  @visibleForTesting
  factory CoreEngine.wired(
          {required void Function(Object message) toModel,
          required void Function(Object message) toBook,
          void Function()? coreCancel,
          String version = '{"core":"test"}',
          String specHash = '0000000000000000',
          bool hasContainer = true}) =>
      CoreEngine._(toModel, toBook, coreCancel ?? () {}, version, specHash, hasContainer);

  final void Function(Object) _toModel;
  final void Function(Object) _toBook;
  final void Function() _coreCancel;
  final String version;
  final String specHash;

  /// The linked core has chobo_container (password-protected export files).
  final bool hasContainer;
  int _next = 0;

  /// The ops that run on the book isolate (the store handle); everything else runs on the model isolate.
  static const bookOps = {'store_open', 'store_close', 'store_op', 'store_op_bytes', 'ledger_apply', 'ledger_decide', 'ledger_period', 'container'};

  /// The ops the model isolate answers (chobo_t). Disjoint from [bookOps].
  static const modelIsolateOps = {'load', 'mode_prepare', 'mode_export', 'unload', 'extract', 'pressure', 'metrics', 'chat'};

  static Future<CoreEngine> start({String config = '{}'}) async {
    final rp = ReceivePort(), bp = ReceivePort();
    CoreEngine? engine;
    final early = <Object?>[]; // replies that could arrive before the engine exists (none in practice)
    void route(Object? m) => engine == null ? early.add(m) : engine.receive(m);
    final first = Completer<List>(), bookFirst = Completer<SendPort>();
    rp.listen((m) => first.isCompleted ? route(m) : first.complete(m as List));
    bp.listen((m) => bookFirst.isCompleted ? route(m) : bookFirst.complete(m as SendPort));
    await Isolate.spawn(_modelMain, (rp.sendPort, config), debugName: 'chobo-core');
    final init = await first.future; // [SendPort, handleAddr, version, specHash, hasContainer] or [null, error]
    if (init[0] == null) throw StateError('core init failed: ${init[1]}');
    await Isolate.spawn(_bookMain, bp.sendPort, debugName: 'chobo-book');
    final book = await bookFirst.future;
    final model = init[0] as SendPort;
    final handle = init[1] as int;
    final e = engine = CoreEngine._(model.send, book.send,
        () => ChoboLib.instance.cancel(Pointer<ChoboT>.fromAddress(handle)), init[2] as String, init[3] as String, init[4] as bool);
    early.forEach(e.receive);
    return e;
  }

  final _pending = <int, Completer<Object?>>{};
  final _tokenSinks = <int, void Function(String)>{};

  /// A message from either isolate: a chat token piece `(id, text)`, a model call's start ([CoreStarted]), or a
  /// result `(id, ok, value)`.
  @visibleForTesting
  void receive(Object? m) {
    if (m is (int, String)) {
      _tokenSinks[m.$1]?.call(m.$2); // a chat token piece; the result follows as (id, ok, v)
      return;
    }
    if (m is CoreStarted) {
      calls.started(m.id);
      return;
    }
    final (int id, bool ok, Object? v) = m as (int, bool, Object?);
    // a call cancelled by us that finished anyway: its result is unwanted and discarded (CANCELLED to the caller)
    final err = calls.finished(id, ok ? null : (v is List ? ChoboError(v[0] as int, v[1] as String) : StateError('$v')));
    _tokenSinks.remove(id);
    final c = _pending.remove(id);
    if (c == null) return;
    err == null ? c.complete(v) : c.completeError(err);
  }

  Future<T> _call<T>(String op, [Object? arg, void Function(int id)? onId]) {
    final id = _next++;
    final c = Completer<Object?>();
    _pending[id] = c;
    onId?.call(id);
    _post(id, op, arg);
    return c.future.then((v) => v as T);
  }

  late final calls = CallCancel(coreCancel: () => _coreCancel());

  void _send(int id, String op, Object? arg) {
    if (bookOps.contains(op)) {
      _toBook((id, op, arg));
    } else {
      assert(modelIsolateOps.contains(op), 'unknown core op $op');
      _toModel((id, op, arg));
    }
  }

  void _post(int id, String op, Object? arg) {
    calls.posted(id, op, arg);
    _send(id, op, arg);
  }

  /// Stops the model call [id] (see [CallCancel.cancel]).
  void cancelCall(int id) => calls.cancel(id);

  /// chobo_model_load. Returns elapsed ms.
  Future<int> loadModel(Map<String, Object?> modelJson) => _call<int>('load', jsonEncode(modelJson));

  /// chobo_mode_prepare: computes, or imports from state_file, the KV state of the mode's fixed prompt
  /// prefix; it is restored at the start of every request of that mode (prompt reuse that survives
  /// long previous requests and app restarts). The core refuses a mismatching file and rebuilds.
  /// [onId] gets the call's id at once (for [cancelCall]: a background prefix build yields to user work).
  Future<int> modePrepare(Map<String, Object?> spec, {void Function(int id)? onId}) =>
      _call<int>('mode_prepare', jsonEncode(spec), onId);

  /// chobo_mode_state_export: writes the mode's saved state to [path].
  Future<int> modeStateExport(String mode, String path, {void Function(int id)? onId}) =>
      _call<int>('mode_export', [mode, path], onId);

  Future<void> unloadModel() => _call<Object?>('unload');

  /// chobo_extract(lines, opts) -> the result JSON text, and the wall time.
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts) async {
    final r = await _call<List>('extract', [jsonEncode(lines), jsonEncode(opts)], (id) => _lastExtract = id);
    return (r[0] as String, r[1] as int);
  }

  int? _lastExtract;

  Future<String> metrics() => _call<String>('metrics');

  /// chobo_memory_pressure: 1 = saved states out of RAM, 2 = adapter unloaded, 3 = model unloaded.
  Future<void> memoryPressure(int level) => _call<Object?>('pressure', level);

  // ---- household store (chobo_store_t, separate from chobo_t), on the book isolate: it owns the handle, so
  // the handle is only ever used from one thread at a time, and no book call waits for a model call.
  // Every call takes and returns JSON text.

  Future<void> storeClose() => _call<Object?>('store_close');

  /// chobo_store_open(config): `{"path", "create"?, "synchronous"?}`. A second call is a no-op.
  Future<void> storeOpen(Map<String, Object?> config) => _call<Object?>('store_open', jsonEncode(config));

  /// chobo_store_op(store, op) -> JSON text.
  Future<String> storeOp(Map<String, Object?> op) => _call<String>('store_op', jsonEncode(op));

  /// chobo_store_op(store, op) -> the answer as UTF-8 bytes, never a Dart string (export_book of a big book: the
  /// answer is hundreds of MB; json_bytes.dart reads it without decoding the whole).
  Future<Uint8List> storeOpBytes(Map<String, Object?> op) async =>
      (await _call<TransferableTypedData>('store_op_bytes', jsonEncode(op))).materialize().asUint8List();

  /// chobo_ledger_apply(store, event) -> JSON text. An event that holds a [RawJson] (an import's rows.json) is
  /// encoded straight into one native buffer ([encodeJsonBytes]: the member's bytes spliced in, no Dart string of
  /// it), which the book isolate passes to the core; it is freed when the call returns.
  Future<String> ledgerApply(Map<String, Object?> event) async {
    if (!containsRawJson(event)) return _call<String>('ledger_apply', jsonEncode(event));
    Pointer<Uint8> buf = nullptr;
    final bytes = encodeJsonBytes(event, alloc: (n) {
      buf = malloc<Uint8>(n + 1);
      buf[n] = 0;
      return buf.asTypedList(n);
    });
    try {
      return await _call<String>('ledger_apply', NativeJson(buf.address, bytes.length));
    } finally {
      malloc.free(buf);
    }
  }

  /// chobo_ledger_decide(store, decision) -> JSON text.
  Future<String> ledgerDecide(Map<String, Object?> decision) => _call<String>('ledger_decide', jsonEncode(decision));

  /// chobo_ledger_period(store, spec) -> JSON text.
  Future<String> ledgerPeriod(Map<String, Object?> spec) => _call<String>('ledger_period', jsonEncode(spec));

  /// chobo_chat_turn(turn): [onToken] gets the generated text as it arrives (whole characters, in
  /// order, before the result); completes with the result JSON text. Stop with [cancel]
  /// (ChoboError.cancelled).
  /// [onId] gets the call's id at once (for [cancelCall]).
  Future<String> chatTurn(Map<String, Object?> turn, {void Function(String piece)? onToken, void Function(int id)? onId}) =>
      _call<String>('chat', jsonEncode(turn), (id) {
        if (onToken != null) _tokenSinks[id] = onToken;
        onId?.call(id);
      });

  /// chobo_container(op, password) -> the result JSON text (core docs/export-container.md). Runs on the
  /// book isolate (it takes no chobo_t: files and a password only; Argon2id takes a fraction of a second and
  /// 64 MiB there). The password bytes are moved to the book isolate and [password] is zeroed here at once;
  /// the book isolate copies them into a native buffer for the call and zeroes both afterwards. Errors:
  /// [ChoboError] with the last-error JSON (`code`: wrong_password_or_damaged, not_protected, empty_password, ...).
  Future<String> container(Map<String, Object?> op, Uint8List? password) {
    final t = password == null ? null : TransferableTypedData.fromList([password]);
    password?.fillRange(0, password.length, 0);
    return _call<String>('container', [jsonEncode(op), t]);
  }

  /// Stops the last extract (the Scan tab's Cancel), if it has not finished.
  void cancel() {
    final id = _lastExtract;
    if (id != null) cancelCall(id);
  }

  /// The model isolate: owns chobo_t; answers [modelIsolateOps] only.
  static void _modelMain((SendPort, String) args) {
    final (reply, config) = args;
    final lib = ChoboLib.instance;
    final h = using((a) {
      final out = a<Pointer<ChoboT>>();
      final rc = lib.open(config.toNativeUtf8(allocator: a), out);
      return rc == 0 ? out.value : nullptr;
    });
    if (h == nullptr) {
      reply.send([null, lib.lastError(nullptr).toDartString()]);
      return;
    }
    final rp = ReceivePort();
    reply.send([rp.sendPort, h.address, lib.version().toDartString(), lib.specHash().toDartString(), lib.hasContainer]);
    Never fail(int rc) => throw [rc, lib.lastError(h).toDartString()]; // last error is per thread

    rp.listen((m) {
      final (int id, String op, Object? arg) = m as (int, String, Object?);
      if (CallCancel.modelOps.contains(op)) reply.send(CoreStarted(id));
      try {
        final sw = Stopwatch()..start();
        Object? result;
        switch (op) {
          case 'load':
            final rc = using((a) => lib.modelLoad(h, (arg as String).toNativeUtf8(allocator: a), nullptr, nullptr));
            if (rc != 0) fail(rc);
            result = sw.elapsedMilliseconds;
          case 'mode_prepare':
            final rc = using((a) => lib.modePrepare(h, (arg as String).toNativeUtf8(allocator: a)));
            if (rc != 0) fail(rc);
            result = sw.elapsedMilliseconds;
          case 'mode_export':
            final l = arg as List;
            final rc = using((a) => lib.modeStateExport(
                h, (l[0] as String).toNativeUtf8(allocator: a), (l[1] as String).toNativeUtf8(allocator: a)));
            if (rc != 0) fail(rc);
            result = sw.elapsedMilliseconds;
          case 'unload':
            final rc = lib.modelUnload(h);
            if (rc != 0) fail(rc);
          case 'extract':
            final l = arg as List;
            result = using((a) {
              final out = a<Pointer<Utf8>>()..value = nullptr;
              final rc = lib.extract(h, (l[0] as String).toNativeUtf8(allocator: a),
                  (l[1] as String).toNativeUtf8(allocator: a), out);
              if (rc != 0) fail(rc);
              return [lib.take(out.value), sw.elapsedMilliseconds];
            });
          case 'pressure':
            final rc = lib.memoryPressure(h, arg as int);
            if (rc != 0) fail(rc);
          case 'metrics':
            result = using((a) {
              final out = a<Pointer<Utf8>>()..value = nullptr;
              final rc = lib.metrics(h, out);
              if (rc != 0) fail(rc);
              return lib.take(out.value);
            });
          case 'chat':
            // The core calls the token callback on this thread, inside the blocking call, so it must be
            // isolateLocal (a listener callback would only run after the call returned). Each piece goes
            // straight to the UI isolate; bytes of a split character wait for the next piece.
            final pend = <int>[];
            final cb = NativeCallable<ChoboTokenCbC>.isolateLocal((Pointer<Uint8> p, int len, Pointer<Void> _) {
              pend.addAll(p.asTypedList(len));
              final n = _utf8Complete(pend);
              if (n > 0) {
                reply.send((id, utf8.decode(pend.sublist(0, n), allowMalformed: true)));
                pend.removeRange(0, n);
              }
              return 0; // cancel goes through chobo_cancel
            }, exceptionalReturn: 0);
            try {
              result = using((a) {
                final out = a<Pointer<Utf8>>()..value = nullptr;
                final rc = lib.chatTurn(h, (arg as String).toNativeUtf8(allocator: a), cb.nativeFunction, nullptr, out);
                if (rc != 0) fail(rc);
                return lib.take(out.value);
              });
            } finally {
              cb.close();
            }
          default:
            throw StateError('not a model op: $op'); // book ops run on the book isolate only
        }
        reply.send((id, true, result));
      } catch (e) {
        reply.send((id, false, e is List ? e : '$e'));
      }
    });
  }

  /// The book isolate: owns the store handle; answers [bookOps] only. Never touches chobo_t.
  static void _bookMain(SendPort reply) {
    final lib = ChoboLib.instance;
    final rp = ReceivePort();
    reply.send(rp.sendPort);
    // chobo_last_error is per thread (the handle argument is not needed for store and container calls)
    Never fail(int rc) => throw [rc, lib.lastError(nullptr).toDartString()];
    Pointer<ChoboStoreT> store = nullptr;
    // one store call: JSON in (text, or a NUL-terminated native buffer the caller owns: [NativeJson]), JSON out
    // (text, or [bytes]: a TransferableTypedData of the answer's UTF-8, never a Dart string)
    Object storeCall(int Function(Pointer<ChoboStoreT>, Pointer<Utf8>, Pointer<Pointer<Utf8>>) fn, Object? arg, {bool bytes = false}) {
      if (store == nullptr) throw StateError('store not open');
      return using((a) {
        final out = a<Pointer<Utf8>>()..value = nullptr;
        final input = arg is NativeJson ? Pointer<Utf8>.fromAddress(arg.address) : (arg as String).toNativeUtf8(allocator: a);
        final rc = fn(store, input, out);
        if (rc != 0) fail(rc);
        if (!bytes) return lib.take(out.value);
        final p = out.value;
        if (p == nullptr) return TransferableTypedData.fromList(const []);
        try {
          return TransferableTypedData.fromList([p.cast<Uint8>().asTypedList(p.length)]);
        } finally {
          lib.free(p);
        }
      });
    }

    rp.listen((m) {
      final (int id, String op, Object? arg) = m as (int, String, Object?);
      try {
        Object? result;
        switch (op) {
          case 'store_open':
            if (store == nullptr) {
              store = using((a) {
                final out = a<Pointer<ChoboStoreT>>()..value = nullptr;
                final rc = lib.storeOpen((arg as String).toNativeUtf8(allocator: a), out);
                if (rc != 0) fail(rc);
                return out.value;
              });
            }
          case 'store_close':
            if (store != nullptr) lib.storeClose(store);
            store = nullptr;
          case 'store_op':
            result = storeCall(lib.storeOp, arg);
          case 'store_op_bytes':
            result = storeCall(lib.storeOp, arg, bytes: true);
          case 'ledger_apply':
            result = storeCall(lib.ledgerApply, arg);
          case 'ledger_decide':
            result = storeCall(lib.ledgerDecide, arg);
          case 'ledger_period':
            result = storeCall(lib.ledgerPeriod, arg);
          case 'container':
            final l = arg as List;
            final pw = (l[1] as TransferableTypedData?)?.materialize().asUint8List();
            result = using((a) {
              final out = a<Pointer<Utf8>>()..value = nullptr;
              final n = pw?.length ?? 0;
              final buf = a<Uint8>(n == 0 ? 1 : n);
              final view = buf.asTypedList(n == 0 ? 1 : n);
              try {
                if (pw != null) view.setAll(0, pw);
                pw?.fillRange(0, pw.length, 0);
                final rc = lib.container((l[0] as String).toNativeUtf8(allocator: a), pw == null ? nullptr : buf, n, out);
                if (rc != 0) fail(rc);
                return lib.take(out.value);
              } finally {
                view.fillRange(0, view.length, 0); // the password never outlives the call
              }
            });
          default:
            throw StateError('not a book op: $op'); // model ops run on the model isolate only
        }
        reply.send((id, true, result));
      } catch (e) {
        reply.send((id, false, e is List ? e : '$e'));
      }
    });
  }
}

/// Per-call cancel on top of chobo_cancel. Core pass15f ("Threads and cancel"): chobo_cancel reaches only the call
/// running at that moment; a cancel while nothing runs, or one that races the start or the end of a call, is ignored
/// and never reaches the next call (the old sticky flag is gone, and with it the re-send of a call that came back
/// CANCELLED). So, per call:
/// - a cancel is sent to the core only once its own call runs (the model isolate reports each call's start); a
///   cancel for a queued call waits for that start, and the start re-checks it at once;
/// - while the call still runs it is sent again every [retry] (one that landed before the core entered the call
///   was ignored), never once the call ended or another model call was posted behind it (that one could be next);
/// - a result of a cancelled call that finished anyway is discarded here: the caller gets CANCELLED.
/// Pure bookkeeping (host-tested); CoreEngine wires it to the isolate.
class CallCancel {
  CallCancel({required this.coreCancel, this.retry = const Duration(milliseconds: 10)});
  final void Function() coreCancel;
  final Duration retry;

  static const modelOps = {'load', 'mode_prepare', 'mode_export', 'extract', 'chat'};
  final _ops = <int>{}; // model calls not finished yet
  final _cancelWanted = <int>{};
  int? _running; // the model call running on the core isolate now
  Timer? _again;

  /// Model calls not finished yet.
  int get pending => _ops.length;

  void posted(int id, String op, Object? arg) {
    if (modelOps.contains(op)) _ops.add(id);
  }

  void started(int id) {
    _running = id;
    if (_cancelWanted.contains(id)) _send(id); // the re-check right after the start
  }

  /// The core answered call [id] with [err] (null: a result). Returns what the caller gets: [err], or CANCELLED
  /// for a call the app cancelled: a result that came anyway is discarded, and any error is the cancel too (a core
  /// before 2026-12-13 could fail a cancelled decode with ERR_INTERNAL; whatever the core says after the app's own
  /// cancel, the caller sees a cancel: no error banner, no diagnostics error).
  Object? finished(int id, Object? err) {
    if (_running == id) _running = null;
    _ops.remove(id);
    final wanted = _cancelWanted.remove(id);
    if (!wanted || (err is ChoboError && err.cancelled)) return err;
    return ChoboError(ChoboStatus.cancelled,
        jsonEncode({'code': 'cancelled', 'message': err == null ? 'result discarded after a cancel' : 'error after a cancel: $err'}));
  }

  /// Stops model call [id]: now if it runs, at its start if it is still queued; nothing once it ended.
  void cancel(int id) {
    if (!_ops.contains(id) || !_cancelWanted.add(id)) return;
    if (_running == id) _send(id);
  }

  void _send(int id) {
    coreCancel();
    _again?.cancel();
    _again = Timer.periodic(retry, (t) {
      // only while this call still runs and nothing was posted behind it
      if (_running != id || !_cancelWanted.contains(id) || _ops.any((o) => o > id)) {
        t.cancel();
        if (identical(_again, t)) _again = null;
        return;
      }
      coreCancel();
    });
  }
}

/// The model isolate began model call [id] (sent just before the blocking call).
class CoreStarted {
  const CoreStarted(this.id);
  final int id;
}

/// Length of the longest prefix of [b] that ends on a whole UTF-8 character.
int _utf8Complete(List<int> b) {
  var i = b.length;
  // step back over at most 3 continuation bytes to the lead byte of the last character
  var k = i - 1;
  while (k >= 0 && i - k <= 4 && (b[k] & 0xC0) == 0x80) {
    k--;
  }
  if (k < 0) return 0;
  final lead = b[k];
  final need = lead < 0x80 ? 1 : (lead & 0xE0) == 0xC0 ? 2 : (lead & 0xF0) == 0xE0 ? 3 : (lead & 0xF8) == 0xF0 ? 4 : 1;
  return i - k >= need ? i : k;
}
