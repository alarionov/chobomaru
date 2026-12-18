// Screens are lazy ListViews (Settings, the review page with the drawn receipt above its fields): a widget
// far from the visible part is not built, so find.byKey finds nothing and ensureVisible throws "Bad state:
// No element" (the v7c checklist, 2026-12-13). [reveal] scrolls the screen's main vertical list, by its
// position (no drag gestures, so a nested receipt view cannot take them), until the key is built, then makes
// it visible. The review screen is a read-only record (lib/ui/correction_page.dart): its text fields live in
// a pushed line editor (lib/ui/record/line_editor.dart). [openEditorFor] / [closeEditor] / [fieldValue] below
// are the journeys' one way to the fields: [reveal] of a field key opens the editor of its record row.
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

bool _on(String k) => find.byKey(ValueKey(k)).evaluate().isNotEmpty;

Future<void> _settle(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 400));
  await t.pump(const Duration(milliseconds: 400));
}

/// The record row that opens the editor holding the field [key], else null (not an editor field).
String? editorRowOf(String key) {
  switch (key) {
    case 'merchant':
      return 'line_shop';
    case 'date':
    case 'date_calendar':
      return 'line_date';
    case 'total':
      return 'line_total';
    case 'registration':
      return 'more_registration';
  }
  final m = RegExp(r'^item_(?:name|amount|cat|rule|delete|tax)_(\d+)').firstMatch(key);
  return m == null ? null : 'item_row_${m[1]}';
}

/// Keys that live inside an open editor (its choices) without being a field: no row of their own.
bool _editorOnly(String key) =>
    key.startsWith('editor_') || key.startsWith('date_choice_') || key == 'use_alt_date' || key.startsWith('cat_choice_') ||
    key.startsWith('pick_cat_') || key.startsWith('item_choice_') || key == 'sheet_close';

bool editorOpen() => _on('line_editor');

/// Goes back from the line editor with its Done button (nothing when no editor is open).
Future<void> closeEditor(WidgetTester t) async {
  for (var i = 0; i < 3 && _on('line_editor'); i++) {
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(find.byKey(const ValueKey('editor_done')));
    await _settle(t);
  }
}

/// Opens the editor that holds the field [key] (a no-op when that field is on screen already or [key] is not an
/// editor field): the record row is revealed and tapped; the registration number is under More.
Future<void> openEditorFor(WidgetTester t, String key) async {
  if (_on(key)) return;
  final row = editorRowOf(key);
  if (row == null) return;
  await closeEditor(t);
  if (row == 'more_registration') {
    await t.tap(find.byKey(const ValueKey('more')));
    await _settle(t);
    await t.tap(find.byKey(ValueKey(row)));
  } else {
    await reveal(t, row);
    await t.tap(find.byKey(ValueKey(row)).first);
  }
  for (var i = 0; i < 20 && !_on('line_editor'); i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
  await _settle(t);
}

CorrectionPageState? _pageState() {
  final f = find.byType(CorrectionPage, skipOffstage: false).evaluate();
  return f.isEmpty ? null : (f.first as StatefulElement).state as CorrectionPageState;
}

CorrectionPageState? _page(WidgetTester t) => _pageState();

/// The value of the review screen's field [key] ('merchant', 'date', 'total', 'registration', `item_name_<n>`,
/// `item_amount_<n>`, `item_tax_<n>`) read from the review state's controllers (whether or not an editor is
/// open); null when there is no such field.
String? fieldValue(WidgetTester t, String key) => fieldValueOf(key);

/// [fieldValue] without a tester.
String? fieldValueOf(String key) {
  final p = _pageState();
  if (p == null) return null;
  switch (key) {
    case 'merchant':
      return p.merchant.text;
    case 'date':
      return p.date.text;
    case 'total':
      return p.total.text;
    case 'registration':
      return p.registration.text;
  }
  final m = RegExp(r'^item_(name|amount|tax)_(\d+)$').firstMatch(key);
  if (m == null) return null;
  final n = int.parse(m[2]!);
  if (n >= p.items.length) return null;
  final f = p.items[n];
  return switch (m[1]) { 'name' => f.name.text, 'amount' => f.amount.text, _ => f.tax.text };
}

/// How many items the review state holds.
int itemsHeld(WidgetTester t) => _page(t)?.items.length ?? 0;

/// Sets item [n]'s tax rate ('8', '10' or '' for none) by tapping its segment in the item's editor.
Future<void> setItemTax(WidgetTester t, int n, String rate) async {
  await openEditorFor(t, 'item_tax_$n');
  final seg = find.byKey(ValueKey('item_tax_${n}_${rate.isEmpty ? 'none' : rate}'));
  await t.ensureVisible(seg.first);
  await t.pump();
  await t.tap(seg.first);
  await _settle(t);
}

Finder _vertical() {
  for (final k in ['editor_list', 'review_form']) {
    final f = find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Scrollable));
    if (f.evaluate().isNotEmpty) return f;
  }
  return find.byWidgetPredicate(
      (w) => w is Scrollable && (w.axisDirection == AxisDirection.down || w.axisDirection == AxisDirection.up));
}

/// Scrolls the first (outermost) vertical list until [key] is built and visible; throws as ensureVisible
/// does when it is not there at all.
Future<void> reveal(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty && editorRowOf(key) != null) {
    // a field of the line editor: its record row is tapped (the editor opens), the field is then on screen
    await openEditorFor(t, key);
    if (f.evaluate().isNotEmpty) {
      await t.ensureVisible(f.first);
      await t.pump(const Duration(milliseconds: 300));
      return;
    }
  } else if (f.evaluate().isEmpty && editorOpen() && !_editorOnly(key)) {
    await closeEditor(t); // a key of the record itself (Save, More, the split preview, ...)
  }
  // built but scrolled out of sight (the review form builds all of itself, scrollCacheExtent): a default finder
  // skips it as offstage, so has() says false and scrollUntilVisible on some other Scrollable never finds it
  // (v8 sim: total/date above the items, remove_marked; 2026-12-13). Its own Scrollable brings it into view.
  final built = find.byKey(ValueKey(key), skipOffstage: false);
  if (f.evaluate().isEmpty && built.evaluate().isNotEmpty) {
    await t.ensureVisible(built.first);
    await t.pump(const Duration(milliseconds: 300));
  }
  if (f.evaluate().isEmpty && _vertical().evaluate().isNotEmpty) {
    final pos = t.state<ScrollableState>(_vertical().first).position;
    final step = pos.viewportDimension * 0.6;
    // from the top down: every part of the list is built once
    pos.jumpTo(pos.minScrollExtent);
    await t.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
      if (pos.pixels >= pos.maxScrollExtent) break;
      pos.jumpTo((pos.pixels + step).clamp(pos.minScrollExtent, pos.maxScrollExtent));
      await t.pump(const Duration(milliseconds: 100));
    }
  }
  await t.ensureVisible(f.first);
  await t.pump(const Duration(milliseconds: 300));
}

/// The receipt panel is gone (the review screen has a photo strip, always on screen above the record): this only
/// brings the strip's receipt view into sight when it is built. Kept so journeys read the same.
Future<void> openReceiptPanel(WidgetTester t) async {
  final v = find.byKey(const ValueKey('receipt_view'));
  if (v.evaluate().isEmpty) return;
  await t.ensureVisible(v.first);
  await t.pump(const Duration(milliseconds: 300));
}

/// The part of [f]'s rect that is on screen (the receipt panel's own clip is gone with the panel).
Rect visibleRect(WidgetTester t, Finder f) => t.getRect(f);

/// Puts [text] into the review field [key] (test text input): the field's line editor is opened, the text entered,
/// the editor closed again (Save and the record's rows are on screen afterwards). `item_tax_<n>` taps a segment.
Future<void> setField(WidgetTester t, String key, String text) async {
  if (RegExp(r'^item_tax_\d+$').hasMatch(key)) {
    await setItemTax(t, int.parse(key.substring(9)), text);
    await closeEditor(t);
    return;
  }
  await reveal(t, key);
  await t.enterText(find.byKey(ValueKey(key)), text);
  await t.pump(const Duration(milliseconds: 300));
  FocusManager.instance.primaryFocus?.unfocus();
  await t.pump(const Duration(milliseconds: 300));
  await closeEditor(t);
}
