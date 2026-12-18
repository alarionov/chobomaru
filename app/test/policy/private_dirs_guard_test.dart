// Privacy invariant guard: the private top folders (book/, dataset/, models/ and any later
// PrivateDirs.register-ed name) are created, deleted, recreated and renamed ONLY through
// lib/app/private_dirs.dart, which marks them excluded from backups at once (chobo/sys prepareFiles).
// "Delete all" once deleted and recreated dataset/ directly, and it stayed unmarked until the next launch.
//
// How the scan works (a light static check over lib/**/*.dart, comments blanked first):
//  - every `.create(` / `.delete(` / `.rename(` (and the *Sync and `..` cascade forms) is found, and its
//    receiver expression is read backwards (`Directory(...)`, `x`, `x!.parent`, `(await ...)`);
//  - the receiver is resolved to a path shape: string literals with their interpolations, `+` concatenation,
//    `join(..., 'dataset')`, `.parent`, and local names bound earlier in the same file by `x = ...` or
//    `get x => ...` (the last binding before the use wins);
//  - a hit is: a create / delete / rename whose target IS a registered folder (`<anything>/dataset`), a rename
//    whose destination is one, or a `create(recursive: true)` of something INSIDE one (a scan subfolder,
//    models/states, a File's parent) without a `.ensure(` call in the 15 lines before it.
// Limits (documented, not covered): paths passed in as parameters or built in another file or function
// (the binding is per file, by name, not by scope); paths built by other means (Uri, string buffers,
// platform channels, Process.run('rm')); `ensure` within 15 lines is taken on trust, not by data flow.
// The scanner tests below pin the patterns it must catch (the ones lib/ used before PrivateDirs).
import 'dart:io';

import 'package:chobomaru/app/private_dirs.dart';
import 'package:flutter_test/flutter_test.dart';

const _helper = 'lib/app/private_dirs.dart';

class Hit {
  Hit(this.line, this.what);
  final int line;
  final String what;
  @override
  String toString() => '$line: $what';
}

/// The source with // and /* */ comments blanked (newlines kept), and a mask of string positions.
(String, List<bool>) _clean(String s) {
  final out = StringBuffer();
  final inStr = <bool>[];
  var i = 0;
  void put(String c, bool str) {
    out.write(c);
    inStr.add(str);
  }

  while (i < s.length) {
    final c = s[i];
    if (c == '/' && i + 1 < s.length && s[i + 1] == '/') {
      while (i < s.length && s[i] != '\n') {
        put(' ', false);
        i++;
      }
      continue;
    }
    if (c == '/' && i + 1 < s.length && s[i + 1] == '*') {
      var depth = 0;
      do {
        if (s.startsWith('/*', i)) {
          depth++;
          put(' ', false);
          put(' ', false);
          i += 2;
        } else if (s.startsWith('*/', i)) {
          depth--;
          put(' ', false);
          put(' ', false);
          i += 2;
        } else {
          put(s[i] == '\n' ? '\n' : ' ', false);
          i++;
        }
      } while (depth > 0 && i < s.length);
      continue;
    }
    if (c == "'" || c == '"') {
      final raw = i > 0 && s[i - 1] == 'r';
      final triple = s.startsWith(c * 3, i);
      final q = triple ? c * 3 : c;
      for (var k = 0; k < q.length; k++) {
        put(c, false);
      }
      i += q.length;
      var depth = 0; // ${ ... } nesting: quotes inside an interpolation do not end the string
      while (i < s.length) {
        if (!raw && s[i] == r'\' && i + 1 < s.length) {
          put(s[i], true);
          put(s[i + 1], true);
          i += 2;
          continue;
        }
        if (!raw && s.startsWith(r'${', i)) {
          depth++;
          put(s[i], true);
          put(s[i + 1], true);
          i += 2;
          continue;
        }
        if (depth > 0 && s[i] == '}') depth--;
        if (depth == 0 && s.startsWith(q, i)) break;
        if (!triple && depth == 0 && s[i] == '\n') break; // unterminated: stop at the line end
        put(s[i], true);
        i++;
      }
      if (s.startsWith(q, i)) {
        for (var k = 0; k < q.length; k++) {
          put(c, false);
        }
        i += q.length;
      }
      continue;
    }
    put(c, false);
    i++;
  }
  return (out.toString(), inStr);
}

class _Scan {
  _Scan(String source, this.names) {
    final (c, m) = _clean(source);
    code = c;
    inStr = m;
    _bind();
  }
  final List<String> names;
  late final String code;
  late final List<bool> inStr;
  final _bindings = <String, List<(int, String)>>{}; // name -> (offset, canonical path)

  int lineOf(int off) => '\n'.allMatches(code.substring(0, off)).length + 1;

  /// The end of the bracket group opening at [open] (index of the matching close + 1).
  int _close(int open) {
    var d = 0;
    for (var i = open; i < code.length; i++) {
      if (inStr[i]) continue;
      final c = code[i];
      if (c == '(' || c == '[' || c == '{') d++;
      if (c == ')' || c == ']' || c == '}') {
        d--;
        if (d == 0) return i + 1;
      }
    }
    return code.length;
  }

  /// From [start] to the end of an expression: `;`, or `,` / a closing bracket at depth 0.
  int _exprEnd(int start) {
    var d = 0;
    for (var i = start; i < code.length; i++) {
      if (inStr[i]) continue;
      final c = code[i];
      if (c == '(' || c == '[' || c == '{') d++;
      if (c == ')' || c == ']' || c == '}') {
        if (d == 0) return i;
        d--;
      }
      if (d == 0 && (c == ';' || c == ',')) return i;
    }
    return code.length;
  }

  void _bind() {
    final re = RegExp(r'(?:\bget\s+(\w+)\s*=>|\b(\w+)\s*=(?![=>]))');
    for (final m in re.allMatches(code)) {
      if (inStr[m.start]) continue;
      final pre = m.start > 0 ? code[m.start - 1] : ' ';
      if ('!<>=+-*/&|^%~?'.contains(pre)) continue;
      final name = m.group(1) ?? m.group(2)!;
      final end = _exprEnd(m.end);
      // every binding is kept (also non-private ones), so a later `final dir = other` shadows an earlier one
      (_bindings[name] ??= []).add((m.start, canon(code.substring(m.end, end), m.start)));
    }
  }

  String? _bound(String name, int at) {
    final l = _bindings[name];
    if (l == null) return null;
    String? out;
    for (final (o, c) in l) {
      if (o < at) out = c;
    }
    return out;
  }

  List<String> _splitTop(String e, String sep) {
    final parts = <String>[];
    var d = 0, from = 0;
    final str = _clean(e).$2;
    for (var i = 0; i < e.length; i++) {
      if (str[i]) continue;
      final c = e[i];
      if (c == '(' || c == '[' || c == '{') d++;
      if (c == ')' || c == ']' || c == '}') d--;
      if (d == 0 && c == sep) {
        parts.add(e.substring(from, i));
        from = i + 1;
      }
    }
    parts.add(e.substring(from));
    return parts;
  }

  String _strip(String p) => p.contains('/') ? p.substring(0, p.lastIndexOf('/')) : 'X';

  static final _lit = RegExp(r'''r?('|")((?:[^\\\n]|\\.)*?)\1''');
  static final _chain = RegExp(r'^(\w+)((?:[!?]?\.\w+)*)[!?]?$');

  /// A path shape for [e]: literals with interpolations resolved, bound names substituted, unknown
  /// parts as `X`. `X/dataset` = a registered folder; `X/dataset/X` = something inside it.
  String canon(String e, int at) {
    e = e.trim();
    while (e.startsWith('await ')) {
      e = e.substring(6).trim();
    }
    if (e.startsWith('(')) {
      final (c, _) = _clean(e);
      var d = 0, end = -1;
      for (var i = 0; i < c.length; i++) {
        if (c[i] == '(') d++;
        if (c[i] == ')' && --d == 0) {
          end = i;
          break;
        }
      }
      if (end == e.length - 1) return canon(e.substring(1, end), at);
    }
    final ctor = RegExp(r'^(?:Directory|File|Link)(?:\.fromUri)?\s*\(').matchAsPrefix(e);
    if (ctor != null) {
      final inner = e.substring(ctor.end);
      final args = _splitTop(inner.substring(0, inner.lastIndexOf(')') < 0 ? inner.length : inner.lastIndexOf(')')), ',');
      var c = canon(args.first, at);
      final rest = inner.substring(inner.lastIndexOf(')') + 1).trim();
      for (final m in RegExp(r'[!?]?\.(\w+)').allMatches(rest)) {
        if (m.group(1) == 'parent') {
          c = _strip(c);
        } else if (m.group(1) != 'absolute' && m.group(1) != 'path') {
          return 'X';
        }
      }
      return c;
    }
    final join = RegExp(r'^(?:\w+\.)?join(?:All)?\s*\(').matchAsPrefix(e);
    if (join != null && e.endsWith(')')) {
      return _splitTop(e.substring(join.end, e.length - 1), ',').map((a) {
        final t = a.trim();
        final m = _lit.matchAsPrefix(t);
        return m != null && m.end == t.length ? m.group(2)! : canon(t, at);
      }).join('/');
    }
    final pieces = _splitTop(e, '+');
    if (pieces.length > 1) return pieces.map((p) => canon(p, at)).join();
    // adjacent literals
    final lits = <String>[];
    var rest = e;
    while (true) {
      final m = _lit.matchAsPrefix(rest);
      if (m == null) break;
      lits.add(m.group(2)!);
      rest = rest.substring(m.end).trimLeft();
    }
    if (lits.isNotEmpty && rest.isEmpty) return lits.map((l) => _interp(l, at)).join();
    final ch = _chain.firstMatch(e);
    if (ch != null) {
      var c = _bound(ch.group(1)!, at);
      if (c == null) return 'X';
      for (final m in RegExp(r'\.(\w+)').allMatches(ch.group(2)!)) {
        if (m.group(1) == 'parent') {
          c = _strip(c!);
        } else if (m.group(1) != 'absolute' && m.group(1) != 'path') {
          return 'X';
        }
      }
      return c!;
    }
    if (e.endsWith('.parent')) return _strip(canon(e.substring(0, e.length - 7), at));
    // a call taking a registered folder name as a whole argument, e.g. dirs.dir('dataset')
    final arg = RegExp(r'''[(,]\s*['"](\w+)['"]\s*[,)]\s*$''').firstMatch(e);
    if (arg != null && names.contains(arg.group(1))) return 'X/${arg.group(1)}';
    return 'X';
  }

  String _interp(String lit, int at) {
    final out = StringBuffer();
    var i = 0;
    while (i < lit.length) {
      if (lit.startsWith(r'${', i)) {
        var d = 0, j = i + 1;
        for (; j < lit.length; j++) {
          if (lit[j] == '{') d++;
          if (lit[j] == '}' && --d == 0) break;
        }
        out.write(canon(lit.substring(i + 2, j), at));
        i = j + 1;
      } else if (lit[i] == r'$' && i + 1 < lit.length && RegExp(r'[A-Za-z_]').hasMatch(lit[i + 1])) {
        final m = RegExp(r'\w+').matchAsPrefix(lit, i + 1)!;
        out.write(_bound(m.group(0)!, at) ?? 'X');
        i = m.end;
      } else {
        out.write(lit[i]);
        i++;
      }
    }
    return out.toString();
  }

  /// (registered name, segments after it), or null when [p] names none.
  (String, int)? classify(String p) {
    final segs = p.split('/').where((s) => s.isNotEmpty).toList();
    for (var i = 0; i < segs.length; i++) {
      if (names.contains(segs[i])) return (segs[i], segs.length - 1 - i);
    }
    return null;
  }

  /// The receiver expression ending just before [dot].
  String receiver(int dot) {
    var i = dot;
    while (i > 0) {
      final c = code[i - 1];
      if (c == ')' || c == ']') {
        var d = 0, j = i - 1;
        for (; j >= 0; j--) {
          if (inStr[j]) continue;
          if (code[j] == ')' || code[j] == ']') d++;
          if (code[j] == '(' || code[j] == '[') {
            if (--d == 0) break;
          }
        }
        i = j;
        continue;
      }
      if (RegExp(r'[\w.!?$]').hasMatch(c)) {
        i--;
        continue;
      }
      if (RegExp(r'\s').hasMatch(c)) {
        // `x\n    .parent` chains: continue over whitespace before a dot
        var k = i - 1;
        while (k > 0 && RegExp(r'\s').hasMatch(code[k])) {
          k--;
        }
        if (k < i - 1 && code[i] == '.') {
          i = k + 1;
          continue;
        }
      }
      break;
    }
    return code.substring(i, dot).trim();
  }

  List<Hit> hits() {
    final out = <Hit>[];
    final re = RegExp(r'(\.\.|\?\.|\.)\s*(create|delete|rename)(Sync)?\s*\(');
    for (final m in re.allMatches(code)) {
      if (inStr[m.start]) continue;
      final recv = receiver(m.start);
      if (recv.isEmpty) continue;
      final open = m.end - 1;
      final args = code.substring(open + 1, _close(open) - 1);
      final at = m.start;
      final target = classify(canon(recv, at));
      final op = m.group(2)!;
      final line = lineOf(m.start);
      final text = code.substring(code.lastIndexOf('\n', m.start) + 1, code.indexOf('\n', m.start) < 0 ? code.length : code.indexOf('\n', m.start)).trim();
      if (target != null && target.$2 == 0) {
        out.add(Hit(line, '$op of ${target.$1}/ outside PrivateDirs: $text'));
        continue;
      }
      if (op == 'rename') {
        final dest = classify(canon(_splitTop(args, ',').first, at));
        if (dest != null && dest.$2 == 0) out.add(Hit(line, 'rename onto ${dest.$1}/ outside PrivateDirs: $text'));
        continue;
      }
      if (op == 'create' && target != null && RegExp(r'recursive\s*:\s*true').hasMatch(args)) {
        final from = lineOf(m.start) - 15;
        final before = code.split('\n').sublist(from < 1 ? 0 : from - 1, line - 1).join('\n');
        if (!before.contains('.ensure(')) {
          out.add(Hit(line, 'create(recursive: true) inside ${target.$1}/ without PrivateDirs.ensure first: $text'));
        }
      }
    }
    return out;
  }
}

List<Hit> scanSource(String source, List<String> names) => _Scan(source, names).hits();

void main() {
  final names = PrivateDirs.names;

  group('the scanner catches', () {
    final bad = <String, String>{
      'the old wipe (delete + recreate)': r'''
        final d = Directory('${root!.path}/dataset');
        if (d.existsSync()) await d.delete(recursive: true);
        await d.create(recursive: true);''',
      'models at start': r'''await Directory('${root!.path}/models').create(recursive: true);''',
      'book on first open': r'''
        final dir = Directory('${root.path}/book');
        if (!dir.existsSync()) {
          await dir.create(recursive: true);
        }''',
      'a scan subfolder making dataset/': r'''
        late Directory d;
        d = Directory('${root.path}/dataset/${ts}Z-${sha.substring(0, 8)}');
        await d.create(recursive: true);''',
      'a string path': r'''
        final dir = '${root!.path}/book';
        await Directory(dir).delete(recursive: true);''',
      "a file's parent": r'''await File('${root.path}/book/book.sqlite').parent.create(recursive: true);''',
      'a bound file parent': r'''
        final stateFile = File('$base/models/states/extract.state');
        await stateFile.parent.parent.createSync(recursive: true);''',
      'join': r'''await Directory(p.join(root.path, 'dataset')).create();''',
      'concatenation and cascade': r'''Directory(root.path + '/dataset')..createSync();''',
      'a rename onto the folder': r'''await tmp.rename('${root.path}/models');''',
      'a rename of the folder away': r'''Directory("$docs/book").renameSync("$docs/old");''',
      'a getter': r'''
        Directory get _ds => Directory('${root!.path}/dataset');
        void f() { _ds.deleteSync(recursive: true); }''',
      'a PrivateDirs result deleted directly': r'''
        final ds = await PrivateDirs(root).ensure('dataset');
        await ds.delete(recursive: true);''',
    };
    for (final e in bad.entries) {
      test(e.key, () => expect(scanSource(e.value, names), isNotEmpty, reason: e.value));
    }
  });

  test('the scanner lets through files inside, other folders, comments and ensured subfolders', () {
    const ok = r'''
      // await Directory('${root}/book').create();
      /* Directory('${root}/dataset').delete(recursive: true); */
      final f = File('${root!.path}/book/book.sqlite');
      if (f.existsSync()) await f.delete();
      await Directory('${root.path}/dataset/abc').delete(recursive: true);
      await Directory('${root.path}/dataset-export').create(recursive: true);
      await Directory('${tmp.path}/chobo-container').create(recursive: true);
      final s = 'Directory("$root/models").create()';
      final ds = await dirs.ensure('dataset');
      final d = Directory('${ds.path}/x');
      await d.create(recursive: true);
      await _dirs.recreate('dataset');
      await widget.store.delete(i.id, now);
    ''';
    expect(scanSource(ok, names), isEmpty);
  });

  test('lib/ creates, deletes, recreates and renames the private folders only through PrivateDirs', () {
    expect(names, containsAll(['book', 'dataset', 'models', 'photos']));
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll(r'\', '/');
      if (path == _helper) continue;
      for (final h in scanSource(f.readAsStringSync(), names)) {
        hits.add('$path:$h');
      }
    }
    expect(hits, isEmpty, reason: 'go through lib/app/private_dirs.dart (PrivateDirs) instead:\n${hits.join('\n')}');
  });
}
