import 'dart:async';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/scan/not_receipt_page.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/result_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/golden.dart';
import '../../support/shell_fakes.dart';

Widget app(FakeApp f, FakeImageSource src, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) =>
    AppScope(services: f, child: ChoboMaterialApp(locale: locale, themeMode: mode, home: ScanScreen(scan: f, source: src)));

void main() {
  setUpAll(loadGoldenFonts);
  testWidgets('multi-shot: take, "Take another?", take, done -> one batch of two', (t) async {
    final f = FakeApp();
    final src = FakeImageSource(shots: ['/c/1.jpg', '/c/2.jpg']);
    await t.pumpWidget(app(f, src));
    expect(find.byKey(const ValueKey('scan_empty')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('take_photo')));
    await t.pumpAndSettle();
    expect(find.text('Take another?'), findsOneWidget);
    expect(find.textContaining('1 photo taken.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('scan_another')));
    await t.pumpAndSettle();
    expect(find.textContaining('2 photos taken.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('scan_done')));
    await t.pumpAndSettle();
    expect(src.captures, 2);
    expect(f.processed, [
      ['/c/1.jpg', '/c/2.jpg']
    ]);
    expect(find.text('フレッシュマートさくら'), findsNWidgets(2));
    expect(find.text('¥1,569'), findsNWidgets(2));
  });

  testWidgets('choose photos; model loaded first; Processing (n) with stage, timer, Cancel; shooting stays possible', (t) async {
    final f = FakeApp(loaded: false);
    final gate = Completer<void>();
    f.hold = gate.future;
    final src = FakeImageSource(chosen: ['/p/a.jpg', '/p/b.jpg']);
    await t.pumpWidget(app(f, src));
    await t.tap(find.byKey(const ValueKey('pick')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(f.loads, 1);
    expect(find.text('Processing (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan_stage')), findsOneWidget);
    expect(find.text('Reading (2/3)'), findsOneWidget);
    expect(find.byKey(const ValueKey('scan_elapsed')), findsOneWidget);
    expect(find.byKey(const ValueKey('queued_/p/b.jpg')), findsOneWidget);
    // the queue runs in the background: the user can keep shooting
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('take_photo'))).onPressed, isNotNull);
    await t.tap(find.byKey(const ValueKey('cancel')));
    expect(f.cancelledItems.single.imagePath, '/p/a.jpg');
    gate.complete();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan_progress')), findsNothing);
    expect(find.text('To review (2)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('item_/p/a.jpg')));
    await t.pumpAndSettle();
    expect(find.byType(CorrectionPage), findsOneWidget);
    // Discard on the review screen (under More): the receipt leaves "To review"
    await t.tap(find.byKey(const ValueKey('more')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('discard')));
    await t.pumpAndSettle();
    expect(f.reviewed, {'/p/a.jpg': 'discarded'});
    expect(find.text('To review (1)'), findsOneWidget);
  });

  testWidgets('Cancelled receipt: Process again / Discard; a queued one can be cancelled', (t) async {
    final f = FakeApp();
    final c = Processed('/p/c.jpg')
      ..stage = ProcessStage.done
      ..status = 'cancelled';
    f.items.add(c);
    await t.pumpWidget(app(f, FakeImageSource()));
    expect(find.text('Cancelled'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('retry_/p/c.jpg')));
    await t.pumpAndSettle();
    expect(f.retried, [c]);
    await t.tap(find.byKey(const ValueKey('discard_/p/c.jpg')));
    await t.pumpAndSettle();
    expect(f.reviewed['/p/c.jpg'], 'discarded');
    expect(find.text('Cancelled'), findsNothing);

    final gate = Completer<void>();
    f.hold = gate.future;
    f.processPaths(['/p/1.jpg', '/p/2.jpg']);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('queued_cancel_/p/2.jpg')));
    expect(f.cancelledItems.single.imagePath, '/p/2.jpg');
    gate.complete();
    await t.pumpAndSettle();
  });

  testWidgets('not a receipt: its own screen; Retake takes a photo and queues it in place', (t) async {
    final f = FakeApp();
    final n = Processed('/p/page.jpg')
      ..stage = ProcessStage.done
      ..status = 'not_receipt'
      ..result = {'decision': 'not_receipt', 'reasons': ['not_receipt:no_amount'], 'not_receipt': {'reason': 'no_amount'}};
    f.items.add(n);
    final src = FakeImageSource(shots: ['/c/new.jpg']);
    await t.pumpWidget(app(f, src));
    expect(find.text('Not a receipt'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('item_/p/page.jpg')));
    await t.pumpAndSettle();
    expect(find.byType(NotReceiptPage), findsOneWidget);
    expect(find.textContaining('no amounts were found'), findsOneWidget);
    expect(find.byKey(const ValueKey('manual')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('retake')));
    await t.pumpAndSettle();
    expect(find.byType(NotReceiptPage), findsNothing);
    expect(src.captures, 1);
    expect(f.retaken, {'/p/page.jpg': '/c/new.jpg'});
  });

  testWidgets('blocked without OCR', (t) async {
    final f = FakeApp()..scanBlocker = 'ocr';
    await t.pumpWidget(app(f, FakeImageSource()));
    expect(find.text('Text reading is not available.'), findsOneWidget);
    expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('pick'))).onPressed, isNull);
  });

  testWidgets('interrupted receipt: Process resumes it, Dismiss drops it', (t) async {
    final f = FakeApp();
    const a = Interrupted(imagePath: '/root/dataset/A/original.jpg', folder: '/root/dataset/A', sourceName: 'IMG_1.jpg');
    const b = Interrupted(imagePath: '/root/dataset/B/original.jpg', folder: '/root/dataset/B', sourceName: 'IMG_2.jpg');
    f.interrupted.addAll([a, b]);
    await t.pumpWidget(app(f, FakeImageSource()));
    expect(find.text('Not finished — process again?'), findsNWidgets(2));
    await t.tap(find.byKey(const ValueKey('interrupted_process')).first);
    await t.pumpAndSettle();
    expect(f.resumed, [a]);
    await t.tap(find.byKey(const ValueKey('interrupted_dismiss')));
    await t.pumpAndSettle();
    expect(f.dismissed, [b]);
    expect(find.text('Not finished — process again?'), findsNothing);
  });

  testWidgets('model loading at launch: spinner + timer, buttons off; missing model points to Settings', (t) async {
    final f = FakeApp(loaded: false)
      ..modelLoading = true
      ..modelLoadStarted = DateTime.now().subtract(const Duration(seconds: 3));
    await t.pumpWidget(app(f, FakeImageSource()));
    expect(find.byKey(const ValueKey('model_loading')), findsOneWidget);
    expect(find.text('Loading model…'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('take_photo'))).onPressed, isNull);
    f
      ..modelLoading = false
      ..modelLoadStarted = null
      ..modelLoaded = true
      ..notifyListeners();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('model_loading')), findsNothing);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('take_photo'))).onPressed, isNotNull);

    var opened = 0;
    final g = FakeApp(loaded: false)..scanBlocker = 'missing';
    await t.pumpWidget(AppScope(
        services: g,
        child: ChoboMaterialApp(locale: const Locale('en'), home: ScanScreen(scan: g, source: FakeImageSource(), onOpenSettings: () => opened++))));
    await t.tap(find.byKey(const ValueKey('open_settings')));
    expect(opened, 1);
  });

  testWidgets('earlier receipts (history) are listed and open a read-only result', (t) async {
    final f = FakeApp();
    Processed old(String folder, String fixtureName) => Processed('/root/dataset/$folder/original.jpg', datasetDir: '/root/dataset/$folder', history: true)
      ..stage = ProcessStage.done
      ..result = fixture(fixtureName)
      ..status = '${fixture(fixtureName)['decision']}';
    f.history.addAll([old('20261203T090000Z-33333333', 'result_ask'), old('20261201T090000Z-11111111', 'result_accept')]);
    await t.pumpWidget(app(f, FakeImageSource()));
    expect(find.byKey(const ValueKey('scan_empty')), findsNothing);
    expect(find.text('Earlier receipts'), findsOneWidget);
    expect(find.byKey(const ValueKey('history_/root/dataset/20261203T090000Z-33333333')), findsOneWidget);
    expect(find.byKey(const ValueKey('history_/root/dataset/20261201T090000Z-11111111')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('history_/root/dataset/20261201T090000Z-11111111')));
    await t.pumpAndSettle();
    expect(find.byType(ResultPage), findsOneWidget);
    expect(find.byKey(const ValueKey('history_note')), findsOneWidget);
    expect(find.byKey(const ValueKey('correct')), findsNothing);
    expect(find.byKey(const ValueKey('save_as_is')), findsNothing);
  });

  testWidgets('golden: scan (to review; progress spinners never settle, so no queue here)', (t) async {
    final f = FakeApp();
    final notReceipt = Processed('/c/IMG_0002.jpg')
      ..stage = ProcessStage.done
      ..status = 'not_receipt'
      ..result = {'decision': 'not_receipt', 'not_receipt': {'reason': 'too_few_lines'}};
    f.items.addAll([notReceipt, fixtureItem('result_accept'), fixtureItem('result_ask')]);
    f.history.add(Processed('/root/dataset/20261201T090000Z-11111111/original.jpg', datasetDir: '/root/dataset/20261201T090000Z-11111111', history: true)
      ..stage = ProcessStage.done
      ..result = fixture('result_accept')
      ..status = 'accept');
    await shootGoldens(t, 'shell-scan', (locale, mode) => app(f, FakeImageSource(), locale: locale, mode: mode));
  });
}
