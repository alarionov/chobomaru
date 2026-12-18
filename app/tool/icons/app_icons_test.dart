// Generates every app icon size from one of the OLD vector candidates (tool/icons/icon_art.dart; kept for
// reference, not shipped):
//   flutter test tool/icons/app_icons_test.dart            (CHOBO_ICON_ID, default a-ledger)
// Writes design/icons/AppIcon.appiconset/ (iOS asset catalog: Contents.json + 19 PNGs, RGB without
// alpha) and design/icons/android/mipmap-*/ic_launcher.png. It never writes into ios/ or android/: the
// shipped icon is the provisional Chobomaru (tanuki head) set, copied by tool/icons/provisional_brand.py
// and checked by test/ui/app_icon_test.dart.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'icon_art.dart';

/// PNG, 8-bit RGB (colour type 2), no alpha: the App Store refuses an alpha channel on the 1024 icon.
Uint8List encodeRgbPng(Uint8List rgba, int w, int h) {
  final raw = BytesBuilder();
  for (var y = 0; y < h; y++) {
    raw.addByte(0); // filter: none
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4;
      raw.add([rgba[i], rgba[i + 1], rgba[i + 2]]);
    }
  }
  Uint8List chunk(String type, List<int> data) {
    final t = ascii.encode(type);
    final b = BytesBuilder()
      ..add(_u32(data.length))
      ..add(t)
      ..add(data)
      ..add(_u32(_crc32([...t, ...data])));
    return b.toBytes();
  }

  final ihdr = BytesBuilder()
    ..add(_u32(w))
    ..add(_u32(h))
    ..add([8, 2, 0, 0, 0]);
  return (BytesBuilder()
        ..add([137, 80, 78, 71, 13, 10, 26, 10])
        ..add(chunk('IHDR', ihdr.toBytes()))
        ..add(chunk('IDAT', ZLibCodec(level: 9).encode(raw.toBytes())))
        ..add(chunk('IEND', const [])))
      .toBytes();
}

List<int> _u32(int v) => [(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];

final List<int> _crcTable = List.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 255] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

Future<Uint8List> _render(IconArt art, int px) async {
  final rec = ui.PictureRecorder();
  art.paint(ui.Canvas(rec), px.toDouble());
  final img = await rec.endRecording().toImage(px, px);
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return encodeRgbPng(data!.buffer.asUint8List(), px, px);
}

const _ios = [
  ('20x20', '2x', 'iphone'), ('20x20', '3x', 'iphone'), ('29x29', '1x', 'iphone'), ('29x29', '2x', 'iphone'),
  ('29x29', '3x', 'iphone'), ('40x40', '2x', 'iphone'), ('40x40', '3x', 'iphone'), ('60x60', '2x', 'iphone'),
  ('60x60', '3x', 'iphone'), ('20x20', '1x', 'ipad'), ('20x20', '2x', 'ipad'), ('29x29', '1x', 'ipad'),
  ('29x29', '2x', 'ipad'), ('40x40', '1x', 'ipad'), ('40x40', '2x', 'ipad'), ('76x76', '1x', 'ipad'),
  ('76x76', '2x', 'ipad'), ('83.5x83.5', '2x', 'ipad'), ('1024x1024', '1x', 'ios-marketing'),
];
const _android = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};

void main() {
  test('app icon set', () async {
    final id = Platform.environment['CHOBO_ICON_ID'] ?? 'a-ledger';
    final art = iconCandidates.firstWhere((a) => a.id == id);
    final dir = Directory('design/icons/AppIcon.appiconset')..createSync(recursive: true);
    final images = <Map<String, String>>[];
    final done = <String, Uint8List>{};
    for (final (size, scale, idiom) in _ios) {
      final px = (double.parse(size.split('x').first) * int.parse(scale[0])).round();
      final name = 'Icon-App-$size@$scale.png';
      final png = done[name] ??= await _render(art, px);
      File('${dir.path}/$name').writeAsBytesSync(png);
      images.add({'size': size, 'idiom': idiom, 'filename': name, 'scale': scale});
    }
    File('${dir.path}/Contents.json').writeAsStringSync(const JsonEncoder.withIndent('  ')
        .convert({'images': images, 'info': {'version': 1, 'author': 'xcode'}}));
    for (final e in _android.entries) {
      File('design/icons/android/mipmap-${e.key}/ic_launcher.png')..parent.createSync(recursive: true)..writeAsBytesSync(await _render(art, e.value));
    }
  });
}
