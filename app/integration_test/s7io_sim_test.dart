// Export / Import on the iOS simulator with the real core (tools/s7io-sim.sh). Synthetic data only.
// A fresh book gets manual rows (one in USD, kept in USD: no rates, currencies stay separate), a category,
// a category rule, a budget and a fixed item (posted for this month); the exporter writes the .chobo.zip (the "Save to Files" sheet cannot
// be driven without XCUITest, so the bytes are kept in memory as the saved file); Settings > Delete all
// runs through the real UI; Import runs through the real UI with a scripted file picker (like the
// scripted camera of s4) -> preview -> Import; rows and settings are compared with the snapshot taken
// before the export. At the end the real Export button opens the system save sheet for a screenshot.
// "CHOBO_SHOT <name>" lines tell the host when to take `simctl io screenshot`.
// Receipt text in the export (core pass15 `export_book` option `lines`: masked | full | none): the book also
// holds one synthetic scanned receipt whose read lines print a card number, a phone number and a member number.
// The book is exported once per mode; each zip is written to Documents/s7io-export-<mode>.chobo.zip for the
// host (tools/s7io-sim.sh unzips rows.json and checks the text), checked here too, and imported: masked by
// the main Delete all -> Import, full and none by a Delete all -> Import each, rows compared every time.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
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

const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

// ignore: avoid_print
void log(String s) => print('CHOBO_S7 $s');

class ScriptedFiles implements FileGateway {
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

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 300}) async {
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

String two(int v) => v.toString().padLeft(2, '0');

/// The synthetic receipt's identifiers (invented): what masking must hide and `full` must keep.
const cardGroups = ['4980', '5521', '7733', '9012'];
const secrets = ['4980 5521 7733 9012', '03-1234-5678', '4901234567'];
const receiptLines = [
  'テスト商店 本店',
  '東京都テスト区1-2-3',
  'TEL 03-1234-5678',
  '登録番号 T7010001000001',
  '2026年06月05日 12:34',
  '牛乳 ¥258',
  '合計 ¥258',
  'クレジット 4980 5521 7733 9012',
  '会員番号 4901234567',
];

/// The read text of every artifact in a .chobo.zip's rows.json.
List<String> zipTexts(Uint8List zipBytes) {
  final zip = ZipDecoder().decodeBytes(zipBytes);
  final rows = jsonDecode(utf8.decode(zip.findFile('rows.json')?.readBytes() ?? const <int>[])) as Map;
  return [
    for (final a in (rows['artifacts'] as List?) ?? const [])
      for (final l in ((a as Map)['lines'] as List?) ?? const []) '${(l as Map)['text'] ?? ''}'
  ];
}

/// Runs of 8+ digits that are not a T + 13 registration number (amounts, dates and times never reach 8).
List<String> longRuns(String text) =>
    [for (final mm in RegExp(r'\d{8,}').allMatches(text.replaceAll(RegExp(r'T[-: ]?\d{13}'), 'T#'))) mm[0]!];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('step 6: export -> delete all -> import', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en');
    runApp(ChoboApp(model: m));
    await t.pump();
    await waitFor(t, () => BookStore.current != null && !m.bookOpening && m.root != null, 'book open');
    await skipOnboarding(t);
    final book = BookStore.current!;
    final now = DateTime.now();
    final month = '${now.year}-${two(now.month)}';
    final at = isoLocal(now);
    String day(int d) => '$month-${two(d)}';

    // ---- 1. a synthetic book
    // a user category (the default set has had 住居費 `housing` since the fixed categories: adding it again is
    // a core conflict, so it is only added to a book without it)
    final cats0 = ((await book.op({'op': 'categories'}))['categories'] as List).cast<Map>();
    if (!cats0.any((c) => c['id'] == 'housing')) {
      await book.apply({'event_id': 's7-cat-housing', 'received': at, 'source': 'category', 'op': 'add',
          'category': {'id': 'housing', 'label': '住居費', 'parent': null}});
    }
    await book.apply({'event_id': 's7-cat', 'received': at, 'source': 'category', 'op': 'add',
        'category': {'id': 's7_hobby2', 'label': '趣味テスト', 'parent': null}});
    final pr = await book.op({'op': 'propose_rule', 'args': {'category': 'hobbies', 'shop': 'ブックストア'}});
    await book.apply({'event_id': 's7-rule', 'received': at, 'source': 'rule', 'op': 'add', 'rule': pr['rule']});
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
    await book.apply({'event_id': 's7-fixed', 'received': at, 'source': 'fixed', 'fixed_item': 'fixed-1', 'month': month});
    var i = 0;
    for (final (d, jpy, store, cat) in [(1, 1280, 'スーパーテスト', 'food'), (2, 860, 'ブックストア', 'hobbies'), (3, 450, 'カフェ試験', 'dining_out')]) {
      await book.apply({'event_id': 's7-m${++i}', 'received': at, 'source': 'manual', 'rows': [
        {'date': day(d), 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': 'cash', 'store': store, 'claim': false, 'note': 'synthetic', 'status': 'posted'}
      ]});
    }
    await book.apply({'event_id': 's7-usd', 'received': at, 'source': 'manual', 'rows': [
      {'date': day(4), 'category': 'other', 'currency': 'USD', 'amount_original': 12.5, 'payment_method': 'card', 'store': 'Example Store US', 'claim': false, 'note': '', 'status': 'posted'}
    ]});
    // a scanned receipt (synthetic): its read lines print a card, a phone and a member number
    await book.apply({'event_id': 's7-rcpt', 'received': at, 'source': 'receipt', 'file_sha256': 's7synthetic',
      'receipt': {
        'ocr_lines': receiptLines,
        'lines': [for (var k = 0; k < receiptLines.length; k++) {'text': receiptLines[k], 'row': k}],
        'classify': {'store': 'テスト商店', 'total': 258, 'items': [{'name': '牛乳', 'amount': 258, 'tax_rate': 8}]},
      },
      'rows': [
        {'row_id': 's7-rcpt', 'date': day(5), 'category': 'food', 'amount_original': 258, 'payment_method': 'card', 'store': 'テスト商店'}
      ]});
    m.bookChanged();

    final x = defaultExchange(m)!;
    final before = await x.readSettings();
    List<String> keys(List<Map<String, Object?>> rows) => [
          for (final r in rows)
            if (r['state'] == 'live' && r['status'] == 'posted')
              '${r['date']}|${r['category']}|${r['currency']}|${r['amount_original']}|${r['amount_jpy']}|${r['payment_method']}|${r['store']}|${r['claim']}|${r['note']}'
        ]..sort();
    final rowsBefore = await BookStoreExchange(book).opList({'op': 'rows', 'all': true});
    log('BEFORE rows=${keys(rowsBefore).length} settings=${jsonEncode(before)}');

    await tapKey(t, 'tab_book', settleMs: 1500);
    await shot(t, '01-book-before');
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await reveal(t, 'exchange_export');
    await idle(t, 300);
    await shot(t, '02-settings-export-import');
    await tapKey(t, 'exchange_export');
    await shot(t, '03-export-dialog');
    await tap(t, find.text('Cancel'));

    // ---- 2. export (the exporter itself; the bytes stand in for the file saved to Files), once per receipt-text mode
    final docs = await getApplicationDocumentsDirectory();
    final exports = <ReceiptText, ExportFile>{};
    for (final mode in ReceiptText.values) {
      final f = await x.buildExport(receiptText: mode);
      exports[mode] = f;
      File('${docs.path}/s7io-export-${mode.name}.chobo.zip').writeAsBytesSync(f.bytes);
      final texts = zipTexts(f.bytes), all = texts.join('\n');
      log('TEXT ${mode.name} lines=${texts.length} ${jsonEncode(texts)}');
      final ok = switch (mode) {
        ReceiptText.masked => texts.length == receiptLines.length &&
            !cardGroups.any(all.contains) && !secrets.any(all.contains) && longRuns(all).isEmpty &&
            all.contains('T7010001000001') && all.contains('¥258') && all.contains('12:34'),
        ReceiptText.full => texts.length == receiptLines.length && secrets.every(all.contains),
        ReceiptText.none => texts.isNotEmpty && texts.every((s) => s.isEmpty),
      };
      log('${ok ? 'PASS' : 'FAIL'} export ${mode.name}: receipt text ${switch (mode) {
        ReceiptText.masked => 'has no card / phone / member digits and no 8+ digit run (T number, amount, time kept)',
        ReceiptText.full => 'keeps the card, phone and member numbers',
        ReceiptText.none => 'is empty',
      }}');
    }
    final file = exports[ReceiptText.masked]!;
    log('EXPORT name=${file.name} bytes=${file.bytes.length} rows=${file.rows}');
    final pkg = await x.decode(PickedFile(file.name, file.bytes));
    log('MANIFEST ${jsonEncode({for (final e in pkg.meta.entries) if (e.key != 'members') e.key: e.value})}');
    log('MEMBERS ${jsonEncode(pkg.meta['members'])}');
    log('CSV ${jsonEncode(pkg.csv)}');

    // ---- 3. Delete all (real UI)
    await tapKey(t, 'wipe', settleMs: 1500);
    await shot(t, '04-delete-all-sheet');
    await tapKey(t, 'wipe_continue');
    await tapKey(t, 'wipe_confirm', settleMs: 2000);
    await waitFor(t, () => BookStore.current != null && BookStore.current != book, 'book reopened');
    final fresh = BookStore.current!;
    final emptyRows = keys(await BookStoreExchange(fresh).opList({'op': 'rows', 'all': true}));
    log('AFTER_DELETE rows=${emptyRows.length} categories=${((await fresh.op({'op': 'categories'}))['categories'] as List).length}');
    await tapKey(t, 'tab_book', settleMs: 1500);
    await shot(t, '05-book-empty');

    // ---- 4. Import (real UI, scripted picker) -> preview -> Import
    final files = ScriptedFiles()..next = PickedFile(file.name, file.bytes);
    exchangeFiles = files;
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_import', settleMs: 2500);
    await waitFor(t, () => find.byKey(const ValueKey('import_confirm')).evaluate().isNotEmpty, 'preview', seconds: 60);
    final facts = [
      for (final k in ['pv_rows', 'pv_dates', 'pv_total', 'pv_foreign_USD', 'pv_dups', 'pv_settings', 'pv_set_categories_added', 'pv_set_rows_refiled', 'pv_set_budgets_added', 'pv_set_budgets_replaced', 'pv_set_budgets_removed', 'pv_set_payment_methods_added', 'pv_set_fixed_items_added', 'pv_set_rules_added'])
        if (find.byKey(ValueKey(k)).evaluate().isNotEmpty) t.widget<Text>(find.byKey(ValueKey(k))).data
    ];
    log('PREVIEW ${jsonEncode(facts)}');
    await shot(t, '06-import-preview');
    await tapKey(t, 'import_confirm', settleMs: 2500);
    await shot(t, '07-imported-snackbar');

    // ---- 5. compare
    final y = defaultExchange(m)!;
    final after = await y.readSettings();
    final rowsAfter = await BookStoreExchange(fresh).opList({'op': 'rows', 'all': true});
    final same = <String, bool>{
      'rows': jsonEncode(keys(rowsAfter)) == jsonEncode(keys(rowsBefore)),
      for (final k in ['category_set', 'deleted_categories', 'payment_methods', 'budgets', 'fixed_items', 'fx_rates', 'book_start', 'classifier'])
        k: jsonEncode(after[k]) == jsonEncode(before[k]),
      'rules': jsonEncode([for (final r in after['rules'] as List) {...(r as Map)}..remove('created')]) ==
          jsonEncode([for (final r in before['rules'] as List) {...(r as Map)}..remove('created')]),
    };
    log('SAME ${jsonEncode(same)}');
    for (final e in same.entries) {
      log('${e.value ? 'PASS' : 'FAIL'} after the import: ${e.key} the same as before the export');
    }
    for (final e in same.entries.where((e) => !e.value)) {
      log('DIFF ${e.key}: before=${jsonEncode(e.key == 'rows' ? keys(rowsBefore) : before[e.key])} after=${jsonEncode(e.key == 'rows' ? keys(rowsAfter) : after[e.key])}');
    }
    final undo = await BookStoreExchange(fresh).op({'op': 'undo_list'});
    log('UNDO_TOP ${jsonEncode((undo as List).take(5).toList())}');
    log('SOURCES ${jsonEncode({for (final r in rowsAfter) r['row_id']: '${r['source']} ${r['currency']} ${r['amount_jpy']} ${r['status']}'})}');
    log('FIXED_DUE ${jsonEncode(await BookStoreExchange(fresh).op({'op': 'fixed_due', 'month': month}))}');
    final tmp = await getTemporaryDirectory();
    log('TMP ${jsonEncode(tmp.existsSync() ? tmp.listSync(recursive: true).map((e) => e.path.substring(tmp.path.length)).toList() : [])}');

    await tapKey(t, 'tab_book', settleMs: 1500);
    await shot(t, '08-book-restored');

    // ---- 5b. the full and none exports import too (Delete all -> Import each), rows the same as before
    log('${same['rows']! ? 'PASS' : 'FAIL'} import masked: rows the same as before the export');
    for (final mode in [ReceiptText.full, ReceiptText.none]) {
      await tapKey(t, 'tab_settings', settleMs: 1200);
      final old = BookStore.current;
      await tapKey(t, 'wipe', settleMs: 1500);
      await tapKey(t, 'wipe_continue');
      await tapKey(t, 'wipe_confirm', settleMs: 2000);
      await waitFor(t, () => BookStore.current != null && BookStore.current != old, 'book reopened (${mode.name})');
      exchangeFiles = ScriptedFiles()..next = PickedFile(exports[mode]!.name, exports[mode]!.bytes);
      await tapKey(t, 'tab_settings', settleMs: 1200);
      await tapKey(t, 'exchange_import', settleMs: 2500);
      await waitFor(t, () => find.byKey(const ValueKey('import_confirm')).evaluate().isNotEmpty, 'preview (${mode.name})', seconds: 60);
      await tapKey(t, 'import_confirm', settleMs: 2500);
      final got = keys(await BookStoreExchange(BookStore.current!).opList({'op': 'rows', 'all': true}));
      final eq = jsonEncode(got) == jsonEncode(keys(rowsBefore));
      log('${eq ? 'PASS' : 'FAIL'} import ${mode.name}: rows the same as before the export (${got.length})');
      if (!eq) log('DIFF import ${mode.name}: before=${jsonEncode(keys(rowsBefore))} after=${jsonEncode(got)}');
    }

    // ---- 6. the real Export button: the system save sheet opens (cannot be driven further here)
    exchangeFiles = const SystemFileGateway();
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_export');
    await tapKey(t, 'export_continue', settleMs: 3000);
    await shot(t, '09-save-to-files-sheet');
    log('done');
  });
}
