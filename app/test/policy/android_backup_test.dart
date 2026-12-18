// Android backup state of the private folders (book/, dataset/, models/), PINNED AS IT IS TODAY.
// Android is deprioritised (owner rulings: phone-first = iPhone); this test documents the current state so
// that any change to it is deliberate, it does NOT assert that the folders are private on Android.
//
// Today:
//  - AndroidManifest.xml <application> sets none of android:allowBackup (default true),
//    android:fullBackupContent or android:dataExtractionRules, and there is no res/xml backup rules file;
//  - the app root on Android is getExternalStorageDirectory() = getExternalFilesDir(null)
//    (/sdcard/Android/data/<id>/files, app-specific external storage), so book/, dataset/ and models/ live
//    there (lib/app/app_model.dart init);
//  - Auto Backup's default set includes that directory (domain "external"), so all three folders are
//    ELIGIBLE for Google Drive backup (25 MB app quota: the 3 GB model alone exceeds it, which makes the
//    cloud backup fail rather than protecting anything) and for device-to-device transfer (Android 12+, no
//    quota);
//  - getNoBackupFilesDir() is not used anywhere (no Dart API for it; no Kotlin code asks for it).
//
// TODO(android, privacy): before Android ships, exclude the folders: android:allowBackup="false" plus
// android:dataExtractionRules (Android 12+ ignores allowBackup for device-to-device transfer) excluding the
// external domain, or move the root under noBackupFilesDir; then flip these expectations.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final application = RegExp(r'<application\b[^>]*>', dotAll: true).firstMatch(manifest)!.group(0)!;

  test('TODAY: <application> sets no allowBackup / fullBackupContent / dataExtractionRules (Auto Backup on by default)', () {
    expect(application, isNot(contains('allowBackup')));
    expect(application, isNot(contains('fullBackupContent')));
    expect(application, isNot(contains('dataExtractionRules')));
  });

  test('TODAY: no backup rules XML in res/', () {
    final res = Directory('android/app/src/main/res');
    final rules = res
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.xml'))
        .where((f) => RegExp(r'<full-backup-content|<data-extraction-rules').hasMatch(f.readAsStringSync()))
        .map((f) => f.path)
        .toList();
    expect(rules, isEmpty);
  });

  test('TODAY: the Android root is getExternalStorageDirectory() (app-specific external, in the Auto Backup set)', () {
    final init = File('lib/app/app_model.dart').readAsStringSync();
    expect(init, contains('Platform.isAndroid ? await getExternalStorageDirectory() : await getApplicationDocumentsDirectory()'));
  });

  test('TODAY: noBackupFilesDir is not used (lib/ and the Android sources)', () {
    final hits = <String>[];
    for (final dir in ['lib', 'android/app/src/main']) {
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>()) {
        if (!RegExp(r'\.(dart|kt|java|xml)$').hasMatch(f.path)) continue;
        if (RegExp(r'noBackupFilesDir|getNoBackupFilesDir').hasMatch(f.readAsStringSync())) hits.add(f.path);
      }
    }
    expect(hits, isEmpty);
  });
}
