// Large accessibility text on a small phone (375 x 667, iPhone SE) in ja and en: no screen may overflow,
// at text x2 and at x3.1 (iOS's largest accessibility size, AX5: body text 17 -> 53 pt). Each main screen
// is pumped, scrolled through, and every "A RenderFlex overflowed" (or any other layout error) is
// collected; the test fails listing screen, language and the first line of each error.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/book/find_duplicates_page.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/book/book_fakes.dart' as bookf;
import '../screens/book/fake_duplicates.dart';
import '../screens/onboarding_test.dart' as onboarding;
import '../screens/scan/result_page_test.dart' as review;
import '../screens/scan/scan_screen_test.dart' as scan;
import '../screens/settings/settings_screen_test.dart' as settings;
import '../screens/summary/fakes.dart';
import '../screens/summary/summary_test.dart' as summary;
import '../support/golden.dart';
import '../support/shell_fakes.dart';

const kSmallPhone = Size(375, 667);

/// Text x2, and iOS's largest accessibility size (AX5, about x3.1).
const kScales = [2.0, 3.1];

/// Pumps [build] at [scale] on the small phone, scrolls every scrollable to its end, and returns the
/// layout errors (overflows) reported meanwhile.
Future<List<String>> layoutErrors(WidgetTester t, Widget Function() build, {double scale = 2.0, Future<void> Function(WidgetTester)? then}) async {
  t.view.physicalSize = kSmallPhone * 3;
  t.view.devicePixelRatio = 3;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  final errors = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    // the first line and where (the widget that made the overflowing flex: file and line)
    final where = RegExp(r'file:///\S*?lib/(\S+)').firstMatch(d.toString())?.group(1) ?? '';
    errors.add('${d.exceptionAsString().split('\n').first} $where');
  };
  try {
    await t.pumpWidget(build());
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50))); // real IO (fixtures, artifacts)
    await t.pump();
    await t.pumpAndSettle();
    if (then != null) await then(t);
    for (var pass = 0; pass < 12; pass++) {
      final s = find.byType(Scrollable);
      if (s.evaluate().isEmpty) break;
      await t.drag(s.first, const Offset(0, -500), warnIfMissed: false);
      await t.pumpAndSettle();
    }
  } finally {
    FlutterError.onError = old;
  }
  return errors;
}

void main() {
  setUpAll(loadGoldenFonts); // the machine's Japanese font when there (real widths); else the test font
  setUp(() => summarySpecStore.current = null);

  final screens = <String, Widget Function(Locale)>{
    'scan': (loc) => scan.app(FakeApp(), FakeImageSource(), locale: loc),
    'review': (loc) => review.review(FakeApp(), fixtureItem('result_accept'), locale: loc),
    'review-ask': (loc) => review.review(FakeApp(), fixtureItem('result_ask'), locale: loc),
    'receipt-view': (loc) => ChoboMaterialApp(
          locale: loc,
          home: Scaffold(
              body: SingleChildScrollView(
                  child: ReceiptView(
                      layout: ReceiptLayout.fromOcr(
                          (jsonDecode(File('test/fixtures/ocr_ppocr_synth1.json').readAsStringSync()) as Map).cast<String, Object?>())!))),
        ),
    'book': (loc) => bookf.bookApp(
        BookScreen(source: bookf.FakeLedger.load(), initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)),
        locale: loc),
    'summary': (loc) => summary.app(SummaryScreen(source: FixturePeriodSource(), clock: () => DateTime(2027, 3, 20)), locale: loc),
    'settings': (loc) => settings.app(FakeApp(), locale: loc),
    'onboarding': (loc) => onboarding.gate(FakeApp(), locale: loc),
    'find-duplicates': (loc) {
      final l = bookf.FakeLedger.load();
      seedDuplicates(l);
      final s = bookf.FakeServices();
      return bookf.bookApp(FindDuplicatesPage(source: FakeDuplicates(l), services: s), services: s, locale: loc);
    },
  };

  for (final scale in kScales) {
    for (final MapEntry(key: name, value: build) in screens.entries) {
      for (final lang in ['ja', 'en']) {
        testWidgets('$name ($lang) at text x$scale on 375x667: no overflow', (t) async {
          if (needsJapaneseFont case final why?) return markTestSkipped(why);
          final errs = await layoutErrors(t, () => build(Locale(lang)), scale: scale);
          expect(errs, isEmpty, reason: '$name/$lang x$scale: ${errs.toSet().join(' | ')}');
        });
      }
    }
  }

  test('every dropdown in lib/ fills its width (a long label at large text is cut, not overflowing)', () {
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      for (final m in RegExp(r'DropdownButton(?:FormField)?<[^>]*>\(').allMatches(s)) {
        var depth = 1, k = m.end;
        while (depth > 0 && k < s.length) {
          final c = s[k++];
          if (c == '(') depth++;
          if (c == ')') depth--;
        }
        if (!s.substring(m.start, k).contains('isExpanded: true')) bad.add('${f.path}:${s.substring(0, m.start).split('\n').length}');
      }
    }
    expect(bad, isEmpty, reason: 'set isExpanded: true');
  });

  for (final scale in kScales) {
  for (final lang in ['ja', 'en']) {
    testWidgets('onboarding ($lang): every page at text x$scale', (t) async {
      final errs = await layoutErrors(t, () => onboarding.gate(FakeApp(), locale: Locale(lang)), scale: scale, then: (t) async {
        // the welcome, privacy and the model: each is laid out (and the last scrolled by layoutErrors)
        for (var i = 0; i < 2; i++) {
          await t.tap(find.byKey(const ValueKey('onboarding_next')));
          await t.pumpAndSettle();
        }
        expect(find.text(lang == 'ja' ? '2 / 2' : '2 of 2'), findsOneWidget);
      });
      expect(errs, isEmpty, reason: 'onboarding/$lang x$scale: ${errs.toSet().join(' | ')}');
    });
  }
  }
}
