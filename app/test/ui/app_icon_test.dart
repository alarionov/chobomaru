// The shipped app icon is the provisional Chobomaru (tanuki head) set from
// design/brand/icon-provisional/ (copied by tool/icons/provisional_brand.py): every size iOS asks for is in
// Contents.json and maps to a PNG of the right pixel size, no PNG has an alpha channel (the App Store refuses
// one on the 1024), and the 1024 is byte-equal to the approved icon-1024.png. The Android launcher icons are
// the same art.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter_test/flutter_test.dart';

const _set = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';

/// md5 of design/brand/icon-provisional/icon-1024.png (the approved provisional icon, 2026-12-13).
const _icon1024Md5 = '5ed50169b3987dacb050a6ee6303c144';

/// The approved source on the build machine, when present: icon-1024.png in the folder CHOBO_BRAND_ICON_DIR names
/// (the design files are not in this repository).
final File? _source = [
  if ((Platform.environment['CHOBO_BRAND_ICON_DIR'] ?? '').isNotEmpty)
    '${Platform.environment['CHOBO_BRAND_ICON_DIR']}${Platform.pathSeparator}icon-1024.png',
]
    .map(File.new)
    .where((f) => f.existsSync())
    .firstOrNull;

/// (width, height, colour type, has a tRNS chunk) of a PNG.
(int, int, int, bool) _png(Uint8List b) {
  final d = ByteData.sublistView(b);
  expect(b.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
  var trns = false;
  for (var o = 8; o + 8 <= b.length;) {
    final len = d.getUint32(o);
    final type = ascii.decode(b.sublist(o + 4, o + 8));
    if (type == 'tRNS') trns = true;
    if (type == 'IEND') break;
    o += 12 + len;
  }
  return (d.getUint32(16), d.getUint32(20), b[25], trns);
}

void main() {
  test('Contents.json lists every iOS size, each mapped to a PNG of that pixel size without alpha', () {
    final images = (jsonDecode(File('$_set/Contents.json').readAsStringSync())['images'] as List).cast<Map<String, dynamic>>();
    final listed = {for (final i in images) '${i['idiom']} ${i['size']} ${i['scale']}'};
    const required = {
      'iphone 20x20 2x', 'iphone 20x20 3x', 'iphone 29x29 2x', 'iphone 29x29 3x', 'iphone 40x40 2x', 'iphone 40x40 3x',
      'iphone 60x60 2x', 'iphone 60x60 3x', 'ipad 20x20 1x', 'ipad 20x20 2x', 'ipad 29x29 1x', 'ipad 29x29 2x',
      'ipad 40x40 1x', 'ipad 40x40 2x', 'ipad 76x76 1x', 'ipad 76x76 2x', 'ipad 83.5x83.5 2x', 'ios-marketing 1024x1024 1x',
    };
    expect(listed.containsAll(required), isTrue, reason: 'missing: ${required.difference(listed)}');
    for (final i in images) {
      final px = (double.parse((i['size'] as String).split('x').first) * int.parse((i['scale'] as String)[0])).round();
      final f = File('$_set/${i['filename']}');
      expect(f.existsSync(), isTrue, reason: f.path);
      final (w, h, colourType, trns) = _png(f.readAsBytesSync());
      expect((w, h), (px, px), reason: f.path);
      expect(colourType, 2, reason: '${f.path}: 8-bit RGB, no alpha');
      expect(trns, isFalse, reason: '${f.path}: no transparency chunk');
    }
    final onDisk = Directory(_set).listSync().map((e) => e.uri.pathSegments.last).where((n) => n.endsWith('.png')).toSet();
    expect(onDisk, images.map((i) => i['filename']).toSet(), reason: 'no PNG outside Contents.json');
  });

  test('the shipped 1024 icon is the approved provisional icon-1024.png, byte for byte', () {
    final shipped = File('$_set/Icon-App-1024x1024@1x.png').readAsBytesSync();
    expect(md5.convert(shipped).toString(), _icon1024Md5, reason: 'run tool/icons/provisional_brand.py');
    if (_source case final src?) expect(shipped, src.readAsBytesSync(), reason: src.path);
  });

  test('the Android launcher icons are the same art, RGB, at every density', () {
    for (final (density, px) in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)]) {
      final f = File('android/app/src/main/res/mipmap-$density/ic_launcher.png');
      final (w, h, colourType, _) = _png(f.readAsBytesSync());
      expect((w, h, colourType), (px, px, 2), reason: f.path);
    }
  });
}
