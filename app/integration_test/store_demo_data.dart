// The INVENTED household book of the App Store screenshots (integration_test/store_screens_test.dart).
// Pure data, no Flutter: the host test test/tools/store_demo_data_test.dart checks it without a simulator.
//
// Everything is made up. The shops sound like ordinary Japanese shops but none is a real chain, and none of the
// amounts comes from a real receipt. The en run uses invented English names for the same shops, fixed costs and
// rule words ([demoEnglish]; the amounts, dates and categories are the same in both languages). Six months up to the anchor month (default 2026-12, override with
// --dart-define=CHOBO_SHOT_MONTH=YYYY-MM) of a two-person household: groceries, dining out, daily goods,
// transport, a few treats and hobbies, fixed costs (rent, utilities, phone, internet, insurance and one in USD),
// paid by cash, card, QR and e-money. In the anchor month only days 1-12 have rows (the month is "in progress"),
// so the screens look like a mid-month book. The values are fixed by a small deterministic generator: every
// run seeds the same book.

/// One manual book row (saved through the manual entry's event: buildManualEvent).
class DemoRow {
  const DemoRow(this.date, this.category, this.amount, this.payment, this.shop, [this.note = '']);
  final String date; // YYYY-MM-DD
  final String category;
  final int amount; // yen
  final String payment; // cash | card | qr | emoney
  final String shop;
  final String note;
  @override
  String toString() => '$date $category ¥$amount $payment $shop';
}

/// One fixed cost (the setup document's fixed_items entry, as FixedItem.toJson writes it).
class DemoFixed {
  const DemoFixed(this.id, this.label, this.category, this.payment, this.day, this.amount, {this.currency = 'JPY'});
  final String id, label, category, payment, currency;
  final int day;

  /// Yen for JPY, else the amount in the currency's own units.
  final num amount;
  Map<String, Object?> toJson(String from) => {
        'id': id,
        'label': label,
        'category': category,
        'payment_method': payment,
        'day': day,
        'currency': currency,
        if (currency == 'JPY') 'amount': amount.round() else 'amount_foreign': amount,
        'from': from,
      };
}

/// An item rule seeded through the review screen's own path (propose_item_rule, then confirm).
class DemoRule {
  const DemoRule(this.item, this.category);
  final String item, category;
}

const demoAnchor = '2026-12';
const demoMonthCount = 6;

/// The last day of the anchor month that has rows.
const demoAnchorLastDay = 12;

String _two(int v) => v.toString().padLeft(2, '0');

/// The [demoMonthCount] months up to [anchor] (YYYY-MM), oldest first.
List<String> demoMonths(String anchor) {
  final y = int.parse(anchor.substring(0, 4)), m = int.parse(anchor.substring(5, 7));
  return [
    for (var i = demoMonthCount - 1; i >= 0; i--)
      () {
        final d = DateTime(y, m - i, 1);
        return '${d.year}-${_two(d.month)}';
      }()
  ];
}

int _daysIn(String ym) {
  final y = int.parse(ym.substring(0, 4)), m = int.parse(ym.substring(5, 7));
  return DateTime(y, m + 1, 0).day;
}

/// A small LCG: the same numbers on every platform and SDK.
class _Gen {
  _Gen(int seed) : _s = seed & 0x7fffffff;
  int _s;
  int next(int n) {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return (_s >> 8) % n;
  }

  /// A yen amount in [lo, hi], rounded to [step].
  int yen(int lo, int hi, {int step = 10}) => ((lo + next(hi - lo + 1)) ~/ step) * step;
}

/// (shop, category, times per month, min yen, max yen, payment methods, rounding step, note).
/// Invented names only (checked against a list of real chains by the host test).
const demoShops = <(String, String, int, int, int, List<String>, int, String)>[
  ('やまびこマート 東町店', 'food', 5, 1800, 6400, ['card', 'qr'], 1, ''),
  ('あさつゆ青果', 'food', 2, 480, 1680, ['cash'], 10, ''),
  ('こむぎ堂ベーカリー', 'food', 2, 380, 1120, ['emoney'], 10, ''),
  ('まちかどストア 東口店', 'food', 3, 280, 920, ['emoney', 'qr'], 1, ''),
  ('ことり珈琲', 'dining_out', 2, 880, 1460, ['card'], 10, ''),
  ('みなと食堂', 'dining_out', 2, 850, 1650, ['cash'], 50, 'ランチ'),
  ('そば処 つきみ亭', 'dining_out', 1, 1200, 2600, ['qr'], 50, ''),
  ('ぱくぱくバーガー 駅前店', 'dining_out', 1, 690, 1020, ['cash', 'emoney'], 10, ''),
  ('そよかぜドラッグ', 'daily_goods', 2, 780, 2880, ['qr', 'card'], 1, ''),
  ('まるいち雑貨', 'daily_goods', 1, 330, 1100, ['cash'], 110, ''),
  ('ICカード チャージ', 'transport', 2, 3000, 3000, ['card'], 1000, ''),
  ('ひだまりタクシー', 'transport', 1, 1180, 2140, ['qr'], 10, ''),
  ('ほたる酒店', 'treats', 1, 1180, 2980, ['card'], 10, ''),
  ('はなもり書房', 'hobbies', 1, 660, 1980, ['card', 'cash'], 10, ''),
];

/// Shops visited only every [every]th month (month index % every == offset): (shop, category, min, max,
/// payment, rounding step, every, offset).
const _occasional = <(String, String, int, int, String, int, int, int)>[
  ('みどりの森クリニック', 'medical', 1480, 3460, 'cash', 10, 2, 0),
  ('ヘアサロン こもれび', 'beauty', 4400, 4400, 'card', 100, 2, 1),
];

/// The invented English name of each Japanese shop, note, fixed cost and rule word (the en screenshots).
/// Not real chains or brands either (test/store_demo_data_test.dart checks both lists).
const demoEnglish = <String, String>{
  'やまびこマート 東町店': 'Maple Market East',
  'あさつゆ青果': 'Morning Dew Greengrocer',
  'こむぎ堂ベーカリー': 'Wheatfield Bakery',
  'まちかどストア 東口店': 'Daily Corner Shop',
  'ことり珈琲': 'Little Bird Coffee',
  'みなと食堂': 'Harbor Diner',
  'そば処 つきみ亭': 'Moonview Noodle House',
  'ぱくぱくバーガー 駅前店': 'Station Burger Stand',
  'そよかぜドラッグ': 'Breeze Pharmacy',
  'まるいち雑貨': 'Hilltop Household Goods',
  'ICカード チャージ': 'Transit card top-up',
  'ひだまりタクシー': 'Sunny Spot Taxi',
  'ほたる酒店': 'Firefly Wine & Spirits',
  'はなもり書房': 'Flower Grove Books',
  'みどりの森クリニック': 'Green Forest Clinic',
  'ヘアサロン こもれび': 'Sunbeam Hair Salon',
  'ランチ': 'Lunch',
  '家賃': 'Rent',
  '電気代': 'Electricity',
  'ガス代': 'Gas',
  '水道代': 'Water',
  'スマホ代': 'Mobile phone',
  'インターネット': 'Internet',
  '医療保険': 'Medical insurance',
  'クラウドストレージ': 'Cloud storage',
  'コーヒー豆': 'Coffee beans',
  '乾電池': 'Batteries',
};

/// [ja] in [lang] (`en`: [demoEnglish]; else as written).
String demoName(String ja, String lang) => lang == 'en' && ja.isNotEmpty ? (demoEnglish[ja] ?? ja) : ja;

DemoRow _inLang(DemoRow r, String lang) => DemoRow(r.date, r.category, r.amount, r.payment, demoName(r.shop, lang), demoName(r.note, lang));

/// The manual rows of the book (oldest first), without the seeded duplicate ([demoDuplicate]), with the
/// names in [lang] (ja | en).
List<DemoRow> demoRows(String anchor, {String lang = 'ja'}) => [for (final r in _demoRows(anchor)) _inLang(r, lang)];

List<DemoRow> _demoRows(String anchor) {
  final months = demoMonths(anchor);
  final out = <DemoRow>[];
  for (var mi = 0; mi < months.length; mi++) {
    final ym = months[mi];
    final last = ym == anchor ? demoAnchorLastDay : _daysIn(ym);
    final g = _Gen(7919 * (mi + 1) + int.parse(ym.substring(0, 4)) * 13 + int.parse(ym.substring(5)));
    // the anchor month is about 40 % through: fewer visits
    int times(int n) => ym == anchor ? ((n * 2 + 2) ~/ 5).clamp(1, n) : n;
    for (final (shop, cat, n, lo, hi, pays, step, note) in demoShops) {
      for (var k = 0; k < times(n); k++) {
        final day = 1 + g.next(last);
        out.add(DemoRow('$ym-${_two(day)}', cat, g.yen(lo, hi, step: step), pays[g.next(pays.length)], shop, note));
      }
    }
    for (final (shop, cat, lo, hi, pay, step, every, offset) in _occasional) {
      if (mi % every != offset) continue;
      out.add(DemoRow('$ym-${_two(1 + g.next(last))}', cat, g.yen(lo, hi, step: step), pay, shop));
    }
  }
  out.sort((a, b) => a.date.compareTo(b.date));
  return out;
}

/// The same purchase entered twice (month before the anchor), for Find duplicates (core pass15).
List<DemoRow> demoDuplicate(String anchor, {String lang = 'ja'}) {
  final ym = demoMonths(anchor)[demoMonthCount - 2];
  const r = ('そよかぜドラッグ', 'daily_goods', 1628, 'qr');
  return [for (var i = 0; i < 2; i++) DemoRow('$ym-18', r.$2, r.$3, r.$4, demoName(r.$1, lang))];
}

/// Monthly category budgets from the first month (variable categories only: fixed-cost ones take none).
Map<String, int> get demoBudgets => const {
      'food': 30000,
      'dining_out': 9000,
      'daily_goods': 6000,
      'transport': 8000,
      'treats': 3000,
      'hobbies': 3000,
    };

/// Fixed costs from the first month. One in USD (a cloud storage plan), with a rate per month ([demoFxRates]).
const demoFixed = <DemoFixed>[
  DemoFixed('fixed-1', '家賃', 'housing', 'card', 27, 78000),
  DemoFixed('fixed-2', '電気代', 'utilities', 'card', 8, 8200),
  DemoFixed('fixed-3', 'ガス代', 'utilities', 'card', 10, 4600),
  DemoFixed('fixed-4', '水道代', 'utilities', 'card', 20, 3300),
  DemoFixed('fixed-5', 'スマホ代', 'communication', 'card', 5, 2970),
  DemoFixed('fixed-6', 'インターネット', 'communication', 'card', 3, 4620),
  DemoFixed('fixed-7', '医療保険', 'insurance', 'card', 26, 3800),
  DemoFixed('fixed-8', 'クラウドストレージ', 'communication', 'card', 15, 9.99, currency: 'USD'),
];

/// [demoFixed] with the labels in [lang].
List<DemoFixed> demoFixedIn(String lang) => [
      for (final f in demoFixed) DemoFixed(f.id, demoName(f.label, lang), f.category, f.payment, f.day, f.amount, currency: f.currency)
    ];

/// The fixed items posted in [ym]: every one in a past month; in the anchor month only those due by day 12.
List<DemoFixed> demoFixedPosted(String anchor, String ym) => [for (final f in demoFixed) if (ym != anchor || f.day <= demoAnchorLastDay) f];

/// JPY per USD for each month (invented, plausible).
Map<String, Map<String, num>> demoFxRates(String anchor) {
  const rates = [149.8, 151.2, 148.6, 152.4, 150.1, 151.7];
  final months = demoMonths(anchor);
  return {
    'USD': {for (var i = 0; i < months.length; i++) months[i]: rates[i]}
  };
}

/// Two item rules (the review screen's "Always file … as …").
const demoRules = <DemoRule>[DemoRule('コーヒー豆', 'treats'), DemoRule('乾電池', 'daily_goods')];

/// [demoRules] with the item words in [lang].
List<DemoRule> demoRulesIn(String lang) => [for (final r in demoRules) DemoRule(demoName(r.item, lang), r.category)];

/// Every shop name the book uses, in [lang].
Set<String> demoShopNames(String anchor, {String lang = 'ja'}) =>
    {for (final r in demoRows(anchor, lang: lang)) r.shop, for (final r in demoDuplicate(anchor, lang: lang)) r.shop};
