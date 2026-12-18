// What the Book screen needs from the household book, as one small interface: the app uses
// [BookLedgerSource] (BookStore, i.e. the core through the engine isolate); tests use a fixture-backed fake.
import '../../l10n/app_localizations.dart';
import '../../store/book_store.dart';
import '../../core/json_read.dart';
import '../../ui/display_names.dart';

/// One category of the book's active set. [parent] is the id of its group, or null at the top.
class BookCategory {
  const BookCategory(this.id, this.label, [this.parent]);
  final String id;
  final String label;
  final String? parent;
}

/// One of the book's payment methods (store op `payment_methods` / info `payment_methods`).
class BookPayment {
  const BookPayment(this.id, this.label, [this.cls]);
  final String id;
  final String label;

  /// cash | credit_card | qr | e_money | ... (the core's `class`), when known.
  final String? cls;

  static BookPayment fromJson(Map p) => BookPayment('${p['id'] ?? ''}', p.str('label') ?? '${p['id'] ?? ''}', p.str('class'));
}

/// The book's payment methods from store op `payment_methods` (else info `payment_methods`); the
/// default set only when the book has none (an old core).
Future<List<BookPayment>> loadBookPayments(BookStore book) async {
  try {
    final p = await book.paymentMethods();
    if (p.isNotEmpty) return [for (final m in p) BookPayment.fromJson(m)];
  } catch (_) {}
  try {
    final i = await book.op({'op': 'info'});
    final p = i['payment_methods'];
    final ms = objects(p);
    if (ms.isNotEmpty) return [for (final m in ms) BookPayment.fromJson(m)];
  } catch (_) {}
  return [for (final (id, cls, label) in defaultPaymentMethods) BookPayment(id, label, cls)];
}

/// Category tree (pre-order, as the core returns it) and payment methods.
class BookSetup {
  const BookSetup({required this.categories, required this.payments});
  final List<BookCategory> categories;
  final List<BookPayment> payments;

  /// The same setup with display names in [l]'s language (ids and the book unchanged; display_names.dart).
  BookSetup display(AppLocalizations? l) => BookSetup(
        categories: [for (final c in categories) BookCategory(c.id, categoryName(l, c.id, c.label), c.parent)],
        payments: [for (final p in payments) BookPayment(p.id, paymentName(l, p.id, p.label), p.cls)],
      );

  String categoryLabel(String id) {
    for (final c in categories) {
      if (c.id == id) return c.label;
    }
    return id;
  }

  String paymentLabel(String id) {
    for (final p in payments) {
      if (p.id == id) return p.label;
    }
    return id;
  }
}

String isoDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

abstract class LedgerSource {
  /// The rows dated in [start]..[end] (inclusive, the core's `rows {start, end}` window) with their
  /// `state` (live / held / discarded / deleted) and `file_sha256`.
  Future<List<Map<String, Object?>>> rows({required DateTime start, required DateTime end});

  /// The core's period document for the calendar month of [month] (never computed in Dart).
  Future<Map<String, Object?>> period(DateTime month);

  Future<BookSetup> setup();

  /// chobo_ledger_apply -> `{event_id, outcome, duplicate_of, decisions_needed}`.
  Future<Map<String, Object?>> apply(Map<String, Object?> event);

  /// chobo_ledger_decide `{key, decision: keep | delete, at}`.
  Future<Map<String, Object?>> decide(Map<String, Object?> decision);

  Future<void> deleteRow(String rowId);

  /// Store op `update_row`: [fields] are the changed ones only (date, category, amount_jpy,
  /// payment_method, store, note). One undo step. Throws with code `unsupported` (isUnsupportedEdit)
  /// for a foreign-currency or mixed-payment row.
  Future<Map<String, Object?>> updateRow(String rowId, Map<String, Object?> fields);

  /// Store op `undo`: reverts the newest action.
  Future<void> undo();

  /// The book's artifact (schema v6, store op `artifacts`) that row [rowId] is a view of: its OCR lines with
  /// boxes, image facts, `file_sha256`, items and sources; null when there is none (no artifact, an older
  /// book). A receipt's artifact id is its event id ([eventId]); otherwise the artifacts of the row's purchase
  /// [date] are searched for the row.
  Future<Map<String, Object?>?> artifactOf({required String rowId, required String eventId, required String date});

  /// Store op `set_item_category` (core pass15): item [idx] of receipt [artifactId] goes to [category]; the
  /// receipt's rows are re-derived. One undo step (`undo` false when nothing changed). The category is the
  /// user's choice: rules applied to past purchases leave it.
  Future<ItemEdit> setItemCategory(String artifactId, int idx, String category);
}

class BookLedgerSource implements LedgerSource {
  BookLedgerSource(this.book);
  final BookStore book;

  @override
  Future<ItemEdit> setItemCategory(String artifactId, int idx, String category) => book.setItemCategory(artifactId, idx, category, DateTime.now());

  @override
  Future<List<Map<String, Object?>>> rows({required DateTime start, required DateTime end}) =>
      book.rows(start: isoDate(start), end: isoDate(end));

  @override
  Future<Map<String, Object?>> period(DateTime month) => book.month(month);

  @override
  Future<BookSetup> setup() async {
    final cats = await book.op({'op': 'categories'});
    final categories = [
      // tolerant of a partial document: an entry without an id is skipped, a missing label shows the id
      for (final c in cats.objs('categories'))
        if (c.str('id') case final id?) BookCategory(id, c.str('label') ?? id, c.str('parent')),
    ];
    final payments = await loadBookPayments(book);
    return BookSetup(categories: categories, payments: payments);
  }

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) => book.apply(event);

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) => book.decide(decision);

  @override
  Future<void> deleteRow(String rowId) async {
    await book.op({'op': 'delete_row', 'row_id': rowId, 'at': isoLocal(DateTime.now())});
  }

  @override
  Future<Map<String, Object?>> updateRow(String rowId, Map<String, Object?> fields) => book.updateRow(rowId, fields, DateTime.now());

  @override
  Future<void> undo() async {
    await book.op({'op': 'undo'});
  }

  @override
  Future<Map<String, Object?>?> artifactOf({required String rowId, required String eventId, required String date}) async {
    bool mine(Map<String, Object?> a) => a.list_('rows').contains(rowId);
    try {
      if (eventId.isNotEmpty) {
        final a = (await book.artifacts(ids: [eventId])).where(mine).firstOrNull;
        if (a != null) return a;
      }
      return date.isEmpty ? null : (await book.artifacts(from: date, to: date)).where(mine).firstOrNull;
    } catch (_) {
      return null; // schema < 6 (`unsupported`) or a core without the op
    }
  }
}
