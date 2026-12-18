# View spec (v2)

A screen is described by JSON; the app draws it from one core period document and computes nothing
(layout only; the one exception is the donut legend's percentages, worked out from integer yen for display).
Code: `lib/viewspec/view_spec.dart` (parser, `validateViewSpec`, `summarySpecStore`, `currentSummarySpec`),
default in `lib/viewspec/default_spec.dart`, renderer `lib/screens/summary/blocks.dart`, pages and their
segments in `lib/screens/summary/summary_screen.dart`.
The active spec is saved to `<root>/view-spec.json`; none saved = built-in default. A spec that fails
validation is never installed (`summarySpecStore.setFromJson(json)` returns the error list, empty = installed).

## Format
`{"version":2,"pages":[ page, ... ]}` (1..5 pages). A page: `{"id", "title"?, "blocks":[ block, ... ],
"actions"?}`. `id` is unique and non-empty, `title` is text or a label key (default: the id), `blocks` has
1..30 entries drawn top to bottom, `actions` lists page-level actions drawn under the blocks
(`fixed_costs`: the "Add fixed cost" and "Edit fixed costs" buttons).
The Summary shows a visible segmented control with one segment per page under the period switcher;
swiping between pages is an extra. The selected page id is saved as the pref `summary_page`.

**One kind of content per page (owner rule).** A page may not mix chart blocks (`donut`, `bars`,
`budget_bars`, `month_trend`) with table blocks (`table`, `totals`); the validator refuses such a page.

**Version 1** (`{"version":1,"blocks":[...]}`) still loads, as one page with id `main` and no segments.
It is saved back as version 1.

Every block: `"type"` (required), `"id"` (optional, unique across pages), `"title"` (optional text or label key),
`"kinds"` (optional list of `month|quarter|year_to_date|year`: show only for these periods).
Blocks with no data are skipped; a page with none shows an empty note. Unknown types draw an "unsupported
block" card (the validator reports them).
Label keys usable in `title` / `label`: total, refunds, pending, rows, shop, amount, by_category,
budget_vs_actual, budget, actual, remaining, category, item, payment_method, subtotal, variable_budget,
variable_total, spending_total, fixed_costs, foreign_fixed, by_payment_method, by_source, trend, top_shops,
page_budget, page_fixed, page_payment, page_charts. Any other text is shown as written.
`format`: `yen` (default), `int`, `text`, `money` (the amount in the row's own `currency` with that
currency's minor units, e.g. `USD 1,234.00`; yen when the currency is JPY or absent). Null shows `—`.

## Paths (fields of the period document; the app asks with `with_fixed: true, convert: false`)
- numbers: total, refunds, claim_total, rows, flagged, deleted_duplicates, rejected, budget_total,
  budgeted_actual, pending.rows, pending.amount, budget_all, actual_all, fixed.total_budget, fixed.total_actual,
  variable_budget (= budget_total), variable_actual (posted yen rows not from a fixed item), variable_remaining
- text: kind, start, end
- map id -> number: by_payment_method, by_source
- map id -> {actual,budget,remaining,over}: by_category (every source), variable_by_category (the same
  without fixed rows; lists a category with a budget or such a row), by_group (groups also have `members`)
- list of rows: top_shops (store, amount, rows); fixed.items (id, label, currency, budget, actual,
  budget_original, actual_original, payment_method, account)
- list of groups: foreign (one per currency: currency, items [fixed item rows], budget_original, actual_original)

The yen figures count JPY rows only; a `totals` block adds the line "plus USD 1,234.00, not converted" from
`other_currencies` when there are such rows. No block converts currencies.

## Blocks
- `totals`: `fields`: [{path (number|text), label, format}] -> tiles.
- `donut`: `path` (map of objects, e.g. by_category), `value` (default "actual"), optional `outer`
  (another such map, e.g. by_group) drawn as an outer ring. The legend shows each amount and its share.
- `budget_bars`: `path` (by_category): a bar per entry that has a budget; over-budget entries are marked.
- `bars`: `path` (map id -> number), `labels`: none|category|payment_method|source.
- `month_trend`: `path` (a number path read from each of the year's 12 month documents, e.g. "total").
  The year document has no per-month breakdown, so the Summary screen requests the 12 month documents.
- `table`: numbers right-aligned in tabular figures, labels wrap to two lines, no horizontal scroll.
  - `path`: a list (top_shops, fixed.items), a map (by_category, by_payment_method, by_source, by_group) or
    the list of groups `foreign`.
  - `columns`: [{path, label, format, alert?}]. For a list, `path` is a row field. For a map, `key` is the
    entry's id (shown through `labels`: category|payment_method|source|none), `value` the number of a map of
    numbers, or a field of a map of objects. `alert` names a true/false field of the row (e.g. `over`):
    when true the cell is drawn in the error colour (over budget in red).
  - map entries whose number columns are all null or zero are left out (a category with a budget and no
    spending stays).
  - `where` (lists only): `{field: value}`, keep the rows that match (e.g. `{"currency":"JPY"}`).
  - `total`: `{"label", "cells": {column path: number path of the document}}`, a bold last row.
  - `group` (foreign only): `{"title": group field, "total": {"label", "cells": {column path: group field}}}`:
    one table per group, its rows from the group's `items`, its subtotal from the group.

## Default spec (the owner's 家計簿)
- Budget 予算: `table` variable_by_category (category | budget | actual | remaining, alert `over`, total
  row やりくり費合計 = variable_budget / variable_actual / variable_remaining; a fixed cost counts once, in Fixed) and `totals` 支出計 (budget_all, actual_all) with the not-converted line.
- Fixed 固定費 (actions fixed_costs): `table` fixed.items where currency JPY (item | budget | actual, subtotal
  fixed.total_budget / fixed.total_actual) and `table` foreign grouped by currency (item | budget | actual in
  that currency, `money`, subtotal from the block). No yen column and no rate for foreign items.
- Payment 支払方法: `table` by_payment_method (method | amount, total row = total).
- Charts グラフ: `donut` by_category (outer by_group), `bars` by_payment_method, `month_trend` (year, YTD).

## Example
```json
{"version":2,"pages":[
 {"id":"budget","title":"page_budget","blocks":[
  {"type":"table","path":"variable_by_category","labels":"category","columns":[{"path":"key","label":"category","format":"text"},
   {"path":"budget","label":"budget"},{"path":"actual","label":"actual","alert":"over"}],
   "total":{"label":"variable_total","cells":{"budget":"variable_budget","actual":"variable_actual"}}},
  {"type":"totals","title":"spending_total","fields":[{"path":"budget_all","label":"budget"},{"path":"actual_all","label":"actual"}]}]},
 {"id":"charts","title":"page_charts","blocks":[
  {"type":"donut","path":"by_category","outer":"by_group"},
  {"type":"month_trend","path":"total","kinds":["year"]}]}
]}
```

## Tool summary (for the model)
Edit the Summary screen with one JSON object {"version":2,"pages":[{"id","title","blocks":[...]}]}; a page holds
either charts (donut, bars, budget_bars, month_trend) or tables (table, totals), never both. Each block has a
"type", optional "title" and "kinds", and a "path" naming a field of the period document (total, budget_all,
actual_all, by_category, by_group, by_payment_method, by_source, top_shops, fixed.items, foreign, ...);
totals take "fields":[{path,label,format}], tables take "columns":[{path,label,format,alert}] (map paths use
"key" and "value"), an optional "total":{"label","cells":{column:path}}, "where" and, for foreign, "group";
donut may add "outer":"by_group", bars and tables may add "labels", and format is yen, int, text or money.
The reply lists readable errors if a path or type is wrong; fix them and send again.
