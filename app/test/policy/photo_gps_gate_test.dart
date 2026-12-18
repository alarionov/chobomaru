// Every image the app writes into its folders goes through the GPS gate (gpsFreeImage, lib/screens/scan/
// exif_gps.dart). Static check over lib/: each call that writes or moves file bytes (writeAsBytes, copy,
// rename, openWrite) is listed here with what it writes. A new write site fails this test until it is
// reviewed: an image write must take its bytes from gpsFreeImage in the same function; anything else
// is added below with what it writes. Behaviour on real bytes: test/app/picker_gps_test.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// (file, the call text that must appear on the line) -> what it writes.
const kWriteSites = <(String, String), String>{
  // images: the two stored copies of a photo
  ('lib/dataset/dataset.dart', "File('\${d.path}/original\$ext').writeAsBytes(bytes"): 'IMAGE: data-set original',
  ('lib/dataset/dataset.dart', 'staged.writeAsBytes(bytes'): 'IMAGE: data-set original replaced by the straightened receipt (temp)',
  ('lib/dataset/dataset.dart', 'staged.rename(photo.path)'): 'IMAGE: data-set original replaced by the straightened receipt (temp -> original, same bytes)',
  ('lib/app/receipt_photos.dart', 'tmp.writeAsBytes(bytes'): 'IMAGE: photos/<sha> (temp)',
  ('lib/app/receipt_photos.dart', "tmp.rename('\${dir.path}/\$sha\$ext')"): 'IMAGE: photos/<sha> (temp -> final, same bytes)',
  ('lib/app/receipt_photos.dart', 'out.writeAsBytes(bytes'): 'IMAGE: chobo-scans/ working copy of a picked or captured photo',
  // not images
  ('lib/app/receipt_photos.dart', 'tmp.renameSync(meta.path)'): 'meta.json',
  ('lib/app/model_files.dart', 'p.rename(dest)'): 'model file',
  ('lib/app/pending_op.dart', 'tmp.rename(file.path)'): 'pending-op record',
  ('lib/app/app_model.dart', 'tmp.rename(f.path)'): 'settings.json / photo journal',
  ('lib/app/app_model.dart', "f.copy('\$dir/\$name\$sfx')"): 'book sqlite backup',
  ('lib/app/app_model.dart', 'tmp.rename(_queueFile.path)'): 'queue.json',
  ('lib/app/packs/pack_verify.dart', 'tmp.renameSync(file.path)'): 'model-verified.json (pack sha cache, store-packs)',
  ('lib/app/packs/pack_registry.dart', 'tmp.renameSync(f.path)'): 'packs-requested.json (pack ids ever requested, store-packs M8)',
  ('lib/dataset/dataset.dart', "tmp.rename('\${dir.path}/\$name')"): 'data-set JSON / text',
  ('lib/dataset/dataset.dart', 'tmp.renameSync(f.path)'): 'data-set JSON',
  ('lib/dataset/dataset.dart', 'tmp.rename(out.path)'): 'stats.json',
  ('lib/data/exchange/protected_container.dart', 'inF.writeAsBytes(input'): 'export container input (book data, no photos)',
  ('lib/ocr/ocr.dart', 'file.writeAsBytes(data.buffer'): 'bundled OCR model files',
  ('lib/viewspec/view_spec.dart', 'tmp.rename(f.path)'): 'Summary spec JSON',
};

final _write = RegExp(r'writeAsBytes(Sync)?\(|\.copy(Sync)?\(|\.rename(Sync)?\(|openWrite\(');

/// lib/**/*.dart outside generated l10n: (path, line number, line without a // comment).
Iterable<(String, int, String)> _libLines() sync* {
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    final path = f.path.replaceAll(r'\', '/');
    if (!path.endsWith('.dart') || path.startsWith('lib/l10n/')) continue;
    final lines = f.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i].replaceFirst(RegExp(r'(^|\s)//.*$'), '');
      if (l.trim().isNotEmpty) yield (path, i + 1, l);
    }
  }
}

/// The body of the top-level or member function that contains [line] (from the nearest line above that
/// starts a declaration at indent 0 or 2, to [line]).
String _functionUpTo(List<String> lines, int line) {
  var i = line - 1;
  while (i > 0 && !RegExp(r'^( {0,2})(static |Future|File|void|String|[A-Z]\w*<|[A-Z]\w* )').hasMatch(lines[i])) {
    i--;
  }
  return lines.sublist(i, line).join('\n');
}

void main() {
  test('every write of file bytes in lib/ is a known site; new ones must be reviewed here', () {
    final unknown = <String>[];
    final seen = <(String, String)>{};
    for (final (p, n, l) in _libLines()) {
      if (!_write.hasMatch(l)) continue;
      final site = kWriteSites.keys.where((k) => k.$1 == p && l.contains(k.$2)).firstOrNull;
      if (site == null) {
        unknown.add('$p:$n ${l.trim()}');
      } else {
        seen.add(site);
      }
    }
    expect(unknown, isEmpty, reason: 'new write sites: an image write must go through gpsFreeImage; list the site in kWriteSites');
    expect(kWriteSites.keys.toSet().difference(seen), isEmpty, reason: 'stale entries in kWriteSites');
  });

  test('every image write site takes its bytes from gpsFreeImage in the same function', () {
    for (final MapEntry(key: (path, call), value: what) in kWriteSites.entries) {
      if (!what.startsWith('IMAGE')) continue;
      final lines = File(path).readAsLinesSync();
      final at = lines.indexWhere((l) => l.contains(call)) + 1;
      expect(at, greaterThan(0), reason: '$path $call');
      expect(_functionUpTo(lines, at), contains('gpsFreeImage('), reason: '$path:$at ($what) writes bytes that did not pass gpsFreeImage');
    }
  });

  test('the stripper is called only through the gate (no stray stripGpsExif outside exif_gps.dart)', () {
    final stray = [
      for (final (p, n, l) in _libLines())
        if (p != 'lib/screens/scan/exif_gps.dart' && l.contains('stripGpsExif(')) '$p:$n ${l.trim()}'
    ];
    expect(stray, isEmpty, reason: 'call gpsFreeImage: it also handles PNG and refuses formats it cannot clean');
  });
}
