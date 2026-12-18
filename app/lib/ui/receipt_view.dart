// ReceiptView: the receipt as the app read it, the primary receipt view (owner rulings 2026-12-12). A
// receipt-shaped canvas draws every OCR line's text at its box (poly when present, else box, in the
// original image's pixels), so it works without the photo; "Drawn from the read text, not the photo" is
// always shown on it. When the photo is kept, a "Read text" / "Photo" toggle switches to the photo (side by
// side on wide screens) with the same highlight boxes at the same spots (one image-pixel coordinate
// mapping for both), so what was printed can be compared with what was read. No photo: no photo control.
//
// Lines and the review list select each other through one [ReceiptSelection]: a tap on a drawn line
// selects its item or field (the screen scrolls there and focuses it); a selected item highlights its
// lines (price filled, name outlined, a legend under the canvas). Questionable lines (core item_suspects)
// are styled where they sit, removed items are struck through, the total / date / shop lines labelled.
//
// Hard cases: a rotated or tilted line is drawn along its box (the poly's top edge gives the angle); a
// long line is scaled down to fit the box width, then cut with an ellipsis at the minimum size; overlapping
// boxes are drawn in line order with the highlighted ones last and backed by paper; a tiny box keeps the
// minimum readable size ([kMinLineFontPx]) and its full text shows under the canvas when tapped.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

/// The smallest text the drawing uses, in logical pixels on screen.
const double kMinLineFontPx = 8;

/// One OCR line: its index (the index the core's sources use: the text lines in OCR order), its text and
/// its corners in image pixels (top-left, top-right, bottom-right, bottom-left).
class ReceiptLine {
  const ReceiptLine(this.index, this.text, this.quad, {this.row});
  final int index;
  final String text;
  final List<Offset> quad;
  final int? row;

  Offset get origin => quad[0];
  double get angle => math.atan2(quad[1].dy - quad[0].dy, quad[1].dx - quad[0].dx);
  double get width => (quad[1] - quad[0]).distance;

  /// The height across the text direction (distance of the bottom-left corner from the top edge).
  double get height {
    final w = width;
    if (w == 0) return (quad[3] - quad[0]).distance;
    final d = quad[1] - quad[0], e = quad[3] - quad[0];
    return ((d.dx * e.dy - d.dy * e.dx) / w).abs();
  }

  Rect get bounds {
    final xs = quad.map((p) => p.dx), ys = quad.map((p) => p.dy);
    return Rect.fromLTRB(xs.reduce(math.min), ys.reduce(math.min), xs.reduce(math.max), ys.reduce(math.max));
  }

  /// [p] (image pixels) inside the quad grown by [slop] across and along.
  bool contains(Offset p, double slop) {
    final a = angle, c = math.cos(-a), s = math.sin(-a);
    final v = p - origin;
    final x = v.dx * c - v.dy * s, y = v.dx * s + v.dy * c;
    return x >= -slop && x <= width + slop && y >= -slop && y <= math.max(height, 1) + slop;
  }
}

/// The lines and the original image size of one receipt's OCR reading.
class ReceiptLayout {
  const ReceiptLayout(this.imageSize, this.lines);

  /// From an OCR json (`image_size: [w, h]`, `lines: [{text, box: [x0,y0,x1,y1], poly: [[x,y]x4], row}]`).
  /// Line indexes count only the lines with text, as the core's sources do (receipt_save.dart ocrBoxLines).
  /// No image size: the lines' extent. Null when nothing usable was read.
  static ReceiptLayout? fromOcr(Map<String, Object?>? ocr) {
    if (ocr == null) return null;
    final lines = <ReceiptLine>[];
    var i = 0;
    for (final l in (ocr['lines'] as List?) ?? const []) {
      if (l is! Map || l['text'] is! String) continue;
      final q = _quadOf(l['poly']) ?? _boxQuad(l['box']);
      if (q != null) lines.add(ReceiptLine(i, l['text'] as String, q, row: l['row'] is int ? l['row'] as int : null));
      i++;
    }
    Size? size = _size(ocr['image_size']) ?? _size((ocr['detail'] as Map?)?['image_size']);
    if (size == null) {
      if (lines.isEmpty) return null;
      final r = lines.map((l) => l.bounds).reduce((a, b) => a.expandToInclude(b));
      size = Size(r.right + r.left, r.bottom + r.top);
    }
    return ReceiptLayout(size, lines);
  }

  /// From the book's artifact (core `artifacts` op, schema v6): its `lines` (indexes as stored, which are the
  /// OCR text lines in order) and `image_w` / `image_h`. Null when it has no lines with boxes.
  static ReceiptLayout? fromArtifact(Map<String, Object?>? a) {
    if (a == null) return null;
    final w = a['image_w'], h = a['image_h'];
    return fromOcr({'image_size': [w, h], 'lines': a['lines']});
  }

  final Size imageSize;
  final List<ReceiptLine> lines;

  ReceiptLine? line(int index) {
    for (final l in lines) {
      if (l.index == index) return l;
    }
    return null;
  }

  static Size? _size(Object? v) =>
      v is List && v.length >= 2 && v[0] is num && v[1] is num && (v[0] as num) > 0 && (v[1] as num) > 0
          ? Size((v[0] as num).toDouble(), (v[1] as num).toDouble())
          : null;

  static List<Offset>? _quadOf(Object? v) {
    if (v is! List || v.length != 4) return null;
    final out = <Offset>[];
    for (final p in v) {
      if (p is! List || p.length < 2 || p[0] is! num || p[1] is! num) return null;
      out.add(Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()));
    }
    return out;
  }

  static List<Offset>? _boxQuad(Object? v) {
    if (v is! List || v.length < 4 || v.take(4).any((x) => x is! num)) return null;
    final b = [for (final x in v.take(4)) (x as num).toDouble()];
    return [Offset(b[0], b[1]), Offset(b[2], b[1]), Offset(b[2], b[3]), Offset(b[0], b[3])];
  }
}

/// Where one item was read (the core's item_suspects `source`), and how the review list has it.
class ItemSource {
  const ItemSource({this.amount = const [], this.name = const [], this.marked = false, this.removed = false});
  final List<int> amount, name;
  final bool marked, removed;
}

/// The receipt fields whose source lines are labelled.
enum ReceiptField { total, date, shop }

/// A selection: an item of the review list (its position there) or a field.
@immutable
class ReceiptTarget {
  const ReceiptTarget.item(int this.item) : field = null;
  const ReceiptTarget.field(ReceiptField this.field) : item = null;
  final int? item;
  final ReceiptField? field;
  @override
  bool operator ==(Object other) => other is ReceiptTarget && other.item == item && other.field == field;
  @override
  int get hashCode => Object.hash(item, field);
  @override
  String toString() => item != null ? 'item $item' : 'field ${field!.name}';
}

/// What the receipt says about its lines: per item (keyed by the review list position) and per field.
class ReceiptMarks {
  const ReceiptMarks({this.items = const {}, this.fields = const {}, this.removed = const []});

  /// From the book's artifact: each item's `price_lines` / `name_lines` (keyed by its `idx`; an item with
  /// `removed` set is drawn struck through) and the `sources` of total, shop and date.
  factory ReceiptMarks.fromArtifact(Map<String, Object?> a) {
    List<int> ints(Object? v) => [for (final x in (v is List ? v : const [])) if (x is num) x.toInt()];
    final items = <int, ItemSource>{}, removed = <ItemSource>[];
    for (final i in (a['items'] as List? ?? const [])) {
      if (i is! Map || i['idx'] is! num) continue;
      final s = ItemSource(amount: ints(i['price_lines']), name: ints(i['name_lines']), removed: i['removed'] != null);
      i['removed'] != null ? removed.add(s) : items[(i['idx'] as num).toInt()] = s;
    }
    final src = (a['sources'] as Map?) ?? const {};
    return ReceiptMarks(items: items, removed: removed, fields: {
      for (final f in ReceiptField.values)
        if (ints(src[f.name]).isNotEmpty) f: ints(src[f.name]),
    });
  }
  final Map<int, ItemSource> items;
  final Map<ReceiptField, List<int>> fields;

  /// Items the user removed (no list position any more): drawn struck through.
  final List<ItemSource> removed;

  /// The target a tap on line [index] selects: an item (its price line first, then its name line), else a
  /// field; null when the line belongs to nothing.
  ReceiptTarget? targetOf(int index) {
    for (final e in items.entries) {
      if (e.value.amount.contains(index)) return ReceiptTarget.item(e.key);
    }
    for (final e in items.entries) {
      if (e.value.name.contains(index)) return ReceiptTarget.item(e.key);
    }
    for (final e in fields.entries) {
      if (e.value.contains(index)) return ReceiptTarget.field(e.key);
    }
    return null;
  }

  /// (price lines, name lines) highlighted for [t].
  (Set<int>, Set<int>) highlightOf(ReceiptTarget? t) {
    if (t == null) return (const {}, const {});
    if (t.item != null) {
      final s = items[t.item];
      return s == null ? (const {}, const {}) : (s.amount.toSet(), s.name.toSet());
    }
    return ((fields[t.field] ?? const []).toSet(), const {});
  }

  Set<int> get markedLines => {
        for (final s in items.values)
          if (s.marked) ...[...s.amount, ...s.name]
      };
  Set<int> get removedLines => {for (final s in removed) ...[...s.amount, ...s.name]};
}

/// The one selection the receipt view and the review list share.
class ReceiptSelection extends ChangeNotifier {
  ReceiptTarget? _target;
  int? _line;
  bool _fromView = false;

  ReceiptTarget? get target => _target;

  /// The line tapped last (its full text is shown under the drawing), null after a list selection.
  int? get line => _line;

  /// The last change came from a tap on the receipt (the list scrolls to it), not from the list.
  bool get fromView => _fromView;

  void select(ReceiptTarget? t, {int? line, bool fromView = false}) {
    if (t == _target && line == _line && fromView == _fromView) return;
    _target = t;
    _line = line;
    _fromView = fromView;
    notifyListeners();
  }
}

/// The colours of the highlight and the line styles (the theme's; also used for the legend).
class ReceiptColors {
  ReceiptColors.of(ColorScheme s)
      : paper = s.brightness == Brightness.dark ? const Color(0xFF2A2A2A) : const Color(0xFFFFFDF7),
        ink = s.brightness == Brightness.dark ? const Color(0xFFE8E8E8) : const Color(0xFF222222),
        edge = s.outlineVariant,
        price = s.error,
        name = s.primary,
        marked = s.tertiary,
        label = s.secondary;
  final Color paper, ink, edge, price, name, marked, label;
}

/// Paints the drawing ([drawText]) or, over the photo, only the boxes. The canvas is in screen pixels;
/// image pixels are multiplied by [scale].
class ReceiptPainter extends CustomPainter {
  ReceiptPainter({
    required this.layout,
    required this.scale,
    required this.colors,
    required this.drawText,
    this.priceLines = const {},
    this.nameLines = const {},
    this.markedLines = const {},
    this.removedLines = const {},
    this.labels = const {},
    this.tapped,
    this.textStyle,
  });
  final ReceiptLayout layout;
  final double scale;
  final ReceiptColors colors;
  final bool drawText;
  final Set<int> priceLines, nameLines, markedLines, removedLines;
  final Map<int, String> labels;
  final int? tapped;
  final TextStyle? textStyle;

  /// The paint order: line order, then name lines, then price lines (highlighted on top; stable).
  List<ReceiptLine> get ordered {
    int rank(ReceiptLine l) => priceLines.contains(l.index) ? 2 : nameLines.contains(l.index) ? 1 : 0;
    final out = [...layout.lines];
    final pos = {for (final (i, l) in out.indexed) l: i};
    out.sort((a, b) => rank(a) != rank(b) ? rank(a).compareTo(rank(b)) : pos[a]!.compareTo(pos[b]!));
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (drawText) _paper(canvas, size);
    for (final l in ordered) {
      _line(canvas, l);
    }
  }

  void _paper(Canvas canvas, Size size) {
    // a receipt: paper with a torn (zigzag) bottom edge
    final tooth = math.max(6.0, size.width / 40);
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height - tooth);
    final n = (size.width / (tooth * 2)).ceil();
    final step = size.width / n;
    for (var i = n; i > 0; i--) {
      path
        ..lineTo(step * (i - 0.5), size.height)
        ..lineTo(step * (i - 1), size.height - tooth);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = colors.paper);
    canvas.drawPath(path, Paint()
      ..color = colors.edge
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1);
  }

  /// The text of [l] fitted to its box: scaled down to the box width, never under the minimum size, then
  /// cut with an ellipsis. Returns the painter and whether it was cut.
  (TextPainter, bool) fit(ReceiptLine l, {TextDecoration? decoration, Color? color, FontWeight? weight}) {
    final w = l.width * scale, h = math.max(l.height * scale, 1.0);
    var font = math.max(h * 0.8, kMinLineFontPx);
    TextPainter make(double f, {double? maxWidth}) => TextPainter(
          text: TextSpan(
            text: l.text,
            style: (textStyle ?? const TextStyle()).copyWith(
              fontSize: f,
              height: 1.0,
              color: color ?? colors.ink,
              fontWeight: weight,
              decoration: decoration,
              decorationColor: color ?? colors.ink,
              decorationThickness: 2,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: maxWidth == null ? null : '…',
        )..layout(maxWidth: maxWidth ?? double.infinity);
    var tp = make(font);
    if (tp.width > w && tp.width > 0) {
      font = math.max(font * w / tp.width, kMinLineFontPx);
      tp = make(font);
    }
    if (tp.width > w + 0.5) return (make(font, maxWidth: math.max(w, font)), true);
    return (tp, false);
  }

  void _line(Canvas canvas, ReceiptLine l) {
    final price = priceLines.contains(l.index), name = nameLines.contains(l.index);
    final marked = markedLines.contains(l.index), removed = removedLines.contains(l.index);
    final label = labels[l.index];
    final w = l.width * scale, h = math.max(l.height * scale, 1.0);
    canvas.save();
    canvas.translate(l.origin.dx * scale, l.origin.dy * scale);
    canvas.rotate(l.angle);
    final rect = Rect.fromLTWH(0, 0, w, h);
    final hot = price || name;
    if (drawText) {
      if (hot) canvas.drawRect(rect.inflate(2), Paint()..color = colors.paper); // above overlapping lines
      if (price) canvas.drawRect(rect.inflate(3), Paint()..color = colors.price.withValues(alpha: 0.18)); // under the text
      final (tp, _) = fit(l,
          decoration: removed ? TextDecoration.lineThrough : (marked ? TextDecoration.underline : null),
          color: removed ? colors.ink.withValues(alpha: 0.45) : (marked ? colors.marked : null),
          weight: hot ? FontWeight.w600 : null);
      tp.paint(canvas, Offset(0, (h - tp.height) / 2));
    } else {
      if (marked) _stroke(canvas, rect, colors.marked, 2, dashed: true);
      if (removed) {
        canvas.drawLine(Offset(0, h / 2), Offset(w, h / 2), Paint()
          ..color = colors.ink.withValues(alpha: 0.8)
          ..strokeWidth = 2);
      }
    }
    if (price) {
      if (!drawText) canvas.drawRect(rect.inflate(3), Paint()..color = colors.price.withValues(alpha: 0.18));
      _stroke(canvas, rect.inflate(3), colors.price, 3);
    } else if (name) {
      _stroke(canvas, rect.inflate(3), colors.name, 2);
    }
    if (tapped == l.index && !hot) _stroke(canvas, rect.inflate(2), colors.label, 1.5, dashed: true);
    if (label != null) {
      final tp = TextPainter(
        text: TextSpan(
            text: label,
            style: (textStyle ?? const TextStyle()).copyWith(fontSize: kMinLineFontPx + 1, height: 1.0, color: colors.paper, fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr,
      )..layout();
      final tag = Rect.fromLTWH(0, -tp.height - 4, tp.width + 6, tp.height + 3);
      canvas.drawRRect(RRect.fromRectAndRadius(tag, const Radius.circular(3)), Paint()..color = colors.label);
      tp.paint(canvas, Offset(3, -tp.height - 2.5));
    }
    canvas.restore();
  }

  void _stroke(Canvas canvas, Rect r, Color c, double width, {bool dashed = false}) {
    final p = Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    if (!dashed) {
      canvas.drawRect(r, p);
      return;
    }
    final pts = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft, r.topLeft];
    for (var i = 0; i < 4; i++) {
      final a = pts[i], b = pts[i + 1], len = (b - a).distance;
      for (var t = 0.0; t < len; t += 8) {
        canvas.drawLine(a + (b - a) * (t / len), a + (b - a) * (math.min(t + 4, len) / len), p);
      }
    }
  }

  @override
  bool shouldRepaint(ReceiptPainter o) =>
      o.layout != layout ||
      o.scale != scale ||
      o.drawText != drawText ||
      o.tapped != tapped ||
      !setEquals(o.priceLines, priceLines) ||
      !setEquals(o.nameLines, nameLines) ||
      !setEquals(o.markedLines, markedLines) ||
      !setEquals(o.removedLines, removedLines) ||
      !mapEquals(o.labels, labels) ||
      o.colors.paper != colors.paper;
}

/// The receipt view: the drawing (always), the photo when kept (toggle, or side by side when wide), the
/// legend and the tapped line's full text. [height]: the panes scroll inside it (null: natural height).
class ReceiptView extends StatefulWidget {
  const ReceiptView({
    super.key,
    required this.layout,
    this.marks = const ReceiptMarks(),
    this.selection,
    this.photo,
    this.height,
    this.onDeletePhoto,
    this.wideWidth = 640,
    this.photoFirst = false,
    this.mode,
    this.compact = false,
  });
  final ReceiptLayout layout;
  final ReceiptMarks marks;
  final ReceiptSelection? selection;

  /// The kept photo; null = none (no photo control at all).
  final File? photo;
  final double? height;

  /// "Delete photo" under the photo (the caller confirms and removes it); null hides it.
  final VoidCallback? onDeletePhoto;

  /// From this width on, drawing and photo are side by side.
  final double wideWidth;

  /// The photo first when one is kept (the review record's strip and whole-receipt page, design A); else the
  /// drawing first.
  final bool photoFirst;

  /// Set by the caller (its own Photo / Read text control, under the strip): true = the photo, false = the
  /// drawing; no toggle of its own then. Null: the view's own toggle.
  final bool? mode;

  /// The record's strip: no legend and no tapped-line text (the controls sit under the strip).
  final bool compact;

  @override
  State<ReceiptView> createState() => ReceiptViewState();
}

class ReceiptViewState extends State<ReceiptView> {
  late bool showPhoto = widget.photoFirst && widget.photo != null;
  late ReceiptSelection _sel = widget.selection ?? ReceiptSelection();
  final _drawScroll = ScrollController(), _photoScroll = ScrollController();
  double _scale = 1;

  @override
  void initState() {
    super.initState();
    if (widget.mode != null) showPhoto = widget.mode! && widget.photo != null;
    _sel.addListener(_selected);
    // built with a selection or questionable lines (e.g. a collapsed panel just opened): bring them into the panes
    final (price, name) = widget.marks.highlightOf(_sel.target);
    _reveal({...price, ...name}.isNotEmpty ? {...price, ...name} : widget.marks.markedLines);
  }

  @override
  void didUpdateWidget(ReceiptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selection != null && widget.selection != _sel) {
      _sel.removeListener(_selected);
      _sel = widget.selection!..addListener(_selected);
    }
    if (widget.mode != null) showPhoto = widget.mode!;
    // questionable lines arrived (the core answers after the first frame): bring them into the panes
    if (oldWidget.marks.markedLines.isEmpty && widget.marks.markedLines.isNotEmpty && _sel.target == null) _reveal(widget.marks.markedLines);
    if (widget.photo == null) showPhoto = false;
  }

  @override
  void dispose() {
    _sel.removeListener(_selected);
    _drawScroll.dispose();
    _photoScroll.dispose();
    super.dispose();
  }

  void _selected() {
    if (!mounted) return;
    setState(() {});
    if (_sel.fromView) return;
    // a selection from the list: bring its first line into the panes
    final (price, name) = widget.marks.highlightOf(_sel.target);
    _reveal({...price, ...name});
  }

  /// Scrolls the panes to the first of [lines] (after this frame's layout).
  void _reveal(Set<int> lines) {
    final first = lines.map(widget.layout.line).nonNulls.map((l) => l.bounds.top).fold<double?>(null, (a, b) => a == null ? b : math.min(a, b));
    if (first == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in [_drawScroll, _photoScroll]) {
        if (!c.hasClients) continue;
        final y = (first * _scale - (widget.height ?? 0) / 3).clamp(0.0, c.position.maxScrollExtent);
        c.animateTo(y, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Map<int, String> _labels(AppLocalizations l) => {
        for (final e in widget.marks.fields.entries)
          for (final i in e.value)
            i: switch (e.key) {
              ReceiptField.total => l.receiptLabelTotal,
              ReceiptField.date => l.receiptLabelDate,
              ReceiptField.shop => l.receiptLabelShop,
            }
      };

  void _tap(Offset local) {
    final p = local / _scale;
    final painterOrder = _painter(drawText: true, colors: ReceiptColors.of(Theme.of(context).colorScheme), labels: const {}).ordered.reversed;
    final slop = 6 / _scale;
    ReceiptLine? hit;
    for (final l in painterOrder) {
      if (l.contains(p, 0)) {
        hit = l;
        break;
      }
    }
    hit ??= painterOrder.where((l) => l.contains(p, slop)).firstOrNull;
    if (hit == null) return;
    _sel.select(widget.marks.targetOf(hit.index), line: hit.index, fromView: true);
  }

  ReceiptPainter _painter({required bool drawText, required ReceiptColors colors, required Map<int, String> labels}) {
    final (price, name) = widget.marks.highlightOf(_sel.target);
    return ReceiptPainter(
      layout: widget.layout,
      scale: _scale,
      colors: colors,
      drawText: drawText,
      priceLines: price,
      nameLines: name,
      markedLines: widget.marks.markedLines,
      removedLines: widget.marks.removedLines,
      labels: labels,
      tapped: _sel.line,
      textStyle: DefaultTextStyle.of(context).style.copyWith(decoration: TextDecoration.none),
    );
  }

  Widget _pane(Widget canvas, ScrollController c) {
    final size = Size(widget.layout.imageSize.width * _scale, widget.layout.imageSize.height * _scale);
    final sized = GestureDetector(behavior: HitTestBehavior.opaque, onTapUp: (d) => _tap(d.localPosition), child: SizedBox.fromSize(size: size, child: canvas));
    if (widget.height == null) return sized;
    return SizedBox(height: widget.height, child: SingleChildScrollView(controller: c, child: sized));
  }

  Widget _drawn(AppLocalizations l, ThemeData theme, ReceiptColors colors) => Column(
        key: const ValueKey('receipt_drawn'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(children: [
              Icon(Icons.text_snippet_outlined, size: 16, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Expanded(
                child: Text(l.receiptDrawnLabel,
                    key: const ValueKey('receipt_drawn_label'), style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            ]),
          ),
          _pane(CustomPaint(key: const ValueKey('receipt_canvas'), painter: _painter(drawText: true, colors: colors, labels: _labels(l))), _drawScroll),
        ],
      );

  Widget _photoPane(ReceiptColors colors, AppLocalizations l) => Column(
        key: const ValueKey('receipt_photo'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _pane(
              Stack(fit: StackFit.expand, children: [
                Image.file(widget.photo!, fit: BoxFit.fill, key: const ValueKey('receipt_photo_image')),
                CustomPaint(key: const ValueKey('receipt_photo_boxes'), painter: _painter(drawText: false, colors: colors, labels: _labels(l))),
              ]),
              _photoScroll),
          if (widget.onDeletePhoto != null && !widget.compact)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('receipt_delete_photo'),
                onPressed: widget.onDeletePhoto,
                icon: const Icon(Icons.hide_image_outlined, size: 18),
                label: Text(l.receiptDeletePhoto),
              ),
            ),
        ],
      );

  Widget _legend(AppLocalizations l, ThemeData theme, ReceiptColors colors) {
    Widget swatch(Color c, String label, {bool fill = false, bool strike = false, String key = ''}) => Row(key: ValueKey('legend_$key'), mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 18,
            height: 12,
            decoration: BoxDecoration(color: fill ? c.withValues(alpha: 0.18) : null, border: strike ? null : Border.all(color: c, width: fill ? 3 : 2)),
            child: strike ? Center(child: Container(height: 2, color: c)) : null,
          ),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.bodySmall),
        ]);
    final m = widget.marks;
    return Wrap(key: const ValueKey('receipt_legend'), spacing: 14, runSpacing: 4, children: [
      swatch(colors.price, l.receiptLegendPrice, fill: true, key: 'price'),
      swatch(colors.name, l.receiptLegendName, key: 'name'),
      if (m.markedLines.isNotEmpty) swatch(colors.marked, l.receiptLegendMarked, key: 'marked'),
      if (m.removedLines.isNotEmpty) swatch(colors.ink, l.receiptLegendRemoved, strike: true, key: 'removed'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colors = ReceiptColors.of(theme.colorScheme);
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth.isFinite ? box.maxWidth : 360.0;
      final photo = widget.photo;
      final wide = photo != null && width >= widget.wideWidth && widget.mode == null;
      final paneWidth = wide ? (width - 12) / 2 : width;
      _scale = widget.layout.imageSize.width <= 0 ? 1 : paneWidth / widget.layout.imageSize.width;
      final tapped = _sel.line == null ? null : widget.layout.line(_sel.line!);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (photo != null && !wide && widget.mode == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: SegmentedButton<bool>(
              key: const ValueKey('receipt_mode'),
              segments: [
                ButtonSegment(value: false, label: Text(l.receiptViewText, key: const ValueKey('receipt_mode_text')), icon: const Icon(Icons.text_snippet_outlined)),
                ButtonSegment(value: true, label: Text(l.receiptViewPhoto, key: const ValueKey('receipt_mode_photo')), icon: const Icon(Icons.photo_outlined)),
              ],
              selected: {showPhoto},
              onSelectionChanged: (v) => setState(() => showPhoto = v.first),
            ),
          ),
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: paneWidth, child: _drawn(l, theme, colors)),
            const SizedBox(width: 12),
            SizedBox(width: paneWidth, child: Padding(padding: const EdgeInsets.only(top: 20), child: _photoPane(colors, l))),
          ])
        else if (showPhoto && photo != null)
          _photoPane(colors, l)
        else
          _drawn(l, theme, colors),
        if (!widget.compact) ...[
        const SizedBox(height: 6),
        _legend(l, theme, colors),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            widget.layout.lines.isEmpty ? l.receiptNoLines : (tapped == null ? l.receiptTapHint : l.receiptTappedLine(tapped.index + 1, tapped.text)),
            key: const ValueKey('receipt_tapped'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        ],
      ]);
    });
  }
}
