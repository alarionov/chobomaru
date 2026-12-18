// Standing privacy invariants (docs/platform-contract.md; docs/release-checklist.md): nothing leaves the
// phone. Static checks over lib/, pubspec.yaml and the Android manifests, plus one widget check that the
// camera is asked for only when the user taps. Related tests elsewhere: no_cloud_imagery_test.dart (wording,
// icons), private_dirs_guard_test.dart + test/app/private_dirs_test.dart (backup exclusion),
// android_backup_test.dart (Android backup, pinned as today), test/app/app_model_test.dart (GPS zeroed in
// the stored original), test/data/exchange/protected_container_test.dart (password bytes zeroed, never in
// the op JSON).
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/shell_fakes.dart';

/// lib/**/*.dart outside generated l10n, as (path, line number, line) with // comments dropped.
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

List<String> _hits(RegExp re, {Set<String> allow = const {}}) => [
      for (final (p, n, l) in _libLines())
        if (!allow.contains(p) && re.hasMatch(l)) '$p:$n ${l.trim()}'
    ];

/// The only lib/ files allowed to contain network code: the model-download module (a future download
/// transport; today it has no network code either). Any other file with network code fails.
const kNetworkAllowList = {'lib/app/model_delivery.dart'};

/// Network APIs: dart:io sockets / HTTP, web sockets, network images, URL launching and networking packages.
final kNetworkApi = RegExp(r'\b(HttpClient|HttpServer|HttpOverrides|(Raw|Secure|Server)?Socket|RawDatagramSocket|WebSocket|NetworkImage|'
    r'Image\.network|Uri\.https?\(|InternetAddress|URLSession)\b|package:(http|dio|web_socket_channel|grpc|webview_flutter|url_launcher|'
    r'share_plus|connectivity_plus|firebase_\w+|cloud_\w+|googleapis\w*|sentry\w*|background_downloader|flutter_downloader)/|dart:html|dart:js');

/// The direct dependencies today. A new one fails here on purpose: check it for network, upload, analytics
/// or share code (and for new permissions) before adding it to this list.
const _reviewedDeps = {
  'flutter', 'material_ui', 'ffi', 'image_picker', 'path_provider', 'archive', 'crypto', 'fl_chart', 'intl', //
  'cupertino_icons', 'file_picker',
};

void main() {
  group('no network', () {
    test('no network except the model-download module: lib/ outside the allow-list uses no sockets, HTTP, web views, URL launching or network images', () {
      expect(_hits(kNetworkApi, allow: kNetworkAllowList), isEmpty);
    });

    test('the allow-list is exactly the delivery module, which exists', () {
      expect(kNetworkAllowList, {'lib/app/model_delivery.dart'});
      for (final p in kNetworkAllowList) {
        expect(File(p).existsSync(), isTrue, reason: p);
      }
    });

    test('the pattern catches each network API (so the allow-list is what lets a file through)', () {
      for (final line in [
        'final c = HttpClient();', 'await Socket.connect(h, 443);', 'WebSocket.connect(u)', "import 'package:http/http.dart';",
        'Image.network(u)', 'RawDatagramSocket.bind(a, 0)', "import 'package:dio/dio.dart';", 'SecureSocket.connect(h, 443)',
      ]) {
        expect(kNetworkApi.hasMatch(line), isTrue, reason: line);
      }
      expect(kNetworkApi.hasMatch('final s = SpaceCheck.forFetch(free: f);'), isFalse);
    });

    test('tonight the delivery module itself has no network code either', () {
      final hits = [for (final (p, n, l) in _libLines()) if (kNetworkAllowList.contains(p) && kNetworkApi.hasMatch(l)) '$p:$n ${l.trim()}'];
      expect(hits, isEmpty);
    });

    test('pubspec: only reviewed direct dependencies, none of them a networking package', () {
      final pub = File('pubspec.yaml').readAsStringSync();
      final deps = RegExp(r'^dependencies:\n((?:[ \t]+.*\n|\s*\n)*)', multiLine: true).firstMatch(pub)!.group(1)!;
      final names = RegExp(r'^  (\w+):', multiLine: true).allMatches(deps).map((m) => m.group(1)!).toSet();
      expect(names.difference(_reviewedDeps), isEmpty, reason: 'review new dependencies for network / share / analytics code');
      expect(names.intersection({'http', 'dio', 'web_socket_channel', 'url_launcher', 'share_plus', 'firebase_core', 'google_fonts'}), isEmpty);
    });

    test('Android: the main manifest removes INTERNET and ACCESS_NETWORK_STATE and asks for nothing else', () {
      final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final perms = RegExp(r'<uses-permission\b[^>]*>').allMatches(m).map((x) => x.group(0)!).toList();
      expect(perms.length, 2);
      for (final p in ['android.permission.INTERNET', 'android.permission.ACCESS_NETWORK_STATE']) {
        expect(perms.where((x) => x.contains(p) && x.contains('tools:node="remove"')), hasLength(1), reason: p);
      }
      expect(m, contains('ai.onnxruntime.TelemetryInitializer')); // the AAR's telemetry provider, removed
      expect(RegExp(r'TelemetryInitializer"[^>]*tools:node="remove"', dotAll: true).hasMatch(m), isTrue);
    });

    test('Android: only the debug manifest adds INTERNET (flutter tool connection); profile likewise', () {
      for (final v in ['debug', 'profile']) {
        final f = File('android/app/src/$v/AndroidManifest.xml');
        if (!f.existsSync()) continue;
        final perms = RegExp(r'<uses-permission\b[^>]*android:name="([^"]+)"').allMatches(f.readAsStringSync()).map((x) => x.group(1)).toSet();
        expect(perms.difference({'android.permission.INTERNET'}), isEmpty, reason: v);
      }
    });

    final merged = File('../poc-evidence/merged-manifest-release-arm64.xml');
    test('Android release merged manifest (evidence copy): no INTERNET, CAMERA or storage permission', () {
      final perms = RegExp(r'<uses-permission\b[^>]*android:name="([^"]+)"').allMatches(merged.readAsStringSync()).map((x) => x.group(1)!).toList();
      expect(perms.where((p) => !p.endsWith('.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION')), isEmpty);
    }, skip: merged.existsSync() ? false : 'no evidence copy next to this tree');
  });

  group('camera is the only permission, asked just in time', () {
    test('image_picker is used only by the scan image source; no permission plugin or location / contacts API', () {
      expect(_hits(RegExp(r'package:image_picker/'), allow: {'lib/screens/scan/image_source.dart'}), isEmpty);
      expect(_hits(RegExp(r'package:(permission_handler|geolocator|location|contacts_service|flutter_contacts|photo_manager)/|requestPermission')), isEmpty);
    });

    test('choosing photos uses only the system picker APIs that need no photo-library permission', () {
      // PHPicker (image_picker pickMultiImage / pickImage(gallery)) runs out of process: no
      // NSPhotoLibraryUsageDescription, no library access. requestFullMetadata: false keeps image_picker from
      // asking for library access to read metadata. Anything else (pickMedia with full metadata, photo_manager,
      // PHPhotoLibrary) would need the permission.
      final src = File('lib/screens/scan/image_source.dart').readAsStringSync();
      final calls = RegExp(r'_picker\.(\w+)\(').allMatches(src).map((m) => m.group(1)).toSet();
      expect(calls, {'pickImage', 'pickMultiImage'});
      final callSites = RegExp(r'_picker\.\w+\(([^;]*)\);').allMatches(src).map((m) => m.group(1)!).toList();
      expect(callSites, hasLength(2));
      for (final c in callSites) {
        expect(c, contains('requestFullMetadata: false'), reason: c);
      }
      expect(_hits(RegExp(r'PHPhotoLibrary|photo_manager|getLostData|pickMedia|pickMultipleMedia|pickVideo')), isEmpty);
      // file_picker (book and model import) never opens the photo library
      expect(_hits(RegExp(r'FileType\.(image|media|video)')), isEmpty);
    });

    test('the camera / library pickers are called only from the Scan screen actions', () {
      expect(_hits(RegExp(r'\.(capture|choose)\(\)'), allow: {'lib/screens/scan/scan_screen.dart'}), isEmpty);
    });

    testWidgets('opening the Scan tab asks for nothing; the camera opens on the Take photo tap', (t) async {
      final f = FakeApp();
      final src = FakeImageSource(shots: ['/c/1.jpg']);
      await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), home: ScanScreen(scan: f, source: src))));
      await t.pumpAndSettle();
      expect([src.captures, src.chooses], [0, 0]);
      await t.tap(find.byKey(const ValueKey('take_photo')));
      await t.pumpAndSettle();
      expect(src.captures, 1);
    });
  });

  group('the export password is never stored', () {
    test('no line with a password value also writes, logs, encodes or persists', () {
      expect(
          _hits(RegExp(r'\b(password|pw)\b(?!\w).*\b(setPref|writeAs\w+|debugPrint|print|_log\w*|jsonEncode|toJson|SharedPreferences|Keychain)\b'
              r'|\b(setPref|writeAs\w+|debugPrint|print|_log\w*|jsonEncode|toJson)\b.*\b(password|pw)\b')),
          isEmpty);
    });

    test('password fields never offer the system password store (no password autofill hints)', () {
      expect(_hits(RegExp(r'AutofillHints\.(password|newPassword|username)')), isEmpty);
    });

    test('the export flow drops the password right after building the file', () {
      final src = File('lib/screens/settings/export_import.dart').readAsStringSync();
      expect(src, contains('password = null; // never kept'));
    });
  });
}
