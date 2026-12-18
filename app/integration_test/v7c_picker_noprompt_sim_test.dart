// Photo-picker "no prompt" check (iOS simulator, tools/picker-noprompt-sim.sh). On a fresh install the
// Scan tab's "Choose photos" opens the system photo picker (image_picker, PHPicker, requestFullMetadata:
// false): no photo-library permission alert may appear and the app gets no kTCCServicePhotos entry.
// The test opens the real picker (no scripted source), then prints "CHOBO_PICKER_OPEN <ack file>" and
// waits; the host takes a screenshot (picker on screen, no alert over it), reads the simulator's TCC
// database and writes the ack file. The picker cannot be tapped from a test or simctl: it goes away when
// the host terminates the app after the run. No images are chosen; nothing is read from the library.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'rc3_common.dart';
import 'sim_common.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_PICKER';

  testWidgets('photo picker opens without a permission prompt', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final m = await startApp(t); // real PickerImageSource
    if (has('onboarding_skip')) await tapKey(t, 'onboarding_skip', settleMs: 1200);
    await tapKey(t, 'tab_scan', settleMs: 1200);
    check(has('pick'), 'Scan tab shows Choose photos');
    final enabled = t.widget<OutlinedButton>(find.byKey(const ValueKey('pick'))).onPressed != null;
    check(enabled, 'Choose photos enabled on a fresh install (blocker=${m.scanBlocker})');
    await shot(t, 'before-pick');
    // tap without waiting for the picker's result (it never comes: nobody picks)
    await t.tap(find.byKey(const ValueKey('pick')));
    await idle(t, 4000);
    final ack = File('${(await getTemporaryDirectory()).path}/picker-ack');
    if (ack.existsSync()) ack.deleteSync();
    // ignore: avoid_print
    print('CHOBO_PICKER_OPEN ${ack.path}');
    await waitFor(t, () => ack.existsSync(), 'host check', seconds: 300);
    final host = ack.readAsStringSync().trim();
    log('HOST $host');
    check(host.contains('photos_tcc=none'), 'no kTCCServicePhotos entry for the app');
    check(m.items.isEmpty, 'nothing was picked');
    endRun('picker');
    expect(failures, isEmpty);
  });
}
