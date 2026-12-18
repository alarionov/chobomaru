// Shared helpers of the v7 release journeys 11-18 (tools/v7-sim.sh), iOS simulator, the real core and the real
// model (base + student add-on, pushed by the host with tools/push-model.sh --sim --adapter when missing).
// Builds on rc3_common.dart (logging, taps, waits, the CHOBO_SHOT / CHOBO_PUSH host protocol).
// Synthetic images only: synth1 / synth3 (CHOBO_IMAGES_DIR, out/p3-images) and the receipts rendered by
// tools/v7_synth_receipts.py (CHOBO_V7_IMAGES, integration_test/assets/v7, each with an EXIF DateTimeOriginal).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'rc3_common.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';

export 'rc3_common.dart';

const v7Images = String.fromEnvironment('CHOBO_V7_IMAGES');

/// Copies a v7 synthetic receipt (integration_test/assets/v7/`n`.jpg) into the app's temp folder under [as].
/// The bytes (and so the EXIF date) are unchanged.
Future<String> copyV7(String n, String as) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/v7')..createSync(recursive: true);
  return File('$v7Images/$n.jpg').copySync('${tmp.path}/$as').path;
}

/// Pushes the model + student add-on through the host when the app has no model file yet.
Future<void> ensureModelFiles(WidgetTester t, String id) async {
  final docs = await getApplicationDocumentsDirectory();
  final model = '${docs.path}/models/$modelFileName', adapter = '${docs.path}/models/$adapterFileName';
  final have = FileSystemEntity.typeSync(model) != FileSystemEntityType.notFound && File(adapter).existsSync();
  log('model files present=$have');
  if (!have) await hostPush(t, id, 'model_adapter');
}

/// Starts the real app ([env]: the real platform except the hooks a journey sets) on the Scan tab, in English.
Future<AppModel> startV7(WidgetTester t, ScriptedSource src, {AppEnv env = const AppEnv(), String month = '2026-06'}) async {
  final m = AppModel(env: env);
  await m.readSettings();
  await m.setPref('locale', 'en');
  await m.setPref('last_tab', 0);
  await m.setPref('book_month', month);
  await m.setPref('summary_period', {'kind': 'month', 'anchor': month});
  runApp(ChoboApp(model: m, imageSource: src));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
      seconds: 300);
  await skipOnboarding(t);
  log('init: ${m.coreInfo} | ${m.ocrInfo} | engines=${m.ocrEngines} active=${m.activeOcrEngine}');
  await waitModel(t, m, 'student add-on');
  check(m.modelLoaded, 'the model is loaded');
  return m;
}

/// Settings > Delete all, through the model (book and scan folders): every journey starts from an empty book.
Future<void> wipeAll(WidgetTester t, AppModel m) async {
  await m.wipe(dataset: true, book: true, exportedFirst: false);
  await waitFor(t, () => BookStore.current != null && !m.bookOpening, 'book reopened', seconds: 120);
  await idle(t, 800);
  check((await liveRows()).isEmpty && m.items.where((i) => !i.history).isEmpty, 'starts with an empty book and no receipts');
}

/// Chooses [paths] with the scripted photo picker and waits until each is read.
Future<List<Processed>> pickAndRead(WidgetTester t, AppModel m, ScriptedSource src, List<String> paths) async {
  final names = [for (final p in paths) p.split('/').last];
  src.next.addAll(paths);
  await tapKey(t, 'tab_scan', settleMs: 600);
  await tapKey(t, 'pick', settleMs: 1500);
  await waitFor(t, () => names.every((n) => byName(m, n)?.finished == true) && !m.busy, 'read ${names.join(', ')}', seconds: 1800);
  await idle(t, 1000);
  final out = [for (final n in names) byName(m, n)!];
  for (final it in out) {
    logResult(it, m);
  }
  return out;
}

void logResult(Processed it, AppModel m) {
  final rc = (it.result?['receipt'] as Map?) ?? const {};
  log('RESULT ${it.imagePath.split('/').last} ${it.status} ${rc['merchant']} date_iso=${it.result?['date_iso']} total=${rc['total']} '
      'items=${jsonEncode([for (final i in (rc['items'] as List?) ?? const []) [(i as Map)['name'], i['amount'], i['tax_rate']]])} '
      'tax_8=${rc['tax_8']} tax_10=${rc['tax_10']} date_reasons=${it.result?['date_reasons']} alt_date=${it.result?['alt_date']} '
      'reasons=${it.result?['reasons']} category=${m.categoryOf(it)} classifier_items=${it.classifierItems} total_ms=${it.totalMs}');
}

/// Opens [it]'s review screen from "To review".
Future<void> openReview(WidgetTester t, Processed it) async {
  await tapKey(t, 'tab_scan', settleMs: 600);
  await tapKey(t, 'item_${it.imagePath}', settleMs: 2000);
  await waitFor(t, () => has('save'), 'review screen', seconds: 30);
  // the review screen is a read-only record: the fields are in the line editors, opened by fieldText-free helpers
  // (enterField, typeInto, moveItem); nothing to bring into sight here
}

/// The text of a field of the review screen by key, read from the review state's controllers (the text fields
/// exist only inside a line editor; lazy_list.dart fieldValue); '' when there is no such field.
String fieldText(WidgetTester t, String key) => fieldValue(t, key) ?? '';

/// The review screen's item index whose name contains [part], else -1.
int itemIndex(WidgetTester t, String part) {
  for (var n = 0; n < itemsHeld(t); n++) {
    if (fieldText(t, 'item_name_$n').contains(part)) return n;
  }
  return -1;
}

int itemCount() {
  var n = 0;
  while (find.byKey(ValueKey('item_row_$n'), skipOffstage: false).evaluate().isNotEmpty) {
    n++;
  }
  return n;
}

/// The text of a Text widget by key, else null.
String? textOf(WidgetTester t, String key) {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty) return null;
  final w = t.widget(f.first);
  return w is Text ? w.data : null;
}

/// The key of the focused TextField, if any.
String? focusedFieldKey() {
  String? key;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (e.widget is TextField && k is ValueKey<String>) {
      key = k.value;
      return false;
    }
    return true;
  });
  return key;
}

/// Puts [text] into a review-screen field (test text input), then takes the focus away (the field settles).
Future<void> enterField(WidgetTester t, String key, String text) async {
  final tax = RegExp(r'^item_tax_(\d+)$').firstMatch(key);
  if (tax != null) {
    await setItemTax(t, int.parse(tax[1]!), text); // a segment, not a text field
    await closeEditor(t);
    await idle(t, 400);
    return;
  }
  // reveal opens the line editor that holds the field (the record's row is tapped)
  await reveal(t, key);
  final f = find.byKey(ValueKey(key));
  await t.pump();
  await t.tap(f);
  await idle(t, 500);
  await t.enterText(f, text);
  await idle(t, 500);
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 800);
  await closeEditor(t); // back on the record: Save, the split preview and the rows are on screen again
  await idle(t, 400);
}

/// The split preview's parts by category (Text keys `split_<category>`), in yen.
Map<String, int> splitParts() {
  const skip = {'split_unallocated', 'split_refused', 'split_preview', 'split_rate_unknown'};
  final parts = <String, int>{};
  for (final e in find.byWidgetPredicate((w) => w is Text && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('split_')).evaluate()) {
    final k = ((e.widget as Text).key as ValueKey<String>).value;
    if (skip.contains(k) || k.startsWith('split_rate_assumed_')) continue;
    parts[k.substring(6)] = digits((e.widget as Text).data);
  }
  return parts;
}

int digits(String? s) => int.tryParse((s ?? '').replaceAll(RegExp(r'[^0-9-]'), '')) ?? -1;

/// Picks [category] for item [n] on the review screen (the item's editor, its chip -> picker). The editor is closed
/// afterwards unless [keepEditor] (the "Always file ..." offer `item_rule_<n>` is in that item's editor).
Future<void> moveItem(WidgetTester t, int n, String category, {bool keepEditor = false}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 400);
  await tapKey(t, 'item_cat_$n', settleMs: 1200); // opens the item's editor, then the category sheet
  await t.scrollUntilVisible(find.byKey(ValueKey('pick_cat_$category')), 120, scrollable: find.byType(Scrollable).last);
  await tapKey(t, 'pick_cat_$category', settleMs: 1500);
  if (!keepEditor) await closeEditor(t);
  await idle(t, 400);
}

/// A category other than [main] for a moved item.
String otherThan(String main) => main == 'hobbies' ? 'daily_goods' : 'hobbies';

/// Save on the review screen, OK on the answer, back to the Scan tab; returns the answer's text. (Core pass15
/// counts every save: there is no duplicate question to answer.)
Future<String> saveAndClose(WidgetTester t, String shotName) async {
  final s = await tapSave(t);
  await shot(t, shotName);
  await okDialogs(t);
  await backToRoot(t);
  return s;
}

/// meta.json / final.json / request.json of [it]'s scan folder.
Map<String, Object?> folderJson(Processed it, String name) {
  try {
    return (jsonDecode(File('${it.datasetDir}/$name').readAsStringSync()) as Map).cast<String, Object?>();
  } catch (e) {
    return {'error': '$e'};
  }
}

String rowsText(List<Map<String, Object?>> rows) => jsonEncode(
    rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source'], r['event_id'], '${r['file_sha256'] ?? ''}'.padRight(8).substring(0, 8)]).toList());

/// The book event id [it] was saved under (meta.json, else final.json), or null.
String? eventIdOf(Processed it) {
  final meta = folderJson(it, 'meta.json'), fin = folderJson(it, 'final.json');
  final sr = (fin['store_result'] as Map?) ?? const {};
  return (meta['event_id'] ?? fin['event_id'] ?? sr['event_id']) as String?;
}

/// The live rows of [it]'s saved book event (split rows included).
Future<List<Map<String, Object?>>> rowsOfItem(Processed it) async {
  final id = eventIdOf(it);
  return id == null ? const [] : [for (final r in await liveRows()) if (r['event_id'] == id) r];
}

/// Settings tab, scrolled to the widget with [key] (the list keeps its offset between visits: up first, then down).
Future<void> settingsShow(WidgetTester t, String key) async {
  await tapKey(t, 'tab_settings', settleMs: 1200);
  final scroll = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
  final f = find.byKey(ValueKey(key));
  for (final delta in [-300.0, 300.0]) {
    if (f.evaluate().isNotEmpty) break;
    try {
      await t.scrollUntilVisible(f, delta, scrollable: scroll, maxScrolls: 40);
    } catch (_) {}
  }
  await t.ensureVisible(f);
  await idle(t, 400);
}

/// The data of a Text by key, or the joined Texts under it.
String textUnder(String key) => find
    .descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text), matchRoot: true)
    .evaluate()
    .map((e) => (e.widget as Text).data)
    .whereType<String>()
    .join(' ');

/// The review screen's current items as (name, yen) in list order.
List<(String, int?)> reviewItems(WidgetTester t) =>
    [for (var n = 0; n < itemCount(); n++) (fieldText(t, 'item_name_$n'), int.tryParse(fieldText(t, 'item_amount_$n')))];

/// The files of a scan folder: name -> bytes (the photo's bytes only by size).
Map<String, String> folderFiles(String dir) {
  final d = Directory(dir);
  if (!d.existsSync()) return const {};
  return {
    for (final f in d.listSync().whereType<File>())
      f.uri.pathSegments.last: f.uri.pathSegments.last.startsWith('original.') ? 'photo ${f.lengthSync()} B' : f.readAsStringSync()
  };
}

/// The photos (`original.*`) of a scan folder.
List<String> photosIn(String? dir) => dir == null || !Directory(dir).existsSync()
    ? const []
    : [for (final f in Directory(dir).listSync().whereType<File>()) if (f.uri.pathSegments.last.startsWith('original.')) f.uri.pathSegments.last];
