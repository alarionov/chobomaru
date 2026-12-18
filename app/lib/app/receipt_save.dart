// Saving a receipt into the book: the ONE path the review screen and the bulk approvals of the Scan list
// share (ledger apply + final.json). Every store call of a save is in [ReceiptStore]; no amount is computed
// in Dart (core docs/store-and-periods.md "Review flow"):
//   - a receipt event with `item_categories`: the core splits it by category (one event, one undo step);
//     the same event with `options.dry_run` is the preview (`allocation`);
//   - `apply_batch`: "Approve green" / "Approve all" as ONE undo action; every receipt counts at once (the
//     core's default `duplicates: count`, pass15): duplicates are resolved later in Book > Find duplicates;
//   - undo_list / undo / delete_row (Undo), classify, categories;
//   - propose_item_rule ("this item -> that category next time", writes nothing) and its confirmation
//     with the chat's rule event ([applyRuleProposal]).
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import '../chat/chat_book.dart';
import '../chat/chat_controller.dart' show applyRuleProposal;
import '../chat/chat_tools.dart' show ChatCategory;
import '../core/chobo_ffi.dart' show ChoboError;
import '../store/book_store.dart';
import 'receipt_photos.dart' show recordedImageSha;
import '../ui/ime.dart' show parseIsoDate, parseRegistration, parseTaxRate, parseYen;
import '../core/json_read.dart';
import 'plain_error.dart' show logRaw;

/// A store op with any JSON answer (undo_list answers an array).
typedef StoreOp = Future<Object?> Function(Map<String, Object?> op);

/// [v] (a store op's answer) as an object; anything else is a malformed answer ([CoreAnswerError]).
Map<String, Object?> _answer(Object? v, String what) => v is Map ? v.cast<String, Object?>() : throw CoreAnswerError('$what: not an object');

/// The store calls of a receipt save, in one place. A malformed core answer throws [CoreAnswerError]
/// (shown in plain words), never a cast error.
class ReceiptStore {
  ReceiptStore({required this.ledger, required this.op});
  final LedgerApi ledger;
  final StoreOp op;

  /// The current book (null when it is not open).
  static ReceiptStore? current() {
    final b = BookStore.current;
    return b == null ? null : ReceiptStore(ledger: b, op: b.rawOp);
  }

  Future<Map<String, Object?>> apply(Map<String, Object?> event) => ledger.apply(event);

  /// The split the core would make (the same event, `options.dry_run`): writes nothing.
  Future<Allocation> preview(Map<String, Object?> event) async {
    final r = await ledger.apply({
      ...event,
      'options': {...?event.objOrNull('options'), 'dry_run': true}
    });
    return Allocation.fromJson(r.objOrNull('allocation') ?? (throw CoreAnswerError('preview: no allocation')));
  }

  /// `apply_batch`: every event in its own savepoint, all applied ones ONE undo action.
  Future<Map<String, Object?>> applyBatch(List<Map<String, Object?>> events, DateTime at) async =>
      _answer(await op({'op': 'apply_batch', 'at': isoLocal(at), 'events': events}), 'apply_batch');

  /// The newest undo action (`{id, label}`), or null.
  Future<Map<String, Object?>?> undoTop() async {
    final r = await op({'op': 'undo_list'});
    return objects(r).firstOrNull;
  }

  Future<void> undo() => op({'op': 'undo'});
  Future<void> deleteRow(String rowId, DateTime at) => op({'op': 'delete_row', 'row_id': rowId, 'at': isoLocal(at)});

  /// Core `classify {receipt}` (contract §5): `{label, dominant, items: [{index, category, set, rule}], ...}`.
  Future<Map<String, Object?>> classify(Map<String, Object?> input) async =>
      _answer(await op({'op': 'classify', 'receipt': input}), 'classify');

  /// (id, label) of the book's active categories, pre-order.
  /// The categories a receipt (or one of its items) can be filed under: the core's list without the
  /// fixed-cost ones (`"fixed": true`, e.g. 住居費 / 光熱費: entered on the fixed-cost form, never from a receipt).
  Future<List<(String, String)>> categories() async {
    final r = _answer(await op({'op': 'categories'}), 'categories');
    return [
      for (final c in r.objs('categories'))
        if (c['fixed'] != true && c.str('id') != null) (c.str('id')!, c.str('label') ?? c.str('id')!)
    ];
  }

  /// Core `propose_item_rule` (store-and-periods.md "Rule from an item"): propose_rule's document
  /// (`valid`, `problems`, `rule`, `explanation`, `would_change`, `needs_category`) plus `item_label` and
  /// `item_word`. Writes nothing. [shop] only when the user limits the rule to this receipt's shop.
  Future<Map<String, Object?>> proposeItemRule({required String itemLabel, required String category, String? shop, required DateTime now}) async =>
      _answer(
          await op({
            'op': 'propose_item_rule',
            'item_label': itemLabel,
            'category': category,
            'shop': ?shop,
            'created': isoLocal(now).substring(0, 10),
          }),
          'propose_item_rule');

  /// Core `item_suspects` (store-and-periods.md "Questionable items"): pure, writes nothing. [receipt] is the
  /// answer with the review screen's current items (indexes = positions in its `items`), [lines] the per-box
  /// OCR lines ([ocrBoxLines]), [altOcr] `{engine, lines}` of a second engine when one read the photo.
  Future<ItemSuspects> itemSuspects({required Map<String, Object?> receipt, required List<Map<String, Object?>> lines, Map<String, Object?>? altOcr}) async =>
      ItemSuspects.fromJson(_answer(await op({'op': 'item_suspects', 'receipt': receipt, 'lines': lines, 'alt_ocr': ?altOcr}), 'item_suspects'));

  /// After Confirm: the same rule event as the chat (rule add; apply_to_past only when [applyToPast]).
  /// Returns `{rule_added, past_purchases_changed}`.
  Future<Map<String, Object?>> confirmItemRule(Map<String, Object?> proposal, DateTime now, {bool applyToPast = false}) =>
      applyRuleProposal(_RuleBook(this), proposal, now, applyToPast: applyToPast);
}

/// The book side [applyRuleProposal] needs (apply only), over this store.
class _RuleBook implements ChatBook {
  _RuleBook(this.store);
  final ReceiptStore store;
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) => store.apply(event);
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) => store.ledger.decide(decision);
  @override
  Future<Map<String, Object?>> op(Map<String, Object?> o) async => _answer(await store.op(o), '${o['op']}');
  @override
  Future<List<ChatCategory>> categories() => store.categories();
  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) => throw UnsupportedError('period');
}

/// One part of the core's split: the category, its yen and the item indexes in it.
class AllocationPart {
  const AllocationPart(this.category, this.amount, this.items);
  final String category;
  final int amount;
  final List<int> items;
}

/// The core's `allocation` `{mode, parts, main_category, unallocated, rate_assumed?, rate_unknown?}`.
class Allocation {
  const Allocation(
      {required this.mode, required this.parts, required this.main, required this.unallocated, this.rateAssumed = const {}, this.rateUnknown = const []});
  factory Allocation.fromJson(Map<String, Object?> j) => Allocation(
        mode: '${j['mode'] ?? ''}',
        parts: [
          for (final p in j.objs('parts'))
            if (p.str('category') != null && p.int_('amount') != null)
              AllocationPart(p.str('category')!, p.int_('amount')!, [for (final i in p.list_('items')) ?integer(i)])
        ],
        main: j.str('main_category') ?? '',
        unallocated: j.int_('unallocated') ?? 0,
        rateAssumed: {
          for (final r in j.objs('rate_assumed'))
            if (r.int_('index') != null && r.int_('tax_rate') != null) r.int_('index')!: r.int_('tax_rate')!
        },
        rateUnknown: [for (final i in j.list_('rate_unknown')) ?integer(i)],
      );
  final String mode;
  final List<AllocationPart> parts;
  final String main;

  /// total − the parts' item amounts (already added to [main]; shown, never spread).
  final int unallocated;

  /// Items without a tax rate that took the receipt's only rate (item index -> 8 | 10).
  final Map<int, int> rateAssumed;

  /// Items without a tax rate where the receipt has both rates (or none): counted by amount only.
  final List<int> rateUnknown;
}

/// The core refused a split (`unsupported`: not one JPY row with one payment method; `unallocatable`: a
/// part would go negative; `invalid_input`: an item value the split cannot use): the code, else null.
/// Each of these saves the receipt unsplit and says so plainly.
String? splitRefusal(Object e) {
  final s = e is ChoboError ? e.detail : '$e';
  return RegExp(r'"code"\s*:\s*"(unsupported|unallocatable|invalid_input)"').firstMatch(s)?.group(1);
}

/// The receipt's prefilled values in final.json's receipt shape (final.json `changed` compares to these).
Map<String, Object?> originalReceipt(Map<String, Object?> result) {
  final rc = result.obj('receipt');
  return {
    ...rc,
    'date': result['date_iso'] ?? rc['date'],
    'items': [
      for (final i in rc.list_('items'))
        if (i is Map) {'name': i['name'], 'amount': i['amount'], 'tax_rate': i['tax_rate']}
    ],
  };
}

/// The receipt as read (no edits), as the review screen would save it untouched; null when the total,
/// the date or the shop is missing (such a receipt needs the review screen).
ConfirmedReceipt? confirmedFromResult(Map<String, Object?> result, {required String category, String paymentMethod = 'cash'}) {
  final o = originalReceipt(result);
  final merchant = '${o['merchant'] ?? o['store'] ?? ''}'.trim();
  final date = parseIsoDate('${o['date'] ?? ''}');
  final total = o['total'] == null ? null : parseYen('${o['total']}');
  if (merchant.isEmpty || date == null || total == null) return null;
  final reg = o['registration_number'] == null ? null : parseRegistration('${o['registration_number']}');
  return ConfirmedReceipt(
    merchant: merchant,
    date: date,
    total: total,
    registrationNumber: reg,
    items: [
      for (final i in objects(o['items']))
        if ('${i['name'] ?? ''}'.trim().isNotEmpty || i['amount'] != null)
          {
            'name': '${i['name'] ?? ''}'.trim(),
            'amount': i['amount'] == null ? null : parseYen('${i['amount']}'),
            'tax_rate': i['tax_rate'] == null ? null : parseTaxRate('${i['tax_rate']}'),
          }
    ],
    category: category,
    paymentMethod: paymentMethod,
  );
}

/// What the extraction read beside the items: `adjustments` (`{label, amount, tax_rate, item?}`), the
/// printed taxes. The core's allocation uses them (receipt schema v3).
Map<String, Object?> receiptExtras(Map<String, Object?>? result) {
  final rc = object(result?['receipt']);
  final adj = [
    for (final a in rc.list_('adjustments'))
      if (a is Map && a['amount'] is num)
        {
          'label': a['label'] ?? '',
          'amount': (a['amount'] as num).toInt(),
          'tax_rate': a['tax_rate'] is num ? (a['tax_rate'] as num).toInt() : null,
          if (a['item'] is num) 'item': (a['item'] as num).toInt(),
        }
  ];
  return {
    if (adj.isNotEmpty) 'adjustments': adj,
    if (rc['tax_8'] is num) 'tax_8': (rc['tax_8'] as num).toInt(),
    if (rc['tax_10'] is num) 'tax_10': (rc['tax_10'] as num).toInt(),
  };
}

/// The classifier input (contract §5) for a confirmed receipt.
Map<String, Object?> classifyInput(ConfirmedReceipt r, List<String> lines, {bool discount = false}) => {
      'store': r.merchant,
      'lines': lines,
      'date': r.date,
      'total': r.total,
      'items': r.items,
      'discount': discount,
    };

/// The OCR lines the model was given.
List<String> ocrLinesOf(Map<String, Object?>? ocr) => [
      for (final l in list(ocr?['lines']))
        if (l is Map && l['text'] is String) l['text'] as String
    ];

/// The per-box OCR lines with their geometry (`{text, box?, row?}`), in [ocrLinesOf]'s order: the same index
/// is the same line in both.
List<Map<String, Object?>> ocrBoxLines(Map<String, Object?>? ocr) => [
      for (final l in list(ocr?['lines']))
        if (l is Map && l['text'] is String) {'text': l['text'], if (l['box'] is List) 'box': l['box'], if (l['row'] is int) 'row': l['row']}
    ];

/// The OCR lines as the book's artifact stores them (core store-and-periods.md "Artifacts and items", schema
/// v6: `receipt.lines`, objects `{text, box?, poly?, row?, score?}`): the same lines, in the same order, as
/// [ocrLinesOf] and [ocrBoxLines], so a line's index is the same everywhere (the core's sources, item_suspects,
/// lib/ui/receipt_view.dart). Only the five keys the core keeps are sent.
List<Map<String, Object?>> artifactLines(Map<String, Object?>? ocr) => [
      for (final l in list(ocr?['lines']))
        if (l is Map && l['text'] is String)
          {
            'text': l['text'],
            if (l['box'] is List) 'box': l['box'],
            if (l['poly'] is List) 'poly': l['poly'],
            if (l['row'] is int) 'row': l['row'],
            if (l['score'] is num) 'score': l['score'],
          }
    ];

/// The OCR image size `(w, h)` in pixels (the boxes' coordinate space): `image_size` or `detail.image_size`.
(int, int)? ocrImageSize(Map<String, Object?>? ocr) {
  for (final v in [ocr?['image_size'], objectOrNull(ocr?['detail'])?['image_size']]) {
    if (v is List && v.length >= 2 && v[0] is num && v[1] is num && (v[0] as num) > 0 && (v[1] as num) > 0) {
      return ((v[0] as num).round(), (v[1] as num).round());
    }
  }
  return null;
}

/// What a receipt event adds to the book's artifact beside `ocr_lines` (schema v6, "Filling at apply"):
/// `lines` with their boxes, `image {w, h, present}` and `scan_date`. Merged into the event's `receipt`, so
/// the drawn receipt (lib/ui/receipt_view.dart) can be rebuilt from the book without the scan folder.
/// [photoKept]: the app keeps this receipt's photo (`photos/<file_sha256>`, lib/app/receipt_photos.dart).
/// `orientation` is 0: the boxes are in the pixels of the photo as stored (the app never rotates one against the
/// other; core pass15: degrees clockwise, 0 | 90 | 180 | 270, no EXIF meaning). No `time`: the core reads the
/// receipt's time from the lines itself (pass15; a sent time is ignored). Empty without OCR lines (then the event
/// is `manual`).
Map<String, Object?> receiptArtifact(Map<String, Object?>? ocr, {String? scanDate, required bool photoKept}) {
  final lines = artifactLines(ocr);
  if (lines.isEmpty) return const {};
  final size = ocrImageSize(ocr);
  return {
    'lines': lines,
    'image': {if (size != null) 'w': size.$1, if (size != null) 'h': size.$2, 'present': photoKept, 'orientation': 0},
    'scan_date': ?scanDate,
  };
}


/// One item of the core's `item_suspects` answer.
class SuspectItem {
  const SuspectItem(
      {required this.index,
      this.amount,
      this.amountLines,
      this.nameLines,
      this.suspect = false,
      this.reasons = const [],
      this.reader = ReaderCheck.notChecked,
      this.confirmed = false});
  final int index;
  final num? amount;

  /// Core pass15f `reader`: what the second reader saw on the item's amount (never `agree` without one).
  final ReaderCheck reader;

  /// Core pass15f `confirmed`: the amount is an integer above 0, name and amount on one printed row, and the item
  /// is not suspect.
  final bool confirmed;

  /// Line indexes into the lines sent, best first; null when not printed anywhere.
  final List<int>? amountLines, nameLines;
  final bool suspect;
  final List<String> reasons;
}

/// The second reader's verdict on a value (core pass15f item_suspects `reader`): `agree`, `differ`, `not_checked`
/// (also any other or missing value).
enum ReaderCheck {
  agree,
  differ,
  notChecked;

  static ReaderCheck of(Object? v) => switch (v) { 'agree' => agree, 'differ' => differ, _ => notChecked };
}

/// One printed value of the `checked` block: the value as read, the lines it is printed on (empty: not printed as
/// read), and the second reader's verdict.
class CheckedValue {
  const CheckedValue({this.value, this.lines = const [], this.reader = ReaderCheck.notChecked});
  final Object? value;
  final List<int> lines;
  final ReaderCheck reader;
  bool get printed => lines.isNotEmpty;
}

/// The core's `checked` block of item_suspects (core pass15f "Checked facts"): what was verified, facts only. The
/// review's "Checked" lines are built from this and nothing else.
class CheckedFacts {
  const CheckedFacts({
    this.secondReader = false,
    this.dates = const [],
    this.dateCount = 0,
    this.date = const CheckedValue(),
    this.total = const CheckedValue(),
    this.shop = const CheckedValue(),
    this.itemsAgree = 0,
    this.itemsDiffer = 0,
    this.itemsNotChecked = 0,
    this.confirmed = 0,
  });

  /// Null when the answer has no `checked` block (a core before pass15f).
  static CheckedFacts? fromJson(Object? v) {
    if (v is! Map) return null;
    List<int> ints(Object? x) => x is List ? [for (final i in x) if (i is num) i.toInt()] : const [];
    int n(Object? x) => x is num && x >= 0 ? x.toInt() : 0;
    CheckedValue val(Object? x) =>
        x is Map ? CheckedValue(value: x['value'], lines: ints(x['lines']), reader: ReaderCheck.of(x['reader'])) : const CheckedValue();
    final items = v['items'] is Map ? v['items'] as Map : const {};
    return CheckedFacts(
      secondReader: v['second_reader'] == true,
      dates: [
        for (final d in (v['dates'] is List ? v['dates'] as List : const []))
          if (d is Map && d['date'] is String) (d['date'] as String, ints(d['lines']))
      ],
      dateCount: n(v['date_count']),
      date: val(v['date']),
      total: val(v['total']),
      shop: val(v['shop']),
      itemsAgree: n(items['agree']),
      itemsDiffer: n(items['differ']),
      itemsNotChecked: n(items['not_checked']),
      confirmed: n(v['confirmed']),
    );
  }

  /// A second reader's lines were given (`alt_ocr`); without one nothing is ever `agree`.
  final bool secondReader;

  /// Every distinct full date printed, in order of first appearance, with its lines.
  final List<(String, List<int>)> dates;
  final int dateCount;
  final CheckedValue date, total, shop;
  final int itemsAgree, itemsDiffer, itemsNotChecked;

  /// Items whose amount is confirmed (see [SuspectItem.confirmed]).
  final int confirmed;
  int get items => itemsAgree + itemsDiffer + itemsNotChecked;
}

/// A removal the core computed: the item indexes, the items' sum after it, and the check it makes hold.
class SuspectRemoval {
  const SuspectRemoval({required this.remove, required this.sum, this.holds, this.allSuspect = false});
  final List<int> remove;
  final int sum;
  final String? holds;
  final bool allSuspect;
}

/// The core's `item_suspects` answer (store-and-periods.md "Questionable items"). The core marks; the review
/// screen only shows what it marked.
class ItemSuspects {
  const ItemSuspects(
      {required this.sum, required this.sumHolds, this.targets = const {}, this.items = const [], this.proposals = const [], this.removeMarked, this.checked});
  factory ItemSuspects.fromJson(Map<String, Object?> j) {
    List<int>? ints(Object? v) => v is List ? [for (final x in v) if (x is num) x.toInt()] : null;
    String? holds(Object? v) => v is String ? v : null;
    final rm = j['remove_marked'];
    return ItemSuspects(
      sum: j.int_('sum') ?? 0,
      sumHolds: j['sum_holds'] == true,
      targets: {
        for (final t in j.list_('targets'))
          if (t is Map && t['check'] is String && t['amount'] is num) t['check'] as String: (t['amount'] as num).toInt()
      },
      items: [
        for (final i in j.list_('items'))
          if (i is Map && i['index'] is num)
            SuspectItem(
              index: (i['index'] as num).toInt(),
              amount: i.num_('amount'),
              amountLines: ints(i.obj('source')['amount']),
              nameLines: ints(i.obj('source')['name']),
              suspect: i['suspect'] == true,
              reasons: [for (final r in i.list_('reasons')) '$r'],
              reader: ReaderCheck.of(i['reader']),
              confirmed: i['confirmed'] == true,
            )
      ],
      proposals: [
        for (final p in j.list_('proposals'))
          if (p is Map)
            SuspectRemoval(remove: ints(p['remove']) ?? const [], sum: p.int_('sum') ?? 0, holds: holds(p['holds']), allSuspect: p['all_suspect'] == true)
      ],
      removeMarked: rm is Map
          ? SuspectRemoval(remove: ints(rm['remove']) ?? const [], sum: rm.int_('sum') ?? 0, holds: holds(rm['holds']), allSuspect: true)
          : null,
      checked: CheckedFacts.fromJson(j['checked']),
    );
  }
  final int sum;
  final bool sumHolds;

  /// The core's `checked` block (pass15f); null from an older core.
  final CheckedFacts? checked;

  /// check name -> the figure the items may sum to.
  final Map<String, int> targets;
  final List<SuspectItem> items;

  /// Removals that make the sum hold. Never offered as an action by this app (mostly wrong when not all
  /// suspect: measured 20 true vs 47 dangerous); kept for the record only.
  final List<SuspectRemoval> proposals;

  /// Removing every marked item, when that makes the sum hold; else null.
  final SuspectRemoval? removeMarked;

  SuspectItem? item(int index) => items.where((i) => i.index == index).firstOrNull;
}

/// sha256 of the image: the picked file, else the data-set copy; off the UI isolate.
Future<String?> imageShaOf(String imagePath, String? datasetDir) async {
  String? p = File(imagePath).existsSync() ? imagePath : null;
  if (p == null && datasetDir != null && Directory(datasetDir).existsSync()) {
    p = Directory(datasetDir).listSync().whereType<File>().where((f) => f.uri.pathSegments.last.startsWith('original.')).firstOrNull?.path;
  }
  // the photo was removed (Keep receipt photos off, or deleted): meta.json kept its sha256
  if (p == null) return recordedImageSha(datasetDir);
  final path = p;
  return Isolate.run(() => sha256.convert(File(path).readAsBytesSync()).toString());
}

/// `item_categories` for the items whose category differs from the receipt's [main] (index = the
/// position in `receipt.classify.items`); empty when every item has the main category.
List<Map<String, Object?>> itemCategoriesOf(List<String> itemCats, String main) => [
      for (final (i, c) in itemCats.indexed)
        if (c != main) {'index': i, 'category': c}
    ];

/// The receipt event: ONE row (the total, the receipt's category), the confirmed values as the classifier
/// input with the extraction's adjustments and taxes, and the items' own categories ([itemCategories]). The
/// core makes the book's artifact from it (schema v6): items and adjustments from `receipt.classify`, and the
/// lines, image facts and scan date from [artifact] ([receiptArtifact]).
Map<String, Object?> reviewEvent({
  required ConfirmedReceipt r,
  required List<String> ocrLines,
  required String eventId,
  required DateTime now,
  String? imageSha,
  Map<String, Object?> extras = const {},
  List<Map<String, Object?>> itemCategories = const [],
  Map<String, Object?> artifact = const {},
}) {
  final e = buildReceiptEvent(r: r, ocrLines: ocrLines, eventId: eventId, received: now, imageSha256: imageSha);
  if (ocrLines.isNotEmpty) {
    e['receipt'] = <String, Object?>{...(e['receipt'] as Map).cast<String, Object?>(), ...artifact};
    (e['receipt'] as Map)['classify'] = {
      'store': r.merchant,
      'date': r.date,
      'total': r.total,
      // an item's unknown values (no tax rate typed, no amount) are left out: the core takes a missing
      // key as unknown but refuses a null (`'tax_rate' must be an integer`)
      'items': [
        for (final i in r.items) {for (final e in i.entries) if (e.value != null) e.key: e.value}
      ],
      ...extras,
      'discount': extras.containsKey('adjustments'),
    };
    if (itemCategories.isNotEmpty) e['item_categories'] = itemCategories;
  }
  return e;
}

/// The answer of [applyReceipt].
class ApplyOutcome {
  ApplyOutcome(this.storeResult, this.eventId, {this.splitRefused});
  Map<String, Object?> storeResult;
  final String? eventId;

  /// The core refused the split (unsupported | unallocatable): the receipt was saved unsplit.
  final String? splitRefused;
  String? get outcome => storeResult.str('outcome');
  bool get added => outcome == 'added';

  /// The receipt counts: the core added it (count everything is the core's default since pass15: a scan is
  /// never held or refused as a duplicate on arrival).
  bool get counted => !storeResult.containsKey('error') && added;

  /// The book took the event (added, or held as a possible duplicate): its artifact exists.
  bool get stored => !storeResult.containsKey('error') && (outcome == 'added' || outcome == 'flagged_possible_duplicate');
}

/// Applies the receipt (no final.json yet). With item categories the core splits it in the same event;
/// when the core refuses the split, the receipt is saved unsplit ([ApplyOutcome.splitRefused]). A store
/// error is returned in `storeResult.error`, never thrown.
Future<ApplyOutcome> applyReceipt({
  required ReceiptStore store,
  required ConfirmedReceipt r,
  required List<String> ocrLines,
  String? imageSha,
  required DateTime now,
  Map<String, Object?> extras = const {},
  List<Map<String, Object?>> itemCategories = const [],
  Map<String, Object?> artifact = const {},
}) async {
  final eventId = receiptEventId(now, imageSha);
  Map<String, Object?> event(List<Map<String, Object?>> ic) =>
      reviewEvent(r: r, ocrLines: ocrLines, eventId: eventId, now: now, imageSha: imageSha, extras: extras, itemCategories: ic, artifact: artifact);
  try {
    return ApplyOutcome(await store.apply(event(itemCategories)), eventId);
  } catch (e) {
    logRaw('apply receipt', e);
    final refused = itemCategories.isEmpty ? null : splitRefusal(e);
    if (refused == null) return ApplyOutcome({'error': '$e'}, eventId);
    try {
      return ApplyOutcome({...await store.apply(event(const [])), 'split_refused': refused}, eventId, splitRefused: refused);
    } catch (e2) {
      return ApplyOutcome({'error': '$e2'}, eventId);
    }
  }
}

/// The review screen's save: apply (split by the core when items differ), then final.json.
Future<ApplyOutcome> saveReceipt({
  required ReceiptStore? store,
  required ConfirmedReceipt r,
  required Map<String, Object?> original,
  required List<String> ocrLines,
  required String? imageSha,
  required DateTime now,
  required Future<void> Function(Map<String, Object?> doc) writeFinal,
  Map<String, Object?> extras = const {},
  List<Map<String, Object?>> itemCategories = const [],
  Map<String, Object?> extra = const {},
  Map<String, Object?> artifact = const {},
}) async {
  if (store == null) {
    final o = ApplyOutcome({'error': 'store not open', 'detail': BookStore.status}, null);
    await writeFinal({...finalJson(r: r, original: original, confirmedAt: now, storeResult: o.storeResult), ...extra});
    return o;
  }
  final o = await applyReceipt(
      store: store, r: r, ocrLines: ocrLines, imageSha: imageSha, now: now, extras: extras, itemCategories: itemCategories, artifact: artifact);
  await writeFinal({
    ...finalJson(r: r, original: original, confirmedAt: now, storeResult: o.storeResult, eventId: o.eventId),
    if (itemCategories.isNotEmpty && o.splitRefused == null) 'item_categories': itemCategories,
    ...extra,
  });
  return o;
}

/// One bulk approval's batch: the receipts' results by event id, and the undo action it made.
class BatchOutcome {
  BatchOutcome(this.byEvent, this.undoId);

  /// event id -> `{event_id, result: applied | held | rejected, outcome?, error?}`.
  final Map<String, Map<String, Object?>> byEvent;

  /// The batch's undo action id (null: nothing applied).
  final int? undoId;
}

/// "Approve green" / "Approve all": the events as ONE `apply_batch` (one undo action).
///
/// An answer the app cannot read (not an object, or an event sent without its `result`) never leaves the
/// batch half recorded (in the book, but the receipts still waiting): the batch's undo action, when the
/// store made one, is undone and [CoreAnswerError] is thrown, so nothing was changed.
Future<BatchOutcome> approveBatch(ReceiptStore store, List<Map<String, Object?>> events, DateTime now) async {
  final before = await _undoTopId(store);
  final Map<String, Map<String, Object?>> by;
  final Map<String, Object?> r;
  try {
    r = await store.applyBatch(events, now);
    by = {for (final e in r.objs('events')) ?e.str('event_id'): e};
    for (final e in events) {
      if (by[e['event_id']]?.str('result') == null) throw CoreAnswerError('apply_batch: no result for ${e['event_id']}');
    }
  } on CoreAnswerError {
    await _undoNewBatch(store, before);
    rethrow;
  }
  int? undoId;
  if (r['undo'] == true) {
    final top = await store.undoTop();
    if ((top?.str('label') ?? '').startsWith('apply_batch ')) undoId = top!.int_('id');
  }
  return BatchOutcome(by, undoId);
}

/// The newest undo action's id (null: none, or the list could not be read).
Future<int?> _undoTopId(ReceiptStore store) async {
  try {
    return (await store.undoTop())?.int_('id');
  } catch (_) {
    return null;
  }
}

/// Undoes the batch that just ran, when the newest undo action is a batch made after [before].
Future<void> _undoNewBatch(ReceiptStore store, int? before) async {
  try {
    final top = await store.undoTop();
    final id = top?.int_('id');
    if (id != null && id != before && (top!.str('label') ?? '').startsWith('apply_batch ')) await store.undo();
  } catch (e) {
    logRaw('apply_batch rollback', e);
  }
}

/// Undo of a bulk approval: the store's one undo when the batch is still the newest action, else
/// delete_row of each saved row (then the receipts count as the same receipt if saved again). True = undo.
Future<bool> undoBatch(ReceiptStore store, int? undoId, List<String> rowIds, DateTime now) async {
  final top = await store.undoTop();
  if (undoId != null && top?.int_('id') == undoId) {
    await store.undo();
    return true;
  }
  for (final id in rowIds) {
    try {
      await store.deleteRow(id, now);
    } catch (_) {}
  }
  return false;
}
