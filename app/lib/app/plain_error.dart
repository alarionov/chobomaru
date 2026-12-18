// Plain words for a failure (owner rule: the user never sees raw exception text). Every message that
// says why something failed ("Could not save: {detail}") gets its detail from [plainReason]; the raw text
// goes to the debug log ([logRaw]) or to the scan's meta.json, never to a widget.
// Guarded by test/policy/no_raw_error_text_test.dart (no raw error interpolation in lib/).
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

import '../core/json_read.dart' show CoreAnswerError;
import '../store/book_store.dart' show isNotMigratedYet;
import '../l10n/app_localizations.dart';
import 'storage_full.dart' show isStorageFull;

/// The failure is the core answering something the app could not read: a [CoreAnswerError], a JSON
/// decode error, or a cast error on a document (a TypeError is a wrong-shaped answer in practice).
/// A stored error text (meta.json, a save's `store_result.error`) counts by its wording.
bool isBadAnswer(Object? e) =>
    e is CoreAnswerError ||
    e is FormatException ||
    e is TypeError ||
    (e is String && (e.startsWith('unexpected core answer') || e.contains('is not a subtype of') || e.startsWith('FormatException')));

/// The reason of a failure in plain words (a sentence that ends the "Could not …: " messages). [e] may be
/// an exception, an error, or a stored error text (meta.json, a status string): only its kind is used.
String plainReason(AppLocalizations l, Object? e) {
  if (isStorageFull(e)) return l.errReasonStorage;
  if (e is String && e.startsWith('photo_gone:')) return l.errReasonPhotoGone; // receipt_photos.dart kPhotoGoneError
  if (isBadAnswer(e)) return l.errReasonBookAnswer;
  // an artifact / duplicates op before the core's migrate (`unsupported … needs schema 6`)
  if (e != null && isNotMigratedYet(e)) return l.errReasonBookNotUpdated;
  if (e is FileSystemException) return l.errReasonFile;
  return l.errReasonUnexpected;
}

/// Writes the raw text of [e] to the debug log (never to the screen).
void logRaw(String where, Object? e, [StackTrace? st]) {
  debugPrint('POC error ($where): $e');
  if (st != null && e is Error) debugPrint('$st');
}

/// A failure of a whole action as one plain sentence (for a snack bar or a dialog with no wrapper text).
String plainFailure(AppLocalizations l, Object? e) {
  if (isStorageFull(e)) return l.shellStorageFull;
  if (isBadAnswer(e)) return l.errBookAnswer;
  final r = plainReason(l, e);
  return '${r[0].toUpperCase()}${r.substring(1)}';
}
