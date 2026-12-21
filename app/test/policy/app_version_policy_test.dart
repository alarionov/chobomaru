// The version a user or reviewer sees (Settings > Licenses) and that exports record is the build's real version.
// 2026-12-14: the store RC still showed "0.1.0-poc" (app_model.dart appVersion); the l10n-only brand check missed it.
import 'dart:io';

import 'package:chobomaru/app/app_model.dart' show appVersion;
import 'package:flutter_test/flutter_test.dart';

import '../support/held_back.dart';

/// A single- or double-quoted Dart string literal on one line.
final _literal = RegExp("'(?:[^'\\\\]|\\\\.)*'|\"(?:[^\"\\\\]|\\\\.)*\"");

void main() {
  test('appVersion equals pubspec.yaml and has no poc/dev suffix', () {
    final pub = RegExp(r'^version:\s*([0-9.]+)\+', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
    expect(appVersion, pub);
    expect(appVersion, matches(RegExp(r'^\d+\.\d+\.\d+$')));
  });

  test('appVersion equals the upload script default', () {
    final up = RegExp(r'VERSION=\$\{VERSION:-([0-9.]+)\}').firstMatch(File('tools/ios/upload-testflight.sh').readAsStringSync())!.group(1);
    expect(appVersion, up);
  }, skip: heldBack(['tools/ios/upload-testflight.sh']));

  test('no Dart string literal in lib/ says poc, chobo_poc or a dev version a user could see', () {
    // Dart constants are user-visible too (versions, titles, fallback texts). Package paths are not literals. The
    // upper-case "POC ..." debugPrint log prefixes are log-only (never on screen; Mac scripts grep them) and stay.
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('${Platform.pathSeparator}l10n${Platform.pathSeparator}app_localizations'))) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trimLeft();
        if (l.startsWith('//') || l.startsWith('import ') || l.startsWith('export ')) continue;
        for (final m in _literal.allMatches(l)) {
          final lit = m.group(0)!;
          if (RegExp(r'(\bpoc\b|chobo_poc|-poc\b|\d+\.\d+\.\d+-(poc|dev|test)\b)').hasMatch(lit)) {
            hits.add('${f.path}:${i + 1}: $lit');
          }
        }
      }
    }
    expect(hits, isEmpty);
  });
}
