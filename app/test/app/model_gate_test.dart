// The model gate (coordinator 2026-12-13): phones (and iPads running the iPhone app) below the memory floor never
// load the model; a load that failed or was killed is remembered, never retried automatically, and Settings offers
// Try again. Scan and Settings say it in one plain sentence (en, ja). No crash, no retry loop.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_delivery.dart' show ModelDeliveryKind;
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:chobomaru/screens/settings/model_section.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/model_ui_test.dart' show FakeModel;
import '../support/shell_fakes.dart';
import 'app_model_test.dart' show Dirs, FakeRuntime;

/// ProcessInfo.physicalMemory as devices report it (approximate: a 4 GB device reports below a nominal 4 GiB).
const iphone4gb = 3900000000; // e.g. iPhone 12 / 13 (4 GB)
const iphone15 = 5900000000; // the tested base iPhone 15 (6 GB)
const ipad4gb = 3900000000; // an iPad with 4 GB running the iPhone app (compatibility mode)
const ipad8gb = 7900000000; // an iPad with 8 GB

/// Fails every load until [failures] is used up (an OOM-style failure: the core reports an error).
class FailingRuntime extends FakeRuntime {
  FailingRuntime({this.failures = 1 << 30});
  int failures;
  @override
  Future<int> loadModel(Map<String, Object?> spec) async {
    loads.add(spec);
    if (failures > 0) {
      failures--;
      throw StateError('failed to allocate buffer');
    }
    return 900;
  }
}

AppModel gated(Dirs d, FakeRuntime rt, {int? physical}) => AppModel(
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      gate: ModelGate(),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => rt,
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {'engine': e, 'lines': const []},
        tempDirs: () async => [Directory('${d.base.path}/no-temp')],
        memory: () async => {'physical': physical, 'phys_footprint': 1000},
      ),
    );

class BlockedApp extends FakeApp {
  BlockedApp(this.block) : super(loaded: false);
  final String block;
  @override
  String? get modelBlock => block;
  @override
  bool get belowMemoryFloor => block == 'device'; // a known reading below the floor
}

class GateModel extends FakeModel implements AppServices {
  GateModel(this.block);
  String? block;
  int retries = 0;
  @override
  String? get modelBlock => block;
  @override
  bool get belowMemoryFloor => block == 'device';
  @override
  Future<void> retryModelLoad() async {
    retries++;
    block = null;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Widget settings(ModelFileServices m, {Locale locale = const Locale('en'), ModelDeliveryKind kind = ModelDeliveryKind.documents}) => MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: ListView(children: [ModelSection(m: m, kind: kind, store: true)])));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  setUp(() {
    d = Dirs();
    d.modelFile();
  });
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  File marker() => File('${d.support.path}/model-load.json');

  group('memory floor', () {
    test('the threshold: 5.0e9 bytes, between 4 GB devices (about 3.6-4.0e9) and 6 GB ones (about 5.6-6.0e9)', () {
      expect(kMinPhysicalMemory, 5000000000);
      expect(iphone4gb < kMinPhysicalMemory && iphone15 > kMinPhysicalMemory, isTrue);
    });

    for (final (name, physical) in [('4 GB iPhone', iphone4gb), ('4 GB iPad (iPhone app in compatibility mode)', ipad4gb)]) {
      test('$name: the model is never loaded, no retry; Scan works without AI', () async {
        final rt = FakeRuntime();
        final m = gated(d, rt, physical: physical);
        await m.readSettings();
        await m.init();
        await m.load();
        expect(rt.loads, isEmpty);
        expect(m.modelBlock, 'device');
        expect(m.aiAvailable, isFalse);
        expect(m.scanBlocker, isNull); // Scan is open (no-AI mode)
        await expectLater(m.ensureModelLoaded(), throwsA(isA<ModelUnavailable>().having((e) => e.kind, 'kind', 'device')));
        await m.retryModelLoad(); // never below the floor
        await m.setModelEnabled(false);
        await m.setModelEnabled(true);
        expect(rt.loads, isEmpty);
        expect(marker().existsSync(), isFalse);
      });
    }

    for (final (name, physical) in [('6 GB iPhone 15', iphone15), ('8 GB iPad', ipad8gb), ('unknown memory', null)]) {
      test('$name: loads as before', () async {
        final rt = FakeRuntime();
        final m = gated(d, rt, physical: physical);
        await m.readSettings();
        await m.init();
        await m.load();
        expect(rt.loads, hasLength(1));
        expect(m.modelLoaded, isTrue);
        expect(m.modelBlock, isNull);
        expect(marker().existsSync(), isFalse); // removed after a good load
      });
    }
  });

  group('failed load', () {
    test('a failed load is remembered: the relaunch does not load again (no kill loop)', () async {
      final rt = FailingRuntime();
      final m = gated(d, rt, physical: iphone15);
      await m.readSettings();
      await m.init();
      await m.load();
      expect(m.modelLoaded, isFalse);
      expect(m.modelBlock, 'failed');
      expect(m.aiAvailable, isFalse);
      final tries = rt.loads.length; // the GPU try and the CPU fallback of ONE load
      expect(tries, 2);
      await m.load(); // nothing calls it again by itself, and a call does not load
      expect(rt.loads, hasLength(tries));
      expect((jsonDecode(marker().readAsStringSync()) as Map)['state'], 'failed');

      final again = gated(d, rt, physical: iphone15);
      await again.readSettings();
      await again.init();
      await again.load();
      expect(rt.loads, hasLength(tries), reason: 'the next launch never repeats a failed load');
      expect(again.modelBlock, 'failed');
      expect(again.loadFailure, contains('failed to allocate buffer'));
    });

    test('killed during the load (the marker is still "loading" at the next launch): no auto-load, the plain state', () async {
      marker()
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'state': 'loading', 'utc': '2026-12-13T00:00:00Z'}));
      final rt = FakeRuntime();
      final m = gated(d, rt, physical: iphone15);
      await m.readSettings();
      await m.init();
      await m.load();
      expect(rt.loads, isEmpty);
      expect(m.modelBlock, 'failed');
      expect(m.loadFailure, 'killed during the load');
      expect((jsonDecode(marker().readAsStringSync()) as Map)['state'], 'failed');
    });

    test('a load writes the marker before the core call (a kill then leaves it behind)', () async {
      late Map<String, Object?> seen;
      final rt = _PeekRuntime(() => seen = jsonDecode(marker().readAsStringSync()) as Map<String, Object?>);
      final m = gated(d, rt, physical: iphone15);
      await m.readSettings();
      await m.init();
      await m.load();
      expect(seen['state'], 'loading');
      expect(marker().existsSync(), isFalse);
    });

    test('Try again: forgets the failure and loads once; the next launch auto-loads again', () async {
      final rt = FailingRuntime(failures: 2); // the GPU try and the CPU fallback fail once
      final m = gated(d, rt, physical: iphone15);
      await m.readSettings();
      await m.init();
      await m.load();
      expect(m.modelBlock, 'failed');
      await m.retryModelLoad();
      expect(m.modelLoaded, isTrue);
      expect(m.modelBlock, isNull);
      expect(marker().existsSync(), isFalse);
      final next = FakeRuntime();
      final again = gated(d, next, physical: iphone15);
      await again.readSettings();
      await again.init();
      await again.load();
      expect(next.loads, hasLength(1));
    });
  });

  group('screens', () {
    testWidgets('Settings, below the floor: one plain sentence (en, ja), no Try again', (t) async {
      await t.pumpWidget(settings(GateModel('device')));
      await t.pumpAndSettle();
      expect(find.text('AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.'), findsOneWidget);
      expect(find.byKey(const ValueKey('model_try_again')), findsNothing);
      await t.pumpWidget(settings(GateModel('device'), locale: const Locale('ja'), kind: ModelDeliveryKind.bundled));
      await t.pumpAndSettle();
      expect(find.text('AIでの読み取りには、メモリが6GB以上のiPhoneが必要です。入力は手動でできます。'), findsOneWidget);
    });

    testWidgets('Settings, failed load (bundled store): the sentence and Try again / もう一度試す', (t) async {
      final m = GateModel('failed');
      await t.pumpWidget(settings(m, kind: ModelDeliveryKind.bundled));
      await t.pumpAndSettle();
      expect(find.text('The AI model could not start on this phone. You can still make entries by hand.'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('model_try_again')));
      await t.pumpAndSettle();
      expect(m.retries, 1);
      expect(find.byKey(const ValueKey('model_block')), findsNothing);
      await t.pumpWidget(settings(GateModel('failed'), locale: const Locale('ja'), kind: ModelDeliveryKind.bundled));
      await t.pumpAndSettle();
      expect(find.text('もう一度試す'), findsOneWidget);
      expect(find.text('このiPhoneではAIモデルを起動できませんでした。入力は手動でできます。'), findsOneWidget);
    });

    for (final size in [const Size(390, 844), const Size(1024, 1366)]) {
      testWidgets('Scan, below the floor, at ${size.width.toInt()} pt wide (iPhone; an iPad window): the sentence, no crash', (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        for (final (locale, text) in [
          (const Locale('en'), 'AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.'),
          (const Locale('ja'), 'AIでの読み取りには、メモリが6GB以上のiPhoneが必要です。入力は手動でできます。'),
        ]) {
          final f = BlockedApp('device');
          await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: locale, home: ScanScreen(scan: f, source: FakeImageSource()))));
          await t.pumpAndSettle();
          expect(find.text(text), findsOneWidget);
          expect(t.takeException(), isNull);
        }
      });
    }

    testWidgets('Scan, failed load: the failed-load sentence', (t) async {
      final f = BlockedApp('failed');
      await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: ScanScreen(scan: f, source: FakeImageSource()))));
      await t.pumpAndSettle();
      expect(find.text('The AI model could not start on this phone. You can still make entries by hand.'), findsOneWidget);
    });
  });
}

class _PeekRuntime extends FakeRuntime {
  _PeekRuntime(this.peek);
  final void Function() peek;
  @override
  Future<int> loadModel(Map<String, Object?> spec) async {
    peek();
    return super.loadModel(spec);
  }
}
