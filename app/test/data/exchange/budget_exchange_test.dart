// Export / Import keeps the category budgets the budget sheet sets (from a month on, several records per category)
// and the categories Settings > Categories adds: through the app's own calls (CoreCategoryStore) on the faithful
// fake store, then the round trip of book_exchange_test.dart.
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
  test('budgets and a new category survive export -> fresh book -> import', () async {
    final src = await seededBook();
    final cats = _store(src);
    await cats.add(id: nextCategoryId((await cats.categories()).usedIds), label: 'ペット用品', parent: 'other', at: now);
    await cats.setBudget('dining_out', 25000, '2027-03', now);
    await cats.setBudget('dining_out', 20000, '2027-04', now);
    await cats.setBudget('user_1', 3000, '2027-04', now);
    final before = await cats.budgets();
    expect(before.where((b) => b.category == 'dining_out').length, 2);

    final file = await BookExchange(store: src, appVersion: '0.1.0-test', coreVersion: '{"core":"0.4.0"}', container: const PendingCoreContainer(), clock: () => now)
        .buildExport();
    final dst = await freshBook();
    final x = BookExchange(store: dst, appVersion: '0.1.0-test', coreVersion: '{"core":"0.4.0"}', container: const PendingCoreContainer(), clock: () => now);
    final pv = await x.preview(await x.decode(PickedFile(file.name, file.bytes)));
    expect(pv.settingsCounts['budgets'], before.length);
    await x.confirm(pv);

    final after = await _store(dst).budgets();
    expect(after, before);
    expect(budgetInForce(after, 'dining_out', '2027-03'), 25000);
    expect(budgetInForce(after, 'dining_out', '2027-04'), 20000);
    expect(budgetInForce(after, 'dining_out', '2027-02'), isNull);
    expect((await _store(dst).categories()).byId('user_1')?.label, 'ペット用品');
  });
}
