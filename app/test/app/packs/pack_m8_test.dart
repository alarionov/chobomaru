// Model asset packs, M8 (P15-CHANGES "Model asset packs, M8"): pack replacement and cleanup (every id of ours ever
// requested is listed; the old ones are removed only after the new model is verified AND loaded; a failed check
// keeps the old; a crash between the load and the remove is retried at the next launch), the space the packs use,
// every failure state with its plain en/ja sentence, its retry and the system's text verbatim (no network,
// interrupted, paused, not enough storage checked before `ensure`, failed check, unavailable, cancelled, app killed
// mid-download), and the memory gate (no request of any kind reaches the native side).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/packs/pack_registry.dart';
import 'package:chobomaru/app/packs/pack_verify.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/packs/ai_model_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_pack_platform.dart';
import '../../support/wait.dart';

const _avail = PackStatus(PackLocal.available);
const _oldModel = 'model-gemma4e2b-q4km-0';
const _oldBytes = 3000000000;

void main() {
  late Directory tmp;
  late FakePackPlatform fake;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chobo_packs_m8_');
    fake = FakePackPlatform();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File regFile() => File('${tmp.path}/packs-requested.json');
  var freeReads = 0;
  PackDelivery delivery({bool memoryOk = true, int? free, bool withFree = false, bool addonFirst = false, DateTime Function()? now}) {
    freeReads = 0;
    return PackDelivery(
      platform: fake,
      memoryOk: () => memoryOk,
      cache: PackVerifyCache(File('${tmp.path}/model-verified.json')),
      stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1),
      registry: PackRegistry(regFile()),
      addonFirst: addonFirst,
      now: now,
      freeSpace: withFree
          ? () async {
              freeReads++;
              return free;
            }
          : null,
    );
  }

  /// An earlier app version requested [_oldModel] and the system still holds it.
  void olderVersionHadPack({PackLocal state = PackLocal.available}) {
    PackRegistry(regFile()).add(_oldModel, _oldBytes);
    fake.local[_oldModel] = PackStatus(state);
  }

  List<String> removes() => [for (final c in fake.calls) if (c.startsWith('remove:')) c];

  group('replacement and cleanup', () {
    test('every id is listed (persistently) before its ensure; the list survives a new process', () async {
      final d = delivery();
      await d.start();
      expect(d.aiState, AiModelState.ready);
      final j = jsonDecode(regFile().readAsStringSync()) as Map;
      expect(j.keys, unorderedEquals([kModelPackId, kAdapterPackId]));
      expect(j[kModelPackId], {'bytes': kModelBytes, 'done': true}, reason: 'completed once its ensure returned');
      expect(PackRegistry(regFile()).ids, {kModelPackId, kAdapterPackId});
    });

    test('the old id is kept while the new pack downloads and is checked, and removed only once it is loaded', () async {
      olderVersionHadPack();
      final d = delivery();
      await d.check();
      expect(d.aiState, AiModelState.notDownloaded);
      expect(d.oldIds, {_oldModel});
      fake.ensureGate = Completer<void>();
      final run = d.start();
      await pumpEventQueue();
      expect(d.aiState, AiModelState.downloading);
      expect(removes(), isEmpty);
      fake.probeGate = Completer<void>();
      fake.ensureGate!.complete();
      await pumpEventQueue();
      expect(d.aiState, AiModelState.verifying);
      expect(removes(), isEmpty);
      fake.probeGate!.complete();
      await run;
      expect(d.aiState, AiModelState.ready);
      expect(removes(), isEmpty, reason: 'verified but not loaded yet: the old model may still be the only working one');
      expect(d.usageBytes, kModelBytes + kAdapterBytes + _oldBytes);
      await d.noteLoaded();
      expect(removes(), ['remove:$_oldModel']);
      expect(PackRegistry(regFile()).ids, {kModelPackId, kAdapterPackId});
      expect(d.usageBytes, kModelBytes + kAdapterBytes);
      expect(d.diag.line(), isNot(contains('| old ')));
    });

    test('a failed check keeps the old pack (even when a load is reported)', () async {
      olderVersionHadPack();
      fake.modelSha = 'ff' * 32;
      final d = delivery();
      await d.start();
      expect(d.aiState, AiModelState.failed);
      expect(d.failureKind, PackFailureKind.verify);
      await d.noteLoaded();
      expect(removes(), isEmpty);
      expect(PackRegistry(regFile()).ids, contains(_oldModel));
      expect(d.diag.line(), contains('| old 1 |'));
    });

    test('a crash between the load and the remove: the next launch removes it after its own load', () async {
      olderVersionHadPack();
      fake.local[kModelPackId] = _avail;
      fake.local[kAdapterPackId] = _avail;
      final first = delivery();
      await first.check();
      expect(first.aiState, AiModelState.ready);
      // the process dies here (no noteLoaded)
      expect(removes(), isEmpty);
      final next = delivery();
      await next.check();
      expect(removes(), isEmpty, reason: 'nothing removed before the new process has loaded the model');
      await next.noteLoaded();
      expect(removes(), ['remove:$_oldModel']);
      expect(PackRegistry(regFile()).ids, isNot(contains(_oldModel)));
    });

    test('a failed remove stays listed and is tried again after the next load; verbatim in the diagnostics', () async {
      olderVersionHadPack();
      fake.local[kModelPackId] = _avail;
      fake.local[kAdapterPackId] = _avail;
      fake.removeErrors[_oldModel] = const PackFailure('XPC error 4097');
      final d = delivery();
      await d.check();
      await d.noteLoaded();
      expect(PackRegistry(regFile()).ids, contains(_oldModel));
      expect(d.diag.errors, contains('remove $_oldModel: XPC error 4097'));
      await delivery().check();
      final again = delivery();
      await again.check();
      await again.noteLoaded();
      expect(removes(), ['remove:$_oldModel', 'remove:$_oldModel']);
      expect(PackRegistry(regFile()).ids, isNot(contains(_oldModel)));
    });

    test('an old id the system no longer holds is dropped without a remove; "no such pack" is dropped too', () async {
      olderVersionHadPack(state: PackLocal.absent);
      PackRegistry(regFile()).add('addon-v3b-clean-0', 1000);
      fake.local['addon-v3b-clean-0'] = _avail;
      fake.removeErrors['addon-v3b-clean-0'] = const PackFailure('assetPackNotFound(withID: "addon-v3b-clean-0")');
      fake.local[kModelPackId] = _avail;
      fake.local[kAdapterPackId] = _avail;
      final d = delivery();
      await d.check();
      await d.noteLoaded();
      expect(removes(), ['remove:addon-v3b-clean-0']);
      expect(PackRegistry(regFile()).ids, isEmpty);
    });

    test('Delete AI model (its own confirmed action) removes the current packs and any old one still listed', () async {
      olderVersionHadPack();
      fake.local[kModelPackId] = _avail;
      fake.local[kAdapterPackId] = _avail;
      final d = delivery();
      await d.check();
      await d.removePacks();
      expect(removes(), ['remove:$kModelPackId', 'remove:$kAdapterPackId', 'remove:$_oldModel']);
      expect(PackRegistry(regFile()).ids, isEmpty);
      expect(d.usageBytes, 0);
    });
  });

  group('the native error codes and texts map to kinds', () {
    test('codes from the Swift side, and the texts', () {
      final cases = <(String?, String, PackFailureKind)>[
        ('unavailable', 'asset packs are not available in this build', PackFailureKind.unavailable),
        ('cancelled', 'CancellationError()', PackFailureKind.cancelled),
        ('network', 'whatever', PackFailureKind.network),
        ('interrupted', 'whatever', PackFailureKind.interrupted),
        ('no_space', 'whatever', PackFailureKind.storage),
        ('failed', 'Error Domain=NSURLErrorDomain Code=-1009 "The Internet connection appears to be offline."', PackFailureKind.network),
        ('failed', 'Error Domain=NSURLErrorDomain Code=-1003 "A server with the specified hostname could not be found."', PackFailureKind.network),
        ('failed', 'Error Domain=NSURLErrorDomain Code=-1005 "The network connection was lost."', PackFailureKind.interrupted),
        ('failed', 'ManagedBackgroundAssetsProcessingPipeline.Dispatcher.PipelineNotFound', PackFailureKind.interrupted),
        ('failed', 'Error Domain=NSURLErrorDomain Code=-999 "cancelled"', PackFailureKind.cancelled),
        ('failed', 'Error Domain=NSCocoaErrorDomain Code=640 "You can’t save the file because the volume is out of space."', PackFailureKind.storage),
        ('failed', 'Error Domain=NSPOSIXErrorDomain Code=28 "No space left on device"', PackFailureKind.storage),
        ('failed', 'assetPackNotFound(withID: "model-x")', PackFailureKind.unavailable),
        ('failed', 'Error Domain=NSURLErrorDomain Code=-3007 "Download decoding failed"', PackFailureKind.download),
        ('failed', 'AssetPackManagerError (0)', PackFailureKind.download),
        (null, 'BAErrorDomain error 302', PackFailureKind.download),
      ];
      for (final (code, text, kind) in cases) {
        expect(packFailureKindOf(code, text), kind, reason: '$code $text');
      }
    });
  });

  group('every failure state: plain text (en, ja), a retry where it makes sense, the error verbatim', () {
    Future<void> pump(WidgetTester t, PackDelivery d, Locale locale) async {
      await t.pumpWidget(ChoboMaterialApp(locale: locale, home: Scaffold(body: ListView(children: [AiModelCard(delivery: d)]))));
      await t.pump();
    }

    String state(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data!;

    for (final (name, code, text, kind, en, ja, retry) in [
      (
        'no network',
        'network',
        'Error Domain=NSURLErrorDomain Code=-1009 "The Internet connection appears to be offline."',
        PackFailureKind.network,
        'Cannot connect to the internet. Connect to Wi-Fi or another network, then try again.',
        'インターネットに接続できません。Wi-Fiなどに接続してから、もう一度お試しください。',
        true
      ),
      (
        'interrupted',
        'interrupted',
        'Error Domain=NSURLErrorDomain Code=-1005 "The network connection was lost."',
        PackFailureKind.interrupted,
        'The download stopped before it finished. Try again.',
        'ダウンロードが途中で止まりました。もう一度お試しください。',
        true
      ),
      (
        'storage reported by the system',
        'no_space',
        'Error Domain=NSPOSIXErrorDomain Code=28 "No space left on device"',
        PackFailureKind.storage,
        'Not enough free space for the AI model. Free some space on this iPhone, then try again.',
        'AIモデルを保存する空き容量が足りません。このiPhoneの空きを増やしてから、もう一度お試しください。',
        true
      ),
      (
        'unavailable (no such pack, or not a packs build)',
        'failed',
        'assetPackNotFound(withID: "model-gemma4e2b-q4km-1")',
        PackFailureKind.unavailable,
        'The AI model is not available for this version of the app. Please update the app.',
        'このバージョンのアプリでは、AIモデルを利用できません。アプリを最新版に更新してください。',
        true // Try again too: right after launch the system's manifest can be stale (Mac finding, design §9a)
      ),
      ('cancelled', 'cancelled', 'CancellationError()', PackFailureKind.cancelled, 'The download was cancelled.', 'ダウンロードはキャンセルされました。', true),
      ('other', 'failed', 'AssetPackManagerError (0)', PackFailureKind.download, 'The AI model could not be downloaded.', 'AIモデルをダウンロードできませんでした。', true),
    ]) {
      testWidgets(name, (t) async {
        fake.ensureErrors[kModelPackId] = PackFailure(text, code: code);
        final d = delivery();
        await d.start();
        expect(d.aiState, AiModelState.failed);
        expect(d.failureKind, kind);
        expect(d.error, text);
        expect(d.diag.errors, contains(text));
        expect(d.diag.line(), contains('fail ${kind.name}'));
        await pump(t, d, const Locale('en'));
        expect(state(t), en);
        expect(find.text('Details: $text'), findsOneWidget);
        expect(find.byKey(const ValueKey('ai_model_retry')), retry ? findsOneWidget : findsNothing);
        await pump(t, d, const Locale('ja'));
        expect(state(t), ja);
        if (retry) {
          fake.ensureErrors.clear();
          await t.tap(find.byKey(const ValueKey('ai_model_retry')));
          await t.pump();
          await t.pump();
          expect(d.aiState, AiModelState.ready);
        }
      });
    }

    testWidgets('not enough storage: checked BEFORE ensure, says how much is needed; Try again reads it again', (t) async {
      int? free = 2000000000;
      freeReads = 0;
      final d = PackDelivery(
        platform: fake,
        memoryOk: () => true,
        cache: PackVerifyCache(File('${tmp.path}/model-verified.json')),
        stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1),
        registry: PackRegistry(regFile()),
        freeSpace: () async {
          freeReads++;
          return free;
        },
      );
      await d.check();
      await d.start();
      expect(d.aiState, AiModelState.failed);
      expect(d.failureKind, PackFailureKind.storage);
      expect(fake.calls.where((c) => c.startsWith('ensure')), isEmpty, reason: 'nothing requested when it cannot finish');
      final need = kModelBytes + kAdapterBytes + kStatesBytes + spaceMargin(kModelBytes);
      expect(d.spaceNeed, need);
      expect(d.spaceToFree, need - 2000000000);
      expect(d.diag.errors.single, 'not enough free space: 2000000000 bytes free, $need needed');
      await pump(t, d, const Locale('en'));
      expect(state(t), 'Not enough free space. The AI model needs about 4.3 GB free, and 2.0 GB is free now. Free about 2.3 GB, then try again.');
      await pump(t, d, const Locale('ja'));
      expect(state(t), '空き容量が足りません。AIモデルには約4.3 GBの空きが必要で、いまの空きは2.0 GBです。あと約2.3 GBを空けてから、もう一度お試しください。');
      free = 40000000000;
      await t.tap(find.byKey(const ValueKey('ai_model_retry')));
      await t.pump();
      await t.pump();
      expect(freeReads, 2);
      expect(d.aiState, AiModelState.ready);
      expect(d.spaceNeed, isNull);
    });

    test('storage: only the missing pack counts (the model is already here)', () async {
      fake.local[kModelPackId] = _avail;
      final d = delivery(withFree: true, free: kAdapterBytes + kStatesBytes + kMarginFloorBytes);
      await d.check();
      await d.start();
      expect(d.aiState, AiModelState.ready);
      expect(freeReads, 1);
    });

    test('paused: a substate of downloading with its own sentence (no failure)', () async {
      fake.ensureGate = Completer<void>();
      final d = delivery();
      final run = d.start();
      await pumpEventQueue();
      fake.push(const PackEvent(kModelPackId, PackEventKind.paused));
      await pumpEventQueue();
      expect(d.aiState, AiModelState.downloading);
      expect(d.paused, isTrue);
      fake.ensureGate!.complete();
      await run;
      expect(d.aiState, AiModelState.ready);
    });

    testWidgets('the app was killed mid-download: the next launch shows the progress and waits again, without a tap', (t) async {
      fake.local[kModelPackId] = const PackStatus(PackLocal.downloading, done: 1553369136, total: kModelBytes);
      fake.local[kAdapterPackId] = const PackStatus(PackLocal.available, total: kAdapterBytes);
      PackRegistry(regFile())
        ..add(kModelPackId, kModelBytes)
        ..add(kAdapterPackId, kAdapterBytes);
      fake.ensureGate = Completer<void>();
      final d = delivery();
      unawaited(d.check());
      await t.pump();
      expect(d.aiState, AiModelState.downloading);
      expect(fake.calls.where((c) => c == 'status' || c.startsWith('ensure')), ['status', 'ensure:$kModelPackId', 'ensure:$kAdapterPackId']);
      await pump(t, d, const Locale('en'));
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_percent'))).data, '50%');
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_size'))).data, '1.6 GB downloaded');
      expect(find.byKey(const ValueKey('ai_model_download')), findsNothing);
      fake.ensureGate!.complete();
      await t.pump();
      await t.pump();
      expect(d.aiState, AiModelState.ready);
    });

    test('a failure the system remembers (status, text only) maps by its text at launch', () async {
      fake.local[kModelPackId] = const PackStatus(PackLocal.failed, error: 'Error Domain=NSURLErrorDomain Code=-1009 "offline"');
      final d = delivery();
      await d.check();
      expect(d.aiState, AiModelState.failed);
      expect(d.failureKind, PackFailureKind.network);
    });

    test('not a packs build: status answers `unavailable`', () async {
      final d = PackDelivery(platform: _Unavailable(), memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')));
      await d.check();
      expect(d.failureKind, PackFailureKind.unavailable);
      expect(d.error, 'asset packs are not available in this build');
    });
  });

  group('the memory gate: no request of any kind reaches the native side', () {
    test('check, refresh, Download, Try again, the load hook, Delete, notifications, usage: zero calls', () async {
      olderVersionHadPack();
      final d = delivery(memoryOk: false, withFree: true, free: 1);
      await d.check();
      d.refresh();
      await d.start();
      await d.start();
      await d.noteLoaded();
      await d.removePacks();
      expect(await d.requestNotifications(), isFalse);
      expect(d.usageBytes, 0);
      await pumpEventQueue();
      expect(d.aiState, AiModelState.gated);
      expect(fake.calls, isEmpty);
      expect(fake.eventsListened, 0);
      expect(freeReads, 0, reason: 'not even the free-space read');
      expect(PackRegistry(regFile()).ids, {_oldModel}, reason: 'nothing written either');
    });

    testWidgets('the wording stays plain (en, ja), with no button', (t) async {
      final d = delivery(memoryOk: false);
      await d.check();
      for (final (loc, text) in [
        (const Locale('en'), 'AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.'),
        (const Locale('ja'), 'AIでの読み取りには、メモリが6GB以上のiPhoneが必要です。入力は手動でできます。'),
      ]) {
        await t.pumpWidget(ChoboMaterialApp(locale: loc, home: Scaffold(body: AiModelCard(delivery: d))));
        expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data, text);
        expect(find.byType(TextButton), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
      }
      expect(fake.calls, isEmpty);
    });
  });

  group('probe follow-up: the one automatic retry, per-pack and per-attempt diagnostics, the request order', () {
    const pipeline = 'Error Domain=ManagedBackgroundAssetsHelper.ErrorCoding.SwiftErrorProjection Code=1 "(null)" '
        'UserInfo={NSUnderlyingError=0x0 {ManagedBackgroundAssetsProcessingPipeline.Dispatcher.PipelineNotFound error 1.}}';

    test('PipelineNotFound after progress: retried once without a tap, ready; both attempts recorded with the time', () async {
      var t = DateTime(2026, 12, 13, 10, 0, 0);
      final ch = _FailOnce(fake, kModelPackId, const PackFailure(pipeline), times: 1);
      final slept = <Duration>[];
      final d = PackDelivery(
        platform: ch,
        memoryOk: () => true,
        cache: PackVerifyCache(File('${tmp.path}/model-verified.json')),
        stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1),
        now: () => t,
        sleep: (d) async {
          slept.add(d);
          t = DateTime(2026, 12, 13, 10, 41, 12);
        },
      );
      ch.beforeFail = () {
        fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 0, total: kModelBytes));
        fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: kModelBytes, total: kModelBytes));
        t = DateTime(2026, 12, 13, 10, 41, 7);
      };
      ch.beforeOk = () => fake.push(const PackEvent(kModelPackId, PackEventKind.finished, done: kModelBytes, total: kModelBytes));
      await d.start();
      expect(d.aiState, AiModelState.ready, reason: 'no user tap needed');
      expect(fake.calls.where((c) => c == 'ensure:$kModelPackId').length, 2, reason: 'exactly one automatic retry');
      expect(slept, [const Duration(seconds: 5)]);
      final line = d.diag.line();
      expect(line, contains('pack $kModelPackId available · last finished 10:41:12 · attempts 2'));
      expect(line, contains('try1 failed 10:41:07 $pipeline (2 progress events from 0 B)'));
      expect(line, contains('try2 ok (no progress events)'), reason: 'the bytes were reused, not downloaded again');
      expect(line, contains('request together'));
      expect(d.diag.errors, contains('$kModelPackId: $pipeline (retrying once)'));
    });

    test('a second failure: Try again, and no third attempt', () async {
      final ch = _FailOnce(fake, kModelPackId, const PackFailure(pipeline), times: 2);
      ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1000, total: kModelBytes));
      final d = PackDelivery(
          platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), sleep: (_) async {});
      await d.start();
      expect(d.aiState, AiModelState.failed);
      expect(d.error, pipeline);
      expect(fake.calls.where((c) => c == 'ensure:$kModelPackId').length, 2);
      expect(d.diag.line(), contains('attempts 2'));
      expect(d.diag.line(), contains('try2 failed'));
    });

    testWidgets('a second failure shows Try again on the card', (t) async {
      final ch = _FailOnce(fake, kModelPackId, const PackFailure(pipeline), times: 2);
      ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1000, total: kModelBytes));
      final d = PackDelivery(
          platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), sleep: (_) async {});
      await d.start();
      await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: Scaffold(body: ListView(children: [AiModelCard(delivery: d)]))));
      expect(find.byKey(const ValueKey('ai_model_retry')), findsOneWidget);
    });

    test('the helper domain with Code=1 alone is generic; PipelineNotFound found only in the underlying text retries', () async {
      const code1 = 'Error Domain=ManagedBackgroundAssetsHelper.ErrorCoding.SwiftErrorProjection Code=1 "(null)"';
      const chain = '$code1 | underlying: ManagedBackgroundAssetsProcessingPipeline.Dispatcher.PipelineNotFound error 1.';
      expect(PackDelivery.retryable(packFailureKindOf('failed', chain), chain), isTrue);
      expect(packFailureKindOf('failed', code1), PackFailureKind.download, reason: 'Code=1 alone: a generic failure, nothing more');
      expect(packFailureKindOf('failed', 'Error Domain=BAManagedErrorDomain Code=0 assetPackNotFound(withID: "x")'), PackFailureKind.unavailable);
      expect(PackDelivery.retryable(PackFailureKind.unavailable, 'assetPackNotFound'), isFalse);
      final ch = _FailOnce(fake, kModelPackId, const PackFailure(chain), times: 1);
      ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: kModelBytes, total: kModelBytes));
      final d = PackDelivery(
          platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), sleep: (_) async {},
          stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1));
      await d.start();
      expect(d.aiState, AiModelState.ready);
      expect(fake.calls.where((c) => c == 'ensure:$kModelPackId').length, 2);
      expect(d.diag.line(), contains(chain), reason: 'the whole chain, verbatim');
    });

    test('no retry when no bytes arrived, nor for no_space, cancelled or network', () async {
      for (final (f, progress) in [
        (const PackFailure(pipeline), false),
        (const PackFailure('Error Domain=NSPOSIXErrorDomain Code=28 "No space left on device"', code: 'no_space'), true),
        (const PackFailure('CancellationError()', code: 'cancelled'), true),
        (const PackFailure('Error Domain=NSURLErrorDomain Code=-1009 "offline"', code: 'network'), true),
      ]) {
        fake = FakePackPlatform();
        final ch = _FailOnce(fake, kModelPackId, f, times: 1);
        if (progress) ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1000, total: kModelBytes));
        final d = PackDelivery(platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), sleep: (_) async {});
        await d.start();
        expect(d.aiState, AiModelState.failed, reason: f.message);
        expect(fake.calls.where((c) => c == 'ensure:$kModelPackId').length, 1, reason: f.message);
      }
    });

    test('memory-gated while waiting to retry: no second request', () async {
      var ok = true;
      final ch = _FailOnce(fake, kModelPackId, const PackFailure(pipeline), times: 1);
      ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1000, total: kModelBytes));
      final d = PackDelivery(
          platform: ch, memoryOk: () => ok, cache: PackVerifyCache(File('${tmp.path}/v.json')), sleep: (_) async => ok = false);
      await d.start();
      expect(fake.calls.where((c) => c == 'ensure:$kModelPackId').length, 1);
    });

    test('the probe asks for the add-on first and alone (recorded): its failure shows before the model is requested', () async {
      fake.ensureErrors[kAdapterPackId] = const PackFailure(pipeline);
      final d = delivery(addonFirst: true);
      await d.start();
      expect(d.aiState, AiModelState.failed);
      expect(fake.calls.where((c) => c.startsWith('ensure:')), ['ensure:$kAdapterPackId'], reason: 'no bytes arrived: no retry');
      expect(d.diag.line(), contains('request add-on first'));
      expect(d.diag.line(), contains('pack $kAdapterPackId failed · last - · attempts 1 · try1 failed'));
      fake.ensureErrors.clear();
      await d.start();
      expect(fake.calls.where((c) => c.startsWith('ensure:')), ['ensure:$kAdapterPackId', 'ensure:$kAdapterPackId', 'ensure:$kModelPackId']);
      expect(d.aiState, AiModelState.ready);
    });

    test('other builds ask for both together, and the first failure shows without waiting for the other', () async {
      fake.ensureErrors[kAdapterPackId] = const PackFailure('BAErrorDomain error 302');
      final gate = Completer<void>();
      final d = PackDelivery(
        platform: _SlowModel(fake, gate),
        memoryOk: () => true,
        cache: PackVerifyCache(File('${tmp.path}/model-verified.json')),
        stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1),
      );
      await d.start(); // returns although the model's ensure is still waiting
      expect(d.aiState, AiModelState.failed);
      expect(fake.calls.where((c) => c.startsWith('ensure:')), ['ensure:$kModelPackId', 'ensure:$kAdapterPackId']);
      gate.complete();
    });
  });

  group('leaving the app (thread 848686): screen kept on, no retry on cellular, the lifecycle per attempt', () {
    const pipeline = 'Error Domain=ManagedBackgroundAssetsHelper.ErrorCoding.SwiftErrorProjection Code=1 "PipelineNotFound error 1."';

    test('the screen stays on only while downloading in front with a card showing; off on each exit path', () async {
      final d = delivery();
      d.attachView();
      expect(fake.awakeLog, isEmpty, reason: 'nothing downloads yet');
      fake.ensureGate = Completer<void>();
      final run = d.start();
      await pumpEventQueue();
      expect(fake.awake, isTrue);
      d.noteLifecycle(AppLifecycleState.inactive);
      d.noteLifecycle(AppLifecycleState.paused);
      expect(fake.awake, isFalse, reason: 'left the app');
      d.noteLifecycle(AppLifecycleState.resumed);
      expect(fake.awake, isTrue);
      d.detachView();
      expect(fake.awake, isFalse, reason: 'the card went away');
      d.attachView();
      expect(fake.awake, isTrue);
      fake.ensureGate!.complete();
      await run;
      expect(d.aiState, AiModelState.ready);
      expect(fake.awake, isFalse, reason: 'finished');
      expect(fake.awakeLog, [true, false, true, false, true, false]);
    });

    test('released on failure; never set on a memory-gated phone', () async {
      fake.ensureErrors[kModelPackId] = const PackFailure('BAErrorDomain error 302');
      final d = delivery()..attachView();
      await d.start();
      expect(d.aiState, AiModelState.failed);
      expect(fake.awakeLog, [true, false]);
      fake.calls.clear();
      final gated = delivery(memoryOk: false)..attachView();
      await gated.start();
      gated.noteLifecycle(AppLifecycleState.resumed);
      expect(fake.calls, isEmpty);
    });

    test('no automatic retry on cellular or an expensive path: Try again instead', () async {
      for (final net in [const PackNetwork('cellular'), const PackNetwork('wifi', expensive: true)]) {
        fake = FakePackPlatform();
        final ch = _FailOnce(fake, kModelPackId, const PackFailure(pipeline), times: 1)..net = net;
        ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: kModelBytes, total: kModelBytes));
        final d = PackDelivery(platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), sleep: (_) async {});
        await d.start();
        expect(d.aiState, AiModelState.failed, reason: '$net');
        expect(fake.calls.where((c) => c == 'ensure:$kModelPackId').length, 1, reason: '$net');
        expect(d.diag.errors, contains('$kModelPackId: $pipeline (no automatic retry on cellular)'));
        expect(d.diag.line(), contains('[net $net, in front]'));
      }
    });

    test('each attempt records the network at its start, its lifecycle changes with the time, and whether the app left', () async {
      var t = DateTime(2026, 12, 13, 10, 0, 0);
      final ch = _FailOnce(fake, kModelPackId, const PackFailure(pipeline), times: 1);
      final left = Completer<void>();
      ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: kModelBytes, total: kModelBytes));
      ch.failGate = left.future;
      final d = PackDelivery(
          platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), now: () => t, sleep: (_) async {},
          stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1));
      final run = d.start();
      await pumpEventQueue();
      t = DateTime(2026, 12, 13, 10, 2, 1);
      d.noteLifecycle(AppLifecycleState.inactive);
      t = DateTime(2026, 12, 13, 10, 2, 2);
      d.noteLifecycle(AppLifecycleState.hidden);
      d.noteLifecycle(AppLifecycleState.paused);
      t = DateTime(2026, 12, 13, 10, 5, 30);
      d.noteLifecycle(AppLifecycleState.resumed);
      t = DateTime(2026, 12, 13, 10, 41, 7);
      left.complete();
      await run;
      expect(d.aiState, AiModelState.ready);
      final line = d.diag.line();
      expect(line, contains('try1 failed 10:41:07 $pipeline (1 progress event from 3.1 GB) '
          '[net wifi, left the app, lifecycle inactive 10:02:01, hidden 10:02:02, paused 10:02:02, resumed 10:05:30]'));
      expect(line, contains('try2 ok (no progress events) [net wifi, in front]'));
    });

    for (final (loc, keep, again) in [
      (const Locale('en'), 'Keep the app open until the download finishes. If you leave the app, the download may start again from the beginning.',
          'Downloading again from the start…'),
      (const Locale('ja'), 'ダウンロードが終わるまで、アプリを開いたままにしてください。途中でアプリを離れると、最初からやり直しになることがあります。', '最初からもう一度ダウンロードしています…'),
    ]) {
      testWidgets('${loc.languageCode}: the card says keep the app open, and "again from the start" during the retry', (t) async {
        final ch = _FailOnce(fake, kModelPackId, const PackFailure(pipeline), times: 1);
        ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: kModelBytes, total: kModelBytes));
        final wait = Completer<void>();
        final d = PackDelivery(
            platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), sleep: (_) => wait.future,
            stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1));
        await t.pumpWidget(ChoboMaterialApp(locale: loc, home: Scaffold(body: ListView(children: [AiModelCard(delivery: d)]))));
        unawaited(d.start());
        await t.pump();
        await t.pump();
        await t.pump();
        expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_keep_open'))).data, keep);
        expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data, again);
        wait.complete();
        await t.pump();
        await t.pump();
        await t.pump();
        expect(d.aiState, AiModelState.ready);
      });
    }
  });

  // RC1.1 (2026-12-14, Mac sim): a fresh Download showed the add-on alone (87 %, "39 MB") and then the model's 2 %:
  // one percentage over both packs' bytes, never going back, with the downloaded figure the same sum.
  group('one combined progress over both packs', () {
    for (final addonFirst in [true, false]) {
      test('add-on events first, then the model: the percentage never goes down (addonFirst $addonFirst)', () async {
        fake.ensureGate = Completer<void>();
        final d = delivery(addonFirst: addonFirst);
        unawaited(d.start());
        await until(() => d.aiState == AiModelState.downloading, what: 'downloading');
        final seen = <double>[];
        void note() => seen.add(d.status.progress ?? 0);
        const all = kModelBytes + kAdapterBytes;
        fake.push(const PackEvent(kAdapterPackId, PackEventKind.began, total: kAdapterBytes));
        fake.push(const PackEvent(kAdapterPackId, PackEventKind.downloading, done: 42000000, total: kAdapterBytes));
        await until(() => d.status.done == 42000000, what: 'add-on bytes');
        note();
        expect(d.status.total, all, reason: 'the model counts with its pinned size before it reports');
        expect(seen.last, lessThan(0.02));
        fake.push(const PackEvent(kAdapterPackId, PackEventKind.finished, done: kAdapterBytes, total: kAdapterBytes));
        await until(() => d.status.done == kAdapterBytes, what: 'add-on done');
        note();
        fake.push(const PackEvent(kModelPackId, PackEventKind.began, total: kModelBytes));
        fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 62000000, total: kModelBytes));
        await until(() => d.status.done == kAdapterBytes + 62000000, what: 'model bytes');
        note();
        fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1553369136, total: kModelBytes));
        await until(() => d.status.done == kAdapterBytes + 1553369136, what: 'half');
        note();
        expect(d.status.total, all);
        for (var i = 1; i < seen.length; i++) {
          expect(seen[i], greaterThanOrEqualTo(seen[i - 1]), reason: 'never back: $seen');
        }
        fake.ensureGate!.complete();
        await until(() => d.aiState == AiModelState.ready, what: 'ready');
      });
    }

    testWidgets('the card shows the combined percentage and the combined amount downloaded', (t) async {
      fake.ensureGate = Completer<void>();
      final d = delivery(addonFirst: true);
      unawaited(d.start());
      await t.pump();
      await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: Scaffold(body: ListView(children: [AiModelCard(delivery: d)]))));
      fake.push(const PackEvent(kAdapterPackId, PackEventKind.downloading, done: 42000000, total: kAdapterBytes));
      await t.pump();
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_percent'))).data, '1%');
      fake.push(const PackEvent(kAdapterPackId, PackEventKind.finished, done: kAdapterBytes, total: kAdapterBytes));
      fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1553369136, total: kModelBytes));
      await t.pump();
      await t.pump();
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_percent'))).data, '50%', reason: '(48.3 MB + 1.55 GB) / 3.16 GB');
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_size'))).data, '1.6 GB downloaded');
      fake.ensureGate!.complete();
      await t.pump();
      await t.pump();
    });
  });

  group('resume on launch (M8 RC: the daemon finished in the background; localStatus of the new process says absent)', () {
    void requestedEarlier() => PackRegistry(regFile())
      ..drop(kModelPackId)
      ..drop(kAdapterPackId)
      ..add(kModelPackId, kModelBytes)
      ..add(kAdapterPackId, kAdapterBytes);

    // 2026-12-14 (Mac RC run): check() awaited the resumed download, so app start (OCR, the book) waited 3 m 29 s for
    // 3 GB. A launch-time check returns at once in both resume paths; the download goes on behind it.
    test('launch check never waits for a resumed download (killed mid-download, and requested-never-completed)', () async {
      fake.local[kModelPackId] = const PackStatus(PackLocal.downloading, done: 1553369136, total: kModelBytes);
      fake.local[kAdapterPackId] = const PackStatus(PackLocal.available, total: kAdapterBytes);
      PackRegistry(regFile())
        ..add(kModelPackId, kModelBytes)
        ..add(kAdapterPackId, kAdapterBytes);
      fake.ensureGate = Completer<void>();
      final d1 = delivery();
      await d1.check().timeout(const Duration(seconds: 5));
      expect(d1.aiState, AiModelState.downloading);
      fake.ensureGate!.complete();
    });

    test('launch check returns at once when it resumes a requested, never completed download', () async {
      requestedEarlier();
      fake.ensureGate = Completer<void>();
      final d = delivery();
      await d.check().timeout(const Duration(seconds: 5));
      await until(() => fake.calls.any((c) => c.startsWith('ensure:')), what: 'the resumed ensure');
      expect(d.aiState, AiModelState.downloading);
      fake.ensureGate!.complete();
    });

    testWidgets('requested, never completed, absent now: launch calls ensure once per pack, no tap, and shows downloading', (t) async {
      requestedEarlier();
      fake.ensureGate = Completer<void>();
      final d = delivery();
      unawaited(d.check());
      await t.pump();
      expect(d.aiState, AiModelState.downloading);
      expect(fake.calls.where((c) => c.startsWith('ensure:')), ['ensure:$kModelPackId', 'ensure:$kAdapterPackId']);
      await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: Scaffold(body: ListView(children: [AiModelCard(delivery: d)]))));
      fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1553369136, total: kModelBytes));
      await t.pump();
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_percent'))).data, '49%', reason: 'combined over both packs');
      expect(find.byKey(const ValueKey('ai_model_download')), findsNothing);
      fake.ensureGate!.complete();
      await t.pump();
      await t.pump();
      expect(d.aiState, AiModelState.ready);
      expect(PackRegistry(regFile()).pending(kModelPackId), isFalse);
      // the next launch: completed, nothing to resume
      fake.calls.clear();
      await delivery().check();
      expect(fake.calls.where((c) => c.startsWith('ensure:')), isEmpty);
    });

    testWidgets('on cellular (or an expensive path): no resume; "The download did not finish." with Download (en, ja)', (t) async {
      for (final net in [const PackNetwork('cellular'), const PackNetwork('wifi', expensive: true)]) {
        requestedEarlier();
        fake
          ..net = net
          ..calls.clear()
          ..local.updateAll((_, _) => const PackStatus(PackLocal.absent));
        final d = delivery();
        await t.runAsync(d.check);
        expect(d.aiState, AiModelState.notDownloaded, reason: '$net');
        expect(fake.calls.where((c) => c.startsWith('ensure:')), isEmpty, reason: '$net');
        for (final (loc, text) in [(const Locale('en'), 'The download did not finish.'), (const Locale('ja'), 'ダウンロードが完了していません。')]) {
          await t.pumpWidget(ChoboMaterialApp(locale: loc, home: Scaffold(body: ListView(children: [AiModelCard(delivery: d)]))));
          expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data, text);
          expect(find.byKey(const ValueKey('ai_model_download')), findsOneWidget);
        }
        await t.tap(find.byKey(const ValueKey('ai_model_download')));
        await t.pump();
        await t.pump();
        expect(fake.calls.where((c) => c.startsWith('ensure:')), isNotEmpty, reason: 'the user chose');
        expect(d.unfinished, isFalse);
        await t.pumpWidget(const SizedBox());
      }
    });

    test('never after a user Delete, never memory-gated, never when the space check fails', () async {
      requestedEarlier();
      fake.local[kModelPackId] = _avail;
      fake.local[kAdapterPackId] = _avail;
      final d = delivery();
      await d.check();
      await d.removePacks(); // the user's Delete (confirmed in Settings)
      fake.calls.clear();
      await delivery().check();
      expect(fake.calls.where((c) => c.startsWith('ensure:')), isEmpty, reason: 'after Delete');

      requestedEarlier();
      fake.calls.clear();
      final gated = delivery(memoryOk: false);
      await gated.check();
      expect(fake.calls, isEmpty, reason: 'memory-gated');

      final tight = delivery(withFree: true, free: 1000000000);
      await tight.check();
      expect(fake.calls.where((c) => c.startsWith('ensure:')), isEmpty, reason: 'not enough space');
      expect(tight.failureKind, PackFailureKind.storage);
    });

    test('one attempt with the same retry rules: a resumed download that fails after bytes is retried once, then Try again', () async {
      requestedEarlier();
      final ch = _FailOnce(fake, kModelPackId, const PackFailure('PipelineNotFound error 1.'), times: 2);
      ch.beforeFail = () => fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1000, total: kModelBytes));
      final d = PackDelivery(
          platform: ch, memoryOk: () => true, cache: PackVerifyCache(File('${tmp.path}/v.json')), registry: PackRegistry(regFile()), sleep: (_) async {});
      await d.check(); // returns at once: the resumed download runs behind it
      await until(() => d.aiState == AiModelState.failed, what: 'the retried resume to fail');
      expect(fake.calls.where((c) => c == 'ensure:$kModelPackId').length, 2);
    });
  });
}

class _Unavailable extends FakePackPlatform {
  @override
  Future<Map<String, PackStatus>> status(List<String> ids) async => throw const PackFailure('asset packs are not available in this build', code: 'unavailable');
}

/// The model's ensure waits for [gate]; everything else is the fake.
class _SlowModel extends FakePackPlatform {
  _SlowModel(this.inner, this.gate);
  final FakePackPlatform inner;
  final Completer<void> gate;
  @override
  Future<void> ensure(String id, {bool notify = false}) async {
    if (id == kModelPackId) {
      inner.calls.add('ensure:$id');
      await gate.future;
      return;
    }
    return inner.ensure(id, notify: notify);
  }
}

/// The fake, but `ensure(id)` fails [times] times with [failure] (after [beforeFail], which pushes progress), then
/// runs [beforeOk] and succeeds.
class _FailOnce extends FakePackPlatform {
  _FailOnce(this.inner, this.id, this.failure, {required this.times});
  final FakePackPlatform inner;
  final String id;
  final PackFailure failure;
  int times;
  void Function()? beforeFail, beforeOk;

  /// When set, the failing ensure waits for it before throwing (tests change the lifecycle meanwhile).
  Future<void>? failGate;
  @override
  Stream<PackEvent> get events => inner.events;
  @override
  Future<Map<String, PackStatus>> status(List<String> ids) => inner.status(ids);
  @override
  Future<PackPaths> paths() => inner.paths();
  @override
  Future<FileProbe> probe(String path, {required bool hash}) => inner.probe(path, hash: hash);
  @override
  Future<void> ensure(String id, {bool notify = false}) async {
    if (id == this.id && times > 0) {
      times--;
      inner.calls.add('ensure:$id');
      beforeFail?.call();
      await Future<void>.value(); // microtasks only (works under the widget tests' fake clock): the events first
      await Future<void>.value();
      if (failGate != null) await failGate;
      throw failure;
    }
    if (id == this.id) {
      beforeOk?.call();
      await Future<void>.value();
      await Future<void>.value();
    }
    return inner.ensure(id, notify: notify);
  }
}
