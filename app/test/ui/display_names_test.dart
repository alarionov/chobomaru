// Display names of the default categories / payment methods and the app's own rule sentences
// (lib/ui/display_names.dart): en shows English names for DEFAULT entries only (id is a default id AND the
// stored name is still the default Japanese name); a name the user made or renamed shows exactly as typed in
// every language; ja shows the stored name as today. Rule sentences in both languages.
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories, defaultPaymentMethods;
import 'package:chobomaru/ui/display_names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

final _japanese = RegExp('[぀-ゟ゠-ヿ㐀-䶿一-鿿ｦ-ﾟ]');

void main() {
  setUpAll(initializeDateFormatting);
  final en = lookupAppLocalizations(const Locale('en'));
  final ja = lookupAppLocalizations(const Locale('ja'));

  group('default names', () {
    test('en: every default category and payment method has an English name', () {
      for (final MapEntry(key: id, value: name) in canonicalCategoryNames.entries) {
        final shown = categoryName(en, id, name);
        expect(shown, isNot(name), reason: id);
        expect(_japanese.hasMatch(shown), isFalse, reason: '$id -> $shown');
      }
      for (final (id, _, name) in defaultPaymentMethods) {
        final shown = paymentName(en, id, name);
        expect(_japanese.hasMatch(shown), isFalse, reason: '$id -> $shown');
      }
      expect(categoryName(en, 'food', '食費'), 'Groceries');
      expect(categoryName(en, 'other', 'その他'), 'Other');
      expect(categoryName(en, 'utilities', '光熱費'), 'Utilities');
      expect(paymentName(en, 'cash', '現金'), 'Cash');
      expect(paymentName(en, 'card', 'クレジットカード'), 'Credit card');
    });

    test('ja: the stored (canonical) name as today', () {
      for (final (id, name) in defaultCategories) {
        expect(categoryName(ja, id, name), name);
      }
      for (final (id, _, name) in defaultPaymentMethods) {
        expect(paymentName(ja, id, name), name);
      }
    });

    test('the ja ARB names equal the canonical names (one source of truth for the default set)', () {
      for (final MapEntry(key: id, value: name) in canonicalCategoryNames.entries) {
        expect(ja.nameCategory(id), name, reason: id);
      }
      for (final MapEntry(key: id, value: name) in canonicalPaymentNames.entries) {
        expect(ja.namePayment(id), name, reason: id);
      }
    });

    test('a user-created or renamed category / method shows exactly as typed, in en and ja', () {
      for (final l in [en, ja]) {
        expect(categoryName(l, 'user_1', 'ペット'), 'ペット'); // made by the user
        expect(categoryName(l, 'user_2', 'Coffee beans'), 'Coffee beans');
        expect(categoryName(l, 'food', '食料品'), '食料品'); // a default the user renamed
        expect(categoryName(l, 'food', 'Food'), 'Food'); // renamed in English: not translated again
        expect(categoryName(l, 'pets', '食費'), '食費'); // a default NAME on a user id stays as typed
        expect(paymentName(l, 'card-jcb', 'JCBカード'), 'JCBカード');
        expect(paymentName(l, 'cash', 'お財布'), 'お財布');
      }
      expect(isDefaultCategory('food', '食費'), isTrue);
      expect(isDefaultCategory('food', '食料品'), isFalse);
      expect(isDefaultCategory('user_1', '食費'), isFalse);
    });
  });

  group('rule sentences', () {
    test('item word, from now on', () {
      final c = {'item_word': 'プリン'};
      expect(ruleSentence(en, c, 'Treats & snacks'), 'item name contains “プリン” → Treats & snacks (from now on)');
      expect(ruleSentence(ja, c, '嗜好品'), '品名に「プリン」 → 嗜好品（今後）');
    });

    test('item word at one shop, with past purchases', () {
      final c = {'item_word': 'ビール', 'shop': 'サカヤマ'};
      expect(ruleSentence(en, c, 'Hobbies & fun', withPast: true),
          'item name contains “ビール”, shop “サカヤマ” → Hobbies & fun (from now on, and past purchases)');
      expect(ruleSentence(ja, c, '趣味娯楽', withPast: true), '品名に「ビール」・店「サカヤマ」 → 趣味娯楽（今後・過去の分も）');
    });

    test('types, tax rate, amount range and a start date', () {
      final c = {'item_type': 'coffee', 'shop_type': 'convenience', 'tax_rate': 8, 'amount': {'min': 1000, 'max': 5000}};
      expect(ruleSentence(en, c, 'Groceries', from: '2027-01-01'),
          'item type: coffee, shop type: convenience store, 8% tax, total ¥1,000–¥5,000 → Groceries (from Jan 1, 2027)');
      expect(ruleSentence(ja, c, '食費', from: '2027-01-01'),
          '品目「コーヒー」・店の種類「コンビニ」・税率8%・合計¥1,000〜¥5,000 → 食費（2027年1月1日以降）');
      expect(ruleSentence(en, {'amount': {'min': 1000}}, 'Other'), 'total ¥1,000 or more → Other (from now on)');
      expect(ruleSentence(ja, {'amount': {'max': 300}}, 'その他'), '合計¥300以下 → その他（今後）');
    });

    test('a rule record (core shape): the target category by its display name', () {
      final rule = {
        'rule_id': 'u1',
        'conditions': {'shop': 'ドラッグモリモリ'},
        'scope': null,
        'action': {'category': 'daily_goods'},
        'explanation': '店「ドラッグモリモリ」 → 日用雑貨（今後）', // the core's text: never used
      };
      String label(AppLocalizations l) => ruleRecordSentence(l, rule, (id) => categoryName(l, id, canonicalCategoryNames[id] ?? id));
      expect(label(en), 'shop “ドラッグモリモリ” → Household goods (from now on)');
      expect(label(ja), '店「ドラッグモリモリ」 → 日用雑貨（今後）');
    });

    test('en: the sentence has no Japanese apart from the data it quotes', () {
      final s = ruleSentence(en, {'item_word': 'プリン', 'item_type': 'alcohol', 'shop_type': 'drugstore', 'tax_rate': 10}, 'Medical');
      expect(_japanese.hasMatch(s.replaceAll('“プリン”', '')), isFalse, reason: s);
      for (final t in ['non_alcoholic', 'cooking_alcohol', 'alcohol', 'tobacco', 'medicine', 'baby', 'coffee', 'sweets_snacks']) {
        expect(_japanese.hasMatch(en.nameItemType(t)), isFalse, reason: t);
        expect(_japanese.hasMatch(ja.nameItemType(t)), isTrue, reason: t);
      }
    });
  });
}
