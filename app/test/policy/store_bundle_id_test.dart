// Store bundle id (owner decision 2026-12-13): the App Store app is `ai.kmgn.chobomaru`, permanent. The store
// variant is ONE switch: --dart-define=CHOBO_STORE=true for Dart plus CHOBO_STORE_BUILD=YES in the environment for
// Xcode (tools/ios/build-store.sh and tools/ios/install-device.sh set both). The iOS overlay
// (ios-ocr-src/ios, what the Mac builds) picks the id in Flutter/{Debug,Release}.xcconfig AFTER team.xcconfig,
// so a local team.xcconfig cannot override the store id; the Runner phase "Check store bundle id" fails a build
// whose define and id disagree. No Xcode on the PC: the xcconfig chain is resolved here by a small evaluator.
// Dev/test builds keep CHOBO_BUNDLE_ID (team.xcconfig), so the installed test app still upgrades in place.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/held_back.dart';

const storeId = 'ai.kmgn.chobomaru';
const keptTestApp = 'dev.chobo.poc.bc026d';
final overlay = iosSource;

/// Resolves an xcconfig chain like Xcode: later assignments win; `#include?` of a missing file is skipped;
/// `$(NAME)` expands innermost first (so `$(A_$(B))` works); unset names come from [env], else ''.
Map<String, String> loadXcconfig(String path, Map<String, String> extraFiles) {
  final out = <String, String>{};
  void load(String p) {
    final name = p.split('/').last;
    final text = extraFiles[name] ?? (File(p).existsSync() ? File(p).readAsStringSync() : null);
    if (text == null) return; // Generated.xcconfig / team.xcconfig exist only on the Mac
    for (final raw in text.split('\n')) {
      final line = raw.replaceFirst(RegExp(r'//.*$'), '').trim();
      final inc = RegExp(r'^#include\??\s+"([^"]+)"').firstMatch(line);
      if (inc != null) {
        load('${File(p).parent.path}/${inc[1]}');
        continue;
      }
      final m = RegExp(r'^([A-Za-z0-9_]+)\s*=\s*(.*)$').firstMatch(line);
      if (m != null) out[m[1]!] = m[2]!.trim();
    }
  }

  load(path);
  return out;
}

String expand(String value, Map<String, String> settings, Map<String, String> env) {
  final ref = RegExp(r'\$\(([A-Za-z0-9_]*)\)');
  var v = value;
  for (var i = 0; i < 50 && ref.hasMatch(v); i++) {
    v = v.replaceAllMapped(ref, (m) => settings[m[1]!] ?? env[m[1]!] ?? '');
  }
  return v;
}

/// The PRODUCT_BUNDLE_IDENTIFIER of every Runner build configuration (the ones with Runner/Info.plist).
List<String> runnerBundleSettings(String pbx) {
  final blocks = RegExp(r'buildSettings = \{(.*?)\n\t\t\t\};', dotAll: true).allMatches(pbx).map((m) => m[1]!);
  return [
    for (final b in blocks)
      if (b.contains('INFOPLIST_FILE = Runner/Info.plist'))
        RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = "?([^";]+)"?;').firstMatch(b)![1]!,
  ];
}

void main() {
  final pbx = File('$overlay/Runner.xcodeproj/project.pbxproj').readAsStringSync();
  // a team.xcconfig as tools/ios/install-device.sh writes it, plus a hostile line trying to win the store id
  const team = 'DEVELOPMENT_TEAM = XXXXXXXXXX\nCODE_SIGN_STYLE = Automatic\nCHOBO_BUNDLE_ID = $keptTestApp\n'
      'CHOBO_APP_BUNDLE_ID = dev.chobo.choboPoc\nCHOBO_STORE_BUNDLE_ID = dev.chobo.choboPoc\n';

  String resolve(String config, {required bool store, String? teamFile}) {
    final s = loadXcconfig('$overlay/Flutter/$config.xcconfig', {'Generated.xcconfig': '', 'team.xcconfig': ?teamFile});
    final ids = runnerBundleSettings(pbx).toSet();
    expect(ids, hasLength(1), reason: 'all Runner configurations use one bundle id setting');
    return expand(ids.single, s, store ? {'CHOBO_STORE_BUILD': 'YES'} : {});
  }

  test('the store variant resolves to exactly $storeId, whatever team.xcconfig says', () {
    for (final config in ['Release', 'Debug']) {
      for (final t in [null, team]) {
        final id = resolve(config, store: true, teamFile: t);
        expect(id, storeId, reason: '$config team=${t != null}');
        expect(id.toLowerCase().contains('poc'), isFalse);
        expect(id.contains('chobo.choboPoc'), isFalse);
      }
    }
  });

  test('dev and test builds keep their id (in-place upgrade of the installed test app)', () {
    for (final config in ['Release', 'Debug']) {
      expect(resolve(config, store: false), 'dev.chobo.choboPoc', reason: config);
      expect(resolve(config, store: false, teamFile: 'CHOBO_BUNDLE_ID = $keptTestApp\n'), keptTestApp, reason: config);
    }
  });

  test('the store switch is only the environment: no xcconfig defines CHOBO_STORE_BUILD', () {
    for (final f in Directory('$overlay/Flutter').listSync().whereType<File>().where((f) => f.path.endsWith('.xcconfig'))) {
      expect(RegExp(r'^\s*CHOBO_STORE_BUILD\s*=', multiLine: true).hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
    }
    // the selection comes after team.xcconfig in both chains
    for (final config in ['Release', 'Debug']) {
      final t = File('$overlay/Flutter/$config.xcconfig').readAsStringSync();
      expect(t.indexOf('#include? "team.xcconfig"'), greaterThanOrEqualTo(0), reason: config);
      expect(t.indexOf('CHOBO_APP_BUNDLE_ID ='), greaterThan(t.indexOf('#include? "team.xcconfig"')), reason: config);
      expect(t, contains('CHOBO_STORE_BUNDLE_ID = $storeId'));
    }
  });

  test('Runner: Info.plist takes the build setting; the guard phase runs first and checks the define', () {
    final plist = File('$overlay/Runner/Info.plist').readAsStringSync();
    expect(RegExp(r'<key>CFBundleIdentifier</key>\s*<string>\$\(PRODUCT_BUNDLE_IDENTIFIER\)</string>').hasMatch(plist), isTrue);
    final runner = RegExp(r'/\* Runner \*/ = \{\s*isa = PBXNativeTarget;.*?buildPhases = \(\s*([^)]*)\)', dotAll: true).firstMatch(pbx)![1]!;
    expect(runner.trim().split('\n').first, contains('Check store bundle id'));
    final phase = RegExp(r'/\* Check store bundle id \*/ = \{.*?shellScript = "((?:[^"\\]|\\.)*)";', dotAll: true).firstMatch(pbx)![1]!;
    expect(phase, contains('CHOBO_STORE=true'));
    expect(phase, contains('DART_DEFINES'));
    expect(phase, contains(r'$CHOBO_STORE_BUNDLE_ID'));
    expect(phase, contains('exit 1'));
  });

  test('build-store.sh: one switch sets both sides and checks the built id', () {
    final s = File('tools/ios/build-store.sh').readAsStringSync();
    expect(s, contains('STORE_BUNDLE_ID=$storeId'));
    expect(s, contains('export CHOBO_STORE_BUILD=YES'));
    expect(s, contains('--dart-define=CHOBO_STORE=true'));
    expect(s, contains('CFBundleIdentifier'));
    expect(s.toLowerCase().contains('poc'), isFalse, reason: 'no test id anywhere in the store script');
  }, skip: heldBack(['tools/ios/build-store.sh']));

  test('install-device.sh: store by default, never removes or replaces the kept test app', () {
    final s = File('tools/ios/install-device.sh').readAsStringSync();
    final code = s.split('\n').where((l) => !l.trimLeft().startsWith('#')).join('\n');
    expect(code, contains('STORE=\${STORE:-1}'));
    expect(code, contains('STORE_BUNDLE_ID=$storeId'));
    expect(code, contains('KEEP_TEST_APP=$keptTestApp'));
    expect(code, contains('--dart-define=CHOBO_STORE=true'));
    expect(code, contains('export CHOBO_STORE_BUILD=YES'));
    // nothing that removes an app or its data
    for (final bad in [RegExp(r'uninstall', caseSensitive: false), RegExp(r'simctl\s+(erase|delete)'), RegExp(r'devicectl\s+device\s+(uninstall|remove)'),
      RegExp(r'rm\s+-rf?\s+[^\n]*\.app\b')]) {
      expect(bad.hasMatch(code), isFalse, reason: bad.pattern);
    }
    // the only install verb targets the built app; replacing the kept test app needs an explicit opt-in
    expect(RegExp(r'devicectl device install app').allMatches(code), hasLength(1));
    expect(code, contains(r'[ "$BUNDLE" = "$KEEP_TEST_APP" ] && [ "${UPDATE_TEST_APP:-0}" != 1 ]'));
    // the store build never rewrites the test app's id file
    final storeBranch = code.substring(code.indexOf(r'if [ "$STORE" = 1 ]; then' '\n  [ -z "\$DEV_BUNDLE" ]'));
    final elseAt = storeBranch.indexOf('\nelse\n');
    expect(storeBranch.substring(0, elseAt).contains(r'> "$BID_FILE"'), isFalse);
    // the built id is checked before installing
    expect(code.indexOf('CFBundleIdentifier'), lessThan(code.indexOf('devicectl device install app')));
  }, skip: heldBack(['tools/ios/install-device.sh']));
}
