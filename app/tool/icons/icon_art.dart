// Chobo app icon candidates, authored as vector paths (no fonts, no stock art). Coordinates are on a
// 1024 x 1024 canvas; the painters scale to any size. The full icon is full-bleed and square (iOS and
// Android mask the corners themselves); `foregroundOnly` draws the art without the background for the
// Android adaptive icon (keep it inside the central 66 % safe zone).
import 'dart:ui';

abstract class IconArt {
  String get id;
  Color get background;
  void paintArt(Canvas c);

  void paint(Canvas c, double size, {bool foregroundOnly = false}) {
    c.save();
    c.scale(size / 1024);
    if (!foregroundOnly) c.drawRect(const Rect.fromLTWH(0, 0, 1024, 1024), Paint()..color = background);
    paintArt(c);
    c.restore();
  }
}

Paint _fill(Color c) => Paint()..color = c..isAntiAlias = true;
Paint _stroke(Color c, double w) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..isAntiAlias = true;

/// Zigzag edge from (x0, y) to (x1, y), teeth pointing down (dir = 1) or up (dir = -1).
void _zigzag(Path p, double x0, double x1, double y, double tooth, double depth, int dir) {
  final n = ((x1 - x0) / tooth).round();
  final step = (x1 - x0) / n;
  for (var i = 0; i < n; i++) {
    p.lineTo(x0 + step * (i + 0.5), y + depth * dir);
    p.lineTo(x0 + step * (i + 1), y);
  }
}

/// A: a ledger page (ruled lines, red margin) whose bottom edge is torn like a receipt.
class LedgerArt extends IconArt {
  @override
  String get id => 'a-ledger';
  @override
  Color get background => const Color(0xFF0E5E5A);

  @override
  void paintArt(Canvas c) {
    const l = 262.0, r = 762.0, t = 212.0, b = 790.0;
    final shadow = Path()..addRRect(RRect.fromLTRBAndCorners(l + 18, t + 22, r + 18, b + 22, topLeft: const Radius.circular(36), topRight: const Radius.circular(36)));
    c.drawPath(shadow, _fill(const Color(0x33000000)));
    final page = Path()
      ..moveTo(l, t + 36)
      ..arcToPoint(const Offset(l + 36, t), radius: const Radius.circular(36))
      ..lineTo(r - 36, t)
      ..arcToPoint(const Offset(r, t + 36), radius: const Radius.circular(36))
      ..lineTo(r, b);
    // receipt tear along the bottom, right to left
    final n = 9, step = (r - l) / n;
    for (var i = 0; i < n; i++) {
      page.lineTo(r - step * (i + 0.5), b + 34);
      page.lineTo(r - step * (i + 1), b);
    }
    page.close();
    c.drawPath(page, _fill(const Color(0xFFFFFDF6)));
    // binding band
    c.drawRRect(RRect.fromLTRBAndCorners(l, t, r, t + 96, topLeft: const Radius.circular(36), topRight: const Radius.circular(36)), _fill(const Color(0xFFF2B33D)));
    // ruled lines and the margin
    for (var y = t + 176.0; y < b - 40; y += 92) {
      c.drawLine(Offset(l + 60, y), Offset(r - 60, y), _stroke(const Color(0xFF9CC9C4), 14));
    }
    c.drawLine(const Offset(l + 128, t + 120), const Offset(l + 128, b - 24), _stroke(const Color(0xFFE0604A), 12));
    // amounts column: short dark bars, right-aligned like figures
    for (var i = 0; i < 4; i++) {
      final y = t + 176.0 + 92 * i - 30;
      final w = [150.0, 96.0, 190.0, 120.0][i];
      c.drawLine(Offset(r - 72 - w, y), Offset(r - 72, y), _stroke(const Color(0xFF23413F), 26));
    }
  }
}

/// B: a receipt slip with a green check badge.
class ReceiptCheckArt extends IconArt {
  @override
  String get id => 'b-receipt-check';
  @override
  Color get background => const Color(0xFFF4EBDD);

  @override
  void paintArt(Canvas c) {
    const l = 292.0, r = 682.0, t = 178.0, b = 808.0;
    final slip = Path()..moveTo(l, t);
    _zigzag(slip, l, r, t, 65, -30, 1);
    slip.lineTo(r, b);
    final n = 6, step = (r - l) / n;
    for (var i = 0; i < n; i++) {
      slip.lineTo(r - step * (i + 0.5), b + 30);
      slip.lineTo(r - step * (i + 1), b);
    }
    slip.close();
    c.save();
    c.translate(14, 18);
    c.drawPath(slip, _fill(const Color(0x22000000)));
    c.restore();
    c.drawPath(slip, _fill(const Color(0xFFFFFFFF)));
    final ink = _stroke(const Color(0xFF3B3F47), 26);
    c.drawLine(const Offset(l + 70, t + 110), const Offset(r - 70, t + 110), _stroke(const Color(0xFF3B3F47), 34));
    for (var i = 0; i < 4; i++) {
      final y = t + 220.0 + 84 * i;
      c.drawLine(Offset(l + 70, y), Offset(l + 70 + [120.0, 90.0, 140.0, 100.0][i], y), _stroke(const Color(0xFFB4B8C0), 22));
      c.drawLine(Offset(r - 70 - [70.0, 90.0, 60.0, 80.0][i], y), Offset(r - 70, y), ink);
    }
    // check badge
    const cx = 676.0, cy = 690.0, rad = 172.0;
    c.drawCircle(const Offset(cx, cy), rad + 22, _fill(const Color(0xFFF4EBDD)));
    c.drawCircle(const Offset(cx, cy), rad, _fill(const Color(0xFF1E9E6A)));
    final tick = Path()
      ..moveTo(cx - 80, cy + 4)
      ..lineTo(cx - 22, cy + 64)
      ..lineTo(cx + 86, cy - 62);
    c.drawPath(tick, _stroke(const Color(0xFFFFFFFF), 46));
  }
}

/// C: the kanji 帳 (ledger) drawn as rounded strokes in a tile.
class KanjiArt extends IconArt {
  @override
  String get id => 'c-kanji-cho';
  @override
  Color get background => const Color(0xFF2A3A6B);

  @override
  void paintArt(Canvas c) {
    // white tile
    c.drawRRect(RRect.fromLTRBR(196, 196, 828, 828, const Radius.circular(120)), _fill(const Color(0xFFFFFCF3)));
    final ink = _stroke(const Color(0xFF2A3A6B), 40);
    // 巾 (left): two short sides, the top with its hook, the long centre stroke
    c.drawLine(const Offset(296, 400), const Offset(296, 600), ink);
    final top = Path()
      ..moveTo(296, 400)
      ..lineTo(418, 400)
      ..lineTo(418, 584)
      ..lineTo(398, 566);
    c.drawPath(top, ink);
    c.drawLine(const Offset(357, 300), const Offset(357, 730), ink);
    // 長 (right)
    c.drawLine(const Offset(500, 292), const Offset(500, 560), ink); // left vertical
    c.drawLine(const Offset(500, 300), const Offset(720, 300), ink); // three bars of the top part
    c.drawLine(const Offset(500, 384), const Offset(690, 384), ink);
    c.drawLine(const Offset(500, 466), const Offset(690, 466), ink);
    c.drawLine(const Offset(462, 556), const Offset(744, 556), ink); // long bar
    final leftFall = Path()
      ..moveTo(536, 560)
      ..quadraticBezierTo(530, 690, 470, 738);
    c.drawPath(leftFall, ink);
    final rightFall = Path()
      ..moveTo(580, 562)
      ..quadraticBezierTo(630, 690, 756, 732);
    c.drawPath(rightFall, ink);
  }
}

final List<IconArt> iconCandidates = [LedgerArt(), ReceiptCheckArt(), KanjiArt()];
