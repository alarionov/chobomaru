// Review shots of brand phase 2 (not committed goldens; the splash_onboarding_shots_test.dart method): iPhone
// 6.3" (402 x 874 pt at 3x), the app's light theme, ja and en. Writes to CHOBO_GOLDEN_OUT (default
// build/goldens):
//   30..32-fixed-list-{loading,empty,failed}  Summary > Fixed costs, its three states (the coin; the empty
//                                             sentence after a read; one plain sentence and Retry)
//   33-onboarding-model-settings              the introduction's model step with "Open model settings"
//                                             (04-onboarding-3-model-* is the same step without model files)
//   34-model-section-check-again              Settings > Model with the line under "Check again"
//   35-export-no-photos                       the export dialog: "Receipt photos are not included in the file."
//   36-import-preview-no-photos               the import preview, the same sentence
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart' show ImportPreview;
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/screens/onboarding/onboarding.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_screens.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_store.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/model_ui_test.dart' show FakeModel;
import '../screens/summary/fakes.dart' as sumf;
import '../support/golden.dart';
import '../support/shell_fakes.dart';

const _phone = Size(402, 874);

Future<void> _capture(WidgetTester t, GlobalKey key, String name) async {
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 3);
    File('$goldenOut/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
  });
}

void _setPhone(WidgetTester t) {
  t.view.physicalSize = _phone * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  Directory(goldenOut).createSync(recursive: true);
}

class _HeldFixed extends sumf.FakeFixedStore {
  Completer<void>? gate;
  Object? fail;
  @override
  Future<({List<FixedItem> items, String nextId})> list() async {
    await gate?.future;
    if (fail != null) throw fail!;
    return super.list();
  }
}

Widget _app(GlobalKey k, String lang, Widget home, {AppServices? services}) => RepaintBoundary(
      key: k,
      child: AppScope(services: services ?? FakeApp(), child: ChoboMaterialApp(key: ValueKey('$lang${home.runtimeType}'), locale: Locale(lang), themeMode: ThemeMode.light, home: home)),
    );

void main() {
  setUp(() => WidgetsApp.debugAllowBannerOverride = false);
  tearDown(() => WidgetsApp.debugAllowBannerOverride = true);

  for (final lang in ['ja', 'en']) {
    testWidgets('fixed-cost list: loading, empty, failed ($lang)', (t) async {
      await loadGoldenFonts();
      _setPhone(t);
      final k = GlobalKey();
      Widget list(FixedCostStore s) => FixedCostListScreen(store: s, onChanged: () {}, clock: () => DateTime(2027, 3, 20));

      final gate = Completer<void>();
      await t.pumpWidget(_app(k, lang, list(_HeldFixed()..gate = gate)));
      await t.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('fixed-loading')), findsOneWidget);
      await _capture(t, k, '30-fixed-list-loading-$lang');
      gate.complete();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('fixed-add')), findsOneWidget);
      await _capture(t, k, '31-fixed-list-empty-$lang');

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_app(k, lang, list(_HeldFixed()..fail = Exception('chobo error 6: disk I/O error'))));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('fixed-retry')), findsOneWidget);
      await _capture(t, k, '32-fixed-list-failed-$lang');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the introduction\'s model step with the way to Settings > Model ($lang)', (t) async {
      await loadGoldenFonts();
      _setPhone(t);
      final k = GlobalKey();
      final m = FakeModel()
        ..modelPresent = false
        ..modelLoaded = false;
      await t.pumpWidget(_app(
          k,
          lang,
          OnboardingFlow(
            services: m,
            delivery: DocumentsDelivery(present: () => false, importer: (p, {onProgress, cancel}) async => const ImportResult(ImportEnd.done)),
            developer: false,
            onDone: () {},
          )));
      await t.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await t.tap(find.byKey(const ValueKey('onboarding_next')));
        await t.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('onboarding_model_settings')), findsOneWidget);
      await _capture(t, k, '33-onboarding-model-settings-$lang');
      await t.tap(find.byKey(const ValueKey('onboarding_model_settings')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('recheck_hint')), findsOneWidget);
      await _capture(t, k, '34-model-section-check-again-$lang');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('export dialog and import preview: no photos in the file ($lang)', (t) async {
      await loadGoldenFonts();
      _setPhone(t);
      final k = GlobalKey();
      final host = GlobalKey();
      await t.pumpWidget(_app(k, lang, Scaffold(key: host, body: const SizedBox.expand())));
      await t.pump();
      unawaited(showDialog<void>(context: host.currentContext!, builder: (_) => const ExportDialog(passwordAvailable: true)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('export_no_photos')), findsOneWidget);
      await _capture(t, k, '35-export-no-photos-$lang');

      final pv = ImportPreview(
        package: BookPackage(members: const {}, settings: const {}, meta: const {'created_utc': '2027-04-10T00:30:00Z', 'app_version': '1.0.0'}),
        rows: 42, held: 0, rejected: 0, firstDate: '2027-01-04', lastDate: '2027-03-28', total: 184500,
        possibleDuplicates: 0, sameFile: false,
        settingsCounts: const {'categories': 14, 'rules': 1, 'budgets': 2, 'payment_methods': 5, 'fixed_items': 2},
      );
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_app(k, lang, ImportPreviewPage(preview: pv)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('pv_no_photos')), findsOneWidget);
      await _capture(t, k, '36-import-preview-no-photos-$lang');
      await t.pumpWidget(const SizedBox());
    });
  }
}
