import 'dart:io';
import 'dart:ui' as ui;

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/golden.dart';
import 'fakes.dart';

final _clock = DateTime(2027, 3, 20);

Widget app(Widget home, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light, FakeServices? services}) => AppScope(
      services: services ?? FakeServices(),
      child: MaterialApp(
        locale: locale,
        themeMode: mode,
        theme: lightTheme,
        darkTheme: darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

void main() {
  setUpAll(loadGoldenFonts);
  setUp(() => summarySpecStore.current = null);

  testWidgets('no book: plain empty state', (t) async {
    await t.pumpWidget(app(const SummaryScreen()));
    await t.pumpAndSettle();
    expect(find.text('No book is open yet.'), findsOneWidget);
  });

  testWidgets('totals: amounts in other currencies are listed, not converted', (t) async {
    t.view.physicalSize = const Size(393 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final src = FixturePeriodSource()
      ..extra = {
        'other_currencies': [
          {'currency': 'USD', 'rows': 2, 'actual_original': 12.34, 'budget_original': 0}
        ]
      };
    await t.pumpWidget(app(SummaryScreen(source: src, clock: () => _clock)));
    await t.pumpAndSettle();
    expect(find.text('¥60,687'), findsWidgets); // the core's yen figures (JPY rows only)
    expect(find.text('plus USD 12.34, not converted'), findsOneWidget);
  });

  testWidgets('totals: no other currencies, no line', (t) async {
    t.view.physicalSize = const Size(393 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final src = FixturePeriodSource()..extra = {'other_currencies': []};
    await t.pumpWidget(app(SummaryScreen(source: src, clock: () => _clock)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('summary-other-currencies')), findsNothing);
  });

  testWidgets('month: default spec pages from the core document', (t) async {
    t.view.physicalSize = const Size(393 * 3, 2400 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final src = FixturePeriodSource();
    await t.pumpWidget(app(SummaryScreen(source: src, clock: () => _clock)));
    await t.pumpAndSettle();
    expect(find.text('Variable costs'), findsOneWidget);
    expect(find.text('Dining out'), findsOneWidget); // 外食費 from the book's category set, by its en name
    expect(find.text('¥28,390'), findsOneWidget); // over budget (dining_out)
    expect(find.text('−¥3,390'), findsOneWidget); // remaining, from the document
    expect(find.text('¥60,687'), findsOneWidget); // total row: variable_actual (the fixed row is in Fixed)
    await t.tap(find.text('Payment'));
    await t.pumpAndSettle();
    expect(find.text('Suica'), findsOneWidget);
    await t.tap(find.text('Charts'));
    await t.pumpAndSettle();
    expect(find.text('By category'), findsOneWidget);
    expect(find.text('Month by month'), findsNothing); // trend is for year / YTD
    expect(src.calls.where((c) => c['kind'] == 'month'), hasLength(1));
  });

  testWidgets('year: requests the 12 month documents for the trend; switcher works', (t) async {
    t.view.physicalSize = const Size(393 * 3, 2800 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final src = FixturePeriodSource();
    await t.pumpWidget(app(SummaryScreen(source: src, clock: () => _clock)));
    await t.pumpAndSettle();
    await t.tap(find.text('Year'));
    await t.pumpAndSettle();
    await t.tap(find.text('Charts'));
    await t.pumpAndSettle();
    expect(find.text('Month by month'), findsOneWidget);
    expect(src.calls.where((c) => c['kind'] == 'month' && c['start'].toString().startsWith('2027-')).length, greaterThanOrEqualTo(12));
    expect(src.calls.last['kind'], anyOf('month', 'year'));
    expect(find.text('2027'), findsOneWidget);
    await t.tap(find.text('Quarter'));
    await t.pumpAndSettle();
    expect(find.text('2027 Q1'), findsOneWidget);
    await t.tap(find.text('YTD'));
    await t.pumpAndSettle();
    expect(src.calls.any((c) => c['kind'] == 'year_to_date' && c['as_of'] == '2027-03-20'), isTrue);
  });

  testWidgets('period choice is stored in prefs and restored', (t) async {
    final svc = FakeServices();
    await t.pumpWidget(app(SummaryScreen(source: FixturePeriodSource(), clock: () => _clock), services: svc));
    await t.pumpAndSettle();
    await t.tap(find.text('Quarter'));
    await t.pumpAndSettle();
    expect(svc.prefs['summary_period'], {'kind': 'quarter', 'anchor': '2027-03'});
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app(SummaryScreen(source: FixturePeriodSource(), clock: () => _clock), services: svc));
    await t.pumpAndSettle();
    expect(find.text('2027 Q1'), findsOneWidget);
  });

  testWidgets('unknown block renders an unsupported card, not a crash', (t) async {
    summarySpecStore.current = ViewSpec.fromJson({
      'version': 1,
      'blocks': [
        {'type': 'sparkly', 'path': 'total'},
        {'type': 'totals', 'fields': [{'path': 'total', 'label': 'total', 'format': 'yen'}]},
      ]
    });
    await t.pumpWidget(app(SummaryScreen(source: FixturePeriodSource(), clock: () => _clock)));
    await t.pumpAndSettle();
    expect(find.text('This block is not supported: sparkly'), findsOneWidget);
    expect(find.text('¥63,965'), findsOneWidget);
  });

  testWidgets('goldens: summary month (budget) and year (charts)', (t) async {
    t.view.physicalSize = const Size(393 * 3, 852 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.runAsync(() => Directory(goldenOut).create(recursive: true));
    for (final kind in ['month', 'year']) {
      for (final lower in [false, true]) {
        for (final mode in [ThemeMode.light, ThemeMode.dark]) {
          for (final locale in const [Locale('ja'), Locale('en')]) {
            final key = GlobalKey();
            await t.pumpWidget(RepaintBoundary(
                key: key,
                child: app(
                    SummaryScreen(
                        key: UniqueKey(), source: FixturePeriodSource(), clock: () => _clock, initialKind: kind),
                    locale: locale,
                    mode: mode,
                    services: FakeServices()..prefs['summary_page'] = kind == 'year' ? 'charts' : 'budget')));
            for (var i = 0; i < 10; i++) {
              await t.pump(const Duration(milliseconds: 100));
            }
            if (lower) {
              await t.drag(find.byType(ListView).first, const Offset(0, -1100));
              await t.pump(const Duration(milliseconds: 500));
            }
            await t.runAsync(() async {
              final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
              final img = await b.toImage(pixelRatio: 1);
              final data = await img.toByteData(format: ui.ImageByteFormat.png);
              File('$goldenOut/summary-$kind${lower ? '-lower' : ''}-${mode.name}-${locale.languageCode}.png')
                  .writeAsBytesSync(data!.buffer.asUint8List());
            });
          }
        }
      }
    }
  });
}
