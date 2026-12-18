// Synthetic books for the Export/Import tests (no real data).
import 'package:chobomaru/store/book_store.dart' show defaultSetup;

import 'fake_exchange_store.dart';

const at = '2027-03-01T10:00:00+09:00';

/// A fresh book as the app opens it (BookStore.open: defaultSetup), e.g. right after "Delete all".
Future<FakeExchangeStore> freshBook() async {
  final s = FakeExchangeStore();
  await s.op({'op': 'setup', ...defaultSetup(DateTime(2027, 4, 10))});
  return s;
}

/// Synthetic book: manual JPY rows (one hostile store name, one refund, one pending), a category rule, a child
/// category, a deleted category, budgets, a JPY and a USD fixed item, a posted fixed month. No rates
/// (currencies stay separate). [store]: seed that store instead of a new one.
Future<FakeExchangeStore> seededBook({FakeExchangeStore? store}) async {
  final s = store ?? FakeExchangeStore();
  final setup = defaultSetup(DateTime(2027, 1, 1));
  await s.op({'op': 'setup', ...setup, 'book_start': '2026-10-01'});
  await s.op({
    'op': 'setup',
    'category_set': {
      'id': 'household-v1',
      'categories': [
        {'id': 'pets', 'label': 'ペット', 'parent': 'other'},
        {'id': 'rent', 'label': '住居費', 'parent': null},
      ],
    },
    'payment_methods': [
      {'id': 'bank', 'class': 'bank', 'label': '銀行'},
    ],
    'budgets': [
      {'category': 'food', 'monthly': 40000, 'from': '2027-01'},
      {'category': 'food', 'monthly': 45000, 'from': '2027-04'},
    ],
    'fixed_items': [
      {'id': 'fixed-1', 'label': '家賃', 'category': 'rent', 'payment_method': 'bank', 'day': 27, 'amount': 80000, 'from': '2027-01'},
      {'id': 'fixed-2', 'label': 'Netflix', 'category': 'hobbies', 'payment_method': 'card', 'day': 5, 'currency': 'USD', 'amount_foreign': 15.49, 'from': '2027-03'},
    ],
  });
  await s.apply({'event_id': 'rule-1', 'received': at, 'source': 'rule', 'op': 'add', 'rule': {
    'rule_id': 'u1', 'classifier': 'household', 'conditions': {'shop': 'ペットショップ'}, 'scope': null,
    'action': {'category': 'pets'}, 'origin': 'chat', 'created': null, 'explanation': '',
  }});
  await s.apply({'event_id': 'cat-del', 'received': at, 'source': 'category', 'op': 'delete',
      'category': {'id': 'children', 'reassign_to': 'other'}});
  Future<void> manual(String id, String date, int jpy, String store, {String cat = 'food', String pm = 'cash', String status = 'posted', String note = ''}) =>
      s.apply({'event_id': id, 'received': at, 'source': 'manual', 'rows': [
        {'date': date, 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': pm, 'store': store, 'claim': false, 'note': note, 'status': status}
      ]});
  await manual('m1', '2027-03-01', 1200, 'スーパーA', note: 'synthetic');
  await manual('m2', '2027-03-05', 800, '=HYPERLINK("x")', note: '+note');
  await manual('m3', '2027-03-07', 3000, 'ペットショップ', cat: 'pets');
  await manual('m4', '2027-03-08', -500, 'スーパーA', note: 'refund');
  await manual('m5', '2027-03-09', 700, '未確定の店', status: 'pending');
  await s.apply({'event_id': 'fx-1', 'received': at, 'source': 'fixed', 'fixed_item': 'fixed-1', 'month': '2027-03'});
  return s;
}

/// A USD row with no rate for its month: kept in USD (amount_jpy null), exported as `10.50 USD`.
Future<void> addUsdRow(FakeExchangeStore s) => s.apply({'event_id': 'usd', 'received': at, 'source': 'manual', 'rows': [
      {'date': '2027-03-10', 'category': 'other', 'currency': 'USD', 'amount_original': 10.5, 'payment_method': 'card', 'store': 'Example US', 'claim': true, 'note': '', 'status': 'posted'}
    ]});
