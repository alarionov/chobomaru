// Shared helpers of the v6 release-checklist runs rc3_* (journeys 6, 7, 10 and the Summary pages check),
// iOS simulator, tools/rc3-sim.sh. Synthetic data only.
// Host protocol (tools/rc3-sim.sh): "CHOBO_SHOT <name>" -> `simctl io screenshot`; "CHOBO_PUSH <id> <what>"
// -> tools/push-model.sh --sim (what: model | model_adapter | adapter_only), then "CHOBO_PUSHED <id> rc=<n>"
// is written to <Documents>/rc3-push-<id>.txt by the host.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

String tag = 'CHOBO_RC3';

// ignore: avoid_print
void log(String s) => print('$tag $s');

final failures = <String>[];
void check(bool ok, String what) {
  log('${ok ? 'PASS' : 'FAIL'} $what');
  if (!ok) failures.add(what);
}

class ScriptedSource implements ImageSource {
  final next = <String>[];
  @override
  Future<List<String>> capture() async => next.isEmpty ? const [] : [next.removeAt(0)];
  @override
  Future<List<String>> choose() async {
    final all = [...next];
    next.clear();
    return all;
  }
}

class ScriptedFiles implements FileGateway {
  PickedFile? next;
  final saved = <(String, Uint8List)>[];
  @override
  Future<PickedFile?> pick() async {
    final n = next;
    next = null;
    return n;
  }

  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async {
    saved.add((fileName, bytes));
    return fileName;
  }
}

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 900, bool must = true}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      if (must) fail('timeout waiting for $what');
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
  return true;
}

Future<void> shot(WidgetTester t, String name, {bool keepFocus = false}) async {
  if (!keepFocus) FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 500);
  // ignore: avoid_print
  print('CHOBO_SHOT $name');
  await idle(t, holdSec * 1000);
}

Future<void> tap(WidgetTester t, Finder f, {int settleMs = 800}) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
  await idle(t, settleMs);
}

/// A key on a lazy list's unbuilt part is scrolled to first (lazy_list.dart).
Future<void> tapKey(WidgetTester t, String key, {int settleMs = 800}) async {
  if (find.byKey(ValueKey(key)).evaluate().isEmpty) await reveal(t, key);
  await tap(t, find.byKey(ValueKey(key)), settleMs: settleMs);
}

bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
bool hasText(String s) => find.textContaining(s).evaluate().isNotEmpty;

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

Future<void> okDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && has('ok'); i++) {
    await tapKey(t, 'ok');
  }
}

Future<void> dismissDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
    final ok = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
    if (ok.evaluate().isEmpty) break;
    await tap(t, ok.last);
  }
}

Future<void> backToRoot(WidgetTester t) async {
  for (var i = 0; i < 8 && find.byType(BackButton).evaluate().isNotEmpty; i++) {
    await tap(t, find.byType(BackButton));
  }
}

String dialogText() => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(Text))
    .evaluate()
    .map((e) => (e.widget as Text).data)
    .whereType<String>()
    .join(' | ');

/// Save on the review screen: keyboard down, scrolled into view, one tap; waits for the answer dialog.
Future<String> tapSave(WidgetTester t) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 600);
  await closeEditor(t); // Save is on the record, behind an open line editor
  await idle(t, 200);
  await t.tap(find.byKey(const ValueKey('save')));
  await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save answer', seconds: 120);
  final s = dialogText();
  log('save dialog: $s');
  return s;
}

/// Ask the host to push model files with tools/push-model.sh --sim, and wait until it reports.
Future<void> hostPush(WidgetTester t, String id, String what) async {
  final docs = await getApplicationDocumentsDirectory();
  final done = File('${docs.path}/rc3-push-$id.txt');
  if (done.existsSync()) done.deleteSync();
  // ignore: avoid_print
  print('CHOBO_PUSH $id $what');
  await waitFor(t, () => done.existsSync(), 'host push $id ($what)', seconds: 900);
  final r = done.readAsStringSync().trim();
  log('host push $id $what: $r');
  check(r.contains('rc=0'), 'push-model.sh --sim $what succeeded');
}

String two(int v) => v.toString().padLeft(2, '0');
String ymOf(DateTime d) => '${d.year}-${two(d.month)}';

Future<AppModel> startApp(WidgetTester t, {ImageSource? src, String locale = 'en', int tab = 0, String? month}) async {
  final m = AppModel();
  await m.readSettings();
  await m.setPref('locale', locale);
  await m.setPref('last_tab', tab);
  if (month != null) {
    await m.setPref('book_month', month);
    await m.setPref('summary_period', {'kind': 'month', 'anchor': month});
  }
  runApp(ChoboApp(model: m, imageSource: src));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
      seconds: 300);
  await skipOnboarding(t);
  return m;
}

Future<void> waitModel(WidgetTester t, AppModel m, String what) async {
  final sw = Stopwatch()..start();
  await waitFor(t, () => (m.modelLoaded && !m.modelLoading) || m.loadInfo.contains('fail'), 'model load ($what)', seconds: 1200);
  log('LOAD $what wait_ms=${sw.elapsedMilliseconds} loaded=${m.modelLoaded} adapter=${m.adapterInfo} format=${m.extractFormat} '
      'info=${m.loadInfo.split('\n').take(3).join(' / ')}');
}

/// The receipt picked as [n]: by the file name it arrived with (a straightened read moves its photo to the
/// data-set `original.jpg` or a new working copy, so its path no longer ends with [n]), else by its path.
Processed? byName(AppModel m, String n) => m.items.where((i) => i.sourceName == n || i.imagePath.endsWith('/$n')).firstOrNull;

/// Ids that make a row unique to one book (not carried by an export, by design).
const volatileRowKeys = {
  'row_id', 'purchase_id', 'event_id', 'file_sha256', 'flag', 'links', 'created', 'updated', 'deleted', 'received',
  'created_at', 'updated_at', 'deleted_at',
};

/// Every live / pending row, all fields but the per-book ids, sorted.
List<String> rowDocs(List<Map<String, Object?>> rows) => [
      for (final r in rows)
        if ((r['state'] ?? 'live') == 'live')
          jsonEncode(Map.fromEntries((r.entries.where((e) => !volatileRowKeys.contains(e.key)).toList()
            ..sort((a, b) => a.key.compareTo(b.key)))))
    ]..sort();

Future<List<Map<String, Object?>>> liveRows() async => [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live') r];

/// The Summary's month document (the core's, as the app asks for it).
Future<Map<String, Object?>> monthDoc(String ym) => BookStore.current!.month(DateTime.parse('$ym-01'));

/// Keys of two JSON maps that differ.
List<String> diffKeys(Map a, Map b) => [
      for (final k in {...a.keys, ...b.keys})
        if (jsonEncode(a[k]) != jsonEncode(b[k])) '$k'
    ];

Future<void> showBookAndSummary(WidgetTester t, String name) async {
  await tapKey(t, 'tab_book', settleMs: 1500);
  await shot(t, '$name-book');
  await tapKey(t, 'tab_summary', settleMs: 2000);
  await shot(t, '$name-summary');
}

/// Copies a synthetic image into the app's temp folder under [as].
Future<String> copyImage(String n, String as) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/rc3')..createSync(recursive: true);
  return File('$imagesDir/$n.jpg').copySync('${tmp.path}/$as').path;
}

Map<String, Object?> metaOf(Processed it) {
  try {
    return (jsonDecode(File('${it.datasetDir}/meta.json').readAsStringSync()) as Map).cast<String, Object?>();
  } catch (e) {
    return {'error': '$e'};
  }
}

void endRun(String name) {
  log('RESULT $name ${failures.isEmpty ? 'ALL PASS' : 'FAILURES ${jsonEncode(failures)}'}');
}
