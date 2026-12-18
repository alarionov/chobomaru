// Policy: in en, a fresh book (the default categories and payment methods, one rule, a few rows) shows no
// Japanese default category or payment name and no Japanese rule sentence on the Book, Summary, Rules,
// review and export screens. The book keeps the canonical Japanese names (lib/ui/display_names.dart).
//
// Data is not checked: shop names and item text come from receipts or the user. They are excluded
// explicitly: widgets with a data key ([_dataKeys]) are skipped, and in a sentence the quoted words the user
// or the receipt gave (“…”, '…') are removed before the check.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart' show Processed;
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/chat/chat_book.dart';
import 'package:chobomaru/chat/chat_tools.dart' show ChatCategory;
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:chobomaru/screens/settings/rules_page.dart';
import 'package:chobomaru/screens/summary/summary_screen.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/display_names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/book/book_fakes.dart' as book;
import '../screens/summary/fakes.dart' as summary;
import '../support/exchange_fixtures.dart';
import '../support/shell_fakes.dart';

/// Hiragana, Katakana (full and half width) and CJK ideographs.
final japanese = RegExp('[぀-ゟ゠-ヿ㐀-䶿一-鿿ｦ-ﾟ]');

/// Widgets that show data (shop names, item text from receipts): never checked.
final _dataKeys = <Key>{const Key('book-row-shop'), const ValueKey('rule_only_shop')};

/// The words a sentence quotes from data (item word, shop) removed.
String _withoutQuotedData(String s) => s.replaceAll(RegExp('“[^”]*”'), '').replaceAll(RegExp("'[^']*'"), '');

/// Every Text on screen (outside the data widgets), as shown.
List<String> _texts(WidgetTester t) {
  final out = <String>[];
  void visit(Element e) {
    final w = e.widget;
    if (w.key != null && _dataKeys.contains(w.key)) return;
    // the review record reads the receipt as printed: the shop and the item names are data
    if (w.key case ValueKey<String>(:final value) when value == 'line_shop' || value.startsWith('item_row_') || value.startsWith('split_group_')) return;
    if (w is Text) out.add(w.data ?? w.textSpan?.toPlainText() ?? '');
    e.visitChildren(visit);
  }

  t.binding.rootElement!.visitChildren(visit);
  return out;
}

void expectNoJapanese(WidgetTester t, String screen) {
  final bad = [for (final s in _texts(t)) if (japanese.hasMatch(_withoutQuotedData(s))) s];
  expect(bad, isEmpty, reason: '$screen shows Japanese in en: $bad');
}

/// The canonical (book) names of the defaults: none may be on screen in en.
void expectNoCanonicalNames(WidgetTester t, String screen) {
  final shown = _texts(t).map(_withoutQuotedData).join('\n');
  for (final n in [...canonicalCategoryNames.values, ...canonicalPaymentNames.values]) {
    expect(shown.contains(n), isFalse, reason: '$screen shows the default name $n in en');
  }
}

List<Map<String, Object?>> get _defaultCategoryJson => [
      for (final (id, name) in defaultCategories) {'id': id, 'label': name, 'parent': null},
      for (final (id, name) in defaultFixedCategories) {'id': id, 'label': name, 'parent': id == 'fixed_costs' ? null : 'fixed_costs', 'fixed': true},
    ];
List<Map<String, Object?>> get _defaultPaymentJson => [for (final (id, cls, name) in defaultPaymentMethods) {'id': id, 'class': cls, 'label': name}];

/// The one rule of the fresh book (the review screen's "always file プリン as 嗜好品").
final _rule = {
  'rule_id': 'u1',
  'classifier': 'household',
  'conditions': {'item_word': 'プリン'},
  'scope': null,
  'action': {'category': 'treats'},
  'origin': 'review',
  'created': '2027-03-01',
  'explanation': '品名に「プリン」 → 嗜好品（今後）', // the core's text: must never reach the screen in en
};

class _RulesBook implements ChatBook {
  @override
  Future<List<ChatCategory>> categories() async => [for (final c in _defaultCategoryJson) (c['id'] as String, c['label'] as String)];
  @override
  Future<Map<String, Object?>> op(Map<String, Object?> op) async => {'rules': [_rule]};
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) async => {};
  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async => {};
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) async => {};
}

/// The review screen's store: the default categories and methods; propose_item_rule as the core answers.
class _ReviewBook implements LedgerApi {
  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async => (e['options'] as Map?)?['dry_run'] == true
      ? {'allocation': {'mode': 'inclusive', 'parts': [], 'main_category': 'food', 'unallocated': 0}}
      : {'event_id': e['event_id'], 'outcome': 'added', 'decisions_needed': []};
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};

  Future<Object?> op(Map<String, Object?> o) async => switch (o['op']) {
        'categories' => {'categories': _defaultCategoryJson},
        'payment_methods' => _defaultPaymentJson,
        'propose_item_rule' => {
            'valid': true,
            'problems': [],
            'rule': {..._rule, 'action': {'category': o['category']}},
            'explanation': '品名に「プリン」 → 嗜好品（今後）',
            'would_change': [{'row_id': 'r1'}],
            'needs_category': null,
            'item_label': o['item_label'],
            'item_word': 'プリン',
          },
        _ => throw StateError('op ${o['op']}'),
      };
}

class _OfferServices extends book.FakeServices {
  @override
  bool get offerItemRules => true;
}

class _Files implements FileGateway {
  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async => fileName;
  @override
  Future<PickedFile?> pick() async => null;
}

void main() {
  test('every default category and payment id has an English name of its own (not the select\'s "Other" fallback)', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final missing = [
      for (final id in canonicalCategoryNames.keys)
        if (japanese.hasMatch(en.nameCategory(id)) || (id != 'other' && en.nameCategory(id) == en.nameCategory('other'))) 'category $id',
      for (final id in canonicalPaymentNames.keys)
        if (japanese.hasMatch(en.namePayment(id)) || en.namePayment(id) == en.namePayment('\u0000')) 'payment $id',
    ];
    expect(missing, isEmpty);
    // the core's full default set (default_category_set: 13 variable + the fixed-cost group) is all here
    expect(canonicalCategoryNames.length, 19);
  });

  testWidgets('Book: rows of a fresh book show English category and payment names', (t) async {
    t.view.physicalSize = const Size(1179, 2556);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final fixture = jsonDecode(File('test/fixtures/book_h1_2027_03_04.json').readAsStringSync()) as Map<String, Object?>;
    fixture['category_set'] = {'id': 'household-v1', 'categories': _defaultCategoryJson};
    fixture['payment_methods'] = _defaultPaymentJson;
    for (final r in fixture['ledger'] as List) {
      final m = r as Map;
      if (!canonicalPaymentNames.containsKey(m['payment_method'])) m['payment_method'] = 'card';
    }
    await t.pumpWidget(book.bookApp(BookScreen(source: book.FakeLedger(fixture), initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('book-row-shop')), findsWidgets, reason: 'rows are listed');
    expect(find.textContaining('Credit card'), findsWidgets);
    expectNoJapanese(t, 'Book');
    expectNoCanonicalNames(t, 'Book');
    expect(t.widgetList<Text>(find.byKey(const Key('book-row-shop'))).any((w) => japanese.hasMatch(w.data ?? '')), isTrue,
        reason: 'shop names are Japanese data here: excluded by key, not absent');
  });

  testWidgets('Summary: tables and chart legends in English', (t) async {
    t.view.physicalSize = const Size(393, 1600) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final doc = summary.kakeiboDoc()..remove('fixed')..remove('foreign');
    await t.pumpWidget(AppScope(
      services: summary.FakeServices(),
      child: ChoboMaterialApp(
          locale: const Locale('en'),
          home: SummaryScreen(
              key: UniqueKey(),
              source: summary.MapPeriodSource(doc, {'categories': _defaultCategoryJson, 'payment_methods': _defaultPaymentJson}),
              fixedStore: summary.FakeFixedStore(),
              clock: () => DateTime(2027, 3, 20))),
    ));
    await t.pumpAndSettle();
    for (final page in ['Budget', 'Payment', 'Charts']) {
      await t.tap(find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(page)));
      await t.pumpAndSettle();
      expectNoJapanese(t, 'Summary $page');
      expectNoCanonicalNames(t, 'Summary $page');
    }
    expect(find.text('Groceries'), findsWidgets);
    // the check sees the names: the same screen in ja shows the canonical ones
    await t.pumpWidget(AppScope(
      services: summary.FakeServices(),
      child: ChoboMaterialApp(
          locale: const Locale('ja'),
          home: SummaryScreen(
              key: UniqueKey(),
              source: summary.MapPeriodSource(doc, {'categories': _defaultCategoryJson, 'payment_methods': _defaultPaymentJson}),
              fixedStore: summary.FakeFixedStore(),
              clock: () => DateTime(2027, 3, 20))),
    ));
    await t.pumpAndSettle();
    expect(_texts(t).where((s) => s == '食費'), isNotEmpty);
  });

  testWidgets('Rules: the rule in the app\'s English sentence', (t) async {
    await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: RulesPage(book: _RulesBook())));
    await t.pumpAndSettle();
    expect(find.text('item name contains “プリン” → Treats & snacks (from now on)'), findsOneWidget);
    expectNoJapanese(t, 'Rules');
    expectNoCanonicalNames(t, 'Rules');
  });

  testWidgets('review: category and payment dropdowns, the rule offer and its dialog', (t) async {
    t.view.physicalSize = const Size(1200, 4800);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final b = _ReviewBook();
    final cats = await ReceiptStore(ledger: b, op: b.op).categories();
    final it = Processed('/nonexistent/r.jpg')
      ..ocr = {
        'lines': [
          {'text': 'テスト商店'},
          {'text': '合計 ¥500'},
        ]
      }
      ..classifierItems = const ['food', 'food']
      ..category = 'food'
      ..result = {
        'decision': 'accept',
        'date_iso': '2027-03-11',
        'receipt': {
          'merchant': 'テスト商店',
          'total': 500,
          'items': [
            {'name': 'ﾌﾟﾘﾝ 3P', 'amount': 300, 'tax_rate': 8},
            {'name': '牛乳 1000ml', 'amount': 200, 'tax_rate': 8},
          ],
        },
      };
    // the rule offer is a setting here (offer_item_rules, off by default): on for this check
    await t.pumpWidget(ChoboMaterialApp(
        locale: const Locale('en'),
        home: AppScope(
            services: _OfferServices(),
            child: CorrectionPage(item: it, ledger: b, storeOp: b.op, categories: cats, writeFinal: (_, _) async {}))));
    await t.pumpAndSettle();
    expectNoJapanese(t, 'review');
    Future<void> tap(String key) async {
      final f = find.byKey(ValueKey(key));
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    // the item's editor and its category picker, then the offer and the dialog
    await tap('item_row_0');
    expectNoJapanese(t, 'review: item editor');
    await tap('item_cat_0');
    expectNoJapanese(t, 'review: item category picker');
    expectNoCanonicalNames(t, 'review: item category picker');
    await tap('pick_cat_treats');
    await tap('item_rule_0');
    expect(find.byKey(const ValueKey('rule_explanation')), findsOneWidget);
    await tap('rule_past');
    expectNoJapanese(t, 'review: rule dialog');
    expectNoCanonicalNames(t, 'review: rule dialog');
    await tap('rule_cancel');
    await tap('editor_done');
    await tap('payment');
    expect(find.byKey(const ValueKey('payment_sheet')), findsOneWidget);
    expectNoJapanese(t, 'review: payment sheet');
    expectNoCanonicalNames(t, 'review: payment sheet');
    await tap('sheet_close');
    await tap('more');
    expectNoJapanese(t, 'review: More');
  });

  testWidgets('export and import screens', (t) async {
    final store = await freshBook();
    await store.apply({'event_id': 'm1', 'received': at, 'source': 'manual', 'rows': [
      {'date': '2027-03-01', 'category': 'food', 'currency': 'JPY', 'amount_jpy': 1200, 'payment_method': 'cash', 'store': 'Maple Market', 'claim': false, 'note': '', 'status': 'posted'}
    ]});
    final files = _Files();
    exchangeFiles = files;
    exchangeFactory = (_) => BookExchange(store: store, appVersion: '0.1.0-test', container: const FakeProtectedContainer(), clock: () => DateTime(2027, 4, 10));
    addTearDown(() {
      exchangeFiles = const SystemFileGateway();
      exchangeFactory = defaultExchange;
    });
    await t.pumpWidget(AppScope(
      services: FakeApp(),
      child: ChoboMaterialApp(locale: const Locale('en'), themeMode: ThemeMode.light, home: const Scaffold(body: ExportImportButtons())),
    ));
    await t.pumpAndSettle();
    expectNoJapanese(t, 'Export / Import');
    await t.tap(find.byKey(const ValueKey('exchange_export')));
    await t.pumpAndSettle();
    expectNoJapanese(t, 'Export dialog');
    expectNoCanonicalNames(t, 'Export dialog');
    final x = BookExchange(store: store, appVersion: '0.1.0-test', container: const FakeProtectedContainer(), clock: () => DateTime(2027, 4, 10));
    final file = await t.runAsync(() => x.buildExport());
    final preview = (await t.runAsync(() async => x.preview(await x.decode(PickedFile(file!.name, file.bytes)))))!;
    await t.pumpWidget(ChoboMaterialApp(locale: const Locale('en'), home: ImportPreviewPage(preview: preview)));
    await t.pumpAndSettle();
    expectNoJapanese(t, 'Import preview');
    expectNoCanonicalNames(t, 'Import preview');
  });
}
