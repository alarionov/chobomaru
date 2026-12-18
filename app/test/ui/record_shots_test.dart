// Review shots of the review record, design A (design/review-redesign/A.html), states a–e in ja and en, for the
// coordinator (not committed goldens; the test/support/golden.dart pattern): iPhone 6.3" (402 x 874 pt at 3x),
// the app's light theme, real glyphs from the build machine's Noto Sans JP when present. Writes to
// CHOBO_RECORD_SHOTS (default build/record_shots):
//   a-read   green receipt opened anyway            b-read / b-editor   the date printed twice, its editor
//   c-read / c-editor   a questionable price among 8 items              d-read   a split with a ¥30 remainder
//   e-read / e-editor   filled in by hand, no photo kept (the drawn receipt) and the total editor
//   more     the "⋯ More" sheet
// Invented receipts only (test/support/record_fixtures.dart).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/ui/correction_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden.dart';
import '../support/record_fixtures.dart';

const _phone = Size(402, 874);
String get _out => Platform.environment['CHOBO_RECORD_SHOTS'] ?? 'build/record_shots';

Future<void> _shot(WidgetTester t, GlobalKey key, String name) async {
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 3);
    File('$_out/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
  });
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await _settle(t);
}

void main() {
  setUp(() => WidgetsApp.debugAllowBannerOverride = false);
  tearDown(() => WidgetsApp.debugAllowBannerOverride = true);
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('chobo_record_shots'));
  tearDown(() => tmp.deleteSync(recursive: true));

  for (final lang in ['ja', 'en']) {
    testWidgets('design A states a–e ($lang)', (t) async {
      await loadGoldenFonts();
      t.view.physicalSize = _phone * 3;
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      Directory(_out).createSync(recursive: true);

      Future<GlobalKey> open(RecordReceipt r, {List<String> reasons = const [], Map<String, Object?> extra = const {}, Set<String> marked = const {},
          bool photo = true, bool noAi = false, String category = 'food'}) async {
        final path = '${tmp.path}/${r.shop.hashCode}.png';
        if (photo) {
          await writeRecordPhoto(t, r, path);
          await decodePhoto(t, File(path)); // into the image cache before the Image widget asks for it
        }
        final core = RecordCore(marked: marked);
        final key = GlobalKey();
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(RepaintBoundary(
          key: key,
          child: ChoboMaterialApp(
            locale: Locale(lang),
            home: CorrectionPage(
              item: recordScan(r, reasons: reasons, extra: extra, noAi: noAi, category: category, photoPath: photo ? path : null),
              ledger: core,
              storeOp: core.op,
              writeFinal: (_, _) async {},
              onRetake: () {},
            ),
          ),
        ));
        await _settle(t);
        return key;
      }

      var k = await open(recordA);
      await _shot(t, k, 'a-read-$lang');

      k = await open(recordB, reasons: const ['date_flagged'], extra: recordBDate());
      await _shot(t, k, 'b-read-$lang');
      await _tap(t, 'banner_action');
      await _shot(t, k, 'b-editor-$lang');

      k = await open(recordC, reasons: const ['check:items_sum_to_subtotals'], marked: const {'ヨーグルト 4P'});
      await _shot(t, k, 'c-read-$lang');
      await _tap(t, 'banner_action');
      await _shot(t, k, 'c-editor-$lang');

      k = await open(recordD, category: 'daily_goods');
      for (var n = 0; n < 4; n++) {
        await _tap(t, 'item_row_$n');
        await _tap(t, 'item_cat_$n');
        await _tap(t, 'pick_cat_food');
        await _tap(t, 'editor_done');
      }
      await t.drag(find.byKey(const ValueKey('review_form')), const Offset(0, -260));
      await _settle(t);
      await _shot(t, k, 'd-read-$lang');

      k = await open(recordE, noAi: true, photo: false, category: 'daily_goods');
      await _shot(t, k, 'e-read-$lang');
      await _tap(t, 'line_total');
      await t.enterText(find.byKey(const ValueKey('total')), '1234567');
      await _settle(t);
      await _shot(t, k, 'e-editor-$lang');

      k = await open(recordA);
      await _tap(t, 'more');
      await _shot(t, k, 'more-$lang');
    });
  }
}
