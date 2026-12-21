// Golden screenshots for review (not committed goldens): renders a widget in light/dark × ja/en at
// phone size and writes PNGs to CHOBO_GOLDEN_OUT (default build/goldens). Real glyphs come from a font on the build machine
// (Noto Sans JP: CHOBO_JP_FONT=<path to NotoSansJP-VF.ttf>, else Windows' own copy under %WINDIR%\Fonts); the font
// file is never copied into the repo. Without it the shots use Ahem boxes but the tests still pass.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Noto Sans JP on this machine: CHOBO_JP_FONT, else the Windows font folder (WINDIR); null when neither has it.
File? japaneseFont() {
  final env = Platform.environment;
  final candidates = [
    if ((env['CHOBO_JP_FONT'] ?? '').isNotEmpty) env['CHOBO_JP_FONT']!,
    if ((env['WINDIR'] ?? '').isNotEmpty) [env['WINDIR']!, 'Fonts', 'NotoSansJP-VF.ttf'].join(Platform.pathSeparator),
  ];
  return candidates.map(File.new).where((f) => f.existsSync()).firstOrNull;
}

/// Why a test that measures real Japanese text widths is skipped on this machine (null: the font is here).
String? get needsJapaneseFont => japaneseFont() == null
    ? 'needs Noto Sans JP for real text widths: set CHOBO_JP_FONT=<path to NotoSansJP-VF.ttf> (with the test font the layout differs)'
    : null;

bool _fontsLoaded = false;

/// MaterialIcons-Regular.otf from the Flutter SDK in use: FLUTTER_ROOT if set, else the SDK the test runner
/// (bin/cache/artifacts/engine/<platform>/flutter_tester) was started from.
List<String> _materialIconCandidates() {
  const rel = ['bin', 'cache', 'artifacts', 'material_fonts', 'MaterialIcons-Regular.otf'];
  final sep = Platform.pathSeparator;
  final roots = <String>[];
  final env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && env.isNotEmpty) roots.add(env);
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    roots.add(dir.path);
    dir = dir.parent;
  }
  return [for (final r in roots) [r, ...rel].join(sep)];
}

/// Loads the machine's Japanese font under the family names the theme uses ('Roboto' fallback too).
Future<void> loadGoldenFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final font = japaneseFont();
  if (font != null) {
    final bytes = font.readAsBytesSync();
    for (final family in ['Roboto', 'NotoSansJP', '.SF UI Text', '.SF Pro Text', 'Hiragino Sans']) {
      final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  }
  // Material icons (otherwise icons render as boxes)
  for (final p in _materialIconCandidates()) {
    final f = File(p);
    if (!f.existsSync()) continue;
    final loader = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
    await loader.load();
    break;
  }
}

String get goldenOut => Platform.environment['CHOBO_GOLDEN_OUT'] ?? 'build/goldens';

/// Pumps [build] for each of light/dark × ja/en at 393×852 logical px (iPhone 15) and writes
/// `<goldenOut>/<name>-<theme>-<lang>.png`. [build] gets the locale and brightness and must return a
/// full MaterialApp (so the app's own theme/localisation is used).
Future<void> shootGoldens(WidgetTester tester, String name,
    Widget Function(Locale locale, ThemeMode mode) build, {Future<void> Function(WidgetTester)? afterPump}) async {
  await loadGoldenFonts();
  tester.view.physicalSize = const Size(393 * 3, 852 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  Directory(goldenOut).createSync(recursive: true); // sync: async IO hangs inside the fake-async zone
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final locale in const [Locale('ja'), Locale('en')]) {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: build(locale, mode)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50))); // let real IO (images, files) finish
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      if (afterPump != null) await afterPump(tester);
      await tester.runAsync(() async {
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await boundary.toImage(pixelRatio: 1);
        final data = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$goldenOut/$name-${mode.name}-${locale.languageCode}.png').writeAsBytesSync(data!.buffer.asUint8List());
      });
    }
  }
}
