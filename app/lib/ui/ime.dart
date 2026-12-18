// IME-safe text handling. Rule: never parse, validate or reformat a field while its IME composition is
// in progress (`controller.value.composing.isValid`), or Japanese input breaks. Fields are checked on
// save, and when a composition ends (ComposingWatcher).
import 'package:material_ui/material_ui.dart';

bool isComposing(TextEditingValue v) => v.composing.isValid;

/// Calls [onComposingEnd] when the controller's composing range goes from valid to invalid (the IME
/// committed its text). Never fires during composition.
class ComposingWatcher {
  ComposingWatcher(this.controller, this.onComposingEnd) : _was = isComposing(controller.value) {
    controller.addListener(_onChange);
  }
  final TextEditingController controller;
  final VoidCallback onComposingEnd;
  bool _was;

  void _onChange() {
    final now = isComposing(controller.value);
    final ended = _was && !now;
    _was = now;
    if (ended) onComposingEnd();
  }

  void dispose() => controller.removeListener(_onChange);
}

/// Full-width ASCII (U+FF01..U+FF5E) and the ideographic space to half-width.
String toHalfWidth(String s) => String.fromCharCodes(s.runes.map((c) => c >= 0xFF01 && c <= 0xFF5E
    ? c - 0xFEE0
    : c == 0x3000
        ? 0x20
        : c));

/// `¥1,280` / `１，２８０円` / `-500` -> int; null if not a whole number.
int? parseYen(String s) {
  final t = toHalfWidth(s).replaceAll(RegExp(r'[\s,¥￥\\円]'), '').replaceAll(RegExp('[−－‐]'), '-');
  return RegExp(r'^-?\d+$').hasMatch(t) ? int.tryParse(t) : null;
}

/// `2026-5-11`, `2026/05/11`, `２０２６．０５．１１` -> `2026-05-11`; null if not a real date.
String? parseIsoDate(String s) {
  final m = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$').firstMatch(toHalfWidth(s).trim());
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final dt = DateTime(y, mo, d);
  if (dt.year != y || dt.month != mo || dt.day != d) return null;
  return '${m[1]}-${mo.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
}

/// Tax rate in percent, 0..100 (`8`, `10`, `８％`); null if not one.
int? parseTaxRate(String s) {
  final t = toHalfWidth(s).replaceAll(RegExp(r'[\s%]'), '');
  final v = RegExp(r'^\d{1,3}$').hasMatch(t) ? int.parse(t) : null;
  return v != null && v <= 100 ? v : null;
}

/// Japanese invoice registration number `T` + 13 digits, upper-cased and half-width.
String? parseRegistration(String s) {
  final t = toHalfWidth(s).replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
  return RegExp(r'^T\d{13}$').hasMatch(t) ? t : null;
}
