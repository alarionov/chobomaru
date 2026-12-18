// Prefix state identity (P15-CHANGES "Prefix state identity"): the core's mode_prepare rebuilds a refused saved
// state without saying so (pass15g chobo.cpp:355-364). The app keeps models/states/extract.state.identity and reads
// the core's metrics `states.extract.file` after an import, so a stale or refused state is rebuilt ONCE and saved:
// the next launch imports it and computes nothing. Class test: every way the saved state can stop matching.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime, model;

/// A core-like runtime: an exported state records what it was built from (build + prompt key); an import is
/// accepted only when both match, else mode_prepare rebuilds it silently (as pass15g). Metrics report
/// `states.extract.file` as the core does: the imported path, "" after a compute. Counts every compute and export.
class CoreLikeRuntime extends FakeRuntime {
  CoreLikeRuntime({this.build = 'b1', this.promptKey = 'k1', this.reportStates = true});
  String build, promptKey;
  final bool reportStates;
  int computes = 0, exports = 0, imports = 0;
  String? _file;

  @override
  String get version => '{"core":"0.1.0","llama_build":"$build"}';

  @override
  Future<String> metrics() async => jsonEncode({
        'model_sha256': 'ab' * 32,
        'llama_build': build,
        if (reportStates)
          'states': {
            if (_file != null) 'extract': {'file': _file, 'prefix_tokens': 10, 'in_ram_bytes': 100, 'adapter': false},
          },
      });

  String get _stamp => '$build/$promptKey';

  @override
  Future<int> modePrepare(Map<String, Object?> spec) async {
    prepares.add(spec);
    final path = spec['state_file'] as String?;
    if (path != null && File(path).existsSync() && File(path).readAsStringSync() == _stamp) {
      imports++;
      _file = path;
      return 40;
    }
    computes++; // refused or no file: rebuilt silently (no error to the app)
    _file = '';
    return 18000;
  }

  @override
  Future<int> modeStateExport(String mode, String path) async {
    exports++;
    File(path).writeAsStringSync(_stamp);
    return 40;
  }
}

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

  Future<AppModel> launch(FakeRuntime rt) async {
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    await m.load();
    expect(m.modelLoaded, isTrue);
    return m;
  }

  File state() => File('${d.root.path}/models/states/extract.state');
  File identity() => File('${d.root.path}/models/states/extract.state.identity');

  test('first launch computes and saves; the second imports and computes nothing', () async {
    final rt = CoreLikeRuntime();
    final m1 = await launch(rt);
    expect([rt.computes, rt.exports], [1, 1]);
    expect(m1.prefixExports, 1);
    expect(state().existsSync() && identity().existsSync(), isTrue);
    final m2 = await launch(rt);
    expect([rt.computes, rt.exports, rt.imports], [1, 1, 1]);
    expect(m2.prefixExports, 0);
    expect(m2.prepareInfo, startsWith('extract prefix imported'));
  });

  test('a core update (another identity): the stale state is replaced after one launch; the next launch rebuilds nothing', () async {
    final rt = CoreLikeRuntime();
    await launch(rt);
    rt.build = 'b2'; // the app update shipped another core / llama build
    final m = await launch(rt);
    expect(m.prepareInfo, startsWith('extract prefix computed (saved state stale)'));
    expect(rt.prepares.last.containsKey('state_file'), isFalse); // a stale state is not even offered
    expect([rt.computes, rt.exports], [2, 2]);
    final again = await launch(rt);
    expect([rt.computes, rt.exports], [2, 2], reason: 'the second launch after the update imports');
    expect(again.prepareInfo, startsWith('extract prefix imported'));
  });

  test('silent rebuild: same identity but the core refuses the state (e.g. a prompt change): rebuilt once AND saved', () async {
    final rt = CoreLikeRuntime();
    await launch(rt);
    rt.promptKey = 'k2'; // a change the identity does not cover: only the core knows
    final m = await launch(rt);
    expect(rt.prepares.last['state_file'], state().path); // offered
    expect(m.prepareInfo, startsWith('extract prefix rebuilt (saved state refused by the core)'));
    expect([rt.computes, rt.exports], [2, 2]);
    await launch(rt);
    await launch(rt);
    expect([rt.computes, rt.exports], [2, 2], reason: 'never again on later launches (the bug: every launch paid 16-23 s)');
  });

  test('a state saved before the identity file existed: imported and kept when the core accepts it, replaced when not', () async {
    final rt = CoreLikeRuntime();
    await launch(rt);
    identity().deleteSync(); // as on a phone updated from a build without the identity file
    final m = await launch(rt);
    expect(m.prepareInfo, startsWith('extract prefix imported'));
    expect([rt.computes, rt.exports], [1, 1]);
    expect(identity().existsSync(), isTrue);

    identity().deleteSync();
    rt.build = 'b3';
    await launch(rt);
    expect([rt.computes, rt.exports], [2, 2]);
    await launch(rt);
    expect([rt.computes, rt.exports], [2, 2]);
  });

  test('a core that does not report states: the identity decides; without one the state is saved again', () async {
    final rt = CoreLikeRuntime(reportStates: false);
    await launch(rt);
    expect(rt.exports, 1);
    await launch(rt);
    expect(rt.exports, 1); // identity matches: trusted
    identity().deleteSync();
    await launch(rt);
    expect(rt.exports, 2); // no identity, no answer from the core: saved again (once)
    await launch(rt);
    expect(rt.exports, 2);
  });

  test('the identity names the core version, spec hash, llama build, model and add-on', () {
    final rt = CoreLikeRuntime(build: 'b9');
    final id = jsonDecode(prefixIdentity(rt, '{"model_sha256":"m","adapter_sha256":"a","llama_build":"b9"}')) as Map;
    expect(id['core'], {'core': '0.1.0', 'llama_build': 'b9'});
    expect([id['spec_hash'], id['llama_build'], id['model_sha256'], id['adapter_sha256']], [rt.specHash, 'b9', 'm', 'a']);
    expect(prefixIdentity(rt, '{"model_sha256":"m","adapter_sha256":"b"}'), isNot(prefixIdentity(rt, '{"model_sha256":"m","adapter_sha256":"a"}')));
  });
}
