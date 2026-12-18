// The book side of the chat tools (core store ops, store-and-periods.md), behind an interface so the
// screen is tested with a fake.
import 'dart:convert';

import '../store/book_store.dart';
import 'chat_tools.dart';

abstract class ChatBook {
  /// store op `categories` -> [(id, label)] in tree order (deleted ones left out).
  Future<List<ChatCategory>> categories();

  /// chobo_ledger_period(spec).
  Future<Map<String, Object?>> period(Map<String, Object?> spec);

  /// chobo_store_op(op) (propose_rule; nothing is written).
  Future<Map<String, Object?>> op(Map<String, Object?> op);

  /// chobo_ledger_apply(event).
  Future<Map<String, Object?>> apply(Map<String, Object?> event);

  /// chobo_ledger_decide(decision): a rule's apply-to-past decision, or Keep / Drop of a row an older book holds.
  Future<Map<String, Object?>> decide(Map<String, Object?> decision);
}

class BookStoreChatBook implements ChatBook {
  BookStoreChatBook(this.book);
  final BookStore book;

  @override
  Future<List<ChatCategory>> categories() async {
    try {
      final r = await book.op({'op': 'categories'});
      final list = <ChatCategory>[
        for (final c in (r['categories'] as List?) ?? const [])
          if (c is Map && c['id'] is String) (c['id'] as String, (c['label'] as String?) ?? c['id'] as String),
      ];
      if (list.isNotEmpty) return list;
    } catch (_) {}
    return defaultCategories;
  }

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async {
    final s = await book.engine.ledgerPeriod(appPeriodSpec(spec));
    return s.isEmpty ? {} : (jsonDecode(s) as Map).cast<String, Object?>();
  }

  @override
  Future<Map<String, Object?>> op(Map<String, Object?> op) => book.op(op);

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) => book.apply(event);

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) => book.decide(decision);
}
