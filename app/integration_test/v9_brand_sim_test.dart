// v9 brand journeys, iOS simulator, real core + real model (tmp/v9-scripts/v9-sim.sh stages mascot / motion).
//  mascot (e): the animated WebP mascot (assets/brand/mascot_loop.webp, BrandProgress.long) at real size on the
//    simulator: shown on the Scan tab while the model loads (model_loading_mascot) and while a receipt is read
//    (scan_reading_mascot); its laid-out size is logged (RECT, logical px; the host crops screenshots there) and
//    three host screenshots 1.2 s apart (CHOBO_SHOT mascot-1..3) let the host see the frames change.
//  motion (d): the host turns Reduce Motion on in the simulator BEFORE the launch (com.apple.Accessibility
//    ReduceMotionEnabled); Flutter's MediaQuery.disableAnimations is then true and BrandProgress shows the still
//    (brand_progress_still) and the static coin (brand_progress_coin_static), never the loop or the spinning coin.
// Synthetic receipt (synth1) only.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'mascot');

const _keys = ['brand_progress_loop', 'brand_progress_still', 'brand_progress_coin', 'brand_progress_coin_static', 'model_loading_mascot', 'scan_reading_mascot'];

/// The spinning coin has no key of its own: it is the BrandProgress.short that is not the static one.
bool _spinningCoin() => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_SpinningCoin').evaluate().isNotEmpty;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V9BR';

  testWidgets('v9 brand $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final reduce = ui.PlatformDispatcher.instance.accessibilityFeatures.disableAnimations;
    log('PLATFORM disableAnimations=$reduce (stage $stage)');
    if (stage == 'motion' && !reduce) {
      // The iOS 27.2 simulator does not pass the Reduce Motion setting written by the host (defaults write +
      // reboot) to apps (2026-12-13). The same OS flag is then given at the platform dispatcher, the place Flutter
      // reads it from (MediaQuery.disableAnimations), so the app's own handling is what is checked.
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      log('PLATFORM the simulator did not deliver Reduce Motion: SIMULATED at the platform dispatcher (accessibilityFeaturesTestValue)');
    }
    final src = ScriptedSource();
    final m = await startApp(t, locale: 'en', tab: 0, src: src);
    final ctx = t.element(find.byType(Scaffold).first);
    final mq = MediaQuery.maybeDisableAnimationsOf(ctx);
    log('MEDIAQUERY disableAnimations=$mq');
    if (stage == 'motion') check(mq == true, 'Reduce Motion reaches the app (MediaQuery.disableAnimations)');
    if (stage == 'mascot') check(mq != true, 'Reduce Motion is off');
    await ensureModelFiles(t, 'br');
    m.checkModel();
    final seen = <String>{};
    var coinSpinning = false;
    void look() {
      for (final k in _keys) {
        if (has(k)) seen.add(k);
      }
      if (_spinningCoin()) coinSpinning = true;
    }

    // ---- model load: the long wait on the Scan tab
    await tapKey(t, 'tab_scan', settleMs: 500);
    final loading = m.load();
    var shots = 0;
    Rect? rect;
    final sw = Stopwatch()..start();
    while (!m.modelLoaded && sw.elapsed.inSeconds < 600) {
      await t.pump(const Duration(milliseconds: 300));
      look();
      if (has('model_loading_mascot')) {
        rect ??= t.getRect(find.byKey(const ValueKey('model_loading_mascot')));
        if (shots < 3 && sw.elapsedMilliseconds > 1500 + shots * 1200) {
          shots++;
          await shot(t, '$stage-$shots');
        }
      }
    }
    await loading;
    log('LOAD seen=${jsonEncode(seen.toList())} spinning_coin=$coinSpinning');
    final dpr = ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    log('RECT model_loading_mascot ${rect == null ? null : '${rect.left} ${rect.top} ${rect.width} ${rect.height}'} dpr=$dpr');
    check(rect != null, 'the mascot is shown while the model loads');
    if (rect != null) check(rect.width <= 160 && rect.height <= 160, 'the mascot at its real size (${rect.width}x${rect.height} logical, <= 160)');

    // ---- a receipt read: the mascot again and the coin
    src.next.add(await copyImage('synth1', 'br-synth1.jpg'));
    await tapKey(t, 'pick', settleMs: 300);
    final sw2 = Stopwatch()..start();
    var readShot = false;
    while (sw2.elapsed.inSeconds < 900) {
      await t.pump(const Duration(milliseconds: 300));
      look();
      if (!readShot && has('scan_reading_mascot')) {
        readShot = true;
        await shot(t, '$stage-reading');
      }
      final it = byName(m, 'br-synth1.jpg');
      if (it != null && it.finished && !m.busy) break;
    }
    log('SEEN ${jsonEncode(seen.toList())} spinning_coin=$coinSpinning');
    if (stage == 'motion') {
      check(seen.contains('brand_progress_still') && !seen.contains('brand_progress_loop'), 'Reduce Motion: the mascot still, never the loop');
      check(!coinSpinning, 'Reduce Motion: no spinning coin');
      log('static coin seen=${seen.contains('brand_progress_coin_static')}');
    } else {
      check(seen.contains('brand_progress_loop') && !seen.contains('brand_progress_still'), 'the animated mascot (loop), not the still');
      log('spinning coin seen=$coinSpinning');
    }
    t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    endRun('brand-$stage');
    expect(failures, isEmpty);
  });
}
