// Renders the icon candidates to PNG: flutter test tool/icons/render_icons_test.dart
// Output dir: env CHOBO_ICON_OUT (default build/icons). 1024 px full icons, 1024 px adaptive
// foregrounds (transparent), and a 60 px preview each.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'icon_art.dart';

Future<void> _png(IconArt art, int size, String path, {bool fg = false}) async {
  final rec = ui.PictureRecorder();
  art.paint(ui.Canvas(rec), size.toDouble(), foregroundOnly: fg);
  final img = await rec.endRecording().toImage(size, size);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  await File(path).writeAsBytes(data!.buffer.asUint8List(), flush: true);
}

void main() {
  test('render icons', () async {
    final out = Platform.environment['CHOBO_ICON_OUT'] ?? 'build/icons';
    await Directory(out).create(recursive: true);
    for (final a in iconCandidates) {
      await _png(a, 1024, '$out/${a.id}-1024.png');
      await _png(a, 1024, '$out/${a.id}-foreground-1024.png', fg: true);
      await _png(a, 60, '$out/${a.id}-60.png');
    }
  });
}
