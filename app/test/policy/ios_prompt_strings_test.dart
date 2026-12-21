// The iOS permission prompts and the home-screen label never carry the old product name "Chobo" (coordinator,
// 2026-12-13: the prompts name no product at all; the label is ちょうぼまる from Brand). Checked in both iOS
// sources: ios/ (this tree) and ios-ocr-src/ios/ (the overlay the Mac build assembles from; not in the public
// repository, whose ios/ is the build tree itself).
import 'dart:io';

import 'package:chobomaru/ui/brand.dart';
import 'package:flutter_test/flutter_test.dart';

/// The user-visible values in a plist or a .strings file: usage descriptions and display/bundle names.
Iterable<(String, String)> visible(String text) sync* {
  // plist: <key>K</key> <string>V</string>
  for (final m in RegExp(r'<key>([^<]+)</key>\s*<string>([^<]*)</string>').allMatches(text)) {
    yield (m[1]!, m[2]!);
  }
  // .strings: "K" = "V"; or K = "V";
  for (final m in RegExp(r'"?([A-Za-z]+)"?\s*=\s*"((?:[^"\\]|\\.)*)"\s*;').allMatches(text)) {
    yield (m[1]!, m[2]!);
  }
}

bool userVisible(String key) => key.endsWith('UsageDescription') || key == 'CFBundleDisplayName';

void main() {
  test('no iOS permission prompt or home-screen label says "Chobo"', () {
    final files = [
      for (final root in ['ios/Runner', 'ios-ocr-src/ios/Runner'])
        if (Directory(root).existsSync())
          for (final f in Directory(root).listSync(recursive: true).whereType<File>())
            if (f.path.endsWith('Info.plist') || f.path.endsWith('InfoPlist.strings')) f,
    ];
    expect(files, isNotEmpty);
    final bad = <String>[];
    var prompts = 0;
    for (final f in files) {
      for (final (k, v) in visible(f.readAsStringSync())) {
        if (!userVisible(k)) continue;
        if (k.endsWith('UsageDescription')) prompts++;
        if (RegExp(r'\bChobo\b').hasMatch(v)) bad.add('${f.path}: $k = "$v"');
      }
    }
    expect(prompts, greaterThan(0), reason: 'the overlay holds the usage strings');
    expect(bad, isEmpty);
  });

  test('CFBundleName is the brand (Chobomaru, at most 15 characters), never the old id; CFBundleDisplayName stays the home label', () {
    // brand phase 2: CFBundleName was "chobo_poc" (seen in some iOS system lists); both sources, and their
    // InfoPlist.strings (if any) may not localize it back
    var plists = 0;
    for (final root in ['ios/Runner', 'ios-ocr-src/ios/Runner']) {
      final f = File('$root/Info.plist');
      if (!f.existsSync()) continue;
      plists++;
      final values = {for (final (k, v) in visible(f.readAsStringSync())) k: v};
      expect(values['CFBundleName'], 'Chobomaru', reason: f.path);
      expect(values['CFBundleName']!.length, lessThanOrEqualTo(15), reason: f.path);
      expect(Brand.displayNameEn, startsWith(values['CFBundleName']!), reason: 'the short form of the brand');
      expect(values['CFBundleDisplayName'], Brand.homeLabel, reason: f.path);
      for (final s in Directory(root).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('InfoPlist.strings'))) {
        for (final (k, v) in visible(s.readAsStringSync())) {
          if (k == 'CFBundleName') expect(v, isNot(matches(RegExp(r'chobo_|^Chobo$'))), reason: s.path);
        }
      }
    }
    expect(plists, Directory('ios-ocr-src/ios').existsSync() ? 2 : 1, reason: 'ios/ and the ios-ocr-src overlay (when present)');
    final everywhere = [
      for (final root in ['ios', 'ios-ocr-src/ios'])
        if (Directory(root).existsSync())
          for (final f in Directory(root).listSync(recursive: true).whereType<File>())
            if (f.path.endsWith('.plist') && !f.path.contains('/Pods/') && !f.path.contains(r'\Pods\')) f
    ];
    for (final f in everywhere) {
      for (final (k, v) in visible(f.readAsStringSync())) {
        if (k == 'CFBundleName') expect(v, isNot('chobo_poc'), reason: f.path);
      }
    }
  });

  test('the scanner reads both file shapes', () {
    expect(visible('<key>NSCameraUsageDescription</key>\n<string>Chobo uses the camera</string>').single.$2, 'Chobo uses the camera');
    expect(visible('"NSCameraUsageDescription" = "Chobo uses the camera";').single.$1, 'NSCameraUsageDescription');
    expect(visible('NSPhotoLibraryUsageDescription = "x";').single.$1, 'NSPhotoLibraryUsageDescription');
  });
}
