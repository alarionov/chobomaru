// Build v6 proof, iOS simulator, real model on the CPU with the v3b-clean adapter (tools/v6-sim.sh).
// Synthetic data only: synth1, synth3, synth1b and a receipt rendered here. Two stages on one simulator,
// the app kept installed between them (CHOBO_STAGE):
//   scan:     delete all -> choose 3 photos -> "Approve green" -> synth1 in Book + Summary; synth1b is counted at once (core pass15);
//             synth3 opened, its date edited, saved -> Book; then one more receipt
//             (rendered) processed and left unsaved; the run ends (the app process ends).
//   relaunch: the unsaved receipt is back in "To review" with Save -> one item recategorised -> split preview
//             -> saved -> split rows in Book, both parts in Summary; then Export -> delete all -> Import
//             (scripted picker) -> the Book is identical, incl. source.
// Every step asserts the Book (store rows) and Summary (period document) and logs CHOBO_V6 lines;
// screenshots on "CHOBO_SHOT <name>".
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'scan');
const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const adapterSrc = String.fromEnvironment('CHOBO_ADAPTER_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_V6 $s');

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
  @override
  Future<PickedFile?> pick() async {
    final n = next;
    next = null;
    return n;
  }

  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async => null;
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

Future<void> shot(WidgetTester t, String name) async {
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

Future<void> okDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byKey(const ValueKey('ok')).evaluate().isNotEmpty; i++) {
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

bool hasText(String s) => find.textContaining(s).evaluate().isNotEmpty;

/// Save on the review screen: keyboard down, scrolled into view, one tap; waits for the answer.
Future<String> tapSave(WidgetTester t) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 600);
  await t.scrollUntilVisible(find.byKey(const ValueKey('save')), 200, scrollable: find.byType(Scrollable).first);
  await idle(t, 200);
  await t.tap(find.byKey(const ValueKey('save')));
  await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save answer', seconds: 60);
  final s = dialogText();
  log('save dialog: $s');
  return s;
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
    [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live') r];

List<String> rowKeys(List<Map<String, Object?>> rows) => [
      for (final r in rows)
        if ((r['state'] ?? 'live') == 'live')
          '${r['date']}|${r['category']}|${r['currency']}|${r['amount_jpy']}|${r['payment_method']}|${r['store']}|${r['status']}|${r['source']}'
    ]..sort();

/// The Summary's month document (the core's), for [ym].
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
  runApp(ChoboApp(model: m, imageSource: src));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init', seconds: 300);
  await skipOnboarding(t);
  return m;
}

Future<void> showBookAndSummary(WidgetTester t, String tag) async {
  await tapKey(t, 'tab_book', settleMs: 1500);
  await shot(t, '$tag-book');
  await tapKey(t, 'tab_summary', settleMs: 2000);
  await shot(t, '$tag-summary');
  await tapKey(t, 'tab_scan', settleMs: 800);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('v6 $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final src = ScriptedSource();
    final tmp = Directory('${(await getTemporaryDirectory()).path}/v6')..createSync(recursive: true);
    String copy(String n, String as) => (File('$imagesDir/$n.jpg').copySync('${tmp.path}/$as')).path;

    if (stage == 'scan') {
      Directory('${docs.path}/models').createSync(recursive: true);
      final link = Link('${docs.path}/models/$modelFileName');
      if (!link.existsSync()) link.createSync(modelSrc);
      File(adapterSrc).copySync('${docs.path}/models/$adapterFileName');
      final m = await start(t, src);
      await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
      log('load: ${m.loadInfo.split('\n').first}; format=${m.extractFormat}');

      // ---- delete all
      await m.wipe(dataset: true, book: true, exportedFirst: false);
      await waitFor(t, () => BookStore.current != null, 'book reopened');
      check((await liveRows()).isEmpty && m.items.isEmpty && m.history.isEmpty, 'delete all: empty book and scan list');

      // ---- choose 3 photos at once
      src.next.addAll([copy('synth1', 'synth1.jpg'), copy('synth3', 'synth3.jpg'), copy('synth1b', 'synth1b.jpg')]);
      await tapKey(t, 'pick', settleMs: 1500);
      await waitFor(t, () => m.items.length == 3 && !m.busy && m.items.every((i) => i.finished), 'three receipts');
      for (final n in ['synth1.jpg', 'synth3.jpg', 'synth1b.jpg']) {
        final it = byName(m, n)!;
        final rc = (it.result?['receipt'] as Map?) ?? const {};
        log('RESULT $n ${it.status} ${rc['merchant']} ${it.result?['date_iso']} ${rc['total']} category=${m.categoryOf(it)}');
      }
      await shot(t, '01-to-review');
      final green = m.approvable(all: false).length;
      log('approve green count=$green all=${m.approvable(all: true).length}');
      check(hasText('Approve green ($green)'), 'the bulk buttons show their counts');

      // ---- Approve green: synth1 and synth1b (the same receipt) both count at once (core pass15: count everything);
      // the copy is resolved later in Book > Find duplicates
      await tapKey(t, 'approve_green', settleMs: 2500);
      await waitFor(t, () => hasText('saved'), 'approval snackbar', seconds: 60);
      await shot(t, '02-approved-green');
      var rows = await liveRows();
      log('ROWS ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source']]).toList())}');
      final s1 = byName(m, 'synth1.jpg')!, s1b = byName(m, 'synth1b.jpg')!;
      check(s1.reviewed == 'saved' && rows.isNotEmpty && rows.first['amount_jpy'] == 1569, 'synth1 approved: a ¥1,569 row in the Book');
      check(s1b.reviewed == 'saved' && rows.length == 2, 'synth1b (the same receipt) counted at once, no question');
      final ym = '${rows.first['date']}'.substring(0, 7);
      await m.setPref('book_month', ym);
      final doc = await month(ym);
      log('SUMMARY $ym total=${doc['total']} by_category=${jsonEncode(doc['by_category'])}');
      check(jsonEncode(doc).contains('1569'), 'Summary month document counts the ¥1,569');
      await showBookAndSummary(t, '03');

      // ---- synth3: open, edit the date, save -> Book
      final s3 = byName(m, 'synth3.jpg')!;
      await tapKey(t, 'item_${s3.imagePath}', settleMs: 1500);
      await shot(t, '05-synth3-review');
      await setField(t, 'date', '2026-05-29');
      await idle(t, 500);
      final saved3 = await tapSave(t);
      await shot(t, '06-synth3-saved');
      await okDialogs(t);
      await backToRoot(t);
      rows = await liveRows();
      log('ROWS ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source']]).toList())}');
      check(saved3.contains('Saved') && rows.length == 3 && rows.any((r) => r['date'] == '2026-05-29'), 'synth3 edited (date) and saved: in the Book');
      await showBookAndSummary(t, '07');

      // ---- one more receipt, left unsaved; this run ends here (the app process with it)
      final r4 = '${tmp.path}/receipt4.png';
      await t.runAsync(() => renderReceipt(r4));
      src.next.add(r4);
      await tapKey(t, 'pick', settleMs: 1500);
      await waitFor(t, () => byName(m, 'receipt4.png')?.finished == true && !m.busy, 'receipt4');
      final it4 = byName(m, 'receipt4.png')!;
      final rc4 = (it4.result?['receipt'] as Map?) ?? const {};
      log('RESULT receipt4 ${it4.status} ${rc4['merchant']} ${it4.result?['date_iso']} ${rc4['total']} items=${jsonEncode(rc4['items'])}');
      check(it4.reviewed == null && File('${it4.datasetDir}/result.json').existsSync() && !File('${it4.datasetDir}/final.json').existsSync(),
          'receipt4 finished and left unsaved (no final.json)');
      await shot(t, '08-receipt4-unsaved');
      File('${docs.path}/v6-receipt4.txt').writeAsStringSync(it4.datasetDir!);
    } else {
      // ---- relaunch: the unsaved receipt is back in To review, with Save
      final m = await start(t, src);
      final dir4 = File('${docs.path}/v6-receipt4.txt').readAsStringSync().trim();
      // by folder name: the app container's path may change between launches
      final it4 = m.items.where((i) => i.datasetDir!.split('/').last == dir4.split('/').last).firstOrNull;
      log('RELAUNCH items=${m.items.map((i) => '${i.datasetDir!.split('/').last}:${i.status}').toList()} history=${m.history.length}');
      check(it4 != null && !it4.history && it4.reviewed == null, 'relaunch: receipt4 is in To review (not read-only history)');
      await idle(t, 1500);
      await shot(t, '09-relaunch-to-review');
      final before = await liveRows();
      await tapKey(t, 'item_${it4!.imagePath}', settleMs: 1500);
      check(find.byKey(const ValueKey('save')).evaluate().isNotEmpty, 'receipt4 opens the review screen with Save');
      // the receipt's own item count (the list is lazy: off-screen chips are not built)
      final nItems = ((it4.result?['receipt'] as Map?)?['items'] as List?)?.length ?? 0;
      log('receipt4 items=$nItems');
      check(nItems >= 2, 'receipt4 has two items to split');
      check(find.byKey(const ValueKey('split_preview')).evaluate().isEmpty, 'one category: no split mentioned');
      if (nItems >= 2) {
        // the last item to another category
        final main = m.categoryOf(it4);
        final other = main == 'daily_goods' ? 'hobbies' : 'daily_goods';
        FocusManager.instance.primaryFocus?.unfocus();
        await reveal(t, 'item_cat_${nItems - 1}'); // opens the item's editor
        await tapKey(t, 'item_cat_${nItems - 1}', settleMs: 1000);
        await tapKey(t, 'pick_cat_$other', settleMs: 2000);
        await closeEditor(t);
        await t.scrollUntilVisible(find.byKey(const ValueKey('split_preview')), 200, scrollable: find.byType(Scrollable).first);
        await shot(t, '10-split-preview');
        check(find.byKey(const ValueKey('split_preview')).evaluate().isNotEmpty, 'split preview shown before saving');
      }
      final ans = await tapSave(t);
      await shot(t, '11-receipt4-saved');
      await okDialogs(t);
      await backToRoot(t);
      final after = await liveRows();
      final added = after.where((r) => !before.any((b) => b['row_id'] == r['row_id'])).toList();
      log('ADDED ${jsonEncode(added.map((r) => [r['row_id'], r['date'], r['store'], r['amount_jpy'], r['category'], r['source']]).toList())}');
      check(ans.contains('Saved') && added.isNotEmpty, 'receipt4 saved after the relaunch: in the Book');
      if (nItems >= 2) {
        check(added.length == 2 && added.map((r) => r['category']).toSet().length == 2, 'a split row per category in the Book');
        final ym = '${added.first['date']}'.substring(0, 7);
        await m.setPref('book_month', ym);
        await m.setPref('summary_period', {'kind': 'month', 'anchor': ym});
        final doc = await month(ym);
        final byCat = jsonEncode(doc['by_category']);
        log('SUMMARY $ym by_category=$byCat');
        check(added.every((r) => byCat.contains('"${r['category']}"')), 'Summary by category shows both parts');
      }
      await showBookAndSummary(t, '12');

      // ---- chat: "what is happening with my scans" -> get_app_status (read only, runs at once)
      await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
      final rowsBeforeChat = await liveRows();
      await tapKey(t, 'tab_chat', settleMs: 800);
      final input = find.byKey(const ValueKey('chat_input'));
      t.widget<TextField>(input).controller!.text = 'What is happening with my scans?';
      await idle(t, 200);
      await tapKey(t, 'chat_send', settleMs: 300);
      bool thinking() => find.byKey(const ValueKey('chat_thinking')).evaluate().isNotEmpty;
      await waitFor(t, () => !thinking(), 'chat turn', seconds: 900);
      await idle(t, 800);
      FocusManager.instance.primaryFocus?.unfocus();
      await shot(t, '12c-chat-app-status');
      final called = hasText('Check the app status');
      final texts = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().where((x) => x.length > 20).toList();
      log('CHAT texts=${jsonEncode(texts.take(12).toList())}');
      check(called, 'chat: get_app_status was called for "what is happening with my scans"');
      check(jsonEncode(rowKeys(await liveRows())) == jsonEncode(rowKeys(rowsBeforeChat)), 'chat: the book is unchanged');
      await tapKey(t, 'tab_scan', settleMs: 500);

      // ---- export -> delete all -> import -> identical
      final x = defaultExchange(m)!;
      final rowsBefore = await BookStoreExchange(BookStore.current!).opList({'op': 'rows', 'all': true});
      final file = await x.buildExport();
      final pkg = await x.decode(PickedFile(file.name, file.bytes));
      log('EXPORT ${file.name} bytes=${file.bytes.length} members=${jsonEncode(pkg.meta['members'])}');
      check(jsonEncode(pkg.meta['members']).contains('rows.json'), 'the export zip carries rows.json');
      await m.wipe(dataset: true, book: true, exportedFirst: true);
      await waitFor(t, () => BookStore.current != null, 'book reopened');
      check((await liveRows()).isEmpty, 'delete all: empty book');
      await tapKey(t, 'tab_book', settleMs: 1200);
      await shot(t, '13-book-empty');
      exchangeFiles = ScriptedFiles()..next = PickedFile(file.name, file.bytes);
      await tapKey(t, 'tab_settings', settleMs: 1200);
      await tapKey(t, 'exchange_import', settleMs: 2500);
      await waitFor(t, () => find.byKey(const ValueKey('import_confirm')).evaluate().isNotEmpty, 'preview', seconds: 60);
      await shot(t, '14-import-preview');
      await tapKey(t, 'import_confirm', settleMs: 2500);
      final rowsAfter = await BookStoreExchange(BookStore.current!).opList({'op': 'rows', 'all': true});
      log('BEFORE ${jsonEncode(rowKeys(rowsBefore))}');
      log('AFTER  ${jsonEncode(rowKeys(rowsAfter))}');
      check(jsonEncode(rowKeys(rowsAfter)) == jsonEncode(rowKeys(rowsBefore)), 'the Book is identical after export -> delete all -> import (incl. source)');
      await showBookAndSummary(t, '15-restored');
    }
    log('FAILURES ${jsonEncode(failures)}');
    log('done $stage');
    expect(failures, isEmpty);
  });
}
