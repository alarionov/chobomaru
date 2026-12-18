// Household book (core store/ledger, core/docs/store-and-periods.md) for the PoC: open/set up
// `<root>/book/book.sqlite`, build the receipt event the app sends, and the final.json document.
// Platform-neutral; every core call runs on the engine isolate (lib/core/engine.dart).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../app/private_dirs.dart';
import '../core/chobo_ffi.dart' show ChoboError;
import '../core/engine.dart';
import '../app/plain_error.dart' show logRaw;
import '../core/json_read.dart';

/// The two ledger calls the correction form needs; tests supply a fake (no FFI on the host).
abstract class LedgerApi {
  /// chobo_ledger_apply -> `{event_id, outcome, duplicate_of, decisions_needed: [{key, candidate, choices}]}`.
  Future<Map<String, Object?>> apply(Map<String, Object?> event);

  /// chobo_ledger_decide `{key, decision: keep | delete, at}`.
  Future<Map<String, Object?>> decide(Map<String, Object?> decision);
}

/// Default category set (the household fixture's `household-v1`) and payment methods, written by
/// `setup` when the book is new. The correction form offers exactly these ids.
const defaultCategories = <(String, String)>[
  ('food', '食費'),
  ('treats', '嗜好品'),
  ('dining_out', '外食費'),
  ('daily_goods', '日用雑貨'),
  ('hobbies', '趣味娯楽'),
  ('beauty', '美容理容'),
  ('clothing', '被服費'),
  ('leisure', 'レジャー'),
  ('medical', '医療費'),
  ('social', '交際費'),
  ('transport', '交通費'),
  ('other', 'その他'),
  ('children', '子供'),
];

const defaultPaymentMethods = <(String, String, String)>[
  // (id, class, label)
  ('cash', 'cash', '現金'),
  ('card', 'credit_card', 'クレジットカード'),
  ('qr', 'qr', 'QR決済'),
  ('emoney', 'e_money', '電子マネー'),
];

/// [categorySet]: the core's `default_category_set` (19 entries with the fixed-cost group); falls back to
/// the 13 variable categories above.
Map<String, Object?> defaultSetup(DateTime now, {Map<String, Object?>? categorySet}) => {
      'base_currency': 'JPY',
      'book_start': '${now.year.toString().padLeft(4, '0')}-01-01',
      'category_set': categorySet ??
          {
            'id': 'household-v1',
            'categories': [for (final (id, label) in defaultCategories) {'id': id, 'label': label}],
          },
      'payment_methods': [for (final (id, cls, label) in defaultPaymentMethods) {'id': id, 'class': cls, 'label': label}],
      'classifier': 'household', // schema v4: turns on categories/rules (chat propose_rule needs it)
      'at': isoLocal(now),
    };

/// The setup op that adds the default classifier to an already set-up schema-4 book without one (store
/// op `categories` says `classifier: null`), else null. Only the classifier is set; nothing else changes.
Map<String, Object?>? classifierSetup(Map<String, Object?> info, Map<String, Object?> categories, DateTime now) {
  if ((info.num_('schema_version') ?? 0) < 4 || info['book_start'] == null || info['category_set'] == null) return null;
  if (categories['classifier'] != null) return null;
  return {'op': 'setup', 'classifier': defaultSetup(now)['classifier'], 'at': isoLocal(now)};
}

/// Local time with its UTC offset, e.g. `2026-12-11T20:05:09+09:00` (the core never reads the clock).
String isoLocal(DateTime t) {
  final l = t.toLocal();
  final o = l.timeZoneOffset;
  final sign = o.isNegative ? '-' : '+';
  final m = o.inMinutes.abs();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.toIso8601String().split('.').first}$sign${two(m ~/ 60)}:${two(m % 60)}';
}

/// The user-confirmed receipt fields (the correction form's output).
class ConfirmedReceipt {
  ConfirmedReceipt({
    required this.merchant,
    required this.date,
    required this.total,
    this.registrationNumber,
    this.items = const [],
    this.category = 'food',
    this.paymentMethod = 'cash',
  });
  final String merchant;
  final String date; // ISO YYYY-MM-DD
  final int total;
  final String? registrationNumber;
  final List<Map<String, Object?>> items; // {name, amount, tax_rate}
  final String category;
  final String paymentMethod;

  /// The same receipt filed under [c] (the main category of a split: its largest part).
  ConfirmedReceipt withCategory(String c) => ConfirmedReceipt(
      merchant: merchant, date: date, total: total, registrationNumber: registrationNumber, items: items, category: c, paymentMethod: paymentMethod);

  Map<String, Object?> receiptJson() => {
        'merchant': merchant,
        'date': date,
        'total': total,
        'registration_number': registrationNumber,
        'items': items,
      };
}

/// The chobo_ledger_apply event for a confirmed receipt: the fixture's `receipt` event
/// (jev/docs/household-year-fixture.md section 3). `ocr_lines` are the lines the model was given; the
/// core's same-receipt key is the sha256 of these lines (NFKC, whitespace removed). With no OCR lines
/// the event is sent as `manual` (the core refuses a receipt without them).
Map<String, Object?> buildReceiptEvent({
  required ConfirmedReceipt r,
  required List<String> ocrLines,
  required String eventId,
  required DateTime received,
  String? imageSha256,
}) =>
    {
      'event_id': eventId,
      'received': isoLocal(received),
      'source': ocrLines.isEmpty ? 'manual' : 'receipt',
      'file_sha256': ?imageSha256,
      if (ocrLines.isNotEmpty)
        'receipt': {
          'ocr_lines': ocrLines,
          'identity': {'shop': r.merchant, 'datetime': r.date, 'total': r.total},
        },
      'rows': [
        {
          'date': r.date,
          'category': r.category,
          'currency': 'JPY',
          'amount_jpy': r.total,
          'payment_method': r.paymentMethod,
          'store': r.merchant,
          'claim': false,
          'note': '',
          'status': 'posted',
        }
      ],
    };

/// `rcpt-<local yyyymmddTHHMMSSmmm>-<first 8 hex of the image sha256 | 'noimage'>` (no '/').
String receiptEventId(DateTime now, String? imageSha256) {
  final ts = now.toIso8601String().replaceAll(RegExp(r'[-:.]'), '').substring(0, 18);
  return 'rcpt-$ts-${imageSha256 == null ? 'noimage' : imageSha256.substring(0, 8)}';
}

/// final.json: the row as the user confirmed it, plus what the store said.
Map<String, Object?> finalJson({
  required ConfirmedReceipt r,
  required Map<String, Object?> original,
  required DateTime confirmedAt,
  required Map<String, Object?> storeResult,
  String? eventId,
}) {
  final changed = <String>[
    for (final k in ['merchant', 'date', 'total', 'registration_number', 'items'])
      if (jsonEncode(r.receiptJson()[k]) != jsonEncode(original[k])) k,
  ];
  // the event id only when the store took the event (added, or held as a possible duplicate); a refused
  // save (rejected_same_receipt, an error, ...) names no event: its id would point at nothing in the book.
  // `duplicate_of` (the existing event) stays.
  final outcome = storeResult['outcome'];
  final stored = !storeResult.containsKey('error') && (outcome == 'added' || outcome == 'flagged_possible_duplicate');
  final state = storeResult.containsKey('error')
      ? 'error'
      : outcome == 'added'
          ? 'saved'
          : outcome == 'flagged_possible_duplicate'
              ? 'held_possible_duplicate'
              : '${outcome ?? 'not_saved'}';
  return {
    'discarded': false,
    'confirmed_at': isoLocal(confirmedAt),
    'receipt': r.receiptJson(),
    'category': r.category,
    'payment_method': r.paymentMethod,
    'changed': changed,
    'state': state,
    'event_id': stored ? (eventId ?? storeResult['event_id']) : null,
    'store_result': stored ? storeResult : {for (final e in storeResult.entries) if (e.key != 'event_id') e.key: e.value},
  };
}

/// The household book at `<root>/book/book.sqlite` (third app directory, never inside dataset/ or
/// models/), through the engine isolate. PoC: provisional schema, test data.
class BookStore implements LedgerApi {
  BookStore._(this.engine, this.path);

  /// A book over [engine] without opening it (host tests: a fake engine answers the store calls).
  @visibleForTesting
  BookStore.over(this.engine, this.path);
  final CoreEngine engine;
  final String path;

  /// Set by the home page once the store is open; null = no store (the form says so on save).
  static BookStore? current;
  static String status = 'book: not open';
  static bool openFailed = false;

  /// What the last [open] migrated, or null (nothing to migrate, a new book, or not open yet).
  static BookMigration? lastMigration;

  /// Opens the book with the core's migration off the launch path (pass15, core store-and-periods.md "Migration
  /// off the launch path"): store_open with `defer_migration`, then `migration_status`; an older book is migrated
  /// through [onMigrate] (the "Updating your book…" state, lib/store/book_migrator.dart) before anything else is
  /// written. A failed migration throws [BookMigrationFailed] (the book is kept at its version). Line sources
  /// left by the migration are filled afterwards in the background ([fillSources]).
  static Future<BookStore> open(CoreEngine engine, Directory root, {MigrationHook? onMigrate}) async {
    // a new book/ is made through PrivateDirs: flagged excluded from backups before the first write
    final dir = await PrivateDirs(root).ensure('book');
    final b = BookStore._(engine, '${dir.path}/book.sqlite');
    openFailed = false;
    lastMigration = null;
    try {
      final (info, migration) = await openAndMigrate(dir, storeOpen: engine.storeOpen, op: b.op, onMigrate: onMigrate);
      lastMigration = migration;
      schemaVersion = info.int_('schema_version');
      if (info['book_start'] == null || info['category_set'] == null) {
        Map<String, Object?>? set;
        try {
          set = await b.op({'op': 'default_category_set'});
        } catch (_) {}
        await b.op({'op': 'setup', ...defaultSetup(DateTime.now(), categorySet: set?['categories'] is List ? set : null)});
      } else if ((info.num_('schema_version') ?? 0) >= 4) {
        // a book set up before schema 4 (the pass-1 app's schema-3 book, migrated by store_open) has no
        // classifier: categories/rules (chat propose_category_rule) fail with no_classifier without it
        final fix = classifierSetup(info, await b.op({'op': 'categories'}), DateTime.now());
        if (fix != null) await b.op(fix);
      }
      // the fixed-cost group (固定費: 住居費, 光熱費, 通信費, 保険, 税金・年金) for books made before it was in the
      // default set: idempotent, one undo step at open (below anything the user does, so no Undo the app
      // offers reaches it). Never fails the open.
      try {
        await b.op({'op': 'add_fixed_categories', 'at': isoLocal(DateTime.now())});
      } catch (_) {}
      final i = await b.op({'op': 'info'});
      status = 'book: ${b.path} (rows ${i['rows_live']}, held ${i['rows_held']})'
          '${lastMigration == null ? '' : ' migrated from schema ${lastMigration!.from}'}';
      current = b;
    } catch (e) {
      status = 'book failed: $e';
      openFailed = true;
      current = null; // no book is open (never an earlier handle)
      rethrow;
    }
    return b;
  }

  /// `fill_sources` (limit [limit]) until `remaining` is 0: the line sources the migration left to compute
  /// (`sources_pending`). Not an undo step; one short call at a time (other book calls go in between).
  /// Returns how many were filled; stops quietly on an error (sources are then computed on first view).
  Future<int> fillSources({int limit = 200}) async {
    var total = 0;
    int? before;
    try {
      while (true) {
        final r = await op({'op': 'fill_sources', 'limit': limit});
        final filled = r.int_('filled') ?? 0;
        total += filled;
        final remaining = r.int_('remaining') ?? 0;
        // nothing filled, or the count left did not go down: the core cannot make progress; never spin
        if (remaining <= 0 || filled <= 0 || (before != null && remaining >= before)) return total;
        before = remaining;
        await Future<void>.delayed(Duration.zero);
      }
    } catch (e) {
      logRaw('fill_sources', e);
      return total;
    }
  }

  /// The core's latest schema (`migration_status.schema_latest`), null before an open. The target of a
  /// migration is the core's, never a Dart constant (an app constant ahead of the core made "Updating your
  /// book…" flash at every launch).
  static int? latestSchema;

  /// The open book's schema (`info.schema_version`), null before an open.
  static int? schemaVersion;

  /// The book has artifacts (schema 6): the `artifacts` op answers.
  static bool get hasArtifacts => (schemaVersion ?? 0) >= 6;

  /// SQLite header user_version (bytes 60..63, big endian) = the store's schema version; null if unreadable.
  static int? fileSchema(File f) {
    try {
      final raf = f.openSync();
      try {
        if (raf.lengthSync() < 100) return null;
        raf.setPositionSync(60);
        final b = raf.readSync(4);
        return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return null;
    }
  }

  /// Only on the user's explicit "reset book": closes the store and deletes book.sqlite(-wal/-shm).
  /// Backups in `<root>/book/` are kept.
  static Future<void> reset(CoreEngine engine, Directory root) async {
    current = null;
    await engine.storeClose();
    for (final sfx in ['', '-wal', '-shm', '-journal']) {
      final f = File('${root.path}/book/book.sqlite$sfx');
      if (f.existsSync()) f.deleteSync();
    }
  }

  /// store backup op into `<root>/book/backup-<UTC>.sqlite`.
  Future<Map<String, Object?>> backup(DateTime nowUtc) {
    final ts = nowUtc.toIso8601String().replaceAll(RegExp(r'[-:]'), '').split('.').first;
    return op({'op': 'backup', 'path': '${File(path).parent.path}/backup-${ts}Z.sqlite'});
  }

  Future<Map<String, Object?>> op(Map<String, Object?> op) async => _obj(await engine.storeOp(op));

  /// A store op whose answer may be any JSON (undo_list, split_amounts answer arrays).
  /// chobo_store_op with the answer as UTF-8 bytes (CoreEngine.storeOpBytes): export_book of a big book.
  Future<Uint8List> opBytes(Map<String, Object?> op) => engine.storeOpBytes(op);

  Future<Object?> rawOp(Map<String, Object?> op) async => coreAny(await engine.storeOp(op), what: '${op['op']}');

  /// `{"op":"rows","all":true}`: every row with its `state` (live / held / discarded / deleted) and its
  /// `file_sha256`. [start] / [end] (ISO dates, inclusive) limit it to a purchase-date window.
  Future<List<Map<String, Object?>>> rows({String? start, String? end}) async =>
      coreList(await engine.storeOp({'op': 'rows', 'all': true, 'start': ?start, 'end': ?end}), what: 'rows');

  /// Store op `artifacts` (schema 6): the artifact documents `{id, kind, file_sha256, image, image_w, image_h,
  /// lines, sources, items, adjustments, rows, derived, ...}` of [ids] (a receipt's artifact id is its event
  /// id) or of the purchase dates [from]..[to]. Only artifacts that have rows are listed.
  Future<List<Map<String, Object?>>> artifacts({List<String>? ids, String? from, String? to}) async {
    final v = await rawOp({'op': 'artifacts', 'ids': ?ids, 'from': ?from, 'to': ?to});
    if (v != null && v is! List) throw CoreAnswerError('artifacts: not a list');
    return objects(v);
  }

  /// Store op `set_item_category` (pass15; one undo step): item [idx] of artifact [artifactId] to [category]; the
  /// item's origin becomes `user` and the core rebuilds the receipt's rows. Refused: held rows, foreign-currency or
  /// mixed-payment receipts (code `held` / `unsupported`), an unknown item (`not_found`).
  Future<ItemEdit> setItemCategory(String artifactId, int idx, String category, DateTime at) async =>
      ItemEdit.fromJson(await op({'op': 'set_item_category', 'artifact_id': artifactId, 'idx': idx, 'category': category, 'at': isoLocal(at)}));

  /// Store op `move_entries` (pass15; ONE undo step): rows (`{row_id}`) and items (`{artifact_id, idx}`) to
  /// [category].
  Future<ItemEdit> moveEntries(List<Map<String, Object?>> entries, String category, DateTime at) async =>
      ItemEdit.fromJson(await op({'op': 'move_entries', 'entries': entries, 'category': category, 'at': isoLocal(at)}));

  /// Store op `query_entries` (pass15 MVP): one page of rows or items. [after] is the previous page's
  /// [EntriesPage.next] (`page.after`, not a cursor).
  Future<EntriesPage> queryEntries({String level = 'row', Map<String, Object?> filters = const {}, String sort = 'date_desc', int size = 50, Object? after}) async =>
      EntriesPage.fromJson(await op({
        'op': 'query_entries',
        'level': level,
        'filters': filters,
        'sort': sort,
        'page': {'size': size, 'after': ?after},
      }));

  /// Store op `artifact_photo` (pass15; NOT undoable): whether the receipt's photo file is kept on this phone
  /// (`photos/<file_sha256>`). Returns the artifact's `image` (`present` / `absent`).
  Future<String?> setArtifactPhoto(String artifactId, {required bool present}) async =>
      (await op({'op': 'artifact_photo', 'artifact_id': artifactId, 'present': present})).str('image');

  /// Store op `orphan_photos` (pass15): photo hashes no live or held row references.
  Future<List<OrphanPhoto>> orphanPhotos() async => [
        for (final p in (await op({'op': 'orphan_photos'})).objs('photos'))
          if (p.str('file_sha256') != null) OrphanPhoto(p.str('file_sha256')!, since: p.str('since'), artifacts: [for (final a in p.list_('artifacts')) '$a'])
      ];

  /// Store op `payment_methods`: `[{id, label, class, brand?, name?}]` in the book's order.
  Future<List<Map<String, Object?>>> paymentMethods() async {
    final r = await op({'op': 'payment_methods'});
    return r.objs('payment_methods');
  }

  /// Store op `update_row` (one undo step; source `edit`): only the given [fields] change (date,
  /// category, amount_jpy, payment_method, store, note, claim). Foreign-currency and mixed-payment rows
  /// are refused with code `unsupported` (see [isUnsupportedEdit]).
  Future<Map<String, Object?>> updateRow(String rowId, Map<String, Object?> fields, DateTime at) =>
      op({'op': 'update_row', 'row_id': rowId, ...fields, 'at': isoLocal(at)});

  /// chobo_ledger_period `{kind: month, start, end}` (+ [appPeriodSpec]) for the calendar month of [month].
  Future<Map<String, Object?>> month(DateTime month) async => coreObject(await engine.ledgerPeriod(appPeriodSpec(monthSpec(month))), what: 'period');

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) async => _obj(await engine.ledgerApply(event));

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) async => _obj(await engine.ledgerDecide(decision));

  static Map<String, Object?> _obj(String s) => coreObject(s);
}

/// What one migration did: the schema found ([from]) and written ([to]); [backup] is the core's copy of the
/// unmigrated file (null if it is missing, which the core should never allow).
typedef BookMigration = ({int from, int to, String? backup});

/// The core's `migration_status`: `{schema_version, schema_latest, pending, sources_pending}`.
class MigrationStatus {
  const MigrationStatus({required this.version, required this.latest, required this.pending, this.sourcesPending = 0});

  /// A malformed answer is [CoreAnswerError] (a plain "something went wrong reading the book").
  factory MigrationStatus.fromJson(Map<String, Object?> j) {
    final v = j.int_('schema_version'), l = j.int_('schema_latest');
    if (v == null || l == null) throw CoreAnswerError('migration_status: no schema_version / schema_latest');
    return MigrationStatus(version: v, latest: l, pending: j['pending'] == true, sourcesPending: j.int_('sources_pending') ?? 0);
  }
  final int version, latest;
  final bool pending;
  final int sourcesPending;
}

/// Runs the migration of an open book the core says is pending ([run] is the core's `migrate`); the
/// "Updating your book…" state wraps it (BookMigrationController.migrate).
typedef MigrationHook = Future<BookMigration?> Function(MigrationStatus status, Future<BookMigration?> Function() run);

/// `<book dir>/backup-<UTC>Z-pre-migration.sqlite` (a free name: `-2`, `-3`, … when it exists).
String preMigrationBackupPath(Directory bookDir, DateTime nowUtc) {
  final ts = nowUtc.toIso8601String().replaceAll(RegExp(r'[-:]'), '').split('.').first;
  var p = '${bookDir.path}/backup-${ts}Z-pre-migration.sqlite';
  for (var n = 2; File(p).existsSync(); n++) {
    p = '${bookDir.path}/backup-${ts}Z-pre-migration-$n.sqlite';
  }
  return p;
}

/// store_open with `defer_migration` (the book opens at its own version, nothing is migrated at open), then
/// `migration_status`; when a migration is pending, the core's `migrate` with the pre-migration copy path runs
/// through [onMigrate] (default: directly), then `info`. Returns the info document and what was migrated.
/// [BookStore.latestSchema] is set from the core. A failed `migrate` throws [BookMigrationFailed]: the core
/// leaves the book at its last good version.
Future<(Map<String, Object?>, BookMigration?)> openAndMigrate(
  Directory bookDir, {
  required Future<void> Function(Map<String, Object?> config) storeOpen,
  required Future<Map<String, Object?>> Function(Map<String, Object?> op) op,
  DateTime? nowUtc,
  MigrationHook? onMigrate,
}) async {
  await storeOpen(storeOpenConfig('${bookDir.path}/book.sqlite'));
  final st = MigrationStatus.fromJson(await op({'op': 'migration_status'}));
  BookStore.latestSchema = st.latest;
  BookMigration? mig;
  if (st.pending) {
    final backup = preMigrationBackupPath(bookDir, nowUtc ?? DateTime.now().toUtc());
    Future<BookMigration?> run() => migrateBook(op, backup);
    mig = await (onMigrate == null ? run() : onMigrate(st, run));
  }
  return (await op({'op': 'info'}), mig);
}

/// The core's `migrate` (each version step one transaction) with the copy of the unmigrated file at [backup].
/// Null when nothing was migrated. A core failure is [BookMigrationFailed], naming the copy when the core wrote it;
/// an answer the app cannot read is [CoreAnswerError].
Future<BookMigration?> migrateBook(Future<Map<String, Object?>> Function(Map<String, Object?> op) op, String backup) async {
  Map<String, Object?> r;
  try {
    r = await op({'op': 'migrate', 'pre_migration_backup': backup});
  } on ChoboError catch (e) {
    // the core refused or failed: it leaves the book at its last good version
    throw BookMigrationFailed(e.detail, backup: File(backup).existsSync() ? backup : null);
  }
  final from = r.int_('schema_from'), to = r.int_('schema_version');
  if (r['migrated'] != true || from == null || to == null || from >= to) return null;
  return (from: from, to: to, backup: File(backup).existsSync() ? backup : null);
}

/// The store_open config: the book opens at its own version (`defer_migration`); the app migrates it with the
/// core's `migrate` op off the launch path.
Map<String, Object?> storeOpenConfig(String path) => {'path': path, 'create': true, 'defer_migration': true};

/// The migration failed; the book was kept as it was (the core leaves the last good version). [backup]: the
/// core's pre-migration copy (its path), or null if none was found.
class BookMigrationFailed implements Exception {
  BookMigrationFailed(this.detail, {this.backup});
  final String detail;
  final String? backup;
  @override
  String toString() => 'book migration failed: $detail';
}

/// One `moves` entry of the core (pass15): the period effect of an item / row move.
typedef CategoryMove = ({String from, String to, int amount});

/// The answer of `set_item_category` / `move_entries` / `update_row` with a category: the period effect
/// ([moves]), the receipt's rows after it (`{row_id, category, amount_jpy}`), whether it made an undo step.
class ItemEdit {
  const ItemEdit({this.moves = const [], this.rows = const [], this.undo = false, this.moved});
  factory ItemEdit.fromJson(Map<String, Object?> j) => ItemEdit(
        moves: [
          for (final m in j.objs('moves'))
            if (m.str('from_cat') != null && m.str('to_cat') != null && m.int_('amount') != null) (from: m.str('from_cat')!, to: m.str('to_cat')!, amount: m.int_('amount')!)
        ],
        rows: j.objs('rows'),
        undo: j['undo'] == true,
        moved: j.int_('moved'),
      );
  final List<CategoryMove> moves;
  final List<Map<String, Object?>> rows;
  final bool undo;

  /// move_entries: how many entries moved.
  final int? moved;
}

/// One page of `query_entries`: [entries], [totals] (`{count, amount, pending, other_currencies}` + item level
/// `adjustments`, `unallocated`) and [next] (pass it as `page.after`; null on the last page).
class EntriesPage {
  const EntriesPage({this.level = 'row', this.entries = const [], this.totals = const {}, this.next});
  factory EntriesPage.fromJson(Map<String, Object?> j) =>
      EntriesPage(level: j.str('level') ?? 'row', entries: j.objs('entries'), totals: j.obj('totals'), next: j['next']);
  final String level;
  final List<Map<String, Object?>> entries;
  final Map<String, Object?> totals;
  final Object? next;
}

/// One photo no live or held row references (`orphan_photos`): delete its file only when [since] (the latest
/// change of those rows) is older than the app's undo window.
class OrphanPhoto {
  const OrphanPhoto(this.sha, {this.since, this.artifacts = const []});
  final String sha;
  final String? since;
  final List<String> artifacts;
}

/// The rows a rule's apply-to-past left as they were, per origin (core pass15b `skipped: {user, import,
/// migrated}`, each row counted once; pass15 `skipped_user: N`). Read tolerantly: `skipped` (a map origin ->
/// number, or a plain number = `other`) when present, else `skipped_user` (a number = `user`, or such a map).
/// Only positive whole counts; empty when absent or unreadable.
Map<String, int> skippedByOrigin(Map<String, Object?> r) {
  Map<String, int> read(Object? v, String plain) => switch (v) {
        final num n when n > 0 => {plain: n.toInt()},
        final Map m => {
            for (final e in m.entries)
              if (e.value is num && (e.value as num) > 0) '${e.key}': (e.value as num).toInt()
          },
        _ => const {},
      };
  return r.containsKey('skipped') ? read(r['skipped'], 'other') : read(r['skipped_user'], 'user');
}

/// What a rule preview says will stay as it is (core pass15d `would_skip: {user, import, migrated, split_receipts}`,
/// always present on propose_rule, propose_item_rule and the apply_to_past result; `user` also counts items the user
/// re-filed by hand and receipts whose "ask" the user answered): positive whole counts by key, the key kept as the
/// core names it. Read tolerantly: absent, not a map, or a value that is not a positive number = nothing listed.
/// `would_change` is always exact (the rows that will change), so an absent `would_skip` is not an older shape.
Map<String, int> wouldSkipOf(Map<String, Object?> p) => {
      if (p['would_skip'] case final Map m)
        for (final e in m.entries)
          if (e.value is num && (e.value as num) > 0) '${e.key}': (e.value as num).toInt()
    };

/// What a rule result leaves as it is, for the app's sentences ([ruleStaysTexts], [ruleLeftTexts]), in PURCHASES.
/// Core pass15f: `would_skip_purchases {user, import, migrated, split_receipts}` counts distinct purchases (for
/// sentences; `would_skip` stays in rows, the invariant's unit): read as is, `split_receipts` named `split_purchases`.
/// An answer without it (pass15e and older): `user`, `import`,
/// `migrated` as [wouldSkipOf] reads them (rows; outside split purchases one row is one purchase), and
/// `split_purchases`: the split PURCHASES (receipts) the rule leaves, from the result's `split_purchases` (core pass15e;
/// `would_skip.split_receipts` counts their rows since pass15e). Without `split_purchases` (a pass15d answer, whose
/// split_receipts counted purchases) the split_receipts count is used. Positive counts only.
Map<String, int> ruleStaysOf(Map<String, Object?> p) {
  if (p['would_skip_purchases'] case final Map m) {
    return {
      for (final e in m.entries)
        if (e.value is num && (e.value as num) > 0) (e.key == 'split_receipts' ? 'split_purchases' : '${e.key}'): (e.value as num).toInt()
    };
  }
  final rows = wouldSkipOf(p);
  final splitRows = rows.remove('split_receipts') ?? 0;
  final sp = p['split_purchases'];
  final purchases = p.containsKey('split_purchases') ? (sp is num && sp > 0 ? sp.toInt() : 0) : splitRows;
  return {...rows, if (purchases > 0) 'split_purchases': purchases};
}

/// How many rows a rule's apply-to-past left as they were: the sum of [skippedByOrigin].
int skippedRowsOf(Map<String, Object?> r) => skippedByOrigin(r).values.fold(0, (a, n) => a + n);

/// A core refusal because the book is not updated yet: code `unsupported` with "needs schema N" / "need schema
/// N" (an artifact or duplicates op before `migrate`).
bool isNotMigratedYet(Object e) {
  final s = e is ChoboError ? e.detail : '$e';
  return RegExp(r'"code"\s*:\s*"unsupported"').hasMatch(s) && RegExp(r'needs? schema \d').hasMatch(s);
}

/// The period spec as the app sends it: fixed-cost blocks on, currencies kept apart (the yen figures
/// count JPY rows only; foreign rows are listed in `other_currencies`). Core docs/store-and-periods.md.
Map<String, Object?> appPeriodSpec(Map<String, Object?> spec) => {...spec, 'with_fixed': true, 'convert': false};

/// A core error whose code is `unsupported` (update_row on a foreign-currency or mixed-payment row).
bool isUnsupportedEdit(Object e) => RegExp(r'"code"\s*:\s*"unsupported"').hasMatch(e is ChoboError ? e.detail : '$e');

Map<String, Object?> monthSpec(DateTime month) {
  String d(DateTime t) => t.toIso8601String().substring(0, 10);
  final start = DateTime(month.year, month.month, 1);
  final end = DateTime(month.year, month.month + 1, 0);
  return {'kind': 'month', 'start': d(start), 'end': d(end)};
}
