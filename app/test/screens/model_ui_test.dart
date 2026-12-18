// UI of the model on this phone (2026-12-12): the Settings switch / Delete / Remove add-on, Get the model
// with the space tips, the review screen in no-AI mode, Chat's "needs the AI model" note, and the Delete
// entry points for one scan (review screen, Scan history result page, Book edit page).

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/chat/chat_screen.dart';
import 'package:chobomaru/screens/settings/model_section.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/result_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/record_nav.dart' as nav;

import 'book/book_fakes.dart' as book;
import 'chat/chat_fakes.dart';

class FakeModel extends ChangeNotifier implements ModelFileServices {
  @override
  bool modelEnabled = true;
  @override
  bool modelPresent = true;
  @override
  bool modelLoaded = true;
  @override
  bool modelLoading = false;
  @override
  int? modelSize = kModelBytes;
  @override
  int? adapterBytes = kAdapterBytes;
  @override
  int? freeBytes = 40 * 1000 * 1000 * 1000;
  final calls = <String>[];
  SpaceCheck? space;
  String? picked;

  @override
  Future<void> setModelEnabled(bool on) async {
    calls.add('enabled:$on');
    modelEnabled = on;
    if (!on) modelLoaded = false;
    notifyListeners();
  }

  @override
  Future<int?> refreshFreeSpace() async => freeBytes;
  @override
  Future<SpaceCheck> spaceFor(ModelSource source) async => space ?? SpaceCheck.forFetch(free: freeBytes, twoCopies: source is FilesSource);
  @override
  int get modelFilesBytes => kModelBytes + kAdapterBytes;
  @override
  Future<void> deleteModelFiles() async {
    calls.add('delete');
    modelPresent = false;
    modelLoaded = false;
    adapterBytes = null;
    notifyListeners();
  }

  @override
  Future<void> removeAdapter() async {
    calls.add('remove_adapter');
    adapterBytes = null;
    notifyListeners();
  }

  @override
  Future<ImportResult> importModel(String pickedPath, {void Function(int done, int total)? onProgress, Future<void>? cancel}) async {
    calls.add('import:$pickedPath');
    onProgress?.call(kModelBytes ~/ 2, kModelBytes);
    return const ImportResult(ImportEnd.done, sha256: kModelSha256, bytes: kModelBytes);
  }

  @override
  Future<void> recheckModel() async => calls.add('recheck');
}

Widget wrap(Widget home, {AppServices? services}) => AppScope(
      services: services ?? FakeServices(),
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

/// Chat-fake services that also delete scans (records the calls).
class ScanApp extends FakeServices implements ScanDeleteServices {
  ScanLink link = const ScanLink();
  final calls = <String>[];
  @override
  Future<ScanLink> scanLink(Processed it) async => link;
  @override
  Future<ScanDeleteResult> deleteScan(Processed it, {required ScanLink link, required bool removeRow}) async {
    calls.add('delete:${removeRow ? 'row' : 'scan'}');
    return ScanDeleteResult(folderDeleted: true, rowDeleted: removeRow);
  }

  @override
  Future<void> undoRowDelete() async => calls.add('undo');
}

class OffServices extends FakeServices {
  @override
  bool get modelEnabled => false;
}

Processed _done(Map<String, Object?> result, {bool history = false}) => Processed('/nonexistent/r.jpg', datasetDir: '/nonexistent/dataset/20261211T093000Z-0123abcd', history: history)
  ..stage = ProcessStage.done
  ..status = '${result['decision']}'
  ..result = result;

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(393 * 3, 852 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

void main() {
  testWidgets('Settings: the switch shows size and free space; off/on; Delete and Remove add-on ask first', (t) async {
    phone(t);
    final m = FakeModel();
    await t.pumpWidget(wrap(Scaffold(body: ListView(children: [ModelSection(m: m)]))));
    await t.pump();
    expect(find.text('AI model on this phone'), findsOneWidget);
    expect(find.textContaining('Model 3.1 GB · 40.0 GB free on this phone'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('model_switch')));
    await t.pump();
    expect(m.calls, ['enabled:false']);
    expect(find.byKey(const ValueKey('model_off_note')), findsOneWidget);
    expect(m.modelPresent, isTrue); // the switch never deletes
    await t.tap(find.byKey(const ValueKey('model_switch')));
    await t.pump();
    expect(m.calls.last, 'enabled:true');

    await t.tap(find.byKey(const ValueKey('adapter_remove')));
    await t.pumpAndSettle();
    expect(find.text('Remove the student add-on?'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('adapter_remove_confirm')));
    await t.pumpAndSettle();
    expect(m.calls.last, 'remove_adapter');

    expect(find.text('Delete model file (frees 3.2 GB)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('model_delete')));
    await t.pumpAndSettle();
    expect(find.textContaining('Your receipts, their photos and the book stay.'), findsOneWidget);
    expect(find.textContaining('the saved prompt states'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(m.calls, isNot(contains('delete')));
    await t.tap(find.byKey(const ValueKey('model_delete')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('model_delete_confirm')));
    await t.pumpAndSettle();
    expect(m.calls.last, 'delete');
    // afterwards: off, "not on this phone", Get the model
    expect(find.textContaining('Not on this phone yet'), findsOneWidget);
    expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('model_switch'))).value, isFalse);
    expect(find.byKey(const ValueKey('model_get')), findsOneWidget);
  });

  // Regression (Settings gap): "Check again" stood alone, unexplained. One plain line says what it does.
  for (final (lang, hint) in [
    ('en', '“Check again” looks for the model file on this phone again, for example after you copied it.'),
    ('ja', '「もう一度確認」は、モデルファイルがこの端末にあるかを確かめ直します。コピーした後などに使います。'),
  ]) {
    testWidgets('($lang) "Check again" has one plain line saying what it does, present or not', (t) async {
      phone(t);
      final m = FakeModel();
      for (final present in [true, false]) {
        m.modelPresent = present;
        await t.pumpWidget(AppScope(
          services: FakeServices(),
          child: MaterialApp(
            key: ValueKey('$lang$present'),
            locale: Locale(lang),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: ListView(children: [ModelSection(m: m)])),
          ),
        ));
        await t.pump();
        expect(find.byKey(const ValueKey('recheck')), findsOneWidget);
        expect(find.text(hint), findsOneWidget);
      }
      await t.tap(find.byKey(const ValueKey('recheck')));
      expect(m.calls.last, 'recheck');
    });
  }

  testWidgets('the model loading is a long wait: the mascot (still under Reduce Motion), no bar', (t) async {
    phone(t);
    final m = FakeModel()..modelLoaded = false;
    await t.pumpWidget(wrap(Scaffold(body: ListView(children: [ModelSection(m: m)]))));
    await t.pump();
    expect(find.byKey(const ValueKey('model_loading_wait')), findsNothing);
    m
      ..modelLoading = true
      ..notifyListeners();
    await t.pump();
    expect(find.byKey(const ValueKey('model_loading_wait')), findsOneWidget);
    expect(find.byKey(const ValueKey('brand_progress_loop')), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    // Reduce Motion: the still
    await t.pumpWidget(wrap(Scaffold(
        body: Builder(
            builder: (c) => MediaQuery(
                data: MediaQuery.of(c).copyWith(disableAnimations: true), child: ListView(children: [ModelSection(m: m)]))))));
    await t.pump();
    expect(find.byKey(const ValueKey('brand_progress_still')), findsOneWidget);
    m
      ..modelLoading = false
      ..notifyListeners();
    await t.pump();
    expect(find.byKey(const ValueKey('model_loading_wait')), findsNothing);
  });

  testWidgets('Get the model: cable told truthfully; space tips: tight -> Continue / Not now, short -> no attempt', (t) async {
    t.view.physicalSize = const Size(393 * 3, 1400 * 3); // the whole page at once (taps on the tip buttons)
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final m = FakeModel()..modelPresent = false;
    var picks = 0;
    Future<String?> pick() async {
      picks++;
      return '/tmp/Inbox/gemma.gguf';
    }

    await t.pumpWidget(wrap(GetModelPage(m: m, pickFile: pick)));
    await t.pump();
    expect(find.textContaining('copied by cable from the Mac'), findsOneWidget);
    // not enough: the tip says how much to free; the picker never opens
    m.space = SpaceCheck.forFetch(free: 5 * 1000 * 1000 * 1000, twoCopies: true);
    await t.tap(find.byKey(const ValueKey('import_files')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('space_short')), findsOneWidget);
    expect(find.textContaining('Free at least'), findsOneWidget);
    expect(picks, 0);
    // tight: Not now hides it; Continue opens the picker and copies
    final need = SpaceCheck.forFetch(free: 0, twoCopies: true).need;
    m.space = SpaceCheck.forFetch(free: need + 100 * 1000 * 1000, twoCopies: true);
    await t.tap(find.byKey(const ValueKey('import_files')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('space_tight')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('space_not_now')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('space_tight')), findsNothing);
    expect(picks, 0);
    await t.tap(find.byKey(const ValueKey('import_files')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('space_continue')));
    await t.pumpAndSettle();
    expect(picks, 1);
    expect(m.calls.last, 'import:/tmp/Inbox/gemma.gguf');
    expect(find.text('Model imported and checked. It is loading now.'), findsOneWidget);
    // clearly enough: straight to the picker, no tip
    m.space = SpaceCheck.forFetch(free: 100 * 1000 * 1000 * 1000, twoCopies: true);
    await t.tap(find.byKey(const ValueKey('import_files')));
    await t.pumpAndSettle();
    expect(picks, 2);
    expect(find.byKey(const ValueKey('space_tight')), findsNothing);
  });

  testWidgets('review screen in no-AI mode: code-filled date and registration number, the rest to type', (t) async {
    phone(t);
    final r = codeOnlyResult({
      'date_iso': '2026-05-28',
      'date_flagged': false,
      'receipt': {'registration_number': 'T1234567890123'},
      'registration_number_source': 'code',
      'registration_line': 5,
    });
    await t.pumpWidget(wrap(CorrectionPage(item: _done(r), useBookStore: false)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('decision_no_ai')), findsOneWidget);
    expect(await nav.fieldText(t, 'date'), '2026-05-28');
    expect(await nav.fieldText(t, 'total'), '');
    expect(await nav.fieldText(t, 'merchant'), '');
    expect(await nav.fieldText(t, 'registration'), 'T1234567890123');
  });

  testWidgets('Chat with the switch off: a plain note and a shortcut to the switch (Settings tab)', (t) async {
    final s = OffServices();
    await t.pumpWidget(wrap(ChatScreen(backend: FakeBackend(), book: FakeBook()), services: s));
    await t.pump();
    expect(find.text('Chat needs the AI model. It is off or not on this phone yet.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('chat_model_settings')));
    expect(s.tabRequest.value, 4);
  });

  testWidgets('Delete on a past scan (Scan history): the linked book row question (default yes), then Undo', (t) async {
    phone(t);
    final s = ScanApp()..link = const ScanLink(rowId: 'row-7', eventId: 'r-1', store: 'パン工房こむぎ', amount: 680, date: '2026-03-31');
    final it = _done({'decision': 'accept', 'date_iso': '2026-03-31', 'receipt': {'merchant': 'パン工房こむぎ', 'total': 680}}, history: true);
    Object? popped = 'none';
    await t.pumpWidget(wrap(
        Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () async => popped = await Navigator.of(c).push<Object?>(MaterialPageRoute<Object?>(builder: (_) => ResultPage(item: it))),
                    child: const Text('open')))),
        services: s));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.dragUntilVisible(find.byKey(const ValueKey('scan_delete')), find.byType(ListView).first, const Offset(0, -300));
    await t.tap(find.byKey(const ValueKey('scan_delete')));
    await t.pumpAndSettle();
    expect(find.textContaining('Deleting the photo cannot be undone.'), findsOneWidget);
    expect(find.textContaining('It was saved to the book: パン工房こむぎ ¥680'), findsOneWidget);
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('scan_delete_row'))).value, isTrue);
    await t.tap(find.byKey(const ValueKey('scan_delete_confirm')));
    await t.pumpAndSettle();
    expect(s.calls, ['delete:row']);
    expect(popped, {'deleted': true});
    expect(find.text('Scan deleted and removed from the book.'), findsOneWidget);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(s.calls.last, 'undo');
  });

  testWidgets('the review screen has no Delete, only Discard under More (a scan is deleted from Scan history)', (t) async {
    phone(t);
    final s = ScanApp()..link = const ScanLink(rowId: 'row-7', eventId: 'r-1', store: 'Shop', amount: 680, date: '2026-03-31');
    final it = _done({'decision': 'accept', 'date_iso': '2026-03-31', 'receipt': {'merchant': 'Shop', 'total': 680}});
    await t.pumpWidget(wrap(CorrectionPage(item: it, useBookStore: false), services: s));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan_delete')), findsNothing);
    await t.tap(find.byKey(const ValueKey('more')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('discard')), findsOneWidget);
    expect(find.byKey(const ValueKey('scan_delete')), findsNothing);
    expect(find.byKey(const ValueKey('detail-delete')), findsNothing);
    expect(s.calls, isEmpty);
  });

  testWidgets('Delete on the Book edit page: confirm, delete_row, back to the list with Undo', (t) async {
    phone(t);
    final l = book.FakeLedger.load();
    final s = book.FakeServices();
    await t.pumpWidget(book.bookApp(BookScreen(source: l, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)), services: s));
    await t.pumpAndSettle();
    final id = l.firstOf('2027-03')['row_id'] as String;
    await t.tap(find.byKey(Key('book-row-$id')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('detail-edit')));
    await t.pumpAndSettle();
    await t.dragUntilVisible(find.byKey(const Key('manual-delete')), find.byType(ListView).first, const Offset(0, -300));
    await t.tap(find.byKey(const Key('manual-delete')));
    await t.pumpAndSettle();
    expect(find.text('Delete this entry?'), findsOneWidget);
    await t.tap(find.byKey(const Key('manual-delete-confirm')));
    await t.pumpAndSettle();
    expect(l.deleted, [id]);
    expect(find.text('Entry deleted.'), findsOneWidget);
    expect(find.byKey(Key('book-row-$id')), findsNothing);
    await t.tap(find.text('Undo'));
    await t.pumpAndSettle();
    expect(l.undone, 1);
    expect(find.byKey(Key('book-row-$id')), findsOneWidget);
  });
}
