// BrandProgress: the app's one progress indicator (no raw CircularProgressIndicator elsewhere;
// test/policy/brand_progress_policy_test.dart).
//
// Which one:
//   - an expected wait over about 2 s with nothing else to look at -> BrandProgress.long: the mascot's
//     loop (Brand.mascotLoopAsset), at most 160 logical px, 128 by default. Reading a receipt, loading the
//     model, an import in progress.
//   - inline, or under about 2 s -> BrandProgress.short: a spinning gold coin with a star, 16-32 px, drawn
//     (no asset). Buttons, list rows, small bars.
// The mascot (long, or its still) never shows on Book rows, Summary tables or small inline spinners
// (test/policy/brand_progress_policy_test.dart).
//
// Reduce Motion (MediaQuery.disableAnimations): long shows the mascot's still (Brand.mascotAsset), short a
// static coin.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'brand.dart';

enum _Kind { long, short }

class BrandProgress extends StatelessWidget {
  /// The mascot's loop, for a long wait with nothing else to look at. [size] at most 160.
  const BrandProgress.long({super.key, this.size = 128, this.semanticsLabel})
      : _kind = _Kind.long,
        assert(size > 0 && size <= 160);

  /// The spinning coin, inline or for a short wait. [size] 16-32.
  const BrandProgress.short({super.key, this.size = 20, this.semanticsLabel})
      : _kind = _Kind.short,
        assert(size >= 16 && size <= 32);

  final _Kind _kind;
  final double size;

  /// What a screen reader says (else nothing more than "in progress" from the parent's text).
  final String? semanticsLabel;

  bool get isLong => _kind == _Kind.long;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final Widget child = switch ((_kind, still)) {
      (_Kind.long, false) => Image.asset(Brand.mascotLoopAsset,
          key: const ValueKey('brand_progress_loop'), width: size, height: size, fit: BoxFit.contain, gaplessPlayback: true, excludeFromSemantics: true),
      (_Kind.long, true) => Image.asset(Brand.mascotAsset,
          key: const ValueKey('brand_progress_still'), width: size, height: size, fit: BoxFit.contain, excludeFromSemantics: true),
      (_Kind.short, false) => _SpinningCoin(size: size),
      (_Kind.short, true) => CustomPaint(key: const ValueKey('brand_progress_coin_static'), size: Size.square(size), painter: const CoinPainter(angle: 0)),
    };
    return Semantics(label: semanticsLabel, container: semanticsLabel != null, child: SizedBox.square(dimension: size, child: child));
  }
}

/// One turn of the coin takes this long.
const Duration kCoinTurn = Duration(seconds: 1);

class _SpinningCoin extends StatefulWidget {
  const _SpinningCoin({required this.size});
  final double size;
  @override
  State<_SpinningCoin> createState() => _SpinningCoinState();
}

class _SpinningCoinState extends State<_SpinningCoin> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: kCoinTurn)..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) =>
            CustomPaint(key: const ValueKey('brand_progress_coin'), size: Size.square(widget.size), painter: CoinPainter(angle: _c.value * 2 * math.pi)),
      );
}

/// A gold coin with a star, turned [angle] radians about its vertical axis: its width is squashed by
/// |cos(angle)| (edge-on at a quarter turn, where a thin rim still shows).
class CoinPainter extends CustomPainter {
  const CoinPainter({required this.angle});
  final double angle;

  static const _gold = Color(0xFFF2B630);
  static const _goldDark = Color(0xFFC98A12);
  static const _goldLight = Color(0xFFFFD96A);
  static const _star = Color(0xFFFFF4C2);

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final squash = math.max(math.cos(angle).abs(), 0.08);
    final back = math.cos(angle) < 0; // the far side: the star mirrored, slightly darker
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(squash, 1);
    final disc = Rect.fromCircle(center: Offset.zero, radius: r * 0.94);
    canvas.drawOval(disc, Paint()..color = _goldDark);
    canvas.drawOval(
        disc.deflate(r * 0.1),
        Paint()
          ..shader = RadialGradient(colors: [_goldLight, back ? _goldDark : _gold], center: const Alignment(-0.3, -0.4)).createShader(disc));
    final star = Path();
    final outer = r * 0.5, inner = r * 0.21;
    for (var i = 0; i < 10; i++) {
      final a = -math.pi / 2 + i * math.pi / 5;
      final d = i.isEven ? outer : inner;
      final p = Offset(math.cos(a) * d, math.sin(a) * d + r * 0.03);
      i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
    }
    star.close();
    canvas
      ..drawPath(star, Paint()..color = back ? _gold : _star)
      ..restore();
  }

  @override
  bool shouldRepaint(CoinPainter old) => old.angle != angle;
}
