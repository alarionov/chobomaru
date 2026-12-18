// The store build's gate (owner ruling 2026-12-13): without an active entitlement only the subscribe screen and,
// through its "Settings and export" link, Settings are reachable; Scan, Book and Summary are not. Settings' export and
// import work without a subscription. A lapse mid-use closes the locked views and keeps a receipt in Review pending.
// could_not_check with a remembered, unexpired expiry stays entitled. The dev build is unchanged (no paywall).
import 'dart:async';

import 'package:chobomaru/app/app_model.dart' show BulkApproval, Processed, ReviewServices;
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/receipt_save.dart' show ReceiptStore;
import 'package:chobomaru/app/save_guard.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/subscription/channel_store.dart';
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/app/subscription/subscription_store.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/screens/subscribe/subscribe_screen.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories;
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixtures.dart';
import '../review_flow_test.dart' show FakeBook;
import '../../support/fake_exchange_store.dart';
import '../../support/fake_subscription_store.dart';
import '../../support/shell_fakes.dart';

const en = Locale('en');
final later = DateTime.utc(2027, 5, 10, 9);

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget app(FakeApp f, SubscriptionController c, {bool store = true}) => SubscriptionScope(
      controller: c,
      child: AppScope(
        services: f,
        child: ChoboMaterialApp(locale: en, home: HomePage(model: f, imageSource: FakeImageSource(), showChat: false, store: store)),
      ),
    );

Future<void> done(WidgetTester t, SubscriptionController c) async {
  await t.pumpWidget(const SizedBox());
  c.dispose();
}

void expectLocked(WidgetTester t) {
  expect(find.byType(SubscribeScreen), findsOneWidget);
  expect(find.byType(NavigationBar), findsNothing, reason: 'no tab bar while locked');
  for (final type in [ScanScreen, BookScreen, SummaryScreen]) {
    expect(find.byType(type, skipOffstage: false), findsNothing, reason: '$type is not built at all');
  }
  for (final k in ['tab_scan', 'tab_book', 'tab_summary', 'tab_settings']) {
    expect(find.byKey(ValueKey(k)), findsNothing);
  }
}

void main() {
  group('not entitled: only the subscribe screen and Settings', () {
    for (final (name, reading) in <(String, StoreReading?)>[
      ('never subscribed', const StoreReading(state: 'none')),
      ('expired', const StoreReading(state: 'expired')),
      ('revoked', const StoreReading(state: 'revoked')),
      ('billing retry', const StoreReading(state: 'inBillingRetryPeriod')),
      ('could not check, nothing remembered', null),
      ('unverified only', const StoreReading(state: 'subscribed', verified: false, unverified: true)),
    ]) {
      testWidgets('$name: the app opens on the subscribe screen; every tab is unreachable', (t) async {
        tall(t);
        final f = FakeApp()..settings.lastTab = 1;
        final c = testController(FakeSubscriptionStore(reading: reading));
        await c.start();
        await t.pumpWidget(app(f, c));
        await t.pumpAndSettle();
        expectLocked(t);
        // a screen asking for a tab changes nothing
        for (final tab in [0, 1, 2]) {
          f.tabRequest.value = tab;
          await t.pumpAndSettle();
          expectLocked(t);
        }
        await done(t, c);
      });
    }

    testWidgets('checking at launch (nothing remembered): the subscribe screen, not the tabs', (t) async {
      final f = FakeApp();
      final c = testController(FakeSubscriptionStore());
      await t.pumpWidget(app(f, c));
      await t.pump(); // a running progress bar: never settles
      expectLocked(t);
      expect(find.byKey(const ValueKey('subscribe_checking')), findsOneWidget);
      await c.start();
      await t.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      await done(t, c);
    });

    testWidgets('"Settings and export" opens Settings (with the subscription section); its back returns; no way into a locked view', (t) async {
      tall(t);
      final f = FakeApp();
      final c = testController(FakeSubscriptionStore(reading: const StoreReading(state: 'none')));
      await c.start();
      await t.pumpWidget(app(f, c));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('subscribe_settings')));
      await t.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(SubscribeScreen), findsNothing);
      for (final k in ['settings_subscription_status', 'settings_restore', 'settings_terms', 'settings_privacy', 'exchange_export', 'exchange_import',
        'wipe', 'about_licenses', 'locale']) {
        await t.scrollUntilVisible(find.byKey(ValueKey(k)), 200, scrollable: find.byType(Scrollable).first);
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      expect(find.text('No active subscription'), findsOneWidget);
      for (final type in [ScanScreen, BookScreen, SummaryScreen]) {
        expect(find.byType(type, skipOffstage: false), findsNothing);
      }
      await t.tap(find.byKey(const ValueKey('settings_back')));
      await t.pumpAndSettle();
      expectLocked(t);
      await done(t, c);
    });

    testWidgets('Restore purchases in Settings opens the app once StoreKit has it', (t) async {
      tall(t);
      final f = FakeApp();
      final s = FakeSubscriptionStore(reading: const StoreReading(state: 'none'))..afterRestore = const StoreReading(state: 'subscribed');
      final c = testController(s);
      await c.start();
      await t.pumpWidget(app(f, c));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('subscribe_settings')));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const ValueKey('settings_restore')), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.byKey(const ValueKey('settings_restore')));
      await t.pumpAndSettle();
      expect(s.restores, 1);
      expect(find.byType(NavigationBar), findsOneWidget);
      await done(t, c);
    });
  });

  group("Settings' export and import work without a subscription", () {
    late FakeExchangeStore store;
    late _Files files;
    final now = DateTime(2027, 4, 10, 9, 30);
    setUp(() async {
      files = _Files();
      store = await seededBook();
      exchangeFiles = files;
      exchangeFactory = (_) => BookExchange(store: store, appVersion: '0.1.0-test', container: const FakeProtectedContainer(), clock: () => now);
    });
    tearDown(() {
      exchangeFiles = const SystemFileGateway();
      exchangeFactory = defaultExchange;
    });

    Future<SubscriptionController> lockedSettings(WidgetTester t) async {
      tall(t);
      final c = testController(FakeSubscriptionStore(reading: const StoreReading(state: 'expired')));
      await c.start();
      await t.pumpWidget(app(FakeApp(), c));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('subscribe_settings')));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const ValueKey('exchange_import')), 200, scrollable: find.byType(Scrollable).first);
      return c;
    }

    testWidgets('export: the book file is saved', (t) async {
      final c = await lockedSettings(t);
      await t.tap(find.byKey(const ValueKey('exchange_export')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('export_continue')));
      await t.pumpAndSettle();
      expect(files.saved.single, 'chobomaru-book-2027-04-10.chobo.zip');
      expect(find.text('chobomaru-book-2027-04-10.chobo.zip: Saved'), findsOneWidget);
      await done(t, c);
    });

    testWidgets('import of their own export: preview, then Import', (t) async {
      final src = await seededBook();
      final file = await BookExchange(store: src, appVersion: '0.1.0-test', container: const FakeProtectedContainer(), clock: () => now).buildExport();
      store = await freshBook();
      files.next = PickedFile('chobo-book.chobo.zip', file.bytes);
      final c = await lockedSettings(t);
      await t.tap(find.byKey(const ValueKey('exchange_import')));
      await t.pumpAndSettle();
      expect(find.text('Check before importing'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('import_confirm')));
      await t.pumpAndSettle();
      expect(find.text('Imported 5 rows.'), findsOneWidget);
      expect(find.byType(SettingsScreen), findsOneWidget, reason: 'still in Settings, still locked');
      expect(find.byType(NavigationBar), findsNothing);
      await done(t, c);
    });
  });

  group('entitled', () {
    testWidgets('subscribed: the tabs as before', (t) async {
      final c = testController(FakeSubscriptionStore());
      await c.start();
      await t.pumpWidget(app(FakeApp(), c));
      await t.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(SubscribeScreen), findsNothing);
      expect(find.byType(NavigationDestination), findsNWidgets(4));
      await done(t, c);
    });

    testWidgets('could_not_check with a remembered, unexpired expiry stays entitled (offline subscriber)', (t) async {
      final prefs = <String, Object?>{kSubscriptionPrefKey: StoredEntitlement(expires: later, seen: DateTime.utc(2027, 4, 9)).toJson()};
      final c = testController(FakeSubscriptionStore(reading: null), prefs: prefs);
      await c.start();
      await t.pumpWidget(app(FakeApp(), c));
      await t.pumpAndSettle();
      expect(c.status, const EntitlementStatus(EntitlementState.entitled, fromStored: true));
      expect(find.byType(NavigationBar), findsOneWidget);
      await done(t, c);
    });
  });

  group('a lapse mid-use', () {
    testWidgets('a receipt open in Review: the views close to the subscribe screen; the receipt stays pending', (t) async {
      tall(t);
      final f = FakeApp()..settings.lastTab = 0;
      final it = fixtureItem('result_accept');
      f.items.add(it);
      final s = FakeSubscriptionStore();
      final c = testController(s);
      await c.start();
      await t.pumpWidget(app(f, c));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('item_${it.imagePath}')));
      await t.pumpAndSettle();
      expect(find.byType(CorrectionPage), findsOneWidget);
      s.reading = const StoreReading(state: 'expired');
      s.updatesController.add(null); // Transaction.updates
      await t.pumpAndSettle();
      expect(find.byType(CorrectionPage), findsNothing);
      expectLocked(t);
      expect(textOfKey(t, 'subscribe_status'), 'Your subscription has ended. Your data is still on this iPhone.');
      expect(it.reviewed, isNull, reason: 'not saved, not discarded: still to review');
      expect(f.reviewed, isEmpty);
      // subscribed again: the receipt is still in To review
      s.reading = const StoreReading(state: 'subscribed');
      await c.check();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scan_to_review')), findsOneWidget);
      expect(find.byKey(ValueKey('item_${it.imagePath}')), findsOneWidget);
      await done(t, c);
    });

    testWidgets('a page opened from Book closes without saving (no draft exists: nothing is saved without the user)', (t) async {
      final f = FakeApp()..settings.lastTab = 1;
      final s = FakeSubscriptionStore();
      final c = testController(s);
      await c.start();
      await t.pumpWidget(app(f, c));
      await t.pumpAndSettle();
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      var saved = false;
      nav.push(MaterialPageRoute<void>(builder: (_) => Scaffold(key: const ValueKey('entry_form'), body: TextButton(onPressed: () => saved = true, child: const Text('Save')))));
      await t.pumpAndSettle();
      s.reading = const StoreReading(state: 'revoked');
      c.didChangeAppLifecycleState(AppLifecycleState.resumed); // resume re-checks
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('entry_form')), findsNothing);
      expect(saved, isFalse);
      expectLocked(t);
      await done(t, c);
    });

    testWidgets('lapse while in Settings: Settings stays (an export is not interrupted), its back leads to the subscribe screen', (t) async {
      final f = FakeApp()..settings.lastTab = 4;
      final s = FakeSubscriptionStore();
      final c = testController(s);
      await c.start();
      await t.pumpWidget(app(f, c));
      await t.pumpAndSettle();
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(key: ValueKey('settings_subpage'))));
      await t.pumpAndSettle();
      s.reading = const StoreReading(state: 'expired');
      await c.check();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_subpage')), findsOneWidget, reason: 'opened from Settings: kept');
      nav.pop();
      await t.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      await t.tap(find.byKey(const ValueKey('settings_back')));
      await t.pumpAndSettle();
      expectLocked(t);
      await done(t, c);
    });
  });

  // class regression (2026-12-13): a lapse while a Review save is running used to close the page before the save
  // cleared "To review", so the saved receipt stayed listed there and a later save added it twice
  group('a lapse mid-save', () {
    testWidgets('the lock waits for the running save; the receipt is saved exactly once and leaves "To review"; no second write', (t) async {
      tall(t);
      final book = HeldBook();
      final f = ReviewApp(book)..settings.lastTab = 0;
      final it = fixtureItem('result_accept');
      f.items.add(it);
      final s = FakeSubscriptionStore();
      final c = testController(s);
      await c.start();
      await t.pumpWidget(app(f, c));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('item_${it.imagePath}')));
      await t.pumpAndSettle();
      final page = t.state<CorrectionPageState>(find.byType(CorrectionPage));
      book.hold = Completer<void>();
      unawaited(page.save());
      await t.pump();
      expect(book.writes, 1, reason: 'the save is in the book write');
      expect(saveGuard.busy, isTrue);
      unawaited(page.save()); // a second tap while saving
      // the subscription lapses now (Transaction.updates)
      s.reading = const StoreReading(state: 'expired');
      s.updatesController.add(null);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(c.entitled, isFalse);
      expect(find.byType(CorrectionPage), findsOneWidget, reason: 'the lock waits for the running save');
      expect(find.byType(SubscribeScreen), findsNothing);
      book.hold!.complete();
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.pumpAndSettle();
      expect(saveGuard.busy, isFalse);
      expect(book.writes, 1, reason: 'saved exactly once');
      expect(it.reviewed, 'saved', reason: 'cleared from "To review" by the save itself');
      expect(f.reviewed[it.imagePath], 'saved');
      expect(find.byType(CorrectionPage), findsNothing);
      expectLocked(t);
      expect(find.byType(AlertDialog), findsNothing, reason: 'the "Saved" dialog closed with the views');
      // subscribed again: nothing to review, so the receipt cannot be saved a second time
      s.reading = const StoreReading(state: 'subscribed');
      await c.check();
      await t.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_to_review')), findsNothing);
      expect(find.byKey(ValueKey('item_${it.imagePath}')), findsNothing);
      expect(book.writes, 1);
      await done(t, c);
    });

    test('SaveGuard: idle waits for every running save', () async {
      final g = SaveGuard();
      final a = Completer<void>(), b = Completer<void>();
      final r1 = g.run(() => a.future), r2 = g.run(() => b.future);
      var idle = false;
      unawaited(g.idle().then((_) => idle = true));
      a.complete();
      await r1;
      await pumpEventQueue();
      expect(idle, isFalse);
      b.complete();
      await r2;
      await pumpEventQueue();
      expect(idle, isTrue);
      expect(g.busy, isFalse);
      await g.idle(); // at once when nothing runs
    });
  });

  group('dev build unchanged', () {
    late List<String> calls;
    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('chobo/store'), (call) async {
        calls.add(call.method);
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('chobo/store'), null));

    testWidgets('no paywall: the tabs, no subscription section in Settings, and the chobo/store channel is never called', (t) async {
      tall(t);
      final c = testController(subscriptionStoreFor(store: false));
      await c.start();
      await c.check();
      await t.pumpWidget(app(FakeApp()..settings.lastTab = 4, c, store: false));
      await t.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(SubscribeScreen), findsNothing);
      expect(find.byKey(const ValueKey('settings_subscription_status'), skipOffstage: false), findsNothing);
      expect(find.byKey(const ValueKey('settings_back')), findsNothing);
      expect(calls, isEmpty);
      await done(t, c);
    });

    // The App Review release candidate: a store build with CHOBO_PAYWALL off (the default) is the dev build's gate.
    testWidgets('store build, paywall off (default): every tab opens, no subscribe UI, zero chobo/store calls', (t) async {
      tall(t);
      final c = testController(subscriptionStoreFor(store: true));
      expect(c.paywall, isFalse);
      await c.start();
      await c.check();
      final f = FakeApp();
      await t.pumpWidget(app(f, c));
      await t.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      for (final (key, type) in [('tab_scan', ScanScreen), ('tab_book', BookScreen), ('tab_summary', SummaryScreen), ('tab_settings', SettingsScreen)]) {
        await t.tap(find.byKey(ValueKey(key)));
        await t.pumpAndSettle();
        expect(find.byType(type), findsOneWidget, reason: key);
        expect(find.byType(SubscribeScreen), findsNothing);
      }
      expect(find.byKey(const ValueKey('settings_subscription_status'), skipOffstage: false), findsNothing);
      expect(find.byKey(const ValueKey('settings_restore'), skipOffstage: false), findsNothing);
      expect(calls, isEmpty, reason: 'Dart never calls chobo/store with the paywall off');
      await done(t, c);
    });

    testWidgets('no SubscriptionScope at all (screens built alone): the tabs', (t) async {
      final f = FakeApp();
      await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: en, home: HomePage(model: f, imageSource: FakeImageSource(), showChat: false))));
      await t.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('the store implementation does use the channel (so the dev check above is meaningful)', (t) async {
      final s = ChannelSubscriptionStore();
      await s.entitlement().catchError((_) => const StoreReading(state: 'none'));
      expect(calls, ['entitlement']);
    });
  });
}

String textOfKey(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key))).data!;

class _Files implements FileGateway {
  final saved = <String>[];
  PickedFile? next;
  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async {
    saved.add(fileName);
    return fileName;
  }

  @override
  Future<PickedFile?> pick() async => next;
}

/// The book of the review screen, whose receipt write can be held (to lapse the subscription mid-save).
class HeldBook extends FakeBook {
  Completer<void>? hold;
  int writes = 0;
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    if ((e['options'] as Map?)?['dry_run'] != true) {
      writes++;
      if (hold != null) await hold!.future;
    }
    return super.apply(e);
  }
}

/// FakeApp with the review screen's book.
class ReviewApp extends FakeApp implements ReviewServices {
  ReviewApp(this.held);
  final HeldBook held;
  @override
  List<(String, String)> get categoryChoices => defaultCategories;
  @override
  String categoryOf(Processed it) => 'food';
  @override
  ReceiptStore? get receiptStore => held.store;
  @override
  void setCategory(Processed it, String category) {}
  @override
  List<Processed> approvable({required bool all}) => const [];
  @override
  Future<BulkApproval> approve({required bool all}) async => BulkApproval(const []);
  @override
  Future<int> undoApproval(BulkApproval a) async => 0;
}
