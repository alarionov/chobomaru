// Progress has one look: BrandProgress (lib/ui/brand_progress.dart). No raw CircularProgressIndicator in
// lib/ outside brand code. And the mascot (its still, BrandMascot, or BrandProgress.long) never shows on
// Book rows, Summary tables or small inline spinners.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'brand_name_test.dart' show literals;

/// Brand code: may use anything.
const _brandFiles = {'lib/ui/brand.dart', 'lib/ui/brand_progress.dart'};


/// Book rows and Summary tables: never the mascot.
bool _noMascotHere(String path) =>
    path == 'lib/screens/book/book_row.dart' ||
    path == 'lib/screens/book/book_screen.dart' ||
    path == 'lib/screens/book/ledger_source.dart' ||
    path == 'lib/ui/book_page.dart' ||
    path.startsWith('lib/screens/summary/');

const _mascotUses = ['BrandProgress.long', 'BrandMascot', 'Brand.mascot', 'mascotAsset', 'mascotLoopAsset', 'brandMascot'];

/// [src] without comments and string literals' contents (so a comment or a text never counts).
String _code(String src) {
  var s = src;
  for (final l in literals(src)) {
    if (l.isNotEmpty) s = s.replaceFirst(l, '');
  }
  return s.split('\n').map((l) => l.replaceFirst(RegExp(r'//.*$'), '')).join('\n');
}

Iterable<(String, String)> _lib() sync* {
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    final path = f.path.replaceAll(r'\', '/');
    if (path.startsWith('lib/l10n/')) continue;
    yield (path, _code(f.readAsStringSync()));
  }
}

void main() {
  test('no raw CircularProgressIndicator outside brand code (no exceptions)', () {
    final found = [
      for (final (path, code) in _lib())
        if (!_brandFiles.contains(path) && code.contains('CircularProgressIndicator')) path
    ];
    expect(found, isEmpty, reason: 'use BrandProgress.short (inline, < ~2 s) or BrandProgress.long (a long wait)');
  });

  test('the mascot never appears in the Book rows\' or Summary tables\' files', () {
    final found = [
      for (final (path, code) in _lib())
        if (_noMascotHere(path))
          for (final use in _mascotUses)
            if (code.contains(use)) '$path uses $use'
    ];
    expect(found, isEmpty);
    expect(_lib().where((e) => _noMascotHere(e.$1)).length, greaterThan(3), reason: 'the files are still there');
  });

  test('BrandProgress.long only where a long wait has nothing else to look at (reading, model loading, import)', () {
    const allowed = {
      'lib/screens/scan/scan_screen.dart', // reading a receipt
      'lib/screens/settings/export_import.dart', // an import running
      'lib/screens/settings/model_section.dart', // the model loading
      'lib/screens/packs/ai_model_card.dart', // the AI model downloading / being checked (store-packs)
      'lib/screens/packs/ai_model_explainer.dart', // an empty screen (Chat without the model): the owner's rule allows the mascot there
    };
    final found = [
      for (final (path, code) in _lib())
        if (!_brandFiles.contains(path) && code.contains('BrandProgress.long') && !allowed.contains(path)) path
    ];
    expect(found, isEmpty, reason: 'a new long-wait screen: add it here on purpose');
  });
}
