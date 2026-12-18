// Merges the per-feature ARB fragments lib/l10n/fragments/<feature>_en.arb / _ja.arb into
// lib/l10n/app_en.arb / app_ja.arb (the gen-l10n inputs, see l10n.yaml). Fails (exit 1) on a key
// defined in two fragments, on a fragment that is not a JSON object, and on a key present in one
// language but not the other. Run from the package root:
//   dart run tool/l10n_merge.dart && flutter gen-l10n
import 'dart:convert';
import 'dart:io';

const langs = ['en', 'ja'];

void main() {
  final dir = Directory('lib/l10n/fragments');
  if (!dir.existsSync()) {
    stderr.writeln('l10n_merge: ${dir.path} not found (run from the package root)');
    exit(1);
  }
  final errors = <String>[];
  final merged = {for (final l in langs) l: <String, Object?>{'@@locale': l}};
  final owner = {for (final l in langs) l: <String, String>{}};
  final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.arb')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    final name = f.uri.pathSegments.last;
    final m = RegExp(r'^(.+)_([a-z]{2})\.arb$').firstMatch(name);
    if (m == null || !langs.contains(m[2])) {
      errors.add('$name: expected <feature>_{${langs.join(',')}}.arb');
      continue;
    }
    final lang = m[2]!;
    Object? doc;
    try {
      doc = jsonDecode(f.readAsStringSync());
    } catch (e) {
      errors.add('$name: invalid JSON: $e');
      continue;
    }
    if (doc is! Map<String, Object?>) {
      errors.add('$name: not a JSON object');
      continue;
    }
    for (final e in doc.entries) {
      if (e.key == '@@locale') continue;
      final prev = owner[lang]![e.key];
      if (prev != null) {
        errors.add('duplicate key "${e.key}" in $prev and $name');
        continue;
      }
      owner[lang]![e.key] = name;
      merged[lang]![e.key] = e.value;
    }
  }
  bool msg(String k) => !k.startsWith('@');
  final en = merged['en']!.keys.where(msg).toSet();
  for (final l in langs.where((l) => l != 'en')) {
    final other = merged[l]!.keys.where(msg).toSet();
    for (final k in en.difference(other)) {
      errors.add('key "$k" (${owner['en']![k]}) has no $l translation');
    }
    for (final k in other.difference(en)) {
      errors.add('key "$k" (${owner[l]![k]}) has no en entry');
    }
  }
  if (errors.isNotEmpty) {
    for (final e in errors) {
      stderr.writeln('l10n_merge: $e');
    }
    exit(1);
  }
  const enc = JsonEncoder.withIndent('  ');
  for (final l in langs) {
    File('lib/l10n/app_$l.arb').writeAsStringSync('${enc.convert(merged[l])}\n');
  }
  stdout.writeln('l10n_merge: ${files.length} fragments, ${en.length} messages -> lib/l10n/app_{${langs.join(',')}}.arb');
}
