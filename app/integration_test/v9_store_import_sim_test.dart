// v9 STORE variant: a book exported by the v8b test app is imported into a FRESH install of the store app
// (bundle id ai.kmgn.chobomaru, its own empty container). The owner's real migration path: v8b Settings > Export
// (with password) -> the .chobo.enc / .chobo.zip -> store app Settings > Import -> preview (dry run, writes
// nothing) -> Import (the same event, with apply_settings) -> one undo step.
//
// The file comes from the host: the store build's own picker is the system document picker (file_picker,
// SystemFileGateway), which a Flutter journey cannot drive. As in s7io/s11pw, `exchangeFiles` is replaced by a
// gateway whose pick() returns the staged file's bytes; everything after pick() is the store build's real code
// (password dialog, decrypt in the core container, dry run, preview page, confirm). A simulator app can read a
// Mac path, so the file stays where the host put it.
//
// Run (Mac; a fresh simulator, the app NOT installed before; nothing on the phone is touched):
//   CHOBO_STORE_BUILD=YES flutter --suppress-analytics test integration_test/v9_store_import_sim_test.dart -d <udid> \
//     --dart-define=CHOBO_STORE=true --dart-define=CHOBO_V8B_EXPORT=<abs path to the v8b export> \
//     [--dart-define=CHOBO_V8B_PASSWORD=<its password>] [--dart-define=CHOBO_V8B_EXPECT=<abs path of a JSON>]
// CHOBO_STORE_BUILD=YES is the Xcode half of the store switch (bundle id ai.kmgn.chobomaru); without it the
// Runner phase "Check store bundle id" stops the build.
// CHOBO_V8B_EXPECT (optional): {"month_totals": {"YYYY-MM": <JPY>, ...}} read on the v8b side (its Summary). Without
// it the oracle is the file's own book.csv (posted rows, 日付 / 金額).
// Asserts: per-month totals, the photo state (receipts keep their artifact; the photo files do not travel),
// budgets (null budgets included), rules, fixed items, categories and groups, payment methods, and the other
// settings that travel (book-settings.json). Logs what does not travel: photos, model files, app-local
// settings (settings.json), the data set, the v8b undo history. Log lines: "CHOBO_V9IMPORT ...".
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const exportPath = String.fromEnvironment('CHOBO_V8B_EXPORT');
const exportPassword = String.fromEnvironment('CHOBO_V8B_PASSWORD');
const expectPath = String.fromEnvironment('CHOBO_V8B_EXPECT');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 2);

// ignore: avoid_print
void log(String s) => print('CHOBO_V9IMPORT $s');

final failures = <String>[];
void check(bool ok, String what) {
  log('${ok ? 'PASS' : 'FAIL'} $what');
  if (!ok) failures.add(what);
}

/// The document picker's stand-in: returns the staged file once.
class StagedFile implements FileGateway {
  StagedFile(this.next);
  PickedFile? next;
  @override
  Future<PickedFile?> pick() async {
    final n = next;
    next = null;
    return n;
  }

  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async => null;
}

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 120}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timeout waiting for $what');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<void> shot(WidgetTester t, String name) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 500);
  // ignore: avoid_print
  print('CHOBO_SHOT $name');
  await idle(t, holdSec * 1000);
}

Future<void> tapKey(WidgetTester t, String key, {int settleMs = 800}) async {
  if (find.byKey(ValueKey(key)).evaluate().isEmpty) await reveal(t, key);
  final f = find.byKey(ValueKey(key)).first;
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await idle(t, settleMs);
}

bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

/// One CSV line (quotes, doubled quotes, commas inside quotes).
List<String> csvFields(String line) {
  final out = <String>[];
  final b = StringBuffer();
  var q = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (q) {
      if (c == '"' && i + 1 < line.length && line[i + 1] == '"') {
        b.write('"');
        i++;
      } else if (c == '"') {
        q = false;
      } else {
        b.write(c);
      }
    } else if (c == '"') {
      q = true;
    } else if (c == ',') {
      out.add(b.toString());
      b.clear();
    } else {
      b.write(c);
    }
  }
  out.add(b.toString());
  return out;
}

/// Per-month JPY totals of book.csv (日付, カテゴリ, 金額, ...): rows with a YYYY-MM-DD date and a whole-yen amount.
(Map<String, int>, int) csvMonthTotals(String csv) {
  final totals = <String, int>{};
  var skipped = 0;
  final lines = csv.replaceAll('﻿', '').split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
  for (final l in lines.skip(1)) {
    final f = csvFields(l);
    final date = RegExp(r'^(\d{4}-\d{2})-\d{2}$').firstMatch(f.first.trim());
    final amount = f.length > 2 ? int.tryParse(f[2].replaceAll(RegExp(r'[,¥\s]'), '')) : null;
    if (date == null || amount == null) {
      skipped++;
      continue;
    }
    totals.update(date[1]!, (v) => v + amount, ifAbsent: () => amount);
  }
  return (totals, skipped);
}

Map<String, int> bookMonthTotals(List<Map<String, Object?>> rows) {
  final totals = <String, int>{};
  for (final r in rows) {
    if (r['state'] != 'live' || r['status'] != 'posted') continue;
    final d = '${r['date'] ?? ''}';
    final a = r['amount_jpy'];
    if (d.length < 7 || a is! num) continue;
    totals.update(d.substring(0, 7), (v) => v + a.toInt(), ifAbsent: () => a.toInt());
  }
  return totals;
}

String canon(Object? v) => jsonEncode(v);
List<Object?> rulesWithoutCreated(Object? rules) => [for (final r in (rules as List? ?? const [])) {...(r as Map)}..remove('created')];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('v9 store: import a v8b export into a fresh store install', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    check(kStoreBuild, 'built with --dart-define=CHOBO_STORE=true');
    check(exportPath.isNotEmpty && File(exportPath).existsSync(), 'staged v8b export at CHOBO_V8B_EXPORT ($exportPath)');
    if (failures.isNotEmpty) fail('setup: ${jsonEncode(failures)}');
    final bytes = File(exportPath).readAsBytesSync();
    final name = exportPath.split('/').last;

    final m = AppModel();
    await m.readSettings();
    runApp(ChoboApp(model: m));
    await t.pump();
    await waitFor(t, () => BookStore.current != null && !m.bookOpening && m.root != null, 'book open', seconds: 300);
    final introShown = await skipOnboarding(t);
    log('FRESH introduction_shown=$introShown (a new container: onboarding_done does not travel)');
    final root = m.root!;
    final book = BookStore.current!;
    final store = BookStoreExchange(book);
    Future<List<Map<String, Object?>>> rows() => store.opList({'op': 'rows', 'all': true});

    final rows0 = await rows();
    check(rows0.where((r) => r['state'] == 'live').isEmpty, 'fresh store install: the book is empty');

    // ---- the file as the store app reads it (same code as the Import button)
    final x = defaultExchange(m)!;
    final picked = PickedFile(name, bytes);
    final protected = x.isProtected(picked);
    log('FILE name=$name bytes=${bytes.length} protected=$protected');
    check(!protected || exportPassword.isNotEmpty, 'a protected export comes with CHOBO_V8B_PASSWORD');
    final pkg = await x.decode(picked, password: protected ? exportPassword : null);
    final fileSettings = pkg.settings;
    log('FILE manifest=${canon({for (final k in ['format', 'format_version', 'app_version', 'core_version', 'created_utc', 'row_count']) k: pkg.meta[k]})}');
    log('FILE members=${canon(pkg.members.keys.toList()..sort())} settings_keys=${canon(fileSettings.keys.toList()..sort())}');
    final nullBudgets = [for (final b in (fileSettings['budgets'] as List? ?? const [])) if (b is Map && b['monthly'] == null) b];
    log('FILE budgets=${(fileSettings['budgets'] as List? ?? const []).length} null_budgets=${nullBudgets.length} '
        'rules=${(fileSettings['rules'] as List? ?? const []).length} fixed_items=${(fileSettings['fixed_items'] as List? ?? const []).length}');

    // ---- Settings > Import (real UI; the document picker staged)
    exchangeFiles = StagedFile(picked);
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await shot(t, '01-settings-store');
    await tapKey(t, 'exchange_import', settleMs: 1500);
    if (protected) {
      await waitFor(t, () => has('open_password'), 'password dialog', seconds: 30);
      await t.enterText(find.descendant(of: find.byKey(const ValueKey('open_password')), matching: find.byType(TextField)), exportPassword);
      await idle(t, 400);
      await shot(t, '02-password');
      await tapKey(t, 'open_password_ok', settleMs: 300);
    }
    final sw = Stopwatch()..start();
    await waitFor(t, () => has('import_confirm'), 'import preview (dry run)', seconds: 180);
    log('PREVIEW ui_ms=${sw.elapsedMilliseconds}');
    final facts = [
      for (final k in ['pv_rows', 'pv_dates', 'pv_total', 'pv_dups', 'pv_settings'])
        if (has(k)) '$k=${t.widget<Text>(find.byKey(ValueKey(k))).data}'
    ];
    log('PREVIEW ${jsonEncode(facts)}');
    await shot(t, '03-preview');
    // the dry run wrote nothing
    check((await rows()).where((r) => r['state'] == 'live').isEmpty, 'dry run: nothing written');
    final undoBefore = await store.op({'op': 'undo_list'});

    // ---- the same event, applied (settings travel: apply_settings)
    await tapKey(t, 'import_confirm', settleMs: 2500);
    await waitFor(t, () => !has('import_confirm'), 'import applied', seconds: 180);
    await shot(t, '04-imported');

    // ---- per-month totals
    final after = await rows();
    final got = bookMonthTotals(after);
    Map<String, int> want;
    var oracle = 'book.csv';
    if (expectPath.isNotEmpty && File(expectPath).existsSync()) {
      oracle = 'CHOBO_V8B_EXPECT';
      final e = (jsonDecode(File(expectPath).readAsStringSync()) as Map)['month_totals'] as Map;
      want = {for (final en in e.entries) '${en.key}': (en.value as num).toInt()};
    } else {
      final (w, skipped) = csvMonthTotals(pkg.csv);
      want = w;
      log('CSV lines without a date or whole-yen amount (not in the oracle): $skipped');
    }
    log('TOTALS oracle=$oracle want=${canon(want)} got=${canon(got)}');
    for (final mo in {...want.keys, ...got.keys}.toList()..sort()) {
      check(want[mo] == got[mo], 'month $mo total: want ${want[mo]} got ${got[mo]}');
    }
    final live = after.where((r) => r['state'] == 'live').length;
    log('ROWS live=$live held=${after.where((r) => r['state'] == 'held').length} file_row_count=${pkg.rowCount}');

    // ---- settings that travel (book-settings.json, applied with the import)
    final now = await x.readSettings();
    final same = <String, bool>{
      for (final k in ['category_set', 'deleted_categories', 'payment_methods', 'budgets', 'fixed_items', 'fx_rates', 'book_start', 'classifier'])
        if (fileSettings.containsKey(k)) k: canon(now[k]) == canon(fileSettings[k]),
      if (fileSettings.containsKey('rules')) 'rules': canon(rulesWithoutCreated(now['rules'])) == canon(rulesWithoutCreated(fileSettings['rules'])),
    };
    log('SAME ${jsonEncode(same)}');
    for (final e in same.entries) {
      if (!e.value) log('DIFF ${e.key}: file=${canon(fileSettings[e.key])} book=${canon(now[e.key])}');
      check(e.value, 'travels: ${e.key}');
    }
    final nullAfter = [for (final b in (now['budgets'] as List? ?? const [])) if (b is Map && b['monthly'] == null) b];
    check(nullAfter.length == nullBudgets.length, 'null budgets kept (${nullBudgets.length})');
    final cats = (now['category_set'] as Map?)?['categories'] as List? ?? const [];
    log('CATEGORIES ${cats.length} (groups: ${cats.where((c) => c is Map && c['parent'] == null).length} top-level)');

    // ---- photos: the receipts' artifacts travel (rows.json); the photo files do not
    final withPhoto = {for (final r in after) if (r['state'] == 'live' && r['file_sha256'] != null) '${r['file_sha256']}'};
    final present = withPhoto.where((s) => bookPhotoOf(root, s) != null).length;
    log('PHOTOS receipts_naming_a_photo=${withPhoto.length} photo_files_present=$present (photos never travel: book_format.dart)');
    check(present == 0, 'no photo file arrived with the import (they stay in the v8b app)');

    // ---- undo: the import is one step; the v8b history is not in the file
    final undoAfter = await store.op({'op': 'undo_list'});
    log('UNDO before=${undoBefore is List ? undoBefore.length : '?'} after=${undoAfter is List ? undoAfter.length : '?'} '
        '(the v8b undo history does not travel; the import is one undo step)');

    // ---- what does not travel (logged)
    final models = Directory('${root.path}/models');
    log('NOT_TRAVEL model_files=${models.existsSync() ? canon(models.listSync().map((e) => e.path.split('/').last).toList()) : '[]'} '
        '(push the model into the store app: push-model.sh STORE=1, or Settings > AI model > Import from Files)');
    final dataset = Directory('${root.path}/dataset');
    log('NOT_TRAVEL dataset_folders=${dataset.existsSync() ? dataset.listSync().length : 0} (the developer data set stays in v8b)');
    final support = await getApplicationSupportDirectory();
    final sf = File('${support.path}/settings.json');
    final local = sf.existsSync() ? (jsonDecode(sf.readAsStringSync()) as Map) : const {};
    log('NOT_TRAVEL app_local_settings=${canon({for (final k in ['locale', 'offer_item_rules', 'keep_photos', 'theme', 'developer', 'model_enabled', 'n_threads', 'n_ctx', 'onboarding_done']) k: local[k]})} '
        '(settings.json is this app\'s own; set them again)');

    await tapKey(t, 'tab_book', settleMs: 1500);
    await shot(t, '05-book');
    log('RESULT ${failures.isEmpty ? 'ALL PASS' : 'FAILURES ${jsonEncode(failures)}'}');
    expect(failures, isEmpty);
  });
}
