// Shipped licence texts (assets/licenses, shown in the app's licences screen) are read by users: no notes to
// ourselves, no unfilled placeholders, no old product name. Found 2026-12-13: gemma-notice.txt carried
// "NOTICE: if the upstream model repository ships a NOTICE file, its full text belongs here."
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no shipped licence file carries an internal note, a placeholder or the old name', () {
    final files = Directory('assets/licenses').listSync(recursive: true).whereType<File>().toList();
    expect(files, isNotEmpty);
    final bad = <String>[];
    final patterns = <String, RegExp>{
      'belongs here': RegExp('belongs here', caseSensitive: false),
      'TODO': RegExp(r'\bTODO\b|\bFIXME\b|\bTBD\b'),
      '[ placeholder': RegExp(r'\['),
      'old name Chobo': RegExp(r'\bChobo\b'),
    };
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        patterns.forEach((name, re) {
          if (re.hasMatch(lines[i])) bad.add('${f.path}:${i + 1} [$name] ${lines[i]}');
        });
      }
    }
    expect(bad, isEmpty);
  });

  test('the check catches the note it was written for', () {
    expect(RegExp('belongs here', caseSensitive: false)
        .hasMatch('NOTICE: if the upstream model repository ships a NOTICE file, its full text belongs here.'), isTrue);
    expect(RegExp(r'\bChobo\b').hasMatch('Chobomaru Kakeibo'), isFalse);
  });
}
