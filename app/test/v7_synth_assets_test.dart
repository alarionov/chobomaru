// The v7 synthetic receipts (integration_test/assets/v7, tools/v7_synth_receipts.py) carry the EXIF
// DateTimeOriginal the date-guard journey relies on, read by the app's own EXIF reader.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/screens/scan/exif_gps.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dir = Directory('integration_test/assets/v7');
  final manifest = (jsonDecode(File('${dir.path}/manifest.json').readAsStringSync()) as Map).cast<String, Object?>();

  test('every v7 receipt has its scan date (EXIF DateTimeOriginal) for the app', () {
    expect(manifest.keys, containsAll(['j11a', 'j11b', 'j12a', 'j12b', 'j13_weekday', 'j13_future', 'j13_old', 'j13_inj', 'j16a', 'j16b']));
    for (final e in manifest.entries) {
      final bytes = Uint8List.fromList(File('${dir.path}/${e.key}.jpg').readAsBytesSync());
      final dt = '${(e.value as Map)['exif_date_time_original']}';
      expect(exifDateOriginal(bytes), '${dt.substring(0, 4)}-${dt.substring(5, 7)}-${dt.substring(8, 10)}', reason: e.key);
    }
  });

  test('the date-guard receipts: scan dates as the journey expects', () {
    String day(String k) => '${(manifest[k] as Map)['exif_date_time_original']}'.substring(0, 10);
    expect(day('j13_weekday'), '2026:05:18');
    expect(day('j13_future'), '2026:05:10');
    expect(day('j13_old'), '2026:05:10');
    expect(day('j13_inj'), '2026:05:21');
    expect(DateTime(2026, 5, 18).weekday, DateTime.monday); // printed (水): a mismatch
    expect(DateTime(2026, 5, 10).difference(DateTime(2025, 3, 14)).inDays, greaterThan(400));
  });

  test('the questionable-items receipts: what journey 16 relies on', () {
    List<String> lines(String k) => [for (final l in (manifest[k] as Map)['lines'] as List) '$l'];
    int? yenOf(String l) => int.tryParse(RegExp(r'¥([0-9,]+)\)?\s*$').firstMatch(l)?.group(1)?.replaceAll(',', '') ?? '');
    int printed(List<String> ls, String label) => yenOf(ls.firstWhere((l) => l.startsWith(label)))!;
    // j16a: priced items 810 + 140 = the printed total; the bare marks 12, 12, 17 (no ¥, no comma) read as
    // prices make it 991
    final a = lines('j16a');
    final priced = [for (final l in a.skip(3).takeWhile((l) => !l.startsWith('小計'))) if (yenOf(l) != null) yenOf(l)!];
    final marks = [
      for (final l in a.skip(3).takeWhile((l) => !l.startsWith('小計')))
        if (yenOf(l) == null) int.parse(RegExp(r'(\d+)\s*$').firstMatch(l)!.group(1)!)
    ];
    expect(priced, [810, 140]);
    expect(marks, [12, 12, 17]);
    expect(printed(a, '合計'), 950);
    expect(priced.fold<int>(0, (s, v) => s + v), 950);
    expect([...priced, ...marks].fold<int>(0, (s, v) => s + v), 991);
    for (final m in marks) {
      expect(m, lessThan(100)); // the core's bare quantity token: 1-2 digits
    }
    // j16b: one set price printed once, two components without a price, total = the priced lines
    final b = lines('j16b');
    final pricedB = [for (final l in b.skip(3).takeWhile((l) => !l.startsWith('小計'))) yenOf(l)];
    expect(pricedB, [750, null, null, 200]);
    expect(printed(b, '合計'), 950);
  });
}
