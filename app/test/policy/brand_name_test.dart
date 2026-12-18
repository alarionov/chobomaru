// The product name has one source, lib/ui/brand.dart. No other file in lib/ (its string literals) and no
// l10n fragment spells it: not the new name (ちょうぼまる…, Chobomaru) and not the old one ("Chobo",
// "CHOBO", 帳簿 as the name). A sentence that names the app takes an `{app}` placeholder filled from
// Brand.nameOf. Internal ids stay as they are (bundle id, .chobo.zip, folders, keys, Dart names, log tags,
// core symbols, channels, build flags): they are listed below and are not the product name.
// Also: the iOS home-screen label (CFBundleDisplayName) is Brand.homeLabel.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/ui/brand.dart';
import 'package:flutter_test/flutter_test.dart';

/// Internal ids that contain "chobo" (any case) and are never shown as the product name.
final _internalIds = <RegExp>[
  RegExp(r'\bchobo[_\-/][\w\-/.$]*'), // core symbols (chobo_open), channels (chobo/ocr), folders (chobo-scans), isolates, formats
  RegExp(r'\.chobo\.(zip|enc)\b'), // file extensions (exports still import)
  RegExp(r'\blibchobo\.so\b'),
  RegExp(r'\bCHOBO[_\-][\w\-]*'), // build flags (CHOBO_STORE), the flow-only container magic
  RegExp(r'\bCHOBOENC\b'), // the container magic
  RegExp(r'^chobo error '), // ChoboError.toString (a log text, never shown: no_raw_error_text_test)
  RegExp(r'\bai\.kmgn\.chobomaru(\.[\w]+)*'), // the bundle id family: the App Store product id (subscription_store.dart)
  RegExp(r'https://chobomaru\.kmgn\.ai'), // the app's own site domain (Terms and Privacy links), a URL, not the name
  RegExp(r'\bchobomaru-book-[\w\-${}.]*'), // export file-name stem (book_exchange.dart, 2026-12-13 rename), a file name
];

/// Product-name spellings that may still appear in lib/, each with the reason. Remove once fixed.
/// Empty since brand phase 2 (the licence page's name now comes from Brand).
const _allowedLiterals = <String, List<String>>{};

/// 帳簿 as an ordinary word ("the book"), not the product name.
const _ordinaryWordKeys = {'bookNoBook', 'bookNoBookHint', 'bookLoadFailed', 'bookChangedInBook'};

final _name = RegExp(r'chobo|ちょうぼまる|帳簿', caseSensitive: false);

/// The string literals of Dart [src] (comments skipped; interpolations kept as text).
List<String> literals(String src) {
  final out = <String>[];
  var i = 0;
  while (i < src.length) {
    final c = src[i];
    if (src.startsWith('//', i)) {
      final e = src.indexOf('\n', i);
      i = e < 0 ? src.length : e;
    } else if (src.startsWith('/*', i)) {
      final e = src.indexOf('*/', i + 2);
      i = e < 0 ? src.length : e + 2;
    } else if (c == "'" || c == '"') {
      final raw = i > 0 && src[i - 1] == 'r';
      final q = src.startsWith(c * 3, i) ? c * 3 : c;
      var j = i + q.length;
      final b = StringBuffer();
      while (j < src.length && !src.startsWith(q, j)) {
        if (!raw && src[j] == r'\' && j + 1 < src.length) {
          b.write(src.substring(j, j + 2));
          j += 2;
          continue;
        }
        if (q.length == 1 && src[j] == '\n') break;
        b.write(src[j]);
        j++;
      }
      out.add(b.toString());
      i = j + q.length;
    } else {
      i++;
    }
  }
  return out;
}

/// [text] with the internal ids removed; what is left must not spell the name.
String withoutIds(String text) => _internalIds.fold(text, (s, r) => s.replaceAll(r, ' '));

void main() {
  test('the literal scanner: comments skipped, ids removed', () {
    expect(literals("// 'Chobo'\nfinal a = 'x Chobo'; /* \"no\" */ final b = \"it's\";"), ['x Chobo', "it's"]);
    expect(withoutIds('chobo_open chobo/ocr .chobo.zip CHOBO_STORE CHOBOENC').contains(_name), isFalse);
    expect(withoutIds('Chobo reads it').contains(_name), isTrue);
    expect(withoutIds('Choboで読み込み').contains(_name), isTrue);
  });

  test('no Dart file in lib/ but brand.dart spells the product name in a string', () {
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll(r'\', '/');
      if (path == 'lib/ui/brand.dart' || path.startsWith('lib/l10n/')) continue; // generated l10n: from the fragments, checked below
      for (final s in literals(f.readAsStringSync())) {
        if (!withoutIds(s).contains(_name)) continue;
        if (_allowedLiterals[path]?.contains(s) ?? false) continue;
        found.add('$path: "$s"');
      }
    }
    expect(found, isEmpty, reason: 'use Brand (lib/ui/brand.dart) for the product name');
  });

  test('the allow-list is not stale', () {
    for (final MapEntry(key: path, value: allowed) in _allowedLiterals.entries) {
      final ls = literals(File(path).readAsStringSync());
      for (final s in allowed) {
        expect(ls, contains(s), reason: '$path no longer spells "$s": drop it from _allowedLiterals');
      }
    }
  });

  test('no l10n fragment (or merged .arb) spells the product name; sentences take {app}', () {
    final found = <String>[];
    final arbs = [
      ...Directory('lib/l10n/fragments').listSync().whereType<File>(),
      File('lib/l10n/app_en.arb'),
      File('lib/l10n/app_ja.arb'),
    ].where((f) => f.path.endsWith('.arb'));
    for (final f in arbs) {
      final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in m.entries) {
        if (key.startsWith('@') || value is! String) continue;
        final rest = _ordinaryWordKeys.contains(key) ? value.replaceAll('帳簿', '') : value;
        if (withoutIds(rest).contains(_name) || rest.contains('Chobomaru')) found.add('${f.path}: $key = $value');
      }
    }
    expect(found, isEmpty, reason: 'name the app with an {app} placeholder and Brand.nameOf(context)');
  });

  test('the Brand names themselves are what the policy looks for', () {
    for (final n in [Brand.productName, Brand.displayNameEn, Brand.homeLabel]) {
      expect(withoutIds(n).contains(_name), isTrue, reason: n);
    }
  });

  test('iOS: CFBundleDisplayName is Brand.homeLabel; the bundle id is unchanged', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    String value(String key) => RegExp('<key>$key</key>\\s*<string>([^<]*)</string>').firstMatch(plist)![1]!;
    expect(value('CFBundleDisplayName'), Brand.homeLabel);
    expect(value('CFBundleIdentifier'), r'$(PRODUCT_BUNDLE_IDENTIFIER)');
    // no InfoPlist.strings localizes it differently
    final strings = Directory('ios/Runner').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('InfoPlist.strings'));
    for (final s in strings) {
      expect(s.readAsStringSync().contains('CFBundleDisplayName') ? s.readAsStringSync().contains(Brand.homeLabel) : true, isTrue, reason: s.path);
    }
  });

  // App Review release candidate: no development wording in any string a user or reviewer can read (every l10n
  // fragment, en and ja) or in the bundled assets' text files. Developer-only screens use their own "Developer"
  // strings and are absent from the store build (build_flags.dart developerUi).
  test('no development wording (poc, debug, probe, TODO) in user strings or bundled text assets', () {
    final dev = RegExp(r'\bpoc\b|chobo_poc|debug|probe|\bTODO\b|FIXME|デバッグ|テスト用', caseSensitive: false);
    final found = <String>[];
    for (final f in Directory('lib/l10n/fragments').listSync().whereType<File>().where((f) => f.path.endsWith('.arb'))) {
      final m = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in m.entries) {
        if (key.startsWith('@') || value is! String) continue;
        if (dev.hasMatch(value)) found.add('${f.path}: $key = $value');
      }
    }
    for (final f in Directory('assets').listSync(recursive: true).whereType<File>()) {
      if (!RegExp(r'\.(txt|md|json|html)$').hasMatch(f.path)) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (RegExp(r'\bpoc\b|chobo_poc|\bTODO\b|FIXME', caseSensitive: false).hasMatch(lines[i])) found.add('${f.path}:${i + 1}');
      }
    }
    expect(found, isEmpty);
  });
}
