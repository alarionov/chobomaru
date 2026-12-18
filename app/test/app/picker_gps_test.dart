// Photo GPS on the picker path (iOS shows "Location Included" in the system photo picker). image_picker_ios
// 0.8.13+16 hands over JPEG (HEIC and other formats re-encoded to JPEG WITH the original metadata, GPS
// included) or PNG (re-encoded, metadata re-attached), so a picked file can carry GPS in EXIF, XMP and, for
// JPEG, in an embedded secondary image. Every copy the app stores must have none:
//   - the data-set original (`dataset/<scan>/original.*`) and the kept photo (`photos/<sha>.*`),
//   - for JPEG and PNG (cleaned), and for formats the app cannot clean (HEIC, WebP, GIF, …: not stored).
// The result is checked with a parser of its own (not the stripper): no GPS IFD pointer (0x8825) in any
// TIFF block, no "GPS" text (XMP), no latitude bytes. There is no separate file-import path for photos: the
// book export/import never carries photos (lib/data/exchange/chobo_zip.dart); the policy test
// test/policy/photo_gps_gate_test.dart pins that every image write goes through the gate.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/screens/scan/exif_gps.dart';
import 'package:flutter_test/flutter_test.dart';

import '../screens/scan/exif_gps_test.dart' show syntheticJpeg;
import '../support/shell_fakes.dart' show FakeImageSource;
import 'app_model_test.dart' show Dirs, FakeRuntime, model, receiptLines;

const _xmpNs = 'http://ns.adobe.com/xap/1.0/\u0000';
const _xmpGps = '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
    '<rdf:Description xmlns:exif="http://ns.adobe.com/exif/1.0/" exif:GPSLatitude="35,41.22N" exif:GPSLongitude="139,41.5E"/>'
    '</rdf:RDF></x:xmpmeta>';

/// The TIFF block of [syntheticJpeg] (IFD0 with a GPS pointer, GPS IFD with a latitude).
Uint8List gpsTiff(Endian e) {
  final j = syntheticJpeg(e);
  final len = (j[4] << 8) | j[5];
  return Uint8List.fromList(j.sublist(12, 4 + len)); // after FF D8, FF E1, length, Exif\0\0
}

/// What image_picker hands over for a photo with location: a JPEG with an Exif GPS IFD, an XMP packet with
/// GPS, and an embedded secondary image (MPF, e.g. a gain map) with its own GPS IFD after the first EOI.
Uint8List pickedJpeg() {
  final base = syntheticJpeg(Endian.big);
  final xmp = [..._xmpNs.codeUnits, ...utf8.encode(_xmpGps)];
  final len = xmp.length + 2;
  return Uint8List.fromList([
    0xFF, 0xD8, //
    0xFF, 0xE1, len >> 8, len & 0xFF, ...xmp,
    ...base.sublist(2),
    ...syntheticJpeg(Endian.little), // the secondary image
  ]);
}

List<int> _chunk(String type, List<int> data) {
  final body = [...ascii.encode(type), ...data];
  final n = ByteData(4)..setUint32(0, data.length);
  final c = ByteData(4)..setUint32(0, getCrc32(body));
  return [...n.buffer.asUint8List(), ...body, ...c.buffer.asUint8List()];
}

/// A 1x1 PNG with an eXIf chunk (GPS IFD), an iTXt XMP packet with GPS, and a zTXt raw EXIF profile.
Uint8List pickedPng() => Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
      ..._chunk('IHDR', [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0]),
      ..._chunk('eXIf', gpsTiff(Endian.big)),
      ..._chunk('iTXt', [...latin1.encode('XML:com.adobe.xmp'), 0, 0, 0, 0, 0, ...utf8.encode(_xmpGps)]),
      ..._chunk('zTXt', [...latin1.encode('Raw profile type exif'), 0, 0, ...zlib.encode(ascii.encode('exif 64 ${hex(gpsTiff(Endian.little))}'))]),
      ..._chunk('IDAT', zlib.encode([0, 0])),
      ..._chunk('IEND', []),
    ]);

String _slash(String p) => p.replaceAll(r'\', '/');

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// HEIC as it would arrive if a picker handed it over unchanged: an ISO-BMFF `ftyp` box, then an Exif item
/// with GPS.
Uint8List pickedHeic() => Uint8List.fromList([
      0, 0, 0, 0x18, ...ascii.encode('ftypheic'), 0, 0, 0, 0, ...ascii.encode('mif1heic'), //
      ...ascii.encode('Exif'), 0, 0, ...gpsTiff(Endian.big),
    ]);

// ---------------------------------------------------------------- an independent GPS finder

/// Everything that still names a location in [b]: GPS IFD pointers in any TIFF block (JPEG APP1, PNG eXIf,
/// anywhere), "GPS" text (XMP), the fixture's latitude bytes, and raw EXIF profiles in PNG text.
List<String> gpsLeft(Uint8List b) {
  final left = <String>[];
  final text = latin1.decode(b);
  if (text.contains('GPS')) left.add('GPS text');
  if (text.contains('Raw profile type')) left.add('raw EXIF profile');
  for (final m in RegExp('(II\\*\\x00|MM\\x00\\*)').allMatches(text)) {
    if (_tiffHasGpsPointer(b, m.start)) left.add('GPS IFD pointer at ${m.start}');
  }
  for (final e in [Endian.big, Endian.little]) {
    final lat = ByteData(12)
      ..setUint32(0, 35, e)
      ..setUint32(4, 1, e)
      ..setUint32(8, 41, e);
    if (_indexOf(b, lat.buffer.asUint8List()) >= 0) left.add('latitude (${e == Endian.big ? 'MM' : 'II'})');
  }
  return left;
}

bool _tiffHasGpsPointer(Uint8List b, int t) {
  final e = b[t] == 0x49 ? Endian.little : Endian.big;
  final v = ByteData.sublistView(b, t);
  if (v.lengthInBytes < 8) return false;
  final ifd0 = v.getUint32(4, e);
  if (ifd0 + 2 > v.lengthInBytes) return false;
  final n = v.getUint16(ifd0, e);
  for (var i = 0; i < n && ifd0 + 2 + i * 12 + 2 <= v.lengthInBytes; i++) {
    if (v.getUint16(ifd0 + 2 + i * 12, e) == 0x8825) return true;
  }
  return false;
}

int _indexOf(Uint8List b, Uint8List pat) {
  outer:
  for (var i = 0; i + pat.length <= b.length; i++) {
    for (var k = 0; k < pat.length; k++) {
      if (b[i + k] != pat[k]) continue outer;
    }
    return i;
  }
  return -1;
}

/// Every PNG chunk's CRC is right and IHDR, IDAT, IEND are there.
void expectValidPng(Uint8List b) {
  var p = 8;
  final types = <String>[];
  while (p + 12 <= b.length) {
    final len = ByteData.sublistView(b, p, p + 4).getUint32(0);
    final type = ascii.decode(b.sublist(p + 4, p + 8));
    expect(ByteData.sublistView(b, p + 8 + len, p + 12 + len).getUint32(0), getCrc32(b.sublist(p + 4, p + 8 + len)), reason: 'CRC of $type');
    types.add(type);
    p += 12 + len;
  }
  expect(p, b.length);
  expect(types, containsAllInOrder(['IHDR', 'IDAT', 'IEND']));
}

/// Every file under [root] that is an image (by signature).
List<File> storedImages(Directory root) => [
      for (final f in root.listSync(recursive: true).whereType<File>())
        if (imageFormatOf(f.readAsBytesSync().take(16).toList()) != 'other') f,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the fixtures do carry GPS (the finder sees it)', () {
    expect(gpsLeft(pickedJpeg()), containsAll(['GPS text', 'latitude (MM)', 'latitude (II)']));
    expect(gpsLeft(pickedJpeg()).where((s) => s.startsWith('GPS IFD')).length, 2, reason: 'main and secondary image');
    expect(gpsLeft(pickedPng()), containsAll(['GPS text', 'raw EXIF profile', 'latitude (MM)']));
    expect(gpsLeft(pickedHeic()), isNotEmpty);
    expectValidPng(pickedPng());
  });

  group('gpsFreeImage (the one gate)', () {
    test('JPEG: GPS IFD, XMP GPS and the secondary image\'s GPS IFD removed; length kept', () {
      final r = gpsFreeImage(pickedJpeg());
      expect(gpsLeft(r.bytes), isEmpty);
      expect(r.bytes.length, pickedJpeg().length);
      expect([r.result.gpsFound, r.result.gpsRemoved, r.result.xmpGpsFound, r.result.xmpGpsRemoved], [true, true, true, true]);
    });

    test('PNG: eXIf GPS IFD removed (CRC rewritten), GPS XMP and raw EXIF profile dropped, image kept', () {
      final r = gpsFreeImage(pickedPng());
      expect(gpsLeft(r.bytes), isEmpty);
      expectValidPng(r.bytes);
      expect([r.result.exifPresent, r.result.gpsFound, r.result.gpsRemoved, r.result.xmpGpsFound], [true, true, true, true]);
      // a PNG with no metadata comes out byte for byte
      final plain = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ..._chunk('IHDR', List.filled(13, 1)), ..._chunk('IEND', [])]);
      expect(gpsFreeImage(Uint8List.fromList(plain)).bytes, plain);
    });

    test('formats it cannot clean are refused: HEIC/HEIF, WebP, GIF, TIFF, unknown, a cut PNG', () {
      for (final b in [
        pickedHeic(),
        Uint8List.fromList([...ascii.encode('RIFF'), 0, 0, 0, 0, ...ascii.encode('WEBPVP8 ')]),
        Uint8List.fromList(ascii.encode('GIF89a......')),
        Uint8List.fromList([0x4D, 0x4D, 0, 0x2A, ...gpsTiff(Endian.big).sublist(4)]),
        Uint8List.fromList([1, 2, 3, 4]),
        Uint8List.fromList(pickedPng().sublist(0, 60)),
      ]) {
        expect(() => gpsFreeImage(b), throwsA(isA<UnsupportedPhotoFormat>()), reason: imageFormatOf(b));
      }
    });
  });

  group('picker and camera paths end to end (AppModel)', () {
    late Dirs d;
    late Directory tmp; // stands for the system temp folder image_picker writes into
    setUp(() {
      d = Dirs();
      tmp = Directory('${d.base.path}/tmp')..createSync();
    });
    tearDown(() {
      try {
        d.base.deleteSync(recursive: true);
      } catch (_) {}
    });

    /// [bytes] arrive through a fake source (library pick, or the camera with [camera]) as image_picker's
    /// temp file; the receipt is processed as the Scan tab does, then its photo kept as a save does.
    Future<({String picked, String? dir, String read, File? kept, List<String> queueDuringOcr})> arrive(Uint8List bytes, String ext,
        {bool camera = false, bool dataset = true}) async {
      d.modelFile();
      final picked = File('${tmp.path}/image_picker_0F1E2D3C-AB12$ext')..writeAsBytesSync(bytes);
      final source = camera ? FakeImageSource(shots: [picked.path]) : FakeImageSource(chosen: [picked.path]);
      String? read;
      var queue = <String>[];
      final m = model(d, FakeRuntime(), dataset: dataset, tempDirs: [tmp], ocr: (p, e) async {
        read = p;
        final q = File('${d.support.path}/pending-receipts.json'); // the store build's queue (resume after a kill)
        if (q.existsSync()) queue = [for (final x in jsonDecode(q.readAsStringSync()) as List) '$x'];
        return {'engine': e, 'lines': receiptLines};
      });
      await m.readSettings();
      await m.init();
      await m.ensureModelLoaded();
      final paths = camera ? await source.capture() : await source.choose();
      await m.processPaths(paths);
      final it = m.items.single;
      expect(it.status, 'accept', reason: 'the receipt is still read');
      final kept = await m.keepSavedPhoto(imagePath: it.imagePath, datasetDir: it.datasetDir, sha: 'ab' * 32);
      await m.photoWritesDone();
      return (picked: picked.path, dir: it.datasetDir, read: read!, kept: kept, queueDuringOcr: queue);
    }

    void expectNoGpsStored() {
      for (final f in [...storedImages(d.root), ...storedImages(tmp)]) {
        expect(gpsLeft(f.readAsBytesSync()), isEmpty, reason: f.path);
      }
    }

    for (final camera in [false, true]) {
      final via = camera ? 'camera' : 'library pick';
      test('$via, JPEG with GPS IFD + XMP GPS + secondary image: both stored copies clean; the picker file is deleted', () async {
        final r = await arrive(pickedJpeg(), '.jpg', camera: camera);
        expect(File(r.picked).existsSync(), isFalse, reason: 'deleted once the receipt is queued');
        expect(_slash(r.read), _slash('${r.dir}/original.jpg'), reason: 'OCR reads the GPS-free data-set copy (a resume reads it too)');
        expect(gpsLeft(File('${r.dir}/original.jpg').readAsBytesSync()), isEmpty);
        expect(r.kept, isNotNull);
        expect(gpsLeft(r.kept!.readAsBytesSync()), isEmpty);
        final meta = jsonDecode(File('${r.dir}/meta.json').readAsStringSync()) as Map;
        expect(meta['source_name'], 'image_picker_0F1E2D3C-AB12.jpg');
        expect([meta['exif_gps_found'], meta['exif_gps_removed'], meta['xmp_gps_found'], meta['xmp_gps_removed']], [true, true, true, true]);
        expectNoGpsStored();
      });

      test('$via, store build (no data set): read from a GPS-free working copy; the picker file is deleted; photo kept clean', () async {
        final r = await arrive(pickedJpeg(), '.jpg', camera: camera, dataset: false);
        expect(r.dir, isNull);
        expect(File(r.picked).existsSync(), isFalse);
        expect(_slash(r.read), startsWith(_slash('${tmp.path}/$kScanCopiesDir/scan-')));
        expect(gpsLeft(File(r.read).readAsBytesSync()), isEmpty);
        expect(r.queueDuringOcr, [r.read], reason: 'a resume after a kill reads the working copy, never the picker file');
        expect(gpsLeft(r.kept!.readAsBytesSync()), isEmpty);
        expectNoGpsStored();
      });
    }

    test('PNG with eXIf GPS + XMP GPS: both stored copies clean and valid; the picker file is deleted', () async {
      final r = await arrive(pickedPng(), '.png');
      expect(File(r.picked).existsSync(), isFalse);
      final original = File('${r.dir}/original.png').readAsBytesSync();
      expect(gpsLeft(original), isEmpty);
      expectValidPng(original);
      expect(gpsLeft(r.kept!.readAsBytesSync()), isEmpty);
      expectValidPng(r.kept!.readAsBytesSync());
    });

    test('HEIC with GPS (if a picker ever handed it over): read from the picker file, no copy stored anywhere', () async {
      final r = await arrive(pickedHeic(), '.heic');
      expect(r.dir, isNull, reason: 'no data-set folder for a photo whose GPS cannot be removed');
      expect(r.read, r.picked, reason: 'nothing clean to read instead: the picker file stays');
      expect(r.kept, isNull);
      expect(bookPhotoOf(d.root, 'ab' * 32), isNull);
      expect(storedImages(d.root), isEmpty);
    });
  });

  test('only image_picker files directly inside a temp folder count as the picker\'s', () {
    final base = Directory.systemTemp.createTempSync('pick');
    addTearDown(() => base.deleteSync(recursive: true));
    final t = Directory('${base.path}/tmp')..createSync();
    final other = Directory('${base.path}/Documents')..createSync();
    File f(Directory d, String n) => File('${d.path}/$n')..writeAsBytesSync([0xFF, 0xD8]);
    expect(isPickerTemp(f(t, 'image_picker_A.jpg').path, [t]), isTrue);
    expect(isPickerTemp(f(t, 'IMG_0001.jpg').path, [t]), isFalse, reason: 'not image_picker\'s');
    expect(isPickerTemp(f(other, 'image_picker_B.jpg').path, [t]), isFalse, reason: 'outside the temp folders');
    final sub = Directory('${t.path}/sub')..createSync();
    expect(isPickerTemp(f(sub, 'image_picker_C.jpg').path, [t]), isFalse, reason: 'only directly inside');
    expect(isPickerTemp('${t.path}/image_picker_missing.jpg', [t]), isFalse);
  });
}
