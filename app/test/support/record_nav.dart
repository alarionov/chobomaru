// Moving about the review record (design A): the fields live in each line's pushed editor, so a test that
// wants the field 'total' / 'item_amount_2' / 'date' opens that line's editor first. Shared by the review tests.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

/// The record row that holds the field [key] ('merchant' -> 'line_shop', 'item_amount_3' -> 'item_row_3', …);
/// null for a key that is on the record itself.
String? recordRowOf(String key) {
  final item = RegExp(r'^item_(name|amount|tax|cat|rule|delete)_(\d+)').firstMatch(key);
  if (item != null) return 'item_row_${item.group(2)}';
  return switch (key) {
    'merchant' => 'line_shop',
    'date' || 'date_calendar' || 'use_alt_date' => 'line_date',
    'total' => 'line_total',
    _ when key.startsWith('date_choice_') => 'line_date',
    _ => null,
  };
}

bool get editorOpen => _k('line_editor').evaluate().isNotEmpty;

/// Brings [key] into the built part of the review list (it is lazy): from the top, down until built.
Future<void> revealOnRecord(WidgetTester t, String key) async {
  if (_k(key).evaluate().isNotEmpty) {
    await t.ensureVisible(_k(key));
    await t.pumpAndSettle();
    return;
  }
  final list = find.descendant(of: _k('review_form'), matching: find.byType(Scrollable)).first;
  await t.fling(list, const Offset(0, 4000), 4000);
  await t.pumpAndSettle();
  await t.scrollUntilVisible(_k(key), 200, scrollable: list);
  await t.pumpAndSettle();
}

/// Closes an open line editor (Done).
Future<void> closeEditor(WidgetTester t) async {
  if (!editorOpen) return;
  await t.tap(_k('editor_done'));
  await t.pumpAndSettle();
}

/// Opens the editor holding [key] when [key] is not built (a registration number goes through More).
Future<void> openFieldOf(WidgetTester t, String key) async {
  if (_k(key).evaluate().isNotEmpty) return;
  await closeEditor(t);
  if (key == 'registration') {
    await t.tap(_k('more'));
    await t.pumpAndSettle();
    await t.tap(_k('more_registration'));
    await t.pumpAndSettle();
    return;
  }
  final row = recordRowOf(key);
  if (row == null) return;
  await revealOnRecord(t, row);
  await t.tap(_k(row));
  await t.pumpAndSettle();
}

/// The field [key] (opening its editor), brought into view.
Future<Finder> field(WidgetTester t, String key) async {
  await openFieldOf(t, key);
  final f = _k(key);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  return f;
}

/// Types [text] into the field [key] (opening its editor; the editor stays open).
Future<void> enterField(WidgetTester t, String key, String text) async {
  await t.enterText(await field(t, key), text);
  await t.pumpAndSettle();
}

/// The text of the field [key] (opening its editor).
Future<String> fieldText(WidgetTester t, String key) async => t.widget<TextField>(await field(t, key)).controller!.text;

/// Taps Save (closing an open editor first).
Future<void> tapSave(WidgetTester t) async {
  await closeEditor(t);
  await t.tap(_k('save'));
  await t.pumpAndSettle();
}
