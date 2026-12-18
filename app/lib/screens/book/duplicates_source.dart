// "Find duplicates" (Book menu), step 1: the same receipt saved more than once. What a duplicate is, is decided by
// the core (owner rule: "the core decides, the app shows"); the app only shows the core's groups and sends the
// user's choices back. [CoreDuplicatesSource] is the core's ops (pass15, core store-and-periods.md "Duplicates
// (stage 1)"); tests drive the same class over a fake core (test/screens/book/fake_duplicates.dart).
//
// The core's report (op `duplicate_groups {stage: 1}`):
//   {stage, exact_copies: [{key, reason: same_image | same_receipt, keep: entry, remove: [entry], amount_leaving}],
//    exact_amount_leaving,
//    same_content: [{key, entries: [entry] (earliest first), fields: [{field: shop | date | total | items | photo |
//                    time | receipt_no, same, values: [one per entry]}], amount_leaving, tier: strong|medium|weak}]}
//   entry: {row_id, event_id, artifact_id, date, shop, amount (yen), added_at, row_ids (every row of the receipt:
//           a split receipt has several)}
// `amount_leaving`: the yen that leaves the totals when the group's extra entries are removed (all but the
// earliest); the app shows it, it never adds amounts up itself. Each action is one undo step in the core.
import '../../store/book_store.dart';
import 'ledger_source.dart';
import '../../core/json_read.dart';

/// One book entry in a duplicates group.
class DupEntry {
  const DupEntry(
      {required this.rowId, required this.eventId, required this.date, required this.shop, required this.amount, this.artifactId, this.addedAt, this.rowIds = const []});
  factory DupEntry.fromJson(Map j) => DupEntry(
        rowId: '${j['row_id']}',
        rowIds: [for (final r in j.list_('row_ids')) if (r is String && r.isNotEmpty) r],
        eventId: '${j['event_id'] ?? ''}',
        artifactId: j.str('artifact_id'),
        date: '${j['date'] ?? ''}',
        shop: '${j['shop'] ?? ''}',
        amount: j.int_('amount') ?? 0,
        addedAt: j.str('added_at'),
      );

  /// An entry the app can act on (it has a row id), else null: a malformed entry is never offered for removal.
  static DupEntry? tryFromJson(Object? j) => j is Map && j['row_id'] is String && (j['row_id'] as String).isNotEmpty ? DupEntry.fromJson(j) : null;
  final String rowId, eventId, date, shop;
  final String? artifactId, addedAt;

  /// Every row of this receipt (a split receipt has one per category); [rowId] is the first.
  final List<String> rowIds;

  /// The rows a removal of this entry takes out: all of the receipt's rows (never only the first part).
  List<String> get allRowIds => rowIds.isEmpty ? [rowId] : rowIds;

  /// Yen.
  final int amount;
}

/// The same receipt saved more than once: [keep] stays (the earliest), [remove] are the extra copies.
class ExactGroup {
  const ExactGroup({required this.key, required this.reason, required this.keep, required this.remove, required this.amountLeaving});
  factory ExactGroup.fromJson(Map j) => tryFromJson(j)!;

  /// The group, or null when it is not one the app can act on (no key, no entry to keep, nothing to remove).
  static ExactGroup? tryFromJson(Object? j) {
    if (j is! Map || j['key'] is! String) return null;
    final keep = DupEntry.tryFromJson(j['keep']);
    final remove = [for (final e in j.list_('remove')) ?DupEntry.tryFromJson(e)];
    if (keep == null || remove.isEmpty) return null;
    return ExactGroup(key: j['key'] as String, reason: j.str('reason') ?? '', keep: keep, remove: remove, amountLeaving: j.int_('amount_leaving') ?? 0);
  }
  final String key, reason;
  final DupEntry keep;
  final List<DupEntry> remove;
  final int amountLeaving;
}

/// One field of the matched-details table: whether it is the same in every entry, and each entry's value.
class FieldMatch {
  const FieldMatch(this.field, this.same, this.values);
  factory FieldMatch.fromJson(Map j) => FieldMatch('${j['field'] ?? ''}', j['same'] == true, [...j.list_('values')]);

  /// shop | date | total | items | photo | time | receipt_no.
  final String field;
  final bool same;
  final List<Object?> values;
}

/// Receipts with the same content (shop, date, total, items) but not the same image.
class ContentGroup {
  const ContentGroup({required this.key, required this.entries, required this.fields, required this.amountLeaving, this.tier});
  factory ContentGroup.fromJson(Map j) => tryFromJson(j)!;

  /// The group, or null when it is not one the app can act on (no key, fewer than two entries).
  static ContentGroup? tryFromJson(Object? j) {
    if (j is! Map || j['key'] is! String) return null;
    final entries = [for (final e in j.list_('entries')) ?DupEntry.tryFromJson(e)];
    if (entries.length < 2) return null;
    return ContentGroup(
        key: j['key'] as String,
        entries: entries,
        fields: [for (final f in j.objs('fields')) FieldMatch.fromJson(f)],
        amountLeaving: j.int_('amount_leaving') ?? 0,
        tier: j.str('tier'));
  }
  final String key;

  /// strong | medium | weak (the core's score); not shown in step 1.
  final String? tier;

  /// Earliest first: "Same receipt" keeps the first.
  final List<DupEntry> entries;
  final List<FieldMatch> fields;

  /// What leaves the totals when "Same receipt" removes all but the first.
  final int amountLeaving;
}

class DuplicatesReport {
  const DuplicatesReport({this.exact = const [], this.exactAmountLeaving = 0, this.sameContent = const []});
  factory DuplicatesReport.fromJson(Map j) => DuplicatesReport(
        exact: [for (final g in j.list_('exact_copies')) ?ExactGroup.tryFromJson(g)],
        exactAmountLeaving: j.int_('exact_amount_leaving') ?? 0,
        sameContent: [for (final g in j.list_('same_content')) ?ContentGroup.tryFromJson(g)],
      );
  final List<ExactGroup> exact;

  /// What leaves the totals when every extra copy is removed.
  final int exactAmountLeaving;
  final List<ContentGroup> sameContent;

  List<DupEntry> get extraCopies => [for (final g in exact) ...g.remove];
  bool get isEmpty => exact.isEmpty && sameContent.isEmpty;
}

/// The core cannot find duplicates (a core without the op, or a book not migrated yet: code `unsupported`).
class DuplicatesUnavailable implements Exception {
  const DuplicatesUnavailable();
  @override
  String toString() => 'duplicates: the core cannot answer yet';
}

/// What one removal did (`duplicates_remove_exact`, `duplicates_resolve same`, `remove_rows`): the rows removed,
/// the yen that left the totals, and whether the core made an undo step for it.
class DupRemoval {
  const DupRemoval({required this.removed, required this.amountLeaving, required this.undo});
  factory DupRemoval.fromJson(Map j) => DupRemoval(
        removed: [for (final r in j.list_('removed')) if (r is String) r],
        amountLeaving: j.int_('amount_leaving') ?? 0,
        undo: j['undo'] == true,
      );
  final List<String> removed;
  final int amountLeaving;
  final bool undo;
}

abstract class DuplicatesSource {
  /// The core's groups. Groups marked "Separate purchases" are not in it. Throws [DuplicatesUnavailable] when
  /// the core cannot answer.
  Future<DuplicatesReport> find();

  /// "Remove N extra copies (keep the earliest)": every exact group's copies (all their rows), ONE undo step.
  Future<DupRemoval> removeExact();

  /// "Same receipt": the group [key]'s entries but the earliest (all their rows), ONE undo step.
  Future<DupRemoval> removeSame(String key);

  /// Removes the rows [rowIds] (pass every row of a receipt: [DupEntry.allRowIds]) as ONE undo step.
  Future<DupRemoval> remove(List<String> rowIds);

  /// Reverts the newest step (a removal restores every row it removed).
  Future<void> undo();

  /// "Separate purchases": the group [key] is not a duplicate; the core remembers it and never lists it again.
  Future<void> markSeparate(String key);

  /// The entry's artifact (schema v6: lines, boxes, image facts, `file_sha256`), or null.
  Future<Map<String, Object?>?> artifactOf(DupEntry e);
}

/// A store op answering a JSON object (BookStore.op).
typedef DupStoreOp = Future<Map<String, Object?>> Function(Map<String, Object?> op);

/// The real source: the core's duplicate ops (pass15).
class CoreDuplicatesSource implements DuplicatesSource {
  CoreDuplicatesSource(BookStore book) : this.over(op: book.op, ledger: BookLedgerSource(book));

  /// Over any store op (tests: a fake core answering in the core's shapes).
  CoreDuplicatesSource.over({required this.op, required this.ledger, DateTime Function()? now}) : now = now ?? DateTime.now;
  final DupStoreOp op;
  final LedgerSource ledger;
  final DateTime Function() now;

  String get _at => isoLocal(now());

  /// A core that cannot answer yet (code `unsupported`: an older book before `migrate`, or a core without the op).
  Future<Map<String, Object?>> _call(Map<String, Object?> o) async {
    try {
      return await op(o);
    } catch (e) {
      if (isUnsupportedEdit(e)) throw const DuplicatesUnavailable();
      rethrow;
    }
  }

  @override
  Future<DuplicatesReport> find() async => DuplicatesReport.fromJson(await _call({'op': 'duplicate_groups', 'stage': 1}));

  @override
  Future<DupRemoval> removeExact() async => DupRemoval.fromJson(await _call({'op': 'duplicates_remove_exact', 'at': _at}));

  @override
  Future<DupRemoval> removeSame(String key) async =>
      DupRemoval.fromJson(await _call({'op': 'duplicates_resolve', 'key': key, 'action': 'same', 'at': _at}));

  @override
  Future<DupRemoval> remove(List<String> rowIds) async => DupRemoval.fromJson(await _call({'op': 'remove_rows', 'row_ids': rowIds, 'at': _at}));

  @override
  Future<void> undo() => ledger.undo();

  @override
  Future<void> markSeparate(String key) => _call({'op': 'duplicates_resolve', 'key': key, 'action': 'separate', 'at': _at});

  @override
  Future<Map<String, Object?>?> artifactOf(DupEntry e) => ledger.artifactOf(rowId: e.rowId, eventId: e.artifactId ?? e.eventId, date: e.date);
}
