// The store build switch (lib/app/build_flags.dart, --dart-define=CHOBO_STORE=true): chat hidden (and kept in
// the dev build), no developer-only UI, the bundled-model Settings, and the licences screen.
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/settings/licenses.dart';
import 'package:chobomaru/screens/settings/model_section.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/ui/brand.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/chat/chat_fakes.dart' show FakeServices;
import '../screens/model_ui_test.dart' show FakeModel, wrap;
import '../support/shell_fakes.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget shell(FakeApp f, {required bool showChat}) => AppScope(
      services: f,
      child: ChoboMaterialApp(locale: const Locale('en'), home: HomePage(model: f, imageSource: FakeImageSource(), showChat: showChat)),
    );

void main() {
  group('chat flag', () {
    test('chat is in the store build (owner ruling: kChatInStore = true) and in the dev build', () {
      expect(kChatInStore, isTrue);
      expect(chatEnabled(store: true), isTrue);
      expect(chatEnabled(store: false), isTrue);
      expect(kStoreBuild, isFalse); // host tests run the default (dev) build
      expect(kChatEnabled, isTrue);
    });

    testWidgets('dev build: five tabs with Chat', (t) async {
      final f = FakeApp();
      await t.pumpWidget(shell(f, showChat: true));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tab_chat')), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(5));
    });

    testWidgets('store build (the default for store: true): five tabs with Chat, in every delivery mode', (t) async {
      final f = FakeApp();
      await t.pumpWidget(AppScope(
          services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: HomePage(model: f, imageSource: FakeImageSource(), store: true))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tab_chat')), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(5));
    });

    testWidgets('a build without chat (showChat: false): four tabs; Settings is still reached; a saved Chat tab opens Scan', (t) async {
      final f = FakeApp()..settings.lastTab = 3;
      await t.pumpWidget(shell(f, showChat: false));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tab_chat')), findsNothing);
      expect(find.byType(NavigationDestination), findsNWidgets(4));
      expect(t.state<HomePageState>(find.byType(HomePage)).tab, 0);
      await t.tap(find.byKey(const ValueKey('tab_settings')));
      await t.pumpAndSettle();
      expect(t.state<HomePageState>(find.byType(HomePage)).tab, 4);
      f.tabRequest.value = 3; // a request for the chat is ignored
      await t.pumpAndSettle();
      expect(t.state<HomePageState>(find.byType(HomePage)).tab, 4);
    });
  });

  group('developer-only UI', () {
    testWidgets('a book that cannot open: Reset book in a dev build only; the store build keeps Delete all as the one deletion path', (t) async {
      for (final store in [false, true]) {
        tall(t);
        final f = FakeApp()..bookOpenFailed = true;
        await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: SettingsScreen(key: ValueKey(store), s: f, store: store))));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(find.byKey(const ValueKey('wipe')), 200, scrollable: find.byType(Scrollable).first);
        expect(find.byKey(const ValueKey('wipe')), findsOneWidget, reason: 'store=$store');
        expect(find.byKey(const ValueKey('reset_book')), store ? findsNothing : findsOneWidget, reason: 'store=$store');
      }
    });

    testWidgets('dev build: the Developer switch and, when on, its section', (t) async {
      tall(t);
      final f = FakeApp();
      f.developer.value = true;
      await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: SettingsScreen(s: f, store: false))));
      await t.pumpAndSettle();
      for (final k in ['developer', 'export', 'gpu', 'ocr_join_rows', 'extract_format', 'dev_memory']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
    });

    testWidgets('store build: no Developer switch or section, even with developer on in settings.json', (t) async {
      tall(t);
      final f = FakeApp();
      f.developer.value = true;
      await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: SettingsScreen(s: f, store: true))));
      await t.pumpAndSettle();
      for (final k in ['developer', 'export', 'gpu', 'n_gpu_layers', 'n_threads', 'n_ctx', 'save_settings', 'extract_format', 'ocr_join_rows', 'dev_memory', 'dev_load', 'dev_sha', 'dev_adapter']) {
        expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
      }
      expect(find.text('Developer'), findsNothing);
      expect(find.byKey(const ValueKey('about_licenses')), findsOneWidget); // About stays
      expect(developerUi(store: true), isFalse);
    });

    testWidgets('store build: Get the model has no cable push; the model section no add-on removal', (t) async {
      tall(t);
      final m = FakeModel();
      await t.pumpWidget(wrap(Scaffold(body: ListView(children: [ModelSection(m: m, store: true)]))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('adapter_remove')), findsNothing);
      expect(find.byKey(const ValueKey('model_delete')), findsOneWidget);
      await t.pumpWidget(wrap(GetModelPage(m: m..modelPresent = false, store: true)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('cable_body')), findsNothing);
      expect(find.byKey(const ValueKey('get_recheck')), findsNothing);
      expect(find.byKey(const ValueKey('import_files')), findsOneWidget);

      await t.pumpWidget(wrap(GetModelPage(m: m, store: false)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('cable_body')), findsOneWidget); // dev build unchanged
    });

    test('provisional: no dark mode (always light)', () {
      expect(kDarkMode, isFalse);
      expect(themeOf('dark'), ThemeMode.light);
      expect(themeOf('system'), ThemeMode.light);
    });
  });

  group('bundled model in Settings', () {
    testWidgets('"included in the app", the size and the switch; no get, import, delete, add-on removal or Check again', (t) async {
      final m = FakeModel();
      await t.pumpWidget(wrap(Scaffold(body: ListView(children: [ModelSection(m: m, kind: ModelDeliveryKind.bundled, store: true)]))));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('model_bundled')), findsOneWidget);
      expect(find.byKey(const ValueKey('model_switch')), findsOneWidget);
      expect(find.text('AI model (included in the app)'), findsOneWidget);
      expect(find.textContaining('Included in the app · 3.1 GB'), findsOneWidget);
      expect(find.textContaining('free on this phone'), findsNothing); // no free-space figure
      for (final k in ['model_delete', 'adapter_remove', 'model_get', 'recheck', 'recheck_hint', 'import_files']) {
        expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
      }
      // the switch: off unloads (the model stays in the app), on loads again
      await t.tap(find.byKey(const ValueKey('model_switch')));
      await t.pumpAndSettle();
      expect(m.calls, ['enabled:false']);
      expect(find.byKey(const ValueKey('model_off_note')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('model_switch')));
      await t.pumpAndSettle();
      expect(m.calls, ['enabled:false', 'enabled:true']);
    });

    testWidgets('ja: 「アプリに含まれています」', (t) async {
      final m = FakeModel();
      await t.pumpWidget(AppScope(
          services: FakeServices(),
          child: MaterialApp(
              locale: const Locale('ja'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: ListView(children: [ModelSection(m: m, kind: ModelDeliveryKind.bundled, store: true)])))));
      await t.pumpAndSettle();
      expect(find.textContaining('アプリに含まれています · 3.1 GB'), findsOneWidget);
      expect(find.byKey(const ValueKey('recheck_hint')), findsNothing);
    });

    testWidgets('a missing bundle file: the reinstall sentence, the switch cannot be turned on', (t) async {
      final m = FakeModel()
        ..modelPresent = false
        ..modelLoaded = false;
      await t.pumpWidget(wrap(Scaffold(body: ListView(children: [ModelSection(m: m, kind: ModelDeliveryKind.bundled, store: true)]))));
      await t.pumpAndSettle();
      expect(find.textContaining('Reinstall the app'), findsOneWidget);
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('model_switch'))).onChanged, isNull);
      for (final k in ['model_get', 'recheck', 'recheck_hint']) {
        expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
      }
    });

    testWidgets('documents (default): today\'s controls', (t) async {
      final m = FakeModel();
      await t.pumpWidget(wrap(Scaffold(body: ListView(children: [ModelSection(m: m, store: false)]))));
      await t.pumpAndSettle();
      for (final k in ['model_switch', 'model_delete', 'adapter_remove', 'recheck']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
    });
  });

  group('licences', () {
    test('the hand-added native components and the model are in the LicenseRegistry', () async {
      registerNativeLicenses();
      final entries = await LicenseRegistry.licenses.toList();
      final packages = {for (final e in entries) ...e.packages};
      for (final p in ['Gemma 4', 'llama.cpp', 'ggml', 'PP-OCR models', 'ONNX Runtime', 'Monocypher', 'nlohmann/json', 'SQLite', 'Unicode data']) {
        expect(packages, contains(p));
      }
      String text(String p) => entries.firstWhere((e) => e.packages.contains(p)).paragraphs.map((x) => x.text).join('\n');
      expect(text('Gemma 4'), contains('Apache License'));
      expect(text('Gemma 4'), contains('quantised'));
      expect(text('Gemma 4'), contains('LoRA'));
      expect(text('llama.cpp'), contains('MIT License'));
      expect(text('PP-OCR models'), contains('Apache License'));
      expect(text('Monocypher'), contains('2-clause BSD'));
      expect(text('Monocypher'), contains('CC-0'));
      expect(text('ONNX Runtime'), contains('Microsoft'));
    });

    testWidgets('Settings > About > Licences opens the licence page', (t) async {
      tall(t);
      final f = FakeApp();
      await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: SettingsScreen(s: f))));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('about_licenses')));
      // the page loads the registry asynchronously (a spinner meanwhile): pump frames, not settle
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.byType(LicensePage), findsOneWidget);
    });

    // brand phase 2: the licence page named the app "Chobo" (a literal); its name now comes from Brand.
    for (final lang in ['en', 'ja']) {
      testWidgets('($lang) the licence page names the app with Brand.nameOf, never "Chobo"', (t) async {
        tall(t);
        await t.pumpWidget(ChoboMaterialApp(
          locale: Locale(lang),
          home: Builder(builder: (c) => TextButton(onPressed: () => openLicenses(c, version: '1.0.0'), child: const Text('open'))),
        ));
        await t.tap(find.text('open'));
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
        expect(t.widget<LicensePage>(find.byType(LicensePage)).applicationName, Brand.nameFor(lang));
        expect(find.text('Chobo'), findsNothing);
      });
    }
  });
}
