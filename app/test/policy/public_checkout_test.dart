// Public checkout policy: what the public repository may contain. Runs only in the public repository layout
// (README.md, THIRD_PARTY_NOTICES.md and core/ next to app/); the private build trees skip it.
// The files checked are the ones that would be published: `git ls-files --cached --others --exclude-standard` when
// the checkout has git, else every file except the build output and the local-only files .gitignore keeps out
// (a copy without .git, as in the clean-checkout check).
// Fails on: absolute machine paths, LAN addresses and local host names, e-mail addresses other than the support
// address and GitHub no-reply addresses (and reserved example domains in test data), key or credential-looking
// material, Apple team ids, names a maintainer supplies as hashes at run time ([_internalHashes]), model weights and
// signing files, the chat hold-out and gate files, real-receipt material, references to repository files that do
// not exist (outside the reviewed list public_refs_allowlist.txt), and external links in the readmes other than
// the App Store page, the website and the published model files.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _self = 'app/test/policy/public_checkout_test.dart';
const _allowlistPath = 'app/test/policy/public_refs_allowlist.txt';

bool get _isPublicLayout =>
    File('../README.md').existsSync() && File('../THIRD_PARTY_NOTICES.md').existsSync() && File('../core/CMakeLists.txt').existsSync();

/// Build output and local-only files (the .gitignore entries that matter when there is no git to ask).
final _localOnly = RegExp(r'(^|/)(build|out|\.dart_tool|\.gradle|\.kotlin|\.idea|Pods|DerivedData|xcuserdata|\.symlinks|ephemeral|'
    r'__pycache__|\.pytest_cache|\.swiftpm|\.build|Frameworks|signing|\.git)/|'
    r'(^|/)(\.DS_Store|local\.properties|\.flutter-plugins-dependencies|Generated\.xcconfig|flutter_export_environment\.sh|'
    r'team\.xcconfig|GeneratedPluginRegistrant\.[hm]|[^/]*\.iml)$|\.(a|so|xcframework|framework|ipa|apk|aab|xcarchive)(/|$)');

List<String>? _files;

/// Repository-relative paths ('/') of the files that would be published.
List<String> publishedFiles() {
  if (_files != null) return _files!;
  if (Directory('../.git').existsSync()) {
    try {
      final r = Process.runSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard'], workingDirectory: '..');
      if (r.exitCode == 0) {
        return _files = [
          for (final p in (r.stdout as String).split('\x00'))
            if (p.isNotEmpty && File('../$p').existsSync()) p
        ]..sort();
      }
    } on ProcessException {
      // no git on PATH: walk the tree instead
    }
  }
  final out = <String>[];
  for (final e in Directory('..').listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final rel = e.path.replaceAll(r'\', '/').replaceFirst(RegExp(r'^\.\./'), '');
    if (!_localOnly.hasMatch(rel)) out.add(rel);
  }
  return _files = out..sort();
}

final _binary = RegExp(r'\.(png|jpe?g|gif|webp|ico|heic|otf|ttf|jar|sqlite|db|pdf|zip|gz|xz|tgz|a|so|dylib|gguf|onnx|bin)$', caseSensitive: false);

/// The text of each published text file (binary files and files with a NUL byte are left out).
Map<String, String>? _texts;
Map<String, String> textFiles() {
  if (_texts != null) return _texts!;
  final out = _texts = <String, String>{};
  for (final p in publishedFiles()) {
    if (_binary.hasMatch(p)) continue;
    final bytes = File('../$p').readAsBytesSync();
    if (bytes.take(8192).contains(0)) continue;
    out[p] = utf8.decode(bytes, allowMalformed: true);
  }
  return out;
}

/// `path:line: match` for every match of [re] in the text files (this test file excluded: it spells the patterns).
List<String> findAll(RegExp re, {bool Function(RegExpMatch m)? allow, Iterable<String>? only}) {
  final hits = <String>[];
  final texts = textFiles();
  for (final p in only ?? texts.keys) {
    final s = texts[p];
    if (s == null || p == _self) continue;
    for (final m in re.allMatches(s)) {
      if (allow != null && allow(m)) continue;
      final line = '\n'.allMatches(s.substring(0, m.start)).length + 1;
      hits.add('$p:$line: ${m[0]!.length > 80 ? m[0]!.substring(0, 80) : m[0]}');
    }
  }
  return hits;
}

// ---- rules (each also has a self-check below, so a broken pattern cannot pass silently)

final privatePath = RegExp(r'/Users/[A-Za-z]|/home/[a-z_]|/mnt/[a-z]/|\b[A-Za-z]:\\[A-Za-z]');
final lanAddress = RegExp(r'\b192\.168\.\d{1,3}\.\d{1,3}\b|\b10\.\d{1,3}\.\d{1,3}\.\d{1,3}\b|\b172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}\b|\b169\.254\.\d');
final localHost = RegExp(r'(?:https?://|ssh://|@|\bssh\s+(?:-\S+\s+)*)[A-Za-z0-9.-]+\.(?:local|lan|internal|home\.arpa|localdomain)\b');
final email = RegExp(r'[A-Za-z0-9._%+-]+@((?:[A-Za-z][A-Za-z0-9-]*\.)+[A-Za-z]{2,})\b');
const supportAddress = 'chobomaru@kmgn.ai';
final noReply = RegExp(r'^\d+\+[A-Za-z0-9-]+@users\.noreply\.github\.com$');
final exampleDomain = RegExp(r'(^|\.)example\.(com|org|net|co\.jp)$|\.(example|test|invalid)$');
final credential = RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:AKIA|ASIA)[0-9A-Z]{16}\b|\bgh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,}|'
    r'\bxox[abposr]-[A-Za-z0-9-]{10,}|\bsk-[A-Za-z0-9_-]{20,}|\bAIza[0-9A-Za-z_-]{35}\b|\bhf_[A-Za-z0-9]{30,}|AuthKey_[A-Z0-9]{10}\.p8|'
    r'''(?:password|passwd|secret|token|api[_-]?key|apiKey|apiIssuer)\s*[:=]\s*['"]([^'"\s]{12,})['"]''',
    caseSensitive: true);
final syntheticSecret = RegExp(r'synthetic|example|dummy|fake|test', caseSensitive: false);
final teamId = RegExp(r'(?:DEVELOPMENT_TEAM|DevelopmentTeam|TEAM_ID|teamID|TeamIdentifier|team-identifier)\W{0,30}?\b(?!X{10}\b)[A-Z0-9]{10}\b');
final realReceiptMarker = RegExp(r'\bjw-\d{3,}-[0-9a-f]{8}\b|chobo-real');

/// sha256 (lower-case token) of names a maintainer wants kept out (machine names and the like). None are stored
/// here: short names can be guessed from their hashes. A maintainer passes them at run time, comma-separated, in
/// the environment variable CHOBO_INTERNAL_HASHES; without it this check has nothing to compare and passes.
final _internalHashes = (Platform.environment['CHOBO_INTERNAL_HASHES'] ?? '')
    .split(',').map((h) => h.trim().toLowerCase()).where((h) => h.isNotEmpty).toSet();

/// Files that must never be published: model weights, signing material, local secrets, hold-out and gate case
/// files, real books and receipt-photo exports. (A book file is allowed only as a test fixture whose folder has a
/// meta.json saying it holds invented data: see the real-receipt test.)
final forbiddenFile = RegExp(
    r'\.(gguf|onnx|safetensors|pt|ckpt|p12|p8|pem|key|cer|mobileprovision|provisionprofile|keystore|jks|keychain|keychain-db|sqlite|db|heic|dng)$|'
    r'(^|/)\.env(\.|$)|(^|/)(team\.xcconfig|\.netrc|id_rsa|id_ed25519|GoogleService-Info\.plist|model_raw\.txt|original\.(jpe?g|png|heic))$|'
    r'hold-?out|gate_manifest|golden[-_]set|(^|/)tests/cases/.*gate|(^|/)tools/llm/',
    caseSensitive: false);

/// Repository paths named in text (relative to the root, app/, core/ or the file's folder).
final pathRef = RegExp(r'(?<![\w./$:@-])((?:app|core|tools|tool|docs|lib|test|integration_test|ios|ios-ocr|ios-ocr-src|src|cmake|data|scripts|bindings|tests|attic)/[\w./-]*[\w-])');

/// References to what a build makes or a builder adds locally (git-ignored): never in the tree, never missing.
final generatedRef = RegExp(r'(^|/)(out|build|\.dart_tool|DerivedData|Frameworks|iphoneos|iphonesimulator)(/|$)|'
    r'\.(a|gguf|onnx|xcframework)$|(^|/)(team\.xcconfig|Generated\.xcconfig)$');

/// The readmes and notices: strict (no allowlisted missing references, the only external links are [allowedLinks]).
const readmes = ['README.md', 'app/README.md', 'THIRD_PARTY_NOTICES.md', 'NOTICE'];
const allowedLinks = {
  'https://apps.apple.com/jp/app/id6846636865',
  'https://chobomaru.kmgn.ai',
  // the published model files (Hugging Face)
  'https://huggingface.co/alarionov/chobomaru-gemma-4-e2b-it-q4km-gguf',
  'https://huggingface.co/alarionov/chobomaru-gemma-4-e2b-it-w5-gguf',
  'https://huggingface.co/alarionov/chobomaru-receipt-lora',
  'https://huggingface.co/alarionov/chobomaru-ppocr-onnx',
};

/// `referenced path -> files naming it` for repository paths that do not exist in the published tree.
Map<String, Set<String>> missingRefs() {
  final files = publishedFiles().toSet();
  final dirs = <String>{};
  for (final f in files) {
    var p = f;
    while (p.contains('/')) {
      p = p.substring(0, p.lastIndexOf('/'));
      dirs.add(p);
    }
  }
  bool exists(String p) => files.contains(p) || dirs.contains(p);
  final out = <String, Set<String>>{};
  textFiles().forEach((f, s) {
    if (f == _self || f == _allowlistPath) return;
    final dir = f.contains('/') ? f.substring(0, f.lastIndexOf('/')) : '';
    for (final m in pathRef.allMatches(s)) {
      final r = m[1]!.replaceFirst(RegExp(r'[.]+$'), '');
      if (r.contains('*') || generatedRef.hasMatch(r)) continue;
      // app/ and core/ were separate trees: a path may be relative to either, or to the file's own folder
      if (exists(r) || exists('app/$r') || exists('core/$r') || (dir.isNotEmpty && exists('$dir/$r'))) continue;
      (out[r] ??= {}).add(f);
    }
  });
  return out;
}

/// The reviewed list: one referenced path per line, then `#` and why it is not in the public tree.
Map<String, String> allowlist() => {
      for (final l in File('../$_allowlistPath').readAsLinesSync())
        if (l.trim().isNotEmpty && !l.trimLeft().startsWith('#')) l.split('#').first.trim(): l.contains('#') ? l.substring(l.indexOf('#') + 1).trim() : ''
    };

void main() {
  final skip = _isPublicLayout ? null : 'not the public repository layout (no README.md / THIRD_PARTY_NOTICES.md / core/ next to app/)';

  group('public checkout', skip: skip, () {
    test('the file list is the published tree', () {
      final files = publishedFiles();
      expect(files, contains('app/pubspec.yaml'));
      expect(files, contains('core/CMakeLists.txt'));
      expect(files, contains(_self));
      expect(files.where((f) => f.startsWith('app/build/') || f.contains('/.dart_tool/')), isEmpty);
    });

    test('no absolute machine paths (/Users/…, /home/…, /mnt/<drive>/…, <drive>:\\…)', () {
      expect(findAll(privatePath), isEmpty);
    });

    test('no LAN addresses and no local host names', () {
      expect(findAll(lanAddress), isEmpty);
      expect(findAll(localHost), isEmpty);
    });

    test('no e-mail address but the support address and GitHub no-reply addresses (test data: reserved example domains)', () {
      expect(findAll(email, allow: (m) => m[0] == supportAddress || noReply.hasMatch(m[0]!) || exampleDomain.hasMatch(m[1]!.toLowerCase())), isEmpty);
    });

    test('no key or credential-looking material (synthetic test passwords excepted)', () {
      expect(findAll(credential, allow: (m) => m[1] != null && syntheticSecret.hasMatch(m[1]!)), isEmpty);
    });

    test('no Apple team id', () {
      expect(findAll(teamId), isEmpty);
    });

    test('no internal machine name, team id or key file name (checked by hash)', () {
      final token = RegExp(r'[A-Za-z0-9._-]{4,}');
      final hits = <String>[];
      final seen = <String, bool>{};
      bool internal(String part) => seen[part] ??= _internalHashes.contains(sha256.convert(utf8.encode(part)).toString());
      textFiles().forEach((p, s) {
        if (p == _self) return;
        for (final m in token.allMatches(s)) {
          final t = m[0]!.toLowerCase().replaceFirst(RegExp(r'[.-]+$'), '');
          for (final part in {t, ...t.split('.')}) {
            if (internal(part)) hits.add('$p: ${m[0]}');
          }
        }
      });
      for (final p in publishedFiles()) {
        for (final seg in p.toLowerCase().split(RegExp(r'[/.]'))) {
          if (_internalHashes.contains(sha256.convert(utf8.encode(seg)).toString())) hits.add('path $p');
        }
      }
      expect(hits, isEmpty);
    });

    test('no model weights, signing files, local secrets, real books, hold-out or gate case files', () {
      final files = publishedFiles().toSet();
      bool inventedFixture(String p) {
        if (!p.endsWith('.sqlite') || !p.contains('/test/fixtures/')) return false;
        final meta = '${p.substring(0, p.lastIndexOf('/'))}/meta.json';
        return files.contains(meta) && File('../$meta').readAsStringSync().contains('invented data');
      }
      expect([for (final p in files) if (forbiddenFile.hasMatch(p) && !inventedFixture(p)) p], isEmpty);
    });

    test('.gitignore keeps signing material, local settings and model files out', () {
      final ignore = File('../.gitignore').readAsLinesSync().map((l) => l.trim()).toSet();
      for (final e in ['signing/', 'team.xcconfig', '*.p12', '*.p8', '*.mobileprovision', '.env', '*.gguf', '*.onnx', '*.safetensors', 'Generated.xcconfig']) {
        expect(ignore, contains(e));
      }
    });

    test('no real-receipt material: photos only in folders with a manifest, no camera EXIF, no real-receipt ids', () {
      final bad = <String>[];
      final files = publishedFiles().toSet();
      for (final p in files.where((p) => RegExp(r'\.jpe?g$', caseSensitive: false).hasMatch(p))) {
        final dir = p.substring(0, p.lastIndexOf('/'));
        if (!files.contains('$dir/manifest.json') && !files.contains('$dir/PROVENANCE.json')) bad.add('$p: no manifest.json / PROVENANCE.json next to it');
        final head = latin1.decode(File('../$p').readAsBytesSync().take(65536).toList());
        for (final maker in ['iPhone', 'Apple\x00', 'Canon', 'NIKON', 'SAMSUNG', 'Google\x00', 'Pixel ']) {
          if (head.contains(maker)) bad.add('$p: camera EXIF ($maker)');
        }
      }
      bad.addAll(findAll(realReceiptMarker));
      expect(bad, isEmpty);
    });

    test('every repository path named in the readmes exists; elsewhere only reviewed exceptions (allowlist)', () {
      final missing = missingRefs();
      final allowed = allowlist();
      final strict = [
        for (final e in missing.entries)
          for (final f in e.value)
            if (readmes.contains(f) || f.startsWith('core/scripts/') || f.startsWith('app/tool/ios/')) '${e.key} (in $f)'
      ];
      expect(strict, isEmpty, reason: 'the readmes and the public build scripts name only files that exist');
      final unreviewed = [for (final e in missing.entries) if (!allowed.containsKey(e.key)) '${e.key} (in ${e.value.join(', ')})'];
      expect(unreviewed, isEmpty, reason: 'a path that is not in the public tree: fix the reference or add it to $_allowlistPath with the reason');
      final stale = [for (final k in allowed.keys) if (!missing.containsKey(k)) k];
      expect(stale, isEmpty, reason: 'allowlist entries that are no longer needed (remove them)');
      expect([for (final e in allowed.entries) if (e.value.isEmpty) e.key], isEmpty, reason: 'every allowlist entry says why');
    });

    test('the readmes link only to the App Store page, the website and the published model files, and the top readme has them all', () {
      final url = RegExp(r'''https?://[^\s)\]>"'`]+''');
      final bad = <String>[];
      for (final f in readmes) {
        final file = File('../$f');
        if (!file.existsSync()) continue;
        for (final m in url.allMatches(file.readAsStringSync())) {
          final u = m[0]!.replaceFirst(RegExp(r'[.,;:]+$'), '').replaceFirst(RegExp(r'/$'), '');
          if (!allowedLinks.contains(u)) bad.add('$f: $u');
        }
      }
      expect(bad, isEmpty);
      final top = File('../README.md').readAsStringSync();
      for (final l in allowedLinks) {
        expect(top, contains(l));
      }
    });
  });

  group('the patterns catch what they should', () {
    test('paths, addresses, hosts, e-mail, credentials, team ids, markers', () {
      for (final s in ['/Users/someone/x', '/home/someone/x', '/mnt/c/projects', r'C:\Windows\Fonts']) {
        expect(privatePath.hasMatch(s), isTrue, reason: s);
      }
      expect(privatePath.hasMatch(r'$HOME/chobo-core'), isFalse);
      for (final s in ['192.168.1.20', '10.0.0.5', '172.20.1.1']) {
        expect(lanAddress.hasMatch(s), isTrue, reason: s);
      }
      expect(lanAddress.hasMatch('127.0.0.1'), isFalse);
      expect(localHost.hasMatch('ssh -i key user@mac.local'), isTrue);
      expect(localHost.hasMatch('fake.local.updateAll'), isFalse);
      expect(email.firstMatch('mail someone@company.co.jp now')?[0], 'someone@company.co.jp');
      expect(email.hasMatch('Icon-App-20x20@2x.png'), isFalse);
      expect(noReply.hasMatch('1101024+someone@users.noreply.github.com'), isTrue);
      expect(credential.hasMatch('-----BEGIN OPENSSH PRIVATE KEY-----'), isTrue);
      expect(credential.hasMatch('AKIAABCDEFGHIJKLMNOP'), isTrue);
      expect(credential.firstMatch("password: 'hunter2hunter2hunter2'")?[1], 'hunter2hunter2hunter2');
      expect(teamId.hasMatch('DEVELOPMENT_TEAM = AB12CD34EF'), isTrue);
      expect(teamId.hasMatch('DEVELOPMENT_TEAM = XXXXXXXXXX'), isFalse);
      expect(realReceiptMarker.hasMatch('jw-11113-68430176'), isTrue);
      for (final p in ['models/gemma.gguf', 'ios/Flutter/team.xcconfig', 'signing/dist.p12', 'core/tests/cases/llm/holdout/x.jsonl', 'book/book.sqlite', '.env']) {
        expect(forbiddenFile.hasMatch(p), isTrue, reason: p);
      }
      expect(forbiddenFile.hasMatch('core/tests/cases/llm/household_chat_v2.jsonl'), isFalse);
      expect(pathRef.firstMatch('see tools/ios/build-store.sh.')?[1], 'tools/ios/build-store.sh');
      expect(forbiddenFile.hasMatch('app/lib/screens/chat/chat_gate.dart'), isFalse, reason: 'the chat gate screen is app code');
      expect(forbiddenFile.hasMatch('core/tests/cases/llm/chat_gate_manifest.json'), isTrue);
      expect(pathRef.hasMatch("import 'package:integration_test/integration_test.dart';"), isFalse);
      expect(_localOnly.hasMatch('app/ios/Flutter/team.xcconfig'), isTrue);
      expect(_localOnly.hasMatch('app/lib/main.dart'), isFalse);
      expect(generatedRef.hasMatch('core/out/host-asan'), isTrue);
      expect(generatedRef.hasMatch('app/ios/native/iphonesimulator/libchobo_ios.a'), isTrue);
      expect(generatedRef.hasMatch('app/tools/ios/build-store.sh'), isFalse);
    });
  });
}
