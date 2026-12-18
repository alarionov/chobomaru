// ModelDelivery (lib/app/model_delivery.dart): the three kinds and the status transitions
// missing / downloading(progress) / paused / ready / error, with fake transports. No network anywhere.
import 'dart:async';

import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:flutter_test/flutter_test.dart';

/// A transport driven by the test: each fetch reports [steps] progress values, then waits for the test to
/// finish it ([complete]) or for a stop.
class FakeTransport implements ModelTransport {
  FakeTransport({this.fail});
  final Object? fail;
  int fetches = 0, discards = 0;
  Completer<bool>? _run;
  void Function(int, int)? _progress;

  @override
  String get id => 'fake';
  @override
  bool get available => true;
  @override
  int get totalBytes => 1000;
  @override
  Future<bool> fetch({required void Function(int done, int total) onProgress, required Future<void> stop}) async {
    fetches++;
    if (fail != null) throw fail!;
    _progress = onProgress;
    final run = _run = Completer<bool>();
    unawaited(stop.then((_) => run.isCompleted ? null : run.complete(false)));
    return run.future;
  }

  void progress(int done) => _progress!(done, 1000);
  void complete() => _run!.complete(true);
  @override
  Future<void> discard() async => discards++;
}

const _ok = ImportResult(ImportEnd.done, bytes: 10);

void main() {
  group('download', () {
    late FakeTransport tr;
    late DownloadDelivery d;
    late List<DeliveryState> seen;
    setUp(() {
      tr = FakeTransport();
      d = DownloadDelivery(present: () => false, importer: (p, {onProgress, cancel}) async => _ok, transport: tr, freeSpace: () async => 40 * 1000 * 1000 * 1000);
      seen = [];
      d.addListener(() => seen.isEmpty || seen.last != d.status.state ? seen.add(d.status.state) : null);
    });

    test('missing -> downloading(progress) -> paused -> downloading -> ready', () async {
      expect(d.status.state, DeliveryState.missing);
      expect(d.canDownload, isTrue);
      final run = d.start();
      await pumpEventQueue();
      expect(d.status.state, DeliveryState.downloading);
      tr.progress(250);
      expect(d.status.progress, 0.25);
      await d.pause();
      await run;
      expect(d.status.state, DeliveryState.paused);
      expect(d.status.done, 250); // progress kept for the resume
      final again = d.resume();
      await pumpEventQueue();
      expect(d.status.state, DeliveryState.downloading);
      tr.progress(1000);
      tr.complete();
      await again;
      expect(d.status.state, DeliveryState.ready);
      expect(tr.fetches, 2);
      expect(seen, [DeliveryState.downloading, DeliveryState.paused, DeliveryState.downloading, DeliveryState.ready]);
    });

    test('cancel while downloading discards and goes back to missing; cancel while paused likewise', () async {
      final run = d.start();
      await pumpEventQueue();
      await d.cancel();
      await run;
      expect(d.status.state, DeliveryState.missing);
      expect(tr.discards, 1);

      final run2 = d.start();
      await pumpEventQueue();
      await d.pause();
      await run2;
      expect(d.status.state, DeliveryState.paused);
      await d.cancel();
      expect(d.status.state, DeliveryState.missing);
      expect(tr.discards, 2);
    });

    test('a transport failure is an error with its text; start again is allowed', () async {
      final f = DownloadDelivery(present: () => false, importer: (p, {onProgress, cancel}) async => _ok, transport: FakeTransport(fail: 'reset'), freeSpace: () async => null);
      await f.start();
      expect(f.status.state, DeliveryState.error);
      expect(f.status.error, 'reset');
    });

    test('not enough space: error no_space, the transport is never called', () async {
      final small = DownloadDelivery(present: () => false, importer: (p, {onProgress, cancel}) async => _ok, transport: tr, freeSpace: () async => 100);
      expect((await small.preflight()).canStart, isFalse);
      await small.start();
      expect(small.status.error, kDeliveryNoSpace);
      expect(tr.fetches, 0);
    });

    test('pause / resume do nothing when there is nothing to pause or resume', () async {
      await d.pause();
      await d.resume();
      expect(d.status.state, DeliveryState.missing);
      expect(tr.fetches, 0);
    });
  });

  group('this build: the stub download', () {
    test('start reports not available; Import from Files is the fallback', () async {
      var imported = '';
      final d = DownloadDelivery(present: () => false, importer: (p, {onProgress, cancel}) async {
        imported = p;
        onProgress?.call(5, 10);
        return _ok;
      }, freeSpace: () async => null);
      expect(d.transport, isA<UnavailableTransport>());
      expect(d.canDownload, isFalse);
      expect(d.canImport, isTrue);
      await d.start();
      expect(d.status.state, DeliveryState.error);
      expect(d.status.error, kDeliveryNotAvailable);
      final r = await d.importFromFiles('/picked/m.gguf');
      expect([r.ok, imported, d.status.state], [true, '/picked/m.gguf', DeliveryState.ready]);
    });

    test('preflight: free space from the injected Sys.freeSpace, network unknown', () async {
      final d = DownloadDelivery(present: () => false, importer: (p, {onProgress, cancel}) async => _ok, freeSpace: () async => 9 * 1000 * 1000 * 1000);
      final p = await d.preflight();
      expect(p.space.free, 9 * 1000 * 1000 * 1000);
      expect(p.space.verdict, SpaceVerdict.ok);
      expect(p.network, NetworkKind.unknown);
    });
  });

  group('documents (today)', () {
    test('import: missing -> downloading(progress) -> ready; failures and cancel', () async {
      var present = false;
      var next = ImportEnd.done;
      final states = <(DeliveryState, double?)>[];
      final d = DocumentsDelivery(present: () => present, importer: (p, {onProgress, cancel}) async {
        onProgress?.call(1, 2);
        return ImportResult(next, detail: 'disk');
      });
      d.addListener(() => states.add((d.status.state, d.status.progress)));
      expect(d.kind, ModelDeliveryKind.documents);
      expect([d.readOnly, d.canImport, d.canDownload, d.showsOnboardingStep], [false, true, false, true]);
      await d.importFromFiles('/x');
      expect(states, [(DeliveryState.downloading, null), (DeliveryState.downloading, 0.5), (DeliveryState.ready, null)]);
      next = ImportEnd.wrongModel;
      await d.importFromFiles('/x');
      expect([d.status.state, d.status.error], [DeliveryState.error, 'wrongModel']);
      next = ImportEnd.failed;
      await d.importFromFiles('/x');
      expect(d.status.error, 'disk');
      next = ImportEnd.cancelled;
      await d.importFromFiles('/x');
      expect(d.status.state, DeliveryState.missing);
      present = true;
      d.refresh();
      expect(d.status.state, DeliveryState.ready);
    });

    test('cancel completes the import cancel future', () async {
      final d = DocumentsDelivery(present: () => false, importer: (p, {onProgress, cancel}) async {
        await cancel;
        return const ImportResult(ImportEnd.cancelled);
      });
      final run = d.importFromFiles('/x');
      await pumpEventQueue();
      await d.cancel();
      await run;
      expect(d.status.state, DeliveryState.missing);
    });
  });

  group('bundled', () {
    test('ready when the bundle has the file, read-only, no onboarding step, no import', () {
      final d = BundledDelivery('/App.app/models/m.gguf', exists: (_) => true);
      expect(d.status.state, DeliveryState.ready);
      expect([d.readOnly, d.canImport, d.canDownload, d.showsOnboardingStep], [true, false, false, false]);
      expect(() => d.importFromFiles('/x'), throwsUnsupportedError);
      expect(BundledDelivery('/nope', exists: (_) => false).status.error, kDeliveryBundleMissing);
    });

    test('the bundle path sits next to the executable, outside Documents (the wipe deletes only under Documents)', () {
      final p = bundledModelPath('m.gguf', executable: '/var/containers/Bundle/Application/X/Runner.app/Runner');
      expect(p, '/var/containers/Bundle/Application/X/Runner.app/models/m.gguf');
      expect(p.startsWith('/var/mobile/Containers/Data/Application/'), isFalse);
    });

    test('the default build is documents (today), not bundled', () {
      expect(kModelDeliveryKind, ModelDeliveryKind.documents);
    });
  });
}
