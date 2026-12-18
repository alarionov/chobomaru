// The core's undo journal is history the core reads when it migrates a book (core pass15b: an item's "the user
// chose this category" origin comes from the arrival category in the undo journal). So the app never clears,
// trims or compacts it, and nothing writes to the book before `migrate` runs:
//  - no op in lib/ clears / trims / compacts the undo journal or vacuums the book (only `undo` itself, which the
//    user asks for, and the read-only `undo_list`);
//  - openAndMigrate sends only `migration_status` before `migrate` (the deferred open writes nothing);
//  - AppModel.init touches the book before it opens only to finish a "Delete all" cut off by a kill;
//  - book.sqlite is deleted in exactly three places, each an explicit end of the book: Delete all, Settings
//    "Reset book" (both asked first), and a book the core cannot open at all (copied aside first, never migrated).
import 'dart:io';

import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/core_pass15.dart';

Iterable<(String, String)> _lib() sync* {
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    final p = f.path.replaceAll(r'\', '/');
    if (p.endsWith('.dart') && !p.startsWith('lib/l10n/')) yield (p, f.readAsStringSync());
  }
}

void main() {
  test('no op clears, trims or compacts the undo journal; no VACUUM', () {
    final ops = RegExp(r"""'op'\s*:\s*'([a-z_]+)'""");
    final bad = RegExp(r'^(undo_(?!list$)\w+|\w*(trim|prune|compact|vacuum|clear)\w*)$');
    final found = <String>[];
    for (final (p, s) in _lib()) {
      for (final m in ops.allMatches(s)) {
        if (bad.hasMatch(m[1]!)) found.add('$p: ${m[1]}');
      }
      if (RegExp(r'\bVACUUM\b', caseSensitive: false).hasMatch(s)) found.add('$p: VACUUM');
    }
    expect(found, isEmpty);
  });

  test('the deferred open sends nothing but migration_status before migrate (recorded pass15b answers)', () async {
    final mig = recorded('migration');
    final dir = Directory.systemTemp.createTempSync('chobo_undo_hist');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sent = <String>[];
    final configs = <Map<String, Object?>>[];
    await openAndMigrate(dir, storeOpen: (c) async => configs.add(c), op: (o) async {
      sent.add('${o['op']}');
      return switch (o['op']) {
        'migration_status' => answer(mig['status']),
        'migrate' => answer(mig['migrate']),
        'info' => answer(mig['info_after']),
        _ => <String, Object?>{},
      };
    });
    expect(configs.single['defer_migration'], isTrue);
    expect(sent.sublist(0, sent.indexOf('migrate')), ['migration_status']);
    expect(sent, ['migration_status', 'migrate', 'info']);
  });

  test('AppModel.init: before the book opens, only a cut-off "Delete all" is finished', () {
    final s = File('lib/app/app_model.dart').readAsStringSync();
    final start = s.indexOf('Future<void> init(');
    final open = s.indexOf('await _openBook();', start);
    expect(start, greaterThan(0));
    expect(open, greaterThan(start));
    final before = s.substring(start, open);
    expect(before, contains('await _resumeWipe();'));
    for (final t in ['BookStore.current', r'bookOp\b', "'undo'", 'sweepPhotos', '_resumeRemoveAllPhotos', r'storeOp\(']) {
      expect(RegExp(t).hasMatch(before), isFalse, reason: '$t runs before the book is opened and migrated');
    }
  });

  test('book.sqlite is deleted only by Delete all, "Reset book" and the cannot-open replacement', () {
    final sites = <String>[];
    for (final (p, s) in _lib()) {
      final lines = s.split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].contains("book.sqlite\$sfx")) continue;
        // the delete follows within the same loop body
        final body = lines.sublist(i, (i + 3).clamp(0, lines.length)).join('\n');
        if (RegExp(r'\.delete(Sync)?\(').hasMatch(body)) sites.add(p);
      }
    }
    // app_model.dart: the cannot-open replacement (copied aside first) and Delete all (_wipeFiles);
    // book_store.dart: BookStore.reset (Settings "Reset book")
    expect(sites..sort(), ['lib/app/app_model.dart', 'lib/app/app_model.dart', 'lib/store/book_store.dart']);
  });
}
