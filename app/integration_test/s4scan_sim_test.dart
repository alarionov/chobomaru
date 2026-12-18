// Step 2 (scan flow polish), iOS simulator, real model on the CPU with the frozen v1 adapter
// (tools/s4scan-sim.sh). Synthetic data only: synth1, synth3, synth1b and a text page rendered here.
// The simulator has no camera: a scripted ImageSource hands the Scan tab's "Take photo" loop the files,
// so the real UI path runs (Take photo -> Take another? -> queue -> To review -> review -> Save).
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/screens/scan/receipt_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const adapterSrc = String.fromEnvironment('CHOBO_ADAPTER_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_S4 $s');

/// The "camera": each capture returns the next file.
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

/// Save on the review screen: the keyboard down (the autofocused field raises it), scrolled into view, one tap.
Future<void> tapSave(WidgetTester t) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 600);
  await t.scrollUntilVisible(find.byKey(const ValueKey('save')), 200, scrollable: find.byType(Scrollable).first);
  await idle(t, 200);
  await t.tap(find.byKey(const ValueKey('save')));
  await idle(t, 300);
}

Future<void> okDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byKey(const ValueKey('ok')).evaluate().isNotEmpty; i++) {
    await tap(t, find.byKey(const ValueKey('ok')));
  }
}

Future<void> backToRoot(WidgetTester t) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
}

String dialogText(WidgetTester t) => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(Text))
    .evaluate()
    .map((e) => (e.widget as Text).data)
    .whereType<String>()
    .join(' | ');

/// A synthetic non-receipt: a page of plain prose (no amounts, no totals), rendered to PNG.
Future<void> renderTextPage(String path) async {
  const w = 1200.0, h = 1600.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFFFFFFF));
  const lines = [
    'Notes from the garden walk',
    'The roses by the gate are in bloom again',
    'Remember to water the herbs in the evening',
    'The bench under the maple needs new paint',
    'Bring the blue watering can from the shed',
    'Ask about the bulbs for next spring',
    'Leave the side door open for the cat',
  ];
  var y = 90.0;
  for (final s in lines) {
    final p = (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 46))
          ..pushStyle(ui.TextStyle(color: const Color(0xFF111111)))
          ..addText(s))
        .build()
      ..layout(const ui.ParagraphConstraints(width: w - 140));
    c.drawParagraph(p, Offset(70, y));
    y += p.height + 60;
  }
  final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  File(path).writeAsBytesSync(png!.buffer.asUint8List());
}

/// Per-receipt record: stage times (from the app's own stopwatches) and when it ran.
final runs = <String, Map<String, Object?>>{};

/// Polls the queue: logs each stage change with its time (ms since the run started).
void watchStages(AppModel m, Stopwatch clock) {
  final last = <Processed, ProcessStage>{};
  void tick() {
    for (final it in m.items) {
      if (last[it] == it.stage) continue;
      last[it] = it.stage;
      final name = it.imagePath.split('/').last;
      log('STAGE t=${clock.elapsedMilliseconds} $name ${it.stage.name} ${it.status}');
      final r = runs.putIfAbsent('$name#${identityHashCode(it)}', () => {'image': name});
      if (it.stage == ProcessStage.reading) r['start_ms'] = clock.elapsedMilliseconds;
      if (it.stage == ProcessStage.done) {
        r
          ..['end_ms'] = clock.elapsedMilliseconds
          ..['status'] = it.status
          ..['ocr_ms'] = it.ocrMs
          ..['extract_ms'] = it.extractMs
          ..['total_ms'] = it.totalMs
          ..['checking_ms'] = it.result?['model'] == null ? null : it.totalMs - it.ocrMs - it.extractMs;
      }
    }
  }

  m.addListener(tick);
}

/// Take photo -> (Take another? yes)* -> done, with the scripted camera.
Future<void> shoot(WidgetTester t, ScriptedSource src, List<String> paths) async {
  src.next.addAll(paths);
  await tap(t, find.byKey(const ValueKey('take_photo')));
  for (var i = 1; i < paths.length; i++) {
    await tap(t, find.byKey(const ValueKey('scan_another')));
  }
  await tap(t, find.byKey(const ValueKey('scan_done')));
}

Processed item(AppModel m, String name) => m.items.firstWhere((i) => i.imagePath.endsWith('/$name'));

void logResult(Processed it) {
  final r = it.result ?? const {};
  final rc = (r['receipt'] as Map?) ?? const {};
  log('RESULT ${jsonEncode({
        'image': it.imagePath.split('/').last,
        'status': it.status,
        'reasons': r['reasons'],
        'shop': rc['merchant'],
        'date': r['date_iso'],
        'total': rc['total'],
        'registration_number': rc['registration_number'],
        'registration_number_source': r['registration_number_source'],
        'registration_line': r['registration_line'],
        'has_registration_keys': r.containsKey('registration_number_source'),
        'format': r['format'],
        'adapter_sha256': (r['adapter_sha256'] as String?)?.substring(0, 16),
        'ocr_ms': it.ocrMs,
        'extract_ms': it.extractMs,
        'total_ms': it.totalMs,
        'not_receipt': r['not_receipt'],
        'request_json': it.datasetDir == null ? null : File('${it.datasetDir}/request.json').existsSync(),
      })}');
  final lines = [for (final l in (it.ocr?['lines'] as List?) ?? const []) '${(l as Map)['text']}'];
  log('OCR ${it.imagePath.split('/').last} ${jsonEncode(lines)} gate=${receiptGate(lines)?.toJson()}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('step 2 scan flow', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final clock = Stopwatch()..start();
    final docs = await getApplicationDocumentsDirectory();
    log('docs=${docs.path}');
    Directory('${docs.path}/models').createSync(recursive: true);
    final modelLink = Link('${docs.path}/models/$modelFileName');
    if (!modelLink.existsSync()) modelLink.createSync(modelSrc);
    File(adapterSrc).copySync('${docs.path}/models/$adapterFileName'); // the frozen v1 reader
    final tmp = Directory('${(await getTemporaryDirectory()).path}/s4')..createSync(recursive: true);
    String copy(String n, String as) => (File('$imagesDir/$n.jpg').copySync('${tmp.path}/$as')).path;
    final page = '${tmp.path}/text-page.png';
    await t.runAsync(() => renderTextPage(page));
    log('rendered ${File(page).lengthSync()} bytes');

    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
    await skipOnboarding(t);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
    log('load: ${m.loadInfo.split('\n').first}');
    log('adapterInfo: ${m.adapterInfo}; extractFormat=${m.extractFormat}; gpu_layers=${m.effectiveGpuLayers}');
    watchStages(m, clock);

    // ---- 1. shoot 2 receipts in a row, then a 3rd while the queue is busy
    await shoot(t, src, [copy('synth1', 'synth1.jpg'), copy('synth3', 'synth3.jpg')]);
    await waitFor(t, () => item(m, 'synth1.jpg').stage == ProcessStage.understanding, 'synth1 extract', seconds: 120);
    await shot(t, '01-queue-two');
    await shoot(t, src, [copy('synth1b', 'synth1b.jpg')]);
    log('appended while busy: busy=${m.busy} queued=${m.queued.map((i) => i.imagePath.split('/').last).toList()}');
    await shot(t, '02-queue-appended');
    await waitFor(t, () => !m.busy && m.items.every((i) => i.finished), 'three receipts');
    for (final n in ['synth1.jpg', 'synth3.jpg', 'synth1b.jpg']) {
      logResult(item(m, n));
    }
    await shot(t, '03-to-review');

    // ---- 2. synth3 (ask): sentence + focused field
    await tap(t, find.byKey(ValueKey('item_${item(m, 'synth3.jpg').imagePath}')), settleMs: 1500);
    final decision = t.widget<Text>(find.byKey(const ValueKey('decision_text'))).data;
    final focusCtx = FocusManager.instance.primaryFocus?.context;
    String? focusedKey;
    focusCtx?.visitAncestorElements((e) {
      final k = e.widget.key;
      if (k is ValueKey<String> && e.widget is TextField) {
        focusedKey = k.value;
        return false;
      }
      return true;
    });
    log('synth3 review: decision="$decision" focused=$focusedKey');
    await shot(t, '04-review-synth3-ask');
    await backToRoot(t);

    // ---- 3. synth1: save in one tap
    await tap(t, find.byKey(ValueKey('item_${item(m, 'synth1.jpg').imagePath}')), settleMs: 1500);
    log('synth1 review: decision="${t.widget<Text>(find.byKey(const ValueKey('decision_text'))).data}"');
    await shot(t, '05-review-synth1');
    final sw = Stopwatch()..start();
    await tap(t, find.byKey(const ValueKey('save')), settleMs: 300); // nothing focused on an accept: one plain tap
    await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save dialog', seconds: 60);
    log('synth1 save (one tap): ${sw.elapsedMilliseconds} ms dialog="${dialogText(t)}"');
    await shot(t, '06-saved-synth1');
    await okDialogs(t);
    await backToRoot(t);

    // ---- 4. synth1b: the same receipt again
    await tap(t, find.byKey(ValueKey('item_${item(m, 'synth1b.jpg').imagePath}')), settleMs: 1500);
    await tapSave(t);
    await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save dialog', seconds: 60);
    log('synth1b save: dialog="${dialogText(t)}"');
    await shot(t, '07-synth1b-saved'); // counted at once (core pass15)
    await okDialogs(t);
    await backToRoot(t);

    // ---- 5. near duplicate (same shop key + total within 3 days, different receipt): synth3 corrected to
    // synth1's shop / date / total on the review screen -> core pass15 counts it at once ("Saved"); the pair is
    // for Find duplicates later (no question at Save)
    await tap(t, find.byKey(ValueKey('item_${item(m, 'synth3.jpg').imagePath}')), settleMs: 1500);
    await setField(t, 'date', '2026-05-29');
    await setField(t, 'merchant', 'フレッシュマートさくら');
    await setField(t, 'total', '1569');
    await idle(t, 500);
    await tapSave(t);
    await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save dialog', seconds: 60);
    log('near duplicate: dialog="${dialogText(t)}" (counted at once)');
    await shot(t, '08-near-duplicate-saved');
    await okDialogs(t);
    await backToRoot(t);
    log('to review left: ${m.items.where((i) => i.finished && i.reviewed == null).map((i) => i.imagePath.split('/').last).toList()}');

    // ---- 6. Cancel during an extract; the next queued receipt continues; then Process again
    await shoot(t, src, [copy('synth1', 'synth1-c.jpg'), copy('synth3', 'synth3-c.jpg')]);
    await waitFor(t, () => item(m, 'synth1-c.jpg').stage == ProcessStage.understanding, 'extract to cancel', seconds: 120);
    await idle(t, 4000);
    await shot(t, '09-extracting');
    final tc = clock.elapsedMilliseconds;
    await tap(t, find.byKey(const ValueKey('cancel')), settleMs: 100);
    await waitFor(t, () => item(m, 'synth1-c.jpg').finished, 'cancel', seconds: 60);
    log('cancel -> finished in ${clock.elapsedMilliseconds - tc} ms, status=${item(m, 'synth1-c.jpg').status}');
    await waitFor(t, () => item(m, 'synth3-c.jpg').finished, 'next after cancel', seconds: 600);
    logResult(item(m, 'synth3-c.jpg'));
    await shot(t, '10-cancelled-next-done');
    await tap(t, find.byKey(ValueKey('retry_${item(m, 'synth1-c.jpg').imagePath}')), settleMs: 500);
    await waitFor(t, () => !m.busy && item(m, 'synth1-c.jpg').finished, 'process again', seconds: 600);
    logResult(item(m, 'synth1-c.jpg'));
    await shot(t, '11-processed-again');

    // ---- 7. a synthetic non-receipt: caught after OCR, no extract call
    await shoot(t, src, [page]);
    await waitFor(t, () => !m.busy && item(m, 'text-page.png').finished, 'non-receipt', seconds: 120);
    logResult(item(m, 'text-page.png'));
    await shot(t, '12-not-receipt-listed');
    await tap(t, find.byKey(ValueKey('item_${item(m, 'text-page.png').imagePath}')), settleMs: 1200);
    await shot(t, '13-not-receipt-page');
    await backToRoot(t);

    log('TABLE ${jsonEncode(runs.values.toList())}');
    log('done');
  });
}
