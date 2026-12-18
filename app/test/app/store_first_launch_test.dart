// First launch of the STORE variant (ai.kmgn.chobomaru, a new container: no model, no book) and the model
// arriving while the app runs. What the user sees, pinned:
//  - no model: nothing loads and nothing is asked; Scan is open in no-AI mode; Settings > Model says the model
//    is not on this phone yet, what works without it, and offers "Get the model" (store: Import from Files)
//    and "Check again";
//  - model files put into Documents/models while the app runs (push-model.sh, the Files app): no Recheck is
//    needed. modelPresent reads the disk, so aiAvailable turns true at once; nothing loads in the background
//    (no poll, no resume hook), and the next scan loads the model itself (Scan _ensureModel ->
//    ensureModelLoaded). "Check again" (recheckModel) loads it at once too. An in-app Import loads by itself.
import 'package:chobomaru/screens/settings/model_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/model_ui_test.dart' show FakeModel, wrap;
import 'app_model_test.dart' show Dirs, FakeRuntime, model;

void main() {
  test('store first launch, no model: no load, Scan not blocked; a model added while running is used by the next scan, no Recheck', () async {
    final d = Dirs();
    addTearDown(() => d.base.deleteSync(recursive: true));
    final rt = FakeRuntime();
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    expect(m.modelPresent, isFalse);
    expect(rt.loads, isEmpty);
    expect(m.scanBlocker, isNull);
    expect(m.aiAvailable, isFalse);

    d.modelFile(); // the model pushed into Documents/models while the app runs
    expect(m.modelPresent, isTrue, reason: 'presence is read from disk');
    expect(m.aiAvailable, isTrue, reason: 'Scan leaves no-AI mode at once');
    expect(rt.loads, isEmpty, reason: 'nothing loads in the background');

    await m.ensureModelLoaded(); // what the next scan does first (scan_screen.dart _ensureModel)
    expect(rt.loads, hasLength(1));
    expect(m.modelLoaded, isTrue);
    await m.recheckModel(); // "Check again" after that: no second load
    expect(rt.loads, hasLength(1));
  });

  testWidgets('store Settings > Model with no model: a plain state, what works without it, Get the model and Check again', (t) async {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final m = FakeModel()..modelPresent = false;
    await t.pumpWidget(wrap(Scaffold(body: ListView(children: [ModelSection(m: m, store: true)]))));
    await t.pumpAndSettle();
    expect(find.textContaining('Not on this phone yet'), findsOneWidget);
    expect(find.textContaining('Without the model, scans still read the photo'), findsOneWidget);
    expect(find.byKey(const ValueKey('model_get')), findsOneWidget);
    expect(find.byKey(const ValueKey('recheck')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('recheck')));
    await t.pumpAndSettle();
    expect(m.calls, contains('recheck'));
  });
}
