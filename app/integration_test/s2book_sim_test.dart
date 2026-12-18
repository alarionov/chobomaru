// Snapshot 2 (Book, Scan, adapter), iOS simulator, real model on the CPU (tools/s2book-sim.sh).
// Synthetic data only. Before the first launch, Documents gets: pass-1 receipt folders + a stray image in
// dataset/ (CHOBO_SEED), the model (symlink) and the student adapter at models/adapter.gguf (symlink).
//  1. Scan history lists the seeded folders (read only; they are byte-compared at the end).
//  2. Adapter ON: synth1, synth3, synth1b (fields, decision, extract ms, tokens, adapter fields in
//     result.json + meta.json); one chat turn (must report adapter_applied false); Developer info.
//  3. Adapter OFF in the same app session (model unloaded, adapter moved aside, reloaded): the same 3.
//  4. Book: Save synth1 -> Book row (payment label) -> Edit amount + category -> Undo -> Edit again ->
//     Book and Summary show the edit (core figures logged); Add button vs totals bar rectangles.
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/main.dart' as app;
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/display_names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'sim_common.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const adapterSrc = String.fromEnvironment('CHOBO_ADAPTER_SRC');
const seedDir = String.fromEnvironment('CHOBO_SEED');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

/// `settings`: only launch with the adapter and show Settings > Developer (adapter line), then stop.
const part = String.fromEnvironment('CHOBO_S2_PART');

// ignore: avoid_print
void log(String s) => print('CHOBO_S2 $s');

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 1800, bool must = true}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      if (must) fail('timeout waiting for $what');
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump();
  }
  return true;
}

Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 400);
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

Map<String, String> listing(Directory d) => {
      if (d.existsSync())
        for (final e in d.listSync(recursive: true, followLinks: false).whereType<File>())
          e.path.substring(d.path.length + 1): '${e.lengthSync()}:${e.lastModifiedSync().millisecondsSinceEpoch}'
    };

void copyTree(Directory from, Directory to) {
  for (final e in from.listSync(recursive: true, followLinks: false)) {
    final rel = e.path.substring(from.path.length + 1);
    if (e is Directory) Directory('${to.path}/$rel').createSync(recursive: true);
    if (e is File) {
      File('${to.path}/$rel').parent.createSync(recursive: true);
      e.copySync('${to.path}/$rel');
    }
  }
}

Finder byKeyPrefix(String p) => find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith(p));

AppLocalizations loc(WidgetTester t) => AppLocalizations.of(t.element(find.byType(app.HomePage, skipOffstage: false)))!;

String ymOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

Future<void> bookMonth(WidgetTester t, String ym) async {
  final l = loc(t);
  await tap(t, find.byKey(const Key('book-month-label')));
  final want = int.parse(ym.substring(0, 4));
  for (var i = 0; i < 20; i++) {
    final shown = (t.widget<Text>(find.byKey(const Key('book-picker-year'))).data ?? '').replaceAll(RegExp(r'\D'), '');
    final y = int.tryParse(shown) ?? want;
    if (y == want) break;
    await tap(t, find.byTooltip(y > want ? l.bookPrevYear : l.bookNextYear), settleMs: 300);
  }
  await tap(t, find.byKey(Key('book-picker-m${int.parse(ym.substring(5, 7))}')), settleMs: 1500);
}

Future<void> dismissDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
    final ok = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
    if (ok.evaluate().isEmpty) break;
    await tap(t, ok.last);
  }
}

Future<void> backToRoot(WidgetTester t) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
}

/// One receipt on the app's processing path; returns its measurement line.
Future<Map<String, Object?>> measure(WidgetTester t, app.AppModel m, String src, String as, String phase) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/s2')..createSync(recursive: true);
  final path = '${tmp.path}/$as';
  File(src).copySync(path);
  var done = false;
  m.processPaths([path]).whenComplete(() => done = true);
  await waitFor(t, () => done, 'process $as');
  final it = m.items.first;
  final r = it.result ?? const {};
  final rc = (r['receipt'] as Map?) ?? const {};
  final model = (r['model'] as Map?) ?? const {};
  final u = (model['usage'] as Map?) ?? const {};
  final tm = (model['timings'] as Map?) ?? const {};
  Map meta = const {};
  try {
    meta = jsonDecode(File('${it.datasetDir}/meta.json').readAsStringSync()) as Map;
  } catch (_) {}
  final out = <String, Object?>{
    'phase': phase,
    'image': src.split('/').last,
    'decision': it.status,
    'reasons': r['reasons'],
    'shop': rc['merchant'] ?? rc['store'],
    'date': r['date_iso'],
    'total': rc['total'],
    'items': (rc['items'] as List?)?.length,
    'registration': rc['registration_number'],
    'ocr_ms': it.ocrMs,
    'extract_ms': it.extractMs,
    'prompt_tokens': u['prompt_tokens'],
    'cached_tokens': u['cached_tokens'],
    'gen_tokens': u['completion_tokens'],
    'tok_s': tm['predicted_per_second'],
    'result_adapter': r['adapter'],
    'result_adapter_applied': r['adapter_applied'],
    'result_adapter_sha256': (r['adapter_sha256'] as String?)?.substring(0, 16),
    'meta_adapter': meta['adapter'],
    'meta_adapter_applied': meta['adapter_applied'],
    'error': it.error,
  };
  log('MEASURE ${jsonEncode(out)}');
  return out;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('snapshot 2 book/scan/adapter', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    log('docs=${docs.path}');
    // ---- seed: pass-1 folders, stray image, model + adapter
    copyTree(Directory(seedDir), docs);
    Directory('${docs.path}/models').createSync(recursive: true);
    final modelLink = Link('${docs.path}/models/${app.modelFileName}');
    if (!modelLink.existsSync()) modelLink.createSync(modelSrc);
    final adapterLink = Link('${docs.path}/models/${app.adapterFileName}');
    if (!adapterLink.existsSync()) adapterLink.createSync(adapterSrc);
    final seeded = listing(Directory('${docs.path}/dataset'));
    log('seed dataset files=${seeded.length} folders=${Directory('${docs.path}/dataset').listSync().whereType<Directory>().length}');

    await app.main();
    await t.pump();
    final m = t.widget<app.ChoboApp>(find.byType(app.ChoboApp)).model;
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
    await dismissDialogs(t);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
    log('load (adapter on): ${m.loadInfo.split('\n').first}');
    log('adapterInfo: ${m.adapterInfo}');
    final metricsOn = jsonDecode(await m.runtime!.metrics()) as Map;
    log('metrics adapter_sha256=${metricsOn['adapter_sha256']} adapter=${metricsOn['adapter']} adapter_applied=${metricsOn['adapter_applied']}');

    // ---- 1. Scan history
    await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 1000);
    log('HISTORY ${m.history.length} entries: ${m.history.map((p) => '${p.datasetDir!.split('/').last}:${p.status}').toList()}');
    log('history tiles visible=${byKeyPrefix('history_').evaluate().length} interrupted=${m.interrupted.length}');
    await shot(t, '10-scan-history');
    if (m.history.isNotEmpty) {
      final f = find.byKey(ValueKey('history_${m.history.first.datasetDir}'));
      await t.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
      await tap(t, f, settleMs: 1200);
      log('history result page: note=${find.byKey(const ValueKey('history_note')).evaluate().length} '
          'correct=${find.byKey(const ValueKey('correct')).evaluate().length} save=${find.byKey(const ValueKey('save')).evaluate().length}');
      await shot(t, '11-history-result');
      await backToRoot(t);
    }

    // ---- Developer info (Settings)
    m.developer.value = true;
    await tap(t, find.byKey(const ValueKey('tab_settings')), settleMs: 1000);
    final dev = find.byKey(const ValueKey('dev_adapter'));
    try {
      await t.scrollUntilVisible(dev, 200, scrollable: find.byType(Scrollable).first, maxScrolls: 80);
      await idle(t, 500);
    } catch (e) {
      log('settings scroll: $e');
    }
    log('settings dev_adapter visible=${dev.evaluate().length} text="${dev.evaluate().isEmpty ? '' : (t.widget<SelectableText>(dev).data)}"');
    await shot(t, '12-settings-developer-adapter');
    if (part == 'settings') return;

    // ---- 2. adapter ON
    await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 800);
    final rows = <Map<String, Object?>>[];
    rows.add(await measure(t, m, '$imagesDir/synth1.jpg', 'synth1-on.jpg', 'on'));
    final savedPath = m.items.first.imagePath;
    rows.add(await measure(t, m, '$imagesDir/synth3.jpg', 'synth3-on.jpg', 'on'));
    rows.add(await measure(t, m, '$imagesDir/synth1b.jpg', 'synth1b-on.jpg', 'on'));
    // the result page's developer strip for the last one
    await tap(t, find.byKey(ValueKey('item_${m.items.first.imagePath}')), settleMs: 1200);
    final strip = find.byKey(const ValueKey('debug_strip'));
    if (strip.evaluate().isNotEmpty) await t.scrollUntilVisible(strip, 300, scrollable: find.byType(Scrollable).first);
    log('debug strip: ${find.descendant(of: strip, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).where((s) => s != null && s.startsWith('adapter')).toList()}');
    await shot(t, '20-result-developer-adapter-on');
    await backToRoot(t);

    // chat with the adapter present: must run on the base weights
    try {
      final c0 = DateTime.now();
      final res = jsonDecode(await m.engine!.chatTurn({
        'request': {
          'messages': [
            {'role': 'user', 'content': 'こんにちは。一言で返事してください。'}
          ],
          'max_tokens': 16,
        },
      })) as Map;
      log('CHAT adapter=${res['adapter']} adapter_applied=${res['adapter_applied']} adapter_sha256=${(res['adapter_sha256'] as String?)?.substring(0, 16)} '
          'content="${'${res['content']}'.replaceAll('\n', ' ')}" ms=${DateTime.now().difference(c0).inMilliseconds} usage=${res['usage']}');
    } catch (e) {
      log('CHAT failed: $e');
    }
    final metricsAfterChat = jsonDecode(await m.runtime!.metrics()) as Map;
    log('metrics after chat: adapter_applied=${metricsAfterChat['adapter_applied']} counters=${metricsAfterChat['counters']}');

    // ---- 3. adapter OFF (same session): unload, move the adapter aside, load again
    m.modelLoaded = false;
    await m.engine!.unloadModel();
    final aside = '${docs.path}/adapter.off';
    adapterLink.renameSync(aside);
    await m.load();
    log('load (adapter off): loaded=${m.modelLoaded} ${m.loadInfo.split('\n').first}; adapterInfo=${m.adapterInfo}');
    final metricsOff = jsonDecode(await m.runtime!.metrics()) as Map;
    log('metrics adapter_sha256=${metricsOff['adapter_sha256']} adapter=${metricsOff['adapter']}');
    rows.add(await measure(t, m, '$imagesDir/synth1.jpg', 'synth1-off.jpg', 'off'));
    rows.add(await measure(t, m, '$imagesDir/synth3.jpg', 'synth3-off.jpg', 'off'));
    rows.add(await measure(t, m, '$imagesDir/synth1b.jpg', 'synth1b-off.jpg', 'off'));
    await shot(t, '21-scan-after-measurements');
    log('TABLE ${jsonEncode(rows)}');

    // ---- 4. Book: save synth1 (adapter-on run) -> edit -> undo -> edit -> Book + Summary
    final l = loc(t);
    final it = m.items.firstWhere((p) => p.imagePath == savedPath);
    await t.scrollUntilVisible(find.byKey(ValueKey('item_$savedPath')), 300, scrollable: find.byType(Scrollable).first);
    await tap(t, find.byKey(ValueKey('item_$savedPath')), settleMs: 1200);
    if (find.byKey(const ValueKey('save')).evaluate().isEmpty) await tap(t, find.byKey(const ValueKey('correct')), settleMs: 1200);
    await tap(t, find.byKey(const ValueKey('save')), settleMs: 300);
    await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save dialog', seconds: 60);
    await idle(t, 500);
    log('save dialog: ${find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' | ')}');
    await shot(t, '30-saved');
    await dismissDialogs(t);
    await backToRoot(t);

    final date = DateTime.tryParse('${it.result?['date_iso']}') ?? DateTime.now();
    await tap(t, find.byKey(const ValueKey('tab_book')), settleMs: 1500);
    if (ymOf(date) != ymOf(DateTime.now())) await bookMonth(t, ymOf(date));
    await idle(t, 1000);
    final all = await BookStore.current!.rows(start: '${ymOf(date)}-01', end: '${ymOf(date)}-31');
    final row = all.firstWhere((r) => r['source'] == 'receipt' && r['state'] == 'live');
    final id = row['row_id'] as String;
    log('BOOK row before: ${jsonEncode(row)}');
    final pm = await BookStore.current!.paymentMethods();
    log('payment_methods: ${pm.map((p) => '${p['id']}=${p['label']}').toList()}');
    final rowFinder = find.byKey(ValueKey('book-row-$id'));
    log('row subtitle: ${find.descendant(of: rowFinder, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList()}');
    final fab = t.getRect(find.byKey(const Key('book-add')));
    final pend = t.getRect(find.byKey(const Key('book-pending')));
    final bar = t.getRect(find.byKey(const Key('book-totals')));
    log('FAB $fab pending $pend totals $bar overlap=${fab.overlaps(pend) || fab.overlaps(bar)}');
    await shot(t, '31-book-row-labels-fab');
    await tap(t, rowFinder, settleMs: 2000);
    log('detail payment="${t.widget<Text>(find.byKey(const Key('detail-payment'))).data}" image=${find.byKey(const Key('detail-image')).evaluate().length} file_sha256=${row['file_sha256']}');
    await shot(t, '32-detail');

    final oldAmount = row['amount_jpy'] as int;
    final monthBefore = await BookStore.current!.month(date);
    Future<void> edit(int amount, String categoryLabel, String shotName) async {
      final e = find.byKey(const Key('detail-edit'));
      await t.scrollUntilVisible(e, 300, scrollable: find.byType(Scrollable).last);
      await tap(t, e, settleMs: 1200);
      await t.enterText(find.byKey(const Key('manual-amount')), '$amount');
      await tap(t, find.byKey(const Key('manual-category')));
      await tap(t, find.text(categoryLabel).last);
      FocusManager.instance.primaryFocus?.unfocus();
      await idle(t, 300);
      await shot(t, shotName);
      await tap(t, find.byKey(const Key('manual-save')), settleMs: 2000);
    }

    await edit(oldAmount + 111, categoryName(l, 'daily_goods', '日用雑貨'), '33-edit-form');
    final afterEdit = (await BookStore.current!.rows(start: '${ymOf(date)}-01', end: '${ymOf(date)}-31')).firstWhere((r) => r['row_id'] == id);
    log('EDIT1 row: amount ${afterEdit['amount_jpy']} category ${afterEdit['category']} snack=${find.text(l.bookEdited).evaluate().length} undo=${find.text(l.bookUndo).evaluate().length}');
    await shot(t, '34-book-after-edit');
    final undo = find.text(l.bookUndo);
    if (undo.evaluate().isNotEmpty) {
      await tap(t, undo, settleMs: 1500);
      final afterUndo = (await BookStore.current!.rows(start: '${ymOf(date)}-01', end: '${ymOf(date)}-31')).firstWhere((r) => r['row_id'] == id);
      log('UNDO row: amount ${afterUndo['amount_jpy']} category ${afterUndo['category']} (before: $oldAmount ${row['category']})');
      await shot(t, '35-book-after-undo');
    } else {
      log('UNDO action not visible');
    }
    await tap(t, find.byKey(ValueKey('book-row-$id')), settleMs: 1500);
    await edit(oldAmount + 222, categoryName(l, 'daily_goods', '日用雑貨'), '36-edit-form-2');
    await idle(t, 1000);
    final after2 = (await BookStore.current!.rows(start: '${ymOf(date)}-01', end: '${ymOf(date)}-31')).firstWhere((r) => r['row_id'] == id);
    final monthAfter = await BookStore.current!.month(date);
    log('EDIT2 row: amount ${after2['amount_jpy']} category ${after2['category']}; month total ${monthBefore['total']} -> ${monthAfter['total']}; '
        'by_category before ${jsonEncode(monthBefore['by_category'])} after ${jsonEncode(monthAfter['by_category'])}');
    log('book row text after: ${find.descendant(of: find.byKey(ValueKey('book-row-$id')), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList()}');
    log('book total text: ${t.widget<Text>(find.byKey(const Key('book-total'))).data}');
    await shot(t, '37-book-after-edit-2');
    try {
      log('outcomes edit: ${(await BookStore.current!.op({'op': 'outcomes'})).entries.where((e) => e.key.startsWith('edit-')).map((e) => '${e.key}=${e.value}').toList()}');
    } catch (e) {
      log('outcomes failed: $e');
    }

    await tap(t, find.byKey(const ValueKey('tab_summary')), settleMs: 1500);
    final now = DateTime.now();
    final back = (now.year - date.year) * 12 + now.month - date.month;
    for (var i = 0; i < back; i++) {
      await tap(t, find.byTooltip(l.summaryPrev), settleMs: 600);
    }
    await idle(t, 1500);
    String fmt(Object? v) => '$v'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (x) => '${x[1]},');
    log('SUMMARY month ${ymOf(date)} core total=${monthAfter['total']} visible=${find.textContaining(fmt(monthAfter['total'])).evaluate().length} '
        'by_payment_method=${jsonEncode(monthAfter['by_payment_method'])} cash label visible=${find.textContaining(paymentName(l, 'cash', '現金')).evaluate().length}');
    await shot(t, '38-summary-after-edit');
    if (find.textContaining(paymentName(l, 'cash', '現金')).evaluate().isNotEmpty) {
      await t.scrollUntilVisible(find.textContaining(paymentName(l, 'cash', '現金')).first, 300, scrollable: find.byType(Scrollable).first);
      await shot(t, '39-summary-payment');
    }

    // ---- the seeded folders are untouched
    final now2 = listing(Directory('${docs.path}/dataset'));
    final changed = [for (final e in seeded.entries) if (now2[e.key] != e.value) e.key];
    log('SEED untouched=${changed.isEmpty} changed=$changed');
    log('done');
  });
}
