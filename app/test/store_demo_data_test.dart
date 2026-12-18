// The App Store screenshot book (integration_test/store_demo_data.dart) and receipts
// (integration_test/assets/store, tools/store_synth_receipts.py): invented, believable, and what
// integration_test/store_screens_test.dart relies on. Host only, no simulator.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/screens/scan/exif_gps.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories, defaultPaymentMethods;
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/store_demo_data.dart';

/// Real chains and brands (shops, restaurants, payment brands) that must never appear in the screenshots.
const realBrands = [
  'セブン', 'ローソン', 'ファミリーマート', 'ファミマ', 'ミニストップ', 'デイリーヤマザキ', 'イオン', 'イトーヨーカドー', '西友', 'ライフ',
  'マルエツ', 'サミット', 'オーケー', '業務スーパー', 'まいばすけっと', 'ダイソー', 'セリア', 'キャンドゥ', '無印', 'ユニクロ', 'ニトリ',
  'マツモトキヨシ', 'マツキヨ', 'ウエルシア', 'ツルハ', 'サンドラッグ', 'スギ薬局', 'ココカラ', 'スターバックス', 'スタバ', 'ドトール',
  'タリーズ', 'コメダ', 'マクドナルド', 'マック', 'モスバーガー', 'ロッテリア', 'ケンタッキー', 'すき家', '吉野家', '松屋', 'サイゼリヤ',
  'ガスト', 'くら寿司', 'スシロー', '丸亀', 'はなまる', 'ドン・キホーテ', 'ビックカメラ', 'ヨドバシ', 'Amazon', 'アマゾン', '楽天',
  'Suica', 'PASMO', 'ICOCA', 'PayPay', '楽天ペイ', 'd払い', 'nanaco', 'WAON', 'iCloud', 'Google', 'Dropbox', '東京電力', '東京ガス',
  'ドコモ', 'au', 'ソフトバンク', 'バーガーキング', 'フレッシュネス', 'てんや', '日高屋', 'ジョナサン', 'デニーズ',
  // English-language chains and brands (the en screenshots)
  'Seven', '7-Eleven', 'Lawson', 'FamilyMart', 'Aeon', 'Walmart', 'Costco', 'Whole Foods', 'Trader Joe', 'Kroger', 'Safeway',
  'Tesco', 'Sainsbury', 'Aldi', 'Lidl', 'Target', 'CVS', 'Walgreens', 'Boots', 'Starbucks', 'Tully', 'Doutor', 'Costa',
  "McDonald", 'Burger King', 'KFC', 'Subway', 'Wendy', 'Shake Shack', 'Mos Burger', 'Denny', 'Corner Bakery', 'Panera',
  'Round One', 'Round1', 'Uniqlo', 'Muji', 'Daiso', 'Nitori', 'Uber', 'Lyft', 'Netflix', 'Spotify', 'Apple', 'Microsoft',
  'Comcast', 'Verizon', 'AT&T', 'Docomo', 'SoftBank', 'Rakuten',
];

void main() {
  final rows = demoRows(demoAnchor);
  final months = demoMonths(demoAnchor);
  final catIds = {for (final (id, _) in defaultCategories) id};
  const fixedCats = {'housing', 'utilities', 'communication', 'insurance', 'taxes_pension'};

  test('six months up to the anchor, rows in every month, the anchor month only up to day 12', () {
    expect(months, ['2026-07', '2026-08', '2026-09', '2026-10', '2026-11', '2026-12']);
    for (final ym in months) {
      expect(rows.where((r) => r.date.startsWith(ym)).length, greaterThan(ym == demoAnchor ? 8 : 20), reason: ym);
    }
    for (final r in rows) {
      expect(months.contains(r.date.substring(0, 7)), isTrue, reason: '$r');
      expect(DateTime.tryParse(r.date), isNotNull, reason: '$r');
      if (r.date.startsWith(demoAnchor)) expect(int.parse(r.date.substring(8)), lessThanOrEqualTo(demoAnchorLastDay), reason: '$r');
      expect(r.amount, greaterThan(0), reason: '$r');
    }
    expect(rows.length, inInclusiveRange(120, 260)); // 145 manual rows today, plus the duplicate pair and ~45 fixed months
  });

  test('the same book on every run', () {
    expect(demoRows(demoAnchor).map((r) => '$r').toList(), rows.map((r) => '$r').toList());
    expect(demoMonths('2027-02'), ['2026-09', '2026-10', '2026-11', '2026-12', '2027-01', '2027-02']);
  });

  test('a believable household: groceries, dining, transport; cash, card, QR and e-money', () {
    for (final c in ['food', 'dining_out', 'transport', 'daily_goods']) {
      expect(rows.any((r) => r.category == c), isTrue, reason: c);
    }
    expect({for (final r in rows) r.payment}, {for (final (id, _, _) in defaultPaymentMethods) id});
    for (final r in rows) {
      expect(catIds.contains(r.category), isTrue, reason: '$r');
    }
  });

  test('budgets on variable categories, fixed costs in fixed-cost categories, one in a foreign currency', () {
    for (final c in demoBudgets.keys) {
      expect(catIds.contains(c) && !fixedCats.contains(c), isTrue, reason: c);
    }
    for (final f in demoFixed) {
      expect(fixedCats.contains(f.category), isTrue, reason: f.id);
    }
    expect(demoFixed.where((f) => f.currency != 'JPY').length, 1);
    expect(demoFixed.map((f) => f.id).toSet().length, demoFixed.length);
    final usd = demoFxRates(demoAnchor)['USD']!;
    expect(usd.keys, months);
    expect(demoFixedPosted(demoAnchor, demoAnchor).every((f) => f.day <= demoAnchorLastDay), isTrue);
    expect(demoRules.length, inInclusiveRange(1, 2));
    expect(demoRules.every((r) => catIds.contains(r.category)), isTrue);
  });

  test('a duplicate pair for Find duplicates, outside the anchor month', () {
    final d = demoDuplicate(demoAnchor);
    expect(d.length, 2);
    expect('${d[0]}', '${d[1]}');
    expect(d[0].date.startsWith(demoAnchor), isFalse);
  });

  test('invented shop names only (no real chain or brand)', () {
    final names = [
      for (final lang in ['ja', 'en']) ...[
        ...demoShopNames(demoAnchor, lang: lang),
        for (final f in demoFixedIn(lang)) f.label,
        for (final r in demoRulesIn(lang)) r.item,
      ],
    ];
    final receipts = (jsonDecode(File('integration_test/assets/store/manifest.json').readAsStringSync()) as Map).cast<String, Object?>();
    names.addAll([for (final e in receipts.values) '${((e as Map)['lines'] as List).first}']);
    for (final n in names) {
      for (final b in realBrands) {
        // 'au' only as a word (not inside other Latin words)
        final hit = b == 'au' ? RegExp(r'\bau\b', caseSensitive: false).hasMatch(n) : n.toLowerCase().contains(b.toLowerCase());
        expect(hit, isFalse, reason: '"$n" contains the real brand "$b"');
      }
    }
  });

  test('en: every shop, note, fixed cost and rule word has an invented English name; the book is otherwise the same', () {
    final japanese = RegExp('[\u3040-\u309f\u30a0-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uff66-\uff9f]');
    final en = demoRows(demoAnchor, lang: 'en');
    expect(en.length, rows.length);
    for (var i = 0; i < en.length; i++) {
      expect('${en[i].date} ${en[i].category} ${en[i].amount} ${en[i].payment}', '${rows[i].date} ${rows[i].category} ${rows[i].amount} ${rows[i].payment}');
      expect(japanese.hasMatch(en[i].shop) || japanese.hasMatch(en[i].note), isFalse, reason: '${en[i]}');
    }
    for (final n in [...demoShopNames(demoAnchor, lang: 'en'), for (final f in demoFixedIn('en')) f.label, for (final r in demoRulesIn('en')) r.item]) {
      expect(japanese.hasMatch(n), isFalse, reason: n);
    }
    expect(demoShopNames(demoAnchor, lang: 'en').length, demoShopNames(demoAnchor).length, reason: 'one English name per shop');
    expect(demoShopNames(demoAnchor, lang: 'en'), contains('Maple Market East'));
    expect(demoRows(demoAnchor, lang: 'ja').map((r) => '$r'), rows.map((r) => '$r'), reason: 'ja is unchanged');
  });

  test('the store receipts: EXIF scan date, and the questionable-items shape of s1_burger', () {
    final dir = Directory('integration_test/assets/store');
    final manifest = (jsonDecode(File('${dir.path}/manifest.json').readAsStringSync()) as Map).cast<String, Object?>();
    expect(manifest.keys, containsAll(['s1_burger', 's2_grocery', 's3_cafe']));
    for (final e in manifest.entries) {
      final dt = '${(e.value as Map)['exif_date_time_original']}';
      for (final f in [e.key, '${e.key}_plain']) {
        final bytes = Uint8List.fromList(File('${dir.path}/$f.jpg').readAsBytesSync());
        expect(exifDateOriginal(bytes), '${dt.substring(0, 4)}-${dt.substring(5, 7)}-${dt.substring(8, 10)}', reason: f);
      }
    }
    final lines = [for (final l in (manifest['s1_burger'] as Map)['lines'] as List) '$l'];
    int? yenOf(String l) => int.tryParse(RegExp(r'¥([0-9,]+)\)?\s*$').firstMatch(l)?.group(1)?.replaceAll(',', '') ?? '');
    final body = lines.skip(3).takeWhile((l) => !l.startsWith('小計')).toList();
    final priced = [for (final l in body) if (yenOf(l) != null) yenOf(l)!];
    final marks = [for (final l in body) if (yenOf(l) == null) int.parse(RegExp(r'(\d+)\s*$').firstMatch(l)!.group(1)!)];
    final total = yenOf(lines.firstWhere((l) => l.startsWith('合計')))!;
    expect(priced, [810, 140]);
    expect(marks, [12, 12, 17]);
    expect(total, 950);
    expect(priced.fold<int>(0, (a, b) => a + b), total);
    expect([...priced, ...marks].fold<int>(0, (a, b) => a + b), 991);
    // the receipt's month is the anchor month, so the review sits in the shown month
    expect('${(manifest['s1_burger'] as Map)['exif_date_time_original']}'.substring(0, 7), demoAnchor.replaceAll('-', ':'));
  });
}
