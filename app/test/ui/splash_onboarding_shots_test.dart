// Review shots of the splash and the introduction (not committed goldens; the test/support/golden.dart
// pattern): iPhone 6.3" (402 x 874 pt at 3x), the app's light theme, ja and en, real glyphs from the build
// machine's Noto Sans JP when present. Writes to CHOBO_GOLDEN_OUT (default build/goldens):
//   00-launchscreen-native.png  a host rendering of LaunchScreen.storyboard: its background colour and the
//                               LaunchMark@3x pixels, centred at the storyboard's kLaunchMarkSize
//   01-splash-{ja,en}.png       Flutter's first frame (SplashView), which must equal the native one
//   02..04-onboarding-*         the welcome (Brand's cut-out mascot), privacy, the model (documents delivery
//                               as in the store build: no Load from file button)
//   05-reading-{ja,en}.png      a long wait: reading a receipt on the Scan screen (BrandProgress.long, the
//                               loop's first frame)
//   20-newer-book-{ja,en}.png   a book made by a newer app: the store build's full-screen "update the app"
//                               (lib/app/shell.dart NewerBookPanel)
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'dart:async';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:chobomaru/ui/brand.dart';
import 'package:chobomaru/ui/splash.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../app/newer_book_test.dart' show NewerApp;
import '../screens/onboarding_test.dart' as onboarding;
import '../support/golden.dart';
import '../support/shell_fakes.dart';

const _phone = Size(402, 874);

Future<Uint8List> _capture(WidgetTester t, GlobalKey key, String name) async {
  late Uint8List rgba;
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 3);
    File('$goldenOut/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  });
  return rgba;
}

void _setPhone(WidgetTester t) {
  t.view.physicalSize = _phone * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  Directory(goldenOut).createSync(recursive: true);
}

void main() {
  // the release look: no DEBUG banner on the shots
  setUp(() => WidgetsApp.debugAllowBannerOverride = false);
  tearDown(() => WidgetsApp.debugAllowBannerOverride = true);
  testWidgets('splash: the native launch screen and Flutter\'s first frame are the same picture', (t) async {
    await loadGoldenFonts();
    _setPhone(t);
    final ui.Image mark = (await t.runAsync<ui.Image?>(() => loadLaunchMark(devicePixelRatio: 3)))!;
    final nativeBytes = File('ios/Runner/Assets.xcassets/LaunchMark.imageset/LaunchMark@3x.png').readAsBytesSync();
    final ui.Image native = (await t.runAsync(() async => (await (await ui.instantiateImageCodec(nativeBytes)).getNextFrame()).image))!;
    final sb = File('ios/Runner/Base.lproj/LaunchScreen.storyboard').readAsStringSync();
    final m = RegExp(r'<color key="backgroundColor" red="([\d.]+)" green="([\d.]+)" blue="([\d.]+)"').firstMatch(sb)!;
    final bg = Color.from(alpha: 1, red: double.parse(m[1]!), green: double.parse(m[2]!), blue: double.parse(m[3]!));

    // the storyboard: a view in its background colour, the image view centred at its constraints' size
    final k0 = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: k0,
      child: ColoredBox(color: bg, child: Center(child: RawImage(image: native, width: kLaunchMarkSize.width, height: kLaunchMarkSize.height, fit: BoxFit.fill))),
    ));
    final a = await _capture(t, k0, '00-launchscreen-native');

    for (final lang in ['ja', 'en']) {
      final k = GlobalKey();
      await t.pumpWidget(RepaintBoundary(key: k, child: ChoboMaterialApp(locale: Locale(lang), home: SplashView(image: mark))));
      await t.pump();
      final b = await _capture(t, k, '01-splash-$lang');
      // no jump: every pixel within 1 level (the colour's float round trip)
      var worst = 0;
      for (var i = 0; i < a.length; i++) {
        final d = (a[i] - b[i]).abs();
        if (d > worst) worst = d;
      }
      expect(worst, lessThanOrEqualTo(1), reason: 'native vs Flutter first frame ($lang)');
    }
  });

  for (final lang in ['ja', 'en']) {
    testWidgets('introduction screens ($lang)', (t) async {
      await loadGoldenFonts();
      _setPhone(t);
      final k = GlobalKey();
      await t.pumpWidget(RepaintBoundary(key: k, child: onboarding.gate(FakeApp(), locale: Locale(lang), onImport: (_) {}, developer: false)));
      await t.pumpAndSettle();
      for (final (i, name) in ['welcome', 'privacy', 'model'].indexed) {
        if (i > 0) {
          await t.tap(find.byKey(const ValueKey('onboarding_next')));
          await t.pumpAndSettle();
        }
        await t.runAsync(() async {
          if (i == 0) await precacheImage(Brand.mascot.image, k.currentContext!);
          await Future<void>.delayed(const Duration(milliseconds: 50)); // the image decode
        });
        await t.pumpAndSettle();
        if (i == 0) expect(find.byKey(const ValueKey('brand_mascot')), findsOneWidget);
        await _capture(t, k, '0${i + 2}-onboarding-${i + 1}-$name-$lang');
      }
    });

    testWidgets('a long wait: reading a receipt ($lang)', (t) async {
      await loadGoldenFonts();
      _setPhone(t);
      final f = FakeApp();
      final gate = Completer<void>();
      f.hold = gate.future;
      final k = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
          key: k,
          child: AppScope(
              services: f,
              child: ChoboMaterialApp(locale: Locale(lang), home: ScanScreen(scan: f, source: FakeImageSource(chosen: ['/p/receipt.jpg']))))));
      await t.tap(find.byKey(const ValueKey('pick')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('scan_reading_mascot')), findsOneWidget);
      // an animated image hands out its first frame on a frame callback: decode for real, then pump
      for (var i = 0; i < 3; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await t.pump(const Duration(milliseconds: 16));
      }
      await _capture(t, k, '05-reading-$lang');
      gate.complete();
      await t.pump(const Duration(seconds: 1));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a book made by a newer app ($lang)', (t) async {
      await loadGoldenFonts();
      _setPhone(t);
      final f = NewerApp();
      final k = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
          key: k,
          child: AppScope(
              services: f,
              child: ChoboMaterialApp(
                  locale: Locale(lang), home: HomePage(model: f, imageSource: FakeImageSource(), showChat: false, store: true)))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('newer_book_text')), findsOneWidget);
      await _capture(t, k, '20-newer-book-$lang');
      await t.pumpWidget(const SizedBox());
    });
  }
}
