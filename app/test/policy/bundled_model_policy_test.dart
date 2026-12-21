// Bundled model for the store build (docs/bundled-model-design.md, P15-CHANGES "Bundled model (store)"): store means
// bundled (one switch), the Runner phase "Bundle model" (after Thin Binary, store builds only, names equal to the
// Dart constants), tools/ios/build-store.sh (inputs required, pins read from model_files.dart, size / sha256 / Apple
// limit checks, nothing fetched), minimum iOS 18.0 and iPhone only in the overlay that the Mac builds.
import 'dart:io';

import 'package:chobomaru/app/app_model.dart' show adapterFileName, modelFileName;
import 'package:chobomaru/app/build_flags.dart' show kBundledModel, kModelDeliveryDefine;
import 'package:chobomaru/app/model_delivery.dart' show ModelDeliveryKind, deliveryKindFor, kBundledModelDir, kModelDeliveryKind;
import 'package:chobomaru/app/model_files.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/held_back.dart';

final overlay = iosSource;

String pbx() => File('$overlay/Runner.xcodeproj/project.pbxproj').readAsStringSync();

/// The phase's shell script, unescaped from the pbxproj string.
String phaseScript(String pbx, String name) {
  final raw = RegExp('/\\* $name \\*/ = \\{.*?shellScript = "((?:[^"\\\\]|\\\\.)*)";', dotAll: true).firstMatch(pbx)![1]!;
  return raw.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1] == 'n' ? '\n' : m[1]!);
}

List<String> runnerPhases(String pbx) {
  final block = RegExp(r'/\* Runner \*/ = \{\s*isa = PBXNativeTarget;.*?buildPhases = \(\s*([^)]*)\)', dotAll: true).firstMatch(pbx)![1]!;
  return [for (final m in RegExp(r'/\* (.+?) \*/').allMatches(block)) m[1]!];
}

/// The Dart twin of build-store.sh's `pin()` sed: `const [String? ]NAME = ['][0-9a-f]*['];`.
String? pin(String src, String name) =>
    RegExp("^const (?:String\\? )?$name = '?([0-9a-f]*)'?;", multiLine: true).firstMatch(src)?[1];

/// Runner build settings blocks (the app target: INFOPLIST_FILE = Runner/Info.plist).
List<String> runnerConfigs(String pbx) => [
      for (final m in RegExp(r'buildSettings = \{(.*?)\n\t\t\t\};', dotAll: true).allMatches(pbx))
        if (m[1]!.contains('INFOPLIST_FILE = Runner/Info.plist')) m[1]!
    ];

void main() {
  group('store = bundled', () {
    test('kBundledModel follows kStoreBuild (one switch); without CHOBO_MODEL_DELIVERY the delivery kind follows kBundledModel', () {
      final flags = File('lib/app/build_flags.dart').readAsStringSync();
      expect(flags, contains("const bool kBundledModel = bool.fromEnvironment('CHOBO_BUNDLED_MODEL', defaultValue: kStoreBuild);"));
      expect(flags, contains("const String kModelDeliveryDefine = String.fromEnvironment('CHOBO_MODEL_DELIVERY');"));
      // the const's last branch (CHOBO_MODEL_DELIVERY unset) is the old rule, unchanged
      expect(File('lib/app/model_delivery.dart').readAsStringSync().replaceAll(RegExp(r'\s+'), ' '),
          contains(': kBundledModel ? ModelDeliveryKind.bundled : ModelDeliveryKind.documents;'));
      expect(kModelDeliveryDefine, isEmpty, reason: 'tests run without the define');
      expect(kModelDeliveryKind, kBundledModel ? ModelDeliveryKind.bundled : ModelDeliveryKind.documents);
      expect(deliveryKindFor('', bundled: true), ModelDeliveryKind.bundled);
      expect(deliveryKindFor('', bundled: false), ModelDeliveryKind.documents);
    });

    test('no model in the Flutter assets; nothing under assets/ over 100 MB', () {
      expect(File('pubspec.yaml').readAsStringSync().contains('.gguf'), isFalse);
      for (final f in Directory('assets').listSync(recursive: true).whereType<File>()) {
        expect(f.lengthSync() < 100 * 1000 * 1000, isTrue, reason: f.path);
        expect(f.path.endsWith('.gguf'), isFalse, reason: f.path);
      }
    });

    test('screenshot builds (model pushed to Documents) say CHOBO_BUNDLED_MODEL=false', () {
      expect(File('tools/store-screens-sim.sh').readAsStringSync(), contains('--dart-define=CHOBO_BUNDLED_MODEL=false'));
    }, skip: heldBack(['tools/store-screens-sim.sh']));
  });

  group('Runner phase "Bundle model"', () {
    test('in the Runner target only, right after Thin Binary (so before CodeSign)', () {
      final p = pbx();
      final phases = runnerPhases(p);
      expect(phases.indexOf('Bundle model'), phases.indexOf('Thin Binary') + 1);
      // 2026-12-13: "Framework minimum OS" (each embedded framework's Info.plist MinimumOSVersion = its binary's
      // minos, never above the app's; Apple refused build 2 for onnxruntime.framework 15.1 vs 18.0) runs last,
      // after the model is bundled and before the app is signed
      expect(phases.sublist(phases.indexOf('Bundle model') + 1), ['Framework minimum OS']);
      expect(RegExp(r'/\* Bundle model \*/,').allMatches(p), hasLength(1)); // listed by one target only
    });

    test('"Framework minimum OS" sets each framework plist to its binary minos and never above the app', () {
      final s = phaseScript(pbx(), 'Framework minimum OS');
      expect(s, contains('MinimumOSVersion'));
      expect(s, contains('minos'));
      expect(s.contains('lipo') || s.contains(' ld ') || s.contains('install_name_tool'), isFalse,
          reason: 'plists only: never re-links or rewrites a binary');
    });

    test('store builds only; copies the two files under the Dart names; the dev branch removes the folder', () {
      final s = phaseScript(pbx(), 'Bundle model');
      expect(s, contains(r'dst="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/' '$kBundledModelDir"'));
      expect(s, contains('one CHOBO_MODEL_GGUF "\${CHOBO_MODEL_GGUF:-}" $modelFileName '));
      expect(s, contains('one CHOBO_MODEL_ADAPTER "\${CHOBO_MODEL_ADAPTER:-}" $adapterFileName '));
      expect(s, contains(r'if [ "${CHOBO_STORE_BUILD:-}" != YES ] || [ "$bundled" != 1 ]; then'));
      final skip = s.substring(s.indexOf(r'if [ "${CHOBO_STORE_BUILD:-}" != YES ]'), s.indexOf('pins='));
      expect(skip, contains(r'rm -rf "$dst"'));
      expect(skip, contains('exit 0'));
      // the Dart rule, decoded from DART_DEFINES
      for (final k in ['DART_DEFINES', 'CHOBO_STORE=true) store=1', 'CHOBO_BUNDLED_MODEL=true) bundled=1', 'CHOBO_BUNDLED_MODEL=false) bundled=0', r'bundled=$store']) {
        expect(s, contains(k));
      }
      // a store build fails clearly without either file, and on a size other than the pin
      expect(s, contains(r'error: Bundle model: $1 not set'));
      expect(s, contains(r'error: Bundle model: $1: missing $2'));
      expect(s, contains('expected \$4 (lib/app/model_files.dart)'));
      expect(s, contains('pin kModelBytes'));
      expect(s, contains('pin kAdapterBytes'));
      for (final bad in ['curl', 'wget', 'http']) {
        expect(s.contains(bad), isFalse, reason: bad);
      }
    });
  });

  group('tools/ios/build-store.sh', skip: heldBack(['tools/ios/build-store.sh']), () {
    final s = readIfPresent('tools/ios/build-store.sh');
    test('requires both files; never fetches or searches for them', () {
      expect(s, contains('for v in CHOBO_MODEL_GGUF CHOBO_MODEL_ADAPTER; do'));
      expect(s, contains(r'is not set (the path of the file to ship)" >&2; exit 2;'));
      expect(s, contains('export CHOBO_STORE_BUILD=YES CHOBO_MODEL_GGUF CHOBO_MODEL_ADAPTER'));
      for (final bad in [RegExp(r'\bcurl\b'), RegExp(r'\bwget\b'), RegExp('https?:'), RegExp(r'\bfind\s+[~/$]HOME'), RegExp(r'find \.\s')]) {
        expect(bad.hasMatch(s), isFalse, reason: bad.pattern);
      }
    });

    test('the pins come from model_files.dart (the same pattern as the phase), and refuse an unpinned add-on', () {
      const sed = r'''pin() { sed -n "s/^const \(String? \)\{0,1\}$1 = '\{0,1\}\([0-9a-f]*\)'\{0,1\};.*/\2/p" "$PINS"; }''';
      expect(s, contains(sed));
      expect(phaseScript(pbx(), 'Bundle model'), contains(sed.replaceFirst(r'"$PINS"', r'"$pins"')));
      final src = File('lib/app/model_files.dart').readAsStringSync();
      expect(pin(src, 'kModelBytes'), '$kModelBytes');
      expect(pin(src, 'kModelSha256'), kModelSha256);
      expect(pin(src, 'kAdapterBytes'), '$kAdapterBytes');
      expect(pin(src, 'kAdapterSha256'), kAdapterSha256);
      expect(s, contains(r'[ -n "${!v}" ] || { echo "FAILED: no pin for $v in $PINS'));
    });

    test('size first, then sha256, before the build and inside the built app', () {
      expect(s, contains('check_file model "\$CHOBO_MODEL_GGUF" "\$MODEL_BYTES" "\$MODEL_SHA"'));
      expect(s, contains('check_file add-on "\$CHOBO_MODEL_ADAPTER" "\$ADAPTER_BYTES" "\$ADAPTER_SHA"'));
      expect(s, contains('check_file "shipped model" "\$APP/models/$modelFileName"'));
      expect(s, contains('check_file "shipped add-on" "\$APP/models/$adapterFileName"'));
      expect(s.indexOf('check_file model'), lessThan(s.indexOf('flutter --suppress-analytics build')));
      expect(s.indexOf('check_file "shipped model"'), greaterThan(s.indexOf('flutter --suppress-analytics build')));
      expect(s, contains('shasum -a 256'));
    });

    test("Apple's limits: total <= 3.9e9 bytes, every Mach-O <= 500e6 bytes; codesign --verify when signed", () {
      expect(s, contains('MAX_APP_BYTES=3900000000'));
      expect(s, contains('MAX_MACHO_BYTES=500000000'));
      expect(s, contains(r'[ "$TOTAL" -le "$MAX_APP_BYTES" ] || {'));
      expect(s, contains(r'if [ "$n" -gt "$MAX_MACHO_BYTES" ]'));
      expect(s, contains("grep -q 'Mach-O'"));
      expect(s, contains('codesign --verify --deep --strict'));
    });
  });

  group('iOS 18.0 and iPhone only (owner approval and coordinator ruling 2026-12-13)', () {
    test('every Runner configuration: IPHONEOS_DEPLOYMENT_TARGET = 18.0, TARGETED_DEVICE_FAMILY = 1', () {
      final p = pbx();
      // the project-level Debug / Release / Profile settings carry both (the Runner target inherits them; no target
      // configuration overrides either)
      expect(RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = ').allMatches(p), hasLength(3));
      expect(RegExp(r'TARGETED_DEVICE_FAMILY = ').allMatches(p), hasLength(3));
      for (final c in runnerConfigs(p)) {
        expect(c.contains('TARGETED_DEVICE_FAMILY') || c.contains('IPHONEOS_DEPLOYMENT_TARGET'), isFalse);
      }
      final targets = RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);').allMatches(p).map((m) => m[1]).toSet();
      expect(targets, {'18.0'});
      expect(RegExp(r'TARGETED_DEVICE_FAMILY = "?([0-9,]+)"?;').allMatches(p).map((m) => m[1]).toSet(), {'1'});
    });

    test('Podfile and AppFrameworkInfo.plist agree (absent, or 18.0); the release checklist expects 18.0 and iPhone only', () {
      for (final dir in [overlay, 'ios']) {
        final pod = File('$dir/Podfile');
        if (pod.existsSync()) expect(RegExp(r"^\s*platform :ios, '18\.0'", multiLine: true).hasMatch(pod.readAsStringSync()), isTrue, reason: pod.path);
        final fw = File('$dir/Flutter/AppFrameworkInfo.plist');
        if (fw.existsSync()) {
          final m = RegExp(r'<key>MinimumOSVersion</key>\s*<string>([^<]*)</string>').firstMatch(fw.readAsStringSync());
          if (m != null) expect(m[1], '18.0', reason: fw.path);
        }
      }
      final check = readIfPresent('docs/release-checklist.md');
      if (check.isEmpty) return; // the release checklist is a private working note (not in the public repository)
      expect(check, contains('IPHONEOS_DEPLOYMENT_TARGET = 18.0'));
      expect(check, contains('TARGETED_DEVICE_FAMILY = 1'));
      expect(check, contains('tools/ios/build-store.sh'));
    });
  });

  group('test hooks and the shipped add-on', () {
    test('CHOBO_TEST_PHYS_MEM is ignored in release (store archives), honoured only in debug / profile', () {
      expect(testPhysicalMemory(release: true, value: 3000000000), isNull);
      expect(testPhysicalMemory(release: false, value: 3000000000), 3000000000);
      expect(testPhysicalMemory(release: false, value: 0), isNull); // not set
      final src = File('lib/app/model_files.dart').readAsStringSync();
      expect(src, contains('int? testPhysicalMemory({bool release = kReleaseMode, int value = kTestPhysMem}) => release || value <= 0 ? null : value;'));
      // the only reader of the hook is the model gate, through testPhysicalMemory() with the defaults
      final uses = [
        for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
          for (final l in f.readAsLinesSync())
            if (l.contains("'CHOBO_TEST_PHYS_MEM'") || l.contains('kTestPhysMem') || l.contains('testPhysicalMemory(')) '${f.uri.pathSegments.last}: ${l.trim()}'
      ];
      expect(uses.where((u) => !u.startsWith('model_files.dart')), [
        'app_model.dart: final fake = testPhysicalMemory(); // CHOBO_TEST_PHYS_MEM, debug / profile only (simulator journeys)',
      ]);
    });

    test('the shipped add-on is v3b-clean-1: push-model.sh --adapter defaults to it, build-store.sh names it, the pin is set', () {
      expect(kAdapterSha256, 'b88829b401c2d75c61ae1399fef7bc83f1987778d9d2ed24c80f947503dc55c1');
      final push = File('tools/push-model.sh').readAsStringSync();
      expect(RegExp(r'^DEFAULT_ADAPTER=\$CHOBO_ROOT/models/adapters/v3b-clean-1-lora-f16\.gguf\b', multiLine: true).hasMatch(push), isTrue);
      expect(push.contains('noisy'), isFalse);
      expect(File('tools/ios/build-store.sh').readAsStringSync(), contains('models/adapters/v3b-clean-1-lora-f16.gguf'));
      expect(File('lib/app/model_files.dart').readAsStringSync(), contains('v3b-clean-1-lora-f16.gguf'));
    }, skip: heldBack(['tools/push-model.sh', 'tools/ios/build-store.sh']));
  });
}
