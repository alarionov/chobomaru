import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/golden.dart';
import '../../support/shell_fakes.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget app(FakeApp f, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) =>
    AppScope(services: f, child: ChoboMaterialApp(locale: locale, themeMode: mode, home: SettingsScreen(s: f)));

void main() {
  setUpAll(loadGoldenFonts);
  testWidgets('developer switch shows and hides the developer settings', (t) async {
    tall(t);
    final f = FakeApp();
    await t.pumpWidget(app(f));
    expect(find.text('Model file found (3.11 GB)'), findsOneWidget);
    expect(find.byKey(const ValueKey('n_gpu_layers')), findsNothing);
    await t.tap(find.byKey(const ValueKey('developer')));
    await t.pumpAndSettle();
    expect(f.developer.value, isTrue);
    for (final k in ['gpu', 'n_gpu_layers', 'n_threads', 'n_ctx']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.text('Use graphics chip (Metal)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('developer')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('n_gpu_layers')), findsNothing);
  });

  testWidgets('extract format override (Developer only): auto / fenced / bare, saved to settings', (t) async {
    tall(t);
    final f = FakeApp();
    await t.pumpWidget(app(f));
    expect(find.byKey(const ValueKey('extract_format')), findsNothing);
    f.developer.value = true;
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('extract_format')), findsOneWidget);
    expect(find.text('Auto: bare when an adapter is loaded, else fenced. Next receipt: fenced.'), findsOneWidget);
    final saves = f.saves;
    await t.tap(find.text('bare'));
    await t.pumpAndSettle();
    expect(f.settings.extractFormat, 'bare');
    expect(f.settings.toJson()['extract_format'], 'bare');
    expect(f.saves, saves + 1);
    expect(find.text('Auto: bare when an adapter is loaded, else fenced. Next receipt: bare.'), findsOneWidget);
    await t.tap(find.text('Auto'));
    await t.pumpAndSettle();
    expect(f.settings.extractFormat, isNull);
    expect(f.settings.toJson().containsKey('extract_format'), isFalse);
  });

  testWidgets('Metal on by default on an iPhone; the switch writes 0 / -1', (t) async {
    tall(t);
    final f = FakeApp()..developer.value = true;
    await t.pumpWidget(app(f));
    expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('gpu'))).value, isTrue);
    expect(t.widget<TextField>(find.byKey(const ValueKey('n_gpu_layers'))).controller!.text, '-1');
    await t.tap(find.byKey(const ValueKey('gpu')));
    await t.pumpAndSettle();
    expect(f.settings.useGpu, isFalse);
    expect(f.effectiveGpuLayers, 0);
    expect(t.widget<TextField>(find.byKey(const ValueKey('n_gpu_layers'))).controller!.text, '0');
  });

  testWidgets('simulator and Android: GPU off by default; Android shows the generic label', (t) async {
    tall(t);
    expect(const PlatformDefaults(isIOS: true, isSimulator: true).gpu, isFalse);
    final f = FakeApp(platform: const PlatformDefaults(isIOS: false, isSimulator: false))..developer.value = true;
    await t.pumpWidget(app(f));
    expect(find.text('GPU offload (ignored on this device)'), findsOneWidget);
    expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('gpu'))).value, isFalse);
  });

  testWidgets('advanced field takes a minus sign; validation on save, never while composing', (t) async {
    tall(t);
    final f = FakeApp()..developer.value = true;
    await t.pumpWidget(app(f));
    final field = t.widget<TextField>(find.byKey(const ValueKey('n_gpu_layers')));
    expect(field.keyboardType, const TextInputType.numberWithOptions(signed: true));
    expect(t.widget<TextField>(find.byKey(const ValueKey('n_threads'))).keyboardType, const TextInputType.numberWithOptions());
    await t.enterText(find.byKey(const ValueKey('n_gpu_layers')), '-1');
    await t.enterText(find.byKey(const ValueKey('n_threads')), '3');
    await t.ensureVisible(find.byKey(const ValueKey('save_settings')));
    await t.tap(find.byKey(const ValueKey('save_settings')));
    await t.pumpAndSettle();
    expect(f.saves, 1);
    expect(f.effectiveGpuLayers, -1);
    expect(f.settings.nThreads, 3);
    // 12 layers (partial offload) is kept as an explicit value
    await t.enterText(find.byKey(const ValueKey('n_gpu_layers')), '12');
    final st = t.state<SettingsScreenState>(find.byType(SettingsScreen));
    await st.saveFields();
    expect(f.settings.nGpuLayers, 12);
    // invalid: zero threads -> error, not saved
    await t.enterText(find.byKey(const ValueKey('n_threads')), '0');
    await st.saveFields();
    await t.pump();
    expect(find.text('Enter a positive whole number'), findsOneWidget);
    expect(f.saves, 2);
    // composing: refused without parsing
    st.threads.value = const TextEditingValue(text: '４', composing: TextRange(start: 0, end: 1));
    await t.pump();
    await st.saveFields();
    await t.pump();
    expect(find.text('Finish typing first'), findsOneWidget);
    expect(st.threads.text, '４'); // not reformatted while composing
    expect(f.saves, 2);
  });

  testWidgets('Delete all: live counts, Cancel deletes nothing, second tap deletes the chosen parts', (t) async {
    tall(t);
    final f = FakeApp();
    await t.pumpWidget(app(f));
    await t.tap(find.byKey(const ValueKey('wipe')));
    await t.pumpAndSettle();
    expect(find.textContaining('12 receipt folders'), findsOneWidget);
    expect(find.textContaining('40 rows'), findsOneWidget);
    expect(find.textContaining('2 book backups'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('wipe_cancel')));
    await t.pumpAndSettle();
    expect(f.wipes, isEmpty);

    await t.tap(find.byKey(const ValueKey('wipe')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('wipe_book'))); // keep the book
    await t.pump();
    await t.tap(find.byKey(const ValueKey('wipe_export')));
    await t.pumpAndSettle();
    expect(f.exportsFirst, 1);
    expect(find.byKey(const ValueKey('wipe_confirm')), findsNothing);
    await t.tap(find.byKey(const ValueKey('wipe_continue')));
    await t.pump();
    expect(f.wipes, isEmpty); // the first tap only arms
    await t.tap(find.byKey(const ValueKey('wipe_confirm')));
    await t.pumpAndSettle();
    expect(f.wipes, [(true, false, true)]);
    expect(find.text('Done: 0 receipts'), findsOneWidget);
  });

  testWidgets('Delete all is disabled while a receipt is processing', (t) async {
    tall(t);
    final f = FakeApp()..busy = true;
    await t.pumpWidget(app(f));
    expect(find.text('Not available while a receipt is being read.'), findsOneWidget);
    expect(t.widget<ListTile>(find.byKey(const ValueKey('wipe'))).enabled, isFalse);
  });

  testWidgets('golden: settings (developer on)', (t) async {
    final f = FakeApp()..developer.value = true;
    await shootGoldens(t, 'shell-settings', (locale, mode) => app(f, locale: locale, mode: mode));
  });
}
