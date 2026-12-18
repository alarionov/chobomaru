// AppModel in a store-packs build: the memory gate before any pack request (also with an unknown memory reading),
// the model loaded through the paths resolved once, with the pins and the verified size+mtime (the core trusts them),
// no Documents sha cache, Delete AI model, a core-reported mismatch, and everything else usable without the model.
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/packs/pack_registry.dart';
import 'package:chobomaru/app/shell.dart' show gatePackResume;
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_pack_platform.dart';
import '../../support/fake_subscription_store.dart';
import '../../support/wait.dart';
import '../app_model_test.dart' show Dirs, FakeRuntime, receiptLines;

class ShaRuntime extends FakeRuntime {
  String sha = 'ab' * 32;
  @override
  Future<String> metrics() async => '{"model_sha256":"$sha","adapter_sha256":"${'cd' * 32}"}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  late FakePackPlatform fake;
  late File modelF, adapterF;
  setUp(() {
    d = Dirs();
    // the system's files (the daemon's container on a phone): outside Documents
    modelF = File('${d.base.path}/daemon/Staging/model/gemma.gguf')..createSync(recursive: true)..writeAsStringSync('GGUF model');
    adapterF = File('${d.base.path}/daemon/Staging/addon/v3b.gguf')..createSync(recursive: true)..writeAsStringSync('GGUF addon');
    fake = FakePackPlatform(modelPath: modelF.path, adapterPath: adapterF.path)
      ..modelSha = 'ab' * 32
      ..adapterSha = 'cd' * 32;
  });
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  AppModel packsModel(FakeRuntime rt, {int? physical = 6000000000}) => AppModel(
        platform: const PlatformDefaults(isIOS: true, isSimulator: false),
        env: AppEnv(
          rootDir: () async => d.root,
          supportDir: () async => d.support,
          startRuntime: () async => rt,
          ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
          ocr: (p, e) async => {'engine': e, 'lines': receiptLines},
          tempDirs: () async => [Directory('${d.base.path}/no-temp')],
          deliveryKind: ModelDeliveryKind.packs,
          packPlatform: fake,
          memory: () async => {'physical': physical},
          modelSha256: 'ab' * 32,
          adapterSha256: 'cd' * 32,
        ),
        gate: ModelGate(),
      );

  test('below the memory floor: no pack request at all; AI reading off, everything else usable', () async {
    final m = packsModel(FakeRuntime(), physical: 3800000000);
    await m.readSettings();
    await m.init();
    expect(fake.calls, isEmpty);
    expect(m.modelBlock, 'device');
    expect(m.aiAvailable, isFalse);
    expect(m.scanBlocker, isNull, reason: 'scanning without AI still works');
    expect(m.packs.aiState, AiModelState.gated);
    await m.packs.start();
    expect(fake.calls, isEmpty);
  });

  test('memory unknown in a packs build: treated as below the floor (never asks the system)', () async {
    final m = packsModel(FakeRuntime(), physical: null);
    await m.readSettings();
    await m.init();
    expect(fake.calls, isEmpty);
    expect(m.modelBlock, 'device');
    // unknown is never shown as too small (Mac paywall journey 2026-12-14), and still never requests a pack
    expect(m.belowMemoryFloor, isFalse);
    await m.packs.start();
    expect(fake.calls.where((c) => c.startsWith('ensure:')), isEmpty);
  });

  test('the memory reading is followed by a notify (what the user sees follows it); known small is belowMemoryFloor', () async {
    for (final (physical, below) in [(6000000000, false), (3800000000, true)]) {
      final m = packsModel(FakeRuntime(), physical: physical);
      await m.readSettings();
      final seen = <int?>[];
      m.addListener(() => seen.add(m.physicalMemory));
      await m.init();
      expect(seen, contains(physical));
      expect(m.belowMemoryFloor, below);
    }
  });

  test('not downloaded: AI off, the model absent, nothing in Documents, no load', () async {
    final rt = FakeRuntime();
    final m = packsModel(rt);
    await m.readSettings();
    await m.init();
    expect(m.packs.aiState, AiModelState.notDownloaded);
    expect(m.modelPresent, isFalse);
    expect(m.aiAvailable, isFalse);
    expect(m.scanBlocker, isNull);
    expect(rt.loads, isEmpty);
    expect(m.packDelivery, same(m.packs));
    expect(modelDeliveryFor(m, kind: ModelDeliveryKind.packs, modelPath: m.modelPath), same(m.packs));
  });

  test('local and verified at launch: loads through the resolved path with the pins and the verified size+mtime', () async {
    fake.local.updateAll((_, _) => const PackStatus(PackLocal.available));
    final rt = ShaRuntime();
    final m = packsModel(rt);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    expect(m.modelLoaded, isTrue);
    expect(m.aiAvailable, isTrue);
    final spec = rt.loads.single;
    expect(spec['model'], modelF.path);
    expect(spec['adapter'], adapterF.path);
    expect(spec['model_sha256'], 'ab' * 32);
    expect(spec['adapter_sha256'], 'cd' * 32);
    final st = modelF.statSync();
    expect(spec['model_size'], st.size);
    expect(spec['model_mtime'], st.modified.millisecondsSinceEpoch ~/ 1000);
    expect(spec['state_dir'], '${d.root.path}/models/states');
    expect(File('${d.root.path}/models/$modelFileName.sha256.json').existsSync(), isFalse, reason: 'no Documents sha cache for packs');
    expect(File('${d.support.path}/model-verified.json').existsSync(), isTrue);
    expect(m.packs.diag.loadSeconds, closeTo(1.234, 0.001));
    // a second load in the same process (switch off and on) does not resolve the paths again
    await m.setModelEnabled(false);
    await m.setModelEnabled(true);
    await m.ensureModelLoaded();
    expect(fake.pathsCalls, 1);
  });

  test('Download from the app: verified, then loaded (the switch on); Delete AI model removes both packs', () async {
    final rt = ShaRuntime();
    final m = packsModel(rt);
    await m.readSettings();
    await m.init();
    await m.packs.start();
    await m.ensureModelLoaded();
    expect(rt.loads.single['model'], modelF.path);
    expect(m.modelFilesBytes, kModelBytes + kAdapterBytes);
    await m.deleteModelFiles();
    expect(fake.calls.where((c) => c.startsWith('remove:')), ['remove:$kModelPackId', 'remove:$kAdapterPackId']);
    expect(m.modelPresent, isFalse);
    expect(m.modelLoaded, isFalse);
    expect(m.packs.aiState, AiModelState.notDownloaded);
    expect(File('${d.root.path}/reset-log.jsonl').readAsStringSync(), contains('pack $kModelPackId'));
    expect(modelF.existsSync(), isTrue, reason: 'the app never deletes the system files itself');
  });

  test('the core reports another model hash: unloaded, never used, failed (verify)', () async {
    fake.local.updateAll((_, _) => const PackStatus(PackLocal.available));
    final rt = ShaRuntime()..sha = '00' * 32;
    final m = packsModel(rt);
    await m.readSettings();
    await m.init();
    await m.load();
    expect(m.modelLoaded, isFalse);
    expect(rt.unloads, greaterThanOrEqualTo(1));
    expect(m.packs.aiState, AiModelState.failed);
    expect(m.packs.failureKind, PackFailureKind.verify);
    expect(m.aiAvailable, isFalse);
  });

  test('M8: an old pack id of ours goes only after the new model loaded (registry in Application Support)', () async {
    File('${d.support.path}/packs-requested.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"model-gemma4e2b-q4km-0":{"bytes":3000000000}}');
    fake.local['model-gemma4e2b-q4km-0'] = const PackStatus(PackLocal.available);
    fake.local.updateAll((_, _) => const PackStatus(PackLocal.available));
    final m = packsModel(ShaRuntime());
    await m.readSettings();
    await m.init();
    expect(fake.calls.where((c) => c.startsWith('remove:')), isEmpty, reason: 'verified, not loaded yet');
    await m.ensureModelLoaded();
    await pumpEventQueue();
    expect(m.modelLoaded, isTrue);
    expect(fake.calls.where((c) => c.startsWith('remove:')), ['remove:model-gemma4e2b-q4km-0']);
    expect(File('${d.support.path}/packs-requested.json').readAsStringSync(), '{}');
  });

  test('M8: a free-space reading below the need stops the download before any ensure', () async {
    final m = AppModel(
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => FakeRuntime(),
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {'engine': e, 'lines': receiptLines},
        tempDirs: () async => [Directory('${d.base.path}/no-temp')],
        deliveryKind: ModelDeliveryKind.packs,
        packPlatform: fake,
        memory: () async => {'physical': 6000000000},
        freeSpace: () async => 1000000000,
      ),
      gate: ModelGate(),
    );
    await m.readSettings();
    await m.init();
    await m.packs.start();
    expect(m.packs.failureKind, PackFailureKind.storage);
    expect(fake.calls.where((c) => c.startsWith('ensure')), isEmpty);
  });

  test('import from Files and Remove add-on do nothing in a packs build', () async {
    final m = packsModel(FakeRuntime());
    await m.readSettings();
    await m.init();
    final picked = File('${d.base.path}/picked.gguf')..writeAsStringSync('GGUF');
    expect((await m.importModel(picked.path)).ok, isFalse);
    await m.removeAdapter();
    expect(fake.calls.where((c) => c.startsWith('remove')), isEmpty);
  });

  // Paywall on (build 5): a download the user requested earlier resumes at launch only while the subscription grants
  // access; held while locked (never subscribed / expired / checking with nothing remembered), it resumes as soon as
  // access is granted. The wiring of the real app (lib/app/shell.dart gatePackResume), not a fake.
  group('resume on launch and the subscription (paywall on)', () {
    void requestedEarlier() {
      d.support.createSync(recursive: true);
      PackRegistry(File('${d.support.path}/packs-requested.json'))
        ..drop(kModelPackId)
        ..drop(kAdapterPackId)
        ..add(kModelPackId, kModelBytes)
        ..add(kAdapterPackId, kAdapterBytes);
    }

    Future<void> settle(bool Function() done) => until(done, what: 'the resumed ensure');

    Iterable<String> ensures() => fake.calls.where((c) => c.startsWith('ensure:'));

    test('locked (expired): no ensure at launch; Restore grants access and the held download resumes', () async {
      requestedEarlier();
      final store = FakeSubscriptionStore(reading: const StoreReading(state: 'expired'))..afterRestore = subscribedReading;
      final c = testController(store);
      await c.start();
      final m = packsModel(FakeRuntime());
      gatePackResume(m, c);
      await m.readSettings();
      await m.init();
      expect(ensures(), isEmpty, reason: 'a locked user never resumes the 3.2 GB download');
      expect(m.packs.aiState, AiModelState.notDownloaded);
      expect(m.packs.resumeHeld, isTrue);
      await c.restore();
      await settle(() => ensures().isNotEmpty);
      expect(ensures(), isNotEmpty, reason: 'resumes once entitled, without a tap');
      c.dispose();
    });

    test('still downloading in the system from an earlier process, locked: not attached; attached once entitled', () async {
      requestedEarlier();
      fake.local[kModelPackId] = const PackStatus(PackLocal.downloading, done: 1000, total: kModelBytes);
      final store = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..afterPurchase = subscribedReading;
      final c = testController(store);
      await c.start();
      final m = packsModel(FakeRuntime());
      gatePackResume(m, c);
      await m.readSettings();
      await m.init();
      expect(ensures(), isEmpty);
      expect(m.packs.aiState, AiModelState.notDownloaded);
      await c.purchase(kSubscriptionProductId);
      await settle(() => ensures().isNotEmpty);
      expect(ensures(), isNotEmpty);
      c.dispose();
    });

    test('entitled, and an offline subscriber (could_not_check with a valid remembered expiry): resumes at launch', () async {
      for (final (reading, prefs) in <(StoreReading?, Map<String, Object?>)>[
        (subscribedReading, {}),
        (null, {kSubscriptionPrefKey: StoredEntitlement(expires: DateTime.utc(2027, 5, 10), seen: DateTime.utc(2027, 4, 9)).toJson()}),
      ]) {
        fake.calls.clear();
        fake.local.updateAll((_, _) => const PackStatus(PackLocal.absent));
        requestedEarlier();
        final c = testController(FakeSubscriptionStore(reading: reading), prefs: prefs);
        await c.start();
        expect(c.entitled, isTrue);
        final m = packsModel(FakeRuntime());
        gatePackResume(m, c);
        await m.readSettings();
        await m.init();
        await settle(() => ensures().isNotEmpty);
        expect(ensures(), isNotEmpty, reason: '$reading');
        c.dispose();
      }
    });

    test('no paywall: unchanged (the resume is never asked about)', () async {
      requestedEarlier();
      final c = testController(const NoPaywallStore());
      final m = packsModel(FakeRuntime());
      gatePackResume(m, c);
      await m.readSettings();
      await m.init();
      await settle(() => ensures().isNotEmpty);
      expect(ensures(), isNotEmpty);
    });
  });
}
