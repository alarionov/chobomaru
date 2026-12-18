// Renders the launch picture (lib/ui/brand.dart is the one source):
//   flutter test tool/splash/render_launch_mark_test.dart --plain-name lockup
//       Brand's mark (assets/brand/ 3.0x, the tanuki head cut-out written by tool/icons/provisional_brand.py),
//       Brand.nameLarge and Brand.nameSmall (lib/ui/brand_lockup.dart) at @1x/@2x/@3x into
//       ios/Runner/Assets.xcassets/LaunchMark.imageset/ (the native launch screen) and assets/splash/ (the
//       same pixels for Flutter's first frame).
// The names are set in Noto Sans JP from the build machine (OFL; only the rendered pixels are kept).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chobomaru/ui/brand.dart';
import 'package:chobomaru/ui/brand_lockup.dart';
import 'package:chobomaru/ui/splash.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/golden.dart' show loadGoldenFonts;

Future<Uint8List> _png(ui.Image img) async => (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();

void main() {
  test('lockup', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadGoldenFonts();
    final bytes = File(assetVariant(Brand.markAsset, 3)).readAsBytesSync();
    final mark = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
    final ios = Directory('ios/Runner/Assets.xcassets/LaunchMark.imageset')..createSync(recursive: true);
    for (final scale in [1, 2, 3]) {
      final png = await _png(await renderLockup(mark, scale));
      File('${ios.path}/LaunchMark${scale == 1 ? '' : '@${scale}x'}.png').writeAsBytesSync(png);
      File(assetVariant(kLaunchMarkAsset, scale))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(png);
    }
  });
}
