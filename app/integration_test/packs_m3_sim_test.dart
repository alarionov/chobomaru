// Store-packs milestone M3 (iOS 27.2 simulator; tools/ios/packs-sim.sh builds and runs it): the packs build of the
// real Runner fetches both asset packs through the native channel (ChannelPackPlatform -> Runner/PackChannel.swift),
// resolves the paths once, probes them (open, mmap, sha256 = pins) and the core loads the model from the resolved
// path. The packs come from the stand-in HTTPS server (src/spike-assetpacks/mockserve.py) via MBAURLOverride.
// A test entry point only: never part of a release build. Synthetic use only; no receipt is read.
import 'dart:io';

import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'sim_common.dart';

// ignore: avoid_print
void log(String s) => print('CHOBO_PACKS ${DateTime.now().toIso8601String()} $s');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('M3: fetch both packs, paths once, probe = pins, core loads', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await t.runAsync(() async {
      final p = ChannelPackPlatform();
      const ids = [kModelPackId, kAdapterPackId];
      final st0 = await p.status(ids);
      log('status0 $st0');

      final counts = <String, int>{};
      final sub = p.events.listen((e) {
        counts['${e.id}:${e.kind.name}'] = (counts['${e.id}:${e.kind.name}'] ?? 0) + 1;
        if (e.kind != PackEventKind.downloading || (counts['${e.id}:downloading']! % 20) == 1) {
          log('event ${e.id} ${e.kind.name} ${e.done}/${e.total}${e.error == null ? '' : ' ${e.error}'}');
        }
      });
      final sw = Stopwatch()..start();
      await Future.wait(ids.map((id) async {
        final s = Stopwatch()..start();
        await p.ensure(id);
        log('ensure $id done in ${(s.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
      }));
      log('ensure both in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s; event counts $counts');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await sub.cancel();
      final st1 = await p.status(ids);
      log('status1 $st1');
      expect(st1.values.every((s) => s.state == PackLocal.available), isTrue);

      final a = await p.paths();
      final b = await p.paths();
      log('paths kind=${a.kind} model=${a.model} adapter=${a.adapter}');
      log('paths once: second call identical=${a.model == b.model && a.adapter == b.adapter}, '
          'inode ${File(a.model).statSync().modified} / ${FileStat.statSync(a.model).size} B');
      expect(a.model, b.model);
      expect(a.adapter, b.adapter);

      final pm = await p.probe(a.model, hash: true);
      log('probe model open=${pm.opened} mmap=${pm.mapped} bytes=${pm.bytes} sha=${pm.sha256} seconds=${pm.seconds.toStringAsFixed(2)} error=${pm.error}');
      final pa = await p.probe(a.adapter, hash: true);
      log('probe adapter open=${pa.opened} mmap=${pa.mapped} bytes=${pa.bytes} sha=${pa.sha256} seconds=${pa.seconds.toStringAsFixed(2)} error=${pa.error}');
      final pd = await p.probeDescriptor(kAdapterPackId, kAdapterPackPath, hash: true);
      log('probeDescriptor adapter kind=${pd.pathKind} open=${pd.opened} mmap=${pd.mapped} bytes=${pd.bytes} sha=${pd.sha256} error=${pd.error}');
      log('pins model ${pm.sha256 == kModelSha256 && pm.bytes == kModelBytes} adapter ${pa.sha256 == kAdapterSha256 && pa.bytes == kAdapterBytes}');
      expect(pm.sha256, kModelSha256);
      expect(pm.bytes, kModelBytes);
      expect(pa.sha256, kAdapterSha256);
      expect(pa.bytes, kAdapterBytes);

      final dir = await getApplicationSupportDirectory();
      final states = Directory('${dir.path}/packs-m3-states')..createSync(recursive: true);
      final e = await CoreEngine.start();
      log('core ${e.version}');
      final ls = Stopwatch()..start();
      final ms = await e.loadModel({
        'model': a.model,
        'model_sha256': kModelSha256,
        'adapter': a.adapter,
        'adapter_sha256': kAdapterSha256,
        'n_threads': 4,
        'n_ctx': 4096,
        'n_gpu_layers': 0,
        'load_mode': 'mmap',
        'state_dir': states.path,
      });
      log('core loaded the model from the pack path: core says $ms ms, wall ${ls.elapsedMilliseconds} ms');
      log('metrics ${await e.metrics()}');
      log('M3 PASS');
    });
  }, timeout: const Timeout(Duration(minutes: 30)));
}
