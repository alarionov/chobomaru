// "The phone is out of storage": one test for every write path (receipt save, book save, photo copy, export,
// model import), so each can tell the user in plain words (shellStorageFull) instead of a raw error.
import 'dart:io';

import '../l10n/app_localizations.dart';
import 'model_files.dart' show isNoSpace;
import 'plain_error.dart';

/// True when [e] says the device storage is full: a FileSystemException with ENOSPC (28 on iOS, Android,
/// Linux, macOS; 112 / 39 on Windows), or a core / SQLite error whose text says so.
bool isStorageFull(Object? e) {
  if (e is FileSystemException) {
    final code = e.osError?.errorCode;
    if (isNoSpace(e) || (Platform.isWindows && (code == 112 || code == 39))) return true;
  }
  final t = '$e'.toLowerCase();
  return t.contains('no space left') || t.contains('enospc') || t.contains('disk is full') || t.contains('disk full') || t.contains('sqlite_full');
}

/// The text of a failed action for the user: the plain storage-full message when [e] is one, else
/// [generic] with the reason in plain words (lib/app/plain_error.dart; the raw text goes to the log only).
/// Every "Could not …: {detail}" message goes through it.
String failText(AppLocalizations l, Object? e, String Function(String detail) generic) {
  logRaw('failText', e);
  return isStorageFull(e) ? l.shellStorageFull : generic(plainReason(l, e));
}
