// The store-packs build on Scan and in Settings (lib/screens/scan/scan_screen.dart, lib/screens/settings/): the
// AI model card on both, nothing asked before the user's tap, the opt-in notification (default off; iOS asked only
// from the switch), Delete AI model with a confirm, the mascot (still under Reduce Motion) while downloading, and
// the pack-probe diagnostics line: visible (no hidden gesture) in a probe build, absent from a store build without
// CHOBO_PACK_PROBE, and with the Developer switch in a dev packs build. A bundled build shows none of it.
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/packs/pack_verify.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_pack_platform.dart';
import '../../support/shell_fakes.dart';

/// FakeApp with the model services and a real PackDelivery over the fake channel.
class PackApp extends FakeApp implements ModelFileServices, PackHost {
  PackApp(this.fake, String verified, {bool memoryOk = true}) : super(loaded: false) {
    packs = PackDelivery(
      platform: fake,
      memoryOk: () => memoryOk,
      cache: PackVerifyCache(File(verified)),
      stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1),
      notify: () => settings.values['pack_notify'] == true,
    )..addListener(notifyListeners);
  }
  final FakePackPlatform fake;
  late final PackDelivery packs;
  final calls = <String>[];
  @override
  ModelDelivery get packDelivery => packs;
  @override
  bool get modelPresent => packs.aiState == AiModelState.ready;
  @override
  set modelPresent(bool _) {}
  @override
  bool modelEnabled = true;
  @override
  Future<void> setModelEnabled(bool on) async => modelEnabled = on;
  @override
  int? get adapterBytes => modelPresent ? kAdapterBytes : null;
  @override
  int? freeBytes = 40 * 1000 * 1000 * 1000;
  @override
  Future<int?> refreshFreeSpace() async => freeBytes;
  @override
  Future<SpaceCheck> spaceFor(ModelSource source) async => SpaceCheck.forFetch(free: freeBytes);
  @override
  int get modelFilesBytes => kModelBytes + kAdapterBytes;
  @override
  Future<void> deleteModelFiles() async {
    calls.add('delete');
    await packs.removePacks();
  }

  @override
  Future<void> removeAdapter() async {}
  @override
  Future<ImportResult> importModel(String pickedPath, {void Function(int done, int total)? onProgress, Future<void>? cancel}) async =>
      const ImportResult(ImportEnd.failed, detail: 'packs');
  @override
  Future<void> recheckModel() async {}
}

void main() {
  late Directory tmp;
  late FakePackPlatform fake;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chobo_pack_screens_');
    fake = FakePackPlatform();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(800, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<PackApp> app({bool memoryOk = true, bool local = false}) async {
    if (local) fake.local.updateAll((_, _) => const PackStatus(PackLocal.available));
    final a = PackApp(fake, '${tmp.path}/v.json', memoryOk: memoryOk);
    await a.packs.check();
    return a;
  }

  Future<void> settings(WidgetTester t, PackApp a,
      {ModelDeliveryKind kind = ModelDeliveryKind.packs, bool store = true, bool probe = false, Locale locale = const Locale('en')}) async {
    tall(t);
    await t.pumpWidget(AppScope(
        services: a,
        child: ChoboMaterialApp(locale: locale, home: SettingsScreen(key: UniqueKey(), s: a, store: store, deliveryKind: kind, probe: probe))));
    await t.pump();
  }

  group('Settings', () {
    testWidgets('the card with Download; nothing asked of the system before the tap; the tap downloads', (t) async {
      final a = await app();
      await settings(t, a);
      expect(find.byKey(const ValueKey('ai_model_card')), findsOneWidget);
      expect(fake.calls, ['status']);
      await t.tap(find.byKey(const ValueKey('ai_model_download')));
      await t.pump();
      await t.pump();
      expect(fake.calls, containsAll(['ensure:$kModelPackId', 'ensure:$kAdapterPackId']));
      expect(a.packs.aiState, AiModelState.ready);
    });

    testWidgets('"Notify me when ready": off by default; on asks iOS then saves; denied stays off and says why', (t) async {
      final a = await app();
      await settings(t, a);
      final sw = find.byKey(const ValueKey('pack_notify'));
      expect(t.widget<SwitchListTile>(sw).value, isFalse);
      expect(fake.calls, isNot(contains('notify')), reason: 'no permission asked at launch');
      fake.notifyGranted = false;
      await t.tap(sw);
      await t.pump();
      expect(fake.calls, contains('notify'));
      expect(a.settings.values['pack_notify'], isNull);
      expect(find.text('Notifications for this app are off in the iOS Settings app.'), findsOneWidget);
      fake.notifyGranted = true;
      await t.tap(sw);
      await t.pump();
      expect(a.settings.values['pack_notify'], isTrue);
      expect(t.widget<SwitchListTile>(sw).value, isTrue);
      // the request passes it on
      await a.packs.start();
      expect(fake.calls, contains('ensure:$kModelPackId:notify'));
    });

    testWidgets('Delete AI model is its own action and asks first (Cancel keeps it; Delete removes both packs)', (t) async {
      final a = await app(local: true);
      expect(a.packs.aiState, AiModelState.ready);
      await settings(t, a);
      await t.tap(find.byKey(const ValueKey('model_delete')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('model_delete_confirm')), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(a.calls, isEmpty);
      expect(fake.calls.where((c) => c.startsWith('remove:')), isEmpty);
      await t.tap(find.byKey(const ValueKey('model_delete')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('model_delete_confirm')));
      await t.pumpAndSettle();
      expect(a.calls, ['delete']);
      expect(fake.calls.where((c) => c.startsWith('remove:')), ['remove:$kModelPackId', 'remove:$kAdapterPackId']);
      expect(a.packs.aiState, AiModelState.notDownloaded);
      expect(find.byKey(const ValueKey('ai_model_download')), findsOneWidget);
    });

    testWidgets('memory-gated (ja): the plain sentence, no Download, no notification switch, nothing asked', (t) async {
      final a = await app(memoryOk: false);
      await settings(t, a, locale: const Locale('ja'));
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data, 'AIでの読み取りには、メモリが6GB以上のiPhoneが必要です。入力は手動でできます。');
      expect(find.byKey(const ValueKey('ai_model_download')), findsNothing);
      expect(find.byKey(const ValueKey('pack_notify')), findsNothing);
      expect(fake.calls, isEmpty);
    });

    group('pack-probe diagnostics (build_flags packProbeUi)', () {
      testWidgets('probe build (store): the line shows visibly, without any gesture, with Copy', (t) async {
        final a = await app(local: true);
        await settings(t, a, probe: true);
        expect(find.byKey(const ValueKey('pack_diagnostics_line')), findsOneWidget);
        expect(find.byKey(const ValueKey('pack_diagnostics_copy')), findsOneWidget);
        // the line is not a path to any feature: the card and Delete are there anyway
        expect(find.byKey(const ValueKey('model_delete')), findsOneWidget);
      });

      testWidgets('store build without CHOBO_PACK_PROBE: no line (and a long press on the header reveals nothing)', (t) async {
        final a = await app(local: true);
        await settings(t, a);
        expect(find.byKey(const ValueKey('pack_diagnostics')), findsNothing);
        await t.longPress(find.byKey(const ValueKey('model_header')));
        await t.pump();
        expect(find.byKey(const ValueKey('pack_diagnostics')), findsNothing);
      });

      testWidgets('dev packs build: with the Developer switch only', (t) async {
        final a = await app(local: true);
        await settings(t, a, store: false);
        expect(find.byKey(const ValueKey('pack_diagnostics')), findsNothing);
        a.developer.value = true;
        await settings(t, a, store: false);
        expect(find.byKey(const ValueKey('pack_diagnostics')), findsOneWidget);
      });

      testWidgets('a bundled build: no card, no line, even with the probe define', (t) async {
        final a = await app(local: true);
        await settings(t, a, kind: ModelDeliveryKind.bundled, probe: true);
        expect(find.byKey(const ValueKey('ai_model_card')), findsNothing);
        expect(find.byKey(const ValueKey('pack_diagnostics')), findsNothing);
        expect(find.byKey(const ValueKey('pack_notify')), findsNothing);
      });
    });
  });

  group('Scan', () {
    Future<void> scan(WidgetTester t, PackApp a, {bool reduceMotion = false, ModelDeliveryKind kind = ModelDeliveryKind.packs}) async {
      tall(t);
      await t.pumpWidget(AppScope(
          services: a,
          child: ChoboMaterialApp(
              locale: const Locale('en'),
              home: Builder(
                  builder: (c) => MediaQuery(
                      data: MediaQuery.of(c).copyWith(disableAnimations: reduceMotion),
                      child: ScanScreen(scan: a, source: FakeImageSource(), deliveryKind: kind))))));
      await t.pump();
    }

    testWidgets('model absent: AI reading off with the card; Download on the tap only; the ready notice once', (t) async {
      final a = await app();
      await scan(t, a);
      expect(a.aiAvailable, isFalse);
      expect(find.byKey(const ValueKey('ai_model_card')), findsOneWidget);
      expect(find.text('To read receipts with AI, download the AI model (3.2 GB). Wi-Fi is recommended. Meanwhile you can still add entries by hand and use the Book, Summary and Export.'),
          findsOneWidget);
      expect(fake.calls, ['status']);
      await t.tap(find.byKey(const ValueKey('ai_model_download')));
      await t.pump();
      await t.pump();
      expect(a.packs.aiState, AiModelState.ready);
      await t.pump();
      expect(find.byKey(const ValueKey('ai_model_card')), findsNothing);
      expect(find.byKey(const ValueKey('ai_model_ready_notice')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('ai_model_ready_ok')));
      await t.pump();
      expect(find.byKey(const ValueKey('ai_model_ready_notice')), findsNothing);
    });

    testWidgets('downloading: the mascot on the long wait; its still under Reduce Motion', (t) async {
      final a = await app();
      fake.ensureGate = Completer<void>();
      unawaited(a.packs.start());
      await scan(t, a);
      expect(find.byKey(const ValueKey('brand_progress_loop')), findsOneWidget);
      await scan(t, a, reduceMotion: true);
      expect(find.byKey(const ValueKey('brand_progress_still')), findsOneWidget);
      expect(find.byKey(const ValueKey('brand_progress_loop')), findsNothing);
      fake.ensureGate!.complete();
      await t.pump();
      await t.pump();
    });

    testWidgets('memory-gated: no card, the no-AI note; nothing asked of the system', (t) async {
      final a = await app(memoryOk: false);
      await scan(t, a);
      expect(find.byKey(const ValueKey('ai_model_card')), findsNothing);
      expect(find.byKey(const ValueKey('scan_no_ai')), findsOneWidget);
      expect(fake.calls, isEmpty);
    });

    testWidgets('a bundled build: no card', (t) async {
      final a = await app();
      await scan(t, a, kind: ModelDeliveryKind.bundled);
      expect(find.byKey(const ValueKey('ai_model_card')), findsNothing);
    });
  });

  // M8: the M5 screenshot (Scan card while downloading) had the bar barely visible at the card's top edge. The bar,
  // the percent and the size must be clearly visible on Scan and in Settings, at the default text size and at the
  // largest Dynamic Type (accessibility XXXL, about 3.1x body text). Sizes and positions, no golden files.
  group('the progress bar layout (M8)', () {
    Future<PackApp> downloading(WidgetTester t) async {
      final a = await app();
      fake.ensureGate = Completer<void>();
      unawaited(a.packs.start());
      await t.pump();
      fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1553369136, total: kModelBytes));
      fake.push(const PackEvent(kAdapterPackId, PackEventKind.downloading, done: 24172528, total: kAdapterBytes));
      await t.pump();
      return a;
    }

    Widget phone(double scale, Widget home) => Builder(
        builder: (c) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: home));

    void iPhone(WidgetTester t) {
      t.view.physicalSize = const Size(1179, 2556); // 393 x 852 points at 3x
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
    }

    void expectVisible(WidgetTester t, {required double scale}) {
      expect(t.takeException(), isNull, reason: 'no overflow at ${scale}x');
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      final card = t.getRect(find.byKey(const ValueKey('ai_model_card')));
      final text = t.getRect(find.byKey(const ValueKey('ai_model_state')));
      final bar = t.getRect(find.byKey(const ValueKey('ai_model_progress')));
      final pct = t.getRect(find.byKey(const ValueKey('ai_model_percent')));
      final size = t.getRect(find.byKey(const ValueKey('ai_model_size')));
      expect(bar.height, greaterThanOrEqualTo(8), reason: 'a bar you can see');
      expect(bar.width, greaterThanOrEqualTo(card.width * 0.6));
      expect(bar.top, greaterThanOrEqualTo(text.bottom + 8), reason: 'below the sentence, not at the top edge');
      expect(bar.top, greaterThanOrEqualTo(card.top + 16));
      for (final r in [pct, size]) {
        expect(r.top, greaterThanOrEqualTo(bar.bottom), reason: 'the percent and the size under the bar');
        expect(r.left, greaterThanOrEqualTo(card.left));
        expect(r.right, lessThanOrEqualTo(card.right));
        expect(r.bottom, lessThanOrEqualTo(card.bottom));
      }
      final appBar = t.getRect(find.byType(AppBar).first);
      for (final r in [bar, pct, size]) {
        expect(r.top, greaterThanOrEqualTo(appBar.bottom), reason: 'not under the app bar');
        expect(r.bottom, lessThanOrEqualTo(screen.height), reason: 'on screen');
      }
      expect(pct.height, greaterThanOrEqualTo(16 * scale), reason: 'the percent scales with the text size');
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_percent'))).data, '50%');
      final sizeText = t.widget<Text>(find.byKey(const ValueKey('ai_model_size'))).data!;
      expect(sizeText, '1.6 GB downloaded');
      // no GB total under the bar: the system's total is the compressed download (about 3.0 GB) while the card
      // names the space on the phone (3.2 GB); two totals would read as a contradiction
      for (final s in [sizeText, t.widget<Text>(find.byKey(const ValueKey('ai_model_percent'))).data!]) {
        expect(RegExp(r'\d+(\.\d)? ?[GM]B').allMatches(s).length, lessThanOrEqualTo(1), reason: s);
        expect(s, isNot(matches(RegExp(r' of |/|／'))), reason: s);
      }
    }

    for (final scale in [1.0, 3.1]) {
      testWidgets('Scan at ${scale}x', (t) async {
        final a = await downloading(t);
        iPhone(t);
        await t.pumpWidget(AppScope(
            services: a,
            child: ChoboMaterialApp(
                locale: const Locale('en'),
                home: phone(scale, ScanScreen(scan: a, source: FakeImageSource(), deliveryKind: ModelDeliveryKind.packs)))));
        await t.pump();
        expectVisible(t, scale: scale);
        fake.ensureGate!.complete();
        await t.pump();
        await t.pump();
      });

      testWidgets('Settings at ${scale}x', (t) async {
        final a = await downloading(t);
        iPhone(t);
        await t.pumpWidget(AppScope(
            services: a,
            child: ChoboMaterialApp(
                locale: const Locale('en'),
                home: phone(scale, SettingsScreen(s: a, store: true, deliveryKind: ModelDeliveryKind.packs)))));
        await t.pump();
        await t.ensureVisible(find.byKey(const ValueKey('ai_model_progress')));
        await t.pump();
        await t.drag(find.byType(Scrollable).first, const Offset(0, 200)); // the bar below the app bar, not at its edge
        await t.pump();
        expectVisible(t, scale: scale);
        fake.ensureGate!.complete();
        await t.pump();
        await t.pump();
      });
    }

    testWidgets('Settings shows the space the packs use, an old pack included', (t) async {
      final a = await app(local: true);
      a.packs.local = {...a.packs.local, 'model-gemma4e2b-q4km-0': const PackStatus(PackLocal.available)};
      a.packs.registry.add('model-gemma4e2b-q4km-0', 3000000000);
      await settings(t, a);
      expect(find.textContaining('Saved on this iPhone · 6.2 GB'), findsOneWidget);
      await a.packs.noteLoaded();
      await t.pump();
      expect(find.textContaining('Saved on this iPhone · 3.2 GB'), findsOneWidget);
    });
  });
}
