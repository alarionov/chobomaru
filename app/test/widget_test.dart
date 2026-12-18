import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:chobomaru/dataset/dataset.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dataset folder + export zip', () async {
    final tmp = await Directory.systemTemp.createTemp('poc');
    final img = File('${tmp.path}/r.jpg')..writeAsBytesSync([0xFF, 0xD8, 1, 2, 3]);
    final d = await DatasetFolder.create(tmp, img.path, img.readAsBytesSync(), DateTime.utc(2026, 12, 11, 10, 30));
    expect(d.dir.path, contains('20261211T103000Z-'));
    expect(File('${d.dir.path}/original.jpg').readAsBytesSync(), [0xFF, 0xD8, 1, 2, 3]);
    await d.writeJson('ocr.json', {'lines': []});
    final z = await exportDataset(tmp, DateTime.utc(2026, 12, 11, 11));
    final names = ZipDecoder().decodeBytes(z.readAsBytesSync()).files.map((f) => f.name).toList();
    expect(names.any((n) => n.endsWith('original.jpg')), isTrue);
    expect(names.any((n) => n.endsWith('ocr.json')), isTrue);
    await tmp.delete(recursive: true);
  });
}
