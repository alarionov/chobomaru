// Settings > Export / Import flows with fake pickers, the fake store and the fake password container.
// "Nothing left in temp": an IOOverrides recorder proves the flows create no file or folder at all (the
// export goes to the picker as bytes; the import reads the picker's bytes).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/data/exchange/chobo_zip.dart';
import 'package:chobomaru/data/exchange/feature.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/l10n/app_localizations.dart' show lookupAppLocalizations;
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/core_pass15.dart';
import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';
import '../../support/shell_fakes.dart';

class FakeFiles implements FileGateway {
  bool cancelSave = false;
  Object? saveError; // e.g. a full disk while the system writes the file
  final saved = <(String, Uint8List, String)>[];
  PickedFile? next;
  int picks = 0;

  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async {
    if (cancelSave) return null;
    if (saveError != null) throw saveError!;
    saved.add((fileName, bytes, mimeType));
    return fileName;
  }

  @override
  Future<PickedFile?> pick() async {
    picks++;
    return next;
  }
}

final class _Recorder extends IOOverrides {
  final created = <String>[];
  @override
  File createFile(String path) {
    created.add(path);
    return super.createFile(path);
  }

  @override
  Directory createDirectory(String path) {
    created.add(path);
    return super.createDirectory(path);
  }
}

final now = DateTime(2027, 4, 10, 9, 30);

/// The fake container, but open() / seal() fail with [problems] in turn (as the core container maps its
/// error codes; the mapping itself is in test/data/exchange/protected_container_test.dart).
class FailingContainer extends FakeProtectedContainer {
  FailingContainer(this.problems);
  final List<ExchangeProblem> problems;
  int opens = 0;
  @override
  Future<Uint8List> open(Uint8List sealed, String password) {
    opens++;
    if (problems.isNotEmpty) throw ExchangeException(problems.removeAt(0), 'core');
    return super.open(sealed, password);
  }

  @override
  Future<Uint8List> seal(Uint8List plain, String password) {
    if (problems.isNotEmpty) throw ExchangeException(problems.removeAt(0), 'core');
    return super.seal(plain, password);
  }
}

void main() {
  late FakeFiles files;
  late FakeExchangeStore store;
  late _Recorder io;
  var container = const FakeProtectedContainer() as ProtectedContainer;

  setUp(() async {
    files = FakeFiles();
    store = await freshBook();
    store.calls.clear();
    container = const FakeProtectedContainer();
    exchangeFiles = files;
    exchangeFactory = (_) => BookExchange(store: store, appVersion: '0.1.0-test', container: container, clock: () => now);
    io = _Recorder();
    IOOverrides.global = io;
  });
  tearDown(() {
    IOOverrides.global = null;
    exchangeFiles = const SystemFileGateway();
    exchangeFactory = defaultExchange;
  });

  Future<FakeApp> pumpButtons(WidgetTester t, {Locale locale = const Locale('en')}) async {
    final app = FakeApp();
    await t.pumpWidget(AppScope(
      services: app,
      child: ChoboMaterialApp(locale: locale, themeMode: ThemeMode.light, home: const Scaffold(body: ExportImportButtons())),
    ));
    return app;
  }

  Future<Uint8List> bookFile({String? password, String appVersion = '0.1.0-test'}) async {
    final src = await seededBook();
    final f = await BookExchange(store: src, appVersion: appVersion, container: const FakeProtectedContainer(), clock: () => now)
        .buildExport(password: password);
    return f.bytes;
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  group('export', () {
    testWidgets('book without password: no password prompt, Save to Files, "<name>: Saved"', (t) async {
      store = await seededBook();
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      expect(find.text('Only this app can open a password-protected file.'), findsOneWidget);
      await tap(t, 'export_continue');
      expect(find.byKey(const ValueKey('password_a')), findsNothing);
      expect(files.saved.single.$1, 'chobomaru-book-2027-04-10.chobo.zip');
      expect(ChoboZipFormat.looksLikeZip(files.saved.single.$2), isTrue);
      expect(find.text('chobomaru-book-2027-04-10.chobo.zip: Saved'), findsOneWidget);
      expect(io.created, isEmpty);
    });

    testWidgets('storage full while saving the file: the plain message, nothing written, buttons back', (t) async {
      files.saveError = const FileSystemException('write failed', '/tmp/x', OSError('No space left on device', 28));
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      await tap(t, 'export_continue');
      expect(find.text('Your phone is out of storage, so nothing was saved. Free up some space, then try again.'), findsOneWidget);
      expect(find.textContaining('No space left'), findsNothing); // never the raw error
      expect(files.saved, isEmpty);
      expect(io.created, isEmpty);
      expect(t.widget<ExportImportButtons>(find.byType(ExportImportButtons)), isNotNull);
      expect(t.state<ExportImportButtonsState>(find.byType(ExportImportButtons)).working, isFalse);
    });

    testWidgets('picker cancelled: nothing happens, nothing written', (t) async {
      files.cancelSave = true;
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      await tap(t, 'export_continue');
      expect(find.byType(SnackBar), findsNothing);
      expect(io.created, isEmpty);
    });

    testWidgets('sheet only (.csv) from the same dialog; the password box is off for it', (t) async {
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      await t.ensureVisible(find.byKey(const ValueKey('export_kind_csv'))); // below the receipt-text choice
      await tap(t, 'export_kind_csv');
      expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('export_password'))).onChanged, isNull);
      await tap(t, 'export_continue');
      expect(files.saved.single.$1, endsWith('.csv'));
      expect(files.saved.single.$3, 'text/csv');
    });

    testWidgets('with password: asked twice, too short, mismatch, show/hide, warning, then .chobo.enc', (t) async {
      store = await seededBook();
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      await tap(t, 'export_password');
      await tap(t, 'export_continue');
      expect(find.byKey(const ValueKey('password_a')), findsOneWidget);
      expect(find.byKey(const ValueKey('password_b')), findsOneWidget);
      TextField field(String k) => t.widget<TextField>(find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(TextField)));
      expect(field('password_a').controller!.text, isEmpty); // never prefilled

      await t.enterText(find.byKey(const ValueKey('password_a')), 'short');
      await t.enterText(find.byKey(const ValueKey('password_b')), 'short');
      await tap(t, 'password_continue');
      expect(find.text('At least 8 characters.'), findsWidgets);
      expect(files.saved, isEmpty);

      await t.enterText(find.byKey(const ValueKey('password_a')), 'synthetic-pass-1');
      await t.pump();
      expect(find.text('Strength: strong.'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('password_b')), 'synthetic-pass-2');
      await tap(t, 'password_continue');
      expect(find.text('The two passwords are different.'), findsOneWidget);

      expect(field('password_a').obscureText, isTrue);
      await tap(t, 'password_a_toggle');
      expect(field('password_a').obscureText, isFalse);

      await t.enterText(find.byKey(const ValueKey('password_b')), 'synthetic-pass-1');
      await tap(t, 'password_continue');
      expect(find.textContaining('nobody can open the file'), findsOneWidget);
      await tap(t, 'forget_ok');
      expect(files.saved.single.$1, 'chobomaru-book-2027-04-10.chobo.enc');
      expect(const FakeProtectedContainer().probe(files.saved.single.$2), isTrue);
      expect(find.text('synthetic-pass-1'), findsNothing); // fields gone and cleared
      expect(io.created, isEmpty);
    });

    testWidgets('cancel on the forgotten-password warning saves nothing', (t) async {
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      await tap(t, 'export_password');
      await tap(t, 'export_continue');
      await t.enterText(find.byKey(const ValueKey('password_a')), 'abcdefgh');
      await t.enterText(find.byKey(const ValueKey('password_b')), 'abcdefgh');
      await tap(t, 'password_continue');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(files.saved, isEmpty);
    });

    testWidgets('with the core container the password box is enabled, without the "not yet" note', (t) async {
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('export_password'))).onChanged, isNotNull);
      expect(find.textContaining('Not available in this version yet.'), findsNothing);
    });

    testWidgets('export with password: no memory for the key -> one plain message, nothing saved', (t) async {
      container = FailingContainer([ExchangeProblem.noMemory]);
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      await tap(t, 'export_password');
      await tap(t, 'export_continue');
      await t.enterText(find.byKey(const ValueKey('password_a')), 'synthetic-pass-1');
      await t.enterText(find.byKey(const ValueKey('password_b')), 'synthetic-pass-1');
      await tap(t, 'password_continue');
      await tap(t, 'forget_ok');
      expect(find.text('Not enough memory for the password step. Close other apps and try again.'), findsOneWidget);
      expect(files.saved, isEmpty);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('exchange_export'))).onPressed, isNotNull); // usable again
    });

    for (final (lang, text) in [
      ('en', 'This book is too large to save as one file. Nothing was saved.'),
      ('ja', 'この家計簿は大きすぎるため、1つのファイルに保存できません。何も保存していません。'),
    ]) {
      testWidgets('a book over the limits of a book file ($lang): the export says so plainly and saves nothing', (t) async {
        store = await seededBook();
        // a rule nested deeper than an import accepts: the export refuses it before the save dialog
        (store.st['rules'] as List).add({'rule_id': 'deep', 'active': true, 'conditions': {'shop': jsonDecode('${'[' * 100}${']' * 100}')}});
        await pumpButtons(t, locale: Locale(lang));
        await tap(t, 'exchange_export');
        await tap(t, 'export_continue');
        expect(find.text(text), findsOneWidget);
        expect(files.saved, isEmpty);
        expect(io.created, isEmpty);
      });
    }

    testWidgets('password fields: no password-manager autofill (iOS: one-time-code type hides the Passwords bar)', (t) async {
      expect(passwordFieldAutofillHints(TargetPlatform.iOS), [AutofillHints.oneTimeCode]);
      expect(passwordFieldAutofillHints(TargetPlatform.android), isEmpty);
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      await tap(t, 'export_password');
      await tap(t, 'export_continue');
      for (final k in ['password_a', 'password_b']) {
        final f = t.widget<TextField>(find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(TextField)));
        expect(f.autofillHints, passwordFieldAutofillHints(defaultTargetPlatform), reason: k);
        expect(f.autofillHints, isNot(contains(AutofillHints.password)));
        expect([f.autocorrect, f.enableSuggestions], [false, false]);
        expect(f.obscureText, isTrue);
      }
      expect(find.byType(AutofillGroup), findsNothing);
    });

    testWidgets('a core without the container: no password box at all (no stale "not available" note)', (t) async {
      container = const PendingCoreContainer();
      await pumpButtons(t);
      await tap(t, 'exchange_export');
      expect(find.byKey(const ValueKey('export_password')), findsNothing);
      expect(find.textContaining('Not available in this version yet.'), findsNothing);
      expect(find.byKey(const ValueKey('export_kind_csv')), findsOneWidget);
    });
  });

  group('import', () {
    // 2026-12-13: exports are named "chobomaru-book-…" (the old name "chobo-book-…" is gone from new files); the
    // .chobo.zip extension and format stay for 1.0, and files made before the rename import exactly the same.
    for (final name in ['chobomaru-book-2027-04-10.chobo.zip', 'chobo-book-2027-04-10.chobo.zip']) {
      testWidgets('a file named $name imports the same way', (t) async {
        files.next = PickedFile(name, await bookFile());
        await pumpButtons(t);
        await tap(t, 'exchange_import');
        expect(find.text('Check before importing'), findsOneWidget);
        expect(find.text('Rows to add: 5'), findsOneWidget);
        await tap(t, 'import_confirm');
        expect(find.text('Imported 5 rows.'), findsOneWidget);
      });
    }

    // 2026-12-14: app_version is informational only. Files exported by earlier builds carry "0.1.0-poc" (the owner's
    // phone, test fixtures); they import exactly like files from 1.0.0.
    for (final v in ['0.1.0-poc', '1.0.0']) {
      testWidgets('a file made by app version $v imports the same way', (t) async {
        files.next = PickedFile('chobomaru-book-2027-04-10.chobo.zip', await bookFile(appVersion: v));
        await pumpButtons(t);
        await tap(t, 'exchange_import');
        expect(find.text('Check before importing'), findsOneWidget);
        expect(find.text('Rows to add: 5'), findsOneWidget);
        await tap(t, 'import_confirm');
        expect(find.text('Imported 5 rows.'), findsOneWidget);
      });
    }

    testWidgets('preview with the numbers, then Import; Undo returns the book to before', (t) async {
      final before = jsonEncode(store.st);
      files.next = PickedFile('chobo-book.chobo.zip', await bookFile());
      final app = await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('Check before importing'), findsOneWidget);
      expect(find.text('Rows to add: 5'), findsOneWidget);
      expect(find.text('Dates: Mar 1, 2027 to Mar 27, 2027'), findsOneWidget);
      expect(find.text('Total: ¥84,500'), findsOneWidget);
      expect(find.text('Marked as possible duplicates in the file: 0'), findsOneWidget);
      expect(find.textContaining('14 categories, 1 rules, 2 budgets, 5 payment methods, 2 fixed costs.'), findsOneWidget);
      expect(find.text('A receipt photographed again after a restore is not recognised as a duplicate.'), findsOneWidget);
      expect(find.byKey(const ValueKey('pv_no_details')), findsNothing, reason: 'every rows.json entry fits');
      expect(find.byKey(const ValueKey('pv_not_imported')), findsNothing, reason: 'nothing will be left out');
      expect(find.byKey(const ValueKey('pv_not_imported_list')), findsNothing);
      expect(jsonEncode(store.st), before, reason: 'the preview writes nothing');
      await tap(t, 'import_confirm');
      expect(find.text('Imported 5 rows.'), findsOneWidget);
      expect(find.byKey(const ValueKey('import_summary')), findsNothing, reason: 'nothing was left out: no summary dialog');
      expect(app.bookRevision.value, 1);
      expect((store.st['rows'] as List).length, 6, reason: '5 posted rows + the pending row from rows.json');
      await t.tap(find.text('Undo'));
      await t.pumpAndSettle();
      expect(find.text('Import undone.'), findsOneWidget);
      expect(jsonEncode(store.st), before);
      expect(io.created, isEmpty);
    });

    // core pass15g reports what the file's settings do (the dry run's `settings`, with apply_settings only, the same
    // as the import's); the preview says each non-empty part in a plain sentence, categories by their display names
    final applied = {
      'categories_added': ['treats', 'dining_out'],
      'categories_deleted': [
        {'id': 'treats', 'reassigned_to': 'food'}
      ],
      'deletes_skipped': [
        {'id': 'daily_goods', 'reason': 'in_use', 'uses': ['rows', 'budgets']},
        {'id': 'dining_out', 'reason': 'missing_target', 'reassigned_to': 'food'},
        {'id': 'food', 'reason': 'not_in_book'},
        {'id': 'treats', 'reason': 'some_new_reason'},
      ],
      'rows_refiled': 0, // the app never sends settings_deletes: force
      'budgets_added': 2,
      'budgets_replaced': 1,
      'budgets_removed': 0,
      'payment_methods_added': 1,
      'fixed_items_added': 0,
      'rules_added': 3,
      'something_new': 9, // unknown: no line
    };
    for (final (lang, lines) in [
      ('en', {
        'pv_set_categories_added': '2 categories added: Treats & snacks, Dining out',
        'pv_set_deleted_treats':
            "Category Treats & snacks is deleted (the file deletes it and this book does not use it). The file's entries in it go to Groceries.",
        'pv_set_kept_daily_goods': 'Category Household goods was deleted in the file but is used in this book: kept.',
        'pv_set_kept_dining_out': 'Category Dining out was deleted in the file, but Groceries, where its entries would go, is not here: kept.',
        'pv_set_kept_food': 'Category Groceries was deleted in the file; this book does not have it.',
        'pv_set_kept_treats': 'Category Treats & snacks was deleted in the file but is kept in this book.',
        'pv_set_budgets_added': '2 budgets added',
        'pv_set_budgets_replaced': '1 budget replaced',
        'pv_set_payment_methods_added': '1 payment method added',
        'pv_set_rules_added': '3 rules added',
      }),
      ('ja', {
        'pv_set_categories_added': '分類を2件追加します：嗜好品、外食費',
        'pv_set_deleted_treats': '分類「嗜好品」を削除します（ファイルで削除されていて、この家計簿では使われていません）。ファイルのその分類の記録は「食費」に入ります。',
        'pv_set_kept_daily_goods': '分類「日用雑貨」はファイルでは削除されていますが、この家計簿で使われているため残します。',
        'pv_set_kept_dining_out': '分類「外食費」はファイルでは削除されていますが、移し先の「食費」がこの家計簿にないため残します。',
        'pv_set_kept_food': '分類「食費」はファイルで削除されていますが、この家計簿にはありません。',
        'pv_set_kept_treats': '分類「嗜好品」はファイルでは削除されていますが、この家計簿では残します。',
        'pv_set_budgets_added': '予算を2件追加します',
        'pv_set_budgets_replaced': '予算を1件置き換えます',
        'pv_set_payment_methods_added': '支払い方法を1件追加します',
        'pv_set_rules_added': 'ルールを3件追加します',
      }),
    ]) {
      testWidgets('settings applied ($lang): one plain sentence per non-empty part, display names; then Import as previewed', (t) async {
        store.settingsApplied = applied;
        t.view.physicalSize = const Size(1200, 6000); // every line built (the preview is a lazy list)
        addTearDown(t.view.reset);
        files.next = PickedFile('chobo-book.chobo.zip', await bookFile());
        await pumpButtons(t, locale: Locale(lang));
        await tap(t, 'exchange_import');
        final shown = [
          for (final e in find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('pv_set_')).evaluate())
            ('${((e.widget as Text).key as ValueKey).value}', (e.widget as Text).data),
        ];
        expect(shown, [for (final e in lines.entries) (e.key, e.value)], reason: 'zero parts (rows_refiled, budgets_removed, fixed_items_added) and unknown keys give no line');
        for (final id in ['treats', 'dining_out', 'daily_goods']) {
          expect(find.textContaining(id), findsNothing, reason: 'never an id');
        }
        await tap(t, 'import_confirm');
        expect(store.importsWithSettings, 2, reason: 'the dry run and the import both brought the settings');
      });
    }

    test('settings read tolerantly: absent, wrong types, zero counts = nothing', () {
      expect(SettingsApplied.of(null).isEmpty, isTrue);
      expect(SettingsApplied.of('x').isEmpty, isTrue);
      expect(
          SettingsApplied.of({
            'categories_added': 'x',
            'categories_deleted': [3, {'reassigned_to': 'food'}],
            'deletes_skipped': [{'reason': 'in_use'}],
            'rows_refiled': -1,
            'budgets_added': 1.5,
            'rules_added': '3',
          }).isEmpty,
          isTrue);
      final s = SettingsApplied.of({'deletes_skipped': [{'id': 'x', 'reason': 'missing_target'}], 'rows_refiled': 2});
      expect([s.deletesSkipped.single.reason, s.deletesSkipped.single.reassignedTo, s.rowsRefiled], [SkipReason.missingTarget, null, 2]);
    });

    testWidgets('no settings reported (pass15f): no settings lines', (t) async {
      files.next = PickedFile('chobo-book.chobo.zip', await bookFile());
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.byKey(const ValueKey('pv_settings')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('pv_set_')), findsNothing);
    });

    testWidgets('Cancel on the preview changes nothing', (t) async {
      final before = jsonEncode(store.st);
      files.next = PickedFile('b.chobo.zip', await bookFile());
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      await tap(t, 'import_cancel');
      expect(jsonEncode(store.st), before);
      expect(store.undo.length, 1);
    });

    // core pass15e: a dry run whose import would refuse the file is rc 0 with will_refuse; the deferred (not yet
    // updated) book's "needs schema N" is one of them
    testWidgets('a book not updated yet: the preview says so plainly, offers no Import, and nothing is saved', (t) async {
      store.importNeedsSchema = 7;
      final before = jsonEncode(store.st);
      final undoBefore = store.undo.length;
      files.next = PickedFile('b.chobo.zip', await bookFile());
      final app = await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('This file cannot be imported yet: your book has not finished updating. Nothing was saved.'), findsOneWidget);
      expect(find.byKey(const ValueKey('import_confirm')), findsNothing, reason: 'no Import is offered');
      expect(find.textContaining('schema'), findsNothing);
      expect(find.textContaining('migration'), findsNothing);
      expect(find.byKey(const ValueKey('pv_rows')), findsNothing, reason: 'no "rows to add" for a file that will not be imported');
      await tap(t, 'import_close');
      expect(find.byType(ImportPreviewPage), findsNothing);
      expect(jsonEncode(store.st), before, reason: 'the dry run saved nothing');
      expect(store.undo.length, undoBefore);
      expect(store.calls.where((c) => c.startsWith('apply import')), isEmpty);
      expect(app.bookRevision.value, 0);
      expect(find.byType(SnackBar), findsNothing);
    });

    for (final lang in ['en', 'ja']) {
      testWidgets('refusal preview ($lang): one plain sentence per kind, no raw core text, no Import', (t) async {
        final raw = 'import: 1 line(s) cannot be read (line 4: no such date: 2026-13-45); nothing was imported. '
            'Fix them, or pass options.on_reject = "skip"';
        for (final kind in ImportRefusal.values) {
          final pv = ImportPreview(
            package: BookPackage(members: const {}, settings: const {}, meta: const {}),
            rows: 2, held: 0, rejected: 1, firstDate: '2026-12-06', lastDate: '2026-12-07', total: 1020,
            possibleDuplicates: 0, sameFile: false, settingsCounts: const {}, refusal: kind,
            notImported: kind == ImportRefusal.unreadableLines ? const [NotImported(file: 'csv', line: 4, code: NotImportedCode.badDate)] : const [],
          );
          await t.pumpWidget(ChoboMaterialApp(key: ValueKey('$lang$kind'), locale: Locale(lang), themeMode: ThemeMode.light, home: ImportPreviewPage(preview: pv)));
          await t.pumpAndSettle();
          final l = lookupAppLocalizations(Locale(lang));
          expect(find.text(importRefusalText(l, kind)), findsOneWidget, reason: '$kind');
          expect(find.byKey(const ValueKey('import_confirm')), findsNothing, reason: '$kind');
          expect(find.byKey(const ValueKey('import_close')), findsOneWidget);
          for (final bad in [raw, 'on_reject', 'schema', '2026-13-45', 'invalid_input', 'duplicate_event']) {
            expect(find.textContaining(bad), findsNothing, reason: '$kind $bad');
          }
          expect(find.byKey(const ValueKey('pv_not_imported_list')), kind == ImportRefusal.unreadableLines ? findsOneWidget : findsNothing);
        }
        final texts = {for (final k in ImportRefusal.values) importRefusalText(lookupAppLocalizations(Locale(lang)), k)};
        expect(texts, hasLength(ImportRefusal.values.length), reason: 'one sentence per kind');
      });
    }

    testWidgets('picker cancelled: nothing happens', (t) async {
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(files.picks, 1);
      expect(store.calls, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(io.created, isEmpty);
    });

    // core pass15b counts every imported line: no duplicate question on the preview, nothing decided on Import
    testWidgets('a book that has the same rows: no duplicate question; Import decides nothing', (t) async {
      store = await seededBook();
      files.next = PickedFile('b.chobo.zip', await bookFile());
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('Marked as possible duplicates in the file: 0'), findsOneWidget);
      expect(find.byKey(const ValueKey('pv_dups_hint')), findsNothing);
      expect(find.byType(RadioListTile<bool>), findsNothing);
      await tap(t, 'import_confirm');
      expect(store.calls.where((c) => c.startsWith('decide:')), isEmpty);
    });

    // core pass15c: entries that do not fit are left out and listed (never the whole file); the app says how many
    // in plain words and shows the list with a plain reason each, on request; nothing is saved by it
    for (final lang in ['en', 'ja']) {
      testWidgets('($lang) an import that left entries out: plain summary, the list with plain reasons, Undo still there', (t) async {
        const zip = ChoboZipFormat();
        final pkg = zip.decode(await bookFile());
        final rj = (jsonDecode(pkg.rowsJson!) as Map).cast<String, Object?>();
        final good = ((rj['pending'] as List).first as Map).cast<String, Object?>();
        files.next = PickedFile(
            'b.chobo.zip',
            zip.encode(BookPackage(members: {
              ...pkg.members,
              csvMember: '${pkg.csv.trimRight()}\r\nsomeday,食費,100,現金,,店,\r\n',
              rowsJsonMember: jsonEncode({...rj, 'pending': [{...good, 'category': 'no_such'}]}),
            }, settings: pkg.settings, meta: pkg.meta)));
        final app = FakeApp();
        await t.pumpWidget(AppScope(
          services: app,
          child: ChoboMaterialApp(locale: Locale(lang), themeMode: ThemeMode.light, home: const Scaffold(body: ExportImportButtons())),
        ));
        final before = jsonEncode(store.st);
        await tap(t, 'exchange_import');
        final en = lang == 'en';
        // core pass15d: the preview already says how many entries will be left out, with the list, BEFORE the
        // confirm; looking at it saves nothing
        expect(find.text(en ? '2 entries will not be imported.' : '2件は読み込みません。'), findsOneWidget);
        await tap(t, 'pv_not_imported_list');
        expect(find.byKey(const ValueKey('not_imported_list')), findsOneWidget);
        expect(find.text(en ? 'Entry not counted yet (no. 1)' : '未計上の項目（1件目）'), findsOneWidget);
        expect(find.text(en ? 'Line 7 of the sheet' : '表の7行目'), findsOneWidget);
        expect(find.textContaining(en ? 'will be left out' : '読み込みません'), findsOneWidget);
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('import_confirm')), findsOneWidget, reason: 'back on the preview, not imported');
        expect(jsonEncode(store.st), before, reason: 'nothing is saved before the confirm');
        expect(app.bookRevision.value, 0);
        final saves = files.saved.length;
        await tap(t, 'import_confirm');
        expect(find.byKey(const ValueKey('import_summary')), findsOneWidget);
        expect(find.text(en ? 'Imported 5 rows.' : '5行を読み込みました。'), findsOneWidget);
        expect(find.text(en ? '2 entries were not imported.' : '2件は読み込みませんでした。'), findsOneWidget);
        await tap(t, 'import_summary_list');
        expect(find.byKey(const ValueKey('not_imported_list')), findsOneWidget);
        expect(find.text(en ? 'Entry not counted yet (no. 1)' : '未計上の項目（1件目）'), findsOneWidget);
        expect(find.text(en ? 'It does not fit this book (a category, payment method, fixed cost, amount or rate).' : 'この家計簿に合いません（分類・支払方法・固定費・金額・レート）。'),
            findsOneWidget);
        expect(find.text(en ? 'Line 7 of the sheet' : '表の7行目'), findsOneWidget);
        expect(find.text(en ? 'The date cannot be read.' : '日付が読めません。'), findsOneWidget);
        // never the core's text: no section names, ids, quotes or the bad value
        final shown = [for (final w in t.widgetList<Text>(find.byType(Text))) w.data ?? ''].join('\n');
        for (final raw in ['rows_json', 'no_such', 'someday', 'category set', "'", 'unrecognised', 'pending', 'does_not_fit', 'bad_date']) {
          expect(shown, isNot(contains(raw)), reason: raw);
        }
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        expect(find.text(en ? 'Undo' : '元に戻す'), findsOneWidget, reason: 'the import is still one Undo away');
        expect(files.saved.length, saves, reason: 'the summary and the list save nothing');
        expect(io.created, isEmpty);
        expect(app.bookRevision.value, 1);
      });
    }

    // core pass15d: the recorded damaged export (11 of the 12 codes): each entry says where (a sheet line, the n-th
    // entry of a part of the file, a whole part) and why, in plain words, by code; never the core's reason text
    for (final lang in ['en', 'ja']) {
      testWidgets('($lang) the recorded pass15d list: one plain place and reason per code', (t) async {
        final rec = answer(recorded('pass15d')['damaged_import'])['not_imported'] as List;
        final entries = NotImported.listOf(rec);
        await t.pumpWidget(ChoboMaterialApp(locale: Locale(lang), themeMode: ThemeMode.light, home: NotImportedPage(entries: entries, preview: true)));
        await t.pumpAndSettle();
        final en = lang == 'en';
        final want = en
            ? [
                ('Entry not counted yet (no. 2)', 'It is in the file twice. The first one was used.'),
                ('Line details in the file (no. 2)', 'Its line is missing from the sheet (the file was cut short or edited).'),
                ('Line 5 of the sheet', 'The date cannot be read.'),
                ('Line 6 of the sheet', 'The amount cannot be read.'),
                ('Line 7 of the sheet', 'The claim mark (請求) cannot be read.'),
                ('Line 8 of the sheet', 'Its payment split cannot be read or does not add up.'),
                ('Entry not counted yet (no. 3)', 'Its currency is not one this book knows.'),
                ('Entry not counted yet (no. 4)', 'This entry is damaged or incomplete.'),
                ('Entry not counted yet (no. 5)', 'It does not fit this book (a category, payment method, fixed cost, amount or rate).'),
                ('All possible duplicates', 'This part of the file is damaged.'),
                ('Receipt details (no. 1)', 'The purchase was imported, but without its receipt details (they do not add up).'),
              ]
            : [
                ('未計上の項目（2件目）', 'ファイルに2回入っています。1つ目を使いました。'),
                ('行の詳細（2件目）', '表にこの行がありません（ファイルが途中で切れているか、編集されています）。'),
                ('表の5行目', '日付が読めません。'),
                ('表の6行目', '金額が読めません。'),
                ('表の7行目', '「請求」の欄が読めません。'),
                ('表の8行目', '支払いの内訳が読めないか、金額と合いません。'),
                ('未計上の項目（3件目）', 'この家計簿にない通貨です。'),
                ('未計上の項目（4件目）', 'この項目は壊れているか、足りないところがあります。'),
                ('未計上の項目（5件目）', 'この家計簿に合いません（分類・支払方法・固定費・金額・レート）。'),
                ('重複の可能性がある項目すべて', 'ファイルのこの部分が壊れています。'),
                ('レシートの明細（1件目）', '買い物は読み込みましたが、レシートの明細は合わないため入れていません。'),
              ];
        expect(entries, hasLength(want.length));
        for (final (i, (where, why)) in want.indexed) {
          final tile = find.byKey(ValueKey('not_imported_$i'));
          await t.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).first);
          expect(find.descendant(of: tile, matching: find.text(where)), findsOneWidget, reason: where);
          expect(find.descendant(of: tile, matching: find.text(why)), findsOneWidget, reason: why);
        }
        final shown = [for (final w in t.widgetList<Text>(find.byType(Text))) w.data ?? ''].join('\n');
        for (final e in rec) {
          expect(shown, isNot(contains((e as Map)['reason'] as String)));
        }
      });
    }

    testWidgets('the summary: purchases that only lost their receipt details are said apart from what was left out', (t) async {
      ImportResult result(List<String> codes) => ImportResult(
          added: 3,
          notImported: [for (final c in codes) NotImported(code: NotImportedCode.of(c))],
          duplicates: 0,
          held: 0,
          undoSteps: 1,
          undoLabel: null);
      await t.pumpWidget(ChoboMaterialApp(
          locale: const Locale('en'), themeMode: ThemeMode.light, home: Scaffold(body: ImportSummaryDialog(result: result(['artifact_details_invalid'])))));
      expect(find.byKey(const ValueKey('import_summary_not_imported')), findsNothing);
      expect(find.text('1 purchase came in without its receipt details.'), findsOneWidget);
      await t.pumpWidget(ChoboMaterialApp(
          locale: const Locale('ja'), themeMode: ThemeMode.light,
          home: Scaffold(body: ImportSummaryDialog(result: result(['bad_date', 'x_new', 'artifact_details_invalid', 'artifact_details_invalid'])))));
      expect(find.text('2件は読み込みませんでした。'), findsOneWidget);
      expect(find.text('2件の買い物は、レシートの明細なしで読み込みました。'), findsOneWidget);
    });

    Uint8List rezip(Uint8List zip, String member, List<int> Function(List<int>) change) {
      final out = Archive();
      for (final f in ZipDecoder().decodeBytes(zip).files) {
        final b = f.name == member ? change(f.readBytes()!) : f.readBytes()!;
        out.addFile(ArchiveFile(f.name, b.length, b));
      }
      return ZipEncoder().encodeBytes(out);
    }

    for (final (name, make, message) in <(String, Future<Uint8List> Function(Future<Uint8List>), String)>[
      ('wrong file', (_) async => Uint8List.fromList(utf8.encode('hello')), '“x.chobo.zip” is not a book file from this app. Nothing was changed.'),
      (
        'newer version',
        (f) async => rezip(await f, 'manifest.json',
            (b) => utf8.encode(jsonEncode({...(jsonDecode(utf8.decode(b)) as Map), 'format_version': 9}))),
        '“x.chobo.zip” was made by a newer version of this app. Update the app, then import it. Nothing was changed.'
      ),
      ('damaged member', (f) async => rezip(await f, 'book.csv', (b) => [...b, 0x0a]), '“x.chobo.zip” is damaged and cannot be imported. Nothing was changed.'),
      (
        'too deeply nested settings',
        (f) async {
          // listed with its own sha256: the file is whole, only nested too deeply
          final deep = utf8.encode('{"rules":${'[' * 5000}${']' * 5000}}');
          return rezip(rezip(await f, 'book-settings.json', (_) => deep), 'manifest.json', (b) {
            final m = jsonDecode(utf8.decode(b)) as Map;
            (m['members'] as Map)['book-settings.json'] = {'sha256': sha256.convert(deep).toString(), 'bytes': deep.length};
            return utf8.encode(jsonEncode(m));
          });
        },
        '“x.chobo.zip” is too large or too complex to import. Nothing was changed.'
      ),
    ]) {
      testWidgets('refused: $name, with one plain message', (t) async {
        files.next = PickedFile('x.chobo.zip', await make(bookFile()));
        await pumpButtons(t);
        await tap(t, 'exchange_import');
        expect(find.text(message), findsOneWidget);
        expect(find.text('Check before importing'), findsNothing);
        expect(store.calls, isEmpty);
      });
    }

    testWidgets('refused (ja): the file is named, too large in plain words, nothing written', (t) async {
      final deep = utf8.encode('{"rules":${'{"a":' * 80}1${'}' * 80}}');
      final z = rezip(rezip(await bookFile(), 'book-settings.json', (_) => deep), 'manifest.json', (b) {
        final m = jsonDecode(utf8.decode(b)) as Map;
        (m['members'] as Map)['book-settings.json'] = {'sha256': sha256.convert(deep).toString(), 'bytes': deep.length};
        return utf8.encode(jsonEncode(m));
      });
      files.next = PickedFile('家計簿.chobo.zip', z);
      await pumpButtons(t, locale: const Locale('ja'));
      await tap(t, 'exchange_import');
      expect(find.text('「家計簿.chobo.zip」は大きすぎるか複雑すぎるため、読み込めません。何も変更していません。'), findsOneWidget);
      expect(store.calls, isEmpty);
    });

    testWidgets('a file over the size limit is refused by its size, named, before anything is read', (t) async {
      files.next = PickedFile.tooLarge('huge.chobo.zip', 1 << 40);
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('“huge.chobo.zip” is too large or too complex to import. Nothing was changed.'), findsOneWidget);
      expect(store.calls, isEmpty);
    });

    testWidgets('the core refuses the dry run as over its limit (status 4): the file named, nothing saved', (t) async {
      store = _LimitStore();
      await store.op({'op': 'setup', 'book_start': '2027-01-01'});
      store.calls.clear();
      files.next = PickedFile('b.chobo.zip', await bookFile());
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('“b.chobo.zip” is too large or too complex to import. Nothing was changed.'), findsOneWidget);
      expect(find.byType(ImportPreviewPage), findsNothing);
    });

    for (final meta in <Map<String, Object?>>[
      {'created_utc': 20270410, 'app_version': '1.0'},
      {'created_utc': '2027-04-10T00:30:00Z', 'app_version': {'v': [1, {'x': 'y'}]}},
      {'created_utc': ['2027'], 'app_version': null},
      {'created_utc': 'not a date', 'app_version': 7},
    ]) {
      testWidgets('the preview never throws on odd manifest values: $meta', (t) async {
        final pv = ImportPreview(
          package: BookPackage(members: const {}, settings: const {}, meta: meta),
          rows: 1, held: 0, rejected: 0, firstDate: '2027-03-01', lastDate: '2027-03-01', total: 100,
          possibleDuplicates: 0, sameFile: false, settingsCounts: const {},
        );
        await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), themeMode: ThemeMode.light, home: ImportPreviewPage(preview: pv)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Rows to add: 1'), findsOneWidget);
      });
    }

    testWidgets('protected file: password asked only then; wrong -> retry; right -> preview', (t) async {
      files.next = PickedFile('b.chobo.enc', await bookFile(password: 'synthetic-pass-1'));
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('This file has a password'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('open_password')), 'wrong-pass');
      await tap(t, 'open_password_ok');
      expect(find.text('Wrong password, or the file is damaged. Try again.'), findsOneWidget);
      expect(find.text('wrong-pass'), findsNothing); // not prefilled on retry
      await t.enterText(find.byKey(const ValueKey('open_password')), 'synthetic-pass-1');
      await tap(t, 'open_password_ok');
      expect(find.text('Rows to add: 5'), findsOneWidget);
      expect(io.created, isEmpty);
    });

    testWidgets('protected file: empty / invalid password keep the dialog with their own message', (t) async {
      final c = FailingContainer([ExchangeProblem.emptyPassword, ExchangeProblem.invalidPassword]);
      container = c;
      files.next = PickedFile('b.chobo.enc', await bookFile(password: 'synthetic-pass-1'));
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      await tap(t, 'open_password_ok');
      expect(find.text('Enter the password.'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('open_password')), 'synthetic-pass-1');
      await tap(t, 'open_password_ok');
      expect(find.text('This password contains characters that cannot be used. Type it again.'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('open_password')), 'synthetic-pass-1');
      await tap(t, 'open_password_ok');
      expect(find.text('Rows to add: 5'), findsOneWidget);
      expect(c.opens, 3);
    });

    for (final (problem, text) in [
      (ExchangeProblem.noMemory, 'Not enough memory for the password step. Close other apps and try again.'),
      (ExchangeProblem.fileAccess, 'Could not read or write the temporary file. Check the free space and try again.'),
      (ExchangeProblem.containerFailed, 'The password step could not finish. Try again.'),
      (ExchangeProblem.newerFormat, '“b.chobo.enc” was made by a newer version of this app. Update the app, then import it. Nothing was changed.'),
      (ExchangeProblem.tooLarge, '“b.chobo.enc” is too large or too complex to import. Nothing was changed.'),
    ]) {
      testWidgets('protected file: ${problem.name} -> the dialog closes with one plain message, the book is untouched', (t) async {
        container = FailingContainer([problem]);
        files.next = PickedFile('b.chobo.enc', await bookFile(password: 'synthetic-pass-1'));
        await pumpButtons(t);
        await tap(t, 'exchange_import');
        await t.enterText(find.byKey(const ValueKey('open_password')), 'synthetic-pass-1');
        await tap(t, 'open_password_ok');
        expect(find.text(text), findsOneWidget);
        expect(find.byKey(const ValueKey('open_password')), findsNothing);
        expect(store.calls, isEmpty);
      });
    }

    testWidgets('protected file, Japanese: wrong password message', (t) async {
      files.next = PickedFile('b.chobo.enc', await bookFile(password: 'synthetic-pass-1'));
      await t.pumpWidget(AppScope(
        services: FakeApp(),
        child: ChoboMaterialApp(locale: const Locale('ja'), themeMode: ThemeMode.light, home: const Scaffold(body: ExportImportButtons())),
      ));
      await tap(t, 'exchange_import');
      await t.enterText(find.byKey(const ValueKey('open_password')), 'wrong-pass');
      await tap(t, 'open_password_ok');
      expect(find.text('パスワードが違うか、ファイルが壊れています。もう一度入力してください。'), findsOneWidget);
    });

    testWidgets('plain file: no password prompt', (t) async {
      files.next = PickedFile('b.chobo.zip', await bookFile());
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('This file has a password'), findsNothing);
      expect(find.text('Rows to add: 5'), findsOneWidget);
    });

    testWidgets('protected file: Cancel at the password leaves nothing', (t) async {
      files.next = PickedFile('b.chobo.enc', await bookFile(password: 'synthetic-pass-1'));
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      await tap(t, 'open_password_cancel');
      expect(store.calls, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(io.created, isEmpty);
    });

    testWidgets('protected file while the core cannot open it yet: one plain message', (t) async {
      container = const PendingCoreContainer();
      files.next = PickedFile('b.chobo.enc', await bookFile(password: 'synthetic-pass-1'));
      await pumpButtons(t);
      await tap(t, 'exchange_import');
      expect(find.text('This file has a password. This version of the app cannot open password-protected files yet.'), findsOneWidget);
    });
  });

  testWidgets('preview page: a foreign currency is its own plain line, never 0 or blank', (t) async {
    final pv = ImportPreview(
      package: BookPackage(members: const {}, settings: const {}, meta: const {}),
      rows: 3, held: 0, rejected: 0, firstDate: '2027-03-01', lastDate: '2027-03-10', total: 2500,
      foreignTotals: const {'USD': '12.34', 'EUR': '5.00'}, possibleDuplicates: 0, sameFile: false, settingsCounts: const {},
    );
    await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), themeMode: ThemeMode.light, home: ImportPreviewPage(preview: pv)));
    await t.pumpAndSettle();
    expect(find.text('Total: ¥2,500'), findsOneWidget);
    expect(find.text('plus USD 12.34, not converted'), findsOneWidget);
    expect(find.text('plus EUR 5.00, not converted'), findsOneWidget);
  });

  for (final (lang, one, many, rephoto) in [
    ('en', '1 row will be restored without its details.', '4 rows will be restored without their details.',
        'A receipt photographed again after a restore is not recognised as a duplicate.'),
    ('ja', '1件は詳細なしで復元されます。', '4件は詳細なしで復元されます。', '復元後にもう一度撮影したレシートは、重複として認識されません。'),
  ]) {
    testWidgets('preview page ($lang): rows restored without details, and the re-photo small print', (t) async {
      ImportPreview pv(int n) => ImportPreview(
            package: BookPackage(members: const {}, settings: const {}, meta: const {}),
            rows: 5, held: 0, rejected: 0, firstDate: '2027-03-01', lastDate: '2027-03-10', total: 2500,
            possibleDuplicates: 0, sameFile: false, settingsCounts: const {}, restored: 5 - n, restoredWithoutDetails: n,
          );
      for (final (n, text) in [(0, null), (1, one), (4, many)]) {
        await t.pumpWidget(ChoboMaterialApp(key: ValueKey(n), locale: Locale(lang), themeMode: ThemeMode.light, home: ImportPreviewPage(preview: pv(n))));
        await t.pumpAndSettle();
        expect(find.text(rephoto), findsOneWidget);
        if (text == null) {
          expect(find.byKey(const ValueKey('pv_no_details')), findsNothing);
        } else {
          expect(find.text(text), findsOneWidget);
        }
      }
    });
  }

  // 1.0: the file never carries the receipt photos; the export dialog and the import preview say so plainly.
  for (final (lang, sentence) in [('en', 'Receipt photos are not included in the file.'), ('ja', 'レシートの写真はファイルに含まれません。')]) {
    testWidgets('($lang) the export dialog and the import preview say the photos are not in the file', (t) async {
      store = await seededBook();
      await pumpButtons(t, locale: Locale(lang));
      await tap(t, 'exchange_export');
      expect(find.byKey(const ValueKey('export_no_photos')), findsOneWidget);
      expect(find.text(sentence), findsOneWidget);
      await t.tap(find.text(lang == 'en' ? 'Cancel' : 'キャンセル'));
      await t.pumpAndSettle();
      expect(files.saved, isEmpty);

      final pv = ImportPreview(
        package: BookPackage(members: const {}, settings: const {}, meta: const {}),
        rows: 3, held: 0, rejected: 0, firstDate: '2027-03-01', lastDate: '2027-03-10', total: 2500,
        possibleDuplicates: 0, sameFile: false, settingsCounts: const {},
      );
      await t.pumpWidget(ChoboMaterialApp(key: ValueKey('pv$lang'), locale: Locale(lang), themeMode: ThemeMode.light, home: ImportPreviewPage(preview: pv)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('pv_no_photos')), findsOneWidget);
      expect(find.text(sentence), findsOneWidget);
    });
  }

  testWidgets('an import running is a long wait (the mascot); an export keeps the thin bar', (t) async {
    await pumpButtons(t);
    final s = t.state<ExportImportButtonsState>(find.byType(ExportImportButtons));
    final e = t.element(find.byType(ExportImportButtons));
    s
      ..progress = true
      ..importing = true;
    e.markNeedsBuild();
    await t.pump();
    expect(find.byKey(const ValueKey('import_wait')), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    s.importing = false;
    e.markNeedsBuild();
    await t.pump();
    expect(find.byKey(const ValueKey('import_wait')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    s.progress = false;
    e.markNeedsBuild();
    await t.pump();
  });

  testWidgets('Settings shows the Export / Import buttons only when exchangeEnabled', (t) async {
    t.view.physicalSize = const Size(1179, 6000);
    addTearDown(t.view.reset);
    final f = FakeApp();
    await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: const Locale('en'), themeMode: ThemeMode.light, home: SettingsScreen(s: f))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('exchange_export')), exchangeEnabled ? findsOneWidget : findsNothing);
    expect(find.byKey(const ValueKey('exchange_import')), exchangeEnabled ? findsOneWidget : findsNothing);
    expect(find.byKey(const ValueKey('export')), findsNothing, reason: 'the data-set zip is in Developer');
  });
}

/// A core that refuses every import as over its limit (status 4 LIMIT, code too_deep), as pass15i does.
class _LimitStore extends FakeExchangeStore {
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    if (e['source'] == 'import') throw ChoboError(4, '{"code":"too_deep","message":"nested too deeply","status":4}');
    return super.apply(e);
  }
}
