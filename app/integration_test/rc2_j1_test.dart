// Release checklist v6 (docs/release-checklist.md B.1), rc2: fresh install, no model. iOS simulator, a clean
// install (tools/rc2-sim.sh uninstalls first), no model file, software keyboard. Synthetic data only.
// The app starts in no-AI mode with the visible "model not on this phone yet" status and no popup -> scan
// synth1 -> review opens "Read without AI" with the code-filled date and registration number -> type shop and
// total (software keyboard, Done bar) -> Save -> Book shows exactly 1 row with those values (core rows) ->
// Summary Budget page shows the month total (core period document).
// Every check logs "CHOBO_RC2 PASS|FAIL <what>"; screenshots on "CHOBO_SHOT <name>".
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);
const shop = 'フレッシュマートさくら';
const total = 1569;

// ignore: avoid_print
void log(String s) => print('CHOBO_RC2 J1 $s');

final failures = <String>[];
void check(bool ok, String what) {
  log('${ok ? 'PASS' : 'FAIL'} $what');
  if (!ok) failures.add(what);
}

class ScriptedSource implements ImageSource {
  final next = <String>[];
  @override
  Future<List<String>> capture() async => next.isEmpty ? const [] : [next.removeAt(0)];
  @override
  Future<List<String>> choose() async {
    final all = [...next];
    next.clear();
    return all;
  }
}

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 900, bool must = true}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      if (must) fail('timeout waiting for $what');
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await t.pump();
  }
  return true;
}

Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 500);
  // ignore: avoid_print
  print('CHOBO_SHOT j1-$name');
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

Future<void> backToRoot(WidgetTester t) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
}

String dialogText() => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(Text))
    .evaluate()
    .map((e) => (e.widget as Text).data)
    .whereType<String>()
    .join(' | ');

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

/// The text of the review's field [key], read from the review state (the fields live in a line editor), or null.
String? fieldText(String key) => fieldValueOf(key);

/// Every [texts] must be on screen; logs each.
void expectShown(String where, Iterable<String> texts) {
  for (final s in texts) {
    check(find.text(s).evaluate().isNotEmpty || find.textContaining(s).evaluate().isNotEmpty, '$where shows "$s"');
  }
}

/// Type [value] into the field [key] with the software keyboard up, then the Done bar brings it down.
Future<void> typeWithKeyboard(WidgetTester t, String key, String value) async {
  final f = find.byKey(ValueKey(key));
  // the field may sit above the list's current position (total after merchant): reveal finds it either way
  await reveal(t, key); // opens the line editor that holds the field
  await tap(t, f, settleMs: 300);
  await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard for $key', seconds: 20, must: false);
  await idle(t, 800);
  check(keyboardInset(t) > 0, 'software keyboard up on $key (inset ${keyboardInset(t).toStringAsFixed(0)} pt)');
  check(find.byKey(const ValueKey('keyboard_bar')).evaluate().isNotEmpty, 'keyboard Done bar shown on $key');
  await t.enterText(f, value);
  await idle(t, 500);
  await shot(t, '04-keyboard-$key');
  if (find.byKey(const ValueKey('keyboard_done')).evaluate().isNotEmpty) {
    await tapKey(t, 'keyboard_done', settleMs: 300);
  }
  await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down after Done ($key)', seconds: 20, must: false);
  check(keyboardInset(t) == 0, 'Done bar brings the keyboard down ($key)');
  // amounts are shown with digit grouping (1,569) since Design A: compared without the separators
  check(fieldText(key)?.replaceAll(',', '') == value, '$key field holds "$value" (got "${fieldText(key)}")');
  await closeEditor(t); // back on the record
}

/// Book tab: go to month [ym] with the month picker (the UI path).
Future<void> bookMonth(WidgetTester t, AppLocalizations l, String ym) async {
  await tap(t, find.byKey(const Key('book-month-label')));
  final want = int.parse(ym.substring(0, 4));
  for (var i = 0; i < 20; i++) {
    final shown = (t.widget<Text>(find.byKey(const Key('book-picker-year'))).data ?? '').replaceAll(RegExp(r'\D'), '');
    final y = int.tryParse(shown) ?? want;
    if (y == want) break;
    await tap(t, find.byTooltip(y > want ? l.bookPrevYear : l.bookNextYear), settleMs: 300);
  }
  await tap(t, find.byKey(Key('book-picker-m${int.parse(ym.substring(5, 7))}')), settleMs: 1500);
}

/// Summary: step the period arrows until the month label for [ym] shows (the UI path).
Future<bool> summaryMonth(WidgetTester t, AppLocalizations l, String ym) async {
  final want = MaterialLocalizations.of(t.element(find.byKey(const ValueKey('tab_summary')))).formatMonthYear(DateTime.parse('$ym-01'));
  final now = DateTime.now();
  for (var i = 0; i < 30 && find.text(want).evaluate().isEmpty; i++) {
    final shownNow = find.text(MaterialLocalizations.of(t.element(find.byKey(const ValueKey('tab_summary')))).formatMonthYear(DateTime(now.year, now.month))).evaluate().isNotEmpty;
    // from the current month go back; otherwise first forward to the current month
    final goBack = shownNow || i >= 15;
    await tap(t, find.byTooltip(goBack ? l.summaryPrev : l.summaryNext), settleMs: 700);
  }
  return find.text(want).evaluate().isNotEmpty;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('rc2 journey 1: fresh install, no model', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    check(!File('${docs.path}/models/$modelFileName').existsSync() && !Link('${docs.path}/models/$modelFileName').existsSync(),
        'clean install: no model file');
    check(!File('${docs.path}/models/$adapterFileName').existsSync(), 'clean install: no add-on file');
    check(!File('${docs.path}/book/book.sqlite').existsSync(), 'clean install: no book yet');
    final tmp = Directory('${(await getTemporaryDirectory()).path}/rc2j1')..createSync(recursive: true);

    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', 'en'); // the text checks below are English
    final t0 = DateTime.now();
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
        seconds: 300);
    await skipOnboarding(t);
    await idle(t, 2500);
    log('start ${DateTime.now().difference(t0).inMilliseconds} ms; modelPresent=${m.modelPresent} loaded=${m.modelLoaded} '
        'enabled=${m.modelEnabled} loadInfo=${m.loadInfo.split('\n').first}');
    check(!m.modelPresent && !m.modelLoaded, 'no model: not present, not loaded (no-AI mode)');
    check(find.byType(AlertDialog).evaluate().isEmpty, 'no popup at start (dialog text: "${dialogText()}")');
    await shot(t, '01-start');
    await tapKey(t, 'tab_scan', settleMs: 800);
    check(find.byKey(const ValueKey('scan_no_ai')).evaluate().isNotEmpty, 'Scan shows the no-AI status card');
    check(find.textContaining('Model not on this phone yet').evaluate().isNotEmpty, 'status says "Model not on this phone yet"');
    check(find.byType(AlertDialog).evaluate().isEmpty, 'still no popup on the Scan tab');
    await shot(t, '02-scan-no-model');

    // ---- scan synth1 (scripted camera source)
    src.next.add(File('$imagesDir/synth1.jpg').copySync('${tmp.path}/synth1.jpg').path);
    final sw = Stopwatch()..start();
    await tapKey(t, 'take_photo');
    await tapKey(t, 'scan_done');
    await waitFor(t, () => m.items.isNotEmpty && m.items.first.finished, 'no-AI receipt', seconds: 300);
    final it = m.items.first;
    final rc = (it.result?['receipt'] as Map?) ?? const {};
    final dateIso = it.result?['date_iso'] as String?;
    final reg = rc['registration_number'] as String?;
    log('receipt in ${sw.elapsedMilliseconds} ms (ocr ${it.ocrMs} ms) status=${it.status} no_ai=${it.result?['no_ai']} date_iso=$dateIso '
        'registration=$reg (source ${it.result?['registration_number_source']}) merchant=${rc['merchant']} total=${rc['total']} error=${it.error}');
    check(it.result?['no_ai'] == true, 'read in no-AI mode (result no_ai)');
    check(dateIso != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateIso), 'code filled the date ($dateIso)');
    check(reg != null && RegExp(r'^T\d{13}$').hasMatch(reg), 'code filled the registration number ($reg)');
    await shot(t, '03-scan-read');

    // ---- the review: "Read without AI"
    await tapKey(t, 'item_${it.imagePath}', settleMs: 1500);
    FocusManager.instance.primaryFocus?.unfocus();
    await idle(t, 500);
    // the no-AI banner (decision_no_ai) asks for the shop and the total (lib/l10n recordFillIn)
    check(find.byKey(const ValueKey('decision_no_ai')).evaluate().isNotEmpty && find.textContaining('Please fill in the shop and the total').evaluate().isNotEmpty,
        'review opens in no-AI mode (fill-in banner)');
    check(fieldText('date') == dateIso, 'review date field = code-filled date (${fieldText('date')})');
    // the registration number is under More (its editor); fieldText reads it from the review state
    check(fieldText('registration') == reg, 'review registration field = code-filled number (${fieldText('registration')})');
    await t.scrollUntilVisible(find.byKey(const ValueKey('decision_no_ai')), -200, scrollable: find.byType(Scrollable).first);
    await shot(t, '03b-review-no-ai');
    check((fieldText('merchant') ?? '').isEmpty && (fieldText('total') ?? '').isEmpty,
        'shop and total left for the user (merchant "${fieldText('merchant')}", total "${fieldText('total')}")');

    // ---- type shop and total: software keyboard + Done bar
    await typeWithKeyboard(t, 'merchant', shop);
    await typeWithKeyboard(t, 'total', '$total');
    await shot(t, '05-review-typed');

    // ---- Save
    await closeEditor(t);
    await idle(t, 300);
    await t.tap(find.byKey(const ValueKey('save')));
    await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'save answer', seconds: 60);
    await idle(t, 500);
    final saved = dialogText();
    log('save dialog: $saved');
    await shot(t, '06-saved');
    for (var i = 0; i < 3 && find.byKey(const ValueKey('ok')).evaluate().isNotEmpty; i++) {
      await tapKey(t, 'ok');
    }
    await backToRoot(t);
    await idle(t, 800);
    final it2 = m.items.where((i) => i.imagePath == it.imagePath).firstOrNull ?? it;
    check(it2.reviewed == 'saved' && File('${it2.datasetDir}/final.json').existsSync(), 'the receipt is marked saved, final.json written (reviewed=${it2.reviewed})');

    // ---- Book: exactly one row with those values (core rows)
    final rows = [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live') r];
    log('ROWS ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source'], r['file_sha256'] != null]).toList())}');
    check(rows.length == 1, 'Book has exactly 1 live row (${rows.length})');
    final row = rows.isEmpty ? const <String, Object?>{} : rows.single;
    check(row['amount_jpy'] == total && row['store'] == shop && row['date'] == dateIso && row['currency'] == 'JPY',
        'the row holds the typed shop and total and the code-filled date');
    check(row['file_sha256'] != null, 'the row keeps the photo sha256');
    final ym = (dateIso ?? '').length >= 7 ? dateIso!.substring(0, 7) : '';
    final l = AppLocalizations.of(t.element(find.byKey(const ValueKey('tab_book'))))!;
    await tapKey(t, 'tab_book', settleMs: 1500);
    await bookMonth(t, l, ym);
    final doc = await BookStore.current!.month(DateTime.parse('$ym-01'));
    log('PERIOD $ym total=${doc['total']} actual_all=${doc['actual_all']} variable_actual=${doc['variable_actual']} '
        'budget_all=${doc['budget_all']} by_category=${jsonEncode(doc['by_category'])}');
    check(doc['total'] == total, 'period document $ym total = $total (${doc['total']})');
    expectShown('Book $ym', [shop, yen(total)]);
    await shot(t, '07-book');

    // ---- Summary Budget page: the month total
    await tapKey(t, 'tab_summary', settleMs: 2000);
    check(await summaryMonth(t, l, ym), 'Summary period arrows reach $ym');
    await tap(t, find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(l.summaryPageBudget)), settleMs: 1500);
    check(doc['actual_all'] == total || doc['variable_actual'] == total, 'period document actual = $total');
    expectShown('Summary Budget $ym', [yen(total)]);
    await shot(t, '08-summary-budget');

    log('END failures=${failures.length} $failures');
    expect(failures, isEmpty);
  });
}
