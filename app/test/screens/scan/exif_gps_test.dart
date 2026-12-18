import 'dart:typed_data';

import 'package:chobomaru/screens/scan/exif_gps.dart';
import 'package:flutter_test/flutter_test.dart';

/// A tiny JPEG: SOI, APP1 Exif (TIFF in [endian]) with IFD0 {Make, Orientation, GPS pointer, 0x9000},
/// a GPS IFD {LatitudeRef "N", Latitude 3 rationals out of line}, then SOS + fake scan data + EOI.
Uint8List syntheticJpeg(Endian e, {bool gps = true}) {
  final tiff = BytesBuilder();
  final t = ByteData(200);
  // header
  if (e == Endian.little) {
    t.setUint8(0, 0x49);
    t.setUint8(1, 0x49);
  } else {
    t.setUint8(0, 0x4D);
    t.setUint8(1, 0x4D);
  }
  t.setUint16(2, 42, e);
  t.setUint32(4, 8, e);
  // IFD0 at 8
  final n0 = gps ? 4 : 3;
  t.setUint16(8, n0, e);
  var p = 10;
  void entry(int tag, int type, int count, int value) {
    t.setUint16(p, tag, e);
    t.setUint16(p + 2, type, e);
    t.setUint32(p + 4, count, e);
    if (type == 3 && count == 1) {
      t.setUint16(p + 8, value, e);
    } else {
      t.setUint32(p + 8, value, e);
    }
    p += 12;
  }

  entry(0x010F, 2, 6, 120); // Make "Chobo\0" at 120
  entry(0x0112, 3, 1, 6); // Orientation 6
  if (gps) entry(0x8825, 4, 1, 64); // GPS IFD at 64
  entry(0x9000, 7, 4, 0x30323332); // ExifVersion-like, inline
  t.setUint32(p, 0xABCD, e); // next IFD offset (kept)
  // GPS IFD at 64: 2 entries
  if (gps) {
    p = 64;
    t.setUint16(p, 2, e);
    p += 2;
    entry(0x0001, 2, 2, e == Endian.little ? 0x4E : 0x4E000000); // "N\0"
    entry(0x0002, 5, 3, 140); // latitude at 140
    t.setUint32(p, 0, e);
    for (var i = 0; i < 6; i++) {
      t.setUint32(140 + i * 4, [35, 1, 41, 1, 2207, 100][i], e);
    }
  }
  for (final (i, c) in 'Chobo\x00'.codeUnits.indexed) {
    t.setUint8(120 + i, c);
  }
  tiff.add(t.buffer.asUint8List());
  final app1 = [...'Exif'.codeUnits, 0, 0, ...tiff.takeBytes()];
  final len = app1.length + 2;
  return Uint8List.fromList([
    0xFF, 0xD8, //
    0xFF, 0xE1, len >> 8, len & 0xFF, ...app1,
    0xFF, 0xDA, 0, 4, 1, 2, 0x11, 0x22, 0x33, 0xFF, 0xD9,
  ]);
}

void main() {
  for (final e in [Endian.little, Endian.big]) {
    final name = e == Endian.little ? 'II' : 'MM';
    test('GPS IFD removed in place ($name)', () {
      final orig = syntheticJpeg(e);
      final b = Uint8List.fromList(orig);
      final r = stripGpsExif(b);
      expect(r.jpeg, isTrue);
      expect(r.exifPresent, isTrue);
      expect(r.gpsFound, isTrue);
      expect(r.gpsRemoved, isTrue);
      expect(r.toMeta(), {'exif_present': true, 'exif_gps_found': true, 'exif_gps_removed': true, 'xmp_present': false, 'xmp_gps_found': false, 'xmp_gps_removed': false});
      expect(b.length, orig.length);
      const tiffAt = 2 + 4 + 6; // SOI + APP1 marker/length + "Exif\0\0"
      final v = ByteData.sublistView(b, tiffAt);
      // IFD0: 3 entries, sorted, no 0x8825, the following entry moved up, next-IFD offset kept
      expect(v.getUint16(8, e), 3);
      expect([for (var i = 0; i < 3; i++) v.getUint16(10 + i * 12, e)], [0x010F, 0x0112, 0x9000]);
      expect(v.getUint16(10 + 12 + 8, e), 6); // orientation untouched
      expect(v.getUint32(10 + 36, e), 0xABCD);
      expect(b.sublist(tiffAt + 10 + 40, tiffAt + 10 + 52), List.filled(12, 0)); // freed slot
      // the GPS IFD and its latitude values are zero
      expect(b.sublist(tiffAt + 64, tiffAt + 64 + 2 + 24 + 4).every((x) => x == 0), isTrue);
      expect(b.sublist(tiffAt + 140, tiffAt + 164).every((x) => x == 0), isTrue);
      // Make and the image data are unchanged
      expect(String.fromCharCodes(b.sublist(tiffAt + 120, tiffAt + 125)), 'Chobo');
      expect(b.sublist(b.length - 11), orig.sublist(orig.length - 11));
      // idempotent: nothing left to remove
      final again = stripGpsExif(b);
      expect(again.exifPresent, isTrue);
      expect(again.gpsFound, isFalse);
    });
  }

  test('EXIF without GPS, no EXIF, not a JPEG', () {
    final noGps = syntheticJpeg(Endian.little, gps: false);
    final copy = Uint8List.fromList(noGps);
    final r = stripGpsExif(copy);
    expect([r.jpeg, r.exifPresent, r.gpsFound, r.gpsRemoved], [true, true, false, false]);
    expect(copy, noGps);
    final plain = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0, 4, 1, 2, 0xFF, 0xD9]);
    expect(stripGpsExif(plain).toMeta(), {
      'exif_present': false, 'exif_gps_found': false, 'exif_gps_removed': false,
      'xmp_present': false, 'xmp_gps_found': false, 'xmp_gps_removed': false,
    });
    expect(stripGpsExif(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47])).jpeg, isFalse);
  });

  test('XMP packet with GPS is blanked in place, without GPS left alone', () {
    Uint8List jpegWithXmp(String xml) {
      final payload = [...'http://ns.adobe.com/xap/1.0/\u0000'.codeUnits, ...xml.codeUnits];
      final len = payload.length + 2;
      return Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xE1, len >> 8, len & 255, ...payload,
        0xFF, 0xDA, 0, 4, 1, 2, 0xFF, 0xD9,
      ]);
    }

    const withGps = '<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/">'
        '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description '
        'xmlns:exif="http://ns.adobe.com/exif/1.0/" exif:GPSLatitude="35,40.5N" exif:GPSLongitude="139,45.2E"/>'
        '</rdf:RDF></x:xmpmeta><?xpacket end="w"?>';
    final a = jpegWithXmp(withGps);
    final before = a.length;
    final r = stripGpsExif(a);
    expect([r.xmpPresent, r.xmpGpsFound, r.xmpGpsRemoved], [true, true, true]);
    expect(a.length, before);
    final text = String.fromCharCodes(a);
    expect(text.contains('GPS'), isFalse);
    expect(text.contains('139,45'), isFalse);
    expect(text.contains('<x:xmpmeta xmlns:x="adobe:ns:meta/"/>'), isTrue);

    const noGps = '<?xpacket begin=""?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF/></x:xmpmeta><?xpacket end="w"?>';
    final b = jpegWithXmp(noGps);
    final copy = Uint8List.fromList(b);
    final r2 = stripGpsExif(b);
    expect([r2.xmpPresent, r2.xmpGpsFound, r2.xmpGpsRemoved], [true, false, false]);
    expect(b, copy);
  });
}
