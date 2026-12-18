// n_ctx: iOS 4096 on every phone unless CHOBO_CTX_8192 (then 8192 from kCtx8192MinPhysicalMemory, 8 GB phones);
// Android 8192 as before. A settings override still wins, and
// the chat turns are checked against the n_ctx the model was loaded with.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime;
import 'model_gate_test.dart' show gated, iphone15, ipad8gb;

const iphone15Pro = 7990000000; // an 8 GB iPhone (15 Pro and later) as ProcessInfo reports it (approximate)

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the rule: 4096 on iOS unless CHOBO_CTX_8192, then 8192 from 7.0e9 bytes; Android 8192 as before', () {
    expect(kCtx8192, isFalse, reason: 'policy: 8192 ships only after its memory cost is measured');
    expect(kCtx8192MinPhysicalMemory, 7000000000);
    for (final p in [iphone15, iphone15Pro, ipad8gb, null]) {
      expect(contextForMemory(p, isIOS: true), 4096, reason: 'default, $p');
    }
    expect(contextForMemory(iphone15, isIOS: true, ctx8192: true), 4096);
    expect(contextForMemory(kCtx8192MinPhysicalMemory - 1, isIOS: true, ctx8192: true), 4096);
    expect(contextForMemory(kCtx8192MinPhysicalMemory, isIOS: true, ctx8192: true), 8192);
    expect(contextForMemory(iphone15Pro, isIOS: true, ctx8192: true), 8192);
    expect(contextForMemory(null, isIOS: true, ctx8192: true), 4096);
    for (final p in [iphone15, iphone15Pro, null]) {
      expect(contextForMemory(p, isIOS: false), 8192);
    }
    const ios = PlatformDefaults(isIOS: true, isSimulator: false);
    expect(ios.ctx, 4096);
    expect(ios.ctxFor(ipad8gb), 4096);
  });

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

  for (final (name, physical, ctx) in [('6 GB iPhone', iphone15, 4096), ('8 GB iPhone (CHOBO_CTX_8192 off)', iphone15Pro, 4096), ('unknown memory', null, 4096)]) {
    test('$name: the model loads with n_ctx $ctx, and chat turns are checked against it', () async {
      final rt = FakeRuntime();
      final m = gated(d, rt, physical: physical);
      await m.readSettings();
      await m.init();
      expect(m.chatContextSize, isNull, reason: 'not loaded yet');
      await m.load();
      expect(rt.loads.single['n_ctx'], ctx);
      expect(m.defaultCtx, ctx);
      expect(m.effectiveCtx, ctx);
      expect(m.loadSettings['n_ctx'], ctx);
      expect(m.chatContextSize, ctx);
    });
  }

  test('a settings override wins over the memory rule', () async {
    final rt = FakeRuntime();
    final m = gated(d, rt, physical: iphone15Pro);
    File('${d.support.path}/settings.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'version': 1, 'n_ctx': 8192}));
    await m.readSettings();
    await m.init();
    await m.load();
    expect(m.defaultCtx, 4096);
    expect(rt.loads.single['n_ctx'], 8192);
    expect(m.chatContextSize, 8192);
  });
}
