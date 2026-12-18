// v6 release checklist, journeys 2-5 (tools/rc1-sim.sh): shared helpers and the journey-2 batch flow
// (choose / shoot synth1 + synth3 + synth1b -> To review -> Approve green (both copies counted) + Undo ->
// Find duplicates: the extra copy removed, Undo, removed again ->
// synth3 check sentence, a field edited with the software keyboard, an item moved -> split preview ->
// Save -> Book rows + Summary (Budget, Fixed, Payment, Charts) asserted on the core's rows and period
// document). Synthetic receipts only. Logs "CHOBO_RC1 ..." lines; screenshots on "CHOBO_SHOT <name>".
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);
const splitFixed = bool.fromEnvironment('CHOBO_SPLIT_FIXED');

/// The review screen's current split (a new object per preview run of the core).
Object? currentSplit(WidgetTester t) => t.state<CorrectionPageState>(find.byType(CorrectionPage)).split;
Map<String, int> splitParts() {
  final parts = <String, int>{};
  for (final e in find.byWidgetPredicate((w) => w is Text && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('split_')).evaluate()) {
    final k = ((e.widget as Text).key as ValueKey<String>).value;
    // status lines, not parts: the rate-less notes (split_rate_assumed_<i>, split_rate_unknown) included
    if (k == 'split_unallocated' || k == 'split_refused' || k == 'split_preview' || k == 'split_rate_unknown' ||
        k.startsWith('split_rate_assumed_')) {
      continue;
    }
    parts[k.substring(6)] = digits((e.widget as Text).data);
  }
  return parts;
}

// ignore: avoid_print
void log(String s) => print('CHOBO_RC1 $s');

final failures = <String>[];
void check(bool ok, String what) {
  log('${ok ? 'PASS' : 'FAIL'} $what');
  if (!ok) failures.add(what);
}

/// The scripted camera / photo picker: capture() returns the next file (multi-shot), choose() all of them.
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

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 1800}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

/// Like [waitFor] for an async condition (store reads).
Future<void> waitForAsync(WidgetTester t, Future<bool> Function() ok, String what, {int seconds = 60}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!(await t.runAsync(ok) ?? false)) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump();
  }
}

String stagePrefix = '';
Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 500);
  // ignore: avoid_print
  print('CHOBO_SHOT ${name.startsWith(stagePrefix) ? name : '$stagePrefix$name'}');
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

bool hasKey(String k) => find.byKey(ValueKey(k)).evaluate().isNotEmpty;

/// Built, on screen or scrolled out of sight (the record keeps the split preview below the items).
bool builtKey(String k) => find.byKey(ValueKey(k), skipOffstage: false).evaluate().isNotEmpty;
bool hasText(String s) => find.textContaining(s).evaluate().isNotEmpty;

bool enabled(String key) {
  final e = find.byKey(ValueKey(key)).evaluate();
  if (e.isEmpty) return false;
  final w = e.first.widget;
  return w is ButtonStyleButton ? w.enabled : true;
}

Future<void> okDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && hasKey('ok'); i++) {
    await tapKey(t, 'ok');
  }
}

Future<void> backToRoot(WidgetTester t) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
}

String dialogText() => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(Text))
    .evaluate()
    .map((e) => (e.widget as Text).data)
    .whereType<String>()
    .join(' | ');

/// The software keyboard is up when the view has a bottom inset.
bool keyboardUp(WidgetTester t) => t.view.viewInsets.bottom > 0;

/// Save on the review screen: keyboard down, one tap; waits for the book's answer (a dialog).
Future<String> tapSave(WidgetTester t) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 800);
  await closeEditor(t); // Save is on the record, behind an open line editor
  await idle(t, 300);
  await t.tap(find.byKey(const ValueKey('save')));
  await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save answer', seconds: 60);
  await idle(t, 300);
  final s = dialogText();
  log('save dialog: $s');
  return s;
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

/// Taps a text field (the software keyboard comes up), types [text], closes the keyboard with the Done bar.
Future<void> typeInto(WidgetTester t, String key, String text, String shotName) async {
  final tax = RegExp(r'^item_tax_(\d+)$').firstMatch(key);
  if (tax != null) {
    await setItemTax(t, int.parse(tax[1]!), text); // a segment, not a text field
    await closeEditor(t);
    return;
  }
  await reveal(t, key); // opens the line editor that holds the field
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.tap(f);
  await idle(t, 1200);
  await t.enterText(f, text);
  await idle(t, 800);
  log('typed "$text" into $key: keyboard up=${keyboardUp(t)} done bar=${hasKey('keyboard_done')}');
  if (shotName.isNotEmpty) await shot(t, shotName);
  if (hasKey('keyboard_done')) {
    await tapKey(t, 'keyboard_done', settleMs: 900);
  } else {
    FocusManager.instance.primaryFocus?.unfocus();
    await idle(t, 900);
  }
  await closeEditor(t); // back on the record: its keys (split preview, Save) are on screen again
  await idle(t, 400);
}

/// A synthetic receipt (two items in two kinds of goods), rendered to PNG.
Future<void> renderReceipt(String path) async {
  const w = 900.0, h = 1300.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFFFFFFF));
  const lines = [
    'ことりマート',
    '東京都テスト区1-2-3',
    '2026年05月30日 12:10',
    '食パン          ¥320',
    '乾電池          ¥680',
    '小計            ¥1,000',
    '(内消費税等      ¥86)',
    '合計            ¥1,000',
    '現金            ¥1,000',
    'お釣り            ¥0',
  ];
  var y = 70.0;
  for (final s in lines) {
    final p = (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 48))
          ..pushStyle(ui.TextStyle(color: const Color(0xFF111111)))
          ..addText(s))
        .build()
      ..layout(const ui.ParagraphConstraints(width: w - 120));
    c.drawParagraph(p, Offset(60, y));
    y += p.height + 52;
  }
  final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  File(path).writeAsBytesSync(png!.buffer.asUint8List());
}

Future<List<Map<String, Object?>>> liveRows() async =>
    [for (final r in await BookStore.current!.rows()) if ((r['state'] ?? 'live') == 'live') r];

String rowsText(List<Map<String, Object?>> rows) =>
    jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['payment_method'], r['source']]).toList());

Future<Map<String, Object?>> month(String ym) => BookStore.current!.month(DateTime.parse('$ym-01'));

String yenText(num v) {
  final s = v.abs().toInt().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '${v < 0 ? '-' : ''}¥$b';
}

int digits(String? s) => int.tryParse((s ?? '').replaceAll(RegExp(r'[^0-9-]'), '')) ?? -1;

/// The receipt picked as [n]: by the file name it arrived with (a straightened read moves its photo to the
/// data-set `original.jpg` or a new working copy, so its path no longer ends with [n]), else by its path.
Processed? byName(AppModel m, String n) => m.items.where((i) => i.sourceName == n || i.imagePath.endsWith('/$n')).firstOrNull;

Future<AppModel> start(WidgetTester t, ScriptedSource src) async {
  final m = AppModel();
  await m.readSettings();
  await m.setPref('locale', 'en');
  await m.setPref('last_tab', 0);
  await m.setPref('book_month', '2026-05');
  await m.setPref('summary_period', {'kind': 'month', 'anchor': '2026-05'});
  await m.setPref('summary_page', 'budget');
  runApp(ChoboApp(model: m, imageSource: src));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init', seconds: 300);
  await skipOnboarding(t);
  return m;
}

/// Sum of a core breakdown (map of numbers / {actual|value|amount}, or a list of such maps).
num sumOf(Object? v, [String field = 'actual']) {
  num one(Object? e) => e is num ? e : e is Map ? ((e[field] ?? e['value'] ?? e['amount'] ?? e['actual']) as num? ?? 0) : 0;
  if (v is Map) return v.values.fold<num>(0, (a, e) => a + one(e));
  if (v is List) return v.fold<num>(0, (a, e) => a + one(e));
  return 0;
}

/// Book tab + the four Summary pages, each screenshotted; the Summary's month document asserted against
/// the core's live rows of [ym] (total, variable actual, by category, by payment method, fixed).
Future<void> assertBookAndSummary(WidgetTester t, AppModel m, String tag, String ym, {required int expectRows, required int expectTotal}) async {
  final rows = await liveRows();
  log('$tag ROWS n=${rows.length} ${rowsText(rows)}');
  check(rows.length == expectRows, '$tag: Book has exactly $expectRows rows (got ${rows.length})');
  final inMonth = rows.where((r) => '${r['date']}'.startsWith(ym)).toList();
  final sum = inMonth.fold<num>(0, (a, r) => a + (r['amount_jpy'] as num));
  check(sum == expectTotal, '$tag: Book rows of $ym sum to ${yenText(expectTotal)} (got ${yenText(sum)})');
  final doc = await month(ym);
  final byCat = doc['by_category'], byPay = doc['by_payment_method'], fixed = doc['fixed'];
  log('$tag SUMMARY $ym total=${doc['total']} actual_all=${doc['actual_all']} variable_actual=${doc['variable_actual']} '
      'by_category=${jsonEncode(byCat)} by_payment_method=${jsonEncode(byPay)} fixed=${jsonEncode(fixed)}');
  check(doc['total'] == expectTotal, '$tag: Summary total == ${yenText(expectTotal)}');
  check(doc['actual_all'] == expectTotal, '$tag: Budget page spending actual == ${yenText(expectTotal)}');
  check(doc['variable_actual'] == expectTotal, '$tag: Budget page variable total actual == ${yenText(expectTotal)}');
  check(sumOf(byPay, 'value') == expectTotal, '$tag: Payment page by method sums to ${yenText(expectTotal)}');
  check(sumOf(byCat) == expectTotal, '$tag: Charts donut (by category) sums to ${yenText(expectTotal)}');
  final perCat = <String, num>{};
  for (final r in inMonth) {
    perCat['${r['category']}'] = (perCat['${r['category']}'] ?? 0) + (r['amount_jpy'] as num);
  }
  check(perCat.entries.every((e) => byCat is Map && byCat[e.key] is Map && (byCat[e.key] as Map)['actual'] == e.value),
      '$tag: Summary by category == Book rows per category ${jsonEncode(perCat)}');
  final fixedActual = fixed is Map ? (fixed['total_actual'] ?? 0) : 0;
  check(fixedActual == 0, '$tag: Fixed page subtotal actual == ¥0 (no fixed items)');

  // ---- screens
  await tapKey(t, 'tab_book', settleMs: 1800);
  final shops = {for (final r in inMonth) '${r['store']}'};
  check(shops.every(hasText), '$tag: Book screen lists ${shops.toList()}');
  await shot(t, '$tag-book');
  await tapKey(t, 'tab_summary', settleMs: 2500);
  for (final (label, name) in const [('Budget', 'budget'), ('Fixed', 'fixed'), ('Payment', 'payment'), ('Charts', 'charts')]) {
    final seg = find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(label));
    if (seg.evaluate().isNotEmpty) {
      await tap(t, seg, settleMs: 1800);
    } else {
      log('$tag: no "$label" segment');
    }
    if (name == 'budget' || name == 'payment') {
      check(hasText(yenText(expectTotal)), '$tag: Summary $label page shows ${yenText(expectTotal)}');
    }
    await shot(t, '$tag-summary-$name');
  }
  await tapKey(t, 'tab_summary', settleMs: 300);
  final seg = find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text('Budget'));
  if (seg.evaluate().isNotEmpty) await tap(t, seg, settleMs: 600);
  await tapKey(t, 'tab_scan', settleMs: 1000);
}

/// The core's stage-1 duplicate groups (what Find duplicates shows).
Future<Map<String, Object?>> dupGroups() => BookStore.current!.op({'op': 'duplicate_groups', 'stage': 1});

/// Taps the SnackBarAction of the snackbar with [snackKey] (Undo).
Future<void> tapSnackAction(WidgetTester t, String snackKey) async {
  await tap(t, find.descendant(of: find.byKey(ValueKey(snackKey)), matching: find.byType(SnackBarAction)), settleMs: 1500);
}

/// Book menu -> Find duplicates; removes the one extra copy of the batch (exact copy or same-content group, the
/// earliest kept), checks [earliest] stays, undoes, removes again; back to the root.
Future<void> dupJourney(WidgetTester t, String tag, {required Map<String, Object?> earliest}) async {
  await tapKey(t, 'tab_book', settleMs: 1500);
  await tapKey(t, 'book-menu', settleMs: 800);
  await tapKey(t, 'book-menu-find-duplicates', settleMs: 2000);
  await waitFor(t, () => hasKey('dup-list') || hasKey('dup-none') || hasKey('dup-unavailable'), 'Find duplicates', seconds: 60);
  final g = await dupGroups();
  final exact = (g['exact_copies'] as List?) ?? const [], content = (g['same_content'] as List?) ?? const [];
  log('$tag DUPLICATES exact=${jsonEncode(exact)} same_content=${jsonEncode(content)}');
  check(exact.length + content.length == 1, '$tag: Find duplicates lists synth1b with synth1 (one group)');
  await shot(t, '$tag-06-find-duplicates');
  Future<void> remove() async {
    if (exact.isNotEmpty) {
      await t.scrollUntilVisible(find.byKey(const ValueKey('dup-exact-remove')), 200, scrollable: find.byType(Scrollable).last);
      await tapKey(t, 'dup-exact-remove', settleMs: 1200);
    } else {
      final key = '${(content.single as Map)['key']}';
      await t.scrollUntilVisible(find.byKey(ValueKey('dup-same-$key')), 200, scrollable: find.byType(Scrollable).last);
      await tapKey(t, 'dup-same-$key', settleMs: 1200);
    }
    check(hasKey('dup-sheet'), '$tag: the removal asks first (what stays, what goes, the amount leaving)');
    await shot(t, '$tag-07-dup-confirm');
    await tapKey(t, 'dup-sheet-confirm', settleMs: 1500);
    await waitFor(t, () => hasKey('dup-removed-snack'), 'removed snackbar', seconds: 30);
  }

  if (exact.isEmpty && content.isEmpty) return;
  log('$tag path=${exact.isNotEmpty ? 'exact (Remove extra copies)' : 'same content (Same receipt)'}');
  await remove();
  var rows = await liveRows();
  check(rows.length == 1 && rows.single['row_id'] == earliest['row_id'], '$tag: the extra copy removed, the earliest (synth1) kept');
  await shot(t, '$tag-08-dup-removed');
  await tapSnackAction(t, 'dup-removed-snack');
  await waitForAsync(t, () async => (await liveRows()).length == 2, 'undo removal');
  rows = await liveRows();
  check(rows.length == 2, '$tag: Undo brought the copy back (2 rows)');
  await shot(t, '$tag-09-dup-undone');
  ScaffoldMessenger.maybeOf(find.byType(Scaffold).evaluate().first)?.hideCurrentSnackBar();
  await idle(t, 1500);
  await remove();
  await backToRoot(t);
  await tapKey(t, 'tab_scan', settleMs: 1000);
}

/// Watches the queue: stage changes (ms since [clock] started) and how many receipts were in a model /
/// OCR stage at the same time (must stay <= 1: one after another).
class StageWatch {
  StageWatch(this.m, this.clock) {
    m.addListener(_tick);
  }
  final AppModel m;
  final Stopwatch clock;
  final _last = <Processed, ProcessStage>{};
  int maxActive = 0;
  final order = <String>[];

  void _tick() {
    final active = m.items.where((i) => i.stage == ProcessStage.reading || i.stage == ProcessStage.understanding || i.stage == ProcessStage.checking).length;
    if (active > maxActive) maxActive = active;
    for (final it in m.items) {
      if (_last[it] == it.stage) continue;
      _last[it] = it.stage;
      final n = it.imagePath.split('/').last;
      if (it.stage == ProcessStage.reading) order.add(n);
      log('STAGE t=${clock.elapsedMilliseconds} $n ${it.stage.name} ${it.status}'
          '${it.stage == ProcessStage.done ? ' ocr_ms=${it.ocrMs} extract_ms=${it.extractMs} total_ms=${it.totalMs} format=${it.result?['format']}' : ''}');
    }
  }

  void stop() => m.removeListener(_tick);
}

/// Journey 2 (and 3 with [camera], and the repeat in 4): book and scan list empty on entry.
/// Returns the number of rows and the May total it left.
Future<(int, int)> batchJourney(WidgetTester t, AppModel m, ScriptedSource src, String tag, {required bool camera, required String tmp}) async {
  final clock = Stopwatch()..start();
  final watch = StageWatch(m, clock);
  String copy(String n, String as) => File('$imagesDir/$n.jpg').copySync('$tmp/$as').path;
  final names = ['$tag-synth1.jpg', '$tag-synth3.jpg', '$tag-synth1b.jpg'];
  final paths = [copy('synth1', names[0]), copy('synth3', names[1]), copy('synth1b', names[2])];
  check((await liveRows()).isEmpty && m.items.where((i) => !i.history).isEmpty, '$tag: starts with an empty Book and no receipts in To review');

  // ---- 1. three photos at once (photo picker) or three shots in one camera session (Take another? yes, yes, done)
  src.next.addAll(paths);
  if (camera) {
    await tapKey(t, 'take_photo', settleMs: 1200);
    await shot(t, '$tag-01-camera-take-another');
    for (var i = 1; i < paths.length; i++) {
      check(hasKey('scan_another'), '$tag: camera shot $i -> "Take another?"');
      await tapKey(t, 'scan_another', settleMs: 1200);
    }
    await tapKey(t, 'scan_done', settleMs: 800);
  } else {
    await tapKey(t, 'pick', settleMs: 800);
  }
  // read one after another while the Scan tab stays usable
  await waitFor(t, () => m.items.any((i) => i.stage == ProcessStage.understanding), 'first extract', seconds: 300);
  await idle(t, 1500);
  final queued = m.items.where((i) => i.stage == ProcessStage.queued).length;
  log('$tag reading: busy=${m.busy} queued=$queued take_photo enabled=${enabled('take_photo')} pick enabled=${enabled('pick')}');
  check(m.busy && hasKey('scan_progress') && hasKey('scan_stage'), '$tag: the Scan tab shows the reading progress');
  check(enabled('take_photo') && enabled('pick'), '$tag: Take photo / Choose photos stay enabled while reading');
  await shot(t, '$tag-02-reading');
  await tapKey(t, 'tab_book', settleMs: 1200);
  await tapKey(t, 'tab_scan', settleMs: 1200);
  check(m.busy && hasKey('scan_progress'), '$tag: tab switch during reading: back on Scan, the queue still runs');
  final rowsWhileReading = (await liveRows()).length;
  check(rowsWhileReading == 0, '$tag: nothing saved while reading');
  await waitFor(t, () => m.items.length >= 3 && !m.busy && m.items.every((i) => i.finished), 'three receipts', seconds: 1800);
  watch.stop();
  log('$tag read order=${watch.order} maxActive=${watch.maxActive} batch_ms=${clock.elapsedMilliseconds}');
  check(watch.maxActive <= 1, '$tag: receipts read one after another (max active ${watch.maxActive})');
  for (final n in names) {
    final it = byName(m, n)!;
    final rc = (it.result?['receipt'] as Map?) ?? const {};
    log('$tag RESULT $n ${it.status} ${rc['merchant']} ${it.result?['date_iso']} ${rc['total']} items=${(rc['items'] as List?)?.length} '
        'format=${it.result?['format']} reasons=${it.result?['reasons']} category=${m.categoryOf(it)} total_ms=${it.totalMs}');
  }
  final s1 = byName(m, names[0])!, s3 = byName(m, names[1])!, s1b = byName(m, names[2])!;

  // ---- 2. nothing saved yet: all three in the compact To review list
  await idle(t, 800);
  final rows0 = await liveRows();
  check(rows0.isEmpty, '$tag: nothing saved yet (Book empty)');
  check(hasKey('scan_to_review') && [s1, s3, s1b].every((i) => i.reviewed == null && hasKey('item_${i.imagePath}')),
      '$tag: all three in "To review"');
  await shot(t, '$tag-03-to-review');
  check(s1.status == 'accept' && s1b.status == 'accept' && s3.status == 'ask', '$tag: synth1/synth1b accept, synth3 ask (got ${s1.status}/${s1b.status}/${s3.status})');

  // ---- 3. Approve green -> synth1 and synth1b saved at once (core pass15 counts every scan: synth1b, another
  // photo of the same receipt, is a second entry); one Undo reverts the batch; Approve green again
  final green = m.approvable(all: false).length;
  log('$tag approve green count=$green all=${m.approvable(all: true).length}');
  check(green == 2 && hasText('($green)'), '$tag: Approve green shows (2)');
  await tapKey(t, 'approve_green', settleMs: 1500);
  await waitFor(t, () => hasKey('approved_snack'), 'approval snackbar', seconds: 60);
  await waitForAsync(t, () async => (await liveRows()).length == 2, 'both saved');
  var rows = await liveRows();
  log('$tag after approve: ${rowsText(rows)}');
  check(s1.reviewed == 'saved' && s1b.reviewed == 'saved' && rows.length == 2 && rows.every((r) => r['amount_jpy'] == 1569),
      '$tag: Approve green saved synth1 and synth1b at once (two ¥1,569 rows, no duplicate question)');
  check(s3.reviewed == null, '$tag: synth3 (ask) not approved by Approve green');
  await shot(t, '$tag-04-approved-green');
  check(hasKey('approve_undo'), '$tag: the approval snackbar has Undo');
  await tapKey(t, 'approve_undo', settleMs: 1500);
  await waitForAsync(t, () async => (await liveRows()).isEmpty, 'undo approval');
  await idle(t, 800);
  rows = await liveRows();
  check(rows.isEmpty && s1.reviewed == null && s1b.reviewed == null && hasKey('item_${s1.imagePath}'),
      '$tag: one Undo reverted the batch (Book empty, synth1 and synth1b back in To review)');
  await shot(t, '$tag-05-undo');
  ScaffoldMessenger.maybeOf(find.byType(Scaffold).evaluate().first)?.hideCurrentSnackBar();
  await idle(t, 600);
  final green2 = m.approvable(all: false).length;
  check(green2 == 2, '$tag: Approve green again counts 2, got $green2');
  await tapKey(t, 'approve_green', settleMs: 1500);
  await waitForAsync(t, () async => (await liveRows()).length == 2, 'approve again');
  rows = await liveRows();
  check(rows.length == 2 && rows.every((r) => r['amount_jpy'] == 1569 && r['date'] == '2026-05-28'), '$tag: saved again: 2 rows ¥1,569 2026-05-28');
  ScaffoldMessenger.maybeOf(find.byType(Scaffold).evaluate().first)?.hideCurrentSnackBar();
  await idle(t, 600);

  // ---- 4. Find duplicates (Book menu): synth1b is an extra copy of synth1. An exact copy (the same receipt
  // incl. its time) goes with "Remove extra copies"; without a readable time the core lists the pair as the same
  // content and "Same receipt" removes it. Either way the earliest (synth1) is kept, Undo brings synth1b back,
  // and it is removed again for the rest of the journey.
  await dupJourney(t, tag, earliest: rows.reduce((a, b) => '${a['row_id']}'.compareTo('${b['row_id']}') <= 0 ? a : b));
  rows = await liveRows();
  check(rows.length == 1 && rows.single['amount_jpy'] == 1569, '$tag: one ¥1,569 row left after Find duplicates');

  // ---- 5. synth3 (ask): the check sentence with the cursor on the field; field edit; an item moved
  await tapKey(t, 'item_${s3.imagePath}', settleMs: 2000);
  // the banner heads the record: scroll back up if it is not built
  if (!hasKey('decision_text')) {
    try {
      await reveal(t, 'decision_text');
    } catch (_) {} // not there at all: the check below fails
    await idle(t, 500);
  }
  final sentence = hasKey('decision_text') ? t.widget<Text>(find.byKey(const ValueKey('decision_text'))).data : null;
  log('$tag synth3 review: sentence="$sentence" keyboard up=${keyboardUp(t)}');
  check(sentence != null && sentence.isNotEmpty && sentence != 'Looks right', '$tag: synth3 shows its check sentence');
  await shot(t, '$tag-08-synth3-check');
  // the review has no cursor: the banner's action opens the first flagged line's editor (here the date)
  await tapKey(t, 'banner_action', settleMs: 1200);
  final focused = hasKey('date') ? 'date' : null;
  check(focused == 'date', '$tag: the banner action opens the flagged line\'s editor (date field), got ${hasKey('line_editor')}');
  await closeEditor(t);
  await typeInto(t, 'date', '2026-05-29', '$tag-09-synth3-date-keyboard');
  final nItems = ((s3.result?['receipt'] as Map?)?['items'] as List?)?.length ?? 0;
  final main = m.categoryOf(s3);
  final other = main == 'daily_goods' ? 'hobbies' : 'daily_goods';
  log('$tag synth3 items=$nItems main=$main other=$other');
  int moved;
  if (nItems >= 2) {
    moved = nItems - 1;
  } else {
    // one item (運賃 ¥730): ¥500 of it stays, a second item ¥200 is added and moved -> ¥30 not matched
    await typeInto(t, 'item_amount_0', '500', '');
    await tapKey(t, 'item_add', settleMs: 1000);
    await typeInto(t, 'item_name_1', '高速料金', '');
    await typeInto(t, 'item_amount_1', '200', '');
    moved = 1;
  }
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 600);
  await tapKey(t, 'item_cat_$moved', settleMs: 1200);
  await tapKey(t, 'pick_cat_$other', settleMs: 1500);
  // Design A: the item's category is picked in its line editor; the split preview is on the record behind it
  if (editorOpen()) await closeEditor(t);
  if (nItems < 2 && splitFixed) {
    // the fixed app: the added item has no tax rate (optional field) and the preview still comes; a tax
    // rate typed afterwards re-runs it
    await waitFor(t, () => builtKey('split_preview') || builtKey('split_refused'), 'split preview without tax', seconds: 60);
    await idle(t, 1000);
    await reveal(t, builtKey('split_refused') ? 'split_refused' : 'split_preview');
    final p0 = splitParts();
    log('$tag split without tax: preview=${hasKey('split_preview')} refused=${hasKey('split_refused')} parts=${jsonEncode(p0)}');
    check(hasKey('split_preview') && p0.length == 2, '$tag: split preview shown with the added item\'s tax rate left empty');
    check(hasKey('split_rate_assumed_$moved') && !hasKey('split_rate_unknown'),
        '$tag: the preview says the empty tax rate was assumed (the receipt\'s only rate)');
    await shot(t, '$tag-10a-split-preview-no-tax');
    final s0 = currentSplit(t);
    await typeInto(t, 'item_tax_1', '10', '');
    await idle(t, 3000);
    if (editorOpen()) await closeEditor(t);
    await reveal(t, 'split_preview');
    final p1 = splitParts();
    log('$tag split after tax 10: preview=${hasKey('split_preview')} parts=${jsonEncode(p1)} re-run=${!identical(currentSplit(t), s0)}');
    check(hasKey('split_preview') && p1.length == 2 && currentSplit(t) != null && !identical(currentSplit(t), s0), '$tag: a tax rate typed afterwards re-runs the split preview');
    check(!hasKey('split_rate_assumed_$moved'), '$tag: with the tax rate typed, the rate-assumed note is gone');
  } else if (nItems < 2) {
    // the added item has no tax rate (the field is optional): does the split preview come?
    await idle(t, 8000);
    final shown = hasKey('split_preview') || hasKey('split_refused');
    log('$tag BUGPROBE added item without tax rate, moved to $other: split preview shown=$shown');
    if (!shown) {
      await reveal(t, 'item_add');
      await shot(t, '$tag-10a-no-split-preview-without-tax');
      await typeInto(t, 'item_tax_1', '10', '');
      await idle(t, 3000);
      log('$tag BUGPROBE after tax 10 only: split preview shown=${hasKey('split_preview')}');
      // a changed amount re-runs the preview (retyping the same text does not change it)
      await typeInto(t, 'item_amount_1', '20', '');
      await typeInto(t, 'item_amount_1', '200', '');
    }
  }
  if (editorOpen()) await closeEditor(t);
  await waitFor(t, () => builtKey('split_preview') || builtKey('split_refused'), 'split preview', seconds: 60);
  await reveal(t, builtKey('split_refused') ? 'split_refused' : 'split_preview');
  await idle(t, 600);
  final parts = <String, int>{};
  for (final e in find.byWidgetPredicate((w) => w is Text && w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('split_')).evaluate()) {
    final k = ((e.widget as Text).key as ValueKey<String>).value;
    if (k == 'split_unallocated' || k == 'split_refused' || k == 'split_preview') continue;
    parts[k.substring(6)] = digits((e.widget as Text).data);
  }
  // Design A: "not matched to items" is a record row (title, note, amount): its texts joined
  final unalloc = hasKey('split_unallocated')
      ? find.descendant(of: find.byKey(const ValueKey('split_unallocated')), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data ?? '').join(' ')
      : null;
  log('$tag split preview parts=${jsonEncode(parts)} unallocated="$unalloc" refused=${hasKey('split_refused')}');
  check(hasKey('split_preview') && parts.length == 2 && parts.containsKey(other), '$tag: split preview shows 2 parts incl. $other');
  final partsSum = parts.values.fold<int>(0, (a, b) => a + b);
  check(partsSum == 730 || (unalloc != null && partsSum + digits(unalloc.split(' ').firstWhere((w) => w.contains('¥'), orElse: () => '')) == 730),
      '$tag: split parts (+ not matched) == ¥730');
  if (partsSum != 730) check(unalloc != null, '$tag: "not matched to items" line shown (non-zero)');
  await shot(t, '$tag-10-split-preview');
  final saved3 = await tapSave(t);
  await shot(t, '$tag-11-synth3-saved');
  await okDialogs(t);
  await backToRoot(t);
  check(saved3.contains('Saved'), '$tag: synth3 saved');
  rows = await liveRows();
  final r3 = rows.where((r) => '${r['store']}'.contains('ひばり')).toList();
  log('$tag synth3 rows ${rowsText(r3)}');
  check(r3.length == 2 && r3.every((r) => r['date'] == '2026-05-29'), '$tag: synth3 -> 2 split rows dated 2026-05-29 (edited)');
  check(r3.fold<num>(0, (a, r) => a + (r['amount_jpy'] as num)) == 730, '$tag: synth3 split rows sum to ¥730');
  check(r3.any((r) => r['category'] == other && r['amount_jpy'] == parts[other]), '$tag: the moved item\'s row: $other ${yenText(parts[other] ?? -1)}');
  check(r3.map((r) => r['category']).toSet().containsAll(parts.keys), '$tag: split rows per category == preview ${parts.keys.toList()}');
  check(!m.items.any((i) => !i.history && i.reviewed == null && i.finished && [s1, s3, s1b].contains(i)), '$tag: To review is empty of the batch');

  // ---- 6. Book and Summary
  await assertBookAndSummary(t, m, '$tag-12', '2026-05', expectRows: 3, expectTotal: 2299);
  log('$tag batch journey ms=${clock.elapsedMilliseconds}');
  return (3, 2299);
}
