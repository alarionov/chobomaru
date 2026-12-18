// Owner ruling: "Back up book (on device)" keeps the word backup (local, with a non-cloud icon).
// Standing rule: nothing leaves the phone, so no cloud / upload / sync / share-to-network / globe imagery or
// wording anywhere in the app (docs/platform-contract.md). Fails when lib/ references such an icon or the
// UI strings use such words.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _icon = RegExp(r'Icons\.(\w*(cloud|upload|sync|backup|wifi|public|language|ios_share|share)\w*)');
final _words = RegExp(r'cloud|upload|sync|クラウド|同期|共有', caseSensitive: false);

void main() {
  test('no cloud / upload / sync / share / globe icons in lib/', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final m in _icon.allMatches(lines[i])) {
          hits.add('${f.path}:${i + 1} ${m.group(0)}');
        }
      }
    }
    expect(hits, isEmpty);
  });

  test('no cloud / upload / sync / share wording in the UI strings', () {
    final hits = <String>[];
    for (final f in Directory('lib/l10n/fragments').listSync().whereType<File>().where((f) => f.path.endsWith('.arb'))) {
      final doc = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      for (final e in doc.entries) {
        if (e.key.startsWith('@') || e.value is! String) continue;
        // "Nothing is uploaded." / 「アップロードはしません」 are the promise itself, allowed
        final text = (e.value as String).replaceAll('Nothing is uploaded.', '').replaceAll('アップロードはしません', '');
        if (_words.hasMatch(text)) hits.add('${f.path}: ${e.key} = ${e.value}');
      }
    }
    expect(hits, isEmpty);
  });
}
