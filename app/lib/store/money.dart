// Amounts in currencies other than yen. Currencies are kept apart (core docs/store-and-periods.md,
// owner ruling 2026-12-13): a foreign row posted without a rate has `amount_jpy: null` and only its
// original amount; period documents count JPY rows only and list the rest in `other_currencies`.
// Nothing here converts.
import '../core/json_read.dart' show JsonRead;

/// Minor digits per currency, as the core's `currency` table seeds them (core src/store/schema.cpp).
const currencyDigits = <String, int>{
  'JPY': 0, 'USD': 2, 'EUR': 2, 'GBP': 2, 'CNY': 2, 'KRW': 0, 'TWD': 2, 'HKD': 2, 'AUD': 2, 'CAD': 2,
  'SGD': 2, 'THB': 2, 'CHF': 2, 'NZD': 2, 'PHP': 2, 'VND': 0,
};

int digitsOf(String currency) => currencyDigits[currency] ?? 2;

/// An amount in [currency]'s own units with its minor digits: `USD 9.99`, `USD 1,234.50`, `−EUR 2.50`,
/// `KRW 5,000`. `—` when null.
String foreignAmount(num? v, String currency) {
  if (v == null) return '—';
  final d = digitsOf(currency);
  final neg = v < 0;
  final fixed = v.abs().toStringAsFixed(d);
  final dot = fixed.indexOf('.');
  final whole = dot < 0 ? fixed : fixed.substring(0, dot);
  final b = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) b.write(',');
    b.write(whole[i]);
  }
  return '${neg ? '−' : ''}$currency $b${dot < 0 ? '' : fixed.substring(dot)}';
}

/// The period document's `other_currencies` that have posted rows, as `[(currency, actual_original)]`
/// (currency-code order, as the core writes them). Entries with only a fixed-cost budget are left out.
List<(String, num)> otherCurrencies(Map<String, Object?> doc) => [
      for (final e in doc.objs('other_currencies'))
        if (e.str('currency') != null && (e.num_('rows') ?? 0) > 0) (e.str('currency')!, e.num_('actual_original') ?? 0),
    ];

/// `USD 12.34, EUR 5.00` for [otherCurrencies], or null when there are none.
String? otherCurrenciesText(Map<String, Object?> doc) {
  final o = otherCurrencies(doc);
  return o.isEmpty ? null : o.map((x) => foreignAmount(x.$2, x.$1)).join(', ');
}
