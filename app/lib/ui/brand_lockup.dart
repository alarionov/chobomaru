// The launch picture's layout: Brand's mark with Brand.nameLarge and Brand.nameSmall under it, in a
// kLaunchMarkSize box (1 unit = 1 pt). Drawn only by the render tool (tool/splash/render_launch_mark_test.dart)
// and by test/ui/brand_test.dart, which checks the shipped picture is still what this draws; the app itself
// shows the rendered PNG (lib/ui/splash.dart), so iOS and Flutter show the same pixels.
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'splash.dart' show kLaunchMarkSize;

const _ink = Color(0xFF0E5E5A); // the icon's teal
const _inkSoft = Color(0xFF4A6F6B);

/// The font the names are set in (loaded by the caller; the build machine's Noto Sans JP).
const kLockupFont = 'NotoSansJP';

void _text(Canvas c, String text, double size, double weight, Color color, double top, double width, double spacing) {
  final b = ui.ParagraphBuilder(ui.ParagraphStyle(textAlign: TextAlign.center, maxLines: 1))
    ..pushStyle(ui.TextStyle(
        fontFamily: kLockupFont, fontSize: size, color: color, letterSpacing: spacing, height: 1.25, fontVariations: [ui.FontVariation('wght', weight)]))
    ..addText(text);
  final p = b.build()..layout(ui.ParagraphConstraints(width: width));
  c.drawParagraph(p, Offset(0, top));
}

/// Paints the lockup; [mark] is the mark at any resolution (the 3.0x asset), drawn at Brand.markSize.
void paintLockup(Canvas c, ui.Image mark) {
  final w = kLaunchMarkSize.width;
  final m = Brand.markSize;
  c.drawImageRect(mark, Rect.fromLTWH(0, 0, mark.width.toDouble(), mark.height.toDouble()), Rect.fromLTWH((w - m.width) / 2, 0, m.width, m.height),
      Paint()..filterQuality = FilterQuality.medium);
  _text(c, Brand.nameLarge, 28, 700, _ink, 146, w, 1.5);
  _text(c, Brand.nameSmall, 15, 500, _inkSoft, 190, w, 1);
}

/// The launch picture at [scale] (1, 2 or 3) from [mark].
Future<ui.Image> renderLockup(ui.Image mark, int scale) {
  final rec = ui.PictureRecorder();
  paintLockup(Canvas(rec)..scale(scale.toDouble()), mark);
  return rec.endRecording().toImage((kLaunchMarkSize.width * scale).round(), (kLaunchMarkSize.height * scale).round());
}

/// [path1x]'s Flutter variant for [scale] (2 -> dir/2.0x/name).
String assetVariant(String path1x, int scale) {
  if (scale == 1) return path1x;
  final i = path1x.lastIndexOf('/');
  return '${path1x.substring(0, i)}/$scale.0x${path1x.substring(i)}';
}
