// App Store screenshots: one journey per language on the iOS simulator (tools/store-screens-sim.sh), the
// store build (--dart-define=CHOBO_STORE=true: chat hidden, no developer UI), the real core and the real model.
// The book is INVENTED (integration_test/store_demo_data.dart) and seeded through the app's own save paths:
// manual entries as the manual entry form sends them (buildManualEvent, countEverythingEvent, countHeldAtOnce),
// fixed costs, budgets and rates through the store's setup op (what the Summary's fixed-cost form and import
// send), fixed months as the core's "post a fixed month" event, and item rules as the review screen proposes and
// confirms them. The scanned receipts are invented, drawn ones (tools/store_synth_receipts.py), read by the
// real OCR and model: the review shot needs a real reading, and the Scan list shows what the reading decided
// (green: ready, amber: needs a look). The store build has no way to restore read receipts (data-set capture is
// compiled out), so the list's receipts are read for real: the review receipt plus CHOBO_STORE_LIST.
//
// Shots, each printed as "CHOBO_SHOT <lang>-<nn>-<name>" once the screen has settled (the host takes the
// screenshot while the test holds the screen for CHOBO_SHOT_HOLD seconds):
//   01-scan-list    Scan: "To review" with the read receipts, green (ready) and amber (needs a look)
//   02-review       the review screen: the drawn receipt with a questionable item marked
//   03-book         the Book, anchor month
//   04-budget       Summary > Budget
//   05-charts       Summary > Charts, scrolled so the legend's last row ("Groups") is whole above the tab bar
//   06-rules        the review screen's category rule ("Always file … as …?") dialog
// The en run seeds the English demo names (store_demo_data.dart demoEnglish) and checks that the default
// categories and payment methods show their English names (checkEnglishNames). The scanned receipt
// (s1_burger) stays Japanese in both runs: it is the receipt image.
//   07-duplicates   Find duplicates (only when the core answers it: with a core before pass15 the page says it
//                   needs an update; then the shot is skipped and "CHOBO_SHOT_SKIPPED" is printed)
//   08-export       Settings > Export: what to export
//   09-onboarding   the introduction's privacy screen ("Everything stays on this iPhone"), after the welcome; taken first (the
//                   introduction shows on the first start), numbered last
// No debug banner: WidgetsApp.debugAllowBannerOverride = false (the simulator runs integration tests in debug
// mode only; the app's MaterialApp is left as it is).
// Defines: CHOBO_SHOT_LANG (ja | en), CHOBO_STORE_IMAGES (folder of the invented receipts),
// CHOBO_STORE_RECEIPT (default s1_burger), CHOBO_STORE_LIST (more receipts for the Scan list, comma separated,
// default s2_grocery,s3_cafe), CHOBO_SHOT_MONTH (default 2026-12), CHOBO_SHOT_HOLD.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/manual_entry_page.dart' show buildManualEvent;
import 'package:chobomaru/screens/onboarding/onboarding.dart' show kOnboardingDoneKey;
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/display_names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'store_demo_data.dart';
import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const shotLang = String.fromEnvironment('CHOBO_SHOT_LANG', defaultValue: 'ja');
const storeImages = String.fromEnvironment('CHOBO_STORE_IMAGES');
const storeReceipt = String.fromEnvironment('CHOBO_STORE_RECEIPT', defaultValue: 's1_burger');
const storeList = String.fromEnvironment('CHOBO_STORE_LIST', defaultValue: 's2_grocery,s3_cafe');
const shotMonth = String.fromEnvironment('CHOBO_SHOT_MONTH', defaultValue: demoAnchor);

/// Prints `CHOBO_SHOT <lang>-<nn>-<name>` for the host.
Future<void> storeShot(WidgetTester t, String nn, String name, {bool keepFocus = false}) async {
  check(find.byType(CheckedModeBanner).evaluate().isEmpty, '$nn-$name: no debug banner');
  await shot(t, '$shotLang-$nn-$name', keepFocus: keepFocus);
}

/// en: the default categories and payment methods show their English names (lib/ui/display_names.dart), so
/// no Text on screen holds a default's canonical Japanese name (data quoted in a sentence left out).
void checkEnglishNames(String where) {
  if (shotLang != 'en') return;
  final texts = [
    for (final e in find.byType(Text).evaluate())
      ((e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? '').replaceAll(RegExp("'[^']*'|“[^”]*”"), '')
  ];
  final shown = {
    for (final n in [...canonicalCategoryNames.values, ...canonicalPaymentNames.values])
      if (texts.any((s) => s.contains(n))) n
  };
  check(shown.isEmpty, '$where: English category and payment names (Japanese default names seen: $shown)');
}

void skipShot(String nn, String name, String why) {
  // ignore: avoid_print
  print('CHOBO_SHOT_SKIPPED $shotLang-$nn-$name ($why)');
}

/// Copies the invented receipt into the app's temp folder (bytes, and so the EXIF date, unchanged).
Future<String> copyStoreReceipt(String n) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/store')..createSync(recursive: true);
  return File('$storeImages/$n.jpg').copySync('${tmp.path}/$n.jpg').path;
}

/// The invented book, through the app's save paths. Returns the number of live rows afterwards.
Future<int> seedDemoBook(WidgetTester t, AppModel m) async {
  final book = m.book!;
  final now = DateTime.now();
  final at = isoLocal(now);
  final months = demoMonths(shotMonth);
  final first = months.first;

  // the core's categories as this book has them (fixed-cost group included)
  final cats = {for (final c in ((await book.op({'op': 'categories'}))['categories'] as List? ?? const []).cast<Map>()) '${c['id']}'};
  log('categories $cats');
  final info = await book.op({'op': 'info'});
  log('book_start ${info['book_start']}');

  // budgets, fixed costs, rates: setup (as the fixed-cost form and the import send them)
  await book.op({
    'op': 'setup',
    'budgets': [for (final e in demoBudgets.entries) {'category': e.key, 'monthly': e.value, 'from': first}],
    'at': at,
  });
  await book.op({'op': 'setup', 'fixed_items': [for (final f in demoFixedIn(shotLang)) f.toJson(first)], 'at': at});
  await book.op({'op': 'setup', 'fx_rates': demoFxRates(shotMonth), 'at': at});

  // manual rows: the manual entry form's event and save path
  var n = 0, counted = 0;
  Future<void> manual(DemoRow r) async {
    final event = buildManualEvent(
      eventId: 'store-manual-${++n}',
      received: now,
      date: r.date,
      amount: r.amount,
      category: r.category,
      payment: r.payment,
      shop: r.shop,
      note: r.note,
    );
    final res = await book.apply(event); // counted at once (core pass15 default)
    if (res['outcome'] == 'added') {
      counted++;
    } else {
      log('manual NOT counted $r -> ${jsonEncode(res)}');
    }
  }

  final rows = demoRows(shotMonth, lang: shotLang);
  for (final r in rows) {
    await manual(r);
  }
  for (final r in demoDuplicate(shotMonth, lang: shotLang)) {
    await manual(r);
  }
  check(counted == rows.length + 2, 'every manual row counted ($counted of ${rows.length + 2})');

  // fixed months: the core's "post a fixed month" event
  var posted = 0;
  for (final ym in months) {
    for (final f in demoFixedPosted(shotMonth, ym)) {
      final r = await book.apply({'event_id': 'store-${f.id}-$ym', 'received': at, 'source': 'fixed', 'fixed_item': f.id, 'month': ym});
      if (r['outcome'] == 'added') {
        posted++;
      } else {
        log('fixed $ym ${f.id} -> ${jsonEncode(r)}');
      }
    }
  }
  log('fixed months posted $posted');

  // item rules: what the review screen's "Always file … as …?" proposes and confirms
  final rs = ReceiptStore.current();
  for (final r in demoRulesIn(shotLang)) {
    if (rs == null) break;
    final p = await rs.proposeItemRule(itemLabel: r.item, category: r.category, now: now);
    if (p['valid'] == true && p['needs_category'] == null) {
      final c = await rs.confirmItemRule(p, now);
      log('rule ${r.item} -> ${r.category}: ${jsonEncode(c)}');
    } else {
      log('rule ${r.item} -> ${r.category} refused: ${jsonEncode(p)}');
    }
  }
  m.bookChanged();
  final live = (await liveRows()).length;
  log('SEEDED months=${months.join(',')} manual=$counted fixed=$posted live_rows=$live shops=${demoShopNames(shotMonth, lang: shotLang).length}');
  return live;
}

CorrectionPageState reviewState(WidgetTester t) => t.state<CorrectionPageState>(find.byType(CorrectionPage));

/// The review form's list (not the receipt view's panes).
Finder formScroll() => find.ancestor(of: find.byKey(const ValueKey('items_title')), matching: find.byType(Scrollable)).first;

/// Scrolls the review form until [key] is built (down first, then up).
Future<bool> reviewShow(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty && editorRowOf(key) != null) {
    await reveal(t, key); // a field / chip of an item's line editor: the item's row is tapped
    return f.evaluate().isNotEmpty;
  }
  if (f.evaluate().isEmpty && editorOpen()) await closeEditor(t);
  for (final delta in [150.0, -150.0]) {
    if (f.evaluate().isNotEmpty) break;
    try {
      await t.scrollUntilVisible(f, delta, scrollable: formScroll(), maxScrolls: 30);
    } catch (_) {}
  }
  return f.evaluate().isNotEmpty;
}

/// Scrolls the review form so that [key]'s bottom sits near the bottom of the screen (the drawn receipt stays
/// above it as far as the screen allows).
Future<void> bringUpFromBottom(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty) return;
  final screen = t.view.physicalSize / t.view.devicePixelRatio;
  final bottom = t.getRect(f.first).bottom;
  final target = screen.height - 140; // above the Save bar
  if (bottom > target) {
    await t.drag(formScroll(), Offset(0, target - bottom));
    await idle(t, 800);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsApp.debugAllowBannerOverride = false; // no "DEBUG" ribbon in the screenshots
  tag = 'CHOBO_STORE';

  testWidgets('App Store screenshots ($shotLang)', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    log('store build=$kStoreBuild chat=$kChatEnabled developer=${developerUi()} lang=$shotLang month=$shotMonth receipt=$storeReceipt');
    check(kStoreBuild, 'built with --dart-define=CHOBO_STORE=true');
    await ensureModelFiles(t, 'store_$shotLang');

    // ---- start: the introduction is shown once more, in the language of this run
    final src = ScriptedSource();
    final m = AppModel();
    await m.readSettings();
    await m.setPref('locale', shotLang);
    await m.setPref(kOnboardingDoneKey, false);
    await m.setPref('last_tab', 1);
    await m.setPref('book_month', shotMonth);
    await m.setPref('summary_period', {'kind': 'month', 'anchor': shotMonth});
    if (!m.keepPhotos) await m.setKeepPhotos(true);
    runApp(ChoboApp(model: m, imageSource: src));
    await t.pump();
    await waitFor(t, () => has('onboarding_welcome'), 'the introduction', seconds: 60);
    await idle(t, 1500);
    await tapKey(t, 'onboarding_next', settleMs: 1500); // past the welcome to "Everything stays on this iPhone"

    // 09: "Everything stays on this iPhone" (shown on the first start, so taken first)
    check(has('onboarding_stays'), 'the introduction shows "Everything stays on this iPhone"');
    await storeShot(t, '09', 'onboarding');
    await tapKey(t, 'onboarding_skip', settleMs: 1500);

    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
        seconds: 300);
    await dismissDialogs(t);
    await waitModel(t, m, 'store');
    check(m.modelLoaded, 'the model is loaded');
    check(!has('tab_chat'), 'no chat tab in the store build');

    // ---- an empty book, then the invented one
    await m.wipe(dataset: true, book: true, exportedFirst: false);
    await waitFor(t, () => BookStore.current != null && !m.bookOpening, 'book reopened', seconds: 120);
    await idle(t, 800);
    final live = await seedDemoBook(t, m);
    check(live > 150, 'the invented book has its rows ($live)');

    // ---- the drawn receipts (real OCR + model): the review receipt first, then the Scan list's others
    final extra = [for (final n in storeList.split(',')) if (n.trim().isNotEmpty) n.trim()];
    final read = await pickAndRead(t, m, src, [await copyStoreReceipt(storeReceipt), for (final n in extra) await copyStoreReceipt(n)]);
    final it = read.first;

    // 01: the Scan list, "To review": green (ready) and amber (needs a look)
    final statuses = [for (final r in read) r.status];
    log('SCANLIST ${[for (final r in read) '${r.sourceName}=${r.status}'].join(' ')}');
    check(statuses.contains('accept') && statuses.contains('ask'), 'the Scan list shows a ready and a needs-a-look receipt ($statuses)');
    await tapKey(t, 'tab_scan', settleMs: 800);
    // the screen from its top (the pick buttons, then the list); further down only if the list starts below it
    final vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
    if (vertical.evaluate().isNotEmpty) t.state<ScrollableState>(vertical.first).position.jumpTo(0);
    await idle(t, 400);
    if (!has('item_${read.last.imagePath}')) await reveal(t, 'item_${read.last.imagePath}');
    await idle(t, 800);
    checkEnglishNames('01-scan-list');
    await storeShot(t, '01', 'scan-list');

    await openReview(t, it);
    await waitFor(t, () => has('receipt_view'), 'the receipt strip', seconds: 30, must: false);
    await waitFor(t, () => reviewState(t).suspects != null, 'the questionable-items check', seconds: 30, must: false);
    final st = reviewState(t);
    final marked = [for (final s in st.suspects?.items ?? const <SuspectItem>[]) if (s.suspect) s.index];
    log('REVIEW items=${jsonEncode([for (final f in st.items) [f.name.text, f.amount.text]])} marked=$marked');

    // 02: the photo strip with the record and a questionable item's row marked (flagged, with its reason as the note)
    if (marked.isNotEmpty && await reviewShow(t, 'item_row_${marked.first}')) {
      await bringUpFromBottom(t, 'item_row_${marked.first}');
      check(has('receipt_view') && has('item_row_${marked.first}'), 'review: the receipt strip and the marked item\'s row on one screen');
    } else {
      log('REVIEW shape=none: the model\'s items added up or the core marked nothing; the shot shows the drawn receipt only');
      await t.ensureVisible(find.byKey(const ValueKey('receipt_view')));
      await idle(t, 800);
    }
    checkEnglishNames('02-review');
    await storeShot(t, '02', 'review');

    // 06: a category rule from this receipt ("Always file アップルパイ as 嗜好品?")
    var pie = -1;
    for (var n = 0; n < st.items.length; n++) {
      if (st.items[n].name.text.contains('パイ')) pie = n;
    }
    if (pie < 0) pie = st.items.length - 1;
    if (pie >= 0 && await reviewShow(t, 'item_cat_$pie')) {
      await moveItem(t, pie, 'treats', keepEditor: true); // the rule offer is in the item's editor
      await waitFor(t, () => has('item_rule_$pie'), 'the rule offer', seconds: 20, must: false);
      if (has('item_rule_$pie')) {
        await tapKey(t, 'item_rule_$pie', settleMs: 1500);
        await waitFor(t, () => has('rule_dialog'), 'the rule dialog', seconds: 20, must: false);
        check(has('rule_dialog'), 'the rule dialog is shown');
        checkEnglishNames('06-rules');
        await storeShot(t, '06', 'rules');
        if (has('rule_cancel')) await tapKey(t, 'rule_cancel', settleMs: 800);
        await closeEditor(t);
      } else {
        check(false, 'the review screen offers a rule after moving item $pie');
        skipShot('06', 'rules', 'no rule offer');
      }
    } else {
      check(false, 'the receipt has an item to move');
      skipShot('06', 'rules', 'no item');
    }
    await backToRoot(t); // not saved: the receipt stays in "To review"
    await dismissDialogs(t);

    // 03: the Book
    await tapKey(t, 'tab_book', settleMs: 2000);
    check(has('book-total'), 'the Book shows the month\'s totals');
    checkEnglishNames('03-book');
    await storeShot(t, '03', 'book');

    // 04 / 05: Summary pages
    await tapKey(t, 'tab_summary', settleMs: 2500);
    final l = AppLocalizations.of(t.element(find.byKey(const Key('summary-pages'))))!;
    Future<void> page(String label) =>
        tap(t, find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(label)), settleMs: 1800);
    await page(l.summaryPageBudget);
    checkEnglishNames('04-budget');
    await storeShot(t, '04', 'budget');
    await page(l.summaryPageCharts);
    // the legend's last row ("Groups") whole, just above the tab bar (it was cut at the page's top, 2026-12-13)
    final groupRows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('donut-group-'));
    final legendRows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('donut-legend-'));
    final lastRow = groupRows.evaluate().isNotEmpty ? groupRows.last : legendRows.last;
    if (lastRow.evaluate().isNotEmpty) {
      await Scrollable.ensureVisible(t.element(lastRow), alignment: 1, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      await idle(t, 800);
      final tabs = t.getRect(find.byType(NavigationBar));
      check(t.getRect(lastRow).bottom <= tabs.top, 'charts: the legend\'s last row is above the tab bar');
    } else {
      check(false, 'charts: the donut legend is shown');
    }
    checkEnglishNames('05-charts');
    await storeShot(t, '05', 'charts');
    await page(l.summaryPageBudget); // the next run starts on the first page again

    // 07: Find duplicates (the core's op lands with pass15)
    await tapKey(t, 'tab_book', settleMs: 1500);
    await tapKey(t, 'book-menu', settleMs: 1000);
    await tapKey(t, 'book-menu-find-duplicates', settleMs: 2500);
    await waitFor(t, () => has('dup-unavailable') || has('dup-none') || has('dup-exact-remove') || find.byType(Card).evaluate().isNotEmpty,
        'Find duplicates', seconds: 30, must: false);
    if (has('dup-unavailable')) {
      log('DUPLICATES the core has no find op yet (pass15): "needs an update"');
      skipShot('07', 'duplicates', 'waits for core pass15');
    } else if (has('dup-none')) {
      check(false, 'Find duplicates lists the seeded copy');
      skipShot('07', 'duplicates', 'the core found none');
    } else {
      await storeShot(t, '07', 'duplicates');
    }
    await backToRoot(t);

    // 08: Export
    await settingsShow(t, 'exchange_export');
    await tapKey(t, 'exchange_export', settleMs: 1500);
    await waitFor(t, () => has('export_kind_book'), 'the export choices', seconds: 20, must: false);
    check(has('export_kind_book'), 'the export choices are shown');
    await storeShot(t, '08', 'export');
    final cancel = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
    if (cancel.evaluate().isNotEmpty) await tap(t, cancel.first);
    await settingsShow(t, 'about_intro'); // back to the top half of Settings
    await tapKey(t, 'tab_book', settleMs: 800);

    endRun('store-$shotLang');
    expect(failures, isEmpty);
  });
}
