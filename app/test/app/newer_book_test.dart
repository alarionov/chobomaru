// A book made by a newer app (core pass15g `schema_too_new`, refused on every open): the app opens it, leaves the
// file exactly as it is (also after a relaunch), and the shell shows "update the app" instead of every tab, so no
// screen shows a false empty book. The store build has no way to reset or delete anything there.
//
// The book is test/fixtures/core_pass15/book_v11.sqlite: made by the pass15g core (one receipt, invented), its
// schema then bumped to 11, one past the core's 10 (tool/core_pass15/record.py "a newer book"). The core's answers
// to opening that exact file are recorded in newer_book.json; the fake core below reads the file's schema from its
// SQLite header and answers with the recorded error, as the real one does.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/chat/chat_screen.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../core/engine_lanes_test.dart' show FakeIsolate;
import '../support/core_pass15.dart';
import '../support/shell_fakes.dart';
import 'app_model_test.dart' show Dirs;

const _fixture = 'test/fixtures/core_pass15/book_v11.sqlite';

const _sentence = {
  'ja': 'この家計簿は新しいバージョンのアプリで作られています。アプリを更新してください。データはそのままです。',
  'en': 'This book was made by a newer version of the app. Update the app to open it. Your data is unchanged.',
};

/// The book side of the core, as the real book isolate behaves on a newer book: store_open reads the file's
/// schema (SQLite header user_version) and refuses one above the core's latest with the RECORDED error; nothing is
/// open afterwards, so every other store call fails with "store not open" (lib/core/engine.dart).
class NewerBookCore {
  NewerBookCore(this.recording);
  final Map<String, Object?> recording;
  final ops = <String>[];
  bool open = false;

  Future<Object?> handle(int id, String op, Object? arg) async {
    ops.add(op == 'store_op' ? 'store_op:${(jsonDecode(arg as String) as Map)['op']}' : op);
    switch (op) {
      case 'store_open':
        final cfg = jsonDecode(arg as String) as Map;
        final schema = BookStore.fileSchema(File('${cfg['path']}'));
        if (schema != null && schema > (recording['schema_latest'] as int)) {
          final call = answer(recording['app_open']);
          throw [call['rc'] as int, jsonEncode(call['error'])];
        }
        open = true;
        return null;
      case 'store_close':
        open = false;
        return null;
      default:
        if (!open) throw StateError('store not open');
        return '{}';
    }
  }
}

({AppModel m, NewerBookCore core}) launch(Dirs d) {
  final core = NewerBookCore(recorded('newer_book'));
  final book = FakeIsolate('chobo-book', core.handle);
  final model = FakeIsolate('chobo-core', (id, op, arg) async => throw StateError('no model in this test'));
  final engine = CoreEngine.wired(toModel: model.send, toBook: book.send, version: '{"core":"pass15g"}');
  book.engine = engine;
  model.engine = engine;
  final m = AppModel(
    platform: const PlatformDefaults(isIOS: true, isSimulator: false),
    env: AppEnv(
      rootDir: () async => d.root,
      supportDir: () async => d.support,
      startEngine: () async => engine,
      ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
      ocr: (p, e) async => {'engine': e, 'lines': const []},
      datasetOn: false,
      tempDirs: () async => [Directory('${d.base.path}/no-temp')],
    ),
    gate: ModelGate(), // its own (test/policy/test_hygiene_test.dart)
  );
  return (m: m, core: core);
}

/// Every file under the book folder: name -> sha256.
Map<String, String> bookFolder(Dirs d) => {
      for (final f in Directory('${d.root.path}/book').listSync(recursive: true).whereType<File>())
        f.uri.pathSegments.last: sha256.convert(f.readAsBytesSync()).toString(),
    };

/// The Book / Summary / Scan / Chat empty and no-book texts, in [l].
List<String> emptyTexts(AppLocalizations l) =>
    [l.bookEmptyMonth, l.bookNoBook, l.bookNoBookHint, l.summaryEmptyNoBook, l.summaryNoData, l.scanEmpty, l.chatEmpty, l.chatEmptyExperimental];

/// A shell services fake whose book is newer than the app (as AppModel after the refused open).
class NewerApp extends FakeApp {
  NewerApp() {
    bookOpenFailed = true;
    bookStatus = 'book failed: chobo error 2: {"code":"schema_too_new"}';
  }
  final newer = ValueNotifier<bool>(true);
  @override
  ValueListenable<bool> get bookTooNew => newer;
}

Widget shell(FakeApp f, String lang, {required bool store}) => AppScope(
      services: f,
      child: ChoboMaterialApp(
          locale: Locale(lang), home: HomePage(model: f, imageSource: FakeImageSource(), showChat: chatEnabled(store: store), store: store)),
    );

const _tabScreens = [ScanScreen, BookScreen, SummaryScreen, ChatScreen];

void expectNewerScreen(WidgetTester t, String lang) {
  expect(find.byKey(const ValueKey('newer_book')), findsOneWidget);
  expect(find.text(_sentence[lang]!), findsOneWidget);
  for (final s in emptyTexts(lookupAppLocalizations(Locale(lang)))) {
    expect(find.textContaining(s, skipOffstage: false), findsNothing, reason: 'empty text "$s" on screen');
  }
  for (final type in _tabScreens) {
    expect(find.byType(type, skipOffstage: false), findsNothing, reason: '$type is never built over a newer book');
  }
}

void main() {
  group('the fixture and the recorded core answer', () {
    test('book_v11.sqlite is the file the pass15g core refused: schema 11 > 10, schema_too_new on every open, unchanged', () {
      final r = recorded('newer_book');
      expect(r['_build_id'], {'name': 'pass15g', 'source_hash': 'd41fa45e9b4a7af7'});
      final f = File(_fixture);
      expect(sha256.convert(f.readAsBytesSync()).toString(), r['sha256_before']);
      expect(BookStore.fileSchema(f), r['file_schema']);
      expect(r['file_schema'], (r['schema_latest'] as int) + 1);
      expect(r['schema_latest'], 10);
      for (final k in ['app_open', 'plain_open', 'schema_target']) {
        expect(answer(answer(r[k])['error'])['code'], 'schema_too_new', reason: k);
      }
      expect([r['sha256_after'], r['unchanged']], [r['sha256_before'], true]);
    });

    test('a recorded schema_too_new is a newer book, never an old schema (which would be copied aside and replaced)', () {
      final r = recorded('newer_book');
      for (final k in ['app_open', 'plain_open', 'schema_target']) {
        final e = recordedError(r[k]);
        expect(AppModel.isNewerBook(e), isTrue, reason: k);
        expect(AppModel.isSchemaError(e), isFalse, reason: k);
        expect(AppModel.isSchemaError(StateError('$e')), isFalse, reason: k); // the text form too
      }
      expect(AppModel.isNewerBook(ChoboError(2, '{"code":"schema_too_old"}')), isFalse);
      expect(AppModel.isNewerBook(ChoboError(2, '{"code":"migration_failed"}')), isFalse);
    });
  });

  group('launch and relaunch with a newer book', () {
    late Dirs d;
    setUp(() {
      d = Dirs();
      Directory('${d.root.path}/book').createSync(recursive: true);
      File(_fixture).copySync('${d.root.path}/book/book.sqlite');
    });
    tearDown(() {
      try {
        d.base.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('the book file is byte for byte the same after a launch and after a relaunch; nothing added, moved or deleted', () async {
      final before = File(_fixture).readAsBytesSync();
      final folder = bookFolder(d);
      expect(folder.keys, ['book.sqlite']);
      final stamp = File('${d.root.path}/book/book.sqlite').lastModifiedSync();
      for (final run in ['launch', 'relaunch']) {
        final (:m, :core) = launch(d);
        await m.init();
        expect(m.bookTooNew.value, isTrue, reason: run);
        expect(m.bookOpenFailed, isTrue, reason: run);
        expect(m.book, isNull, reason: run);
        expect(m.notice.value, isNull, reason: '$run: no "old book saved as" notice');
        // the app asked to open the book, once, and then left the core alone: no close-and-replace, no setup
        expect(core.ops.where((o) => o == 'store_open'), hasLength(1), reason: run);
        expect(core.ops, isNot(contains('store_close')), reason: run);
        expect(core.ops.where((o) => o.startsWith('store_op:setup') || o.startsWith('store_op:migrate')), isEmpty, reason: run);
        // a book change elsewhere (a sweep, Settings) still finds no open book
        await m.sweepPhotos();
        final now = File('${d.root.path}/book/book.sqlite');
        expect(now.readAsBytesSync(), before, reason: '$run: bytes unchanged');
        expect(now.lastModifiedSync(), stamp, reason: run);
        expect(bookFolder(d), folder, reason: '$run: no backup copy, no new book, nothing removed');
      }
    });

    testWidgets('after the launch the app shows "update the app" (store build, ja and en), not an empty book', (t) async {
      for (final lang in ['ja', 'en']) {
        final (:m, core: _) = launch(d);
        await t.runAsync(m.init);
        expect(m.bookTooNew.value, isTrue);
        await t.pumpWidget(AppScope(
            services: m,
            child: ChoboMaterialApp(
                locale: Locale(lang), home: HomePage(model: m, imageSource: FakeImageSource(), showChat: false, store: true))));
        await t.pump();
        expectNewerScreen(t, lang);
        expect(find.byType(NavigationBar), findsNothing);
        await t.pumpWidget(const SizedBox());
        expect(File('${d.root.path}/book/book.sqlite').readAsBytesSync(), File(_fixture).readAsBytesSync());
      }
    });
  });

  group('the shell', () {
    for (final lang in ['ja', 'en']) {
      testWidgets('store build ($lang): full screen on every saved tab, no tab bar, nothing to tap, no reset', (t) async {
        for (final saved in [0, 1, 2, 3, 4]) {
          final f = NewerApp()..settings.lastTab = saved;
          await t.pumpWidget(shell(f, lang, store: true));
          await t.pumpAndSettle();
          expectNewerScreen(t, lang);
          expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);
          expect(find.byType(NavigationBar), findsNothing);
          for (final k in ['reset_book', 'wipe', 'about_licenses']) {
            expect(find.byKey(ValueKey(k), skipOffstage: false), findsNothing, reason: k);
          }
          // no button of any kind: nothing deletes or resets anything
          expect(find.byWidgetPredicate((w) => w is ButtonStyleButton || w is IconButton || w is ListTile || w is InkWell), findsNothing);
          await t.pumpWidget(const SizedBox());
        }
      });

      testWidgets('developer build ($lang): every tab shows it; Settings keeps its existing developer-only Reset book', (t) async {
        final f = NewerApp();
        await t.pumpWidget(shell(f, lang, store: false));
        await t.pumpAndSettle();
        for (final tab in ['tab_scan', 'tab_book', 'tab_summary', 'tab_chat']) {
          await t.tap(find.byKey(ValueKey(tab)));
          await t.pumpAndSettle();
          expectNewerScreen(t, lang);
        }
        await t.tap(find.byKey(const ValueKey('tab_settings')));
        await t.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);
        await t.scrollUntilVisible(find.byKey(const ValueKey('reset_book')), 200, scrollable: find.byType(Scrollable).first);
        expect(find.byKey(const ValueKey('reset_book')), findsOneWidget);
      });
    }

    testWidgets('the book opens again (a developer reset, or an app update): the tabs come back', (t) async {
      final f = NewerApp();
      await t.pumpWidget(shell(f, 'en', store: false));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('newer_book')), findsOneWidget);
      f.newer.value = false;
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('newer_book'), skipOffstage: false), findsNothing);
      expect(find.byType(ScanScreen), findsOneWidget);
    });

    test('the store-build flag: no developer-only UI, so no way out of the newer-book screen', () {
      expect(developerUi(store: true), isFalse);
      expect(developerUi(store: false), isTrue);
    });
  });
}
