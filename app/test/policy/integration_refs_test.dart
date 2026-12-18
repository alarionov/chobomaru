// The simulator journeys (integration_test/) only look for what the app still has: every widget key they find,
// tap or test for exists in lib/ (a literal key, or a key built from a prefix such as 'item_cat_$n'), and every
// English UI text they look for is still one of the app's strings (lib/l10n/app_en.arb / app_ja.arb, numbers and
// placeholders aside) or a literal in lib/. Static check: a journey that waits on a removed key or wording would
// only fail on the Mac, hours later (pass15: the held-duplicate question, "Already in the book", dup_drop).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _lib() => [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !f.path.replaceAll(r'\', '/').contains('lib/l10n/')) f.readAsStringSync()
    ].join('\n');

/// The app's strings, cut at placeholders ({name}) and plural / select syntax, with digits taken out.
List<String> _strings() {
  final out = <String>[];
  for (final lang in ['en', 'ja']) {
    final j = jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync()) as Map<String, dynamic>;
    for (final MapEntry(:key, :value) in j.entries) {
      if (key.startsWith('@') || value is! String) continue;
      out.addAll(value.split(RegExp(r'[{}]|\b(?:plural|select|one|other|zero|=\d+),')).map(_noDigits).where((s) => s.trim().isNotEmpty));
    }
  }
  return out;
}

String _noDigits(String s) => s.replaceAll(RegExp(r'[0-9,]'), '');

final _keyUse = RegExp(r"""(?<![A-Za-z_])(?:ValueKey(?:<String>)?\(|Key\(|tapKey\(\s*t\s*,|has\(|hasKey\(|textOf\(\s*t\s*,|fieldText\(\s*t\s*,|settingsShow\(\s*t\s*,|enabled\()\s*'([^']+)'""");
final _textUse = RegExp(r"""(?:hasText\(|find\.text\(|find\.textContaining\(|\.contains\()\s*'([^'$]+)'""");

void main() {
  final lib = _lib();
  final literals = {for (final m in RegExp(r"""['"]([A-Za-z0-9_\-]+)['"]""").allMatches(lib)) m[1]!};
  // keys built at run time: any string literal of lib/ that starts a key and interpolates the rest ('item_name_$n')
  // (at least 4 characters, so a short literal never stands for every key)
  final prefixes = {for (final m in RegExp(r"""'([A-Za-z][A-Za-z0-9_\-]{3,})\$""").allMatches(lib)) m[1]!};
  final journeys = [
    for (final f in Directory('integration_test').listSync().whereType<File>())
      if (f.path.endsWith('.dart')) (f.path.replaceAll(r'\', '/'), f.readAsStringSync())
  ];

  test('every key a journey uses exists in lib/', () {
    final missing = <String>[];
    for (final (path, src) in journeys) {
      for (final m in _keyUse.allMatches(src)) {
        final k = m[1]!, head = k.split(r'$').first;
        if (head.isEmpty || head.contains(' ')) continue; // a whole interpolated key, or not a key
        final ok = k.contains(r'$')
            ? literals.any((x) => x.startsWith(head)) || prefixes.any((p) => p.startsWith(head) || head.startsWith(p))
            : literals.contains(k) || prefixes.any((p) => k.startsWith(p));
        if (!ok) missing.add('$path: $k');
      }
    }
    expect(missing.toSet(), isEmpty, reason: 'keys the app no longer has');
  });

  test('every English UI text a journey looks for is still the app\'s', () {
    final strings = _strings();
    final missing = <String>[];
    for (final (path, src) in journeys) {
      for (final m in _textUse.allMatches(src)) {
        final s = m[1]!;
        // data (shop names, amounts in yen, the host protocol, tool calls) is not UI text
        if (!RegExp('[A-Za-z]{3}').hasMatch(s) || RegExp(r'[=(_/]').hasMatch(s)) continue;
        final bare = _noDigits(s);
        if (lib.contains(s) || strings.any((v) => v.contains(bare))) continue;
        missing.add('$path: "$s"');
      }
    }
    expect(missing.toSet(), isEmpty, reason: 'texts the app no longer shows');
  });
}
