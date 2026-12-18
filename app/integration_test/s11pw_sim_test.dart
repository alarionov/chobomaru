// Export with password on the iOS simulator with the real core container (chobo_container, core_pass10;
// tools/s11pw-sim.sh). Synthetic data only. A fresh book gets manual rows, a category, a rule, a budget and a
// fixed item; then, all through the real UI (the "Save to Files" sheet and the file picker are scripted,
// the bytes kept in memory as the saved file): Export -> With password -> the password typed twice (the
// field focused with the software keyboard and its keyboard-down bar) -> warning -> .chobo.enc;
// Settings > Delete all; Import with a WRONG password (plain error, the book unchanged); Import with the
// right password -> preview -> Import; rows and settings compared with the snapshot before the export.
// The KDF time (Argon2id m=64 MiB t=8) is measured with direct encrypt / decrypt calls of an empty file.
// "CHOBO_SHOT <name>" lines tell the host when to take `simctl io screenshot`.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);
const password = 'synthetic-pass-s11';

// ignore: avoid_print
void log(String s) => print('CHOBO_S11 $s');

final failures = <String>[];
void check(bool ok, String what) {
  log('${ok ? 'PASS' : 'FAIL'} $what');
  if (!ok) failures.add(what);
}

class ScriptedFiles implements FileGateway {
  PickedFile? next;
  final saved = <(String, Uint8List)>[];
  @override
  Future<PickedFile?> pick() async {
    final n = next;
    next = null;
    return n;
  }

  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async {
    saved.add((fileName, bytes));
    return fileName;
  }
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

Future<void> shot(WidgetTester t, String name, {bool keepFocus = false}) async {
  if (!keepFocus) FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 500);
  // ignore: avoid_print
  print('CHOBO_SHOT $name');
  await idle(t, holdSec * 1000);
}

Future<void> tap(WidgetTester t, Finder f, {int settleMs = 800}) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
  await idle(t, settleMs);
}

/// A key on a lazy list's unbuilt part is scrolled to first (lazy_list.dart).
Future<void> tapKey(WidgetTester t, String key, {int settleMs = 800}) async {
  if (find.byKey(ValueKey(key)).evaluate().isEmpty) await reveal(t, key);
  await tap(t, find.byKey(ValueKey(key)), settleMs: settleMs);
}

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(TextField));

/// Focus [key] (the software keyboard comes up), then type [text].
Future<void> typeInto(WidgetTester t, String key, String text, {String? shotName}) async {
  await tap(t, field(key), settleMs: 300);
  await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard', seconds: 20);
  await t.enterText(field(key), text);
  await idle(t, 600);
  log('KEYBOARD $key inset=${keyboardInset(t).toStringAsFixed(0)} bar=${find.byKey(const ValueKey('keyboard_bar')).evaluate().isNotEmpty} '
      'obscured=${t.widget<TextField>(field(key)).obscureText}');
  if (shotName != null) await shot(t, shotName, keepFocus: true);
}

String two(int v) => v.toString().padLeft(2, '0');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('s11: export with password -> delete all -> wrong password -> right password', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    runApp(ChoboApp(model: m));
    await t.pump();
    await waitFor(t, () => BookStore.current != null && !m.bookOpening && m.root != null, 'book open', seconds: 300);
    await skipOnboarding(t);
    final engine = m.engine!;
    log('CORE version=${engine.version} hasContainer=${engine.hasContainer}');
    check(engine.hasContainer, 'the linked core has chobo_container');
    final book = BookStore.current!;
    final now = DateTime.now();
    final month = '${now.year}-${two(now.month)}';
    final at = isoLocal(now);
    String day(int d) => '$month-${two(d)}';

    // ---- 0. KDF time: encrypt / decrypt of an empty file (nearly all of it is Argon2id)
    final tmp = await getTemporaryDirectory();
    final kdir = Directory('${tmp.path}/s11-kdf')..createSync(recursive: true);
    final empty = File('${kdir.path}/empty')..writeAsBytesSync(const []);
    Uint8List pw() => Uint8List.fromList(utf8.encode(password));
    final enc = <int>[], dec = <int>[], wrong = <int>[];
    for (var i = 0; i < 3; i++) {
      var sw = Stopwatch()..start();
      await engine.container({'op': 'encrypt', 'in': empty.path, 'out': '${kdir.path}/e.enc'}, pw());
      enc.add(sw.elapsedMilliseconds);
      sw = Stopwatch()..start();
      await engine.container({'op': 'decrypt', 'in': '${kdir.path}/e.enc', 'out': '${kdir.path}/e.out'}, pw());
      dec.add(sw.elapsedMilliseconds);
      sw = Stopwatch()..start();
      try {
        await engine.container({'op': 'decrypt', 'in': '${kdir.path}/e.enc', 'out': '${kdir.path}/e.bad'}, Uint8List.fromList(utf8.encode('wrong-pass')));
        failures.add('wrong password decrypted');
      } catch (e) {
        if (i == 0) log('KDF wrong-password error: $e');
      }
      wrong.add(sw.elapsedMilliseconds);
    }
    final probe = await engine.container({'op': 'probe', 'path': '${kdir.path}/e.enc'}, null);
    log('KDF probe=$probe enc_bytes=${File('${kdir.path}/e.enc').lengthSync()}');
    log('KDF encrypt_ms=$enc decrypt_ms=$dec wrong_decrypt_ms=$wrong');
    check(!File('${kdir.path}/e.bad').existsSync() && !File('${kdir.path}/e.bad.tmp').existsSync(), 'wrong password leaves no output');
    kdir.deleteSync(recursive: true);

    // ---- 1. a synthetic book
    // `housing` (住居費) is a default category since the fixed categories: adding it again is a core conflict
    final cats0 = ((await book.op({'op': 'categories'}))['categories'] as List).cast<Map>();
    if (!cats0.any((c) => c['id'] == 'housing')) {
      await book.apply({'event_id': 's11-cat-housing', 'received': at, 'source': 'category', 'op': 'add',
          'category': {'id': 'housing', 'label': '住居費', 'parent': null}});
    }
    await book.apply({'event_id': 's11-cat', 'received': at, 'source': 'category', 'op': 'add',
        'category': {'id': 's11_hobby2', 'label': '趣味テスト', 'parent': null}});
    final pr = await book.op({'op': 'propose_rule', 'args': {'category': 'hobbies', 'shop': 'ブックストア'}});
    await book.apply({'event_id': 's11-rule', 'received': at, 'source': 'rule', 'op': 'add', 'rule': pr['rule']});
    await book.op({
      'op': 'setup',
      'at': at,
      'budgets': [
        {'category': 'food', 'monthly': 40000, 'from': month}
      ],
      'fixed_items': [
        {'id': 'fixed-1', 'label': '家賃', 'category': 'housing', 'payment_method': 'card', 'day': 1, 'amount': 80000, 'from': month}
      ],
    });
    await book.apply({'event_id': 's11-fixed', 'received': at, 'source': 'fixed', 'fixed_item': 'fixed-1', 'month': month});
    var i = 0;
    for (final (d, jpy, store, cat) in [(1, 1280, 'スーパーテスト', 'food'), (2, 860, 'ブックストア', 'hobbies'), (3, 450, 'カフェ試験', 'dining_out')]) {
      await book.apply({'event_id': 's11-m${++i}', 'received': at, 'source': 'manual', 'rows': [
        {'date': day(d), 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': 'cash', 'store': store, 'claim': false, 'note': 'synthetic', 'status': 'posted'}
      ]});
    }
    await book.apply({'event_id': 's11-usd', 'received': at, 'source': 'manual', 'rows': [
      {'date': day(4), 'category': 'other', 'currency': 'USD', 'amount_original': 12.5, 'payment_method': 'card', 'store': 'Example Store US', 'claim': false, 'note': '', 'status': 'posted'}
    ]});
    m.bookChanged();

    final x = defaultExchange(m)!;
    check(x.container is CoreProtectedContainer, 'the exchange uses the core container (${x.container.runtimeType})');
    final before = await x.readSettings();
    List<String> keys(List<Map<String, Object?>> rows) => [
          for (final r in rows)
            if (r['state'] == 'live' && r['status'] == 'posted')
              '${r['date']}|${r['category']}|${r['currency']}|${r['amount_original']}|${r['amount_jpy']}|${r['payment_method']}|${r['store']}|${r['claim']}|${r['note']}|${r['source']}'
        ]..sort();
    final rowsBefore = keys(await BookStoreExchange(book).opList({'op': 'rows', 'all': true}));
    log('BEFORE rows=${rowsBefore.length}');

    // ---- 2. Export with password (real UI; the save sheet scripted)
    final files = ScriptedFiles();
    exchangeFiles = files;
    await tapKey(t, 'tab_book', settleMs: 1500);
    await shot(t, '01-book-before');
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_export');
    final box = t.widget<CheckboxListTile>(find.byKey(const ValueKey('export_password')));
    check(box.onChanged != null, 'With password checkbox enabled');
    await tapKey(t, 'export_password');
    await shot(t, '02-export-dialog-with-password');
    await tapKey(t, 'export_continue', settleMs: 1200);
    await typeInto(t, 'password_a', password, shotName: '03-set-password-keyboard');
    check(keyboardInset(t) > 0 && find.byKey(const ValueKey('keyboard_bar')).evaluate().isNotEmpty, 'password field: software keyboard + keyboard-down bar');
    await typeInto(t, 'password_b', password);
    if (find.byKey(const ValueKey('keyboard_done')).evaluate().isNotEmpty) {
      await tapKey(t, 'keyboard_done', settleMs: 300);
      await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down', seconds: 20);
      log('KEYBOARD after Done inset=${keyboardInset(t)}');
    }
    await shot(t, '04-set-password-filled');
    await tapKey(t, 'password_continue');
    await shot(t, '05-forget-warning');
    final swExport = Stopwatch()..start();
    await tapKey(t, 'forget_ok', settleMs: 300);
    await waitFor(t, () => files.saved.isNotEmpty, 'export saved', seconds: 60);
    log('EXPORT ui_ms=${swExport.elapsedMilliseconds} (book file + Argon2id + encrypt)');
    await idle(t, 800);
    await shot(t, '06-export-saved');
    final (name, bytes) = files.saved.single;
    log('EXPORT name=$name bytes=${bytes.length} magic=${ascii.decode(bytes.sublist(0, 8), allowInvalid: true)}');
    check(name.endsWith('.chobo.enc'), 'export is .chobo.enc');
    check(x.container.probe(bytes), 'export is a core container');
    check(!utf8.decode(bytes, allowMalformed: true).contains('スーパーテスト') && !utf8.decode(bytes, allowMalformed: true).contains('book.csv'),
        'no plaintext inside the container');

    // ---- 3. Delete all (real UI)
    await tapKey(t, 'wipe', settleMs: 1500);
    await tapKey(t, 'wipe_continue');
    await tapKey(t, 'wipe_confirm', settleMs: 2000);
    await waitFor(t, () => BookStore.current != null && BookStore.current != book, 'book reopened');
    final fresh = BookStore.current!;
    final emptyRows = keys(await BookStoreExchange(fresh).opList({'op': 'rows', 'all': true}));
    log('AFTER_DELETE rows=${emptyRows.length}');
    check(emptyRows.isEmpty, 'book empty after Delete all');
    await tapKey(t, 'tab_book', settleMs: 1500);
    await shot(t, '07-book-empty');

    // ---- 4. Import with the WRONG password: a plain error, nothing changed
    files.next = PickedFile(name, bytes);
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_import', settleMs: 1500);
    check(find.text('This file has a password').evaluate().isNotEmpty, 'import asks for the password');
    await typeInto(t, 'open_password', 'wrong-pass-123', shotName: '08a-import-password-keyboard');
    final swWrong = Stopwatch()..start();
    await tapKey(t, 'open_password_ok', settleMs: 300);
    await waitFor(t, () => find.text('Wrong password, or the file is damaged. Try again.').evaluate().isNotEmpty, 'wrong-password message', seconds: 60);
    log('IMPORT wrong ui_ms=${swWrong.elapsedMilliseconds}');
    await shot(t, '08-wrong-password');
    final rowsWrong = keys(await BookStoreExchange(fresh).opList({'op': 'rows', 'all': true}));
    final catsWrong = ((await fresh.op({'op': 'categories'}))['categories'] as List).length;
    log('AFTER_WRONG rows=${rowsWrong.length} categories=$catsWrong');
    check(rowsWrong.isEmpty, 'wrong password: nothing imported');
    check(find.byKey(const ValueKey('import_confirm')).evaluate().isEmpty, 'wrong password: no preview');

    // ---- 5. the right password -> preview -> Import
    await typeInto(t, 'open_password', password);
    final swRight = Stopwatch()..start();
    await tapKey(t, 'open_password_ok', settleMs: 300);
    await waitFor(t, () => find.byKey(const ValueKey('import_confirm')).evaluate().isNotEmpty, 'preview', seconds: 60);
    log('IMPORT right ui_ms=${swRight.elapsedMilliseconds} (Argon2id + decrypt + dry run)');
    final facts = [
      for (final k in ['pv_rows', 'pv_dates', 'pv_total', 'pv_foreign_USD', 'pv_dups', 'pv_settings', 'pv_set_categories_added', 'pv_set_rows_refiled', 'pv_set_budgets_added', 'pv_set_budgets_replaced', 'pv_set_budgets_removed', 'pv_set_payment_methods_added', 'pv_set_fixed_items_added', 'pv_set_rules_added'])
        if (find.byKey(ValueKey(k)).evaluate().isNotEmpty) t.widget<Text>(find.byKey(ValueKey(k))).data
    ];
    log('PREVIEW ${jsonEncode(facts)}');
    await shot(t, '09-import-preview');
    await tapKey(t, 'import_confirm', settleMs: 2500);
    await shot(t, '10-imported');

    // ---- 6. compare
    final y = defaultExchange(m)!;
    final after = await y.readSettings();
    final rowsAfter = keys(await BookStoreExchange(fresh).opList({'op': 'rows', 'all': true}));
    final same = <String, bool>{
      'rows': jsonEncode(rowsAfter) == jsonEncode(rowsBefore),
      for (final k in ['category_set', 'deleted_categories', 'payment_methods', 'budgets', 'fixed_items', 'fx_rates', 'book_start', 'classifier'])
        k: jsonEncode(after[k]) == jsonEncode(before[k]),
      'rules': jsonEncode([for (final r in after['rules'] as List) {...(r as Map)}..remove('created')]) ==
          jsonEncode([for (final r in before['rules'] as List) {...(r as Map)}..remove('created')]),
    };
    log('SAME ${jsonEncode(same)}');
    for (final e in same.entries.where((e) => !e.value)) {
      log('DIFF ${e.key}: before=${jsonEncode(e.key == 'rows' ? rowsBefore : before[e.key])} after=${jsonEncode(e.key == 'rows' ? rowsAfter : after[e.key])}');
    }
    check(same.values.every((v) => v), 'book identical after the protected round trip');
    final left = tmp.existsSync() ? tmp.listSync(recursive: true).whereType<File>().map((e) => e.path.substring(tmp.path.length)).toList() : [];
    log('TMP files=${jsonEncode(left)}');
    check(left.where((p) => p.contains('chobo-container')).isEmpty, 'no plaintext / container left in temp');

    await tapKey(t, 'tab_book', settleMs: 1500);
    await shot(t, '11-book-restored');
    log('RESULT ${failures.isEmpty ? 'ALL PASS' : 'FAILURES ${jsonEncode(failures)}'}');
    expect(failures, isEmpty);
  });
}
