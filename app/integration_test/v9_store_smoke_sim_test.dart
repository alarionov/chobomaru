// v9 store smoke (iOS simulator; the Mac runs it): the STORE variant with the model INSIDE the app, as uploaded.
// Build: --dart-define=CHOBO_STORE=true (bundled follows) with CHOBO_STORE_BUILD=YES, CHOBO_MODEL_GGUF and
// CHOBO_MODEL_ADAPTER exported, so the Runner phase "Bundle model" puts both files in Runner.app/models/.
// Synthetic data only: the code-drawn store receipt s2_grocery.jpg (integration_test/assets/store, invented text
// drawn by tools/store_synth_receipts.py; no photo), passed as in store_screens_test: CHOBO_STORE_IMAGES=<that folder>.
// Two runs:
//   1. normal:   the introduction has no model step and asks nothing; the model loads from Runner.app/models with the
//                pinned sha256 (no sha cache, no hashing: load ms logged) and the footprint line is logged;
//                s2_grocery is read and saved.
//   2. low RAM:  --dart-define=CHOBO_TEST_PHYS_MEM=3900000000 (a 4 GB iPhone; honoured in debug runs only): no load
//                is attempted, Scan and Settings show the plain sentence, nothing crashes.
// Log lines: "CHOBO_V9S <...>".
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/model_delivery.dart' show kModelDeliveryKind, ModelDeliveryKind;
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'sim_common.dart';

const storeImages = String.fromEnvironment('CHOBO_STORE_IMAGES');

// ignore: avoid_print
void log(String s) => print('CHOBO_V9S $s');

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

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 900}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> tap(WidgetTester t, Finder f, {int settleMs = 800}) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
  await idle(t, settleMs);
}

/// The introduction of the bundled store build: welcome and privacy only, no model step, no question asked.
Future<void> walkIntroduction(WidgetTester t) async {
  bool shown() => find.byKey(const ValueKey('onboarding_skip')).evaluate().isNotEmpty;
  bool home() => find.byType(HomePage).evaluate().isNotEmpty;
  await waitFor(t, () => shown() || home(), 'introduction or tabs', seconds: 60);
  var pages = 0;
  while (!home() && pages < 6) {
    expect(find.byKey(const ValueKey('onboarding_import')), findsNothing, reason: 'no model step in the bundled build');
    expect(find.byKey(const ValueKey('onboarding_model_settings')), findsNothing);
    expect(find.byType(AlertDialog), findsNothing, reason: 'no prompt on the introduction');
    final next = find.byKey(const ValueKey('onboarding_next'));
    if (next.evaluate().isEmpty) break;
    await tap(t, next);
    pages++;
  }
  if (!home() && shown()) await tap(t, find.byKey(const ValueKey('onboarding_skip')));
  await waitFor(t, home, 'tabs', seconds: 30);
  log('introduction: $pages page(s) passed with Next, no model step, no prompt');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('v9 store smoke, bundled model', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    expect(kStoreBuild, isTrue, reason: 'build with --dart-define=CHOBO_STORE=true');
    expect(kModelDeliveryKind, ModelDeliveryKind.bundled, reason: 'the store build is bundled');
    final lowRam = testPhysicalMemory() != null;
    log('mode=${lowRam ? 'low-ram CHOBO_TEST_PHYS_MEM=$kTestPhysMem' : 'normal'}');
    final docs = await getApplicationDocumentsDirectory();

    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    final clock = Stopwatch()..start();
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
    await walkIntroduction(t);
    log('model file ${m.modelFile.path}; adapter ${m.adapterFile.path}; physical ${m.physicalMemory}');
    expect(m.modelFile.path, contains('.app/models/$modelFileName'));
    expect(m.adapterFile.path, contains('.app/models/$adapterFileName'));
    expect(m.modelPresent, isTrue, reason: 'the Runner phase "Bundle model" copied it');

    if (lowRam) {
      // ---- 2. a 4 GB phone: never loads, says so on Scan and Settings
      await idle(t, 5000);
      expect(m.modelBlock, 'device');
      expect(m.modelLoading, isFalse);
      expect(m.modelLoaded, isFalse);
      expect(m.loadInfo.contains('loaded in'), isFalse, reason: 'no load attempted');
      expect(File('${m.support!.path}/model-load.json').existsSync(), isFalse, reason: 'no load started');
      const sentence = 'AI reading needs an iPhone with more memory. You can still make entries by hand.';
      expect(find.text(sentence), findsOneWidget, reason: 'Scan');
      log('scan: "$sentence"');
      await tap(t, find.byKey(const ValueKey('tab_settings')));
      await t.scrollUntilVisible(find.byKey(const ValueKey('model_block')), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text(sentence), findsOneWidget, reason: 'Settings');
      expect(find.byKey(const ValueKey('model_try_again')), findsNothing);
      expect(t.takeException(), isNull);
      log('settings: "$sentence"; no load in ${clock.elapsedMilliseconds} ms; done');
      return;
    }

    // ---- 1. the bundled model loads with the pinned sha256, no hashing
    await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'model load', seconds: 900);
    log('load: ${m.loadInfo.split('\n').first} (wall ${clock.elapsedMilliseconds} ms since launch)');
    expect(m.modelLoaded, isTrue, reason: m.loadInfo);
    expect(m.modelSha, kModelSha256);
    expect(m.adapterSha, kAdapterSha256);
    expect(File('${docs.path}/models/$modelFileName.sha256.json').existsSync(), isFalse, reason: 'no sha cache when bundled');
    expect(File('${docs.path}/models/$modelFileName').existsSync(), isFalse, reason: 'no copy in Documents');
    log('footprint: ${footprintLine(m.memBeforeLoad, m.memAfterLoad, bundled: true)}');
    log('prefix: ${m.prepareInfo}; exports this launch ${m.prefixExports}');
    expect(File('${docs.path}/models/states/extract.state').existsSync(), isTrue);
    expect(File('${docs.path}/models/states/extract.state.identity').existsSync(), isTrue);

    // ---- one code-drawn receipt (s2_grocery), read and saved
    expect(storeImages, isNotEmpty, reason: 'CHOBO_STORE_IMAGES=<tree>/integration_test/assets/store');
    final tmp = Directory('${(await getTemporaryDirectory()).path}/v9s')..createSync(recursive: true);
    final img = File('$storeImages/s2_grocery.jpg').copySync('${tmp.path}/s2_grocery.jpg').path;
    src.next.add(img);
    await tap(t, find.byKey(const ValueKey('take_photo')));
    await tap(t, find.byKey(const ValueKey('scan_done')));
    await waitFor(t, () => m.items.isNotEmpty && m.items.every((i) => i.finished) && !m.busy, 's2_grocery read', seconds: 600);
    final it = m.items.single;
    log('scan: status=${it.status} format=${it.result?['format']} adapter_applied=${it.result?['adapter_applied']} '
        'ocr_ms=${it.ocrMs} extract_ms=${it.extractMs}');
    expect(it.result?['no_ai'], isNot(true));
    await tap(t, find.byKey(ValueKey('item_${it.imagePath}')), settleMs: 1500);
    FocusManager.instance.primaryFocus?.unfocus();
    await idle(t, 600);
    await t.scrollUntilVisible(find.byKey(const ValueKey('save')), 200, scrollable: find.byType(Scrollable).first);
    await tap(t, find.byKey(const ValueKey('save')), settleMs: 300);
    await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save dialog', seconds: 60);
    for (var i = 0; i < 3 && find.byKey(const ValueKey('ok')).evaluate().isNotEmpty; i++) {
      await tap(t, find.byKey(const ValueKey('ok')));
    }
    expect(t.takeException(), isNull);
    log('saved; done in ${clock.elapsedMilliseconds} ms');
  });
}
