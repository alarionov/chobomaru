// Regression (simulator, j9 on v8b): while a month read was pending, Book showed "No entries this month." with
// Total ¥0 and Summary > Budget showed Actual ¥0, as if that were the data. A slow or failed read must never look
// like an empty month. Book and Summary have three states: loading (a quiet indicator, never the empty sentence or
// ¥0), loaded (rows, or the empty sentence only after a read that returned nothing), failed (one plain sentence
// and Retry, no raw error text). The reads are held open with a Completer.
//
// Policy part: every widget in lib/ that renders an empty-period sentence is reachable only after a completed read
// (each use sits behind its screen's loaded-state guard).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_screens.dart';
import 'package:chobomaru/screens/summary/fixed/fixed_store.dart';
import 'package:chobomaru/screens/summary/period_source.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'book/book_fakes.dart' as bookf;
import 'summary/fakes.dart' as sumf;

/// The book fixture whose month reads wait for [gate] (and then fail with [fail], if set).
class _HeldLedger extends bookf.FakeLedger {
  _HeldLedger() : super(jsonDecode(File('test/fixtures/book_h1_2027_03_04.json').readAsStringSync()) as Map<String, Object?>);
  Completer<void>? gate;
  Object? fail;

  @override
  Future<List<Map<String, Object?>>> rows({required DateTime start, required DateTime end}) async {
    await gate?.future;
    if (fail != null) throw fail!;
    return super.rows(start: start, end: end);
  }
}

/// A period source whose reads wait for [gate] (and then fail with [fail], if set).
class _HeldPeriods implements PeriodSource {
  _HeldPeriods(this.doc);
  Map<String, Object?> doc;
  Completer<void>? gate;
  Object? fail;

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async {
    await gate?.future;
    if (fail != null) throw fail!;
    return doc;
  }

  @override
  Future<Map<String, Object?>> bookInfo() async => sumf.kakeiboInfo();
}

final _rent = FixedItem(id: 'fixed-1', label: 'Rent', category: 'housing', paymentMethod: 'card', day: 27, currency: 'JPY', amount: 85000, from: '2027-01');

/// A fixed-cost store whose list() waits for [gate] (and then fails with [fail], if set).
class _HeldFixed extends sumf.FakeFixedStore {
  _HeldFixed({super.items});
  Completer<void>? gate;
  Object? fail;

  @override
  Future<({List<FixedItem> items, String nextId})> list() async {
    await gate?.future;
    if (fail != null) throw fail!;
    return super.list();
  }
}

Map<String, Object?> _emptyMonth() => {
      'kind': 'month', 'start': '2027-03-01', 'end': '2027-03-31', 'total': 0, 'variable_by_category': <String, Object?>{},
      'variable_budget': null, 'variable_actual': 0, 'variable_remaining': null, 'budget_all': null, 'actual_all': 0,
    };

const _rawError = 'chobo error 6: disk I/O error';

Future<void> _phone(WidgetTester t) async {
  t.view.physicalSize = const Size(393, 852) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Widget _summaryApp(_HeldPeriods src) => AppScope(
      services: sumf.FakeServices(),
      child: MaterialApp(
        locale: const Locale('en'),
        theme: lightTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SummaryScreen(source: src, clock: () => DateTime(2027, 3, 20)),
      ),
    );

void _noEmptyOrZero() {
  expect(find.text('No entries this month.'), findsNothing);
  expect(find.text('Nothing recorded in this period.'), findsNothing);
  expect(find.text('¥0'), findsNothing);
  expect(find.byKey(const Key('book-totals')), findsNothing);
}

void main() {
  setUp(() => summarySpecStore.current = null);

  group('Book', () {
    Future<_HeldLedger> pump(WidgetTester t, DateTime month, {Completer<void>? gate}) async {
      await _phone(t);
      final l = _HeldLedger()..gate = gate;
      await t.pumpWidget(bookf.bookApp(BookScreen(source: l, initialMonth: month, now: () => DateTime(2027, 4, 20, 12))));
      await t.pump();
      return l;
    }

    testWidgets('a pending read shows the loading indicator, never the empty sentence or ¥0; then the rows', (t) async {
      final gate = Completer<void>();
      await pump(t, DateTime(2027, 3), gate: gate);
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('book-loading')), findsOneWidget);
      _noEmptyOrZero();
      gate.complete();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('book-loading')), findsNothing);
      expect(find.byKey(const Key('book-totals')), findsOneWidget);
      expect(find.text('No entries this month.'), findsNothing);
    });

    testWidgets('a read that returned nothing: the empty sentence (only then)', (t) async {
      final gate = Completer<void>();
      await pump(t, DateTime(2026, 12), gate: gate);
      expect(find.text('No entries this month.'), findsNothing);
      gate.complete();
      await t.pumpAndSettle();
      expect(find.text('No entries this month.'), findsOneWidget);
    });

    testWidgets('another month while its read is pending: loading, not the previous month and not empty', (t) async {
      final l = await pump(t, DateTime(2027, 3));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('book-totals')), findsOneWidget);
      final gate = Completer<void>();
      l.gate = gate;
      await t.tap(find.byTooltip('Previous month'));
      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('book-loading')), findsOneWidget);
      _noEmptyOrZero();
      expect(find.byKey(const Key('book-empty')), findsNothing);
      gate.complete();
      await t.pumpAndSettle();
    });

    testWidgets('a failed read: one plain sentence and Retry, no raw error text', (t) async {
      await _phone(t);
      final l = _HeldLedger()..fail = Exception(_rawError);
      await t.pumpWidget(bookf.bookApp(BookScreen(source: l, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 4, 20, 12))));
      await t.pumpAndSettle();
      expect(find.textContaining('Could not load the book'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('disk I/O'), findsNothing);
      _noEmptyOrZero();
      l.fail = null;
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('book-totals')), findsOneWidget);
    });
  });

  group('Summary', () {
    testWidgets('a pending read shows the loading indicator, never "Nothing recorded" or ¥0; then the figures', (t) async {
      await _phone(t);
      final gate = Completer<void>();
      final src = _HeldPeriods(sumf.kakeiboDoc())..gate = gate;
      await t.pumpWidget(_summaryApp(src));
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('summary-loading')), findsOneWidget);
      _noEmptyOrZero();
      gate.complete();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('summary-loading')), findsNothing);
      expect(find.byKey(const ValueKey('table-variable')), findsOneWidget);
    });

    testWidgets('a read that returned nothing: its real empty figures only then', (t) async {
      await _phone(t);
      final gate = Completer<void>();
      await t.pumpWidget(_summaryApp(_HeldPeriods(_emptyMonth())..gate = gate));
      await t.pump();
      expect(find.text('Nothing recorded in this period.'), findsNothing);
      expect(find.text('¥0'), findsNothing);
      gate.complete();
      await t.pumpAndSettle();
      // the completed read of an empty month: its real ¥0, no table
      expect(find.byKey(const Key('summary-loading')), findsNothing);
      expect(find.byKey(const ValueKey('table-variable')), findsNothing);
      expect(find.text('¥0'), findsWidgets);
    });

    testWidgets('the previous period while its read is pending: loading, not the old figures', (t) async {
      await _phone(t);
      final src = _HeldPeriods(sumf.kakeiboDoc());
      await t.pumpWidget(_summaryApp(src));
      await t.pumpAndSettle();
      final gate = Completer<void>();
      src
        ..gate = gate
        ..doc = _emptyMonth();
      await t.tap(find.byTooltip('Previous period'));
      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('summary-loading')), findsOneWidget);
      expect(find.byKey(const ValueKey('table-variable')), findsNothing);
      _noEmptyOrZero();
      gate.complete();
      await t.pumpAndSettle();
      // the completed read of an empty month: its real ¥0, no table
      expect(find.byKey(const Key('summary-loading')), findsNothing);
      expect(find.byKey(const ValueKey('table-variable')), findsNothing);
      expect(find.text('¥0'), findsWidgets);
    });

    testWidgets('a failed read: one plain sentence and Retry, no raw error text', (t) async {
      await _phone(t);
      final src = _HeldPeriods(sumf.kakeiboDoc())..fail = Exception(_rawError);
      await t.pumpWidget(_summaryApp(src));
      await t.pumpAndSettle();
      expect(find.text('Could not load the summary.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.textContaining('disk I/O'), findsNothing);
      _noEmptyOrZero();
      src.fail = null;
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('table-variable')), findsOneWidget);
    });
  });

  group('Fixed costs list', () {
    Widget app(FixedCostStore store, {Locale locale = const Locale('en')}) => MaterialApp(
          locale: locale,
          theme: lightTheme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FixedCostListScreen(store: store, onChanged: () {}, clock: () => DateTime(2027, 3, 20)),
        );

    testWidgets('a pending read: the coin, never "No fixed costs yet."; then the items', (t) async {
      await _phone(t);
      final gate = Completer<void>();
      final store = _HeldFixed(items: [_rent])..gate = gate;
      await t.pumpWidget(app(store));
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('fixed-loading')), findsOneWidget);
      expect(find.text('No fixed costs yet.'), findsNothing);
      expect(find.byKey(const Key('fixed-add')), findsNothing);
      gate.complete();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('fixed-loading')), findsNothing);
      expect(find.byKey(const ValueKey('fixed-item-fixed-1')), findsOneWidget);
      expect(find.text('No fixed costs yet.'), findsNothing);
    });

    testWidgets('a read that returned none: the empty sentence (only then) and Add', (t) async {
      await _phone(t);
      final gate = Completer<void>();
      await t.pumpWidget(app(_HeldFixed()..gate = gate));
      await t.pump();
      expect(find.text('No fixed costs yet.'), findsNothing);
      gate.complete();
      await t.pumpAndSettle();
      expect(find.text('No fixed costs yet.'), findsOneWidget);
      expect(find.byKey(const Key('fixed-add')), findsOneWidget);
    });

    for (final (lang, failed, retry) in [('en', 'Could not load the fixed costs.', 'Try again'), ('ja', '固定費を読み込めませんでした。', '再試行')]) {
      testWidgets('($lang) a failed read: one plain sentence and Retry, no raw error text; Retry loads', (t) async {
        await _phone(t);
        final store = _HeldFixed(items: [_rent])..fail = Exception(_rawError);
        await t.pumpWidget(app(store, locale: Locale(lang)));
        await t.pumpAndSettle();
        expect(find.text(failed), findsOneWidget);
        expect(find.byKey(const Key('fixed-retry')), findsOneWidget);
        expect(find.text(retry), findsOneWidget);
        expect(find.textContaining('disk I/O'), findsNothing);
        expect(find.textContaining('chobo error'), findsNothing);
        expect(find.byKey(const Key('fixed-add')), findsNothing);
        // Retry: loading again (never the empty sentence), then the items
        final gate = Completer<void>();
        store
          ..fail = null
          ..gate = gate;
        await t.tap(find.byKey(const Key('fixed-retry')));
        await t.pump();
        expect(find.byKey(const Key('fixed-loading')), findsOneWidget);
        expect(find.byKey(const Key('fixed-load-failed')), findsNothing);
        gate.complete();
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('fixed-item-fixed-1')), findsOneWidget);
      });
    }
  });

  test('policy: every empty-period sentence in lib/ renders only behind its screen\'s loaded-state guard', () {
    // string -> (file, the guard that must come before the use in that file)
    const guarded = {
      'bookEmptyMonth': [('lib/screens/book/book_screen.dart', r'if \(_setup == null \|\| !_loaded\)')],
      'summaryNoData': [('lib/screens/summary/summary_screen.dart', r'if \(doc == null \|\| _docKey != _key\)')],
      'summaryNoFixed': [
        ('lib/screens/summary/summary_screen.dart', r'if \(doc == null \|\| _docKey != _key\)'),
        ('lib/screens/summary/fixed/fixed_screens.dart', r'items == null'),
      ],
    };
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final p = f.path.replaceAll(r'\', '/');
      if (!p.endsWith('.dart') || p.startsWith('lib/l10n/')) continue;
      final s = f.readAsStringSync();
      for (final e in guarded.entries) {
        for (final m in RegExp('\\.${e.key}\\b').allMatches(s)) {
          final rule = e.value.where((r) => r.$1 == p).firstOrNull;
          if (rule == null) {
            bad.add('$p: ${e.key} outside the known, guarded screens');
            continue;
          }
          final g = RegExp(rule.$2).firstMatch(s);
          if (g == null || g.start > m.start) bad.add('$p: ${e.key} is not behind the loaded-state guard');
        }
      }
    }
    expect(bad, isEmpty);
    // the guards still exist where they are expected
    expect(File('lib/screens/book/book_screen.dart').readAsStringSync(), contains('bool get _loaded => _loadedMonth == _month;'));
    expect(File('lib/screens/summary/summary_screen.dart').readAsStringSync(), contains('_docKey = key;'));
  });
}
