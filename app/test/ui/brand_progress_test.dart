// BrandProgress (lib/ui/brand_progress.dart): long = the mascot loop (<= 160 px, 128 by default), short = the
// drawn coin (16-32 px); Reduce Motion: the still / a static coin. And the loop asset itself: Flutter's own
// codec (the one iOS uses too) plays the animated WebP with its alpha.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:chobomaru/ui/brand.dart';
import 'package:chobomaru/ui/brand_progress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
  test('the loop is an animated WebP with alpha that Flutter\'s codec plays: 32 frames, transparent corner', () async {
    final codec = await ui.instantiateImageCodec(File(Brand.mascotLoopAsset).readAsBytesSync());
    expect(codec.frameCount, 32);
    expect(codec.repetitionCount, -1, reason: 'loops forever');
    var total = Duration.zero;
    for (var i = 0; i < codec.frameCount; i++) {
      final f = await codec.getNextFrame();
      expect((f.image.width, f.image.height), (256, 256));
      total += f.duration;
      if (i == 0 || i == 16) {
        final rgba = (await f.image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
        expect(rgba[3], 0, reason: 'frame $i: the top-left corner is transparent');
        expect(rgba[rgba.length - 1], 0, reason: 'frame $i: the bottom-right corner is transparent');
        expect(Iterable.generate(rgba.length ~/ 4, (p) => rgba[p * 4 + 3]).any((a) => a == 255), isTrue, reason: 'frame $i: the mascot is opaque');
      }
    }
    expect(total.inMilliseconds, inInclusiveRange(1250, 1420), reason: '~1.33 s per loop');
  });

  testWidgets('long: the loop asset at 128 by default; Reduce Motion: the still', (t) async {
    await t.pumpWidget(_host(const BrandProgress.long()));
    final loop = t.widget<Image>(find.byKey(const ValueKey('brand_progress_loop')));
    expect((loop.image as AssetImage).assetName, Brand.mascotLoopAsset);
    expect(t.getSize(find.byType(BrandProgress)), const Size(128, 128));
    expect(find.byKey(const ValueKey('brand_progress_still')), findsNothing);

    await t.pumpWidget(_host(const BrandProgress.long(size: 160), reduceMotion: true));
    final still = t.widget<Image>(find.byKey(const ValueKey('brand_progress_still')));
    expect((still.image as AssetImage).assetName, Brand.mascotAsset);
    expect(t.getSize(find.byType(BrandProgress)), const Size(160, 160));
    expect(find.byKey(const ValueKey('brand_progress_loop')), findsNothing);
  });

  test('sizes: long at most 160, short 16-32', () {
    for (final s in [161.0, 0.0]) {
      expect(() => BrandProgress.long(size: s), throwsAssertionError);
    }
    for (final s in [12.0, 40.0]) {
      expect(() => BrandProgress.short(size: s), throwsAssertionError);
    }
  });

  testWidgets('short: a coin that turns once a second; Reduce Motion: a static coin', (t) async {
    await t.pumpWidget(_host(const BrandProgress.short(size: 24)));
    expect(t.getSize(find.byType(BrandProgress)), const Size(24, 24));
    CoinPainter painter() => t.widget<CustomPaint>(find.byKey(const ValueKey('brand_progress_coin'))).painter! as CoinPainter;
    final a0 = painter().angle;
    await t.pump(const Duration(milliseconds: 250));
    expect(painter().angle - a0, closeTo(math.pi / 2, 0.05), reason: 'a quarter turn in 250 ms');
    await t.pump(const Duration(milliseconds: 750));
    expect(painter().angle, closeTo(a0, 0.05), reason: 'one turn per second');
    expect(find.byType(Image), findsNothing, reason: 'drawn, no asset');

    await t.pumpWidget(_host(const BrandProgress.short(), reduceMotion: true));
    expect(find.byKey(const ValueKey('brand_progress_coin_static')), findsOneWidget);
    expect(find.byKey(const ValueKey('brand_progress_coin')), findsNothing);
    expect(t.hasRunningAnimations, isFalse);
  });

  test('the coin squashes by |cos(angle)|: full face, edge-on, back', () async {
    Future<int> width(double angle) async {
      final rec = ui.PictureRecorder();
      CoinPainter(angle: angle).paint(Canvas(rec), const Size(64, 64));
      final img = await rec.endRecording().toImage(64, 64);
      final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      var w = 0;
      for (var x = 0; x < 64; x++) {
        if (rgba[(32 * 64 + x) * 4 + 3] > 0) w++;
      }
      return w;
    }

    final face = await width(0), side = await width(math.pi / 2), slant = await width(math.pi / 3), back = await width(math.pi);
    expect(face, greaterThan(55));
    expect(side, lessThan(8), reason: 'edge-on: a thin rim');
    expect(slant, closeTo(face / 2, 4));
    expect(back, closeTo(face, 2));
  });
}
