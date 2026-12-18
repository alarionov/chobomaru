// A fake `chobo/packs` (PackPlatform) for the store-packs tests: per-pack local state, scripted ensure results,
// events pushed by the test, probe answers per path, and a log of every call (the memory-gate tests assert that
// nothing is called below the floor; the path tests that `paths` is called once).
import 'dart:async';

import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';

class FakePackPlatform implements PackPlatform {
  FakePackPlatform({Map<String, PackStatus>? local, this.modelPath = '/ba/Staging/model/gemma.gguf', this.adapterPath = '/ba/Staging/addon/v3b.gguf'})
      : local = local ?? {kModelPackId: const PackStatus(PackLocal.absent), kAdapterPackId: const PackStatus(PackLocal.absent)};

  final Map<String, PackStatus> local;
  String modelPath, adapterPath;

  /// Every call, in order: `status`, `ensure:<id>`, `paths`, `probe:<path>:<hash>`, `probeDescriptor:<id>`, `remove:<id>`, `notify`.
  final calls = <String>[];
  int get pathsCalls => calls.where((c) => c == 'paths').length;

  /// ensure(id): completes with this (null = completes normally and marks the pack available).
  final ensureErrors = <String, PackFailure>{};

  /// When set, ensure waits for it (tests push events meanwhile).
  Completer<void>? ensureGate;

  /// probe(path) answers; default: opened, mapped, the pinned sha for the pack's file.
  final probes = <String, FileProbe>{};
  Completer<void>? probeGate;
  FileProbe descriptorProbe = const FileProbe(pathKind: 'descriptor', opened: true, mapped: true, bytes: 48345056);
  String modelSha = kModelSha256, adapterSha = kAdapterSha256;
  bool notifyGranted = true;

  /// remove(id) throws this once (then it is cleared): a crash or a system error between the load and the remove.
  final removeErrors = <String, PackFailure>{};

  /// How often the events stream was listened to (a memory-gated phone never listens).
  int eventsListened = 0;

  final _events = StreamController<PackEvent>.broadcast();
  void push(PackEvent e) => _events.add(e);

  @override
  Future<Map<String, PackStatus>> status(List<String> ids) async {
    calls.add('status');
    return {for (final id in ids) id: local[id] ?? const PackStatus(PackLocal.absent)};
  }

  @override
  Future<void> ensure(String id, {bool notify = false}) async {
    calls.add('ensure:$id${notify ? ':notify' : ''}');
    if (ensureGate != null) await ensureGate!.future;
    final e = ensureErrors[id];
    if (e != null) {
      local[id] = PackStatus(PackLocal.failed, error: e.message);
      throw e;
    }
    local[id] = const PackStatus(PackLocal.available);
  }

  @override
  Stream<PackEvent> get events {
    eventsListened++;
    return _events.stream;
  }

  @override
  Future<PackPaths> paths() async {
    calls.add('paths');
    if ([kModelPackId, kAdapterPackId].any((id) => local[id]?.state != PackLocal.available)) throw const PackFailure('the asset packs are not on this iPhone', code: 'absent');
    return PackPaths(model: modelPath, adapter: adapterPath);
  }

  @override
  Future<FileProbe> probe(String path, {required bool hash}) async {
    calls.add('probe:$path:$hash');
    if (probeGate != null) await probeGate!.future;
    final p = probes[path];
    if (p != null) return p;
    final model = path == modelPath;
    return FileProbe(
        pathKind: 'url',
        opened: true,
        mapped: true,
        bytes: model ? kModelBytes : kAdapterBytes,
        sha256: hash ? (model ? modelSha : adapterSha) : null,
        seconds: hash ? (model ? 9.5 : 0.2) : 0);
  }

  @override
  Future<FileProbe> probeDescriptor(String id, String relPath, {required bool hash}) async {
    calls.add('probeDescriptor:$id');
    return descriptorProbe;
  }

  @override
  Future<void> remove(String id) async {
    calls.add('remove:$id');
    final e = removeErrors.remove(id);
    if (e != null) throw e;
    local[id] = const PackStatus(PackLocal.absent);
  }

  /// The screen-awake flag as the app last set it, and every change (`keepAwake:<on>` is also in [calls]).
  bool awake = false;
  final awakeLog = <bool>[];

  /// What `network` answers.
  PackNetwork net = const PackNetwork('wifi');

  @override
  Future<void> keepAwake(bool on) async {
    calls.add('keepAwake:$on');
    awake = on;
    awakeLog.add(on);
  }

  @override
  Future<PackNetwork> network() async {
    calls.add('network');
    return net;
  }

  @override
  Future<bool> requestNotifications() async {
    calls.add('notify');
    return notifyGranted;
  }
}
