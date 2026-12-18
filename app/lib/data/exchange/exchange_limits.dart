// The limits of a book file, shared by import (ChoboZipFormat.decode, the protected container, the file picker)
// and export (BookExchange.buildExport): the app never writes a file it would refuse to read.
// PROVEN vs ALLOWED. What is proven is a round trip of [kProvenImportReceipts] receipts on the shipped core (pass15g;
// tool/core_import_ceiling/check.sh). The byte limits below are only what the app ALLOWS: they are sized for a book of
// 30,000 receipts with every receipt's read text in full (measured: about 7 KB of rows.json and 85 B of sheet per
// receipt, so ~200 MB of rows.json; each limit leaves at least 2x over that) so that they will not need to move once
// the core can import such a book. Today's core cannot: it takes at most 16 MiB in one call ([ExchangeLimits.coreInputBytes],
// ~2,380 receipts like the app's), so 30,000 is NOT proven (P15-CHANGES.md "Import hardening"). For an import the
// binding limit is that per-call cap, checked app-side; the export warns above the proven count.
import 'dart:typed_data';

import '../../core/json_bytes.dart';
import 'book_format.dart';
import 'chobo_zip.dart' show csvMember, manifestMember, rowsJsonMember, settingsMember;

/// The most receipts an import is PROVEN to accept on the shipped core: a book of exactly this many receipts, every
/// receipt's read text in full, exports and imports whole into an empty book (one file), and the same book as year
/// files imports year after year (and a year again) with the same rows and settings. Pinned by the real-core check
/// tool/core_import_ceiling/check.sh, which reads this constant and fails if the core stops accepting that many:
/// pinned on pass15g now, to be re-pinned on pass15i (and on every core that moves the import's limits).
/// Above it the export warns and offers a period per file (BookExchange.periodChoices); the import refuses a file
/// whose import event is over [ExchangeLimits.coreInputBytes] (exact bytes, not this count).
/// Measured 2026-12-13 on pass15g (invented receipts shaped like the app's, ~35 OCR lines with box/poly/row/score
/// and 6-10 items: 7,062 B of import event per receipt, 5.0 KB of it the lines' geometry): 2,300 import; 2,400
/// (16.9 MB) are refused at once by the core's 16 MiB input cap. 1,000 leaves 2.4x for bigger receipts (16.7 KB each).
const kProvenImportReceipts = 1000;

abstract final class ExchangeLimits {
  /// The whole file (zip, or the protected container around it), as picked or saved.
  static const fileBytes = 160 * mib;

  /// Each member's size once inflated (the zip's declared size is checked before anything is inflated).
  static const memberBytes = <String, int>{
    manifestMember: 256 * kib,
    csvMember: 64 * mib,
    rowsJsonMember: 480 * mib,
    settingsMember: 8 * mib,
  };

  /// Inflated / compressed size of one member. An honest rows.json deflates about 6:1 (sheet ~4:1, settings
  /// ~8:1); a member that claims more than this is refused before it is inflated.
  static const maxRatio = 40;

  /// Below this size a member's ratio is not checked (a tiny or empty member can compress very well).
  static const ratioFloorBytes = 1 * mib;

  /// Entries in the zip (the format has four; room for a few more members of a newer core).
  static const maxEntries = 16;

  /// JSON nesting of the manifest, the settings and rows.json (the core refuses past 512; the app's own
  /// documents are 6 deep at most).
  static const jsonDepth = 64;

  /// The core's cap on one input document (pass15g chobo.cpp kMaxInputBytes, 16 MiB): the whole import event
  /// (sheet, rows.json and settings, as sent; the dry run's too) must be at most this. Checked app-side before the
  /// dry run (BookExchange.importArgumentBytes) so the refusal is ours and plain; the byte caps above allow far
  /// more (they are sized for 30k receipts, not proven), so for an import this is the binding limit today.
  static const coreInputBytes = 16 * mib;

  static const kib = 1024, mib = 1024 * 1024;

  /// The cap of member [name] (an unknown member: never read, so 0).
  static int memberCap(String name) => memberBytes[name] ?? 0;
}

/// The refusal "too large or too deeply nested" for [what] (the detail is for the log only).
ExchangeException tooLarge(String what) => ExchangeException(ExchangeProblem.tooLarge, what);

/// [b] (a member's JSON) within the nesting limit, else [tooLarge].
void checkJsonDepth(String name, Uint8List b) {
  if (jsonDepth(b, limit: ExchangeLimits.jsonDepth) > ExchangeLimits.jsonDepth) throw tooLarge('$name nesting');
}

/// A member of [length] bytes inflated from [compressed] bytes is within its cap and the ratio, else [tooLarge].
void checkMemberSize(String name, int length, int? compressed) {
  if (length > ExchangeLimits.memberCap(name)) throw tooLarge('$name $length bytes');
  if (compressed != null && length > ExchangeLimits.ratioFloorBytes && length > compressed * ExchangeLimits.maxRatio) {
    throw tooLarge('$name ratio $length / $compressed');
  }
}
