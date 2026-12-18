// A book larger than an import is proven to read back (kProvenImportReceipts, proven on the real core by
// tool/core_import_ceiling/check.sh): the export warns before writing. "Export one period…" saves the largest period
// that fits (a year, else a half-year, else a month; export_book from/to), "Export anyway" writes the whole book,
// Cancel writes nothing. At or below the constant there is no warning. A file whose import is over the core's 16 MiB
// per call is warned about after building. en and ja. Invented data only.
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/book_format.dart';
import 'package:chobomaru/data/exchange/exchange_limits.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/l10n/app_localizations.dart' show lookupAppLocalizations;
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';
import '../../support/shell_fakes.dart';
import 'export_import_test.dart' show FakeFiles;

final now = DateTime(2027, 4, 10, 9, 30);

/// The seeded book, with [perMonth] extra live rows in each `YYYY-MM` month (the `rows` op only: what the export
/// counts), and every export op it is sent.
class BigStore extends FakeExchangeStore {
  BigStore(this.perMonth);
  final Map<String, int> perMonth;
  final exportOps = <Map<String, Object?>>[];

  @override
  Future<Object?> op(Map<String, Object?> o) async {
    if (o['op'] == 'export_book' || o['op'] == 'export_csv') exportOps.add(Map.of(o));
    final r = await super.op(o);
    if (o['op'] != 'rows') return r;
    return [
      ...r as List,
      for (final e in perMonth.entries)
        for (var i = 0; i < e.value; i++)
          {'row_id': 'x${e.key}-$i', 'date': '${e.key}-15', 'state': 'live', 'status': 'posted', 'amount_jpy': 100}
    ];
  }
}

/// A BookExchange whose files are always over what the core takes in one call (large receipts).
class OverOneFile extends BookExchange {
  OverOneFile(FakeExchangeStore s) : super(store: s, appVersion: '0.1.0-test', clock: () => now);
  @override
  Future<ExportFile> buildExport({bool csvOnly = false, String? password, ReceiptText receiptText = ReceiptText.masked, ExportPeriod? period}) async {
    final f = await super.buildExport(csvOnly: csvOnly, password: password, receiptText: receiptText, period: period);
    return ExportFile(f.name, f.bytes, f.mimeType, rows: f.rows, overOneFile: true);
  }
}

void main() {
  late FakeFiles files;
  late BigStore store;
  // the seeded book's own entries (all in 2027): the extra rows are sized against it
  late int seeded;

  Future<void> setUpStore(Map<String, int> perMonth) async {
    store = BigStore(perMonth);
    await seededBook(store: store);
  }

  setUpAll(() async {
    seeded = (await BookExchange(store: await seededBook(), appVersion: 't').entriesByMonth()).values.fold(0, (a, b) => a + b);
  });

  setUp(() {
    files = FakeFiles();
    exchangeFiles = files;
    exchangeFactory = (_) => BookExchange(store: store, appVersion: '0.1.0-test', clock: () => now);
  });
  tearDown(() {
    exchangeFiles = const SystemFileGateway();
    exchangeFactory = defaultExchange;
  });

  Future<void> pump(WidgetTester t, String lang) => t.pumpWidget(AppScope(
        services: FakeApp(),
        child: ChoboMaterialApp(locale: Locale(lang), themeMode: ThemeMode.light, home: const Scaffold(body: ExportImportButtons())),
      ));

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  Future<void> startExport(WidgetTester t, String lang) async {
    await pump(t, lang);
    await tap(t, 'exchange_export');
    await tap(t, 'export_continue');
  }

  const warn = {
    'en': 'This book is larger than this version can read back in one file.',
    'ja': 'この家計簿は大きいため、このバージョンでは1つのファイルから読み戻せない場合があります。',
  };
  const k = kProvenImportReceipts;

  group('periods', () {
    test('the constant is the proven one (tool/core_import_ceiling/check.sh reads it)', () {
      expect(k, 1000);
      expect(BookExchange.overProvenCeiling(k), isFalse);
      expect(BookExchange.overProvenCeiling(k + 1), isTrue);
    });

    test('from / to / tag of a year, a half-year and a month (February of a leap year)', () {
      expect(const ExportPeriod.year(2025).range, {'from': '2025-01-01', 'to': '2025-12-31'});
      expect(const ExportPeriod.half(2025, 1).range, {'from': '2025-01-01', 'to': '2025-06-30'});
      expect(const ExportPeriod.half(2025, 2).range, {'from': '2025-07-01', 'to': '2025-12-31'});
      expect(const ExportPeriod.month(2024, 2).range, {'from': '2024-02-01', 'to': '2024-02-29'});
      expect([const ExportPeriod.year(2025), const ExportPeriod.half(2025, 2), const ExportPeriod.month(2025, 3)].map((p) => p.tag),
          ['2025', '2025-H2', '2025-03']);
      expect(exportBookOp(ReceiptText.full, period: const ExportPeriod.month(2025, 3)),
          {'op': 'export_book', 'lines': 'full', 'from': '2025-03-01', 'to': '2025-03-31'});
      expect(exportBookOp(ReceiptText.full), {'op': 'export_book', 'lines': 'full'});
    });

    test('the largest period that fits: a year, else its halves, else their months; a month over is listed, not fitting', () {
      final byMonth = {
        '2023-05': k, // the year fits (at the constant)
        '2024-02': 600, '2024-03': 500, '2024-09': 10, // H1 1,100: its months; H2 fits
        '2025-01': k + 1, '2025-02': 3, // a month over the constant
        '2025-11': 0, // no entries: left out
      };
      final c = BookExchange.periodChoices(byMonth);
      expect([for (final x in c) '${x.period.tag}:${x.entries}:${x.fits}'],
          ['2025-01:1001:false', '2025-02:3:true', '2024-02:600:true', '2024-03:500:true', '2024-H2:10:true', '2023:1000:true']);
      // never overlapping: every month in at most one period
      final months = [for (final x in c) ...x.period.months];
      expect(months.toSet().length, months.length);
    });
  });

  for (final lang in ['en', 'ja']) {
    testWidgets('($lang) at the constant: no warning, the whole book is written', (t) async {
      await setUpStore({'2026-05': k - seeded});
      await startExport(t, lang);
      expect(find.byKey(const ValueKey('big_book')), findsNothing);
      expect(files.saved.single.$1, 'chobomaru-book-2027-04-10.chobo.zip');
      expect(store.exportOps.single.containsKey('from'), isFalse);
    });

    testWidgets('($lang) one above the constant: the warning; Cancel writes nothing', (t) async {
      await setUpStore({'2026-05': k - seeded + 1});
      await startExport(t, lang);
      expect(find.text(warn[lang]!), findsOneWidget);
      await tap(t, 'big_book_cancel');
      expect(files.saved, isEmpty);
      expect(store.exportOps, isEmpty);
    });

    testWidgets('($lang) above the constant: "Export anyway" writes the whole book', (t) async {
      await setUpStore({'2026-05': k});
      await startExport(t, lang);
      expect(find.text(warn[lang]!), findsOneWidget);
      await tap(t, 'big_book_anyway');
      expect(files.saved.single.$1, 'chobomaru-book-2027-04-10.chobo.zip');
      expect(store.exportOps.single.containsKey('from'), isFalse);
    });
  }

  testWidgets('"Export one period…": the periods that fit with their entries; the chosen one\'s from/to; its tag in the name', (t) async {
    await setUpStore({'2025-03': 600, '2026-02': 700, '2026-08': 400});
    await startExport(t, 'en');
    await tap(t, 'big_book_period');
    expect(find.text('Which period?'), findsOneWidget);
    expect(find.text('2027: $seeded entries'), findsOneWidget);
    expect(find.text('2026: 1100 entries'), findsNothing, reason: 'over the constant: its halves instead');
    expect(find.text('2026, January–June: 700 entries'), findsOneWidget);
    expect(find.text('2026, July–December: 400 entries'), findsOneWidget);
    expect(find.text('2025: 600 entries'), findsOneWidget);
    await tap(t, 'period_2026-H1');
    expect(find.byKey(const ValueKey('big_book')), findsNothing);
    expect(files.saved.single.$1, 'chobomaru-book-2026-H1-made-2027-04-10.chobo.zip');
    expect(store.exportOps.single, containsPair('from', '2026-01-01'));
    expect(store.exportOps.single, containsPair('to', '2026-06-30'));
  });

  for (final lang in ['en', 'ja']) {
    testWidgets('($lang) months when a half is over; a month over is said plainly and cannot be chosen', (t) async {
      await setUpStore({'2026-01': k + 1, '2026-02': 50, '2026-03': 600});
      await startExport(t, lang);
      await tap(t, 'big_book_period');
      final march = lang == 'en' ? 'March 2026: 600 entries' : '2026年3月：600件';
      final jan = lang == 'en' ? 'January 2026: ${k + 1} entries' : '2026年1月：${k + 1}件';
      expect(find.text(march), findsOneWidget);
      expect(find.text(jan), findsOneWidget);
      expect(find.text(lang == 'en' ? 'This month is too large to export in one file in this version.'
          : 'この月は記録が多いため、このバージョンでは1つのファイルに書き出せません。'), findsOneWidget);
      await t.tap(find.text(jan));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('period_choice')), findsOneWidget, reason: 'not choosable');
      expect(files.saved, isEmpty);
      await tap(t, 'period_2026-02');
      expect(files.saved.single.$1, 'chobomaru-book-2026-02-made-2027-04-10.chobo.zip');
      expect(store.exportOps.single, containsPair('to', '2026-02-28'));
    });
  }

  testWidgets('(ja) the period list in Japanese; Cancel on it writes nothing', (t) async {
    await setUpStore({'2025-05': 600, '2026-05': 500});
    await startExport(t, 'ja');
    await tap(t, 'big_book_period');
    expect(find.text('どの期間を書き出しますか？'), findsOneWidget);
    expect(find.text('2026年：500件'), findsOneWidget);
    await tap(t, 'period_cancel');
    expect(files.saved, isEmpty);
    expect(store.exportOps, isEmpty);
  });

  for (final lang in ['en', 'ja']) {
    testWidgets('($lang) a file over what the core takes in one call: warned after building; anyway saves, Cancel nothing', (t) async {
      await setUpStore(const {});
      exchangeFactory = (_) => OverOneFile(store);
      await startExport(t, lang);
      expect(find.text(lang == 'en' ? 'This file would be larger than this version can read back in one go.'
          : 'このファイルは大きいため、このバージョンでは一度に読み戻せない場合があります。'), findsOneWidget);
      expect(find.byKey(const ValueKey('big_book_period')), findsNothing);
      await tap(t, 'big_book_cancel');
      expect(files.saved, isEmpty);
      await tap(t, 'exchange_export');
      await tap(t, 'export_continue');
      await tap(t, 'big_book_anyway');
      expect(files.saved.single.$1, 'chobomaru-book-2027-04-10.chobo.zip');
    });
  }

  testWidgets('the sheet only (not a book file) is never warned about', (t) async {
    await setUpStore({'2026-05': k * 2});
    await pump(t, 'en');
    await tap(t, 'exchange_export');
    await tap(t, 'export_kind_csv');
    await tap(t, 'export_continue');
    expect(find.byKey(const ValueKey('big_book')), findsNothing);
    expect(files.saved.single.$1, endsWith('.csv'));
  });

  for (final lang in ['en', 'ja']) {
    test('($lang) the import refusal "too large for one file" is its own sentence', () {
      final l = lookupAppLocalizations(Locale(lang));
      expect(exchangeProblemText(l, ExchangeProblem.tooLargeForOneFile, file: 'b.chobo.zip'), lang == 'en'
          ? 'This file is too large to import in one go. Export it by year instead.'
          : 'このファイルは大きいため、一度に読み込めません。年ごとに書き出してから読み込んでください。');
      expect(importRefusalText(l, ImportRefusal.tooLargeForOneFile, file: 'b.chobo.zip'),
          exchangeProblemText(l, ExchangeProblem.tooLargeForOneFile));
      expect(exchangeProblemText(l, ExchangeProblem.tooLarge, file: 'b.chobo.zip'),
          isNot(exchangeProblemText(l, ExchangeProblem.tooLargeForOneFile)));
    });
  }
}
