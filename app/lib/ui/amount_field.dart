// AmountFit: the one width rule for every amount text field (review items and total, manual entry and Book
// entry edit, fixed costs; the coming category budget sheet). Owner's bug 2026-12-13: an item price field
// showed "49" for 490, the box was narrower than its digits. A clipped number is a wrong number on screen.
//
// The rule: the field is as wide as its decoration (label padding, prefix, icons) plus the wider of its own
// text and [AmountFit.sample] (seven digits with separators, ¥1,234,567), measured with the field's style
// at the current text scale; [fill] makes it at least as wide as the slot. When the slot is narrower than
// that, the whole field is scaled down to fit (shrink-to-fit), never cut. Rows that hold an amount next to
// other fields wrap instead when the amount would leave them too little room ([amountFieldWidth]).
//
// Use: wrap the field, give the same controller and style:
//   AmountFit(controller: c, style: s, child: TextField(controller: c, style: s,
//       inputFormatters: [AmountFit.formatter()], ...))
//
// Thousands separators while typing (owner ruling 2026-12-13): [AmountFit.formatter] groups the digits as they
// are typed (32000 -> 32,000), keeps the caret on the same digit (insert or delete in the middle, next to a
// comma; Backspace on a comma deletes the digit before it), turns full-width digits into half-width
// (３２０００ -> 32,000), takes pasted text (¥1,280 / 1280円) and never touches a field while an IME composition
// is in progress. Read the value with parseYen (lib/ui/ime.dart) or [AmountFit.parse]; show a stored value
// with [AmountFit.group].
// test/policy/amount_field_width_test.dart checks every AmountFit on each screen: the text never scrolls
// inside the field and the field is never narrower than its text.
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ime.dart' show toHalfWidth;

class AmountFit extends StatelessWidget {
  const AmountFit({super.key, required this.controller, required this.child, this.style, this.fill = false});

  /// The input formatter of every amount field: thousands separators while typing (see the file comment).
  /// [signed]: a leading minus is kept; [decimals]: up to that many digits after one '.'; [maxDigits]: digits
  /// before the point.
  static TextInputFormatter formatter({bool signed = false, int decimals = 0, int maxDigits = 12}) =>
      GroupedAmountFormatter(signed: signed, decimals: decimals, maxDigits: maxDigits);

  /// [v] as an amount field shows it: 1234567 -> 1,234,567 (decimals kept: 1234.5 -> 1,234.5).
  static String group(Object v) => GroupedAmountFormatter.groupText('$v');

  /// The number in an amount field's text (separators, full-width digits, ¥ and spaces ignored); null if none.
  static num? parse(String s) {
    final t = toHalfWidth(s).replaceAll(RegExp(r'[\s,¥￥\\円]'), '').replaceAll(RegExp('[−－‐]'), '-');
    return RegExp(r'^-?\d+(\.\d+)?$').hasMatch(t) ? num.tryParse(t) : null;
  }

  /// Seven digits with separators: every amount field shows at least this much.
  static const sample = '¥1,234,567';

  /// The field's controller (its text is measured).
  final TextEditingController controller;

  /// The field's style (merged over the theme's input style, as TextField does).
  final TextStyle? style;

  /// The field, a TextField or TextFormField.
  final Widget child;

  /// At least as wide as the slot (a full-width form field).
  final bool fill;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, v, _) {
            final s = inputStyle(context, style);
            final scaler = MediaQuery.textScalerOf(context);
            final extra = math.max(0.0, textWidth(sample, s, scaler) - textWidth(v.text, s, scaler));
            return Align(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: 1,
              heightFactor: 1,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: _AmountWidth(extra: extra, minWidth: fill && box.maxWidth.isFinite ? box.maxWidth : 0, child: child),
              ),
            );
          },
        ),
      );

  /// The style a TextField paints with: the theme's input style with [style] over it.
  static TextStyle inputStyle(BuildContext context, TextStyle? style) {
    final theme = Theme.of(context);
    final base = theme.useMaterial3 ? theme.textTheme.bodyLarge! : theme.textTheme.titleMedium!;
    return base.merge(style);
  }

  /// [text]'s painted width in [style] at [scaler].
  static double textWidth(String text, TextStyle style, TextScaler scaler) {
    if (text.isEmpty) return 0;
    final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: scaler)..layout();
    final w = p.width;
    p.dispose();
    return w;
  }
}

/// The width an amount field needs at this text scale (an estimate of its decoration included), for a row
/// deciding whether the amount still fits beside its other fields or the row wraps.
double amountFieldWidth(BuildContext context, {TextStyle? style, bool icon = false, double decoration = 24}) =>
    AmountFit.textWidth(AmountFit.sample, AmountFit.inputStyle(context, style), MediaQuery.textScalerOf(context)) + decoration + (icon ? 48 : 0) + 4;

/// Lays its child out at its intrinsic width plus [extra] (at least [minWidth], within the constraints).
class _AmountWidth extends SingleChildRenderObjectWidget {
  const _AmountWidth({required this.extra, required this.minWidth, required super.child});
  final double extra, minWidth;

  @override
  _RenderAmountWidth createRenderObject(BuildContext context) => _RenderAmountWidth(extra, minWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderAmountWidth r) => r
    ..extra = extra
    ..minWidth = minWidth;
}

class _RenderAmountWidth extends RenderProxyBox {
  _RenderAmountWidth(this._extra, this._minWidth);
  double _extra, _minWidth;

  set extra(double v) {
    if (v == _extra) return;
    _extra = v;
    markNeedsLayout();
  }

  set minWidth(double v) {
    if (v == _minWidth) return;
    _minWidth = v;
    markNeedsLayout();
  }

  double _width(double height) => math.max(_minWidth, (child?.getMaxIntrinsicWidth(height) ?? 0) + _extra).ceilToDouble();

  @override
  double computeMinIntrinsicWidth(double height) => _width(height);

  @override
  double computeMaxIntrinsicWidth(double height) => _width(height);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final w = constraints.constrainWidth(_width(double.infinity));
    return child?.getDryLayout(constraints.copyWith(minWidth: w, maxWidth: w)) ?? constraints.constrain(Size(w, 0));
  }

  @override
  void performLayout() {
    final w = constraints.constrainWidth(_width(double.infinity));
    final c = child;
    if (c == null) {
      size = constraints.constrain(Size(w, 0));
      return;
    }
    c.layout(constraints.copyWith(minWidth: w, maxWidth: w), parentUsesSize: true);
    size = c.size;
  }
}

/// Groups an amount's digits as it is typed (AmountFit.formatter). Every character that is not a digit, the
/// leading minus ([signed]) or the one point ([decimals] > 0) is dropped, so a paste of `¥1,280` or `1280円` gives
/// `1,280`. The caret stays after the same digit it was after.
class GroupedAmountFormatter extends TextInputFormatter {
  GroupedAmountFormatter({this.signed = false, this.decimals = 0, this.maxDigits = 12});
  final bool signed;
  final int decimals;
  final int maxDigits;

  static bool _significant(String c) => (c.codeUnitAt(0) ^ 0x30) <= 9 || c == '-' || c == '.';

  /// '1234567.5' -> '1,234,567.5' (a leading '-' kept). Only digits, '-' and '.' are expected.
  static String groupText(String s) {
    final neg = s.startsWith('-');
    final body = neg ? s.substring(1) : s;
    final dot = body.indexOf('.');
    final whole = dot < 0 ? body : body.substring(0, dot);
    final frac = dot < 0 ? '' : body.substring(dot);
    final b = StringBuffer(neg ? '-' : '');
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) b.write(',');
      b.write(whole[i]);
    }
    return '$b$frac';
  }

  /// [raw] reduced to the characters an amount keeps, and how many of them stand before [caret].
  (String, int) _clean(String raw, int caret) {
    final b = StringBuffer();
    var before = 0, digits = 0, dot = false, frac = 0;
    for (var i = 0; i < raw.length; i++) {
      final c = raw[i];
      var keep = false;
      if ((c.codeUnitAt(0) ^ 0x30) <= 9) {
        if (dot ? frac++ < decimals : digits++ < maxDigits) keep = true;
      } else if (c == '-' && signed && b.isEmpty) {
        keep = true;
      } else if (c == '.' && decimals > 0 && !dot) {
        keep = dot = true;
      }
      if (keep) {
        b.write(c);
        if (i < caret) before++;
      }
    }
    return (b.toString(), before);
  }

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (newValue.composing.isValid) return newValue; // IME rule: never while composing
    var text = toHalfWidth(newValue.text).replaceAll(RegExp('[−－‐]'), '-');
    var caret = newValue.selection.isValid ? newValue.selection.extentOffset.clamp(0, text.length) : text.length;
    // Backspace on a separator: delete the digit before it (else the comma comes back and nothing happens)
    final old = oldValue.text;
    if (old.length == text.length + 1 && newValue.selection.isCollapsed && oldValue.selection.isCollapsed &&
        oldValue.selection.extentOffset == caret + 1 && caret < old.length && old[caret] == ',' &&
        text == old.substring(0, caret) + old.substring(caret + 1)) {
      var i = caret - 1;
      while (i >= 0 && !_significant(text[i])) {
        i--;
      }
      if (i >= 0 && (text.codeUnitAt(i) ^ 0x30) <= 9) {
        text = text.substring(0, i) + text.substring(i + 1);
        caret = i;
      }
    }
    final (clean, before) = _clean(text, caret);
    final grouped = groupText(clean);
    var at = 0, seen = 0;
    while (at < grouped.length && seen < before) {
      if (grouped[at] != ',') seen++;
      at++;
    }
    return TextEditingValue(text: grouped, selection: TextSelection.collapsed(offset: at));
  }
}
