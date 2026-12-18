// Owner rule: the user never sees raw exception text. Every failure reaches the screen through
// lib/app/plain_error.dart (plainReason / plainFailure) or failText (lib/app/storage_full.dart); the raw
// text goes to the debug log or the scan's meta.json only.
//
// This test greps lib/ for the ways raw error text has reached widgets before, so a new one fails here:
// an exception interpolated into a localized message or a Text, its toString() or `.detail` passed to a
// message, a core answer's `['error']` shown, a widget's error field set from the raw text. A line that
// is truly not user-visible may carry the marker `// raw-ok: <why>`.
import 'dart:io';

import 'package:chobomaru/app/plain_error.dart';
import 'package:chobomaru/app/storage_full.dart';
import 'package:chobomaru/core/json_read.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Locale;

const _err = r"(?:e|e2|err|error|_error|ex|exception)";

/// (name, pattern, where: null = all of lib/, else a path prefix list)
final _rules = <(String, RegExp, List<String>?)>[
  ('raw error in a localized message', RegExp(r"\bl\d?\.\w+\(\s*'\$\{?" + _err + r"\b"), null),
  ('raw error in a Text', RegExp(r"\bText\(\s*'\$\{?" + _err + r"\b"), null),
  ('toString() of an error on screen', RegExp(r"\b(?:Text|l\d?\.\w+|_snack|SnackBar)\([^;]*\b" + _err + r"\.toString\(\)"), null),
  ('an exception .detail in a message', RegExp(r"\bl\d?\.\w+\([^;]*\b(?:e|e2|err|r)\.detail\b"), null),
  ("a core answer's ['error'] on screen", RegExp(r"\b(?:Text|l\d?\.\w+|_snack)\([^;]*\[\s*'error'\s*\]"), null),
  ('raw error passed to a message builder', RegExp(r"\(\s*'\$\{?" + _err + r"\}?'\s*\)"), ['lib/screens/', 'lib/ui/']),
  ('a widget error field set from the raw text',
      RegExp(r"\b_?(?:error|message|note|problem|saveError|status)\s*=\s*(?:'\$\{?" + _err + r"\b|" + _err + r"\.toString\(\))"), ['lib/screens/', 'lib/ui/']),
  // the bare raw text as a value ('$err'), except as a JSON field ('decide_error': '$e' goes to final.json)
  ('the bare raw error text as a value', RegExp(r"(?<!'\w+'\s*:\s*)'\$\{?" + _err + r"\}?'"), ['lib/screens/', 'lib/ui/']),
];

List<String> scan(String path, String text) {
  final bad = <String>[];
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('//') || line.contains('// raw-ok')) continue;
    for (final (name, re, where) in _rules) {
      if (where != null && !where.any(path.startsWith)) continue;
      if (re.hasMatch(line)) bad.add('$path:${i + 1}: $name: ${line.trim()}');
    }
  }
  return bad;
}

void main() {
  test('no raw error text reaches a widget (lib/)', () {
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final p = f.path.replaceAll('\\', '/');
      if (!p.endsWith('.dart') || p.startsWith('lib/l10n/')) continue;
      bad.addAll(scan(p, f.readAsStringSync()));
    }
    expect(bad, isEmpty, reason: 'use plainReason / plainFailure / failText (lib/app/plain_error.dart); log the raw text with logRaw');
  });

  test('the rules catch the known shapes (and leave the plain ones alone)', () {
    const shapes = [
      "Text(l.bookLoadFailed('\$_error'))",
      "_snack(l.scanModelFailed('\$e'));",
      "Text('\$e')",
      "Text(l.x(e.toString()))",
      "_snack(l.settingsLoadFailed(e.detail));",
      "Text(res['error'])",
      "      _saveError = '\$e';",
      "    final m = generic('\$e');",
      "await _tell(t, isStorageFull(err) ? l.shellStorageFull : '\$err');",
    ];
    for (final s in shapes) {
      expect(scan('lib/screens/x.dart', s), isNotEmpty, reason: s);
    }
    for (final s in ["Text(l.bookLoadFailed(plainReason(l, _error)))", "debugPrint('POC error: \$e');", "_snack(failText(l, e, l.x));", "{...r, 'decide_error': '\$e'}"]) {
      expect(scan('lib/screens/x.dart', s), isEmpty, reason: s);
    }
  });

  test('plain words for every kind of failure, en and ja; never the raw text', () {
    const raw = 'chobo error 6: secret raw detail /var/mobile/x';
    for (final lang in ['en', 'ja']) {
      final l = lookupAppLocalizations(Locale(lang));
      for (final e in <Object>[StateError(raw), CoreAnswerError(raw), const FormatException(raw), FileSystemException(raw), raw, ArgumentError(raw)]) {
        for (final text in [plainReason(l, e), plainFailure(l, e), failText(l, e, l.bookActionFailed)]) {
          expect(text, isNot(contains('chobo error')), reason: '$lang $e');
          expect(text, isNot(contains('/var/')), reason: '$lang $e');
          expect(text, isNotEmpty);
        }
      }
      expect(plainFailure(l, CoreAnswerError('x')), l.errBookAnswer);
      expect(plainReason(l, StateError('database or disk is full')), l.errReasonStorage);
    }
  });
}
