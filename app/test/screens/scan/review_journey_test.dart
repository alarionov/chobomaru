// Journeys on the real Scan tab with AppModel and a fake book: relaunch -> "To review" -> Approve green;
// Approve all with a questioned receipt (plain-words confirmation); the main-category chip; an item
// recategorised on the review screen -> split preview -> a split row per category; Undo of an approval.
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_model_test.dart' show Dirs;
import '../../app/review_flow_test.dart' show FakeBook, folder, launch;
import '../../support/shell_fakes.dart' show FakeImageSource;

Widget app(AppModel m) => AppScope(
    services: m, child: ChoboMaterialApp(locale: const Locale('en'), themeMode: ThemeMode.light, home: ScanScreen(scan: m, source: FakeImageSource())));

/// Lets real file I/O and isolates finish between frames.
Future<void> settle(WidgetTester t, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await io(t, 'a 60 ms real-time wait', () => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// [work] (real file I/O: AppModel.init, a relaunch) in real time, bounded: at most [limit], then the test FAILS
/// with [what] in the message. Unbounded, a runAsync whose future never completes held the test for the 10-minute
/// test timeout and left runAsync taken, so the next test failed with "Reentrant call to runAsync() denied"
/// (full suite, 2026-12-13). A future created in the fake-async zone (a pump-driven timer or microtask) never
/// completes inside runAsync: [work] must not wait for one ([quiet] waits for those with pumps instead).
Future<T> io<T>(WidgetTester t, String what, Future<T> Function() work, {Duration limit = const Duration(seconds: 30)}) async {
  Object? error;
  T? out;
  var done = false;
  await t.runAsync(() async {
    try {
      out = await work().timeout(limit);
      done = true;
    } catch (e) {
      error = e;
    }
  });
  if (error is TimeoutException) fail('$what did not finish within ${limit.inSeconds} s of real time');
  if (error != null) throw error!;
  if (!done) fail('$what did not finish');
  return out as T;
}

/// Settles until [done] holds (real I/O under a loaded machine can take longer than any fixed budget), at most
/// [seconds] of real time; then the test FAILS naming [what] (never goes on silently with the condition unmet).
Future<void> settleUntil(WidgetTester t, bool Function() done, {int seconds = 20, String what = 'the expected state'}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!done()) {
    if (!DateTime.now().isBefore(end)) fail('$what: not reached within $seconds s of real time');
    await settle(t, rounds: 1);
  }
  await settle(t, rounds: 2);
}

/// Pumps (with real time in between) until [work], started in the fake-async zone (a save's photo copy, a
/// pending write), has completed: such a future can only complete through pumps, never inside runAsync.
Future<void> quiet(WidgetTester t, String what, Future<Object?> work, {int seconds = 20}) async {
  var finished = false;
  work.whenComplete(() => finished = true).ignore();
  await settleUntil(t, () => finished, seconds: seconds, what: what);
}

Future<void> tapKey(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  // built but below the fold (the review form is built whole; an item row wraps when the amount needs room)
  final built = find.byKey(ValueKey(key), skipOffstage: false);
  if (f.evaluate().isEmpty && built.evaluate().isNotEmpty) await t.ensureVisible(built);
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(f, 150, scrollable: find.descendant(of: find.byKey(const ValueKey('review_form')), matching: find.byType(Scrollable)).first);
  }
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await settle(t);
}

void main() {
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('relaunch -> To review (compact rows) -> Approve green -> Book; "n saved" with Undo', (t) async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: 'test/fixtures/result_accept.json');
    folder(d, '20261202T090000Z-bbbbbbbb', result: 'test/fixtures/result_ask.json', status: 'ask');
    final book = FakeBook();
    final m = launch(d, book);
    await io(t, 'AppModel.init', m.init);
    await t.pumpWidget(app(m));
    await settle(t);
    expect(find.text('To review (2)'), findsOneWidget);
    expect(find.text('Approve green (1)'), findsOneWidget);
    expect(find.text('Approve all (2)'), findsOneWidget);
    // compact rows: shop, total, the main-category chip (the classifier's label)
    expect(find.text('フレッシュマートさくら'), findsOneWidget);
    expect(find.text('¥1,569'), findsOneWidget);
    expect(find.text('Household goods'), findsOneWidget); // daily_goods (日用雑貨; en display name)
    expect(find.text('Dining out'), findsOneWidget); // dining_out (the bakery)
    await tapKey(t, 'approve_green');
    await settleUntil(t, () => find.text('1 saved').evaluate().isNotEmpty);
    expect(book.live.single['amount_jpy'], 1569);
    expect(find.text('1 saved'), findsOneWidget);
    expect(find.text('To review (1)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('approve_undo')));
    await settleUntil(t, () => book.live.isEmpty && find.text('To review (2)').evaluate().isNotEmpty);
    expect(book.live, isEmpty);
    expect(find.text('To review (2)'), findsOneWidget);
  });

  testWidgets('Approve all with a questioned receipt asks in plain words; the chip re-files without opening', (t) async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: 'test/fixtures/result_accept.json');
    final ask = folder(d, '20261202T090000Z-bbbbbbbb', result: 'test/fixtures/result_ask.json', status: 'ask');
    final book = FakeBook();
    final m = launch(d, book);
    await io(t, 'AppModel.init', m.init);
    await t.pumpWidget(app(m));
    await settle(t);
    // the chip: the picker, not the receipt
    await tapKey(t, 'cat_${m.items.firstWhere((i) => i.datasetDir!.endsWith(ask.path.split(RegExp(r'[/\\]')).last)).imagePath}');
    expect(find.byType(CorrectionPage), findsNothing);
    await tapKey(t, 'pick_cat_treats');
    expect(find.text('Treats & snacks'), findsOneWidget); // treats (嗜好品)
    await tapKey(t, 'approve_all');
    expect(find.text('1 of these has unchecked amounts. They are saved as read.'), findsOneWidget);
    await tapKey(t, 'approve_all_ok');
    await settleUntil(t, () => find.text('2 saved').evaluate().isNotEmpty);
    expect([for (final r in book.live) (r['amount_jpy'], r['category'])], [(1569, 'daily_goods'), (680, 'treats')]);
    expect(find.text('2 saved'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan_to_review')), findsNothing);
  });

  testWidgets('count everything: Approve green counts a possible duplicate too; nothing waits with a question', (t) async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: 'test/fixtures/result_accept.json');
    folder(d, '20261202T090000Z-cccccccc', result: 'test/fixtures/result_accept.json');
    final book = FakeBook();
    final m = launch(d, book);
    await io(t, 'AppModel.init', m.init);
    await t.pumpWidget(app(m));
    await settle(t);
    await tapKey(t, 'approve_green');
    await settleUntil(t, () => m.approvable(all: true).isEmpty && find.text('2 saved').evaluate().isNotEmpty);
    expect(book.live.length, 2);
    expect(find.text('2 saved'), findsOneWidget);
    expect(find.textContaining('looks already saved'), findsNothing);
    expect(find.textContaining('Looks already saved'), findsNothing);
    expect(m.approvable(all: true), isEmpty); // nothing left to review
  });

  testWidgets('an item with no tax rate still splits: the preview says which rate the core assumed', (t) async {
    folder(d, '20261201T090000Z-aaaaaaaa', result: 'test/fixtures/result_accept.json');
    final book = FakeBook();
    final m = launch(d, book);
    await io(t, 'AppModel.init', m.init);
    t.view.physicalSize = const Size(1080, 4000);
    addTearDown(t.view.reset);
    await t.pumpWidget(app(m));
    await settle(t);
    await tapKey(t, 'item_${m.items.single.imagePath}');
    await tapKey(t, 'item_row_5');
    await tapKey(t, 'item_tax_5_none'); // the rate was not read
    await tapKey(t, 'item_cat_5');
    await tapKey(t, 'pick_cat_hobbies');
    await tapKey(t, 'editor_done');
    expect(find.text('Saved as 2 entries, one per category', skipOffstage: false), findsOneWidget);
    expect(find.byKey(const ValueKey('split_refused')), findsNothing);
    expect(find.byKey(const ValueKey('split_rate_assumed_5')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('split_rate_assumed_5'))).data, contains('10% assumed'));
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(t);
  });

  testWidgets('review screen: one item recategorised -> split preview (the core\'s amounts) -> split rows', (t) async {
    final dir = folder(d, '20261201T090000Z-aaaaaaaa', result: 'test/fixtures/result_accept.json');
    final book = FakeBook();
    final m = launch(d, book);
    await io(t, 'AppModel.init', m.init);
    t.view.physicalSize = const Size(1080, 4000);
    addTearDown(t.view.reset);
    await t.pumpWidget(app(m));
    await settle(t);
    await tapKey(t, 'item_${m.items.single.imagePath}');
    expect(find.byType(CorrectionPage), findsOneWidget);
    expect(find.byKey(const ValueKey('split_preview')), findsNothing); // one category: never mentioned
    expect(find.text('Household goods'), findsWidgets);
    // 乾電池 単3 4本 (¥548) -> hobbies, in its editor
    await tapKey(t, 'item_row_5');
    await tapKey(t, 'item_cat_5');
    await tapKey(t, 'pick_cat_hobbies');
    await tapKey(t, 'editor_done');
    expect(find.text('Saved as 2 entries, one per category', skipOffstage: false), findsOneWidget);
    // the parts as the (fake) core's dry run allocates them
    expect(t.widget<Text>(find.byKey(const ValueKey('split_daily_goods'))).data, '¥1,021');
    expect(t.widget<Text>(find.byKey(const ValueKey('split_hobbies'))).data, '¥548');
    expect(find.byKey(const ValueKey('split_unallocated')), findsNothing);
    // a total the items do not explain: the remainder is shown, counted under the main category
    await tapKey(t, 'line_total');
    await t.enterText(find.byKey(const ValueKey('total')), '1600');
    await settle(t);
    await tapKey(t, 'editor_done');
    final rest = find.byKey(const ValueKey('split_unallocated'), skipOffstage: false);
    expect(find.descendant(of: rest, matching: find.text('¥31'), skipOffstage: false), findsOneWidget);
    expect(find.descendant(of: rest, matching: find.text('Counted under Household goods'), skipOffstage: false), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const ValueKey('split_daily_goods'), skipOffstage: false)).data, '¥1,052');
    FocusManager.instance.primaryFocus?.unfocus();
    await tapKey(t, 'save');
    await settle(t);
    await tapKey(t, 'ok');
    await settle(t);
    expect([for (final r in book.live) (r['category'], r['amount_jpy'])], [('daily_goods', 1052), ('hobbies', 548)]);
    expect(book.undo.single.$2, startsWith('apply receipt ')); // one event, one undo step
    expect(File('${dir.path}/final.json').readAsStringSync(), contains('"item_categories"'));
    expect(find.byKey(const ValueKey('scan_to_review')), findsNothing);
  });
}
