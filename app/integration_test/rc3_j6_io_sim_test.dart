// Release checklist journey 6 (export / import, then the same with a password), iOS simulator, real model on
// the CPU with the student add-on (bare format), pushed by the host with tools/push-model.sh --sim --adapter.
// Software keyboard only (the test text input is unregistered; the simulator has no hardware keyboard).
// Synthetic data only. A fresh book gets: a user category, a rule, a budget, a fixed item posted for this
// month, three manual JPY rows, a USD row (not converted), a PENDING row, and a receipt row (synth1 read by
// the model, approved with "Approve green"). Then, all through the real UI:
//  A. Export .chobo.zip (the save sheet scripted: the bytes are kept as the saved file) -> Settings > Delete
//     all -> Import (scripted picker) -> preview (rows, dates, total, duplicates, "not converted") -> Import ->
//     rows (all fields but ids, incl. source, pending, fixed link), settings, fixed_due and the Summary
//     period documents identical to before.
//  B. Export with password (typed with the software keyboard; no Passwords bar: one-time-code hint) -> Delete
//     all -> wrong password (plain message, nothing imported) -> right password -> identical again.
//  C. The real Export button opens the system "Save to Files" sheet (screenshot; it cannot be driven further).
import 'dart:convert';

import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'rc3_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const password = 'synthetic-pass-rc3';

Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(TextField));

/// Focus [key] (the real software keyboard comes up), then put [text] in its controller.
Future<void> typeInto(WidgetTester t, String key, String text, {String? shotName}) async {
  await tap(t, field(key), settleMs: 300);
  final up = await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard ($key)', seconds: 20, must: false);
  t.widget<TextField>(field(key)).controller!.text = text;
  await idle(t, 600);
  final tf = t.widget<TextField>(field(key));
  log('KEYBOARD $key up=$up inset=${keyboardInset(t).toStringAsFixed(0)} bar=${has('keyboard_bar')} obscured=${tf.obscureText} '
      'autofillHints=${tf.autofillHints} suggestions=${tf.enableSuggestions} autocorrect=${tf.autocorrect}');
  check(up && has('keyboard_bar'), '$key: software keyboard up with the keyboard-down bar');
  check(tf.autofillHints?.join(',') == 'oneTimeCode' || tf.autofillHints?.join(',') == AutofillHints.oneTimeCode,
      '$key: one-time-code hint only (iOS shows no Passwords bar)');
  if (shotName != null) await shot(t, shotName, keepFocus: true);
}

/// An import line's artifact id: `<event>/<line>` (core store-and-periods.md, table `artifact`).
final importArtifactId = RegExp(r'^[^/]+/p?\d+$'); // pending lines: <event>/p<n> (pass15g)

/// The Book rows of [before] and [after] (rowDocs) are the same, with one exception by design: a row that came
/// in through an import carries the import's artifact id (`<event>/<line>`), not the exported book's, so its
/// artifact_id is not compared. Every other field of every row, and artifact_id of every other row, is.
bool sameRows(List before, List after) {
  Map dec(Object? s) => jsonDecode(s as String) as Map;
  String rest(Map r) => jsonEncode({...r}..remove('artifact_id'));
  if (before.length != after.length) return false;
  final pool = <String, List<Map>>{};
  for (final b in before.map(dec)) {
    pool.putIfAbsent(rest(b), () => []).add(b);
  }
  for (final a in after.map(dec)) {
    final cands = pool[rest(a)] ?? const [];
    final id = a['artifact_id'];
    final imported = id is String && importArtifactId.hasMatch(id);
    final k = imported ? (cands.isEmpty ? -1 : 0) : cands.indexWhere((b) => jsonEncode(b['artifact_id']) == jsonEncode(id));
    if (k < 0) return false;
    cands.removeAt(k);
  }
  return true;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_RC3J6';

  testWidgets('journey 6: export / import, then with a password', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await hostPush(t, 'j6', 'model_adapter');
    t.testTextInput.unregister(); // the real iOS keyboard from here on
    final src = ScriptedSource();
    final now = DateTime.now();
    final month = ymOf(now);
    final at = isoLocal(now);
    String day(int d) => '$month-${two(d)}';
    final m = await startApp(t, src: src, month: month);
    await waitModel(t, m, 'student add-on');
    check(m.modelLoaded && m.adapterSha != null && m.extractFormat == 'bare', 'model loaded with the student add-on (bare)');
    final book = BookStore.current!;

    // ---- 1. a synthetic book
    final cats = ((await book.op({'op': 'categories'}))['categories'] as List).cast<Map>();
    log('CATEGORIES ${jsonEncode(cats)}');
    final fixedCat = cats.any((c) => c['id'] == 'housing' && c['fixed'] == true) ? 'housing' : null;
    var r = await book.apply({'event_id': 'rc3-cat', 'received': at, 'source': 'category', 'op': 'add',
        'category': {'id': 'rc3_hobby2', 'label': '趣味テスト', 'parent': null}});
    log('category add -> ${r['outcome']}');
    final pr = await book.op({'op': 'propose_rule', 'args': {'category': 'hobbies', 'shop': 'ブックストア'}});
    await book.apply({'event_id': 'rc3-rule', 'received': at, 'source': 'rule', 'op': 'add', 'rule': pr['rule']});
    await book.op({
      'op': 'setup',
      'at': at,
      'budgets': [
        {'category': 'food', 'monthly': 40000, 'from': month}
      ],
      'fixed_items': [
        {'id': 'fixed-1', 'label': '家賃', 'category': fixedCat ?? 'other', 'payment_method': 'card', 'day': 1, 'amount': 80000, 'from': month}
      ],
    });
    r = await book.apply({'event_id': 'rc3-fixed', 'received': at, 'source': 'fixed', 'fixed_item': 'fixed-1', 'month': month});
    log('fixed post -> ${r['outcome']}');
    var i = 0;
    for (final (d, jpy, store, cat) in [(1, 1280, 'スーパーテスト', 'food'), (2, 860, 'ブックストア', 'hobbies'), (3, 450, 'カフェ試験', 'rc3_hobby2')]) {
      r = await book.apply({'event_id': 'rc3-m${++i}', 'received': at, 'source': 'manual', 'rows': [
        {'date': day(d), 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': 'cash', 'store': store, 'claim': false, 'note': 'synthetic', 'status': 'posted'}
      ]});
      log('manual $store -> ${r['outcome']}');
    }
    r = await book.apply({'event_id': 'rc3-usd', 'received': at, 'source': 'manual', 'rows': [
      {'date': day(4), 'category': 'other', 'currency': 'USD', 'amount_original': 12.5, 'payment_method': 'card', 'store': 'Example Store US', 'claim': false, 'note': '', 'status': 'posted'}
    ]});
    log('manual USD -> ${r['outcome']}');
    r = await book.apply({'event_id': 'rc3-pending', 'received': at, 'source': 'manual', 'rows': [
      {'date': day(5), 'category': 'food', 'currency': 'JPY', 'amount_jpy': 777, 'payment_method': 'cash', 'store': '保留テスト', 'claim': false, 'note': 'pending', 'status': 'pending'}
    ]});
    log('manual pending -> ${r['outcome']}');
    m.bookChanged();

    // a receipt row: synth1 read by the model with the add-on, approved green
    src.next.add(await copyImage('synth1', 'synth1.jpg'));
    await tapKey(t, 'tab_scan', settleMs: 800);
    await tapKey(t, 'pick', settleMs: 1500);
    await waitFor(t, () => m.items.isNotEmpty && m.items.every((i) => i.finished) && !m.busy, 'synth1 read', seconds: 1200);
    final s1 = byName(m, 'synth1.jpg')!;
    final rc1 = (s1.result?['receipt'] as Map?) ?? const {};
    log('SYNTH1 ${s1.status} format=${s1.format} ${rc1['merchant']} ${s1.result?['date_iso']} ${rc1['total']} extract_ms=${s1.extractMs}');
    await shot(t, '01-synth1-to-review');
    // the model ready (loaded, not loading), not a fixed wait; the save itself never waits for model work
    // (the book has its own isolate: a background chat prefix build does not hold it up)
    await waitModel(t, m, 'before Approve green');
    final swApprove = Stopwatch()..start();
    await tapKey(t, 'approve_green', settleMs: 300);
    await waitFor(t, () => s1.reviewed == 'saved', 'synth1 approved', seconds: 20);
    log('APPROVE green ms=${swApprove.elapsedMilliseconds} prefix_building=${m.chatPrefixBuilding}');
    final rowsSeed = await BookStoreExchange(book).opList({'op': 'rows', 'all': true});
    final receiptRow = rowsSeed.where((r) => r['source'] == 'receipt' && r['state'] == 'live').toList();
    final pendingRow = rowsSeed.where((r) => r['status'] == 'pending' && r['state'] == 'live').toList();
    final fixedRow = rowsSeed.where((r) => r['source'] == 'fixed' && r['state'] == 'live').toList();
    log('SEED rows=${rowsSeed.length} receipt=${jsonEncode(receiptRow)} pending=${pendingRow.length} fixed=${fixedRow.length}');
    check(receiptRow.length == 1 && pendingRow.length == 1 && fixedRow.length == 1 && s1.format == 'bare',
        'seed: one receipt row (synth1, bare), one pending row, one fixed row');

    // ---- the snapshot to compare with
    final months = {month, for (final r in rowsSeed) if (r['date'] is String) '${r['date']}'.substring(0, 7)}.toList()..sort();
    Future<Map<String, Object?>> snapshot(String label) async {
      final b = BookStore.current!;
      final x = defaultExchange(m)!;
      final rows = await BookStoreExchange(b).opList({'op': 'rows', 'all': true});
      final docs = {for (final ym in months) ym: await monthDoc(ym)};
      final due = {for (final ym in months) ym: await BookStoreExchange(b).op({'op': 'fixed_due', 'month': ym})};
      final settings = await x.readSettings();
      log('SNAPSHOT $label rows=${rowDocs(rows).length} totals=${jsonEncode({for (final e in docs.entries) e.key: e.value['total']})} '
          'pending=${jsonEncode({for (final e in docs.entries) e.key: e.value['pending']})}');
      return {'rows': rowDocs(rows), 'docs': docs, 'due': due, 'settings': settings};
    }

    final before = await snapshot('before');
    log('ROWS_BEFORE ${jsonEncode(before['rows'])}');

    void compare(Map<String, Object?> after, String label) {
      final bs = (before['settings'] as Map), as = (after['settings'] as Map);
      final same = <String, bool>{
        'rows': sameRows(before['rows'] as List, after['rows'] as List),
        'fixed_due': jsonEncode(after['due']) == jsonEncode(before['due']),
        for (final k in ['category_set', 'deleted_categories', 'payment_methods', 'budgets', 'fixed_items', 'fx_rates', 'book_start', 'classifier'])
          k: jsonEncode(as[k]) == jsonEncode(bs[k]),
        'rules': jsonEncode([for (final r in as['rules'] as List) {...(r as Map)}..remove('created')]) ==
            jsonEncode([for (final r in bs['rules'] as List) {...(r as Map)}..remove('created')]),
      };
      for (final ym in months) {
        final a = (after['docs'] as Map)[ym] as Map, b = (before['docs'] as Map)[ym] as Map;
        final d = diffKeys(b, a);
        same['period $ym'] = d.isEmpty;
        if (d.isNotEmpty) log('DIFF $label period $ym keys=$d before=${jsonEncode({for (final k in d) k: b[k]})} after=${jsonEncode({for (final k in d) k: a[k]})}');
      }
      log('SAME $label ${jsonEncode(same)}');
      if (!same['rows']!) {
        final ab = (after['rows'] as List).toSet(), bb = (before['rows'] as List).toSet();
        log('DIFF $label rows only_before=${jsonEncode(bb.difference(ab).toList())} only_after=${jsonEncode(ab.difference(bb).toList())}');
      }
      for (final e in same.entries.where((e) => !e.value && !e.key.startsWith('period') && e.key != 'rows')) {
        log('DIFF $label ${e.key}: before=${jsonEncode(e.key == 'fixed_due' ? before['due'] : bs[e.key])} after=${jsonEncode(e.key == 'fixed_due' ? after['due'] : as[e.key])}');
      }
      check(same['rows']!, '$label: Book rows identical (incl. source, pending, fixed link; artifact_id of imported rows excepted)');
      check(same['fixed_due']!, '$label: fixed months identical (fixed_due)');
      check(same.entries.where((e) => !e.key.startsWith('period') && e.key != 'rows' && e.key != 'fixed_due').every((e) => e.value),
          '$label: settings identical (categories, rules, budgets, payment methods, fixed items)');
      check(months.every((ym) => same['period $ym']!), '$label: Summary period documents identical ($months)');
    }

    await showBookAndSummary(t, '02-before');

    // ---- A. export .chobo.zip (real UI; the save sheet scripted)
    final files = ScriptedFiles();
    exchangeFiles = files;
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await reveal(t, 'exchange_export');
    await tapKey(t, 'exchange_export');
    await shot(t, '03-export-dialog');
    await tapKey(t, 'export_continue', settleMs: 300);
    await waitFor(t, () => files.saved.isNotEmpty, 'zip export saved', seconds: 120);
    await idle(t, 800);
    await shot(t, '04-export-saved');
    final (zipName, zipBytes) = files.saved.removeAt(0);
    final x = defaultExchange(m)!;
    final pkg = await x.decode(PickedFile(zipName, zipBytes));
    log('EXPORT name=$zipName bytes=${zipBytes.length} members=${jsonEncode(pkg.meta['members'])}');
    check(zipName.endsWith('.chobo.zip') && jsonEncode(pkg.meta['members']).contains('rows.json'), 'export is a .chobo.zip with rows.json');

    Future<BookStore> deleteAll(String name) async {
      final old = BookStore.current;
      await tapKey(t, 'tab_settings', settleMs: 1200);
      await tapKey(t, 'wipe', settleMs: 1500);
      final ds = t.widget<SwitchListTile>(find.byKey(const ValueKey('wipe_dataset'))).value;
      final bk = t.widget<SwitchListTile>(find.byKey(const ValueKey('wipe_book'))).value;
      log('DELETE ALL toggles dataset=$ds book=$bk');
      if (!ds) await tapKey(t, 'wipe_dataset');
      if (!bk) await tapKey(t, 'wipe_book');
      await shot(t, '$name-delete-all');
      await tapKey(t, 'wipe_continue');
      await tapKey(t, 'wipe_confirm', settleMs: 2000);
      await waitFor(t, () => BookStore.current != null && BookStore.current != old, 'book reopened', seconds: 120);
      final rows = await liveRows();
      final pend = (await BookStoreExchange(BookStore.current!).opList({'op': 'rows', 'all': true})).length;
      log('AFTER_DELETE rows=${rows.length} all=$pend items=${m.items.length} model_present=${m.modelPresent}');
      check(rows.isEmpty && pend == 0, '$name: Book empty after Delete all');
      await tapKey(t, 'tab_book', settleMs: 1500);
      await shot(t, '$name-book-empty');
      return BookStore.current!;
    }

    Future<List<String?>> previewFacts(String name) async {
      await waitFor(t, () => has('import_confirm'), 'preview', seconds: 120);
      final facts = <String?>[
        for (final k in ['pv_rows', 'pv_dates', 'pv_total', 'pv_foreign_USD', 'pv_dups', 'pv_held', 'pv_settings', 'pv_set_categories_added', 'pv_set_rows_refiled', 'pv_set_budgets_added', 'pv_set_budgets_replaced', 'pv_set_budgets_removed', 'pv_set_payment_methods_added', 'pv_set_fixed_items_added', 'pv_set_rules_added', 'pv_no_details', 'pv_not_imported'])
          if (has(k)) '$k=${t.widget<Text>(find.byKey(ValueKey(k))).data}'
      ];
      log('PREVIEW $name ${jsonEncode(facts)}');
      final posted = (before['rows'] as List).where((s) => (jsonDecode(s as String) as Map)['status'] == 'posted').length;
      final jpy = (before['rows'] as List)
          .map((s) => jsonDecode(s as String) as Map)
          .where((r) => r['status'] == 'posted' && r['currency'] == 'JPY')
          .fold<num>(0, (a, r) => a + ((r['amount_jpy'] as num?) ?? 0));
      String f(String k) => facts.firstWhere((s) => s!.startsWith('$k='), orElse: () => '')!;
      log('PREVIEW expect posted=$posted jpy_total=$jpy');
      check(f('pv_rows').isNotEmpty && f('pv_dates').isNotEmpty && f('pv_total').isNotEmpty && f('pv_dups').isNotEmpty,
          '$name preview: rows, dates, total, duplicates lines');
      check(f('pv_foreign_USD').contains('not converted'), '$name preview: "not converted" line for USD');
      check(f('pv_dups').endsWith(': 0'), '$name preview: no duplicates into an empty book');
      // core pass15d: the dry run lists what the import would leave out; our own fresh export leaves nothing out
      check(f('pv_not_imported').isEmpty && !has('pv_not_imported_list'), '$name preview: nothing will be left out (own export)');
      check(f('pv_rows').contains('$posted') || f('pv_rows').contains('${posted + 1}'), '$name preview: row count ($posted posted + 1 pending)');
      check(f('pv_total').replaceAll(',', '').contains('$jpy'), '$name preview: total ¥$jpy');
      await shot(t, '$name-import-preview');
      return facts;
    }

    await deleteAll('05');
    files.next = PickedFile(zipName, zipBytes);
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_import', settleMs: 2500);
    await previewFacts('06');
    await tapKey(t, 'import_confirm', settleMs: 2500);
    await shot(t, '07-imported');
    compare(await snapshot('after zip'), 'zip round trip');
    await showBookAndSummary(t, '08-after-zip');

    // ---- B. with a password
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_export');
    check(t.widget<CheckboxListTile>(find.byKey(const ValueKey('export_password'))).onChanged != null, 'With password checkbox enabled');
    await tapKey(t, 'export_password');
    await shot(t, '09-export-dialog-password');
    await tapKey(t, 'export_continue', settleMs: 1200);
    await typeInto(t, 'password_a', password, shotName: '10-set-password-keyboard');
    await typeInto(t, 'password_b', password);
    await tapKey(t, 'keyboard_done', settleMs: 300);
    final down = await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down', seconds: 20, must: false);
    check(down, 'keyboard Done brings the keyboard down');
    await shot(t, '11-set-password-filled');
    await tapKey(t, 'password_continue');
    await shot(t, '12-forget-warning');
    final sw = Stopwatch()..start();
    await tapKey(t, 'forget_ok', settleMs: 300);
    await waitFor(t, () => files.saved.isNotEmpty, 'protected export saved', seconds: 120);
    log('EXPORT protected ui_ms=${sw.elapsedMilliseconds}');
    await idle(t, 800);
    await shot(t, '13-export-protected-saved');
    final (encName, encBytes) = files.saved.removeAt(0);
    log('EXPORT name=$encName bytes=${encBytes.length}');
    check(encName.endsWith('.chobo.enc') && x.container.probe(encBytes), 'protected export is a .chobo.enc core container');
    final plain = utf8.decode(encBytes, allowMalformed: true);
    check(!plain.contains('スーパーテスト') && !plain.contains('rows.json'), 'no plaintext inside the container');

    final fresh = await deleteAll('14');
    final catsFresh = ((await fresh.op({'op': 'categories'}))['categories'] as List).length;
    files.next = PickedFile(encName, encBytes);
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_import', settleMs: 1500);
    check(hasText('This file has a password'), 'import asks for the password');
    await typeInto(t, 'open_password', 'wrong-pass-123', shotName: '15-import-password-keyboard');
    sw.reset();
    await tapKey(t, 'open_password_ok', settleMs: 300);
    await waitFor(t, () => hasText('Wrong password, or the file is damaged. Try again.'), 'wrong-password message', seconds: 120);
    log('IMPORT wrong ui_ms=${sw.elapsedMilliseconds}');
    await shot(t, '16-wrong-password');
    final rowsWrong = await BookStoreExchange(BookStore.current!).opList({'op': 'rows', 'all': true});
    final catsWrong = ((await BookStore.current!.op({'op': 'categories'}))['categories'] as List).length;
    log('AFTER_WRONG rows=${rowsWrong.length} categories=$catsWrong (fresh $catsFresh)');
    check(rowsWrong.isEmpty && catsWrong == catsFresh && !has('import_confirm'), 'wrong password: plain message, nothing imported');
    await typeInto(t, 'open_password', password);
    sw.reset();
    await tapKey(t, 'open_password_ok', settleMs: 300);
    await previewFacts('17');
    log('IMPORT right ui_ms=${sw.elapsedMilliseconds}');
    await tapKey(t, 'import_confirm', settleMs: 2500);
    await shot(t, '18-imported-protected');
    compare(await snapshot('after password'), 'password round trip');
    await showBookAndSummary(t, '19-after-password');

    // ---- C. the real Export button: the system save sheet opens
    exchangeFiles = const SystemFileGateway();
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await tapKey(t, 'exchange_export');
    await tapKey(t, 'export_continue', settleMs: 4000);
    await shot(t, '20-save-to-files-sheet');
    endRun('journey 6');
    expect(failures, isEmpty);
  });
}
