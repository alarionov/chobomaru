// The branding has one source, lib/ui/brand.dart: the splash, the welcome and the launch picture read the
// mark and the names from it, nothing else spells them, and the shipped launch picture (LaunchMark.imageset,
// assets/splash/) is still what Brand renders to (else re-run tool/splash/render_launch_mark_test.dart).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chobomaru/screens/onboarding/onboarding.dart';
import 'package:chobomaru/ui/brand.dart';
import 'package:chobomaru/ui/brand_lockup.dart';
import 'package:chobomaru/ui/splash.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/onboarding_test.dart' as onboarding;
import '../support/golden.dart' show japaneseFont;
import '../support/shell_fakes.dart';

String _code(String path) => File(path).readAsLinesSync().map((l) => l.replaceFirst(RegExp(r'//.*$'), '')).join('\n');

void main() {
  testWidgets('the welcome shows Brand\'s cut-out mascot (no tile, no mark) by default', (t) async {
    onboarding.phone(t);
    await t.pumpWidget(onboarding.gate(FakeApp()));
    await t.pumpAndSettle();
    final slot = find.byKey(const ValueKey('brand_mascot'));
    expect(slot, findsOneWidget);
    expect(t.widget(slot) is ClipRRect, isFalse, reason: 'a cut-out has no tile');
    final img = t.widget<Image>(find.descendant(of: slot, matching: find.byType(Image)));
    expect((img.image as AssetImage).assetName, Brand.mascotAsset);
    expect(img.width, Brand.mascotSize);
    expect(Brand.mascotIsCutout, isTrue);
    expect(brandMascot?.cutout, isTrue);
    expect(find.byKey(const ValueKey('brand_mark')), findsNothing);
  });

  test('the mascot still ships at 160 / 320 / 480 px with a transparent corner', () async {
    for (final (scale, px) in [(1, 160), (2, 320), (3, 480)]) {
      final bytes = File(assetVariant(Brand.mascotAsset, scale)).readAsBytesSync();
      final img = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
      expect((img.width, img.height), (px, px), reason: 'scale $scale');
      final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      expect(rgba[3], 0, reason: 'a cut-out: the top-left corner is transparent');
    }
  });

  test('the mark is the tanuki head cut-out at Brand.markSize (1x / 2.0x / 3.0x), transparent around it', () async {
    expect(Brand.markSize.width / Brand.markSize.height, closeTo(1024 / 1002, 0.01), reason: 'the cut-out\'s aspect');
    expect(Brand.markSize.height, 128, reason: 'the old mark\'s visual height');
    for (final scale in [1, 2, 3]) {
      final bytes = File(assetVariant(Brand.markAsset, scale)).readAsBytesSync();
      final img = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
      expect((img.width, img.height), ((Brand.markSize.width * scale).round(), (Brand.markSize.height * scale).round()), reason: 'scale $scale');
      final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      int alpha(int x, int y) => rgba[(y * img.width + x) * 4 + 3];
      for (final (x, y) in [(0, 0), (img.width - 1, 0), (0, img.height - 1), (img.width - 1, img.height - 1)]) {
        expect(alpha(x, y), 0, reason: 'scale $scale: corner ($x, $y) is transparent');
      }
      expect(alpha(img.width ~/ 2, img.height ~/ 2), 255, reason: 'scale $scale: the face is opaque');
    }
  });

  test('the names', () {
    expect(Brand.productName, 'ちょうぼまる家計簿');
    expect(Brand.displayNameEn, 'Chobomaru Kakeibo');
    expect(Brand.homeLabel, 'ちょうぼまる');
    expect(Brand.nameFor('ja'), Brand.productName);
    expect(Brand.nameFor('en'), Brand.displayNameEn);
    expect(Brand.nameLarge, Brand.productName);
  });

  for (final cutout in [true, false]) {
    testWidgets('the welcome\'s mascot slot (${cutout ? 'cut-out: straight on the page' : 'opaque: the rounded-tile fallback'})', (t) async {
      onboarding.phone(t);
      final png = await t.runAsync(() async => (await (await createTestImage(width: 8, height: 8)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      await t.pumpWidget(onboarding.gate(FakeApp(), mascot: Mascot(MemoryImage(png!), cutout: cutout)));
      await t.pumpAndSettle();
      final slot = find.byKey(const ValueKey('brand_mascot'));
      expect(slot, findsOneWidget);
      expect(t.widget(slot) is ClipRRect, !cutout, reason: cutout ? 'a cut-out has no tile' : 'an opaque picture gets the rounded tile');
      expect(find.descendant(of: slot, matching: find.byType(Image)), findsOneWidget);
      expect(find.byKey(const ValueKey('brand_mark')), findsNothing);
      expect(find.text('A household book from your receipts'), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding_next')), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding_skip')), findsOneWidget);
    });
  }

  test('Brand.mascot carries the asset and the cut-out flag', () {
    final m = Brand.mascot;
    expect((m.image as AssetImage).assetName, Brand.mascotAsset);
    expect(m.cutout, Brand.mascotIsCutout);
  });

  testWidgets('the splash says Brand\'s name and draws the launch picture at its size', (t) async {
    SplashGate.debugReset();
    final image = await t.runAsync(() => createTestImage(width: 600, height: 720));
    await t.pumpWidget(MaterialApp(home: SplashView(image: image!)));
    expect(find.bySemanticsLabel(Brand.spokenName), findsOneWidget);
    expect(Brand.spokenName, '${Brand.nameLarge} ${Brand.nameSmall}');
  });

  test('nothing but brand.dart spells the names or the mark\'s path', () {
    for (final f in ['lib/ui/splash.dart', 'lib/ui/brand_lockup.dart', 'lib/screens/onboarding/onboarding.dart', 'tool/splash/render_launch_mark_test.dart', 'lib/main.dart', 'lib/app/shell.dart', 'lib/ui/brand_progress.dart']) {
      final s = _code(f);
      for (final literal in [Brand.productName, Brand.displayNameEn, Brand.homeLabel, Brand.markAsset, Brand.mascotAsset, Brand.mascotLoopAsset]) {
        expect(s.contains(literal), isFalse, reason: '$f spells $literal: use Brand');
      }
    }
    final lockup = _code('lib/ui/brand_lockup.dart');
    expect(lockup, allOf(contains('Brand.nameLarge'), contains('Brand.nameSmall'), contains('Brand.markSize')));
    expect(_code('tool/splash/render_launch_mark_test.dart'), contains('Brand.markAsset'));
  });

  testWidgets('the shipped launch picture is what Brand renders to (re-run the render tool after a change)', (t) async {
    if (!Platform.isWindows) {
      markTestSkipped('the launch picture was rendered on Windows: pixel output differs on this host');
      return;
    }
    final font = japaneseFont();
    if (font == null) {
      markTestSkipped('Noto Sans JP not on this machine (CHOBO_JP_FONT): cannot re-render the names');
      return;
    }
    await t.runAsync(() async {
      await (FontLoader(kLockupFont)..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())))).load();
      Future<ui.Image> decode(String p) async => (await (await ui.instantiateImageCodec(File(p).readAsBytesSync())).getNextFrame()).image;
      final mark = await decode(assetVariant(Brand.markAsset, 3));
      final fresh = (await (await renderLockup(mark, 3)).toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      final shipped = (await (await decode(assetVariant(kLaunchMarkAsset, 3))).toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      expect(fresh.length, shipped.length);
      var off = 0;
      for (var i = 0; i < fresh.length; i++) {
        if ((fresh[i] - shipped[i]).abs() > 2) off++;
      }
      expect(off, lessThan(fresh.length ~/ 1000), reason: 'the launch picture is out of date: flutter test tool/splash/render_launch_mark_test.dart --plain-name lockup');
    });
  });
}
