// Store-packs delivery (lib/app/packs/pack_delivery.dart): every AI gate state, the memory gate before ANY pack
// request, the sha256 pins before first use with a cache keyed on (pack id, size, pin) only, the paths resolved
// once per process, failures verbatim, the ready notice once, and the probe diagnostics.
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/packs/pack_verify.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_pack_platform.dart';
import '../../support/wait.dart';

const _avail = PackStatus(PackLocal.available);

void main() {
  late Directory tmp;
  late FakePackPlatform fake;
  late Map<String, PackFileStat?> stats;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chobo_packs_');
    fake = FakePackPlatform();
    stats = {fake.modelPath: const PackFileStat(size: kModelBytes, mtime: 1765600000), fake.adapterPath: const PackFileStat(size: kAdapterBytes, mtime: 1765600001)};
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  PackVerifyCache cache() => PackVerifyCache(File('${tmp.path}/model-verified.json'));
  var seen = false;
  PackDelivery delivery({bool memoryOk = true, PackVerifyCache? c, DateTime Function()? now}) {
    seen = false;
    return PackDelivery(
      platform: fake,
      memoryOk: () => memoryOk,
      cache: c ?? cache(),
      stat: (p) => stats[p],
      readySeen: () => seen,
      markReadySeen: () async => seen = true,
      now: now,
    );
  }

  group('the memory gate comes before any pack request', () {
    test('below the floor: check, Download, Delete and the notification switch never reach the platform', () async {
      final d = delivery(memoryOk: false);
      await d.check();
      expect(d.aiState, AiModelState.gated);
      await d.start();
      await d.removePacks();
      expect(await d.requestNotifications(), isFalse);
      expect(d.aiState, AiModelState.gated);
      expect(fake.calls, isEmpty);
      expect(d.canImport, isFalse);
      expect(d.showsOnboardingStep, isFalse, reason: 'nothing is asked at launch');
      expect(d.kind, ModelDeliveryKind.packs);
    });

    test('the gate is read at each call (memory known later: the next check asks)', () async {
      var ok = false;
      final d = PackDelivery(platform: fake, memoryOk: () => ok, cache: cache(), stat: (p) => stats[p]);
      await d.check();
      expect(fake.calls, isEmpty);
      ok = true;
      await d.check();
      expect(fake.calls, ['status']);
      expect(d.aiState, AiModelState.notDownloaded);
    });
  });

  group('states', () {
    test('not downloaded: status only (no network, no paths, no request)', () async {
      final d = delivery();
      await d.check();
      expect(d.aiState, AiModelState.notDownloaded);
      expect(d.status.state, DeliveryState.missing);
      expect(fake.calls, ['status']);
    });

    test('Download: downloading with progress summed over both packs, paused, then verifying, then ready', () async {
      final d = delivery();
      await d.check();
      fake.ensureGate = Completer<void>();
      final run = d.start();
      await pumpEvents();
      expect(d.aiState, AiModelState.downloading);
      expect(d.progress, isNull, reason: 'no total yet');
      fake.push(const PackEvent(kModelPackId, PackEventKind.began, total: 3000));
      fake.push(const PackEvent(kAdapterPackId, PackEventKind.began, total: 1000));
      fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1500, total: 3000));
      fake.push(const PackEvent(kAdapterPackId, PackEventKind.downloading, done: 500, total: 1000));
      await pumpEvents();
      expect(d.progress, 0.5);
      expect(d.status.done, 2000);
      fake.push(const PackEvent(kModelPackId, PackEventKind.paused));
      await pumpEvents();
      expect(d.paused, isTrue);
      fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 2000, total: 3000));
      await pumpEvents();
      expect(d.paused, isFalse);
      fake.probeGate = Completer<void>();
      fake.ensureGate!.complete();
      await pumpEvents();
      expect(d.aiState, AiModelState.verifying);
      fake.probeGate!.complete();
      await run;
      expect(d.aiState, AiModelState.ready);
      expect(d.status.state, DeliveryState.ready);
      expect(fake.calls.where((c) => c.startsWith('ensure:')), ['ensure:$kModelPackId', 'ensure:$kAdapterPackId']);
    });

    test('failed: the system text verbatim and Try again; a second tap downloads again', () async {
      const text = 'The operation couldn’t be completed. (BAErrorDomain error 302: download failed)';
      fake.ensureErrors[kModelPackId] = const PackFailure(text);
      final d = delivery();
      await d.start();
      expect(d.aiState, AiModelState.failed);
      expect(d.error, text);
      expect(d.failureKind, PackFailureKind.download);
      expect(d.status.state, DeliveryState.error);
      expect(d.diag.errors, contains(text));
      fake.ensureErrors.clear();
      await d.start();
      expect(d.aiState, AiModelState.ready);
    });

    test('a pack that failed in an earlier process shows failed with its text at launch', () async {
      fake.local[kModelPackId] = const PackStatus(PackLocal.failed, error: 'NSURLErrorDomain -3007 Download decoding failed');
      final d = delivery();
      await d.check();
      expect(d.aiState, AiModelState.failed);
      expect(d.error, 'NSURLErrorDomain -3007 Download decoding failed');
    });

    test('a download still running in the system at launch: the app waits for it again (no new tap needed)', () async {
      fake.local[kModelPackId] = const PackStatus(PackLocal.downloading);
      final d = delivery();
      await d.check(); // returns at once (app start never waits for a download); the wait goes on behind it
      await until(() => d.aiState == AiModelState.ready, what: 'the resumed download');
      expect(fake.calls, contains('ensure:$kModelPackId'));
      expect(d.aiState, AiModelState.ready);
    });

    test('both local at launch: verified and ready without any request', () async {
      fake.local.updateAll((_, _) => _avail);
      final d = delivery();
      await d.check();
      expect(d.aiState, AiModelState.ready);
      expect(fake.calls.any((c) => c.startsWith('ensure')), isFalse);
      expect(d.paths!.model, fake.modelPath);
      expect(d.modelStat, stats[fake.modelPath]);
    });

    test('url(for:) names a file that is not there (spike finding 1): failed, never ready', () async {
      fake.local.updateAll((_, _) => _avail);
      stats[fake.modelPath] = null;
      final d = delivery();
      await d.check();
      expect(d.aiState, AiModelState.failed);
      expect(d.error, 'file missing: $kModelPackPath');
    });

    test('open or mmap refused (the unproven device case): failed with errno verbatim; the descriptor route is recorded', () async {
      fake.local.updateAll((_, _) => _avail);
      fake.probes[fake.modelPath] = const FileProbe(pathKind: 'url', opened: false, mapped: false, error: 'open errno=1 Operation not permitted');
      final d = delivery();
      await d.check();
      expect(d.aiState, AiModelState.failed);
      expect(d.error, 'open failed: open errno=1 Operation not permitted');
      expect(fake.calls, contains('probeDescriptor:$kModelPackId'));
      expect(d.diag.mmapOk, isFalse);
      expect(d.diag.descriptor, startsWith('fd ok, mmap ok'));
      expect(d.diag.line(), contains('mmap failed'));
    });

    test('opened and mapped but not GGUF (the native magic check), even when cached: failed (verify), never ready', () async {
      fake.local.updateAll((_, _) => _avail);
      final c = cache();
      await delivery(c: c).check();
      fake.probes[fake.modelPath] = const FileProbe(pathKind: 'url', opened: true, mapped: true, bytes: kModelBytes, error: 'bad GGUF magic 00000000');
      final d = delivery(c: c);
      await d.check();
      expect(d.aiState, AiModelState.failed);
      expect(d.failureKind, PackFailureKind.verify);
      expect(d.error, '$kModelPackPath: bad GGUF magic 00000000');
      expect(c.trusted(kModelPackId, stats[fake.modelPath]!, kModelSha256), isFalse);
    });

    test('probe build: the descriptor route is recorded even when the path works; otherwise not asked', () async {
      fake.local.updateAll((_, _) => _avail);
      final plain = delivery();
      await plain.check();
      expect(fake.calls.any((c) => c.startsWith('probeDescriptor')), isFalse);
      fake.calls.clear();
      final d = PackDelivery(platform: fake, memoryOk: () => true, cache: cache(), stat: (p) => stats[p], recordDescriptor: true);
      await d.check();
      expect(d.aiState, AiModelState.ready);
      expect(fake.calls, contains('probeDescriptor:$kModelPackId'));
      expect(d.diag.line(), contains('| descriptor fd ok, mmap ok 48345056 B |'));
    });

    test('Delete AI model: both packs removed, the verification forgotten, back to not downloaded', () async {
      fake.local.updateAll((_, _) => _avail);
      final c = cache();
      final d = delivery(c: c);
      await d.check();
      expect(c.file.existsSync(), isTrue);
      await d.removePacks();
      expect(fake.calls.where((x) => x.startsWith('remove:')), ['remove:$kModelPackId', 'remove:$kAdapterPackId']);
      expect(c.file.existsSync(), isFalse);
      expect(d.aiState, AiModelState.notDownloaded);
      expect(d.paths, isNull);
    });

    test('the opt-in notification: passed with each request only when on', () async {
      var on = false;
      final d = PackDelivery(platform: fake, memoryOk: () => true, cache: cache(), stat: (p) => stats[p], notify: () => on);
      on = true;
      await d.start();
      expect(fake.calls, contains('ensure:$kModelPackId:notify'));
      expect(await d.requestNotifications(), isTrue);
    });
  });

  group('sha256 pins before first use', () {
    test('first time: hashed natively and compared with the pin, then remembered; the next process trusts the cache', () async {
      fake.local.updateAll((_, _) => _avail);
      final c = cache();
      final d1 = delivery(c: c);
      await d1.check();
      expect(fake.calls, containsAll(['probe:${fake.modelPath}:true', 'probe:${fake.adapterPath}:true']));
      expect(d1.diag.shaSeconds, closeTo(9.7, 0.001));
      expect(d1.diag.shaCached, isFalse);
      fake.calls.clear();
      final d2 = delivery(c: c);
      await d2.check();
      expect(d2.aiState, AiModelState.ready);
      expect(fake.calls, containsAll(['probe:${fake.modelPath}:false', 'probe:${fake.adapterPath}:false']), reason: 'opened and mapped, not hashed');
      expect(d2.diag.shaCached, isTrue);
    });

    test('a file that is not the pin is never ready, never remembered; Delete and download again', () async {
      fake.local.updateAll((_, _) => _avail);
      fake.modelSha = 'ff' * 32;
      final c = cache();
      final d = delivery(c: c);
      await d.check();
      expect(d.aiState, AiModelState.failed);
      expect(d.failureKind, PackFailureKind.verify);
      expect(d.error, contains('sha256 mismatch $kModelPackPath'));
      expect(c.trusted(kModelPackId, stats[fake.modelPath]!, 'ff' * 32), isFalse);
      expect(c.trusted(kModelPackId, stats[fake.modelPath]!, kModelSha256), isFalse);
    });

    test('the cache key is pack id + size + pin only: no inode, ctime, mtime or path', () {
      // PackFileStat deliberately has no inode, ctime or path field; the mtime is not in the key
      expect(packCacheKey(kModelPackId, 10, kModelSha256), '$kModelPackId|10|$kModelSha256');
      expect(packCacheKey(kModelPackId, 11, kModelSha256), isNot(packCacheKey(kModelPackId, 10, kModelSha256)));
      expect(packCacheKey(kModelPackId, 10, 'ee' * 32), isNot(packCacheKey(kModelPackId, 10, kModelSha256)));
      expect(packCacheKey(kAdapterPackId, 10, kModelSha256), isNot(packCacheKey(kModelPackId, 10, kModelSha256)));
    });

    test('a new inode with the same bytes (a new clone with a new mtime and ctime) is not re-hashed', () async {
      fake.local.updateAll((_, _) => _avail);
      final c = cache();
      await delivery(c: c).check();
      final f1 = File('${tmp.path}/one')..writeAsStringSync('x');
      final f2 = File('${tmp.path}/two')..writeAsStringSync('x');
      f2.setLastModifiedSync(DateTime.utc(2027, 1, 1));
      expect(c.trusted(kModelPackId, PackFileStat(size: kModelBytes, mtime: PackFileStat.of(f1.statSync()).mtime), kModelSha256), isTrue);
      expect(c.trusted(kModelPackId, PackFileStat(size: kModelBytes, mtime: PackFileStat.of(f2.statSync()).mtime), kModelSha256), isTrue);
      stats[fake.modelPath] = const PackFileStat(size: kModelBytes, mtime: 1765700000);
      fake.calls.clear();
      final d = delivery(c: c);
      await d.check();
      expect(fake.calls.where((x) => x.startsWith('probe:')).every((x) => x.endsWith(':false')), isTrue);
      expect(d.modelStat!.mtime, 1765700000, reason: 'the current mtime still goes to the core');
    });

    test('a changed pin re-hashes (a new app version), and so does a changed size', () async {
      fake.local.updateAll((_, _) => _avail);
      final c = cache();
      await delivery(c: c).check();
      fake.calls.clear();
      final newPin = 'ab' * 32;
      fake.modelSha = newPin;
      final d = PackDelivery(platform: fake, memoryOk: () => true, cache: c, stat: (p) => stats[p], modelPin: newPin);
      await d.check();
      expect(fake.calls, contains('probe:${fake.modelPath}:true'));
      expect(fake.calls, contains('probe:${fake.adapterPath}:false'));
      expect(d.aiState, AiModelState.ready);
      fake.modelSha = kModelSha256;
      stats[fake.adapterPath] = const PackFileStat(size: kAdapterBytes + 1, mtime: 1);
      fake.calls.clear();
      await delivery(c: c).check();
      expect(fake.calls, contains('probe:${fake.adapterPath}:true'));
    });

    test('regression class: a path that changes between processes (a new staged clone) does not re-hash', () async {
      fake.local.updateAll((_, _) => _avail);
      final c = cache();
      await delivery(c: c).check();
      // next process: url(for:) stages new clones at new paths with new inodes; the size is the same
      final st = stats[fake.modelPath], sa = stats[fake.adapterPath];
      fake
        ..modelPath = '/ba/Staging-2/model/gemma.gguf'
        ..adapterPath = '/ba/Staging-2/addon/v3b.gguf'
        ..calls.clear();
      stats = {fake.modelPath: st, fake.adapterPath: sa};
      await delivery(c: c).check();
      expect(fake.calls.where((x) => x.startsWith('probe:')).every((x) => x.endsWith(':false')), isTrue);
    });

    test('a mismatch after load (the core re-hashed): failed, the cache dropped', () async {
      fake.local.updateAll((_, _) => _avail);
      final c = cache();
      final d = delivery(c: c);
      await d.check();
      await d.rejectLoaded('ee' * 32);
      expect(d.aiState, AiModelState.failed);
      expect(d.failureKind, PackFailureKind.verify);
      expect(c.file.existsSync(), isFalse);
    });
  });

  group('paths once per process (spike finding 2)', () {
    test('check, check again and a download: paths is asked once', () async {
      fake.local.updateAll((_, _) => _avail);
      final d = delivery();
      await d.check();
      await d.check();
      d.refresh();
      await pumpEvents();
      await d.start(); // ready: nothing to do
      expect(fake.pathsCalls, 1);
    });

    test('after Delete AI model and a new download (a new file), paths is asked again', () async {
      fake.local.updateAll((_, _) => _avail);
      final d = delivery();
      await d.check();
      await d.removePacks();
      await d.start();
      expect(fake.pathsCalls, 2);
    });
  });

  group('ready notice and diagnostics', () {
    test('ready shows the in-app notice once; dismissing remembers it', () async {
      final d = delivery();
      await d.start();
      expect(d.readyNotice, isTrue);
      await d.dismissReady();
      expect(d.readyNotice, isFalse);
      expect(seen, isTrue);
    });

    test('background / foreground during a download are counted; the line has every field', () async {
      var t = DateTime.utc(2026, 12, 13, 10);
      final d = delivery(now: () => t);
      fake.ensureGate = Completer<void>();
      final run = d.start();
      await pumpEvents();
      d.noteLifecycle(AppLifecycleState.inactive);
      d.noteLifecycle(AppLifecycleState.paused);
      d.noteLifecycle(AppLifecycleState.resumed);
      t = t.add(const Duration(seconds: 812));
      fake.ensureGate!.complete();
      await run;
      d.noteLifecycle(AppLifecycleState.paused); // not downloading any more: not counted
      d.diag.loadSeconds = 9.8;
      final line = d.diag.line();
      expect(line, 'pack-probe 1 | path url | mmap ok | bytes model $kModelBytes add-on $kAdapterBytes | download 812.0s | sha 9.7s | load 9.8s | bg 1 fg 1 | request together | ctx - phys - | pack $kModelPackId available · last - · attempts 1 · try1 ok (no progress events) [net wifi, left the app, lifecycle inactive 10:00:00, paused 10:00:00, resumed 10:00:00] | pack $kAdapterPackId available · last - · attempts 1 · try1 ok (no progress events) [net wifi, left the app, lifecycle inactive 10:00:00, paused 10:00:00, resumed 10:00:00] | errors none');
      // the load's n_ctx and the physical memory it was chosen from (contextForMemory)
      d.diag
        ..nCtx = 8192
        ..physicalMemory = 7990000000;
      expect(d.diag.line(), contains('| ctx 8192 phys 7990000000 |'));
    });
  });
}

Future<void> pumpEvents() => Future<void>.delayed(Duration.zero).then((_) => Future<void>.delayed(Duration.zero));
