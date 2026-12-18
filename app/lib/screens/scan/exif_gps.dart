// GPS EXIF removal for the data-set copy of a receipt photo (docs/platform-contract.md, "Camera and
// photos"). Pure Dart, in place, no re-encode, the file length stays the same:
//   JPEG markers up to SOS -> every APP1 "Exif\0\0" segment -> TIFF header -> IFD0 -> tag 0x8825
//   (GPSInfo IFD pointer) -> the GPS IFD. Every GPS entry's out-of-line data and the GPS IFD itself are
//   zeroed, and the 0x8825 entry is removed from IFD0 (later entries and the next-IFD offset move up
//   12 bytes, the freed 12 bytes are zeroed, the entry count drops by one), so IFD0 stays a valid,
//   sorted IFD and nothing points at GPS data any more.
// XMP: an APP1 XMP packet (standard or extended) that mentions GPS (exif:GPS*, exifEX:GPS*,
// a GPS... element) is replaced in place by an empty XMP packet padded with XML whitespace (extended
// XMP chunks by spaces), so no location survives there either; the segment lengths stay the same.
import 'dart:convert' show latin1, utf8;
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZLibDecoder, getCrc32;

class ExifGpsResult {
  const ExifGpsResult(
      {required this.jpeg,
      required this.exifPresent,
      required this.gpsFound,
      required this.gpsRemoved,
      this.xmpPresent = false,
      this.xmpGpsFound = false,
      this.xmpGpsRemoved = false});

  /// An APP1 XMP packet was present; one of them mentioned GPS; every such packet was blanked.
  final bool xmpPresent, xmpGpsFound, xmpGpsRemoved;

  /// The bytes start with a JPEG SOI marker.
  final bool jpeg;

  /// At least one APP1 Exif segment with a readable TIFF header.
  final bool exifPresent;

  /// A GPS IFD pointer (tag 0x8825) was found in IFD0.
  final bool gpsFound;

  /// Every GPS IFD found was removed (false when there was none, or when one could not be parsed).
  final bool gpsRemoved;

  Map<String, Object?> toMeta() => {
        'exif_present': exifPresent,
        'exif_gps_found': gpsFound,
        'exif_gps_removed': gpsRemoved,
        'xmp_present': xmpPresent,
        'xmp_gps_found': xmpGpsFound,
        'xmp_gps_removed': xmpGpsRemoved,
      };
}

const _typeSize = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, 13: 4};

/// Removes the EXIF GPS IFD(s) from the JPEG [bytes] in place. Embedded JPEG images after the first one
/// (MPF secondary images such as a gain map, each with its own APP1 segments) are cleaned the same way.
ExifGpsResult stripGpsExif(Uint8List bytes) {
  final n = bytes.length;
  if (n < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
    return const ExifGpsResult(jpeg: false, exifPresent: false, gpsFound: false, gpsRemoved: false);
  }
  final a = _Found();
  _walkJpeg(bytes, 2, a);
  // an embedded image starts with SOI + a marker; FF D8 never occurs inside entropy-coded data
  for (var i = 2; i + 3 < n; i++) {
    if (bytes[i] == 0xFF && bytes[i + 1] == 0xD8 && bytes[i + 2] == 0xFF) _walkJpeg(bytes, i + 2, a);
  }
  return a.result(jpeg: true);
}

class _Found {
  var exif = false, found = false, allRemoved = true, xmp = false, xmpGps = false;
  ExifGpsResult result({required bool jpeg}) => ExifGpsResult(
      jpeg: jpeg,
      exifPresent: exif,
      gpsFound: found,
      gpsRemoved: found && allRemoved,
      xmpPresent: xmp,
      xmpGpsFound: xmpGps,
      xmpGpsRemoved: xmpGps);

  void tiff((bool, bool)? r) {
    if (r == null) return;
    exif = true;
    if (r.$1) {
      found = true;
      allRemoved = allRemoved && r.$2;
    }
  }
}

/// The header segments of one JPEG image from [p] (just after its SOI) up to SOS / EOI.
void _walkJpeg(Uint8List bytes, int p, _Found a) {
  final n = bytes.length;
  while (p + 4 <= n) {
    if (bytes[p] != 0xFF) break; // not a marker: corrupt or past the headers
    final marker = bytes[p + 1];
    if (marker == 0xFF) {
      p++; // fill byte
      continue;
    }
    if (marker == 0xD9 || marker == 0xDA) break; // EOI / SOS: no metadata after this
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      p += 2; // markers without a length
      continue;
    }
    final len = (bytes[p + 2] << 8) | bytes[p + 3];
    if (len < 2 || p + 2 + len > n) break;
    final start = p + 4, end = p + 2 + len;
    if (marker == 0xE1 && end - start >= 14 && _isExifHeader(bytes, start)) {
      a.tiff(_stripTiff(bytes, start + 6, end));
    } else if (marker == 0xE1) {
      final hdr = _xmpHeader(bytes, start, end);
      if (hdr > 0) {
        a.xmp = true;
        if (_mentionsGps(bytes, start + hdr, end)) {
          a.xmpGps = true;
          _blankXmp(bytes, start + hdr, end, extended: hdr == _xmpExt.length);
        }
      }
    }
    p = end;
  }
}

// ---------------------------------------------------------------- every stored photo

/// A photo the app will not store: its format has no GPS remover here (HEIC/HEIF/AVIF, WebP, GIF, TIFF,
/// unknown), or its structure could not be read. On iOS image_picker hands over JPEG (HEIC and other
/// formats are re-encoded to JPEG) or PNG, so this is a guard, not a normal path.
class UnsupportedPhotoFormat implements Exception {
  const UnsupportedPhotoFormat(this.format);
  final String format;
  @override
  String toString() => 'UnsupportedPhotoFormat($format): not stored, GPS could not be removed';
}

/// The image format by its signature: jpeg, png, heif (ISO-BMFF `ftyp`: HEIC/HEIF/AVIF), gif, webp, tiff,
/// or other.
String imageFormatOf(List<int> b) {
  bool at(int i, List<int> sig) => b.length >= i + sig.length && Iterable<int>.generate(sig.length).every((k) => b[i + k] == sig[k]);
  if (at(0, const [0xFF, 0xD8])) return 'jpeg';
  if (at(0, _pngSig)) return 'png';
  if (at(4, 'ftyp'.codeUnits)) return 'heif';
  if (at(0, 'GIF8'.codeUnits)) return 'gif';
  if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return 'webp';
  if (at(0, const [0x49, 0x49, 0x2A, 0x00]) || at(0, const [0x4D, 0x4D, 0x00, 0x2A])) return 'tiff';
  return 'other';
}

/// Photo bytes the app may store, with what was removed.
class GpsFreeImage {
  const GpsFreeImage(this.bytes, this.result);
  final Uint8List bytes;
  final ExifGpsResult result;
}

/// The one gate for every image the app writes into its folders (the data-set original, `photos/<sha>`):
/// JPEG: GPS IFD and GPS XMP removed in place ([stripGpsExif]); PNG: the eXIf chunk's GPS IFD removed in
/// place (CRC rewritten) and every text chunk that mentions GPS, holds a raw EXIF/XMP profile or cannot be
/// read is dropped. Any other format throws [UnsupportedPhotoFormat]: no copy is stored (the receipt is
/// still read; it is shown as a drawing). [bytes] may be changed in place.
GpsFreeImage gpsFreeImage(Uint8List bytes) {
  switch (imageFormatOf(bytes)) {
    case 'jpeg':
      return GpsFreeImage(bytes, stripGpsExif(bytes));
    case 'png':
      return _stripPng(bytes);
    case final f:
      throw UnsupportedPhotoFormat(f);
  }
}

const _pngSig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

GpsFreeImage _stripPng(Uint8List b) {
  final a = _Found();
  final out = BytesBuilder(copy: false)..add(b.sublist(0, 8));
  var p = 8;
  var ended = false;
  while (p + 12 <= b.length) {
    final len = ByteData.sublistView(b, p, p + 4).getUint32(0);
    final type = String.fromCharCodes(b.sublist(p + 4, p + 8));
    final s = p + 8, e = s + len;
    if (e + 4 > b.length) break;
    var keep = true;
    if (type == 'eXIf') {
      a.tiff(_stripTiff(b, s, e));
      _setCrc(b, p + 4, e);
    } else if (type == 'tEXt' || type == 'zTXt' || type == 'iTXt') {
      final t = _pngText(b, s, e, type);
      if (t == null) {
        keep = false; // unreadable: it may hide a location
      } else {
        if (t.$1 == 'XML:com.adobe.xmp') a.xmp = true;
        final gps = t.$2.contains('GPS');
        if (gps && t.$1 == 'XML:com.adobe.xmp') a.xmpGps = true;
        if (gps || t.$1.startsWith('Raw profile type')) keep = false;
      }
    }
    if (keep) out.add(b.sublist(p, e + 4));
    p = e + 4;
    if (type == 'IEND') {
      ended = true;
      break;
    }
  }
  if (!ended) throw const UnsupportedPhotoFormat('png (unreadable chunks)');
  return GpsFreeImage(out.takeBytes(), a.result(jpeg: false));
}

/// (keyword, text) of a PNG text chunk; null when it cannot be read.
(String, String)? _pngText(Uint8List b, int s, int e, String type) {
  try {
    final z = b.indexOf(0, s);
    if (z < 0 || z >= e) return null;
    final key = latin1.decode(b.sublist(s, z));
    switch (type) {
      case 'tEXt':
        return (key, latin1.decode(b.sublist(z + 1, e)));
      case 'zTXt':
        return (key, latin1.decode(const ZLibDecoder().decodeBytes(b.sublist(z + 2, e))));
      default: // iTXt: flag, method, language\0, translated keyword\0, text
        final compressed = b[z + 1] == 1;
        final l0 = b.indexOf(0, z + 3);
        final l1 = l0 < 0 ? -1 : b.indexOf(0, l0 + 1);
        if (l1 < 0 || l1 >= e) return null;
        final raw = b.sublist(l1 + 1, e);
        return (key, utf8.decode(compressed ? const ZLibDecoder().decodeBytes(raw) : raw, allowMalformed: true));
    }
  } catch (_) {
    return null;
  }
}

/// Rewrites the CRC of the chunk whose type starts at [t] and whose data ends at [e].
void _setCrc(Uint8List b, int t, int e) => ByteData.sublistView(b, e, e + 4).setUint32(0, getCrc32(b.sublist(t, e)));

bool _isExifHeader(Uint8List b, int s) =>
    b[s] == 0x45 && b[s + 1] == 0x78 && b[s + 2] == 0x69 && b[s + 3] == 0x66 && b[s + 4] == 0 && b[s + 5] == 0;

/// TIFF block [t, end). Returns null if it is not TIFF, else (gps pointer found, gps removed).
(bool, bool)? _stripTiff(Uint8List b, int t, int end) {
  final size = end - t;
  if (size < 8) return null;
  final Endian e;
  if (b[t] == 0x49 && b[t + 1] == 0x49) {
    e = Endian.little;
  } else if (b[t] == 0x4D && b[t + 1] == 0x4D) {
    e = Endian.big;
  } else {
    return null;
  }
  final v = ByteData.sublistView(b, t, end);
  if (v.getUint16(2, e) != 42) return null;
  final ifd0 = v.getUint32(4, e);
  if (ifd0 + 2 > size) return (false, false);
  final count = v.getUint16(ifd0, e);
  final entries = ifd0 + 2;
  if (entries + count * 12 + 4 > size) return (false, false);
  int? at;
  for (var i = 0; i < count; i++) {
    if (v.getUint16(entries + i * 12, e) == 0x8825) {
      at = i;
      break;
    }
  }
  if (at == null) return (false, false);
  final gps = v.getUint32(entries + at * 12 + 8, e);
  var ok = true;
  // zero the GPS IFD's out-of-line values, then the IFD itself
  if (gps + 2 <= size) {
    final gc = v.getUint16(gps, e);
    final gEnd = gps + 2 + gc * 12 + 4;
    if (gEnd <= size) {
      for (var i = 0; i < gc; i++) {
        final ent = gps + 2 + i * 12;
        final type = v.getUint16(ent + 2, e), cnt = v.getUint32(ent + 4, e);
        final bytesLen = (_typeSize[type] ?? 1) * cnt;
        if (bytesLen > 4) {
          final off = v.getUint32(ent + 8, e);
          if (off + bytesLen <= size) {
            b.fillRange(t + off, t + off + bytesLen, 0);
          } else {
            ok = false;
          }
        }
      }
      b.fillRange(t + gps, t + gEnd, 0);
    } else {
      b.fillRange(t + gps, t + size, 0); // truncated IFD: zero what is there
      ok = false;
    }
  } else {
    ok = false;
  }
  // remove the pointer entry from IFD0: later entries + the next-IFD offset move up by 12 bytes
  final from = entries + (at + 1) * 12, to = entries + count * 12 + 4;
  b.setRange(t + from - 12, t + to - 12, Uint8List.fromList(b.sublist(t + from, t + to)));
  b.fillRange(t + to - 12, t + to, 0);
  v.setUint16(ifd0, count - 1, e);
  return (true, ok);
}

const _xmpStd = 'http://ns.adobe.com/xap/1.0/\u0000';
const _xmpExt = 'http://ns.adobe.com/xmp/extension/\u0000';

/// Length of the XMP namespace header at [s] (standard or extended), or 0.
int _xmpHeader(Uint8List b, int s, int end) {
  for (final h in const [_xmpStd, _xmpExt]) {
    if (end - s < h.length) continue;
    var ok = true;
    for (var i = 0; i < h.length && ok; i++) {
      ok = b[s + i] == h.codeUnitAt(i);
    }
    if (ok) return h.length;
  }
  return 0;
}

bool _mentionsGps(Uint8List b, int s, int end) {
  for (var i = s; i + 3 <= end; i++) {
    if (b[i] == 0x47 && b[i + 1] == 0x50 && b[i + 2] == 0x53) return true; // "GPS"
  }
  return false;
}

const _emptyXmp =
    '<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"/><?xpacket end="w"?>';

void _blankXmp(Uint8List b, int s, int end, {required bool extended}) {
  if (extended) {
    // extended XMP: 32-byte GUID + 4-byte full length + 4-byte offset, then a chunk of the packet
    for (var i = s + 40; i < end; i++) {
      b[i] = 0x20;
    }
    return;
  }
  final n = end - s;
  final fill = n >= _emptyXmp.length ? _emptyXmp : '';
  for (var i = 0; i < n; i++) {
    b[s + i] = i < fill.length ? fill.codeUnitAt(i) : 0x20;
  }
}

/// The photo's EXIF DateTimeOriginal (tag 0x9003 in the Exif IFD, IFD0 tag 0x8769) as `YYYY-MM-DD`, or
/// null (not a JPEG, no Exif, no or an invalid value). The value is the camera's local wall-clock time, so
/// its date part is the local date the photo was taken. Read only from the file's own bytes: no
/// photo-library or location access.
String? exifDateOriginal(Uint8List bytes) {
  final n = bytes.length;
  if (n < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  var p = 2;
  while (p + 4 <= n) {
    if (bytes[p] != 0xFF) break;
    final marker = bytes[p + 1];
    if (marker == 0xFF) {
      p++;
      continue;
    }
    if (marker == 0xD9 || marker == 0xDA) break;
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      p += 2;
      continue;
    }
    final len = (bytes[p + 2] << 8) | bytes[p + 3];
    if (len < 2 || p + 2 + len > n) break;
    final start = p + 4, end = p + 2 + len;
    if (marker == 0xE1 && end - start >= 14 && _isExifHeader(bytes, start)) {
      final d = _tiffDateOriginal(bytes, start + 6, end);
      if (d != null) return d;
    }
    p = end;
  }
  return null;
}

String? _tiffDateOriginal(Uint8List b, int t, int end) {
  final size = end - t;
  if (size < 8) return null;
  final Endian e;
  if (b[t] == 0x49 && b[t + 1] == 0x49) {
    e = Endian.little;
  } else if (b[t] == 0x4D && b[t + 1] == 0x4D) {
    e = Endian.big;
  } else {
    return null;
  }
  final v = ByteData.sublistView(b, t, end);
  if (v.getUint16(2, e) != 42) return null;
  int? entry(int ifd, int tag) {
    if (ifd + 2 > size) return null;
    final count = v.getUint16(ifd, e);
    if (ifd + 2 + count * 12 > size) return null;
    for (var i = 0; i < count; i++) {
      final at = ifd + 2 + i * 12;
      if (v.getUint16(at, e) == tag) return at;
    }
    return null;
  }

  final ptr = entry(v.getUint32(4, e), 0x8769);
  if (ptr == null) return null;
  final dto = entry(v.getUint32(ptr + 8, e), 0x9003);
  if (dto == null || v.getUint16(dto + 2, e) != 2) return null; // ASCII
  final cnt = v.getUint32(dto + 4, e);
  if (cnt < 10) return null;
  final off = cnt <= 4 ? dto + 8 : v.getUint32(dto + 8, e);
  if (off + 10 > size) return null;
  final s = String.fromCharCodes(b.sublist(t + off, t + off + 10)); // "YYYY:MM:DD"
  final m = RegExp(r'^(\d{4})[:\-](\d{2})[:\-](\d{2})$').firstMatch(s);
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  if (y < 1990 || mo < 1 || mo > 12 || d < 1) return null;
  final dt = DateTime.utc(y, mo, d);
  if (dt.month != mo || dt.day != d) return null; // 0000:00:00 or Feb 30
  return '${m[1]}-${m[2]}-${m[3]}';
}
