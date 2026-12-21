// Store-packs policy (docs/pack-channel-contract.md, docs/design-model-asset-packs.md): bundled mode unchanged by
// the CHOBO_MODEL_DELIVERY define, no network code anywhere in lib/ (the system downloads), only
// lib/app/packs/pack_platform.dart names the `chobo/packs` channels, the pack ids and paths equal on the Dart side,
// the Swift side and the manifests, and the probe diagnostics only with CHOBO_PACK_PROBE (or the dev Developer
// section), never as the only path to a feature.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/screens/subscribe/subscribe_screen.dart' show kPacksBuild;
import 'package:flutter_test/flutter_test.dart';

import '../support/held_back.dart';

Iterable<(String, String)> _dart(String dir) sync* {
  for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    yield (f.path.replaceAll(r'\', '/'), f.readAsStringSync());
  }
}

/// Source without `//` comments (a comment may name things; code may not).
String _code(String src) => src.split('\n').map((l) => l.replaceFirst(RegExp(r'//.*$'), '')).join('\n');

void main() {
  group('the delivery define', () {
    test('bundled mode unchanged: no define keeps store = bundled, dev = documents; the four values map one to one', () {
      expect(deliveryKindFor('', bundled: true), ModelDeliveryKind.bundled);
      expect(deliveryKindFor('', bundled: false), ModelDeliveryKind.documents);
      expect(deliveryKindFor('bundled', bundled: false), ModelDeliveryKind.bundled);
      expect(deliveryKindFor('packs', bundled: true), ModelDeliveryKind.packs);
      expect(deliveryKindFor('documents', bundled: true), ModelDeliveryKind.documents);
      expect(deliveryKindFor('download', bundled: true), ModelDeliveryKind.download);
      expect(() => deliveryKindFor('cloud', bundled: true), throwsArgumentError);
      expect(kModelDeliveryKind, deliveryKindFor(kModelDeliveryDefine, bundled: kBundledModel));
      expect(kPacksBuild, kModelDeliveryKind == ModelDeliveryKind.packs, reason: 'the subscribe screen reads the same define');
    });

    test('a bundled delivery is read-only, skips the onboarding step and has no download; packs never import', () {
      final b = BundledDelivery('/app/Runner.app/models/m.gguf', exists: (_) => true);
      expect(b.readOnly, isTrue);
      expect(b.showsOnboardingStep, isFalse);
      expect(b.canDownload, isFalse);
      expect(b.status.state, DeliveryState.ready);
    });
  });

  group('no network code', () {
    final net = RegExp(r'\b(HttpClient|HttpOverrides|(Raw|Secure)?Socket|WebSocket|URLSession)\b|package:http/|package:dio/');

    test('no dart:io HttpClient, sockets or package:http anywhere in lib/', () {
      final hits = [
        for (final (p, src) in _dart('lib'))
          if (!p.startsWith('lib/l10n/') && net.hasMatch(_code(src))) p
      ];
      expect(hits, isEmpty);
    });

    test('the pattern catches what it should', () {
      for (final l in ['HttpClient()', "import 'package:http/http.dart';", 'Socket.connect(h, 1)', "import 'package:dio/dio.dart';"]) {
        expect(net.hasMatch(l), isTrue, reason: l);
      }
    });

    test('the Swift side has no URLSession and uses the Network framework for NWPathMonitor only (no connection)', () {
      final s = _code(File('$iosSource/Runner/PackChannel.swift').readAsStringSync());
      expect(s, isNot(contains('URLSession')));
      final nw = RegExp(r'\bNW[A-Z][A-Za-z]*').allMatches(s).map((m) => m[0]).toSet();
      expect(nw, {'NWPathMonitor'}, reason: 'path reading only: no NWConnection, NWListener, NWBrowser');
    });
  });

  group('the channel', () {
    test("only lib/app/packs/pack_platform.dart names 'chobo/packs'", () {
      final hits = [
        for (final (p, src) in _dart('lib'))
          if (_code(src).contains('chobo/packs')) p
      ];
      expect(hits, ['lib/app/packs/pack_platform.dart']);
    });

    test('the Dart and Swift ids and file paths are equal', () {
      final swift = File('$iosSource/Runner/PackChannel.swift').readAsStringSync();
      String let(String name) => RegExp('static let $name = "([^"]+)"').firstMatch(swift)![1]!;
      expect(let('modelPackID'), kModelPackId);
      expect(let('modelPackPath'), kModelPackPath);
      expect(let('adapterPackID'), kAdapterPackId);
      expect(let('adapterPackPath'), kAdapterPackPath);
    });

    test('the asset-pack manifests name the same ids and paths (on demand)', () {
      for (final (id, path) in [(kModelPackId, kModelPackPath), (kAdapterPackId, kAdapterPackPath)]) {
        final m = jsonDecode(File('tools/ios/packs/$id.json').readAsStringSync()) as Map<String, Object?>;
        expect(m['assetPackID'], id);
        expect(m['fileSelectors'], [
          {'file': path}
        ]);
        expect((m['downloadPolicy'] as Map).keys, ['onDemand']);
      }
    }, skip: heldBack(['tools/ios/packs']));

    test('every contract method is called by name in pack_platform.dart', () {
      final src = File('lib/app/packs/pack_platform.dart').readAsStringSync();
      for (final m in ['status', 'ensure', 'paths', 'probe', 'probeDescriptor', 'remove', 'requestNotifications', 'keepAwake', 'network']) {
        expect(src, contains("'$m'"), reason: m);
      }
    });
  });

  group('the probe diagnostics', () {
    test('a store build shows them only with CHOBO_PACK_PROBE, and only in a packs build', () {
      expect(packProbeUi(store: true, probe: false, packs: true), isFalse);
      expect(packProbeUi(store: true, probe: true, packs: true), isTrue);
      expect(packProbeUi(store: true, probe: true, packs: false), isFalse);
      expect(packProbeUi(store: false, probe: false, packs: false), isFalse);
      expect(packProbeUi(store: false, probe: false, packs: true), isTrue, reason: 'dev packs build: under the Developer switch');
      // the exception is this one function: the rest of the developer surface stays off in a store probe build
      expect(developerUi(store: true), isFalse);
    });

    test('CHOBO_PACK_PROBE is read in build_flags.dart only; the line is built only in Settings, behind packProbeUi', () {
      final define = [
        for (final (p, src) in _dart('lib'))
          if (_code(src).contains("'CHOBO_PACK_PROBE'")) p
      ];
      expect(define, ['lib/app/build_flags.dart']);
      final tile = [
        for (final (p, src) in _dart('lib'))
          if (_code(src).contains('PackDiagnosticsTile(')) p
      ];
      expect(tile..sort(), ['lib/screens/packs/ai_model_card.dart', 'lib/screens/settings/settings_screen.dart']);
      final settings = _code(File('lib/screens/settings/settings_screen.dart').readAsStringSync());
      expect(settings, contains('packProbeUi('));
      expect(settings, isNot(contains('onLongPress: _probe')), reason: 'no hidden gesture');
    });
  });

  group('the one size figure (owner ruling 2026-12-13: "3.2 GB" everywhere, never understated)', () {
    test('kPacksSize is the pins rounded UP to 0.1 GB, so it is at least the real bytes', () {
      expect(kPacksSize, '3.2 GB');
      final shown = double.parse(kPacksSize.split(' ').first) * 1e9;
      expect(shown, greaterThanOrEqualTo(kModelBytes + kAdapterBytes));
      expect(shown - (kModelBytes + kAdapterBytes), lessThan(1e8), reason: 'rounded up by less than 0.1 GB');
      expect(gbUp(3100000001), '3.2 GB');
      expect(gbUp(3200000000), '3.2 GB');
    });

    test('no other size figure is written in lib/ (code and l10n) or the packs docs; the texts take it as a parameter', () {
      final bad = RegExp(r'3\.1 ?GB|3\.16|3,1 ?GB');
      final files = [
        for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
          if ((f.path.endsWith('.dart') || f.path.endsWith('.arb'))) f,
        // the packs working notes, where present (private tree)
        for (final p in ['docs/pack-channel-contract.md', 'docs/owner-asset-packs.md'])
          if (File(p).existsSync()) File(p),
      ];
      final hits = [
        for (final f in files)
          for (final (i, line) in f.readAsLinesSync().indexed)
            if (bad.hasMatch(line)) '${f.path.replaceAll(r'\', '/')}:${i + 1}'
      ];
      expect(hits, isEmpty);
      for (final arb in ['lib/l10n/fragments/packs_en.arb', 'lib/l10n/fragments/packs_ja.arb']) {
        final j = jsonDecode(File(arb).readAsStringSync()) as Map<String, Object?>;
        expect(j['packsNotDownloaded'], contains('{size}'), reason: arb);
        expect(j['packsBeforeSubscribe'], contains('{size}'), reason: arb);
      }
    });
  });
}
