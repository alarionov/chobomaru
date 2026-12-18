// Where the Summary gets its data: the core's period documents and the book's labels. Tests use a
// fixture fake; the app uses [BookStorePeriodSource].
import '../../store/book_store.dart';
import '../../core/json_read.dart';

abstract class PeriodSource {
  /// chobo_ledger_period `{kind, start, end, as_of?}` -> the period document.
  Future<Map<String, Object?>> period(Map<String, Object?> spec);

  /// `{categories: [{id, label, parent}], payment_methods: [{id, label}]}`; either may be missing.
  Future<Map<String, Object?>> bookInfo();
}

class BookStorePeriodSource implements PeriodSource {
  BookStorePeriodSource(this.book);
  final BookStore book;

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async {
    return coreObject(await book.engine.ledgerPeriod(appPeriodSpec(spec)), what: 'period');
  }

  @override
  Future<Map<String, Object?>> bookInfo() async {
    final out = <String, Object?>{};
    try {
      final c = await book.op({'op': 'categories'});
      out['categories'] = c['categories'];
    } catch (_) {}
    try {
      final i = await book.op({'op': 'info'});
      out['payment_methods'] = i['payment_methods'];
    } catch (_) {}
    return out;
  }
}
