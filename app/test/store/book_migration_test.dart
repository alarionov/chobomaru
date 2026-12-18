// Upgrade safety, pass15: the book opens with `defer_migration` (nothing migrated on the launch path), the core
// says through `migration_status` whether a migration is pending and to which schema (`schema_latest`: the
// target is the core's, never a Dart constant), and its `migrate` op writes the copy of the unmigrated file
// (`pre_migration_backup`) first. No FFI here: openAndMigrate against a fake core that follows the recorded pass15
// answers (test/fixtures/core_pass15/migration.json) on a fixture file's header (SQLite user_version).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart' show AppModel, isMigratedNotice, migratedNotice;
import 'package:chobomaru/app/plain_error.dart' show plainReason;
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/app/shell.dart' show noticeText;
import 'package:chobomaru/l10n/app_localizations_en.dart';
import 'package:chobomaru/l10n/app_localizations_ja.dart';
import 'package:chobomaru/core/engine.dart' show CoreEngine;
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/core_pass15.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('chobo_mig'));
  tearDown(() => dir.deleteSync(recursive: true));
  final mig = recorded('migration');
  // the recorded core's latest schema (pass15: 8, pass15b: 9)
  final latestRec = (answer(mig['status'])['schema_latest'] as num).toInt();

  test('store_open defers the migration: nothing is migrated or copied at open', () {
    expect(storeOpenConfig('${dir.path}/book.sqlite'), {'path': '${dir.path}/book.sqlite', 'create': true, 'defer_migration': true});
    expect(mig['open_backup_written'], false, reason: 'recorded: the core writes no copy at a deferred open');
    expect(dir.listSync(), isEmpty);
  });

  test('an existing backup name is never overwritten', () {
    final now = DateTime.utc(2026, 12, 12, 6, 30, 5);
    File(preMigrationBackupPath(dir, now)).writeAsStringSync('old');
    expect(preMigrationBackupPath(dir, now), endsWith('backup-20261212T063005Z-pre-migration-2.sqlite'));
  });

  group('contract: the recorded pass15 answers', () {
    test('migration_status of a v5 book: pending, the target is the core\'s schema_latest', () {
      final st = MigrationStatus.fromJson(answer(mig['status']));
      expect([st.version, st.latest, st.pending, st.sourcesPending], [5, latestRec, true, 0]);
      final after = MigrationStatus.fromJson(answer(mig['status_after']));
      expect([after.version, after.pending, after.sourcesPending], [latestRec, false, 3]);
      final fresh = MigrationStatus.fromJson(answer(mig['new_book_status']));
      expect([fresh.pending, fresh.latest], [false, latestRec]);
    });

    test('migrate: from/to/migrated; again: nothing migrated (null, no notice)', () async {
      final p = '${dir.path}/pre.sqlite';
      File(p).writeAsStringSync('copy');
      final m = await migrateBook((_) async => answer(mig['migrate']), p);
      expect(m, (from: 5, to: latestRec, backup: p));
      expect(await migrateBook((_) async => answer(mig['migrate_again']), p), isNull);
    });

    test('fill_sources: called with limit 200 until remaining is 0', () async {
      final answers = [answer(mig['fill1']), answer(mig['fill2'])];
      final sent = <Map<String, Object?>>[];
      final b = BookStore.over(_OpEngine((o) async {
        sent.add(o);
        return answers.removeAt(0);
      }), '${dir.path}/book.sqlite');
      expect(await b.fillSources(), 3);
      expect(sent, [
        for (var i = 0; i < 2; i++) {'op': 'fill_sources', 'limit': 200}
      ]);
    });

    test('fill_sources never spins: remaining but nothing filled stops; an error stops quietly', () async {
      var calls = 0;
      final stuck = BookStore.over(_OpEngine((_) async {
        calls++;
        return {'filled': 0, 'remaining': 5};
      }), 'x');
      expect(await stuck.fillSources(), 0);
      expect(calls, 1);
      // regression (found by the JSON-tolerance fuzz): an answer claiming filled rows while the count left never
      // goes down (the same answer again and again) spun forever
      for (final same in [
        {'filled': 3, 'remaining': 3},
        {'filled': 1, 'remaining': 9},
      ]) {
        calls = 0;
        final repeating = BookStore.over(_OpEngine((_) async {
          calls++;
          return same;
        }), 'x');
        await repeating.fillSources();
        expect(calls, 2, reason: '$same');
      }
      final before = BookStore.over(_OpEngine((_) async => replay(mig['fill_before']) as Map<String, Object?>), 'x');
      expect(await before.fillSources(), 0);
    });

    test('artifact / duplicate ops before migrate: "unsupported … needs schema N" is said plainly', () {
      final en = AppLocalizationsEn(), ja = AppLocalizationsJa();
      for (final k in ['artifacts_before', 'duplicates_before', 'fill_before']) {
        final e = recordedError(mig[k]);
        expect(isNotMigratedYet(e), isTrue, reason: k);
        expect(plainReason(en, e), en.errReasonBookNotUpdated, reason: k);
        expect(plainReason(ja, e), ja.errReasonBookNotUpdated, reason: k);
      }
      expect(isNotMigratedYet(ChoboError(2, '{"code":"unsupported","message":"update_row: foreign currency"}')), isFalse);
    });
  });

  test('the notice: migrated text for the pre-migration copy, old-schema text otherwise', () {
    final en = AppLocalizationsEn(), ja = AppLocalizationsJa();
    final v = migratedNotice('/x/book/backup-20261212T063005Z-pre-migration.sqlite');
    expect(v, 'backup-20261212T063005Z-pre-migration.sqlite');
    expect(isMigratedNotice(v), isTrue);
    expect(noticeText(en, v), 'Your book was updated to the new format. A copy of the old one was kept on this phone.');
    expect(noticeText(ja, v), contains('新しい形式'));
    expect(isMigratedNotice(migratedNotice(null)), isTrue);
    const old = 'backup-20261212T063005Z-old-schema.sqlite';
    expect(isMigratedNotice(old), isFalse);
    expect(noticeText(en, old), contains(old));
  });

  group('openAndMigrate (a fake core like the recorded pass15 one)', () {
    final now = DateTime.utc(2026, 12, 12, 6, 30, 5);
    String bookPath() => '${dir.path}/book.sqlite';

    test('a v5 book: opened at v5, then migrate with the copy path; the copy is the unmigrated file', () async {
      final old = oldBook(bookPath(), 5);
      final core = FakeCore(latest: latestRec);
      final (info, m) = await openAndMigrate(dir, storeOpen: core.storeOpen, op: core.op, nowUtc: now);
      expect(core.configs.single['defer_migration'], true);
      expect(core.configs.single.containsKey('pre_migration_backup'), isFalse);
      expect(core.ops, ['migration_status', 'migrate', 'info']);
      expect(m, (from: 5, to: latestRec, backup: '${dir.path}/backup-20261212T063005Z-pre-migration.sqlite'));
      expect(File(m!.backup!).readAsBytesSync(), old, reason: 'the copy is the unmigrated file');
      expect(BookStore.fileSchema(File(bookPath())), latestRec);
      expect(info['schema_version'], latestRec);
      expect(BookStore.latestSchema, latestRec);
    });

    test('older books (pass-1 schema 3, schema 4) are migrated the same way', () async {
      for (final v in [3, 4]) {
        final d = Directory('${dir.path}/v$v')..createSync();
        oldBook('${d.path}/book.sqlite', v);
        final core = FakeCore(latest: latestRec);
        final (_, m) = await openAndMigrate(d, storeOpen: core.storeOpen, op: core.op, nowUtc: now);
        expect([m?.from, m?.to], [v, latestRec]);
        expect(File(m!.backup!).existsSync(), isTrue);
      }
    });

    // regression (class): "Updating your book…" flashed at every launch because the app's constant schema was ahead
    // of the core's. The target is the core's schema_latest: a book at the core's latest is never migrated, whatever
    // number it has.
    for (final latest in [5, 8, 9]) {
      test('a book at the core\'s latest ($latest): no migrate, no copy, no hook', () async {
        oldBook(bookPath(), latest);
        final core = FakeCore(latest: latest);
        var hooked = 0;
        final (_, m) = await openAndMigrate(dir, storeOpen: core.storeOpen, op: core.op, nowUtc: now, onMigrate: (_, run) async {
          hooked++;
          return run();
        });
        expect([m, hooked], [null, 0]);
        expect(core.ops, isNot(contains('migrate')));
        expect(BookStore.latestSchema, latest);
        expect(dir.listSync().map((f) => f.uri.pathSegments.last).toList(), ['book.sqlite']);
      });
    }

    test('a new book: created at the latest, no migration', () async {
      final core = FakeCore();
      final (info, m) = await openAndMigrate(dir, storeOpen: core.storeOpen, op: core.op, nowUtc: now);
      expect(info['schema_opened_from'], 0);
      expect(m, isNull);
    });

    test('a failed migrate throws BookMigrationFailed and keeps the book; never the old-schema replace path', () async {
      final old = oldBook(bookPath(), 5);
      final core = FakeCore()..failMigration = true;
      await expectLater(openAndMigrate(dir, storeOpen: core.storeOpen, op: core.op, nowUtc: now), throwsA(isA<BookMigrationFailed>()));
      expect(File(bookPath()).readAsBytesSync(), old);
      expect(AppModel.isSchemaError(ChoboError(2, '{"code":"migration_failed","message":"v6"}')), isFalse);
    });
  });

  test('periods: fixed blocks on, currencies kept apart', () {
    expect(appPeriodSpec({'kind': 'month', 'start': '2027-03-01', 'end': '2027-03-31'}),
        {'kind': 'month', 'start': '2027-03-01', 'end': '2027-03-31', 'with_fixed': true, 'convert': false});
  });
}

/// A file whose SQLite header says schema [v] (user_version, bytes 60..63): the fixture of an old book.
Uint8List oldBook(String path, int v) {
  final b = Uint8List(4096);
  b.setAll(0, 'SQLite format 3\u0000'.codeUnits);
  b.buffer.asByteData().setUint32(60, v);
  for (var i = 100; i < b.length; i++) {
    b[i] = (i * 7 + v) & 0xff; // some content the copy must keep
  }
  File(path).writeAsBytesSync(b);
  return b;
}

/// The pass15 core as recorded (migration.json): store_open with `defer_migration` opens an older book at its
/// version (a new file is created at [latest]); `migration_status`; `migrate` copies the unmigrated file to
/// `pre_migration_backup` first, then sets the header to [latest]; `info` with `schema_opened_from`.
class FakeCore {
  FakeCore({this.latest = 9});
  final int latest;
  final configs = <Map<String, Object?>>[];
  final ops = <String>[];
  bool failMigration = false;
  int openedFrom = -1;
  String? _path;

  File get _file => File(_path!);

  Future<void> storeOpen(Map<String, Object?> config) async {
    configs.add(config);
    _path = config['path'] as String;
    if (!_file.existsSync()) {
      oldBook(_path!, latest);
      openedFrom = 0;
      return;
    }
    openedFrom = BookStore.fileSchema(_file)!;
  }

  Future<Map<String, Object?>> op(Map<String, Object?> o) async {
    ops.add('${o['op']}');
    final v = BookStore.fileSchema(_file)!;
    switch (o['op']) {
      case 'migration_status':
        return {'schema_version': v, 'schema_latest': latest, 'pending': v < latest, 'sources_pending': 0};
      case 'migrate':
        if (failMigration) throw ChoboError(2, jsonEncode({'code': 'migration_failed', 'message': 'v6'}));
        final backup = o['pre_migration_backup'] as String?;
        if (v < latest && backup != null) _file.copySync(backup);
        final b = _file.readAsBytesSync();
        b.buffer.asByteData().setUint32(60, latest);
        _file.writeAsBytesSync(b);
        return {'schema_from': v, 'schema_version': latest, 'migrated': v < latest};
      case 'info':
        return {'schema_version': v, 'schema_latest': latest, 'schema_opened_from': openedFrom, 'book_start': '2026-01-01'};
    }
    return {};
  }
}

/// A CoreEngine whose store ops answer through [answer] (BookStore.over).
class _OpEngine implements CoreEngine {
  _OpEngine(this.answer);
  final Future<Map<String, Object?>> Function(Map<String, Object?> op) answer;
  @override
  Future<String> storeOp(Map<String, Object?> op) async => jsonEncode(await answer(op));
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}
