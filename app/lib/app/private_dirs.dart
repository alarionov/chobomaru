// The one owner of the private top folders under the app root (`<Documents>` on iOS): book/, dataset/,
// models/ and photos/ (the book's receipt photos, lib/app/receipt_photos.dart). Privacy invariant: each of
// them carries the iOS backup-exclusion mark (isExcludedFromBackup) in every state, also right after the app itself created or recreated it ("Delete all" once recreated dataset/
// without the mark until the next launch). So every create / delete / recreate of one of these folders goes
// through this file, and every create or recreate re-runs the native mark (chobo/sys prepareFiles, with the
// registry's names). Files and subfolders inside them may be written directly, but only after [ensure] made
// the top folder (a `create(recursive: true)` of a subfolder would otherwise make it unmarked).
//
// Guarded by test/policy/private_dirs_guard_test.dart (no direct Directory create / delete / rename of a
// registered folder elsewhere in lib/) and test/app/private_dirs_test.dart (a newly registered folder gets
// prepareFiles; the registry matches the native default list).
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/sys.dart';

/// The folders the native side marks when prepareFiles is called WITHOUT names (at launch, and by a build
/// whose AppDelegate predates the `names` argument): AppDelegate.swift `ChoboFiles.defaultNames`
/// (poc-evidence/ios-prepare-files.py). UPDATE BOTH TOGETHER: test/app/private_dirs_test.dart fails when
/// this list and [PrivateDirs.names] differ.
const kNativePrivateDirNames = ['models', 'dataset', 'book', 'photos'];

class PrivateDirs {
  PrivateDirs(this.root);

  /// The app root (`<Documents>` on iOS, getExternalStorageDirectory() on Android).
  final Directory root;

  static final List<String> _names = [...kNativePrivateDirNames];

  /// The registry: every private top folder (names directly under the root).
  static List<String> get names => List.unmodifiable(_names);

  /// Adds a private top folder. A new folder must also be added to [kNativePrivateDirNames] and the native
  /// default list (the launch-time mark); prepareFiles passes the registry, so it is marked when created.
  static void register(String name) {
    _check(name);
    if (!_names.contains(name)) _names.add(name);
  }

  /// Tests only: drops a folder [register] added (the built-in names stay).
  @visibleForTesting
  static void unregister(String name) {
    if (!kNativePrivateDirNames.contains(name)) _names.remove(name);
  }

  static void _check(String name) {
    if (name.isEmpty || name == '.' || name == '..' || name.contains('/') || name.contains(r'\')) {
      throw ArgumentError.value(name, 'name', 'a single folder name');
    }
  }

  /// The native mark for every registered folder (chobo/sys prepareFiles {names}); also (re)creates them
  /// natively. Idempotent; never throws.
  static Future<void> mark() => Sys.prepareFiles(names: names);

  /// `<root>/<name>` (no file system access). Throws for a name that is not registered.
  Directory dir(String name) {
    if (!_names.contains(name)) throw ArgumentError.value(name, 'name', 'not a registered private folder');
    return Directory('${root.path}/$name');
  }

  /// The folder, created and marked when it was missing (no channel call when it already exists).
  Future<Directory> ensure(String name) async {
    final d = dir(name);
    if (d.existsSync()) return d;
    await d.create(recursive: true);
    await mark();
    return d;
  }

  /// Creates the folder (if missing) and marks it, always.
  Future<Directory> create(String name) async {
    final d = dir(name);
    await d.create(recursive: true);
    await mark();
    return d;
  }

  /// Deletes the folder with everything in it (nothing when missing).
  Future<void> delete(String name) async {
    final d = dir(name);
    if (d.existsSync()) await d.delete(recursive: true);
  }

  /// Deletes the folder with everything in it, makes it again empty, and marks it at once.
  Future<Directory> recreate(String name) async {
    await delete(name);
    return create(name);
  }

  /// The subfolders of the folder (none when it is missing).
  List<Directory> list(String name) {
    final d = dir(name);
    return d.existsSync() ? d.listSync().whereType<Directory>().toList() : [];
  }
}
