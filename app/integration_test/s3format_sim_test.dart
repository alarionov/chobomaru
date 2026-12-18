// Snapshot 3 (extract output format), iOS simulator, real model on the CPU (tools/s3format-sim.sh).
// Synthetic data only. Documents/models gets the model (symlink); the student adapter is pushed by the host
// with tools/push-model.sh --sim (the owner's push path) while the test waits for it.
//  (b) student, auto -> bare: synth1, synth3, synth1b
//  (c) student, Developer override fenced (control): the same 3
//  (a) base model (adapter moved aside, reloaded), override auto -> fenced: the same 3
// Screenshots: "CHOBO_SHOT <name>" (the host runs `simctl io screenshot`).
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/main.dart' as app;
import 'package:chobomaru/ui/result_page.dart' show outputLine;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'sim_common.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_S3 $s');

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 1800}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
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

/// Settings > Developer: select [seg] (auto | fenced | bare) of the extract format override; screenshot.
Future<void> override(WidgetTester t, app.AppModel m, String seg, String shotName) async {
  m.developer.value = true;
  await tap(t, find.byKey(const ValueKey('tab_settings')), settleMs: 1000);
  final f = find.byKey(const ValueKey('extract_format'));
  await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first, maxScrolls: 80);
  await idle(t, 300);
  final label = seg == 'auto' ? find.descendant(of: f, matching: find.byType(Text)).first : find.descendant(of: f, matching: find.text(seg));
  await tap(t, label, settleMs: 800);
  await t.scrollUntilVisible(find.byKey(const ValueKey('dev_adapter')), 200, scrollable: find.byType(Scrollable).first, maxScrolls: 20);
  await t.scrollUntilVisible(f, -200, scrollable: find.byType(Scrollable).first, maxScrolls: 20);
  await idle(t, 300);
  final now = t.widget<Text>(find.byKey(const ValueKey('extract_format_now'))).data;
  log('override $seg: settings.extract_format=${m.settings.extractFormat} effective=${m.extractFormat} text="$now"');
  try {
    final sj = File('${m.support!.path}/settings.json').readAsStringSync();
    log('settings.json ${jsonEncode(jsonDecode(sj))}');
  } catch (e) {
    log('settings.json read: $e');
  }
  await shot(t, shotName);
  await tap(t, find.byKey(const ValueKey('tab_scan')), settleMs: 800);
}

/// One receipt on the app's processing path; returns its measurement line.
Future<Map<String, Object?>> measure(WidgetTester t, app.AppModel m, String src, String as, String phase) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/s3')..createSync(recursive: true);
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
  Map meta = const {}, req = const {};
  try {
    meta = jsonDecode(File('${it.datasetDir}/meta.json').readAsStringSync()) as Map;
    req = jsonDecode(File('${it.datasetDir}/request.json').readAsStringSync()) as Map;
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
    'extract_ms': it.extractMs,
    'prompt_tokens': u['prompt_tokens'],
    'cached_tokens': u['cached_tokens'],
    'gen_tokens': u['completion_tokens'],
    'content_chars': (model['content'] as String?)?.length,
    'thought_chars': (model['reasoning_content'] as String?)?.length,
    'strip': outputLine(r.cast<String, Object?>()),
    'format_meta': meta['format'],
    'format_result': r['format'],
    'format_request': (req['opts'] as Map?)?['format'],
    'adapter_applied': r['adapter_applied'],
    'adapter_sha256': (r['adapter_sha256'] as String?)?.substring(0, 16),
    'finish': model['finish_reason'],
    'error': it.error,
  };
  log('MEASURE ${jsonEncode(out)}');
  return out;
}

Future<void> strip(WidgetTester t, app.AppModel m, String shotName) async {
  await tap(t, find.byKey(ValueKey('item_${m.items.first.imagePath}')), settleMs: 1200);
  final s = find.byKey(const ValueKey('debug_strip'));
  if (s.evaluate().isNotEmpty) await t.scrollUntilVisible(s, 300, scrollable: find.byType(Scrollable).first);
  await idle(t, 300);
  log('debug strip: ${find.descendant(of: s, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).where((x) => x != null && (x.startsWith('format') || x.startsWith('tokens') || x.startsWith('adapter'))).toList()}');
  await shot(t, shotName);
  await backToRoot(t);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('snapshot 3 extract format', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    log('docs=${docs.path}');
    Directory('${docs.path}/models').createSync(recursive: true);
    final modelLink = Link('${docs.path}/models/${app.modelFileName}');
    if (!modelLink.existsSync()) modelLink.createSync(modelSrc);
    // the host pushes the adapter with tools/push-model.sh --sim (owner's path) on this line
    final adapter = File('${docs.path}/models/${app.adapterFileName}');
    log('WAIT_ADAPTER');
    await waitFor(t, () => adapter.existsSync() && adapter.lengthSync() > 40000000, 'adapter push', seconds: 600);
    await idle(t, 1500);
    log('adapter arrived: ${adapter.lengthSync()} bytes');

    await app.main();
    await t.pump();
    final m = t.widget<app.ChoboApp>(find.byType(app.ChoboApp)).model;
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
    await dismissDialogs(t);
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
    log('load (adapter): ${m.loadInfo.split('\n').first}');
    log('adapterInfo: ${m.adapterInfo}; extractFormat=${m.extractFormat}');
    final rows = <Map<String, Object?>>[];
    final imgs = ['synth1', 'synth3', 'synth1b'];

    // ---- (b) student, auto -> bare
    await override(t, m, 'auto', '10-settings-override-auto-student');
    for (final n in imgs) {
      rows.add(await measure(t, m, '$imagesDir/$n.jpg', '$n-b.jpg', 'b student bare'));
    }
    await strip(t, m, '20-strip-student-bare');

    // ---- (c) student, override fenced
    await override(t, m, 'fenced', '11-settings-override-fenced');
    for (final n in imgs) {
      rows.add(await measure(t, m, '$imagesDir/$n.jpg', '$n-c.jpg', 'c student fenced'));
    }
    await strip(t, m, '21-strip-student-fenced');

    // ---- (a) base: override auto, unload, adapter aside, load
    await override(t, m, 'auto', '12-settings-override-auto-reset');
    m.modelLoaded = false;
    await m.engine!.unloadModel();
    adapter.renameSync('${docs.path}/adapter.off');
    await m.load();
    log('load (base): loaded=${m.modelLoaded} ${m.loadInfo.split('\n').first}; adapterInfo=${m.adapterInfo}; extractFormat=${m.extractFormat}');
    await override(t, m, 'auto', '13-settings-override-auto-base');
    for (final n in imgs) {
      rows.add(await measure(t, m, '$imagesDir/$n.jpg', '$n-a.jpg', 'a base fenced'));
    }
    await strip(t, m, '22-strip-base-fenced');
    log('TABLE ${jsonEncode(rows)}');
    log('done');
  });
}
