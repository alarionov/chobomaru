// The introduction (lib/screens/onboarding/onboarding.dart): a calm welcome (mark, one line, Start, small
// Skip), then privacy and the model (the choices are in Settings); shown once, Skip, the adaptive model step
// (hidden when bundled; the stub download offers Import from Files), re-open from Settings, en and ja, and
// nothing permission-related is invoked while it runs.
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/onboarding/onboarding.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/ui/brand.dart' show Mascot;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/shell_fakes.dart';
import 'model_ui_test.dart' show FakeModel;

const _home = ValueKey('home');

DownloadDelivery stubDownload() => DownloadDelivery(
    present: () => false, importer: (p, {onProgress, cancel}) async => const ImportResult(ImportEnd.done), freeSpace: () async => 40 * 1000 * 1000 * 1000);

Widget gate(FakeApp f,
        {ModelDelivery? delivery, Locale locale = const Locale('en'), void Function(BuildContext)? onImport, bool developer = true, Mascot? mascot}) =>
    AppScope(
      services: f,
      child: ChoboMaterialApp(
        locale: locale,
        home: OnboardingGate(
          services: f,
          enabled: true,
          delivery: delivery ?? DocumentsDelivery(present: () => false, importer: (p, {onProgress, cancel}) async => const ImportResult(ImportEnd.done)),
          onImport: onImport,
          developer: developer,
          mascot: mascot,
          child: const Scaffold(body: Text('home', key: _home)),
        ),
      ),
    );

Future<void> tap(WidgetTester t, String key) async {
  await t.tap(find.byKey(ValueKey(key)));
  await t.pumpAndSettle();
}

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  testWidgets('first launch: a welcome, then 2 screens with Skip and Next on each; Next on the last finishes; shown once', (t) async {
    phone(t);
    final f = FakeApp();
    await t.pumpWidget(gate(f));
    await t.pumpAndSettle();
    expect(find.byKey(_home), findsNothing);
    // the welcome: Brand's mascot (cut-out), one line, Start and a small Skip; no step count, no feature list
    expect(find.byKey(const ValueKey('onboarding_welcome')), findsOneWidget);
    expect(find.byKey(const ValueKey('brand_mascot')), findsOneWidget);
    expect(find.text('A household book from your receipts'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Start'), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding_skip')), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding_step')), findsNothing);
    await tap(t, 'onboarding_next');
    for (final (i, screen) in ['onboarding_privacy', 'onboarding_model'].indexed) {
      expect(find.byKey(ValueKey(screen)), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding_skip')), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding_next')), findsOneWidget);
      expect(find.text('${i + 1} of 2'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Next'), findsOneWidget);
      await tap(t, 'onboarding_next');
    }
    expect(find.byKey(_home), findsOneWidget);
    await t.pump();
    expect(f.prefs[kOnboardingDoneKey], isTrue);

    // the next launch goes straight to the app
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(gate(f));
    await t.pumpAndSettle();
    expect(find.byKey(_home), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding_welcome')), findsNothing);
  });

  testWidgets('Skip on the first screen ends it and marks it done', (t) async {
    phone(t);
    final f = FakeApp();
    await t.pumpWidget(gate(f));
    await t.pumpAndSettle();
    expect(find.text('A household book from your receipts'), findsOneWidget);
    await tap(t, 'onboarding_skip');
    expect(find.byKey(_home), findsOneWidget);
    expect(f.prefs[kOnboardingDoneKey], isTrue);
  });

  testWidgets('bundled model: the welcome and privacy only; Next there ends it', (t) async {
    phone(t);
    final f = FakeApp();
    await t.pumpWidget(gate(f, delivery: BundledDelivery('/App.app/models/m.gguf', exists: (_) => true)));
    await t.pumpAndSettle();
    await tap(t, 'onboarding_next');
    expect(find.text('Everything stays on this iPhone'), findsOneWidget);
    expect(find.textContaining(' of '), findsNothing, reason: 'no "1 of 1"');
    await tap(t, 'onboarding_next');
    expect(find.byKey(const ValueKey('onboarding_model')), findsNothing);
    expect(find.byKey(_home), findsOneWidget);
    expect(f.prefs[kOnboardingDoneKey], isTrue);
  });

  testWidgets('store build (not bundled): what the model does, "add it later in Settings", Next; no file button', (t) async {
    phone(t);
    var imports = 0;
    for (final (lang, later, next) in [('en', 'You can add it later in Settings.', 'Next'), ('ja', 'あとで設定から入れることもできます。', '次へ')]) {
      await t.pumpWidget(const SizedBox());
      final f = FakeApp();
      await t.pumpWidget(gate(f, locale: Locale(lang), developer: false, onImport: (_) => imports++));
      await t.pumpAndSettle();
      await tap(t, 'onboarding_next');
      await tap(t, 'onboarding_next');
      expect(find.byKey(const ValueKey('onboarding_model')), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding_import')), findsNothing);
      expect(find.text(lang == 'en' ? 'Load from file' : 'ファイルから読み込む'), findsNothing);
      expect(find.text(later), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      expect(find.widgetWithText(FilledButton, next), findsOneWidget);
      await tap(t, 'onboarding_next');
      expect(find.byKey(_home), findsOneWidget);
    }
    expect(imports, 0);
  });

  testWidgets('stub download: "not available in this build" and Import from Files as the fallback', (t) async {
    phone(t);
    var imports = 0;
    await t.pumpWidget(gate(FakeApp(), delivery: stubDownload(), onImport: (_) => imports++));
    await t.pumpAndSettle();
    await tap(t, 'onboarding_next');
    await tap(t, 'onboarding_next');
    expect(find.textContaining('Use Wi-Fi'), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding_space')), findsOneWidget);
    await tap(t, 'onboarding_download');
    expect(find.text('Downloading is not available in this build. You can import the model from Files instead.'), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding_download')), findsNothing);
    await tap(t, 'onboarding_import');
    expect(imports, 1);
  });

  testWidgets('developer build, documents: Load from file on the model screen; ready model says so', (t) async {
    phone(t);
    var imports = 0;
    await t.pumpWidget(gate(FakeApp(), onImport: (_) => imports++));
    await t.pumpAndSettle();
    await tap(t, 'onboarding_next');
    await tap(t, 'onboarding_next');
    expect(find.byKey(const ValueKey('onboarding_download')), findsNothing);
    expect(find.text('Load from file'), findsOneWidget);
    await tap(t, 'onboarding_import');
    expect(imports, 1);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(gate(FakeApp(), delivery: DocumentsDelivery(present: () => true, importer: (p, {onProgress, cancel}) async => const ImportResult(ImportEnd.done))));
    await t.pumpAndSettle();
    await tap(t, 'onboarding_next');
    await tap(t, 'onboarding_next');
    expect(find.byKey(const ValueKey('onboarding_model_ready')), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding_import')), findsNothing);
  });

  testWidgets('re-open from Settings > About > Introduction; closing returns to Settings', (t) async {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final f = FakeApp()..settings.values[kOnboardingDoneKey] = true;
    await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: SettingsScreen(s: f))));
    await t.pumpAndSettle();
    expect(find.text('About'), findsOneWidget);
    await tap(t, 'about_intro');
    expect(find.byKey(const ValueKey('onboarding_welcome')), findsOneWidget);
    await tap(t, 'onboarding_skip');
    expect(find.byKey(const ValueKey('about_intro')), findsOneWidget);
    expect(f.prefs[kOnboardingDoneKey], isTrue);
  });

  testWidgets('Japanese', (t) async {
    phone(t);
    await t.pumpWidget(gate(FakeApp(), locale: const Locale('ja')));
    await t.pumpAndSettle();
    expect(find.text('レシートを撮るだけの家計簿'), findsOneWidget);
    expect(find.text('スキップ'), findsOneWidget);
    expect(find.text('はじめる'), findsOneWidget);
    await tap(t, 'onboarding_next');
    expect(find.text('すべてこのiPhoneの中に'), findsOneWidget);
    expect(find.text('次へ'), findsOneWidget);
    await tap(t, 'onboarding_next');
    expect(find.text('レシートを自動で記入'), findsOneWidget);
    expect(find.text('次へ'), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('nothing permission-related runs during the introduction (no picker, camera or permission channel)', (t) async {
    phone(t);
    final channels = <String>{};
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.allMessagesHandler = (channel, handler, message) {
      channels.add(channel);
      return handler?.call(message);
    };
    addTearDown(() => messenger.allMessagesHandler = null);
    final f = FakeApp();
    final src = FakeImageSource(shots: ['/c/1.jpg'], chosen: ['/c/2.jpg']);
    await t.pumpWidget(AppScope(
      services: f,
      child: ChoboMaterialApp(
        locale: const Locale('en'),
        home: OnboardingGate(services: f, enabled: true, delivery: stubDownload(), child: HomePage(model: f, imageSource: src)),
      ),
    ));
    await t.pumpAndSettle();
    await tap(t, 'onboarding_next');
    await tap(t, 'onboarding_next');
    await tap(t, 'onboarding_download'); // the stub: no fetch, no permission
    await tap(t, 'onboarding_next');
    expect(find.byType(HomePage), findsOneWidget);
    expect([src.captures, src.chooses], [0, 0]);
    expect(channels.where((c) => RegExp('picker|camera|permission|photo|file_selector|location', caseSensitive: false).hasMatch(c)), isEmpty);
  });

  // Regression (Settings gap): the model step said only "add it later in Settings", with no way there but
  // leaving the introduction and finding it. Now a visible button opens the model section; nothing opens by
  // itself, and the introduction is still there after Back.
  for (final (lang, label, later, section) in [
    ('en', 'Open model settings', 'You can add it later in Settings.', 'AI model on this phone'),
    ('ja', 'モデルの設定を開く', 'あとで設定から入れることもできます。', 'このiPhoneでAIモデルを使う'),
  ]) {
    testWidgets('($lang) the model step has a visible button to the model section; it opens only on a tap', (t) async {
      phone(t);
      final m = FakeModel()
        ..modelPresent = false
        ..modelLoaded = false;
      await t.pumpWidget(AppScope(
        services: FakeApp(),
        child: ChoboMaterialApp(
          locale: Locale(lang),
          home: OnboardingFlow(
            services: m,
            delivery: DocumentsDelivery(present: () => false, importer: (p, {onProgress, cancel}) async => const ImportResult(ImportEnd.done)),
            developer: false,
            onDone: () {},
          ),
        ),
      ));
      await t.pumpAndSettle();
      await tap(t, 'onboarding_next');
      await tap(t, 'onboarding_next');
      expect(find.text(later), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, label), findsOneWidget);
      expect(find.byKey(const ValueKey('model_settings_page')), findsNothing, reason: 'nothing opens by itself');
      expect(m.calls, isEmpty);
      await tap(t, 'onboarding_model_settings');
      expect(find.byKey(const ValueKey('model_settings_page')), findsOneWidget);
      expect(find.text(section), findsOneWidget);
      expect(find.byKey(const ValueKey('model_get')), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('onboarding_model')), findsOneWidget);
    });
  }

  test('modelSettingsOpener: a way to the model section only where there are model files', () {
    expect(modelSettingsOpener(FakeModel()), isNotNull);
    expect(modelSettingsOpener(FakeApp()), isNull);
  });

  testWidgets('the model screen says first what it does; the size is small print, never in the title', (t) async {
    phone(t);
    for (final (lang, title) in [('en', 'Your receipts, filled in for you'), ('ja', 'レシートを自動で記入')]) {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(gate(FakeApp(), locale: Locale(lang)));
      await t.pumpAndSettle();
      await tap(t, 'onboarding_next');
      await tap(t, 'onboarding_next');
      expect(find.text(title), findsOneWidget);
      final size = gb(kModelBytes);
      expect(title.contains(size) || title.contains('AI'), isFalse);
      final small = t.widget<Text>(find.byKey(const ValueKey('onboarding_size')));
      expect(small.data, contains(size));
      expect(small.style, Theme.of(t.element(find.byKey(const ValueKey('onboarding_size')))).textTheme.bodySmall);
      // the size appears nowhere else on the screen
      expect(find.textContaining(size), findsOneWidget);
    }
  });

  test('the onboarding code imports no picker, camera or permission API', () {
    final src = File('lib/screens/onboarding/onboarding.dart').readAsLinesSync().map((l) => l.replaceFirst(RegExp(r'//.*$'), '')).join('\n');
    expect(RegExp(r'image_picker|file_picker|permission|camera\b|\.capture\(|\.choose\(|pickModelFile').hasMatch(src), isFalse);
  });

  test('language follows the device, else the provisional fallback (Japanese)', () {
    const supported = [Locale('en'), Locale('ja')];
    expect(resolveLocale(const [Locale('en', 'US')], supported), const Locale('en'));
    expect(resolveLocale(const [Locale('ja', 'JP')], supported), const Locale('ja'));
    expect(resolveLocale(const [Locale('de'), Locale('en')], supported), const Locale('en'));
    expect(resolveLocale(const [Locale('fr')], supported), const Locale('ja'));
    expect(resolveLocale(null, supported), const Locale('ja'));
  });
}
