// Class guard: no code path deletes, moves, copies over or replaces the book when the core refuses it as NEWER than
// the app (`schema_too_new`, core pass15g, on every open). Before pass15g's ruling the app took any "schema" error for
// an old test schema and replaced the book with a new one.
//
// A light source scan of lib/ (comment lines dropped): every line that names `book.sqlite` is one of the known
// ones below, and each one that touches the file sits where a newer book never reaches it:
//  - AppModel._openBook's old-schema branch (copy aside, delete, new book): after `if (isNewerBook(e)) ... return`
//    and `if (!isSchemaError(e)) return`, and isSchemaError itself says no to a newer book first;
//  - BookStore.reset: only from AppModel.resetBook, which only Settings' developer-only "Reset book" calls (never
//    in the store build; the store build's newer-book screen builds no Settings at all: test/app/newer_book_test);
//  - AppModel._wipeFiles: "Delete all" (Settings), the user's own explicit choice, unreachable from that screen in
//    the store build.
// The behaviour (bytes unchanged after a launch and a relaunch) is test/app/newer_book_test.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// lib/**/*.dart (not the generated l10n) as path -> lines with comment lines blanked.
Map<String, List<String>> _lib() => {
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !f.path.replaceAll(r'\', '/').contains('lib/l10n/'))
          f.path.replaceAll(r'\', '/'): [
            for (final l in f.readAsLinesSync()) l.trimLeft().startsWith('//') ? '' : l,
          ],
    };

/// The body of the member that starts at the first line containing [header] (up to the next line at its indent
/// that closes it).
(int, int) _member(List<String> lines, String header) {
  final start = lines.indexWhere((l) => l.contains(header));
  expect(start, isNonNegative, reason: 'not found: $header');
  final indent = lines[start].length - lines[start].trimLeft().length;
  for (var i = start + 1; i < lines.length; i++) {
    final l = lines[i];
    if (l.trim() == '}' && l.length - l.trimLeft().length == indent) return (start, i);
  }
  fail('no end of $header');
}

void main() {
  final lib = _lib();

  test('every line of lib/ that names book.sqlite is a known one', () {
    final hits = <String>[];
    lib.forEach((path, lines) {
      for (final l in lines) {
        if (l.contains('book.sqlite')) hits.add('$path: ${l.trim()}');
      }
    });
    expect(hits..sort(), [
      r"lib/app/app_model.dart: final f = File('$dir/book.sqlite$sfx');", // _openBook: old schema, copy aside
      r"lib/app/app_model.dart: final f = File('$dir/book.sqlite$sfx');", // _openBook: old schema, delete
      r"lib/app/app_model.dart: final f = File('$dir/book.sqlite$sfx');", // _wipeFiles: Delete all
      r"lib/store/book_store.dart: await storeOpen(storeOpenConfig('${bookDir.path}/book.sqlite'));", // the open
      r"lib/store/book_store.dart: final b = BookStore._(engine, '${dir.path}/book.sqlite');", // the open
      r"lib/store/book_store.dart: final f = File('${root.path}/book/book.sqlite$sfx');", // reset
    ]);
  });

  test('the old-schema replace in _openBook is never reached by a newer book', () {
    final lines = lib['lib/app/app_model.dart']!;
    final (s, e) = _member(lines, 'Future<void> _openBook() async {');
    final body = lines.sublist(s, e + 1);
    final newer = body.indexWhere((l) => l.contains('if (isNewerBook(e))'));
    final newerReturn = body.indexWhere((l) => l.trim() == 'return;', newer);
    final schema = body.indexWhere((l) => l.contains('if (!isSchemaError(e)) return;'));
    final files = [for (final (i, l) in body.indexed) if (l.contains('book.sqlite')) i];
    expect(files, hasLength(2));
    expect(newer, isNonNegative);
    expect(newerReturn, greaterThan(newer));
    expect(body.sublist(newer, newerReturn).any((l) => l.contains('File(') || l.contains('delete') || l.contains('copy')), isFalse);
    expect(schema, greaterThan(newerReturn));
    expect(files.first, greaterThan(schema));
    // and isSchemaError itself says no to a newer book before anything else
    final (is0, is1) = _member(lines, 'static bool isSchemaError(Object e) {');
    expect(lines.sublist(is0 + 1, is1).firstWhere((l) => l.trim().isNotEmpty).trim(), 'if (isNewerBook(e)) return false;');
    // the other book.sqlite line of app_model is the Delete all one
    final (w0, w1) = _member(lines, '_wipeFiles({required bool dataset, required bool book}) async {');
    expect([for (final (i, l) in lines.indexed) if (l.contains('book.sqlite') && (i < s || i > e)) i].every((i) => i > w0 && i < w1), isTrue);
  });

  test('BookStore.reset is reached only through the developer-only Reset book', () {
    final resets = [
      for (final MapEntry(:key, :value) in lib.entries)
        for (final l in value)
          if (l.contains('BookStore.reset(')) key
    ];
    expect(resets, ['lib/app/app_model.dart']);
    final callers = [
      for (final MapEntry(:key, :value) in lib.entries)
        for (final l in value)
          if (l.contains('.resetBook()') || RegExp(r'[^\w]resetBook\(\)').hasMatch(l) && !l.contains('Future<void> resetBook()')) key
    ];
    expect(callers, ['lib/screens/settings/settings_screen.dart']);
    final settings = lib['lib/screens/settings/settings_screen.dart']!.join('\n');
    final tile = settings.indexOf("ValueKey('reset_book')");
    final guard = settings.lastIndexOf('if (s.bookOpenFailed && developerUi(store: widget.store))', tile);
    expect(guard, isNonNegative);
    expect(tile - guard, lessThan(200), reason: 'the Reset book tile sits right under the developer-only guard');
  });
}
