// Store-packs milestone M8 on the iOS 27.2 simulator (Mac copy src/chobomaru-m8 only; tools/ios/packs-m8-sim.sh
// builds and runs it). The packs build (CHOBO_STORE=true, CHOBO_MODEL_DELIVERY=packs, CHOBO_PACK_PROBE=true) through
// the app's own screens, against the stand-in HTTPS server (src/spike-assetpacks/mockserve.py with a rate limit / an
// abort for M8). Every native pack call goes through a recording wrapper of the real ChannelPackPlatform (logged as
// "NATIVE ..."), passed to AppEnv.packPlatform: nothing test-only is in lib/. One stage per launch, named by the host
// in Documents/m8-stage.txt. Host actions: "CHOBO_HOST <action>" then wait for Documents/m8-host-<action>.txt.
//   gated        physical memory 2 GB (AppEnv.memory): gated, and NO native call of any kind
//   nospace      free space 1 GiB (AppEnv.freeSpace): Download -> failed (storage), no ensure call
//   unavailable  the server's manifest has no model pack: Download -> failed (unavailable)
//   progress     Download (rate-limited server) -> the bar on Settings and Scan -> host kills the app mid-download
//   relaunch     after the kill: the bar again without a tap, then ready and loaded
//   cancelled    Delete AI model, Download: mid-download there is no Cancel (none in Background Assets); shows the card
//   nonet        Delete AI model, Download, host stops the server mid-download -> the failure the app shows
//   interrupted  the server drops the connection after 400 MB -> the failure the app shows
//   reready      back to ready under the first id (Delete and download again)
//   replace      variant build pinning model-gemma4e2b-q4km-2: download it, the old id goes only after the new one loads
//   verify       the server serves a model pack with one byte changed -> failed (verify), Delete and download again
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/model_files.dart' show kModelPackId, kAdapterPackId;
import 'package:chobomaru/app/packs/pack_delivery.dart' show AiModelState;
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show runApp, ValueKey;
import 'package:path_provider/path_provider.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fake_subscription_store.dart';
import 'lazy_list.dart';
import 'onboarding_skip.dart';
import 'v7_common.dart';
import 'sim_common.dart';

/// The real channel platform, every call logged and counted.
class RecPlatform implements PackPlatform {
  final PackPlatform inner = ChannelPackPlatform();
  int calls = 0;
  final callsLog = <String>[];
  void _n(String s) {
    calls++;
    callsLog.add(s);
    log('NATIVE #$calls $s');
  }

  @override
  Future<Map<String, PackStatus>> status(List<String> ids) async {
    _n('status $ids');
    final r = await inner.status(ids);
    log('NATIVE status -> $r');
    return r;
  }

  @override
  Future<void> ensure(String id, {bool notify = false}) async {
    _n('ensure $id');
    try {
      await inner.ensure(id, notify: notify);
      log('NATIVE ensure $id returned');
    } on PackFailure catch (e) {
      log('NATIVE ensure $id threw code=${e.code} ${e.message}');
      rethrow;
    } catch (e) {
      log('NATIVE ensure $id threw $e');
      rethrow;
    }
  }

  @override
  Stream<PackEvent> get events {
    _n('events listen');
    return inner.events.map((e) {
      if (e.kind != PackEventKind.downloading) log('NATIVE event ${e.id} ${e.kind.name} ${e.done}/${e.total} ${e.error ?? ''}');
      return e;
    });
  }

  @override
  Future<PackPaths> paths() {
    _n('paths');
    return inner.paths();
  }

  @override
  Future<FileProbe> probe(String path, {required bool hash}) {
    _n('probe hash=$hash');
    return inner.probe(path, hash: hash);
  }

  @override
  Future<FileProbe> probeDescriptor(String id, String relPath, {required bool hash}) {
    _n('probeDescriptor $id');
    return inner.probeDescriptor(id, relPath, hash: hash);
  }

  @override
  Future<void> remove(String id) {
    _n('remove $id');
    return inner.remove(id);
  }

  @override
  Future<void> keepAwake(bool on) {
    _n("keepAwake $on");
    return inner.keepAwake(on);
  }

  @override
  Future<PackNetwork> network() {
    _n("network");
    return inner.network();
  }

  @override
  Future<bool> requestNotifications() {
    _n('requestNotifications');
    return inner.requestNotifications();
  }
}

final rec = RecPlatform();

Future<AppModel> start(WidgetTester t, ScriptedSource src, String stage) async {
  final m = AppModel(
      env: AppEnv(
    packPlatform: rec,
    memory: stage == 'gated' ? () async => {'physical': 2000000000} : null,
    freeSpace: stage == 'nospace' ? () async => 1 << 30 : null,
  ));
  await m.readSettings();
  await m.setPref('locale', 'en');
  await m.setPref('last_tab', 0);
  runApp(ChoboApp(model: m, imageSource: src, subscriptionStore: FakeSubscriptionStore()));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
      seconds: 300);
  return m;
}

String state(AppModel m) {
  final p = m.packs;
  return '${p.aiState.name} progress=${((p.progress ?? 0) * 100).toStringAsFixed(1)}% paused=${p.paused} '
      'kind=${p.failureKind?.name} need=${p.spaceNeed} free=${p.spaceFree} toFree=${p.spaceToFree} error=${p.error}';
}

Future<void> host(WidgetTester t, String action) async {
  final docs = await getApplicationDocumentsDirectory();
  final done = File('${docs.path}/m8-host-$action.txt');
  if (done.existsSync()) done.deleteSync();
  // ignore: avoid_print
  print('CHOBO_HOST $action');
  await waitFor(t, () => done.existsSync(), 'host $action', seconds: 600);
  log('host $action: ${done.readAsStringSync().trim()}');
}

Future<void> settingsCard(WidgetTester t) async {
  await tapKey(t, 'tab_settings', settleMs: 800);
  await reveal(t, 'ai_model_card');
}

Future<void> waitFailed(WidgetTester t, AppModel m, String what, {int seconds = 600}) async {
  final sw = Stopwatch()..start();
  var last = '';
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (m.packs.aiState != AiModelState.failed && DateTime.now().isBefore(end)) {
    final s = '${m.packs.aiState.name} paused=${m.packs.paused} ${(((m.packs.progress ?? 0) * 100).floor() ~/ 10) * 10}%';
    if (s != last) log('$what: $s at ${sw.elapsedMilliseconds} ms');
    last = s;
    await idle(t, 250);
  }
  log('$what: ${state(m)} after ${sw.elapsedMilliseconds} ms');
}

Future<void> diagLine(WidgetTester t, AppModel m, String name) async {
  await tapKey(t, 'tab_settings', settleMs: 800);
  try {
    await reveal(t, 'pack_diagnostics_line');
  } catch (_) {}
  log('DIAG $name ${m.packs.diag.line()}');
}

Future<void> tapDownload(WidgetTester t, AppModel m) async {
  await settingsCard(t);
  final k = has('ai_model_retry') ? 'ai_model_retry' : 'ai_model_download';
  log('tap $k (${state(m)})');
  await tapKey(t, k, settleMs: 300);
}

Future<void> barShots(WidgetTester t, AppModel m, String prefix, {double above = 0.10}) async {
  await waitFor(t, () => (m.packs.progress ?? 0) > above, 'progress above ${(above * 100).toStringAsFixed(0)} %', seconds: 600);
  await settingsCard(t);
  await reveal(t, 'ai_model_progress');
  log('bar Settings ${state(m)} percent=${textOf(t, 'ai_model_percent')} size=${textOf(t, 'ai_model_size')}');
  await shot(t, '$prefix-settings');
  await tapKey(t, 'tab_scan', settleMs: 800);
  if (!has('ai_model_progress')) await reveal(t, 'ai_model_progress');
  log('bar Scan ${state(m)} percent=${textOf(t, 'ai_model_percent')} size=${textOf(t, 'ai_model_size')}');
  await shot(t, '$prefix-scan');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_PACKS8';

  testWidgets('M8', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final f = File('${(await getApplicationDocumentsDirectory()).path}/m8-stage.txt');
    final stage = f.existsSync() ? f.readAsStringSync().trim() : 'gated';
    log('stage $stage');
    final src = ScriptedSource();
    final swLaunch = Stopwatch()..start();
    final m = await start(t, src, stage);
    final initMs = swLaunch.elapsedMilliseconds; // OCR ready, book open, root set (start()'s wait)
    await skipOnboarding(t);
    final tabsMs = swLaunch.elapsedMilliseconds; // the tabs (Book) are on screen
    log('launch timing: init (OCR ready + book open) $initMs ms, tabs shown $tabsMs ms; ${state(m)}');
    await idle(t, 1500);
    log('after launch: ${state(m)} native_calls=${rec.calls}');
    switch (stage) {
      case 'gated':
        check(m.packs.aiState == AiModelState.gated, 'gated: the state is gated');
        await tapKey(t, 'tab_scan', settleMs: 800);
        await shot(t, 'g1-gated-scan');
        await settingsCard(t);
        await shot(t, 'g2-gated-settings');
        await idle(t, 5000);
        log('gated: native_calls=${rec.calls}');
        check(rec.calls == 0, 'gated: no native pack call of any kind');
      case 'nospace':
        await tapDownload(t, m);
        await waitFailed(t, m, 'nospace', seconds: 60);
        check(m.packs.failureKind?.name == 'storage', 'nospace: failed (storage)');
        await settingsCard(t);
        await shot(t, 'n1-nospace-settings');
        await tapKey(t, 'tab_scan', settleMs: 800);
        await shot(t, 'n2-nospace-scan');
        check(!rec.callsLog.any((c) => c.startsWith('ensure')), 'nospace: no ensure was requested');
      case 'unavailable':
        await tapDownload(t, m);
        await waitFailed(t, m, 'unavailable', seconds: 300);
        check(m.packs.failureKind?.name == 'unavailable', 'unavailable: failed (unavailable)');
        await settingsCard(t);
        await shot(t, 'u1-unavailable-settings');
        // owner ruling (M8): unavailable offers Try again (the pack may be published later)
        check(has('ai_model_retry'), 'unavailable: Try again offered');
      case 'progress':
        // resume on launch may already have started the download (a Download intent left by an earlier stage)
        log('progress: at start ${state(m)}');
        if (m.packs.aiState != AiModelState.downloading) await tapDownload(t, m);
        await barShots(t, m, 'p1-bar');
        // kill at about 30 % (about 60 s at 15 MB/s): the relaunch then has most of the download left to show
        await waitFor(t, () => (m.packs.progress ?? 0) > 0.30, 'progress above 30 %', seconds: 600);
        log('before kill: ${state(m)}');
        await host(t, 'kill'); // the host terminates the app here; never returns
      case 'fresh':
        // RC1.1: one combined percentage over both packs' bytes, sampled every second from the first event to ready
        log('fresh: at start ${state(m)}');
        final sw = Stopwatch()..start();
        var last = -1.0, lastUi = -1, drops = 0, uiDrops = 0, samples = 0;
        var mid = false;
        Future<void> sample(String where) async {
          final p = m.packs.progress ?? 0;
          final ui = textOf(t, 'ai_model_percent');
          final sz = textOf(t, 'ai_model_size');
          final uiN = int.tryParse(RegExp(r'\d+').firstMatch(ui ?? '')?.group(0) ?? '');
          samples++;
          if (m.packs.aiState == AiModelState.downloading) {
            if (p + 1e-9 < last) {
              drops++;
              log('DROP progress ${(last * 100).toStringAsFixed(2)} % -> ${(p * 100).toStringAsFixed(2)} %');
            }
            if (uiN != null && uiN < lastUi) {
              uiDrops++;
              log('DROP ui $lastUi % -> $uiN %');
            }
            last = p;
            if (uiN != null) lastUi = uiN;
          }
          log('SAMPLE ${sw.elapsedMilliseconds} ms $where ${m.packs.aiState.name} p=${(p * 100).toStringAsFixed(2)} % ui=$ui size=$sz');
        }
        await tapDownload(t, m);
        await waitFor(t, () => m.packs.aiState == AiModelState.downloading, 'downloading', seconds: 60);
        await settingsCard(t);
        await reveal(t, 'ai_model_progress');
        await sample('settings');
        await shot(t, 'f1-early-settings');
        await tapKey(t, 'tab_scan', settleMs: 800);
        if (!has('ai_model_progress')) await reveal(t, 'ai_model_progress');
        await sample('scan');
        await shot(t, 'f1-early-scan');
        await host(t, 'fast'); // the model request then runs at 15 MB/s
        await settingsCard(t);
        await reveal(t, 'ai_model_progress');
        while (m.packs.aiState == AiModelState.downloading || m.packs.aiState == AiModelState.verifying) {
          if (sw.elapsed.inSeconds > 1200) break;
          await idle(t, 1000);
          await sample('settings');
          if (!mid && m.packs.aiState == AiModelState.downloading && (m.packs.progress ?? 0) > 0.40) {
            mid = true;
            await shot(t, 'f2-mid-settings');
            await tapKey(t, 'tab_scan', settleMs: 800);
            if (!has('ai_model_progress')) await reveal(t, 'ai_model_progress');
            await sample('scan');
            await shot(t, 'f2-mid-scan');
            await settingsCard(t);
            await reveal(t, 'ai_model_progress');
          }
        }
        log('fresh end: ${state(m)} after ${sw.elapsedMilliseconds} ms, $samples samples, drops $drops, ui drops $uiDrops');
        check(drops == 0 && uiDrops == 0, 'fresh: the percentage never goes down ($samples samples)');
        check(mid, 'fresh: mid-download shots taken');
        check(m.packs.aiState == AiModelState.ready, 'fresh: ready');
        await waitModel(t, m, 'fresh');
      case 'relaunch':
        // after the kill the system keeps downloading (the server log shows the transfer going on); what does the app show?
        log('relaunch: ${state(m)} native_calls=${rec.calls}');
        check(initMs < 20000, 'relaunch: usable at once (init $initMs ms, tabs $tabsMs ms; baseline 1-20 s)');
        // resume on launch is asynchronous (status, then ensure): give it up to 15 s before judging
        final swl = Stopwatch()..start();
        while (swl.elapsedMilliseconds < 15000 && m.packs.aiState != AiModelState.downloading && m.packs.aiState != AiModelState.verifying && m.packs.aiState != AiModelState.ready) {
          await idle(t, 500);
        }
        log('relaunch: after ${swl.elapsedMilliseconds} ms ${state(m)} native_calls=${rec.calls}');
        final cont = m.packs.aiState == AiModelState.downloading || m.packs.aiState == AiModelState.verifying || m.packs.aiState == AiModelState.ready;
        check(cont, 'relaunch: the download continues without a tap');
        await settingsCard(t);
        await shot(t, 'r0-relaunch-card');
        if (m.packs.aiState == AiModelState.downloading) {
          // the resumed progress, at two points: it must move
          final p0 = m.packs.progress ?? 0;
          await barShots(t, m, 'r1-bar', above: p0 + 0.02);
          final p1 = m.packs.progress ?? 0;
          await barShots(t, m, 'r2-bar', above: p1 + 0.15);
          final p2 = m.packs.progress ?? 0;
          log('relaunch progress points: ${(p0 * 100).toStringAsFixed(1)} % -> ${(p1 * 100).toStringAsFixed(1)} % -> ${(p2 * 100).toStringAsFixed(1)} %');
          check(p2 > p1 && p1 > p0, 'relaunch: the card shows the resumed progress moving');
        }
        if (!cont) {
          // the user's only way on: tap Download again; does ensure attach to the system's running/finished download?
          await idle(t, 5000);
          final st = await rec.status([kModelPackId, kAdapterPackId]);
          log('relaunch: after 5 s status $st ${state(m)}');
          await tapDownload(t, m);
        }
        final swr = Stopwatch()..start();
        await waitFor(t, () => m.packs.aiState == AiModelState.ready || m.packs.aiState == AiModelState.failed, 'ready', seconds: 1200);
        log('relaunch end: ${state(m)} after ${swr.elapsedMilliseconds} ms');
        check(m.packs.aiState == AiModelState.ready, 'relaunch: ready');
        await waitModel(t, m, 'relaunch');
        check(m.modelLoaded, 'relaunch: loaded');
      case 'cancelled':
        // Background Assets documents no cancel for a managed pack: the card has no Cancel button and Settings no
        // Delete while downloading. This stage shows what the user sees mid-download instead.
        await waitModel(t, m, 'before delete');
        await tapKey(t, 'tab_settings', settleMs: 800);
        await tapKey(t, 'model_delete', settleMs: 1000);
        await tapKey(t, 'model_delete_confirm', settleMs: 1500);
        await waitFor(t, () => m.packs.aiState == AiModelState.notDownloaded, 'deleted', seconds: 120);
        await tapDownload(t, m);
        await waitFor(t, () => (m.packs.progress ?? 0) > 0.10, 'progress above 10 %', seconds: 600);
        await settingsCard(t);
        final keys = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.contains(RegExp('cancel|delete|stop')))
            .evaluate()
            .map((e) => (e.widget.key as ValueKey<String>).value)
            .toSet();
        log('cancelled: keys with cancel/delete/stop on screen while downloading: $keys; ${state(m)}');
        await shot(t, 'c1-downloading-no-cancel');
        check(!keys.any((k) => k.contains('cancel')), 'cancelled: no Cancel control while downloading (Background Assets has no cancel)');
        check(!has('model_delete'), 'cancelled: no Delete while downloading');
        // Is remove() a clean Cancel? (owner's rule: a "Stop and delete" button only if it is)
        await host(t, 'disk'); // disk while downloading
        final sw = Stopwatch()..start();
        final before = m.packs.progress ?? 0;
        log('CANCELTEST remove($kModelPackId) at ${(before * 100).toStringAsFixed(1)}%: ${state(m)}');
        try {
          await rec.remove(kModelPackId);
          log('CANCELTEST remove returned in ${sw.elapsedMilliseconds} ms');
        } catch (e) {
          log('CANCELTEST remove threw after ${sw.elapsedMilliseconds} ms: $e');
        }
        final ret = await waitFor(t, () => m.packs.aiState != AiModelState.downloading, 'the app leaves downloading after remove',
            seconds: 120, must: false);
        log('CANCELTEST app state after remove: ${state(m)} at ${sw.elapsedMilliseconds} ms (left downloading: $ret)');
        log('CANCELTEST ensure lines: ${rec.callsLog.where((c) => c.startsWith('ensure')).toList()}');
        for (final w in [2, 10, 30]) {
          await idle(t, w * 1000 - (w == 2 ? 0 : (w == 10 ? 2000 : 10000)));
          final st = await rec.status([kModelPackId, kAdapterPackId]);
          log('CANCELTEST +${w}s status $st progress=${((m.packs.progress ?? 0) * 100).toStringAsFixed(1)}% ${state(m)}');
        }
        await host(t, 'disk'); // partial files left?
        await settingsCard(t);
        await shot(t, 'c2-after-remove');
        await tapDownload(t, m);
        final sw2 = Stopwatch()..start();
        await waitFor(t, () => m.packs.aiState == AiModelState.ready || m.packs.aiState == AiModelState.failed, 'ready', seconds: 1200);
        log('CANCELTEST new download after remove: ${state(m)} in ${sw2.elapsedMilliseconds} ms');
        check(m.packs.aiState == AiModelState.ready, 'cancelled: a new download after remove works');
        await waitModel(t, m, 'after cancelled stage');
        log('cancelled stage end: ${state(m)}');
      case 'reready':
        // back to a verified, loaded model under the first id (after the verify stage)
        await settingsCard(t);
        if (has('ai_model_delete_retry')) {
          log('tap ai_model_delete_retry (${state(m)})');
          await tapKey(t, 'ai_model_delete_retry', settleMs: 1000);
          if (has('model_delete_confirm')) await tapKey(t, 'model_delete_confirm', settleMs: 1500);
        } else if (m.packs.aiState != AiModelState.ready) {
          await tapDownload(t, m);
        }
        await waitFor(t, () => m.packs.aiState == AiModelState.ready || m.packs.aiState == AiModelState.failed, 'ready', seconds: 1200);
        log('reready: ${state(m)}');
        check(m.packs.aiState == AiModelState.ready, 'reready: ready');
        await waitModel(t, m, 'reready');
      case 'replace':
        // the app UPDATE pinning a new model id (variant build; the host installed it over the old one)
        const oldId = 'model-gemma4e2b-q4km-1';
        Future<String> both() async => '${await rec.status([oldId, kModelPackId])}';
        log('REPLACE pinned now $kModelPackId; old $oldId; oldIds=${m.packs.oldIds} usage=${m.packs.usageBytes} ${state(m)}');
        log('REPLACE start status ${await both()}');
        await host(t, 'disk');
        await settingsCard(t);
        await shot(t, 'rp1-update-card');
        await tapDownload(t, m);
        final sw = Stopwatch()..start();
        var last = '';
        var loadedAt = -1, oldGoneAt = -1;
        while (sw.elapsed.inSeconds < 1200) {
          final st = await rec.status([oldId]);
          final oldState = st[oldId]?.state.name ?? '?';
          final cur = '${m.packs.aiState.name} loaded=${m.modelLoaded} old=$oldState';
          if (cur != last) log('REPLACE ${sw.elapsedMilliseconds} ms: $cur');
          last = cur;
          if (m.modelLoaded && loadedAt < 0) loadedAt = sw.elapsedMilliseconds;
          if (oldState != 'available' && oldGoneAt < 0) oldGoneAt = sw.elapsedMilliseconds;
          if (loadedAt >= 0 && oldGoneAt >= 0) break;
          if (m.packs.aiState == AiModelState.failed) break;
          await idle(t, 500);
        }
        log('REPLACE new model loaded at $loadedAt ms, old id gone at $oldGoneAt ms; ${state(m)} usage=${m.packs.usageBytes}');
        check(loadedAt >= 0 && oldGoneAt >= loadedAt, 'replace: the old id is removed only after the new model is loaded');
        await idle(t, 3000);
        log('REPLACE end status ${await both()}');
        await host(t, 'disk');
        await settingsCard(t);
        await shot(t, 'rp2-after-replace');
      case 'nonet':
        await waitModel(t, m, 'before delete');
        await tapKey(t, 'tab_settings', settleMs: 800);
        await tapKey(t, 'model_delete', settleMs: 1000);
        await tapKey(t, 'model_delete_confirm', settleMs: 1500);
        await waitFor(t, () => m.packs.aiState == AiModelState.notDownloaded, 'deleted', seconds: 120);
        await tapDownload(t, m);
        await waitFor(t, () => (m.packs.progress ?? 0) > 0.10, 'progress above 10 %', seconds: 600);
        await host(t, 'stop');
        await waitFailed(t, m, 'nonet', seconds: 420);
        await settingsCard(t);
        await shot(t, 'x1-nonet-settings');
        check(m.packs.aiState == AiModelState.failed, 'nonet: the card shows a failure (kind ${m.packs.failureKind?.name})');
      case 'interrupted':
        await tapDownload(t, m);
        await waitFailed(t, m, 'interrupted', seconds: 420);
        await settingsCard(t);
        await shot(t, 'i1-interrupted-settings');
        check(m.packs.aiState == AiModelState.failed, 'interrupted: the card shows a failure (kind ${m.packs.failureKind?.name})');
      case 'verify':
        await tapDownload(t, m);
        await waitFailed(t, m, 'verify', seconds: 900);
        check(m.packs.failureKind?.name == 'verify', 'verify: failed (verify)');
        await settingsCard(t);
        await shot(t, 'v1-verify-settings');
        check(has('ai_model_delete_retry'), 'verify: Delete and download again is offered');
    }
    await diagLine(t, m, stage);
    log('native calls: ${rec.calls}');
    log(failures.isEmpty ? 'M8 $stage PASS' : 'M8 $stage FAIL ${failures.join(' | ')}');
    expect(failures, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 60)));
}
