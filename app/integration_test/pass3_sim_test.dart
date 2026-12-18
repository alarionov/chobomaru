// Pass 3, iOS simulator: launch the real app (settings read, core + OCR + book open, model AUTO-LOAD),
// process CHOBO_IMAGES (comma list of host paths: the simulator reads the Mac's files) through the
// real path, log cached_tokens per receipt, then visit every tab and print "CHOBO_SHOT <name>" and hold
// for a few seconds so the host can take `xcrun simctl io <udid> screenshot` (tools/pass3-sim.sh).
// Synthetic receipts only.
import 'dart:io';

import 'package:chobomaru/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'sim_common.dart';

const images = String.fromEnvironment('CHOBO_IMAGES');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 4);

// ignore: avoid_print
void log(String s) => print('CHOBO_P3 $s');

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 1800}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await t.pump();
  }
}

Future<void> shot(WidgetTester t, String name) async {
  await t.pump(const Duration(milliseconds: 300));
  // ignore: avoid_print
  print('CHOBO_SHOT $name');
  for (var i = 0; i < holdSec * 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('pass 3: auto-load, 3 receipts, every tab', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    // the model must be in place before launch: auto-load starts right after init
    final docs = await getApplicationDocumentsDirectory();
    Directory('${docs.path}/models').createSync(recursive: true);
    final link = Link('${docs.path}/models/gemma-4-E2B-it-Q4_K_M.gguf');
    if (modelSrc.isNotEmpty && !File(link.path).existsSync()) link.createSync(modelSrc);
    await app.main();
    await t.pump();
    final model = t.widget<app.ChoboApp>(find.byType(app.ChoboApp)).model;
    await shot(t, '01-launch');
    final t0 = DateTime.now();
    await waitFor(t, () => model.modelLoaded || model.loadInfo.contains('fail'), 'auto-load', seconds: 900);
    log('auto-load ${DateTime.now().difference(t0).inMilliseconds} ms loaded=${model.modelLoaded} info=${model.loadInfo.replaceAll('\n', ' | ')}');
    expect(model.modelLoaded, isTrue);
    final paths = images.split(',').where((p) => p.isNotEmpty).toList();
    var done = false;
    model.processPaths(paths).whenComplete(() => done = true);
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 8)));
    await t.pump();
    await shot(t, '02-scan-progress');
    await waitFor(t, () => done, 'process');
    for (final it in model.items.reversed) {
      final m = (it.result?['model'] as Map?) ?? const {};
      final u = (m['usage'] as Map?) ?? const {};
      final tm = (m['timings'] as Map?) ?? const {};
      log('receipt ${it.imagePath.split('/').last} status=${it.status} ocr_ms=${it.ocrMs} extract_ms=${it.extractMs} '
          'prompt=${u['prompt_tokens']} cached=${u['cached_tokens']} gen=${u['completion_tokens']} '
          'sample_ms=${tm['sample_ms']} decode_ms=${tm['decode_ms']} adapter=${m['adapter']} error=${it.error}');
    }
    await shot(t, '03-scan-results');
    // result screen of the first receipt
    final first = find.byKey(ValueKey('item_${model.items.last.imagePath}'));
    if (first.evaluate().isNotEmpty) {
      await t.tap(first);
      await t.pumpAndSettle();
      await shot(t, '04-result');
      await t.pageBack();
      await t.pumpAndSettle();
    }
    final tabs = find.byType(NavigationDestination);
    final names = ['scan', 'book', 'summary', 'chat', 'settings'];
    for (var i = 1; i < 5 && i < tabs.evaluate().length; i++) {
      await t.tap(tabs.at(i));
      await t.pumpAndSettle(const Duration(milliseconds: 200));
      await shot(t, '0${i + 4}-${names[i]}');
    }
    log('done');
  });
}
