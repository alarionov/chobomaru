// The store calls Export/Import needs, as one narrow interface: the real one goes through the engine
// isolate (BookStore), host tests use a fake. Every call is an existing core op
// (core/docs/store-and-periods.md); nothing here talks to the network.
import 'dart:typed_data';

import '../../store/book_store.dart';
import '../../core/json_read.dart';

abstract class ExchangeStore {
  /// chobo_store_op; the decoded result (a map for most ops, a list for `rows` / `undo_list`).
  Future<Object?> op(Map<String, Object?> op);

  /// chobo_ledger_apply.
  Future<Map<String, Object?>> apply(Map<String, Object?> event);

  /// chobo_ledger_decide `{key, decision: keep | delete, at}`.
  Future<Map<String, Object?>> decide(Map<String, Object?> decision);
}

/// A store that can hand an op's answer over as UTF-8 bytes (export_book of a big book: never a Dart string or
/// tree of it). Host fakes need not implement it (BookExchange then reads the decoded answer).
abstract class RawExchangeStore {
  Future<Uint8List> opBytes(Map<String, Object?> op);
}

/// The open book through the engine isolate.
class BookStoreExchange implements ExchangeStore, RawExchangeStore {
  BookStoreExchange(this.book);
  final BookStore book;

  @override
  Future<Object?> op(Map<String, Object?> op) async {
    return coreAny(await book.engine.storeOp(op), what: '${op['op']}');
  }

  @override
  Future<Uint8List> opBytes(Map<String, Object?> op) => book.opBytes(op);

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) => book.apply(event);

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) => book.decide(decision);
}

extension ExchangeStoreX on ExchangeStore {
  Future<Map<String, Object?>> opMap(Map<String, Object?> o) async {
    final r = await op(o);
    if (r != null && r is! Map) throw CoreAnswerError('${o['op']}: not an object');
    return object(r);
  }

  Future<List<Map<String, Object?>>> opList(Map<String, Object?> o, [String? key]) async {
    var r = await op(o);
    if (key != null && r is Map) r = r[key];
    if (r != null && r is! List) throw CoreAnswerError('${o['op']}: not a list');
    return objects(r);
  }
}
