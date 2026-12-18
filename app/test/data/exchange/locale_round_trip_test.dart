// Export / import across app languages: the files carry the book's canonical ids and names (the CSV's
// category and payment columns are the stored names, e.g. 食費 / 現金; rows.json and the settings carry ids),
// never the en display names. So a book exported with the app in en imports into an app in ja with exactly
// the same categories and payment methods, and the other way round.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/chobo_zip.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';
import '../../support/shell_fakes.dart';

class _Files implements FileGateway {
  Uint8List? saved;
  PickedFile? next;
  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async {
    saved = bytes;
    return fileName;
  }

  @override
  Future<PickedFile?> pick() async => next;
}

/// What must survive the trip: each row's category and payment method (ids) with the book's names for them.
List<String> _rows(FakeExchangeStore s) {
  final cats = {for (final c in s.st['categories'] as List) (c as Map)['id']: c['label']};
  final pms = {for (final p in s.st['payment_methods'] as List) (p as Map)['id']: p['label']};
  return [
    for (final r in (s.st['rows'] as List).cast<Map>())
      if (r['state'] == 'live' || r['state'] == null)
        '${r['date']} ${r['store']} ${r['amount_jpy']} ${r['category']}=${cats[r['category']]} ${r['payment_method']}=${pms[r['payment_method']]}'
  ]..sort();
}

Map<Object?, Object?> _names(FakeExchangeStore s, String key) => {for (final c in s.st[key] as List) (c as Map)['id']: c['label']};

void main() {
  late _Files files;
  setUp(() => files = _Files());
  tearDown(() {
    exchangeFiles = const SystemFileGateway();
    exchangeFactory = defaultExchange;
  });

  Future<void> pump(WidgetTester t, FakeExchangeStore store, Locale locale) async {
    exchangeFiles = files;
    exchangeFactory = (_) => BookExchange(store: store, appVersion: '0.1.0-test', container: const FakeProtectedContainer(), clock: () => DateTime(2027, 4, 10));
    await t.pumpWidget(AppScope(
      services: FakeApp(),
      child: ChoboMaterialApp(key: UniqueKey(), locale: locale, themeMode: ThemeMode.light, home: const Scaffold(body: ExportImportButtons())),
    ));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  Future<Uint8List> export(WidgetTester t, FakeExchangeStore from, Locale locale) async {
    files.saved = null;
    await pump(t, from, locale);
    await tap(t, 'exchange_export');
    await tap(t, 'export_continue');
    return files.saved!;
  }

  Future<void> import(WidgetTester t, Uint8List file, FakeExchangeStore into, Locale locale) async {
    files.next = PickedFile('book.chobo.zip', file);
    await pump(t, into, locale);
    await tap(t, 'exchange_import');
    await tap(t, 'import_confirm');
  }

  Map<String, String> members(Uint8List zip) =>
      {for (final f in ZipDecoder().decodeBytes(zip)) if (f.isFile) f.name: utf8.decode(f.content as List<int>)};

  for (final (from, to) in const [(Locale('en'), Locale('ja')), (Locale('ja'), Locale('en'))]) {
    testWidgets('export in ${from.languageCode}, import in ${to.languageCode}: categories and payments match exactly', (t) async {
      final a = await seededBook();
      final file = await export(t, a, from);
      // the files carry the canonical names / ids, whatever the app's language
      final m = members(file);
      final csv = m[csvMember]!;
      expect(csv, contains('食費'));
      expect(csv, contains('現金'));
      expect(csv, contains('ペット')); // the user's own category, as typed
      for (final display in ['Groceries', 'Cash', 'Treats & snacks', 'Credit card']) {
        expect(csv.contains(display), isFalse, reason: 'the CSV carries the book names, not the display name $display');
        expect(m[settingsMember]!.contains(display), isFalse);
        expect(m[rowsJsonMember]!.contains(display), isFalse);
      }
      final settings = jsonDecode(m[settingsMember]!) as Map;
      final setCats = ((settings['category_set'] as Map)['categories'] as List).cast<Map>();
      expect(setCats.firstWhere((c) => c['id'] == 'food')['label'], '食費');

      final b = await freshBook();
      await import(t, file, b, to);
      expect(_rows(a), hasLength(greaterThanOrEqualTo(5)));
      expect(_rows(b), _rows(a));
      expect(_names(b, 'categories'), _names(a, 'categories'));
      expect(_names(b, 'payment_methods'), _names(a, 'payment_methods'));

      // and back again, the other way round
      final c = await freshBook();
      await import(t, await export(t, b, to), c, from);
      expect(_rows(c), _rows(a));
      expect(_names(c, 'categories'), _names(a, 'categories'));
    });
  }
}
