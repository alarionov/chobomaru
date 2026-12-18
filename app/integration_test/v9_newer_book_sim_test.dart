// v9 "newer book" journey, iOS simulator (tmp/v9-scripts/upgrade-v9-sim.sh stage newer): the container holds a book
// whose schema is newer than this core (out/v9-books/v11: a copy of a v8b-made book with PRAGMA user_version 11;
// core pass15g refuses it with schema_too_new on every open). Launched as a user does (no prefs set by the test):
//  - the app says so: NewerBookPanel ("newer_book_text", shellNewerBook) instead of the book;
//  - dev variant: the sentence on every book tab (Scan, Book, Summary, Chat when built), Settings reachable;
//  - store variant (--dart-define=CHOBO_STORE=true): the panel full screen, no tab bar, no Reset book anywhere;
//  - nothing touches the book: the host compares book.sqlite's sha256 before and after (and after the relaunch, n2);
//    the test also hashes it before and after its own run.
// Synthetic book only.
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/build_flags.dart' show kStoreBuild;
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show runApp;
import 'package:path_provider/path_provider.dart';

import 'onboarding_skip.dart';
import 'v8_common.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'n1');

String? shaOf(File f) => f.existsSync() ? sha256.convert(f.readAsBytesSync()).toString() : null;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V9NEW';

  testWidgets('v9 newer book $stage (store=$kStoreBuild)', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final bookFile = File('${docs.path}/book/book.sqlite');
    final sha0 = shaOf(bookFile);
    log('BOOK before sha256=$sha0 bytes=${bookFile.existsSync() ? bookFile.lengthSync() : null}');
    check(sha0 != null, 'the newer book is in the container');

    final m = AppModel();
    await m.readSettings();
    runApp(ChoboApp(model: m, imageSource: ScriptedSource()));
    await waitFor(t, () => !m.bookOpening && m.root != null, 'book open attempt', seconds: 300);
    // the introduction may cover the shell on a fresh container; skip it when shown (no-op otherwise)
    await skipOnboarding(t);
    await waitFor(t, () => m.bookTooNew.value, 'newer-book state', seconds: 30, must: false);
    await idle(t, 1500);
    check(m.bookTooNew.value, 'the app knows the book is from a newer app (schema_too_new)');
    check(BookStore.current == null, 'no book is open');
    // n2 relaunches on the tab n1 ended on (last_tab): Settings carries no sentence (it is the way out), so the
    // launch check applies when the app opens on another tab; the per-tab checks below cover every tab.
    final lastTab = m.settings.values['last_tab'];
    log('LAUNCH last_tab=$lastTab sentence=${has('newer_book_text')}');
    if (lastTab != 4) check(has('newer_book_text'), 'the sentence is shown at launch');
    await shot(t, '$stage-01-launch');

    if (kStoreBuild) {
      check(!has('tab_book') && !has('tab_settings'), 'store: the panel is full screen (no tab bar)');
      check(!has('reset_book'), 'store: no Reset book');
    } else {
      for (final tab in ['tab_scan', 'tab_book', 'tab_summary', 'tab_chat']) {
        if (!has(tab)) {
          log('tab $tab not built');
          continue;
        }
        await tapKey(t, tab, settleMs: 1000);
        check(has('newer_book_text'), 'dev: the sentence on $tab');
        await shot(t, '$stage-02-$tab');
      }
      await tapKey(t, 'tab_settings', settleMs: 1200);
      check(find.byType(HomePage).evaluate().isNotEmpty, 'dev: Settings reachable');
      log('dev: reset_book present=${has('reset_book')} (developer-only, not tapped)');
      await shot(t, '$stage-03-settings');
    }
    await idle(t, 1500);
    final sha1 = shaOf(bookFile);
    log('BOOK after sha256=$sha1');
    check(sha1 == sha0, 'book.sqlite unchanged during the run');
    final names = Directory('${docs.path}/book').listSync().map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last).toList()..sort();
    log('BOOK folder $names');
    check(!names.any((n) => n.contains('old-schema') || n.contains('pre-migration')), 'no copy aside, no migration backup');
    endRun('newer-$stage');
    expect(failures, isEmpty);
  });
}
