// The category donut (Summary > Charts), after App Store shot 05 (2026-12-13): two slices shared a colour
// (two yellows, two blues), the legend was not in amount order, and the last row ("Groups / 固定費") sat cut
// under the tab bar. Every shown slice has its own colour, more categories than colours fold into "Other",
// slices and legend run largest first in the same order, and the page's last row clears the tab bar.
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/summary/blocks.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

/// The book's categories in book order: 19, like the default set, so ids 0 and 9 (food, transport) and
/// 5 and 14 (beauty, utilities) fall on the same palette entry by place.
const _order = [
  'food', 'treats', 'dining_out', 'daily_goods', 'hobbies', 'beauty', 'clothing', 'leisure', 'medical', //
  'transport', 'children', 'social', 'fixed_costs', 'housing', 'utilities', 'communication', 'insurance', 'taxes_pension', 'other',
];

/// A month like shot 05's: 9 categories with spending, utilities and communication in the fixed-cost group.
const _shot05 = <String, int>{
  'utilities': 12800,
  'communication': 7590,
  'food': 8075,
  'treats': 2110,
  'dining_out': 4700,
  'daily_goods': 2756,
  'hobbies': 1200,
  'beauty': 4400,
  'transport': 4730,
};

Map<String, Object?> _doc(Map<String, int> cats) {
  final total = cats.values.fold<int>(0, (a, v) => a + v);
  final fixed = (cats['utilities'] ?? 0) + (cats['communication'] ?? 0);
  return {
    'kind': 'month',
    'start': '2026-12-01',
    'end': '2026-12-31',
    'total': total,
    'refunds': 0,
    'rows': 30,
    'pending': {'rows': 0, 'amount': 0},
    'by_category': {for (final e in cats.entries) e.key: {'actual': e.value, 'budget': null, 'remaining': null, 'over': false}},
    'by_group': {
      if (fixed > 0) 'fixed_costs': {'actual': fixed, 'members': ['housing', 'utilities', 'communication', 'insurance']},
    },
    'by_payment_method': {'cash': total ~/ 3, 'card': total - total ~/ 3},
    'other_currencies': [],
    'fixed': {'items': [], 'total_budget': 0, 'total_actual': 0},
    'foreign': [],
    'budget_all': 0,
    'actual_all': total,
  };
}

Map<String, Object?> _info() => {
      'categories': [for (final id in _order) {'id': id, 'label': id}],
      'payment_methods': [
        {'id': 'cash', 'label': '現金'},
        {'id': 'card', 'label': 'クレジットカード'},
      ],
    };

/// The Summary inside a Scaffold with the app's tab bar under it (as lib/app/shell.dart lays it out).
Future<void> _pumpCharts(WidgetTester t, Map<String, Object?> doc, Size size) async {
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  t.view.padding = const FakeViewPadding(top: 59 * 3, bottom: 34 * 3); // a notched iPhone's insets
  addTearDown(t.view.reset);
  await t.pumpWidget(AppScope(
    services: FakeServices(),
    child: MaterialApp(
      locale: const Locale('en'),
      theme: lightTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SummaryScreen(source: MapPeriodSource(doc, _info()), fixedStore: FakeFixedStore(), clock: () => DateTime(2026, 12, 13)),
        bottomNavigationBar: NavigationBar(
          key: const Key('tabs'),
          selectedIndex: 2,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.document_scanner_outlined), label: 'Scan'),
            NavigationDestination(icon: Icon(Icons.menu_book_outlined), label: 'Book'),
            NavigationDestination(icon: Icon(Icons.pie_chart_outline), label: 'Summary'),
            NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Settings'),
          ],
        ),
      ),
    ),
  ));
  await t.pumpAndSettle();
  await t.tap(find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text('Charts')));
  await t.pumpAndSettle();
}

/// The legend rows of the donut, top to bottom: (key suffix, swatch colour).
List<(String, Color)> _legend(WidgetTester t) {
  final rows = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('donut-legend-'));
  final out = <(String, Color, double)>[];
  for (var i = 0; i < rows.evaluate().length; i++) {
    final w = rows.at(i);
    final box = t.widget<Container>(find.descendant(of: w, matching: find.byType(Container)).first);
    out.add((
      (t.widget(w).key as ValueKey<String>).value.substring('donut-legend-'.length),
      (box.decoration as BoxDecoration).color!,
      t.getRect(w).top,
    ));
  }
  out.sort((a, b) => a.$3.compareTo(b.$3));
  return [for (final e in out) (e.$1, e.$2)];
}

void main() {
  setUp(() => summarySpecStore.current = null);

  group('donutSlices', () {
    test('largest first; every slice its own colour, also where two categories share a palette place', () {
      final s = donutSlices([for (final e in _shot05.entries) (e.key, e.value)], _order);
      expect([for (final x in s) x.id], ['utilities', 'food', 'communication', 'transport', 'dining_out', 'beauty', 'daily_goods', 'treats', 'hobbies']);
      expect([for (final x in s) x.value], [12800, 8075, 7590, 4730, 4700, 4400, 2756, 2110, 1200]);
      expect({for (final x in s) x.color}.length, s.length, reason: 'distinct colours');
      expect(s.any((x) => x.isOther), isFalse, reason: '9 categories fit');
      expect(s.every((x) => x.color != donutOtherColor), isTrue);
      // the larger of two categories on one palette place keeps its usual colour
      expect(s.firstWhere((x) => x.id == 'food').color, categoryPalette[0]);
    });

    test('more categories than colours: the smallest fold into "Other", last, with the book\'s own other', () {
      final entries = [
        for (final (i, id) in _order.indexed)
          if (id != 'fixed_costs') (id, 1000 * (20 - i)),
      ]; // 18 categories, other included
      final s = donutSlices(entries, _order);
      expect(s, hasLength(kDonutMaxSlices));
      final named = s.where((x) => !x.isOther).toList();
      expect(named, hasLength(kDonutMaxSlices - 1));
      expect(s.last.isOther, isTrue);
      expect(s.last.color, donutOtherColor);
      expect(s.last.members, contains('other'));
      expect(named.any((x) => x.id == 'other'), isFalse);
      final total = entries.fold<num>(0, (a, e) => a + e.$2);
      expect(s.fold<num>(0, (a, x) => a + x.value), total, reason: 'nothing lost in the folding');
      expect({for (final x in s) x.color}.length, s.length);
      for (var i = 1; i < named.length; i++) {
        expect(named[i - 1].value >= named[i].value, isTrue, reason: 'sorted');
      }
      // exactly the limit: no Other
      expect(donutSlices(entries.take(kDonutMaxSlices).toList(), _order).any((x) => x.isOther), isFalse);
    });

    test('ties keep book order; zero amounts are left out', () {
      final s = donutSlices([('transport', 500), ('food', 500), ('treats', 0)], _order);
      expect([for (final x in s) x.id], ['food', 'transport']);
    });
  });

  for (final size in const [Size(375, 667), Size(430, 932)]) {
    final name = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('chart and legend in one order, largest first, distinct colours ($name)', (t) async {
      await _pumpCharts(t, _doc(_shot05), size);
      final legend = _legend(t);
      expect([for (final e in legend) e.$1], ['utilities', 'food', 'communication', 'transport', 'dining_out', 'beauty', 'daily_goods', 'treats', 'hobbies']);
      expect({for (final e in legend) e.$2}.length, legend.length, reason: 'distinct colours');
      // the inner ring (centre space 40) draws the same slices in the same order and colours
      final inner = t.widgetList<PieChart>(find.byType(PieChart)).firstWhere((p) => p.data.centerSpaceRadius == 40);
      expect([for (final s in inner.data.sections) s.color], [for (final e in legend) e.$2]);
      expect([for (final s in inner.data.sections) s.value], [12800, 8075, 7590, 4730, 4700, 4400, 2756, 2110, 1200]);
      // the outer ring's arcs cover exactly the group's members
      final outer = t.widgetList<PieChart>(find.byType(PieChart)).firstWhere((p) => p.data.centerSpaceRadius == 78);
      final drawn = outer.data.sections.where((s) => s.color.a > 0).fold<double>(0, (a, s) => a + s.value);
      expect(drawn, 12800 + 7590);
      expect(outer.data.sections.fold<double>(0, (a, s) => a + s.value), inner.data.sections.fold<double>(0, (a, s) => a + s.value));
    });

    testWidgets('a long tail shows as "Other" ($name)', (t) async {
      final many = {for (final (i, id) in _order.indexed) if (id != 'fixed_costs') id: 1000 * (20 - i)};
      await _pumpCharts(t, _doc(many), size);
      final legend = _legend(t);
      expect(legend, hasLength(kDonutMaxSlices));
      expect(legend.last.$1, '*other');
      expect(find.descendant(of: find.byKey(const ValueKey('donut-legend-*other')), matching: find.text('Other')), findsOneWidget);
      expect({for (final e in legend) e.$2}.length, legend.length);
    });

    testWidgets('the last row of Charts clears the tab bar ($name)', (t) async {
      await _pumpCharts(t, _doc(_shot05), size);
      final list = find.descendant(of: find.byKey(const PageStorageKey('summary-page-charts')), matching: find.byType(Scrollable)).first;
      await t.drag(list, const Offset(0, -10000));
      await t.pumpAndSettle();
      final tabs = t.getRect(find.byKey(const Key('tabs')));
      final viewport = t.getRect(list);
      expect(viewport.bottom <= tabs.top, isTrue, reason: 'the page ends above the tab bar: $viewport vs $tabs');
      // every text the page shows at its end lies fully inside the page, above the tab bar
      final texts = find.descendant(of: list, matching: find.byType(Text));
      var lowest = Rect.zero;
      for (var i = 0; i < texts.evaluate().length; i++) {
        final r = t.getRect(texts.at(i));
        if (r.bottom > lowest.bottom) lowest = r;
      }
      expect(lowest.bottom <= viewport.bottom, isTrue, reason: 'last text $lowest vs page $viewport');
      expect(lowest.bottom <= tabs.top, isTrue, reason: 'last text $lowest vs tab bar $tabs');
      // the groups row is on screen and whole
      final group = t.getRect(find.byKey(const ValueKey('donut-group-fixed_costs')));
      expect(group.top >= viewport.top && group.bottom <= tabs.top, isTrue, reason: 'groups row $group');
    });
  }
}
