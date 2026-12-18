// Format "B": one zip, `<name>.chobo.zip`, that any zip tool opens:
//   manifest.json       {format: "chobo-book", format_version, app_version, core_version, created_utc,
//                        row_count, members: {name: {sha256, bytes}}}
//   book.csv            core export_csv (日付,カテゴリ,金額,支払方法,請求,店舗,メモ; UTF-8 BOM)
//   rows.json           core export_book's rows_json companion (source, fixed links, rates, pending rows);
//                       files from before it have no such member and still import as the CSV alone
//   <other core members> whatever else the core supplies next to it (BookPackage.members)
//   book-settings.json  categories tree, rules, budgets, payment methods, fixed items, fx rates (app side)
// No photos. sha256 here is an integrity check of the members, not cryptography for secrecy.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;

import '../../core/json_bytes.dart';
import 'book_format.dart';
import 'exchange_limits.dart';

const choboBookFormat = 'chobo-book';

/// The format version this build writes and the newest it reads.
const choboZipFormatVersion = 1;

const csvMember = 'book.csv';
const rowsJsonMember = 'rows.json';
const settingsMember = 'book-settings.json';
const manifestMember = 'manifest.json';

class ChoboZipFormat implements BookFileFormat {
  const ChoboZipFormat();

  @override
  String get extension => '.chobo.zip';

  @override
  String get mimeType => 'application/zip';

  @override
  Uint8List encode(BookPackage p) {
    final members = <String, Uint8List>{
      for (final e in p.members.entries)
        if (!p.rawMembers.containsKey(e.key)) e.key: Uint8List.fromList(utf8.encode(e.value)),
      ...p.rawMembers,
      settingsMember: Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(p.settings))),
    };
    final manifest = <String, Object?>{
      'format': choboBookFormat,
      'format_version': choboZipFormatVersion,
      ...p.meta,
      'members': {
        for (final e in members.entries) e.key: {'sha256': sha256.convert(e.value).toString(), 'bytes': e.value.length},
      },
    };
    final archive = Archive();
    final mb = utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest));
    archive.addFile(ArchiveFile(manifestMember, mb.length, mb));
    for (final e in members.entries) {
      archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
    }
    return ZipEncoder().encodeBytes(archive);
  }

  /// True when [bytes] start like a zip (local file header).
  static bool looksLikeZip(Uint8List bytes) =>
      bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4b && bytes[2] == 0x03 && bytes[3] == 0x04;

  /// The entry count of the zip's end of central directory record (read from the last bytes, nothing else is
  /// parsed); null when there is none. A zip64 count (0xFFFF) reads as 0xFFFF (over every limit).
  static int? entryCount(Uint8List b) {
    final stop = b.length - 22 - 0xFFFF < 0 ? 0 : b.length - 22 - 0xFFFF;
    for (var i = b.length - 22; i >= stop; i--) {
      if (b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 0x05 && b[i + 3] == 0x06) return b[i + 10] | b[i + 11] << 8;
    }
    return null;
  }

  /// The limits of a book file that can be checked without inflating anything (ExchangeLimits): the file size,
  /// the entry count, and every known member's declared size and ratio. Import runs it before any member is
  /// inflated; export runs it on the file it made (the app never writes a file it would refuse). Returns the
  /// archive's directory (nothing inflated yet).
  static Archive checkLimits(Uint8List bytes) {
    if (bytes.length > ExchangeLimits.fileBytes) throw tooLarge('file ${bytes.length} bytes');
    if (!looksLikeZip(bytes)) throw ExchangeException(ExchangeProblem.notABook, 'not a zip');
    final n = entryCount(bytes);
    if (n == null) throw ExchangeException(ExchangeProblem.damaged, 'no end of central directory');
    if (n > ExchangeLimits.maxEntries) throw tooLarge('$n entries');
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: true);
    } catch (e) {
      throw ExchangeException(ExchangeProblem.damaged, 'zip: $e');
    }
    if (archive.length > ExchangeLimits.maxEntries) throw tooLarge('${archive.length} entries');
    for (final f in archive) {
      if (!f.isFile || !knownMembers.contains(f.name)) continue;
      final raw = f.rawContent;
      checkMemberSize(f.name, f.size, raw is ZipFile ? raw.compressedSize : null);
    }
    return archive;
  }

  /// The members this build reads; any other entry is never inflated.
  static const knownMembers = {manifestMember, csvMember, rowsJsonMember, settingsMember};

  @override
  BookPackage decode(Uint8List bytes) {
    final archive = checkLimits(bytes);
    Uint8List? member(String name) {
      final f = archive.findFile(name);
      if (f == null || !f.isFile) return null;
      final Uint8List? b;
      try {
        // archive 4.7: never more than the declared size (checked above); a member that inflates past it is damaged
        b = f.readBytes();
      } catch (_) {
        return null;
      }
      if (b != null) checkMemberSize(name, b.length, null);
      return b;
    }

    final mb = member(manifestMember);
    if (mb == null) throw ExchangeException(ExchangeProblem.notABook, 'no $manifestMember');
    checkJsonDepth(manifestMember, mb);
    final Map<String, Object?> manifest;
    try {
      manifest = (jsonDecode(utf8.decode(mb)) as Map).cast<String, Object?>();
    } catch (_) {
      throw ExchangeException(ExchangeProblem.notABook, 'manifest is not JSON');
    }
    if (manifest['format'] != choboBookFormat) throw ExchangeException(ExchangeProblem.notABook, 'format');
    final v = manifest['format_version'];
    if (v is! int) throw ExchangeException(ExchangeProblem.notABook, 'format_version');
    if (v > choboZipFormatVersion) throw ExchangeException(ExchangeProblem.newerFormat, 'format_version $v');
    final listed = manifest['members'];
    if (listed is! Map) throw ExchangeException(ExchangeProblem.damaged, 'no members');
    if (listed[csvMember] == null || listed[settingsMember] == null) throw ExchangeException(ExchangeProblem.damaged, 'members missing');
    // only the members the manifest names AND this build knows are inflated, one at a time
    final data = <String, Uint8List>{};
    for (final name in const [csvMember, rowsJsonMember, settingsMember]) {
      final want = listed[name];
      if (want == null) continue;
      final b = member(name);
      if (want is! Map || b == null) throw ExchangeException(ExchangeProblem.damaged, '$name missing');
      if (sha256.convert(b).toString() != want['sha256']) throw ExchangeException(ExchangeProblem.damaged, '$name sha256');
      data[name] = b;
    }
    final settingsBytes = data[settingsMember]!;
    checkJsonDepth(settingsMember, settingsBytes);
    var rows = data[rowsJsonMember];
    int? held;
    String? rowsText;
    if (rows != null) {
      checkJsonDepth(rowsJsonMember, rows);
      if (jsonIsOneObject(rows)) {
        // spliced into the import event as it is (never a Dart string or tree): it is exactly one object, so no
        // byte of it can close the value early
        final spans = jsonTopLevelSpans(rows);
        held = spans['held'] == null ? 0 : jsonArrayLength(rows, spans['held']!);
      } else {
        // not one object: sent as text, as before (the core says what it cannot read)
        try {
          rowsText = utf8.decode(rows);
        } catch (e) {
          throw ExchangeException(ExchangeProblem.damaged, '$rowsJsonMember: $e');
        }
        rows = null;
      }
    }
    final String csv;
    final Map<String, Object?> settings;
    try {
      csv = utf8.decode(data[csvMember]!);
      settings = (jsonDecode(utf8.decode(settingsBytes)) as Map).cast<String, Object?>();
    } catch (e) {
      throw ExchangeException(ExchangeProblem.damaged, '$e');
    }
    return BookPackage(
        members: {csvMember: csv, rowsJsonMember: ?rowsText},
        rawMembers: {rowsJsonMember: ?rows},
        settings: settings,
        meta: manifest,
        heldInFile: held);
  }
}
