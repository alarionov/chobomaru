// Foreign amounts (schema v5: rows with amount_jpy null) in their own currency, and the period's
// other_currencies line. Never converted, never 0 or blank.
import 'package:chobomaru/chat/chat_controller.dart' show summaryForModel;
import 'package:chobomaru/screens/book/book_row.dart';
import 'package:chobomaru/store/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('foreignAmount uses the currency minor units', () {
    expect(foreignAmount(9.99, 'USD'), 'USD 9.99');
    expect(foreignAmount(9.9, 'USD'), 'USD 9.90');
    expect(foreignAmount(1234.5, 'EUR'), 'EUR 1,234.50');
    expect(foreignAmount(-2.5, 'EUR'), '−EUR 2.50');
    expect(foreignAmount(5000, 'KRW'), 'KRW 5,000');
    expect(foreignAmount(null, 'USD'), '—');
  });

  test('a USD row without a rate shows as USD 9.99', () {
    final r = BookRow({'row_id': 'm1', 'currency': 'USD', 'amount_original': 9.99, 'amount_jpy': null, 'fx_rate': null});
    expect(r.foreign, isTrue);
    expect(r.amountJpy, isNull);
    expect(r.amountText, 'USD 9.99');
    expect(r.negative, isFalse);
    expect(r.editable, isFalse);
    final refund = BookRow({'row_id': 'm2', 'currency': 'USD', 'amount_original': -2.5, 'amount_jpy': null});
    expect(refund.amountText, '−USD 2.50');
    expect(refund.negative, isTrue);
    expect(BookRow({'row_id': 'j', 'currency': 'JPY', 'amount_original': 1280, 'amount_jpy': 1280}).amountText, '¥1,280');
  });

  test('other_currencies: rows only, in the core order', () {
    final doc = {
      'total': 5000,
      'other_currencies': [
        {'currency': 'EUR', 'rows': 0, 'actual_original': 0, 'budget_original': 30.0}, // budget only
        {'currency': 'USD', 'rows': 2, 'actual_original': 12.34, 'budget_original': 0},
      ],
    };
    expect(otherCurrencies(doc), [('USD', 12.34)]);
    expect(otherCurrenciesText(doc), 'USD 12.34');
    expect(otherCurrenciesText({'other_currencies': []}), isNull);
    expect(otherCurrenciesText({}), isNull);
  });

  test('the chat summary names what the yen total leaves out', () {
    final spec = {'kind': 'month', 'start': '2027-03-01', 'end': '2027-03-31'};
    final with_ = summaryForModel(spec, {
      'total': 5000,
      'rows': 3,
      'other_currencies': [
        {'currency': 'USD', 'rows': 1, 'actual_original': 9.99}
      ]
    }, (s) => '$s');
    expect(with_['other_currencies_not_converted'], ['USD 9.99']);
    final without = summaryForModel(spec, {'total': 5000, 'rows': 3, 'other_currencies': []}, (s) => '$s');
    expect(without.containsKey('other_currencies_not_converted'), isFalse);
  });
}
