// Export / Import keeps what the Budgets screen saves: several budgets in one setup and the "no budget from that
// month on" records (`monthly: null`, core pass15f), through the app's own calls (CoreCategoryStore.setBudgets) on
// the faithful fake store, then the round trip of book_exchange_test.dart. Synthetic data only.
import 'package:chobomaru/data/exchange/book_exchange.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/data/exchange/protected_container.dart';
import 'package:chobomaru/store/category_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/exchange_fixtures.dart';
import '../../support/fake_exchange_store.dart';

final now = DateTime(2027, 4, 10, 9, 30);

CoreCategoryStore _store(FakeExchangeStore s) =>
    CoreCategoryStore(op: (o) async => ((await s.op(o)) as Map).cast<String, Object?>(), apply: s.apply);

void main() {
  test('the Budgets screen\'s records, null ones included, survive export -> fresh book -> import', () async {
    final src = await seededBook();
    final cats = _store(src);
    await cats.setBudgets({'dining_out': 25000, 'food': 40000}, '2027-02', now);
    await cats.setBudgets({'dining_out': null, 'food': 42000}, '2027-04', now); // dining_out: no budget from April
    final before = await cats.budgets();
    expect(before.where((b) => b.monthly == null).length, 1);

    final file = await BookExchange(store: src, appVersion: '0.1.0-test', coreVersion: '{"core":"0.4.0"}', container: const PendingCoreContainer(), clock: () => now)
        .buildExport();
    final dst = await freshBook();
    final x = BookExchange(store: dst, appVersion: '0.1.0-test', coreVersion: '{"core":"0.4.0"}', container: const PendingCoreContainer(), clock: () => now);
    final pv = await x.preview(await x.decode(PickedFile(file.name, file.bytes)));
    expect(pv.settingsCounts['budgets'], before.length);
    await x.confirm(pv);

    final after = await _store(dst).budgets();
    expect(after, unorderedEquals(before));
    expect(budgetInForce(after, 'dining_out', '2027-03'), 25000, reason: 'March keeps its budget');
    expect(budgetInForce(after, 'dining_out', '2027-04'), isNull, reason: 'the null record came back');
    expect(after.any((b) => b.category == 'dining_out' && b.from == '2027-04' && b.monthly == null), isTrue);
    expect(budgetInForce(after, 'food', '2027-04'), 42000);
  });
}
