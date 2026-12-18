// "Updating your book…" as an app state (lib/store/book_migrator.dart), pass15: the controller is the hook
// BookStore.open calls only when the core's migration_status says a migration is pending; it shows the version step
// while the core's `migrate` runs, the one-time notice on success, the kept book and the named copy on failure, and
// nothing at all for a book that needs no migration. The shell: Book / Summary / Scan wait, Settings usable.
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/store/book_migrator.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/shell_fakes.dart';
import 'book_migration_test.dart' show FakeCore, oldBook;

class MigratingApp extends FakeApp {
  final mig = ValueNotifier<BookMigrationState>(BookMigrationState.idle);
  int noticesShown = 0;
  @override
  ValueListenable<BookMigrationState> get bookMigration => mig;
  @override
  void bookMigrationNoticeShown() {
    noticesShown++;
    mig.value = BookMigrationState.idle;
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('chobo_migrator'));
  tearDown(() => dir.deleteSync(recursive: true));
  const st = MigrationStatus(version: 5, latest: 8, pending: true);
  const copy = '/r/book/backup-20270101T000000Z-pre-migration.sqlite';

  group('controller', () {
    test('running with the version step while the core migrates; done names the copy; the notice clears it', () async {
      final c = BookMigrationController();
      final gate = Completer<BookMigration?>();
      final run = c.migrate(st, () => gate.future);
      expect(c.state.value, const BookMigrationState.running(null, 5, 8));
      expect(c.state.value.blocksBook, isTrue);
      gate.complete((from: 5, to: 8, backup: copy));
      expect(await run, (from: 5, to: 8, backup: copy));
      expect(c.state.value, const BookMigrationState.done(copy));
      c.noticeShown();
      expect(c.state.value, BookMigrationState.idle);
    });

    test('failure: failed (rethrown), names the copy; only reset clears it', () async {
      final c = BookMigrationController();
      await expectLater(c.migrate(st, () async => throw BookMigrationFailed('migration_failed', backup: copy)), throwsA(isA<BookMigrationFailed>()));
      expect(c.state.value, const BookMigrationState.failed(copy));
      c.noticeShown();
      expect(c.state.value.phase, BookMigrationPhase.failed);
      c.reset();
      expect(c.state.value, BookMigrationState.idle);
    });

    test('the core migrated nothing after all: idle, no notice', () async {
      final c = BookMigrationController();
      await c.migrate(st, () async => null);
      expect(c.state.value, BookMigrationState.idle);
    });
  });

  group('the open path (openAndMigrate + the controller as its hook, a pass15-like core)', () {
    final now = DateTime.utc(2027, 1, 1);

    test('a v5 book: running 5 -> 8, then done with the core\'s copy', () async {
      oldBook('${dir.path}/book.sqlite', 5);
      final c = BookMigrationController();
      final seen = <BookMigrationState>[];
      c.state.addListener(() => seen.add(c.state.value));
      final core = FakeCore(latest: 8); // the target is whatever the core says (pass15: 8, pass15b: 9)
      await openAndMigrate(dir, storeOpen: core.storeOpen, op: core.op, nowUtc: now, onMigrate: c.migrate);
      expect(seen, [const BookMigrationState.running(null, 5, 8), BookMigrationState.done('${dir.path}/backup-20270101T000000Z-pre-migration.sqlite')]);
    });

    // regression (class): "Updating your book…" flashed at every launch (the app's schema constant was ahead of the
    // core). Only the core's `pending` starts the state: a current book, a new book never show it.
    test('a current book and a new book: the state never changes', () async {
      for (final (name, make) in [('current', true), ('new', false)]) {
        final d = Directory('${dir.path}/$name')..createSync();
        if (make) oldBook('${d.path}/book.sqlite', 8);
        final c = BookMigrationController();
        var changes = 0;
        c.state.addListener(() => changes++);
        final core = FakeCore(latest: 8);
        await openAndMigrate(d, storeOpen: core.storeOpen, op: core.op, nowUtc: now, onMigrate: c.migrate);
        expect(changes, 0, reason: name);
      }
    });

    test('a failed migrate: failed state, the book file untouched', () async {
      final before = oldBook('${dir.path}/book.sqlite', 5);
      final c = BookMigrationController();
      final core = FakeCore()..failMigration = true;
      await expectLater(openAndMigrate(dir, storeOpen: core.storeOpen, op: core.op, nowUtc: now, onMigrate: c.migrate), throwsA(isA<BookMigrationFailed>()));
      expect(c.state.value.phase, BookMigrationPhase.failed);
      expect(File('${dir.path}/book.sqlite').readAsBytesSync(), before);
    });
  });

  group('shell', () {
    Future<MigratingApp> pump(WidgetTester t, {BookMigrationState state = BookMigrationState.idle, Locale locale = const Locale('en')}) async {
      t.view.physicalSize = const Size(800, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final f = MigratingApp()..mig.value = state;
      await t.pumpWidget(AppScope(
        services: f,
        child: ChoboMaterialApp(locale: locale, home: HomePage(model: f, imageSource: FakeImageSource(), showChat: false)),
      ));
      await t.pump();
      return f;
    }

    Future<void> go(WidgetTester t, String tab) async {
      await t.tap(find.byKey(ValueKey(tab)));
      await t.pump();
    }

    testWidgets('running: "Updating your book…" on Scan, Book and Summary, progress shown; Settings is usable', (t) async {
      final f = await pump(t, state: const BookMigrationState.running());
      expect(find.text('Updating your book…'), findsOneWidget);
      expect(t.widget<LinearProgressIndicator>(find.byKey(const ValueKey('book_updating_progress'))).value, isNull);
      f.mig.value = const BookMigrationState.running(null, 5, 8); // the core reports no progress: the version step
      await t.pump();
      expect(find.text('Updating from version 5 to version 8.'), findsOneWidget);
      f.mig.value = const BookMigrationState.running(0.4);
      await t.pump();
      expect(t.widget<LinearProgressIndicator>(find.byKey(const ValueKey('book_updating_progress'))).value, 0.4);
      expect(find.text('40% done'), findsOneWidget);
      for (final tab in ['tab_book', 'tab_summary', 'tab_scan']) {
        await go(t, tab);
        expect(find.byKey(const ValueKey('book_updating')), findsOneWidget, reason: tab);
        expect(find.byType(BookMigrationPanel, skipOffstage: false), findsNWidgets(3), reason: 'all three wait');
      }
      await go(t, 'tab_settings');
      expect(find.byKey(const ValueKey('book_updating')), findsNothing, reason: 'Settings is not blocked');
      expect(t.state<HomePageState>(find.byType(HomePage)).tab, 4);
    });

    testWidgets('success: the panel goes, the one-time "book updated" notice shows once', (t) async {
      final f = await pump(t, state: const BookMigrationState.running(0.9));
      f.mig.value = const BookMigrationState.done('/r/book/backup-20270101T000000Z-pre-migration.sqlite');
      await t.pumpAndSettle();
      expect(find.byType(BookMigrationPanel), findsNothing);
      expect(find.text('Your book was updated to the new format. A copy of the old one was kept on this phone.'), findsOneWidget);
      expect(f.noticesShown, 1);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('book_notice')), findsNothing);
    });

    testWidgets('failure: the book is kept, the message names the pre-migration copy (en, ja)', (t) async {
      const failed = BookMigrationState.failed('/r/book/backup-20270101T000000Z-pre-migration.sqlite');
      final f = await pump(t, state: failed);
      expect(
          find.text('Your book could not be updated. It was kept as it was, and a copy from before the update is saved as '
              'backup-20270101T000000Z-pre-migration.sqlite.'),
          findsOneWidget);
      expect(f.noticesShown, 0);
      f.mig.value = const BookMigrationState.failed(null);
      await t.pump();
      expect(find.text('Your book could not be updated. It was kept as it was.'), findsOneWidget);
    });

    testWidgets('ja: 更新中 and the failure message', (t) async {
      final f = await pump(t, state: const BookMigrationState.running(), locale: const Locale('ja'));
      expect(find.text('家計簿を更新しています…'), findsOneWidget);
      f.mig.value = const BookMigrationState.running(null, 5, 8);
      await t.pump();
      expect(find.text('バージョン5から8に更新しています。'), findsOneWidget);
      f.mig.value = const BookMigrationState.failed('/r/book/backup-x-pre-migration.sqlite');
      await t.pump();
      expect(find.textContaining('backup-x-pre-migration.sqlite'), findsOneWidget);
      expect(find.textContaining('元のまま'), findsOneWidget);
    });

    testWidgets('no migration: no screen, no notice', (t) async {
      final f = await pump(t);
      await t.pumpAndSettle();
      expect(find.byType(BookMigrationPanel), findsNothing);
      expect(find.byKey(const ValueKey('book_notice')), findsNothing);
      expect(f.noticesShown, 0);
    });
  });
}
