// The app's branding in ONE place: the product name (ja and en), the home-screen label, the mark image,
// the mascot still and its loop. The splash (lib/ui/splash.dart), the introduction's welcome
// (lib/screens/onboarding/onboarding.dart), BrandProgress (lib/ui/brand_progress.dart), the app title and
// every sentence that names the app (an `{app}` placeholder filled from [Brand.nameOf]) read them from here.
// The launch-picture render tool (tool/splash/render_launch_mark_test.dart) bakes the names and the mark
// into LaunchMark.imageset and assets/splash/.
//
// test/policy/brand_name_test.dart fails when another file in lib/ or an l10n fragment spells the product
// name; internal ids (bundle id, .chobo.zip, folders, keys, Dart names, log tags) are not the product name.
// The iOS home-screen label (CFBundleDisplayName in ios/Runner/Info.plist) is [Brand.homeLabel]; the same
// test checks the two agree.
//
// To rebrand: change the strings, or replace assets/brand/mark.png (+ 2.0x/, 3.0x/: the mark at
// [Brand.markSize] pt, transparent; tool/icons/provisional_brand.py writes them from the head cut-out), then
// re-run the render tool (its "lockup" test). test/ui/brand_test.dart fails while the rendered launch picture
// is out of date.
import 'package:material_ui/material_ui.dart';

abstract final class Brand {
  /// The product name (the store name; the Japanese name is the brand).
  static const String productName = 'ちょうぼまる家計簿';

  /// The product name in English text.
  static const String displayNameEn = 'Chobomaru Kakeibo';

  /// The label under the icon on the home screen (CFBundleDisplayName), the same in every language.
  static const String homeLabel = 'ちょうぼまる';

  /// The product name for a language code ('ja…' -> [productName], otherwise [displayNameEn]): the app
  /// title and the `{app}` placeholder of every sentence that names the app.
  static String nameFor(String languageCode) => languageCode.startsWith('ja') ? productName : displayNameEn;

  /// [nameFor] the context's locale.
  static String nameOf(BuildContext context) => nameFor(Localizations.maybeLocaleOf(context)?.languageCode ?? 'en');

  /// The name, large under the mark in the launch picture (the same picture in every language).
  static const String nameLarge = productName;

  /// The name, small under [nameLarge].
  static const String nameSmall = displayNameEn;

  /// The mark (1x path; Flutter picks 2.0x/ or 3.0x/ beside it): the provisional Chobomaru (tanuki head)
  /// cut-out, transparent, downscaled from the approved design/brand/icon-provisional/head-cutout-1024.png by
  /// tool/icons/provisional_brand.py. The same head as the app icon, without its teal background.
  static const String markAsset = 'assets/brand/mark.png';

  /// The mark's size in points at 1x (also its size in the launch picture): the cut-out's 1024:1002 aspect
  /// (about 1.02:1) at the old ledger mark's 128 pt height.
  static const Size markSize = Size(131, 128);

  /// The mascot still (1x 160 px; 2.0x/ 320, 3.0x/ 480 beside it), downscaled from the design's
  /// still-1024.png: the welcome, and BrandProgress.long under Reduce Motion.
  static const String mascotAsset = 'assets/brand/mascot.png';

  /// The still's size in logical px (its 1x pixels).
  static const double mascotSize = 160;

  /// [mascotAsset] is a cut-out (transparent background): drawn straight on the page. False: an opaque
  /// picture, shown in a rounded tile as a fallback.
  static const bool mascotIsCutout = true;

  /// The mascot's loop (animated WebP with alpha, 256 px canvas, 32 frames at 24 fps, seamless; the
  /// design's loop-256.webp): BrandProgress.long. test/ui/brand_progress_test.dart checks Flutter's codec
  /// plays it (frame count, transparent corner).
  static const String mascotLoopAsset = 'assets/brand/mascot_loop.webp';

  /// Brand's mascot (the still, cut-out).
  static Mascot get mascot => Mascot(const AssetImage(mascotAsset), cutout: mascotIsCutout);

  /// What a screen reader says for the splash.
  static const String spokenName = '$nameLarge $nameSmall';
}

/// The mark alone.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.height = 112});
  final double height;
  @override
  Widget build(BuildContext context) => Image.asset(Brand.markAsset,
      key: const ValueKey('brand_mark'), height: height, width: height * Brand.markSize.width / Brand.markSize.height, excludeFromSemantics: true);
}

/// A mascot picture and whether it is a cut-out (has a transparent background).
class Mascot {
  const Mascot(this.image, {required this.cutout});
  final ImageProvider image;
  final bool cutout;
}

/// The mascot: a cut-out straight on the page; an opaque picture in a rounded tile (the fallback).
class BrandMascot extends StatelessWidget {
  const BrandMascot({super.key, required this.mascot, this.size = Brand.mascotSize});
  final Mascot mascot;
  final double size;
  @override
  Widget build(BuildContext context) {
    final img = Image(image: mascot.image, width: size, height: size, fit: mascot.cutout ? BoxFit.contain : BoxFit.cover, excludeFromSemantics: true);
    return mascot.cutout
        ? KeyedSubtree(key: const ValueKey('brand_mascot'), child: img)
        : ClipRRect(key: const ValueKey('brand_mascot'), borderRadius: BorderRadius.circular(size * 0.14), child: img);
  }
}
