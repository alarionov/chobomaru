// App Store screenshots of the store-PACKS build (tools/ios/store-screens-packs-sim.sh): the r2 journey of the approved
// set appstore-submission/06-screenshots (src/chobo_poc_v9_shots integration_test/store_screens_test.dart, 2026-12-13),
// adapted for packs: CHOBO_MODEL_DELIVERY=packs, the model comes through the app's own Download (Settings) from the
// stand-in asset-pack server, not inside the app; the tab bar has the Chat tab (kChatInStore), no shot shows Chat;
// 07 is Settings from its top with the downloaded AI model (07-settings-model). Invented book
// (store_demo_data.dart) and code-drawn receipts only (tools/store_synth_receipts.py).
// Shots ("CHOBO_SHOT <lang>-<nn>-<name>"; the host takes the screenshot while the test holds CHOBO_SHOT_HOLD s):
//   01-scan  02-reading  03-review  04-book  05-summary-budget  06-charts  07-settings-model  08-stays
//   spares: 20-budgets, 21-rules. The original's notes on each shot are in the v9 shots copy.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/app/model_delivery.dart' show ModelDeliveryKind, kModelDeliveryKind;
import 'package:chobomaru/app/packs/pack_delivery.dart' show AiModelState;
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/manual_entry_page.dart' show buildManualEvent;
import 'package:chobomaru/screens/onboarding/onboarding.dart' show kOnboardingDoneKey;
import 'package:chobomaru/screens/settings/settings_screen.dart' show SettingsScreen;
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
const storeReceipt = String.fromEnvironment('CHOBO_STORE_RECEIPT', defaultValue: 's2_grocery_plain');
const storeList = String.fromEnvironment('CHOBO_STORE_LIST', defaultValue: 's1_burger,s3_cafe');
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
Future<String> copyStoreReceipt(String n, {String? as}) async {
  final tmp = Directory('${(await getTemporaryDirectory()).path}/store')..createSync(recursive: true);
  return File('$storeImages/$n.jpg').copySync('${tmp.path}/${as ?? n}.jpg').path;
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

/// Settings > AI model > Download, until ready; then the Scan tab's ready notice is dismissed (it would sit above
/// the Scan list). Nothing to fetch when the model is already there (the second language).
Future<void> fetchPacks(WidgetTester t, AppModel m) async {
  log('packs: ${m.packs.aiState.name}');
  if (m.packs.aiState != AiModelState.ready) {
    await settingsShow(t, 'ai_model_download');
    await tapKey(t, 'ai_model_download', settleMs: 500);
    await waitFor(t, () => m.packs.aiState == AiModelState.ready, 'packs ready', seconds: 1200);
    log('packs: ready');
  }
  await tapKey(t, 'tab_scan', settleMs: 1000);
  for (var i = 0; i < 25 && !has('ai_model_ready_notice'); i++) {
    await idle(t, 200);
  }
  if (has('ai_model_ready_ok')) await tapKey(t, 'ai_model_ready_ok', settleMs: 800);
  check(!has('ai_model_ready_notice'), 'packs: no ready notice left on the Scan tab');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsApp.debugAllowBannerOverride = false; // no "DEBUG" ribbon in the screenshots
  tag = 'CHOBO_STORE';

  testWidgets('App Store screenshots, packs ($shotLang)', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    log('store build=$kStoreBuild chat=$kChatEnabled developer=${developerUi()} lang=$shotLang month=$shotMonth receipt=$storeReceipt');
    check(kStoreBuild, 'built with --dart-define=CHOBO_STORE=true');
    check(kModelDeliveryKind == ModelDeliveryKind.packs, 'built with --dart-define=CHOBO_MODEL_DELIVERY=packs');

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

    // 08: "Everything stays on this iPhone" (shown on the first start, so taken first, numbered last)
    check(has('onboarding_stays'), 'the introduction shows "Everything stays on this iPhone"');
    await storeShot(t, '08', 'stays');
    await tapKey(t, 'onboarding_skip', settleMs: 1500);

    await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null && BookStore.current != null, 'init',
        seconds: 300);
    await dismissDialogs(t);
    await fetchPacks(t, m);
    await waitModel(t, m, 'store');
    check(m.modelLoaded, 'the model is loaded');
    check(has('tab_chat') == kChatEnabled, 'the Chat tab as the build says (kChatInStore)');

    // ---- an empty book, then the invented one
    await m.wipe(dataset: true, book: true, exportedFirst: false);
    await waitFor(t, () => BookStore.current != null && !m.bookOpening, 'book reopened', seconds: 120);
    await idle(t, 800);
    final live = await seedDemoBook(t, m);
    check(live > 150, 'the invented book has its rows ($live)');

    // ---- the drawn receipts (real OCR + model), copied under camera-like names (the queue shows file names).
    // r2 order: the review receipt (default s2_grocery_plain: white paper, reads clean), then CHOBO_STORE_LIST.
    final extra = [for (final n in storeList.split(',')) if (n.trim().isNotEmpty) n.trim()];
    final sources = [storeReceipt, ...extra];
    final paths = [for (var i = 0; i < sources.length; i++) await copyStoreReceipt(sources[i], as: 'IMG_${2041 + i}')];
    final names = [for (final p in paths) p.split('/').last];
    src.next.addAll(paths);
    await tapKey(t, 'tab_scan', settleMs: 600);
    // 02: reading, with Chobomaru's long-wait card. Reduce Motion is simulated (the iOS 27 simulator does not pass
    // it to apps) so the card shows the mascot's still, not a frame of the loop.
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    await tapKey(t, 'pick', settleMs: 300);
    await waitFor(t, () => has('scan_reading_mascot'), 'the reading card with the mascot', seconds: 120, must: false);
    if (has('scan_reading_mascot')) {
      await idle(t, 1500);
      check(has('brand_progress_still'), '02-reading: the mascot still (Reduce Motion)');
      checkEnglishNames('02-reading');
      await storeShot(t, '02', 'reading');
    } else {
      check(false, 'the reading card with the mascot is shown');
      skipShot('02', 'reading', 'no reading card');
    }
    t.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await waitFor(t, () => names.every((n) => byName(m, n)?.finished == true) && !m.busy, 'read ${names.join(', ')}', seconds: 1800);
    await idle(t, 1000);
    final read = [for (final n in names) byName(m, n)!];
    for (final it in read) {
      logResult(it, m);
    }
    final bySource = {for (var i = 0; i < sources.length; i++) sources[i].replaceAll('_plain', ''): read[i]};
    final it = read.first;

    // Screenshots show the UI, not an accuracy claim: the shop names (en: English, as the en demo book has them)
    // and the burger's category are pinned here, so a run's reading cannot put a burger under Groceries.
    const pinnedShops = {
      'ja': {'s1_burger': 'ぱくぱくバーガー 駅前店', 's2_grocery': 'やまびこマート 東町店', 's3_cafe': 'ことり珈琲'},
      'en': {'s1_burger': 'Pakupaku Burger Station', 's2_grocery': 'Maple Market East', 's3_cafe': 'Little Bird Coffee'},
    };
    const pinnedCategory = {'s1_burger': 'dining_out', 's2_grocery': 'food', 's3_cafe': 'dining_out'};
    for (final e in bySource.entries) {
      final rc = e.value.result?['receipt'];
      final shop = pinnedShops[shotLang]?[e.key];
      if (rc is Map && shop != null) {
        try {
          rc['merchant'] = shop;
        } catch (err) {
          log('PIN shop ${e.key} failed: $err');
        }
      }
      if (pinnedCategory[e.key] case final c?) m.setCategory(e.value, c);
    }
    await idle(t, 800);
    log('PINNED ${[for (final e in bySource.entries) '${e.key}=${(e.value.result?['receipt'] as Map?)?['merchant']}/${m.categoryOf(e.value)}'].join(' ')}');

    // 01: the Scan list, "To review": green (ready) and amber (needs a look)
    final statuses = [for (final r in read) r.status];
    log('SCANLIST ${[for (final r in read) '${r.sourceName}=${r.status}'].join(' ')}');
    check(statuses.contains('accept') && statuses.contains('ask'), 'the Scan list shows a ready and a needs-a-look receipt ($statuses)');
    await tapKey(t, 'tab_scan', settleMs: 800);
    final vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
    if (vertical.evaluate().isNotEmpty) t.state<ScrollableState>(vertical.first).position.jumpTo(0);
    await idle(t, 400);
    if (!has('item_${read.last.imagePath}')) await reveal(t, 'item_${read.last.imagePath}');
    await idle(t, 800);
    checkEnglishNames('01-scan');
    await storeShot(t, '01', 'scan');

    // 03: the review of a receipt that reads clean (green), framed from the top in both languages
    check(it.status == 'accept', '03-review: the review receipt reads clean (${it.status})');
    await openReview(t, it);
    await waitFor(t, () => has('receipt_view'), 'the receipt strip', seconds: 30, must: false);
    await waitFor(t, () => reviewState(t).suspects != null, 'the questionable-items check', seconds: 30, must: false);
    final st = reviewState(t);
    final marked = [for (final s in st.suspects?.items ?? const <SuspectItem>[]) if (s.suspect) s.index];
    log('REVIEW items=${jsonEncode([for (final f in st.items) [f.name.text, f.amount.text]])} marked=$marked');
    check(marked.isEmpty, '03-review: nothing marked on the clean receipt ($marked)');
    t.state<ScrollableState>(formScroll()).position.jumpTo(0);
    await idle(t, 1200);
    checkEnglishNames('03-review');
    await storeShot(t, '03', 'review');
    await backToRoot(t); // not saved: the receipt stays in "To review"
    await dismissDialogs(t);

    // 21 (spare, not in the set): the rule offer. offerItemRules is off by default since v8, so it is turned on
    // first (as j11 does); the offer is in the moved item's editor.
    await m.setOfferItemRules(true);
    final burger = bySource['s1_burger'];
    if (burger != null) {
      await openReview(t, burger);
      final bs = reviewState(t);
      var pie = -1;
      for (var n = 0; n < bs.items.length; n++) {
        if (bs.items[n].name.text.contains('パイ')) pie = n;
      }
      if (pie < 0) pie = bs.items.length - 1;
      if (pie >= 0 && await reviewShow(t, 'item_cat_$pie')) {
        await moveItem(t, pie, 'treats', keepEditor: true);
        await waitFor(t, () => has('item_rule_$pie'), 'the rule offer', seconds: 20, must: false);
        check(has('item_rule_$pie'), 'the review screen offers a rule after moving item $pie (offerItemRules on)');
        if (has('item_rule_$pie')) {
          await tapKey(t, 'item_rule_$pie', settleMs: 1500);
          await waitFor(t, () => has('rule_dialog'), 'the rule dialog', seconds: 20, must: false);
          check(has('rule_dialog'), 'the rule dialog is shown');
          await storeShot(t, '21', 'rules');
          if (has('rule_cancel')) await tapKey(t, 'rule_cancel', settleMs: 800);
        } else {
          skipShot('21', 'rules', 'no rule offer');
        }
        await closeEditor(t);
      } else {
        skipShot('21', 'rules', 'no item');
      }
      await backToRoot(t);
      await dismissDialogs(t);
    }
    await m.setOfferItemRules(false);

    // 04: the Book
    await tapKey(t, 'tab_book', settleMs: 2000);
    check(has('book-total'), 'the Book shows the month\'s totals');
    checkEnglishNames('04-book');
    await storeShot(t, '04', 'book');

    // 05 / 06: Summary pages
    await tapKey(t, 'tab_summary', settleMs: 2500);
    final l = AppLocalizations.of(t.element(find.byKey(const Key('summary-pages'))))!;
    Future<void> page(String label) =>
        tap(t, find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(label)), settleMs: 1800);
    await page(l.summaryPageBudget);
    checkEnglishNames('05-summary-budget');
    await storeShot(t, '05', 'summary-budget');
    await page(l.summaryPageCharts);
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
    checkEnglishNames('06-charts');
    await storeShot(t, '06', 'charts');
    await page(l.summaryPageBudget);

    // 20 (spare): the Budgets screen (Settings > Budgets)
    await settingsShow(t, 'budgets');
    await tapKey(t, 'budgets', settleMs: 2000);
    await waitFor(t, () => has('budgets-list'), 'the budgets screen', seconds: 30, must: false);
    await idle(t, 800);
    check(has('budgets-list'), 'the budgets screen is shown');
    await storeShot(t, '20', 'budgets');
    await backToRoot(t);
    if (has('budgets-discard')) await tapKey(t, 'budgets-discard', settleMs: 800);
    await backToRoot(t);
    // 07: Settings from its top: the AI model, downloaded (packs)
    await settingsShow(t, 'model_switch');
    final scrollS = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
    t.state<ScrollableState>(scrollS).position.jumpTo(0);
    await idle(t, 1000);
    check(has('model_switch') && has('model_state') && !has('model_bundled'), 'Settings shows the downloaded model line (packs)');
    log('SETTINGS model_state "${textUnder('model_state')}"');
    await storeShot(t, '07', 'settings-model');
    await tapKey(t, 'tab_book', settleMs: 800);

    endRun('store-$shotLang');
    expect(failures, isEmpty);
  });
}
