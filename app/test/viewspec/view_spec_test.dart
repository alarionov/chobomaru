import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/viewspec/default_spec.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the default spec is valid: four pages, one kind of content each', () {
    expect(validateViewSpec(defaultSummarySpecJson), isEmpty);
    expect(defaultSummarySpec.version, 2);
    expect(defaultSummarySpec.pages.map((p) => p.id), ['budget', 'fixed', 'payment', 'charts']);
    expect(defaultSummarySpec.pages.map((p) => p.blocks.map((b) => b.type).toList()), [
      ['table', 'totals'],
      ['table', 'table'],
      ['table'],
      ['donut', 'bars', 'month_trend'],
    ]);
    expect(defaultSummarySpec.pages[1].actions, ['fixed_costs']);
    expect(ViewSpec.fromJson(defaultSummarySpec.toJson()).toJson(), defaultSummarySpec.toJson());
  });

  test('bad shapes and versions', () {
    expect(validateViewSpec('x'), hasLength(1));
    expect(validateViewSpec({'version': 3, 'blocks': []}).single, contains('"version" must be 2'));
    expect(validateViewSpec({'version': 1, 'blocks': []}), hasLength(1));
    expect(validateViewSpec({'version': 2, 'pages': []}).single, contains('"pages" must be a non-empty list'));
    expect(validateViewSpec({'version': 2, 'blocks': [{'type': 'bars', 'path': 'by_source'}]}).single, contains('"pages"'));
  });

  test('version 1 still loads, as one page', () {
    final j = {'version': 1, 'blocks': [{'type': 'bars', 'path': 'by_source', 'labels': 'source'}, {'type': 'totals', 'fields': [{'path': 'total'}]}]};
    expect(validateViewSpec(j), isEmpty); // a v1 list may mix: it predates pages
    final s = ViewSpec.fromJson(j);
    expect(s.pages.single.id, 'main');
    expect(s.blocks.map((b) => b.type), ['bars', 'totals']);
    expect(s.toJson(), {'version': 1, 'blocks': j['blocks']});
  });

  test('version 2: a page that mixes charts and tables is refused', () {
    final errs = validateViewSpec({
      'version': 2,
      'pages': [
        {'id': 'a', 'blocks': [{'type': 'donut', 'path': 'by_category'}, {'type': 'totals', 'fields': [{'path': 'total'}]}]},
        {'id': 'b', 'blocks': [{'type': 'month_trend', 'path': 'total'}, {'type': 'bars', 'path': 'by_source'}]},
        {'id': 'b', 'blocks': [{'type': 'table', 'path': 'top_shops', 'columns': [{'path': 'store'}]}], 'actions': ['launch']},
      ]
    });
    expect(errs, hasLength(3));
    expect(errs[0], allOf(contains('pages[0] mixes charts (donut) with tables (totals)'), contains('one kind of content per page')));
    expect(errs[1], contains('duplicate page id "b"'));
    expect(errs[2], contains('"actions" must be a list of fixed_costs'));
    expect(validateViewSpec({'version': 2, 'pages': List.generate(6, (i) => {'id': 'p$i', 'blocks': [{'type': 'bars', 'path': 'by_source'}]})}),
        [contains('at most 5')]);
  });

  test('table on map paths: key/value columns, totals, alert, where and group are checked', () {
    expect(
        validateViewSpec({
          'version': 2,
          'pages': [
            {
              'id': 'p',
              'blocks': [
                {'type': 'table', 'path': 'by_payment_method', 'labels': 'payment_method', 'columns': [{'path': 'key', 'format': 'text'}, {'path': 'value'}], 'total': {'label': 'total', 'cells': {'value': 'total'}}},
                {'type': 'table', 'path': 'by_category', 'columns': [{'path': 'key', 'format': 'text'}, {'path': 'actual', 'alert': 'over'}]},
                {'type': 'table', 'path': 'fixed.items', 'where': {'currency': 'JPY'}, 'columns': [{'path': 'label', 'format': 'text'}, {'path': 'budget'}]},
              ]
            }
          ]
        }),
        isEmpty);
    final errs = validateViewSpec({
      'version': 2,
      'pages': [
        {
          'id': 'p',
          'blocks': [
            {'type': 'table', 'path': 'by_category', 'columns': [{'path': 'value'}]},
            {'type': 'table', 'path': 'by_payment_method', 'columns': [{'path': 'value', 'alert': 'nope'}], 'total': {'cells': {'value': 'by_category'}}},
            {'type': 'table', 'path': 'by_category', 'where': {'over': true}, 'columns': [{'path': 'actual'}]},
            {'type': 'table', 'path': 'fixed.items', 'group': {'title': 'currency'}, 'columns': [{'path': 'label'}]},
            {'type': 'table', 'path': 'foreign', 'group': {'title': 'nope', 'total': {'cells': {'label': 'budget_original', 'x': 'y'}}}, 'columns': [{'path': 'label'}]},
            {'type': 'table', 'path': 'total', 'columns': [{'path': 'x'}]},
            {'type': 'table', 'path': 'top_shops', 'columns': [{'path': 'store', 'format': 'euro'}]},
          ]
        }
      ]
    });
    expect(errs, [
      allOf(contains('columns[0] path "value" is not a field of by_category rows'), contains('Fields: key, actual, budget, remaining, over')),
      contains('"alert" must name a true/false field'),
      contains('cell "value" must be a number path'),
      contains('"where" must be an object'),
      contains('"group" only applies to a list of groups'),
      contains('"title" must be one of currency, budget_original, actual_original'),
      contains('cell "x" is not a column path'),
      contains('cell "x" must be a group field'),
      contains('path "total" holds number, not usable here'),
      contains('"format" must be one of yen, int, text, money'),
    ]);
  });

  test('bad paths give readable errors with a suggestion', () {
    final errs = validateViewSpec({
      'version': 1,
      'blocks': [
        {'type': 'donut', 'path': 'by_catgory'},
        {'type': 'bars', 'path': 'total'},
        {'type': 'table', 'path': 'top_shops', 'columns': [{'path': 'shop'}]},
        {'type': 'totals', 'fields': [{'path': 'pending.amount', 'format': 'euro'}]},
      ]
    });
    expect(errs, hasLength(4));
    expect(errs[0], allOf(contains('blocks[0] (donut)'), contains('Did you mean "by_category"')));
    expect(errs[1], contains('not usable here'));
    expect(errs[2], contains('Fields: store, amount, rows'));
    expect(errs[3], contains('"format" must be one of'));
  });

  test('unknown block type is reported, not thrown', () {
    final j = {'version': 1, 'blocks': [{'type': 'pie3d', 'path': 'total'}]};
    final errs = validateViewSpec(j);
    expect(errs.single, allOf(contains('unknown block type "pie3d"'), contains('donut')));
    final spec = ViewSpec.fromJson(j);
    expect(spec.blocks.single.supported, isFalse);
  });

  test('resolvePath', () {
    final doc = jsonDecode(File('test/fixtures/summary_month.json').readAsStringSync());
    expect(resolvePath(doc, 'pending.rows'), 0);
    expect(resolvePath(doc, 'total'), 63965);
    expect(resolvePath(doc, 'nope.x'), isNull);
  });

  test('store: setFromJson validates, persists and reloads', () async {
    final dir = await Directory.systemTemp.createTemp('vs');
    final s = SummarySpecStore();
    await s.attach(dir);
    expect(s.setFromJson({'version': 1, 'blocks': [{'type': 'nope'}]}), isNotEmpty);
    expect(s.current, isNull);
    expect(s.setFromJson({'version': 1, 'blocks': [{'type': 'bars', 'path': 'by_source', 'labels': 'source'}]}), isEmpty);
    await s.saved;
    final s2 = SummarySpecStore();
    await s2.attach(dir);
    expect(s2.current!.blocks.single.type, 'bars');
    expect(s.setFromJson(defaultSummarySpecJson), isEmpty); // v2 persists and reloads with its pages
    await s.saved;
    final s3 = SummarySpecStore();
    await s3.attach(dir);
    expect(s3.current!.pages.map((p) => p.id), ['budget', 'fixed', 'payment', 'charts']);
    s.current = null;
    await s.saved;
    expect(File('${dir.path}/view-spec.json').existsSync(), isFalse);
    await dir.delete(recursive: true);
  });
}
