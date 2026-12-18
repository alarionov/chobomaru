// Export / Import of a whole book through existing core ops only (core/docs/store-and-periods.md):
//   export: export_book (book.csv + rows.json; export_csv on a core without it), info, categories, rules, budgets, payment_methods, fixed_items, rows
//   import (core pass15f): ONE import event through chobo_ledger_apply source "import" with `file {csv, rows_json?,
//           settings}` and `options.apply_settings: true`: the core brings the file's settings (categories merged,
//           payment methods, budgets with null records, fx rates, fixed items, deleted categories, rules) into the
//           book in the same transaction and undo step as the lines (the store's duplicate rules apply; the
//           companion restores source, fixed links, rates, pending rows). No setup, category-delete or rule calls
//           of the app's own.
// A preview (the same event with dry_run) comes first; nothing is written until the user confirms, and the
// confirm sends exactly that event without dry_run.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import '../../store/book_store.dart' show isoLocal;
import '../../ui/ime.dart' show toHalfWidth;
import 'book_format.dart';
import 'chobo_zip.dart';
import 'exchange_limits.dart';
import 'exchange_store.dart';
import 'file_gateway.dart';
import 'protected_container.dart';
import '../../core/chobo_ffi.dart' show ChoboStatus;
import '../../core/json_bytes.dart';
import '../../core/json_read.dart';

/// The receipts' read text (the OCR lines stored with each receipt) in a book export. [masked] is the
/// default: the core hides numbers such as card or phone numbers (it decides what is masked); [full]
/// keeps the text as stored; [none] leaves it out. The CSV never carries it.
enum ReceiptText { masked, full, none }

/// The export_book option that carries [ReceiptText] (core pass15 `export_book` `"lines"`: `masked` (the core's
/// default) | `full` | `none`). The core masks; the app never edits the text itself. The default "masked" is
/// PROVISIONAL (owner to confirm).
const exportReceiptTextKey = 'lines';

/// The export_book op for [text] (the one seam that names the option).
Map<String, Object?> exportBookOp(ReceiptText text, {ExportPeriod? period}) =>
    {'op': 'export_book', exportReceiptTextKey: text.name, ...?period?.range};

enum PeriodKind { year, half, month }

/// A part of the book exported as its own file: a calendar year, a half-year or a month. export_book / export_csv
/// take it as `from` / `to` (both included; core store-and-periods.md "Export for restore"): the core cuts the
/// sheet, the lines, pending and held rows and the artifacts to the range (tool/core_import_ceiling/check.sh, B).
class ExportPeriod {
  const ExportPeriod.year(this.year)
      : kind = PeriodKind.year,
        part = 0;

  /// [part] 1: January to June, 2: July to December.
  const ExportPeriod.half(this.year, this.part) : kind = PeriodKind.half;
  const ExportPeriod.month(this.year, this.part) : kind = PeriodKind.month;
  final PeriodKind kind;
  final int year, part;

  int get firstMonth => switch (kind) { PeriodKind.year => 1, PeriodKind.half => part == 1 ? 1 : 7, PeriodKind.month => part };
  int get lastMonth => switch (kind) { PeriodKind.year => 12, PeriodKind.half => part == 1 ? 6 : 12, PeriodKind.month => part };
  static String _two(int v) => v.toString().padLeft(2, '0');
  String get from => '$year-${_two(firstMonth)}-01';
  String get to => '$year-${_two(lastMonth)}-${_two(DateTime(year, lastMonth + 1, 0).day)}';
  Map<String, Object?> get range => {'from': from, 'to': to};

  /// In the file name: `2025`, `2025-H1`, `2025-03`.
  String get tag => switch (kind) { PeriodKind.year => '$year', PeriodKind.half => '$year-H$part', PeriodKind.month => '$year-${_two(part)}' };

  /// The `YYYY-MM` months it covers.
  Iterable<String> get months sync* {
    for (var m = firstMonth; m <= lastMonth; m++) {
      yield '$year-${_two(m)}';
    }
  }

  @override
  bool operator ==(Object other) => other is ExportPeriod && other.kind == kind && other.year == year && other.part == part;
  @override
  int get hashCode => Object.hash(kind, year, part);
  @override
  String toString() => tag;
}

/// One line of the period picker: [period] with its [entries]; [fits] when an import is proven to take them in one
/// file (at most [kProvenImportReceipts]). Only a month can be offered not fitting (shown, not choosable).
class PeriodChoice {
  const PeriodChoice(this.period, this.entries) : fits = entries <= kProvenImportReceipts;
  final ExportPeriod period;
  final int entries;
  final bool fits;
}

/// A file ready for the save dialog.
class ExportFile {
  ExportFile(this.name, this.bytes, this.mimeType, {required this.rows, this.overOneFile = false});
  final String name;
  final Uint8List bytes;
  final String mimeType;
  final int rows;

  /// Its import would be over what the core takes in one call (ExchangeLimits.coreInputBytes).
  final bool overOneFile;
}

/// Thrown by [BookExchange.decode] for a protected file when no password was given.
class NeedsPassword implements Exception {}

/// Why the import would refuse the whole file (core pass15e: the dry run answers rc 0 with `will_refuse: true` and
/// the real run's error in `refusal: {status, code, message}`). Read from `code` (and, for a book that has not
/// finished updating, "needs schema N" as [isNotMigratedYet] reads it); the message is never shown.
enum ImportRefusal {
  /// A deferred (not yet updated) book cannot hold the file: code `unsupported`, "needs schema N".
  notUpdated,

  /// Lines that cannot be read under on_reject refuse (the app sends skip, so a newer default or a plain CSV).
  unreadableLines,

  /// The event was already applied (`duplicate_event`).
  usedEventId,

  /// The file is over a nesting limit of the core (status 4 LIMIT, code `too_deep`).
  tooLarge,

  /// The file is over what the core takes in one call (status 4 LIMIT, code `limit`): export it by period.
  tooLargeForOneFile,

  /// Anything else.
  other;

  static ImportRefusal of(Map<String, Object?> refusal, List<NotImported> notImported) {
    final code = refusal['code'];
    final message = '${refusal['message'] ?? ''}';
    if (code == 'unsupported' && RegExp(r'needs? schema \d').hasMatch(message)) return notUpdated;
    if (code == 'duplicate_event') return usedEventId;
    if (code == 'too_deep') return tooLarge;
    if (refusal['status'] == ChoboStatus.limit || limitCodes.contains(code)) return tooLargeForOneFile;
    if (code == 'invalid_input' && notImported.isNotEmpty) return unreadableLines;
    return other;
  }
}

/// What the preview screen shows; [BookExchange.confirm] applies it.
class ImportPreview {
  ImportPreview({
    required this.package,
    required this.rows,
    required this.held,
    required this.rejected,
    required this.firstDate,
    required this.lastDate,
    required this.total,
    this.foreignTotals = const {},
    required this.possibleDuplicates,
    required this.sameFile,
    required this.settingsCounts,
    this.restored = 0,
    this.restoredWithoutDetails = 0,
    this.pending = 0,
    this.notImported = const [],
    this.refusal,
    this.settings = SettingsApplied.none,
    this.categoryLabels = const {},
    Map<String, Object?>? event,
  }) : event = event ?? const {};
  final BookPackage package;

  /// The import event the dry run answered for (without `dry_run`): [BookExchange.confirm] sends exactly this
  /// (same event id, received, file and options), so the result is the dry run's.
  final Map<String, Object?> event;

  /// What the file's settings do to this book, as the core's dry run reports it (pass15g `settings`; none from
  /// an older core or without settings in the file). Nothing is worked out here.
  final SettingsApplied settings;

  /// Category id -> stored label, the book's and the file's (the book's win), for naming the categories in
  /// [settings] (shown through categoryName: the display name, never the id).
  final Map<String, String> categoryLabels;

  /// The import would refuse the whole file (core pass15e `will_refuse`): the preview says why in plain words and
  /// offers no Import. Null when the import goes through.
  final ImportRefusal? refusal;

  /// What the import will leave out (core pass15d: the dry run's `not_imported` is exactly the list the import
  /// will give, `held` section included), shown before the user confirms.
  final List<NotImported> notImported;

  /// From the dry run's own per-line decision (core pass15f `lines[i].details` / `held[i].details`, only with a
  /// rows.json companion): lines that get their details back, lines imported as plain CSV because their entry no
  /// longer fits; and `details.pending`, the pending rows added.
  final int restored, restoredWithoutDetails, pending;

  /// Lines that will be added (labels known now or added by the file's settings).
  final int rows;

  /// Lines the core holds because a label is unknown even with the file's settings applied (`preview.rows`
  /// status `held`; core pass15f reads the lines against the book with the settings).
  final int held;

  /// Lines the core cannot read (the dry run's `preview.rows` `status: rejected`; they are in [notImported] too, which the
  /// preview shows).
  final int rejected;
  final String? firstDate, lastDate;

  /// Sum of the JPY lines' amounts (refunds negative). Foreign lines are not in it.
  final int total;

  /// Per foreign currency, the sum of its lines in that currency's own units (exact decimal text,
  /// e.g. `{"USD": "12.34"}`): shown as "plus USD 12.34, not converted". Never converted.
  final Map<String, String> foreignTotals;

  /// Entries the file brings back marked as possible duplicates (its rows.json `held` section: they were held
  /// in the book it came from and stay held, for the user to decide in the Book). Core pass15b counts every
  /// imported line at once (no import line is held as a duplicate), so nothing else is a duplicate question here.
  final int possibleDuplicates;

  /// The same CSV was imported into this book before (`preview.same_file_as`; the core adds nothing from it).
  final bool sameFile;

  /// categories, rules, budgets, payment_methods, fixed_items, fx_rates -> count.
  final Map<String, int> settingsCounts;
}

/// What the file's settings do to this book (core pass15g: the import answer's `settings`, present only with
/// `options.apply_settings`, the same in the dry run and the real import). Read tolerantly: an absent or unreadable
/// part is empty / 0. The preview says each non-empty part in one plain line; nothing is worked out here.
class SettingsApplied {
  const SettingsApplied({
    this.categoriesAdded = const [],
    this.categoriesDeleted = const [],
    this.deletesSkipped = const [],
    this.rowsRefiled = 0,
    this.budgetsAdded = 0,
    this.budgetsReplaced = 0,
    this.budgetsRemoved = 0,
    this.paymentMethodsAdded = 0,
    this.fixedItemsAdded = 0,
    this.rulesAdded = 0,
  });

  /// Category ids the file adds.
  final List<String> categoriesAdded;

  /// The file's category deletes applied (the book does not use them): `(id, reassigned_to)`; the file's own lines
  /// in a deleted category follow reassigned_to.
  final List<(String, String?)> categoriesDeleted;

  /// The file's category deletes NOT applied (the book unchanged), with the core's reason.
  final List<SkippedDelete> deletesSkipped;

  /// The book's own rows moved to another category (0 unless `settings_deletes: force`, which the app never sends).
  final int rowsRefiled;
  final int budgetsAdded, budgetsReplaced, budgetsRemoved, paymentMethodsAdded, fixedItemsAdded, rulesAdded;

  static const none = SettingsApplied();

  bool get isEmpty =>
      categoriesAdded.isEmpty &&
      categoriesDeleted.isEmpty &&
      deletesSkipped.isEmpty &&
      rowsRefiled + budgetsAdded + budgetsReplaced + budgetsRemoved + paymentMethodsAdded + fixedItemsAdded + rulesAdded == 0;

  static SettingsApplied of(Object? v) {
    if (v is! Map) return none;
    int n(String k) {
      final x = v[k];
      return x is num && x > 0 && x == x.roundToDouble() ? x.toInt() : 0;
    }

    List<Map> maps(String k) => [for (final x in (v[k] is List ? v[k] as List : const [])) if (x is Map) x];
    String? str(Object? x) => x is String && x.isNotEmpty ? x : null;
    return SettingsApplied(
      categoriesAdded: [for (final x in (v['categories_added'] is List ? v['categories_added'] as List : const [])) ?str(x)],
      categoriesDeleted: [
        for (final m in maps('categories_deleted'))
          if (str(m['id']) case final id?) (id, str(m['reassigned_to']))
      ],
      deletesSkipped: [
        for (final m in maps('deletes_skipped'))
          if (str(m['id']) case final id?)
            SkippedDelete(id, SkipReason.of(m['reason']),
                uses: [for (final u in (m['uses'] is List ? m['uses'] as List : const [])) ?str(u)], reassignedTo: str(m['reassigned_to']))
      ],
      rowsRefiled: n('rows_refiled'),
      budgetsAdded: n('budgets_added'),
      budgetsReplaced: n('budgets_replaced'),
      budgetsRemoved: n('budgets_removed'),
      paymentMethodsAdded: n('payment_methods_added'),
      fixedItemsAdded: n('fixed_items_added'),
      rulesAdded: n('rules_added'),
    );
  }
}

/// Why the core kept a category the file deletes (pass15g `deletes_skipped[].reason`); [other] = any other code.
enum SkipReason {
  inUse('in_use'),
  missingTarget('missing_target'),
  notInBook('not_in_book'),
  other('');

  const SkipReason(this.key);
  final String key;
  static SkipReason of(Object? v) => values.firstWhere((r) => r.key == v && r != other, orElse: () => other);
}

class SkippedDelete {
  const SkippedDelete(this.id, this.reason, {this.uses = const [], this.reassignedTo});
  final String id;
  final SkipReason reason;

  /// in_use: what uses it (rows, items, budgets, rules, fixed_items).
  final List<String> uses;

  /// missing_target: the category the file moves it to, not in this book.
  final String? reassignedTo;
}

/// Why an entry of the file was left out of an import: the core's stable `code` (core pass15d), one value each.
/// [unknown] is any other code (a newer core) or none: said with a generic plain reason. The core's `reason` text
/// is for logs only and is never read or shown.
enum NotImportedCode {
  badDate('bad_date'),
  badAmount('bad_amount'),
  badClaim('bad_claim'),
  badPayment('bad_payment'),
  missingCsvLine('missing_csv_line'),
  malformedSection('malformed_section'),
  malformedEntry('malformed_entry'),
  unknownCurrency('unknown_currency'),
  doesNotFit('does_not_fit'),
  notPlaced('not_placed'),
  duplicateEntry('duplicate_entry'),
  artifactDetailsInvalid('artifact_details_invalid'),
  unknown('');

  const NotImportedCode(this.code);
  final String code;

  static NotImportedCode of(Object? v) => values.firstWhere((c) => c != unknown && c.code == v, orElse: () => unknown);
}

/// One entry of the file an import left out (core pass15d `not_imported: [{location, code, reason}]`). Where it sat:
/// a CSV line ([file] `csv`, [line] counted from 1 = the header) or an entry of the rows.json companion ([file]
/// `rows_json`, [section] `lines` | `pending` | `held` | `artifacts`, [index] from 0; null = the whole section).
/// All of them null when the location is absent or unreadable.
class NotImported {
  const NotImported({this.file, this.line, this.section, this.index, required this.code});
  final String? file;
  final int? line;
  final String? section;
  final int? index;
  final NotImportedCode code;

  /// False for `artifact_details_invalid`: the purchase's rows came in, only its receipt details did not. Every
  /// other entry is left out of the book.
  bool get leftOut => code != NotImportedCode.artifactDetailsInvalid;

  /// Reads `not_imported` tolerantly: an entry that is not an object still counts (it was left out; generic
  /// reason, no location); a location or field of the wrong type reads as absent; unknown fields are ignored;
  /// absent or not a list = nothing left out.
  static List<NotImported> listOf(Object? v) => [
        for (final e in list(v))
          if (e is Map)
            () {
              final at = e['location'] is Map ? e['location'] as Map : const {};
              return NotImported(
                file: str(at['file']),
                line: integer(at['line']),
                section: str(at['section']),
                index: integer(at['index']),
                code: NotImportedCode.of(e['code']),
              );
            }()
          else
            const NotImported(code: NotImportedCode.unknown),
      ];
}

/// How many of [entries] are left out of the book (not counting purchases that only lost their receipt details).
int leftOutCount(List<NotImported> entries) => entries.where((e) => e.leftOut).length;

class ImportResult {
  ImportResult(
      {required this.added,
      this.notImported = const [],
      required this.duplicates,
      required this.held,
      required this.undoSteps,
      required this.undoLabel,
      this.undoBefore,
      this.eventLabel,
      this.restored = 0,
      this.restoredWithoutDetails = 0,
      this.pending = 0});
  final int added;

  /// What the core left out (an entry that does not fit is listed, never the whole file refused); see
  /// [NotImported.leftOut].
  final List<NotImported> notImported;

  /// The import result's `details` (only with a rows.json companion); see [ImportPreview.restored].
  final int restored, restoredWithoutDetails, pending;

  /// Entries that came back marked as possible duplicates (held in the source book; decided later in the Book).
  final int duplicates;
  final int held;

  /// Undo steps the import made: one (core pass15f: the file's settings and its lines are one undo step).
  final int undoSteps;

  /// The newest undo step after the import (`apply import <id>`), or null if the store has no undo list.
  final String? undoLabel;

  /// The newest undo id before the import (null: none); [BookExchange.undoImport] stops there.
  final int? undoBefore;

  /// The import's own undo label (`apply import <event id>`); only a step with this label is ever undone.
  final String? eventLabel;
}

/// The import options: the dry run and the import send the SAME options, only `dry_run` added, so the preview
/// lists exactly what the import will leave out (a plain CSV defaults to on_reject refuse; pass15e requires the
/// same options). Unreadable lines are skipped and listed, never a refusal of the whole file. [applySettings]:
/// the file's book-settings.json comes in with the lines (core pass15f; `file.settings` must be sent).
Map<String, Object?> importOptions({bool dryRun = false, bool applySettings = false}) =>
    {if (applySettings) 'apply_settings': true, 'on_reject': 'skip', if (dryRun) 'dry_run': true};

class BookExchange {
  BookExchange({
    required this.store,
    required this.appVersion,
    this.coreVersion,
    this.format = const ChoboZipFormat(),
    this.container = const PendingCoreContainer(),
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final ExchangeStore store;
  final String appVersion;

  /// chobo_version() (JSON text or a plain string).
  final String? coreVersion;
  final BookFileFormat format;
  final ProtectedContainer container;
  final DateTime Function() clock;

  // ---------------------------------------------------------------- export

  /// `book-settings.json`.
  Future<Map<String, Object?>> readSettings() async {
    final info = await store.opMap({'op': 'info'});
    final cats = await store.opMap({'op': 'categories'});
    return {
      'book_start': info['book_start'],
      'classifier': cats['classifier'],
      'category_set': {'id': cats['category_set'], 'categories': cats['categories'] ?? const []},
      'deleted_categories': cats['deleted'] ?? const [],
      'payment_methods': await store.opList({'op': 'payment_methods'}, 'payment_methods'),
      'rules': await store.opList({'op': 'rules'}, 'rules'),
      'budgets': await store.opList({'op': 'budgets'}, 'budgets'),
      'fixed_items': await store.opList({'op': 'fixed_items'}, 'fixed_items'),
      // optional member; currencies stay separate (no rate UI, no conversion), so empty for now. An
      // import still applies rates a file carries.
      'fx_rates': const <String, Object?>{},
    };
  }

  /// The members the core supplies, by file name: the one place the exporter asks. export_book gives
  /// `book.csv` (byte-equal to export_csv) and its `rows.json` companion; a core without export_book
  /// (core_pass9) gives the CSV alone through export_csv. [receiptText]: the receipts' read text in
  /// rows.json ([exportBookOp]).
  Future<Map<String, String>> coreMembers({ReceiptText receiptText = ReceiptText.masked, ExportPeriod? period}) async {
    Map<String, Object?> book;
    try {
      book = await store.opMap(exportBookOp(receiptText, period: period));
    } catch (_) {
      return {csvMember: (await store.opMap({'op': 'export_csv', ...?period?.range})).str('csv') ?? ''};
    }
    final rows = book['rows_json'];
    return {
      csvMember: book.str('csv') ?? '',
      if (rows != null) rowsJsonMember: rows is String ? rows : jsonEncode(rows),
    };
  }

  /// The book's entries by month, `YYYY-MM` (live rows, pending ones included, and held rows: everything a book file
  /// carries). What the export compares with [kProvenImportReceipts].
  Future<Map<String, int>> entriesByMonth() async {
    final out = <String, int>{};
    for (final r in await store.opList({'op': 'rows', 'all': true})) {
      final state = r['state'] ?? 'live';
      if (state != 'live' && state != 'held') continue;
      final d = '${r['date']}';
      if (!RegExp(r'^\d{4}-\d{2}').hasMatch(d)) continue;
      out[d.substring(0, 7)] = (out[d.substring(0, 7)] ?? 0) + 1;
    }
    return out;
  }

  /// More entries than an import is proven to accept on the shipped core ([kProvenImportReceipts]): the export
  /// warns before writing (it may still write: the file is within the byte limits).
  static bool overProvenCeiling(int entries) => entries > kProvenImportReceipts;

  /// The period picker's lines for a book with [byMonth] entries ([entriesByMonth]), newest year first and in
  /// calendar order within a year: each year as a whole when it fits, else its halves that fit, else that half's
  /// months (a month that does not fit is listed, not fitting). Periods without entries are left out. The periods
  /// never overlap.
  static List<PeriodChoice> periodChoices(Map<String, int> byMonth) {
    int count(ExportPeriod p) => p.months.fold(0, (a, m) => a + (byMonth[m] ?? 0));
    final years = {for (final m in byMonth.keys) int.parse(m.substring(0, 4))}.toList()..sort((a, b) => b.compareTo(a));
    final out = <PeriodChoice>[];
    void add(ExportPeriod p) {
      final n = count(p);
      if (n == 0) return;
      final c = PeriodChoice(p, n);
      if (c.fits || p.kind == PeriodKind.month) {
        out.add(c);
      } else if (p.kind == PeriodKind.year) {
        add(ExportPeriod.half(p.year, 1));
        add(ExportPeriod.half(p.year, 2));
      } else {
        for (var m = p.firstMonth; m <= p.lastMonth; m++) {
          add(ExportPeriod.month(p.year, m));
        }
      }
    }

    for (final y in years) {
      add(ExportPeriod.year(y));
    }
    return out;
  }

  /// The size of [event] as the core receives it (compact JSON, [encodeJsonBytes]; a [RawJson] counts its own
  /// bytes): what [ExchangeLimits.coreInputBytes] caps.
  static int importArgumentBytes(Map<String, Object?> event) {
    var raw = 0;
    Object? strip(Object? v) {
      if (v is RawJson) {
        raw += v.bytes.length - 1; // stands in as `0`
        return 0;
      }
      if (v is Map) return {for (final e in v.entries) e.key: strip(e.value)};
      if (v is List) return [for (final x in v) strip(x)];
      return v;
    }

    return utf8.encode(jsonEncode(strip(event))).length + raw;
  }

  /// [p]'s import (its dry run, the larger of the two events) is over what the core takes in one call.
  bool overOneFile(BookPackage p) => importArgumentBytes(_dry(importEvent(p))) > ExchangeLimits.coreInputBytes;

  String _stamp() {
    final t = clock();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)}';
  }

  /// The members for the book file as UTF-8 bytes. Through a [RawExchangeStore] (the app) export_book's answer
  /// stays bytes end to end: rows_json is cut out of it as it is ([splitExportBook]); a host fake gives the
  /// decoded answer ([coreMembers]).
  Future<Map<String, Uint8List>> _memberBytes(ReceiptText receiptText, ExportPeriod? period) async {
    final s = store;
    if (s is RawExchangeStore) {
      Uint8List? answer;
      try {
        answer = await (s as RawExchangeStore).opBytes(exportBookOp(receiptText, period: period));
      } catch (_) {
        answer = null; // a core without export_book: the CSV alone, below
      }
      if (answer != null) return splitExportBook(answer);
    }
    return {for (final e in (await coreMembers(receiptText: receiptText, period: period)).entries) e.key: Uint8List.fromList(utf8.encode(e.value))};
  }

  /// export_book's answer `{csv, rows_json}` (UTF-8) as members: the sheet decoded (small), rows_json as its own
  /// bytes when it is an object (a view into [answer], nothing copied), or its text when the core gave text.
  static Map<String, Uint8List> splitExportBook(Uint8List answer) {
    final spans = jsonTopLevelSpans(answer);
    Object? value(String k) {
      final sp = spans[k];
      return sp == null ? null : jsonDecode(utf8.decode(Uint8List.sublistView(answer, sp.$1, sp.$2)));
    }

    final csv = value('csv');
    if (csv is! String) throw CoreAnswerError('export_book: no csv');
    final rows = spans['rows_json'];
    Uint8List? rj;
    if (rows != null && answer[rows.$1] == 0x7b) {
      rj = Uint8List.sublistView(answer, rows.$1, rows.$2);
    } else if (rows != null) {
      final t = value('rows_json');
      if (t is String) rj = Uint8List.fromList(utf8.encode(t));
    }
    return {csvMember: Uint8List.fromList(utf8.encode(csv)), rowsJsonMember: ?rj};
  }

  /// The book as one file. [csvOnly]: just `book.csv` (no settings, no password). [password]: the
  /// protected container (`.chobo.enc`); the caller drops the password after this returns.
  /// [receiptText]: the receipts' read text in the book file (masked unless the user chose otherwise).
  /// A book over the limits of a book file (exchange_limits.dart, the same ones import checks) is refused with
  /// [ExchangeProblem.tooLarge] before anything is written: the app never writes a file it would refuse to read.
  /// [period]: only that period's entries (export_book from/to, [ExportPeriod]); the settings travel whole, as in a
  /// full export; the file name carries the period. [ExportFile.overOneFile]: the file's import would be over what
  /// the core takes in one call (the export warns; the import refuses it as [ExchangeProblem.tooLargeForOneFile]).
  Future<ExportFile> buildExport(
      {bool csvOnly = false, String? password, ReceiptText receiptText = ReceiptText.masked, ExportPeriod? period}) async {
    final members = await _memberBytes(receiptText, period);
    final csv = members[csvMember] ?? Uint8List(0);
    final rows = (await store.opList({'op': 'rows', 'all': true}))
        .where((r) => (r['state'] ?? 'live') == 'live' && (r['status'] ?? 'posted') == 'posted')
        .where((r) => period == null || '${r['date']}'.compareTo(period.from) >= 0 && '${r['date']}'.compareTo(period.to) <= 0)
        .length;
    final base = period == null ? 'chobomaru-book-${_stamp()}' : 'chobomaru-book-${period.tag}-made-${_stamp()}';
    checkMemberSize(csvMember, csv.length, null);
    if (csvOnly) {
      if (csv.length > ExchangeLimits.fileBytes) throw tooLarge('export sheet');
      return ExportFile('$base.csv', csv, 'text/csv', rows: rows);
    }
    for (final e in members.entries) {
      if (!ChoboZipFormat.knownMembers.contains(e.key)) continue;
      checkMemberSize(e.key, e.value.length, null);
      if (e.key != csvMember) checkJsonDepth(e.key, e.value);
    }
    final settings = await readSettings();
    final settingsBytes = Uint8List.fromList(utf8.encode(jsonEncode(settings)));
    checkMemberSize(settingsMember, settingsBytes.length, null);
    checkJsonDepth(settingsMember, settingsBytes);
    final pkg = BookPackage(
        members: const {},
        rawMembers: members, // as the core gave them (the sheet keeps its BOM), never decoded
        settings: settings,
        meta: {
          'app_version': appVersion,
          'core_version': _coreVersion(),
          'created_utc': clock().toUtc().toIso8601String(),
          'row_count': rows,
        });
    final bytes = format.encode(pkg);
    // the same checks the import makes before it inflates anything (file size, entries, sizes, ratio)
    if (format is ChoboZipFormat) ChoboZipFormat.checkLimits(bytes);
    final oneFile = !overOneFile(pkg);
    if (password == null) return ExportFile('$base${format.extension}', bytes, format.mimeType, rows: rows, overOneFile: !oneFile);
    if (!container.available) throw ExchangeException(ExchangeProblem.protectedUnsupported);
    final sealed = await container.seal(bytes, password);
    if (sealed.length > ExchangeLimits.fileBytes) throw tooLarge('export sealed ${sealed.length} bytes');
    return ExportFile('$base$protectedExtension', sealed, 'application/octet-stream', rows: rows, overOneFile: !oneFile);
  }

  Object? _coreVersion() {
    final v = coreVersion;
    if (v == null) return null;
    try {
      return jsonDecode(v);
    } catch (_) {
      return v;
    }
  }

  // ---------------------------------------------------------------- import

  /// The file is protected: the UI asks for the password (only then).
  bool isProtected(PickedFile f) => looksProtected(container, f.name, f.bytes);

  /// The book inside [f]. Throws [NeedsPassword] for a protected file without [password], and
  /// [ExchangeException] for everything that is refused.
  Future<BookPackage> decode(PickedFile f, {String? password}) async {
    var bytes = f.bytes;
    if (f.size > ExchangeLimits.fileBytes || bytes.length > ExchangeLimits.fileBytes) throw tooLarge('file ${f.size} bytes');
    if (isProtected(f)) {
      if (!container.available) throw ExchangeException(ExchangeProblem.protectedUnsupported);
      // named .chobo.enc but not a container: damaged (renamed or cut short), not "cannot open yet"
      if (!container.probe(bytes)) throw ExchangeException(ExchangeProblem.damaged, 'not_protected');
      if (password == null) throw NeedsPassword();
      bytes = await container.open(bytes, password);
      if (bytes.length > ExchangeLimits.fileBytes) throw tooLarge('opened ${bytes.length} bytes');
    }
    final fmt = format;
    // a big file is read off the UI isolate (inflating and checking a big book takes seconds); the package comes
    // back without a copy (Isolate.exit). A small one (milliseconds) is read here.
    if (fmt is ChoboZipFormat && bytes.length > offIsolateBytes) return _decodeOff(fmt, bytes);
    return fmt.decode(bytes);
  }

  /// Files above this size are decoded on a short-lived isolate.
  static const offIsolateBytes = 256 * 1024;

  /// [f].decode on a short-lived isolate (a static closure: only the format and the bytes travel).
  static Future<BookPackage> _decodeOff(ChoboZipFormat f, Uint8List b) => Isolate.run(() => f.decode(b), debugName: 'book-file');

  /// The import event for [p] (without `dry_run`): the file's settings travel with it when the file has any.
  Map<String, Object?> importEvent(BookPackage p) {
    final t = clock();
    String two(int v) => v.toString().padLeft(2, '0');
    final settings = p.settings.isNotEmpty;
    return {
      'event_id': 'import-${t.year}${two(t.month)}${two(t.day)}T${two(t.hour)}${two(t.minute)}${two(t.second)}',
      'received': isoLocal(t),
      'source': 'import',
      // the core takes rows_json (and settings) as the object or the member's JSON text
      // the options come before the file in the encoded event
      'options': importOptions(applySettings: settings),
      // rows.json as read from the file goes in as its own bytes (RawJson: spliced in, never a Dart string)
      'file': {
        'csv': p.csv,
        if (p.rowsJsonBytes != null) 'rows_json': RawJson(p.rowsJsonBytes!) else if (p.rowsJson != null) 'rows_json': p.rowsJson,
        if (settings) 'settings': p.settings,
      },
    };
  }

  static Map<String, Object?> _dry(Map<String, Object?> event) =>
      {...event, 'options': {...object(event['options']), 'dry_run': true}};

  static List<Map<String, Object?>> _list(Object? v) => objects(v);

  /// Category id -> stored label of a settings document (readSettings shape).
  /// The category labels of [settings]: its categories, and the ones it deleted (`deleted_categories` keep their
  /// label; a pass15g `deletes_skipped` entry `not_in_book` names a category only the file's deletes know).
  static Map<String, String> _labels(Map<String, Object?> settings) => {
        for (final c in _list(settings['deleted_categories'])) ?c.str('id'): c.str('label') ?? c.str('id') ?? '',
        for (final c in settings.obj('category_set').objs('categories')) ?c.str('id'): c.str('label') ?? c.str('id') ?? '',
      };

  /// This book's category labels (for the preview's settings lines); empty when they cannot be read.
  Future<Map<String, String>> _bookLabels() async {
    try {
      return _labels(await readSettings());
    } catch (_) {
      return const {};
    }
  }

  /// The dry run: the import event (with the file's settings) and `dry_run`. Writes nothing.
  /// Core pass15e/f: the dry run IS the import (rolled back): the real result plus `dry_run` and `preview` (the file as
  /// read against the book with the file's settings: `same_file_as`, `rows`); a refusal is rc 0 with `will_refuse`,
  /// `refusal`, `not_imported`, `preview?`. Every count is the core's: nothing is re-decided here.
  Future<ImportPreview> preview(BookPackage p) async {
    final event = importEvent(p);
    // over what the core takes in one call: refused here, plainly, before the core sees it
    if (importArgumentBytes(_dry(event)) > ExchangeLimits.coreInputBytes) {
      throw ExchangeException(ExchangeProblem.tooLargeForOneFile, 'import event over ${ExchangeLimits.coreInputBytes} bytes');
    }
    final Map<String, Object?> dry;
    try {
      dry = await store.apply(_dry(event));
    } catch (e) {
      if (isOneFileLimit(e)) throw ExchangeException(ExchangeProblem.tooLargeForOneFile, 'dry run');
      if (isLimitError(e)) throw ExchangeException(ExchangeProblem.tooLarge, 'dry run');
      rethrow;
    }
    final read = dry.obj('preview');
    final notImported = NotImported.listOf(dry['not_imported']);
    final refusal = dry['will_refuse'] == true ? ImportRefusal.of(dry.obj('refusal'), notImported) : null;
    final s = p.settings;
    var ok = 0, held = 0, rejected = 0, total = 0;
    final foreign = <String, String>{};
    String? first, last;
    for (final r in _list(read['rows'])) {
      final status = r['status'];
      if (status == 'rejected') {
        rejected++;
        continue;
      }
      if (status == 'held') {
        held++;
        continue;
      }
      ok++;
      final v = r.obj('values');
      final (cur, amt) = lineAmount(v);
      if (cur == 'JPY') {
        total += amt! as int;
      } else if (cur != null) {
        foreign[cur] = _addDecimal(foreign[cur], amt!);
      }
      final d = v.str('date');
      if (d != null) {
        if (first == null || d.compareTo(first) < 0) first = d;
        if (last == null || d.compareTo(last) > 0) last = d;
      }
    }
    final sameFile = read['same_file_as'] != null;
    final (restored, without) = _detailsOf(dry);
    return ImportPreview(
      event: event,
      refusal: refusal,
      restored: restored,
      restoredWithoutDetails: without,
      pending: _int(dry.obj('details')['pending']),
      notImported: notImported,
      package: p,
      rows: ok,
      held: held,
      rejected: rejected,
      firstDate: first,
      lastDate: last,
      total: total,
      foreignTotals: {for (final e in foreign.entries) e.key: withMinorDigits(e.value, e.key)},
      possibleDuplicates: sameFile ? 0 : _heldInFile(p),
      sameFile: sameFile,
      settings: SettingsApplied.of(dry['settings']),
      categoryLabels: {..._labels(s), ...await _bookLabels()},
      settingsCounts: {
        'categories': s.obj('category_set').objs('categories').length,
        'rules': _list(s['rules']).where((r) => r['active'] != false).length,
        'budgets': _list(s['budgets']).length,
        'payment_methods': _list(s['payment_methods']).length,
        'fixed_items': _list(s['fixed_items']).length,
        'fx_rates': [for (final m in s.obj('fx_rates').values) ...object(m).keys].length,
      },
    );
  }

  /// (restored, restored without details) from the result's own per-line decision (core pass15f: `lines[i].details`
  /// and `held[i].details`, true or false, only with a rows.json companion). A result without per-line flags (an
  /// older core) gives its `details` counts.
  static (int, int) _detailsOf(Map<String, Object?> r) {
    final flags = [for (final l in [..._list(r['lines']), ..._list(r['held'])]) if (l['details'] is bool) l['details'] as bool];
    if (flags.isEmpty) {
      final d = r.obj('details');
      return (_int(d['restored']), _int(d['restored_without_details']));
    }
    return (flags.where((f) => f).length, flags.where((f) => !f).length);
  }

  static int _int(Object? v) => v is num ? v.toInt() : 0;

  /// (currency, amount) of a dry-run line: a yen amount, or a foreign amount in its own units, from
  /// `currency` + `amount_original` or from a `9.99 USD` cell. (null, null) when there is none.
  static (String?, Object?) lineAmount(Map<String, Object?> v) {
    final cur = v['currency'];
    if (cur is String && cur != 'JPY') {
      final o = v['amount_original'] ?? v['amount'];
      if (o is num || o is String) return (cur, '$o');
    }
    final a = v['amount'];
    if (a is int) return ('JPY', a);
    if (a is num && a == a.roundToDouble()) return ('JPY', a.toInt());
    final m = RegExp(r'^\s*(-?\d+(?:\.\d+)?)\s*([A-Z]{3})\s*$').firstMatch('${a ?? ''}');
    if (m != null) return m[2] == 'JPY' ? ('JPY', int.tryParse(m[1]!) ?? 0) : (m[2], m[1]);
    return (null, null);
  }

  /// ISO 4217 minor units of the common currencies (default 2), for display only.
  static const minorDigits = {'JPY': 0, 'KRW': 0, 'VND': 0, 'CLP': 0, 'ISK': 0, 'BHD': 3, 'KWD': 3, 'JOD': 3, 'OMR': 3, 'TND': 3};

  /// [amount] (exact decimal text) padded to the currency's minor units: `10.5` USD -> `10.50`.
  static String withMinorDigits(String amount, String currency) {
    final d = minorDigits[currency] ?? 2;
    final parts = amount.split('.');
    final frac = parts.length > 1 ? parts[1] : '';
    if (frac.length >= d) return amount;
    return d == 0 ? parts[0] : '${parts[0]}.${frac.padRight(d, '0')}';
  }

  /// Exact decimal addition of two decimal strings (no floating point).
  static String _addDecimal(String? a, Object b) {
    (BigInt, int) parse(String s) {
      s = s.trim();
      final neg = s.startsWith('-');
      if (neg) s = s.substring(1);
      final parts = s.split('.');
      final scale = parts.length > 1 ? parts[1].length : 0;
      final v = BigInt.parse(parts[0].isEmpty ? '0' : parts[0]) * BigInt.from(10).pow(scale) + (scale > 0 ? BigInt.parse(parts[1]) : BigInt.zero);
      return (neg ? -v : v, scale);
    }

    final (x, sx) = parse(a ?? '0');
    final (y, sy) = parse('$b');
    final sc = sx > sy ? sx : sy;
    final sum = x * BigInt.from(10).pow(sc - sx) + y * BigInt.from(10).pow(sc - sy);
    final neg = sum.isNegative;
    final digits = sum.abs().toString().padLeft(sc + 1, '0');
    final txt = sc == 0 ? digits : '${digits.substring(0, digits.length - sc)}.${digits.substring(digits.length - sc)}';
    return neg ? '-$txt' : txt;
  }

  /// The store key of the duplicate rule, approximately (the core uses NFKC + casefold).
  static String storeKey(String s) => toHalfWidth(s).replaceAll(RegExp(r'\s'), '').toLowerCase();

  /// Entries the file brings back marked as possible duplicates: rows.json's `held` section (rows that were held
  /// in the book it came from; core pass15b). Read from the file, never guessed.
  static int _heldInFile(BookPackage p) {
    if (p.heldInFile != null) return p.heldInFile!;
    final text = p.rowsJson;
    if (text == null) return 0;
    try {
      return object(jsonDecode(text)).objs('held').length;
    } catch (_) {
      return 0;
    }
  }


  /// Applies the previewed file: exactly the dry run's event without `dry_run` (core pass15f: the file's settings
  /// and its lines in one transaction and one undo step; no setup, category-delete or rule calls of our own). Every
  /// line counts at once (core pass15b count mode); entries the file brings back held stay held (the duplicate
  /// decisions the result returns, `decisions_needed`): never decided here, the user decides them in the Book (an
  /// import must not drop a row it was asked to restore).
  Future<ImportResult> confirm(ImportPreview pv) async {
    final event = pv.event.isEmpty ? importEvent(pv.package) : pv.event;
    final label = importUndoLabel(event);
    final before = await _undoTop();
    // never half an import: one call, but if its answer cannot be read after the core made it, it is undone. A
    // failed or refused import never changes the undo stack or the book: only the import's OWN step is ever undone
    // ([_undoBack]: newer than the step before it, which must be known, and labelled with this event).
    try {
      final res = await store.apply(event);
      final lines = _list(res['lines']);
      final decisions = _list(res['decisions_needed']);
      final (restored, without) = _detailsOf(res);
      String? undoLabel;
      try {
        final u = await store.op({'op': 'undo_list'});
        undoLabel = objects(u).firstOrNull?.str('label');
      } catch (_) {}
      return ImportResult(
        undoBefore: before.$1,
        eventLabel: label,
        added: lines.where((l) => l['outcome'] == 'added').length,
        // `not_imported` is the one list (core pass15d removed the result's `rejected`)
        notImported: NotImported.listOf(res['not_imported']),
        duplicates: decisions.length,
        held: _list(res['held']).length,
        undoSteps: 1,
        undoLabel: undoLabel,
        restored: restored,
        restoredWithoutDetails: without,
        pending: _int(res.obj('details')['pending']),
      );
    } catch (e) {
      // A core error: the core made nothing (the import is one transaction), so nothing is undone. Any other
      // failure (an answer that could not be read): the core may have made the import; its own step is undone, and
      // only that one ([_undoBack]: labelled with this event, and newer than the step before the import when that
      // is known).
      if (!isCoreError(e)) await _undoBack(before.$1, 1, label);
      if (isOneFileLimit(e)) throw ExchangeException(ExchangeProblem.tooLargeForOneFile, 'import');
      if (isLimitError(e)) throw ExchangeException(ExchangeProblem.tooLarge, 'import');
      rethrow;
    }
  }

  /// The label of the undo step the core makes for [event] (core ledger.cpp `"apply " + source + " " + event_id`).
  static String importUndoLabel(Map<String, Object?> event) => 'apply ${event['source'] ?? 'import'} ${event['event_id'] ?? ''}';

  /// (newest undo id, known): known is false when the store has no undo list.
  Future<(int?, bool)> _undoTop() async {
    try {
      final u = await store.op({'op': 'undo_list'});
      if (u is! List) return (null, false);
      return (objects(u).firstOrNull?.int_('id'), true);
    } catch (_) {
      return (null, false);
    }
  }

  /// Undoes the step the import made, back to the state before it. Returns the steps undone (0 when the import's
  /// own step is not the newest one any more).
  Future<int> undoImport(ImportResult r) => _undoBack(r.undoBefore, r.undoSteps, r.eventLabel);

  /// At most [steps] undos, each only while the newest undo action is newer than [before] (null: none known) and,
  /// when [label] is given, is labelled [label] (the import's own step). Never undoes a step it cannot tell.
  Future<int> _undoBack(int? before, int steps, [String? label]) async {
    var n = 0;
    for (var i = 0; i < steps; i++) {
      final (top, known, topLabel) = await _undoTop3();
      if (!known || top == null || (before != null && top <= before)) break;
      if (label != null && topLabel != label) break;
      await store.op({'op': 'undo'});
      n++;
    }
    return n;
  }

  /// (newest undo id, known, its label).
  Future<(int?, bool, String?)> _undoTop3() async {
    try {
      final u = await store.op({'op': 'undo_list'});
      if (u is! List) return (null, false, null);
      final top = objects(u).firstOrNull;
      return (top?.int_('id'), true, top?.str('label'));
    } catch (_) {
      return (null, false, null);
    }
  }
}
