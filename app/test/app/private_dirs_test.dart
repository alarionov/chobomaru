// PrivateDirs (lib/app/private_dirs.dart): every create / recreate of a private top folder re-runs the
// native backup-exclusion mark (chobo/sys prepareFiles) with the registry's names, so a folder registered
// later is marked as soon as it exists; and the registry matches the folders the native side marks by default.
import 'dart:io';

import 'package:chobomaru/app/private_dirs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The default list in a native source: `defaultNames = [...]` (names-aware AppDelegate / patch script) or,
/// in an AppDelegate before it, the `for name in [...]` loop of ChoboFiles.prepare.
List<String>? nativeDefaultNames(String src) {
  final m = RegExp(r"(?:defaultNames|DEFAULT_NAMES)\s*=\s*'?\[([^\]]*)\]").firstMatch(src) ??
      RegExp(r'static func prepare\([^)]*\)\s*\{[^}]*?for name in \[([^\]]*)\]').firstMatch(src);
  if (m == null) return null;
  return RegExp(r'"(\w+)"').allMatches(m.group(1)!).map((x) => x.group(1)!).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('chobo/sys');
  late Directory root;
  late List<(String, Object?, bool)> calls; // (method, arguments, the new folder existed at the call)
  const newName = 'private_test_folder';

  setUp(() {
    root = Directory.systemTemp.createTempSync('private_dirs');
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      calls.add((c.method, c.arguments, Directory('${root.path}/$newName').existsSync()));
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
    PrivateDirs.unregister(newName);
    root.deleteSync(recursive: true);
  });

  List<String> namesOf(Object? args) => [for (final n in ((args as Map)['names'] as List)) '$n'];

  test('a newly registered private folder is marked when created (prepareFiles with its name, after it exists)', () async {
    PrivateDirs.register(newName);
    expect(PrivateDirs.names, contains(newName));
    final d = await PrivateDirs(root).create(newName);
    expect(d.existsSync(), isTrue);
    expect(calls.map((c) => c.$1), ['prepareFiles']);
    expect(namesOf(calls.single.$2), containsAll([...kNativePrivateDirNames, newName]));
    expect(calls.single.$3, isTrue, reason: 'the mark runs after the folder exists');
  });

  test('ensure marks only when it made the folder; recreate marks the recreated folder', () async {
    PrivateDirs.register(newName);
    final dirs = PrivateDirs(root);
    await dirs.ensure(newName);
    expect(calls.length, 1);
    await dirs.ensure(newName); // exists: no channel call
    expect(calls.length, 1);
    File('${root.path}/$newName/x').writeAsStringSync('x');
    await dirs.recreate(newName);
    expect(calls.length, 2);
    expect(calls.last.$1, 'prepareFiles');
    expect(calls.last.$3, isTrue);
    expect(Directory('${root.path}/$newName').listSync(), isEmpty);
    await dirs.delete(newName);
    expect(Directory('${root.path}/$newName').existsSync(), isFalse);
    expect(calls.length, 2, reason: 'a delete alone has nothing to mark');
  });

  test('every built-in folder is marked on ensure; list gives the subfolders', () async {
    final dirs = PrivateDirs(root);
    for (final n in kNativePrivateDirNames) {
      await dirs.ensure(n);
      expect(namesOf(calls.last.$2), containsAll(kNativePrivateDirNames));
    }
    expect(calls.length, kNativePrivateDirNames.length);
    Directory('${root.path}/dataset/a').createSync();
    File('${root.path}/dataset/stats.json').writeAsStringSync('{}');
    expect(dirs.list('dataset').map((d) => d.path.split(RegExp(r'[/\\]')).last), ['a']);
  });

  test('a name that is not registered, or not a single folder name, is refused', () {
    expect(() => PrivateDirs(root).dir('elsewhere'), throwsArgumentError);
    expect(() => PrivateDirs.register('a/b'), throwsArgumentError);
    expect(() => PrivateDirs.register('..'), throwsArgumentError);
  });

  // UPDATE TOGETHER: kNativePrivateDirNames (lib/app/private_dirs.dart), AppDelegate.swift
  // ChoboFiles.defaultNames (Mac ios/, via poc-evidence/ios-prepare-files.py) and the registry.
  test('the registry equals the native default list (kNativePrivateDirNames mirrors AppDelegate)', () {
    expect(PrivateDirs.names.toSet(), kNativePrivateDirNames.toSet());
    expect(kNativePrivateDirNames.toSet(), {'models', 'dataset', 'book', 'photos'});
  });

  final script = File('../poc-evidence/ios-prepare-files.py');
  test('the iOS patch script marks the same default list and passes `names` through', () {
    final src = script.readAsStringSync();
    expect(nativeDefaultNames(src)?.toSet(), kNativePrivateDirNames.toSet());
    expect(src, contains('"names"'));
  }, skip: script.existsSync() ? false : 'poc-evidence/ios-prepare-files.py is not next to this tree (Mac)');

  final delegate = File('ios/Runner/AppDelegate.swift');
  final hasPrepare = delegate.existsSync() && delegate.readAsStringSync().contains('ChoboFiles');
  test('AppDelegate.swift ChoboFiles marks the same default list', () {
    expect(nativeDefaultNames(delegate.readAsStringSync())?.toSet(), kNativePrivateDirNames.toSet());
  }, skip: hasPrepare ? false : 'ios/ here is the stock template (the Mac maintains AppDelegate.swift)');
}
