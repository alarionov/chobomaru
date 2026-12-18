// Policy (owner ruling 2026-12-13): every amount field groups its digits while typing (AmountFit.formatter,
// lib/ui/amount_field.dart). A source scan over lib/, so it works in every tree without pumping screens:
//   1. every `AmountFit(` call carries `AmountFit.formatter(` inside it (on the TextField it wraps);
//   2. every TextField / TextFormField that looks like an amount (a `¥` prefix, or a key with "amount" in it)
//      sits inside an `AmountFit(` call (the width rule) and so is covered by 1.
// Files that are known to fail and have a dated owner of the fix are listed in [_pending]; an entry that no longer
// fails makes the test fail too, so the list cannot go stale.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// PENDING: remove after the merge, when the review screen gets `inputFormatters: [AmountFit.formatter()]` and
/// parseYen in validate() (coordinator, after merging chobo_poc_bud into p15e).
const _pending = <String>{};

/// The balanced `(...)` call starting at [open] (the index of '('), or the rest of [s].
String _call(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    final c = s[i];
    if (c == '(') depth++;
    if (c == ')' && --depth == 0) return s.substring(open, i + 1);
  }
  return s.substring(open);
}

/// Problems in one file's source.
List<String> _problems(String path, String src) {
  final out = <String>[];
  final fits = <(int, int)>[];
  for (final m in RegExp(r'\bAmountFit\(').allMatches(src)) {
    final call = _call(src, m.end - 1);
    fits.add((m.start, m.start + call.length + 9));
    if (!call.contains('AmountFit.formatter(')) out.add('$path:${_line(src, m.start)}: AmountFit without AmountFit.formatter()');
  }
  for (final m in RegExp(r'\b(TextField|TextFormField)\(').allMatches(src)) {
    final call = _call(src, m.end - 1);
    final amount = call.contains("prefixText: '¥") || RegExp(r"Key\('[^']*amount[^']*'\)|Key\('[^']*amount").hasMatch(call) ||
        RegExp(r"ValueKey\('[^']*amount").hasMatch(call);
    if (!amount) continue;
    final inside = fits.any((f) => m.start > f.$1 && m.start < f.$2);
    if (!inside) out.add('$path:${_line(src, m.start)}: an amount ${m[1]} outside AmountFit');
  }
  return out;
}

int _line(String s, int at) => '\n'.allMatches(s.substring(0, at)).length + 1;

void main() {
  test('every amount field uses AmountFit.formatter (thousands separators while typing)', () {
    final files = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart') && !f.path.contains('l10n'))
        // the widget's own file (its constructor and doc comments)
        .where((f) => !f.path.replaceAll('\\', '/').endsWith('lib/ui/amount_field.dart'));
    final failing = <String, List<String>>{};
    for (final f in files) {
      final path = f.path.replaceAll('\\', '/');
      final p = _problems(path, f.readAsStringSync());
      if (p.isNotEmpty) failing[path] = p;
    }
    final unexpected = [for (final e in failing.entries) if (!_pending.contains(e.key)) ...e.value];
    expect(unexpected, isEmpty, reason: 'add inputFormatters: [AmountFit.formatter()] to the field');
    final stale = [for (final p in _pending) if (!failing.containsKey(p)) p];
    expect(stale, isEmpty, reason: 'fixed: remove it from _pending');
  });

  test('the scan itself catches a field without the formatter', () {
    const bad = '''
      AmountFit(controller: c, child: TextField(key: const ValueKey('x-amount'), controller: c));
      TextField(decoration: InputDecoration(prefixText: '¥ '));
    ''';
    const good = '''
      AmountFit(controller: c, child: TextField(key: const ValueKey('x-amount'), controller: c, inputFormatters: [AmountFit.formatter()]));
    ''';
    expect(_problems('bad', bad), hasLength(2));
    expect(_problems('good', good), isEmpty);
  });
}
