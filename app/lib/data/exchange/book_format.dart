// What Export/Import moves between books, independent of the file it travels in. The file format is a
// small switch ([BookFileFormat]); the zip of chobo_zip.dart ("format B") is the first implementation.
// A password-protected file wraps a format's bytes in the core's container (protected_container.dart).
import 'dart:convert';
import 'dart:typed_data';

import '../../core/chobo_ffi.dart' show ChoboError, ChoboStatus;

/// Why a file was refused. Each maps to one plain message in the UI.
enum ExchangeProblem {
  /// Not a Chobo book file (not a zip, no manifest, another format).
  notABook,

  /// Made by a newer Chobo (format version above ours).
  newerFormat,

  /// Over a limit of the book file (exchange_limits.dart: file size, a member's size or ratio, member count, JSON
  /// nesting), or the core refused it as over its own limit (status 4 LIMIT, code `too_deep` / `limit`). On export:
  /// the book is too large for one file (nothing is written).
  tooLarge,

  /// The file is within the byte limits but its import is larger than the core takes in one call (the whole import
  /// event over [ExchangeLimits.coreInputBytes], checked app-side before the dry run; or the core's own `limit` at
  /// import). Its remedy is a smaller file: export by period.
  tooLargeForOneFile,

  /// A member is missing or its sha256 does not match the manifest.
  damaged,

  /// Protected file, wrong password.
  wrongPassword,

  /// Protected file, but this build cannot open protected files yet.
  protectedUnsupported,

  /// Protected file opened with an empty password.
  emptyPassword,

  /// The password is not valid text (not UTF-8).
  invalidPassword,

  /// The password step could not get its memory (Argon2id needs 64 MiB).
  noMemory,

  /// The password step could not read or write its temporary file.
  fileAccess,

  /// The password step failed for another reason (detail: the core's code).
  containerFailed,
}

class ExchangeException implements Exception {
  ExchangeException(this.problem, [this.detail]);
  final ExchangeProblem problem;

  /// For the log only (never shown).
  final String? detail;
  @override
  String toString() => 'ExchangeException(${problem.name}${detail == null ? '' : ': $detail'})';
}

/// One book as it travels: the members the core supplies (`book.csv` and its `rows.json` companion from
/// export_book; older files have only `book.csv`), the app's settings document and the facts the manifest carries. Photos never travel.
class BookPackage {
  BookPackage({required this.members, required this.settings, required this.meta, this.rawMembers = const {}, this.heldInFile});

  /// Core-supplied members by file name, as text. `book.csv` is always there: the owner's sheet layout
  /// with a UTF-8 BOM (opens as-is in a spreadsheet).
  final Map<String, String> members;

  /// Core-supplied members kept as their UTF-8 bytes (a decoded file's `rows.json`, the core's export_book
  /// companion on export): large, so never turned into a Dart string or tree; they go to the core and into the
  /// zip as they are. A name here wins over the same name in [members].
  final Map<String, Uint8List> rawMembers;

  /// The entries of rows.json's `held` section, counted when the file was read (null: count from the text).
  final int? heldInFile;

  /// `book-settings.json` (see BookExchange.readSettings for the keys).
  final Map<String, Object?> settings;

  /// Manifest facts that do not depend on the file format: app_version, core_version, created_utc,
  /// row_count. A decoded package also has the format's own keys (format, format_version, members).
  final Map<String, Object?> meta;

  String get csv => members['book.csv'] ?? (rawMembers['book.csv'] != null ? utf8.decode(rawMembers['book.csv']!) : '');

  /// The `rows.json` member as text (export_book's rows_json), or null in a file made before it. Decodes a raw
  /// member (tests; the app itself sends [rowsJsonBytes]).
  String? get rowsJson => rawMembers['rows.json'] != null ? utf8.decode(rawMembers['rows.json']!) : members['rows.json'];

  /// The `rows.json` member as bytes when it was kept as bytes, else null.
  Uint8List? get rowsJsonBytes => rawMembers['rows.json'];

  /// Every member's name.
  Iterable<String> get memberNames => {...members.keys, ...rawMembers.keys};
  int get rowCount => meta['row_count'] is num ? (meta['row_count'] as num).toInt() : 0;
}

/// A file format for a whole book. Implementations never touch the network or the store.
abstract class BookFileFormat {
  /// File name ending, e.g. `.chobo.zip`.
  String get extension;
  String get mimeType;

  Uint8List encode(BookPackage p);

  /// Throws [ExchangeException] (notABook / newerFormat / damaged).
  BookPackage decode(Uint8List bytes);
}

/// The core's codes for "over a limit" (status 4 LIMIT): `too_deep` (JSON nesting, core pass15i) and `limit`.
const limitCodes = {'too_deep', 'limit'};

/// [e] is the core refusing input as over one of its limits: a [ChoboError] with status 4 (LIMIT) or code
/// `too_deep` / `limit`, or the same as text (`chobo error 4: …`, `"code":"too_deep"`).
bool isLimitError(Object? e) {
  if (e is ChoboError) return e.status == ChoboStatus.limit || limitCodes.contains(e.code);
  if (e is ExchangeException) return e.problem == ExchangeProblem.tooLarge || e.problem == ExchangeProblem.tooLargeForOneFile;
  final t = '$e';
  return t.startsWith('chobo error 4:') || RegExp(r'"code"\s*:\s*"(too_deep|limit)"').hasMatch(t);
}

/// [e] is a limit error ([isLimitError]) other than nesting (`too_deep`): at import, the core's `limit` is its input
/// cap (pass15g: 16 MiB per call, chobo.cpp kMaxInputBytes, reported as "regex step budget exceeded") or a regex step
/// budget, both met by a smaller file: [ExchangeProblem.tooLargeForOneFile].
bool isOneFileLimit(Object? e) {
  if (e is ExchangeException) return e.problem == ExchangeProblem.tooLargeForOneFile;
  if (!isLimitError(e)) return false;
  if (e is ChoboError) return e.code != 'too_deep';
  return !'$e'.contains('too_deep');
}

/// [e] is an error the core returned (a [ChoboError], or its text `chobo error N: …`): the core made no change
/// (every ledger call is one transaction). Anything else (an answer that could not be read, a crash in between)
/// may come after the core made its change.
bool isCoreError(Object? e) => e is ChoboError || '$e'.startsWith('chobo error ');
