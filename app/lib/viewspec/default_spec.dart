// The built-in Summary view spec (docs/view-spec.md has the format): the owner's monthly 家計簿 as four
// pages, one kind of content each. Budget: やりくり費 table and 支出計. Fixed: 固定費 in yen and one
// block per foreign currency, in that currency. Payment: totals by payment method. Charts: the donut,
// the payment bars and the month trend.
import 'view_spec.dart';

const defaultSummarySpecJson = <String, Object?>{
  'version': 2,
  'pages': [
    {
      'id': 'budget',
      'title': 'page_budget',
      'blocks': [
        {
          'type': 'table',
          'id': 'variable',
          'title': 'variable_budget',
          'path': 'variable_by_category',
          'labels': 'category',
          'columns': [
            {'path': 'key', 'label': 'category', 'format': 'text'},
            {'path': 'budget', 'label': 'budget', 'format': 'yen'},
            {'path': 'actual', 'label': 'actual', 'format': 'yen', 'alert': 'over'},
            {'path': 'remaining', 'label': 'remaining', 'format': 'yen', 'alert': 'over'},
          ],
          'total': {
            'label': 'variable_total',
            'cells': {'budget': 'variable_budget', 'actual': 'variable_actual', 'remaining': 'variable_remaining'},
          },
        },
        {
          'type': 'totals',
          'id': 'spending',
          'title': 'spending_total',
          'fields': [
            {'path': 'budget_all', 'label': 'budget', 'format': 'yen'},
            {'path': 'actual_all', 'label': 'actual', 'format': 'yen'},
          ],
        },
      ],
    },
    {
      'id': 'fixed',
      'title': 'page_fixed',
      'actions': ['fixed_costs'],
      'blocks': [
        {
          'type': 'table',
          'id': 'fixed',
          'title': 'fixed_costs',
          'path': 'fixed.items',
          'where': {'currency': 'JPY'},
          'columns': [
            {'path': 'label', 'label': 'item', 'format': 'text'},
            {'path': 'budget', 'label': 'budget', 'format': 'yen'},
            {'path': 'actual', 'label': 'actual', 'format': 'yen'},
          ],
          'total': {
            'label': 'subtotal',
            'cells': {'budget': 'fixed.total_budget', 'actual': 'fixed.total_actual'},
          },
        },
        {
          'type': 'table',
          'id': 'foreign',
          'path': 'foreign',
          'group': {
            'title': 'currency',
            'total': {
              'label': 'subtotal',
              'cells': {'budget_original': 'budget_original', 'actual_original': 'actual_original'},
            },
          },
          'columns': [
            {'path': 'label', 'label': 'item', 'format': 'text'},
            {'path': 'budget_original', 'label': 'budget', 'format': 'money'},
            {'path': 'actual_original', 'label': 'actual', 'format': 'money'},
          ],
        },
      ],
    },
    {
      'id': 'payment',
      'title': 'page_payment',
      'blocks': [
        {
          'type': 'table',
          'id': 'payment',
          'title': 'by_payment_method',
          'path': 'by_payment_method',
          'labels': 'payment_method',
          'columns': [
            {'path': 'key', 'label': 'payment_method', 'format': 'text'},
            {'path': 'value', 'label': 'amount', 'format': 'yen'},
          ],
          'total': {
            'label': 'total',
            'cells': {'value': 'total'},
          },
        },
      ],
    },
    {
      'id': 'charts',
      'title': 'page_charts',
      'blocks': [
        {'type': 'donut', 'id': 'categories', 'title': 'by_category', 'path': 'by_category', 'value': 'actual', 'outer': 'by_group'},
        {'type': 'bars', 'id': 'payment_bars', 'title': 'by_payment_method', 'path': 'by_payment_method', 'labels': 'payment_method'},
        {'type': 'month_trend', 'id': 'trend', 'title': 'trend', 'path': 'total', 'kinds': ['year', 'year_to_date']},
      ],
    },
  ],
};

final defaultSummarySpec = ViewSpec.fromJson(defaultSummarySpecJson);
