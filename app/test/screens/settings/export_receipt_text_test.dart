// Export: the receipts' read text (OCR lines stored with each receipt) is masked by default; the dialog
// offers Masked / Full / None and the choice reaches the core's export_book op (exportBookOp; core pass15 `lines`).
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/exchange_store.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/shell_fakes.dart';

/// Records every store op the exporter sends (the fake store answers).
class RecordingStore implements ExchangeStore {
  RecordingStore(this.inner);
  final ExchangeStore inner;
  final ops = <Map<String, Object?>>[];
  Iterable<Map<String, Object?>> get exportOps => ops.where((o) => o['op'] == 'export_book');

  @override
  Future<Object?> op(Map<String, Object?> op) {
    ops.add(Map.of(op));
    return inner.op(op);
  }

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) => inner.apply(event);
  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) => inner.decide(decision);
}

class SavingFiles implements FileGateway {
  final saved = <String>[];
  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async {
    saved.add(fileName);
    return fileName;
  }

  @override
  Future<PickedFile?> pick() async => null;
}

void main() {
  late RecordingStore store;
  late SavingFiles files;
  final now = DateTime(2027, 4, 10, 9, 30);

  setUp(() async {
    store = RecordingStore(await seededBook());
    files = SavingFiles();
    exchangeFiles = files;
    exchangeFactory = (_) => BookExchange(store: store, appVersion: '0.1.0-test', container: const FakeProtectedContainer(), clock: () => now);
  });
  tearDown(() {
    exchangeFiles = const SystemFileGateway();
    exchangeFactory = defaultExchange;
  });

  group('the export op', () {
    test('default: masked', () async {
      final x = BookExchange(store: store, appVersion: 't', clock: () => now);
      await x.buildExport();
      expect(store.exportOps.single, {'op': 'export_book', exportReceiptTextKey: 'masked'});
      expect(const ExportChoice(csvOnly: false, withPassword: false).receiptText, ReceiptText.masked);
    });

    test('the choice is passed through as the option; nothing else in the op changes', () async {
      final x = BookExchange(store: store, appVersion: 't', clock: () => now);
      for (final v in ReceiptText.values) {
        store.ops.clear();
        await x.buildExport(receiptText: v);
        expect(store.exportOps.single, {'op': 'export_book', exportReceiptTextKey: v.name});
      }
      expect(exportBookOp(ReceiptText.none), {'op': 'export_book', 'lines': 'none'});
    });
  });

  Future<void> openDialog(WidgetTester t, Locale locale) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(
      services: FakeApp(),
      child: ChoboMaterialApp(locale: locale, themeMode: ThemeMode.light, home: const Scaffold(body: ExportImportButtons())),
    ));
    await t.tap(find.byKey(const ValueKey('exchange_export')));
    await t.pumpAndSettle();
  }

  RadioListTile<ReceiptText> tile(WidgetTester t, ReceiptText v) => t.widget(find.byKey(ValueKey('export_text_${v.name}')));

  testWidgets('en: the sheet shows all three with one line each; masked is chosen', (t) async {
    await openDialog(t, const Locale('en'));
    expect(find.text('Text read from receipts'), findsOneWidget);
    for (final s in [
      'Hide private numbers',
      'Numbers such as card or phone numbers are hidden.',
      'All text',
      'As it was read, card and phone numbers included.',
      'No text',
      'The read text is left out. Your purchases are exported as usual.',
    ]) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    expect(RadioGroup.maybeOf<ReceiptText>(t.element(find.byKey(const ValueKey('export_text_full'))))?.groupValue, ReceiptText.masked);
  });

  testWidgets('ja: the same three choices', (t) async {
    await openDialog(t, const Locale('ja'));
    for (final s in ['レシートから読み取った文字', '個人の番号を隠す', 'すべて入れる', '入れない', 'カード番号や電話番号などの数字を隠します。']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
  });

  testWidgets('Continue without touching it exports masked; choosing Full sends full', (t) async {
    await openDialog(t, const Locale('en'));
    await t.tap(find.byKey(const ValueKey('export_continue')));
    await t.pumpAndSettle();
    expect(store.exportOps.last[exportReceiptTextKey], 'masked');
    expect(files.saved.single, endsWith('.chobo.zip'));

    await t.tap(find.byKey(const ValueKey('exchange_export')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('export_text_full')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('export_continue')));
    await t.pumpAndSettle();
    expect(store.exportOps.last[exportReceiptTextKey], 'full');

    await t.tap(find.byKey(const ValueKey('exchange_export')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('export_text_none')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('export_continue')));
    await t.pumpAndSettle();
    expect(store.exportOps.last[exportReceiptTextKey], 'none');
  });

  testWidgets('sheet only: the choice is off (the CSV has no read text); the password flow is unchanged', (t) async {
    await openDialog(t, const Locale('en'));
    for (final v in ReceiptText.values) {
      expect(tile(t, v).enabled, isNot(false));
    }
    await t.tap(find.byKey(const ValueKey('export_kind_csv')));
    await t.pumpAndSettle();
    for (final v in ReceiptText.values) {
      expect(tile(t, v).enabled, isFalse);
    }
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('export_password'))).onChanged, isNull);
  });
}
