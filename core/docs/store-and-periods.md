# Store, ledger and periods (core slice 4)

Status 2026-12-12. Code: `src/store/`, tests: `tests/store/`, Python differential test:
`bindings/python/tests/test_household_diff.py`. The rules are those of the household fixture contract
`jev/docs/household-year-fixture.md` (the contract wins over this page and over the Python reference).

## Storage
- One SQLite file per household book (SQLite 3.55.0 amalgamation, compiled as C into the core; pins in
  `THIRD_PARTY.md`). No system SQLite, no extension loading.
- `journal_mode=WAL`, `synchronous=FULL` (default; `"normal"` can be passed at open), `foreign_keys=ON`.
  Every C call that changes data is one `BEGIN IMMEDIATE … COMMIT` transaction: a process killed at any
  point leaves the last committed event intact and no partial event (test "crash safety").
  FULL makes a committed event survive power loss too; NORMAL only survives an app crash.
- Schema version = `PRAGMA user_version`. Migrations are forward-only, one transaction each:
  - v1: the household book (tables below);
  - v2 (prepared for v1.1): `intake.image_phash` (perceptual hash of a photo or screenshot) and
    `shop_alias` (romanised ↔ Japanese shop names). Nothing writes them yet.
  - v3: `import_hold`, import lines held until their category / payment-method labels are mapped.
  - v4: user categories and groups, user rules, classification (section "Categories, rules and the
    classifier" below): `category.parent`, `category.deleted_to`, `user_rule`, `receipt_input`, `book_event`.
  - v5 (2026-12-13): `log_row.amount_jpy` nullable: a foreign row posted without a rate keeps only its original
    amount (currencies kept apart). Done in place inside the normal open, in one transaction, with SQLite's
    documented NOT NULL removal (writable_schema + schema_version bump), not a table rebuild. Only the column
    definition changes: every stored value is byte-equal before and after (tested by a full table dump and
    integrity_check). The migration is checked: if the column is still NOT NULL, open fails with
    `migration_failed`.
  - v6 (2026-12-12): `artifact`, `item`, `adjustment` and `log_row.artifact_id` (section "Artifacts and items (schema
    v6, step 1)"). The same transaction builds the artifacts of every existing purchase; this is not an undo step.
  A file newer than the core is refused (`schema_too_new`) on every open, with or without `defer_migration` or
  `schema_target` (pass15g: a deferred open used to open it as this core's schema).

| table | holds |
|---|---|
| `meta` | `book_start`, `active_set` |
| `currency` | code → minor digits (JPY 0, USD 2, …) |
| `category_set`, `category` | sets of categories; stable ids, editable labels, order |
| `payment_method` | user's methods (id, class, label, brand, name, order) |
| `budget` | monthly budget per category with `from_month` (the latest `from` ≤ month is in force); `monthly` NULL (schema v10) = no budget from that month on |
| `fx_rate` | one rate per currency and month, exact decimal text (JPY per unit) |
| `fixed_item`, `fixed_actual` | recurring items (JPY or foreign) and the row posted for each month |
| `intake` | one per event: receipt, manual entry, import file, import line, fixed month. Outcome, `duplicate_of`, decision, purchase total / store key / date for matching, file hash, receipt content key, receipt identity (shop, date-time, total, number: stored for v1.1) |
| `import_file`, `receipt_seen` | file sha256 → first import; receipt content key → first receipt |
| `log_row` | the log: source, purchase date, category (set + id), currency, original amount (minor units), JPY amount, rate, payment method, store + store key, claim, note, status `pending`/`posted`, state `held`/`live`/`discarded`/`deleted`, flag, file hash, created/updated/deleted timestamps (from the caller: the core never reads the clock) |
| `payment_part`, `row_link` | parts of a mixed payment; links `same_purchase`, `refund_of`, `replaces` |
| `artifact`, `item`, `adjustment` | v6: what each purchase came from, its items and adjustments; `log_row.artifact_id` links the rows (section "Artifacts and items") |
| `undo_action`, `undo_log` | the undo journal (below) |

**Undo.** Triggers on every data table write the inverse SQL of each insert, update and delete into
`undo_log`, tagged with the current action. `{"op":"undo"}` runs the newest action's statements in
reverse and drops them: the database returns to exactly the prior state (tested by comparing every
table before and after, for every action type). Deleting a row is a state change, so it is undoable.

## C ABI (`include/chobo.h`)
JSON in, JSON out, `chobo_free` for returned strings, `chobo_last_error()` for failures, as everywhere.
Store handles are separate from `chobo_t`; one thread at a time per handle.

| call | input → output |
|---|---|
| `chobo_store_open(config, &store)` | `{"path", "create"?, "synchronous"?, "pre_migration_backup"?}`; migrates. `pre_migration_backup` = a path: when the book's schema is older than the core's, a consistent copy of the unmigrated file is written there first (as `backup` writes one); nothing is written otherwise. `info.schema_opened_from` = the version found at open (0: created), so `schema_opened_from < schema_version` means this open migrated the book. |
| `chobo_store_close(store)` | |
| `chobo_store_op(store, op)` | `setup` (the fixture's own fields; partial documents update, so it also edits labels, budgets, rates), `info`, `rows`, `outcomes`, `pending_decisions`, `undo`, `undo_list`, `delete_row`, `split_row`, `split_amounts`, `set_status`, `fixed_due`, `export_csv`, `import_held`, `import_resolve`, `import_discard`, `backup`, `restore`; v4: `categories`, `rules`, `budgets`, `classifiers`, `classify`, `propose_rule`; `update_row`, `payment_methods`; `fixed_items`, `fixed_item_delete`; `export_book`; `allocate_receipt`, `apply_batch`, `propose_item_rule`; `default_category_set`, `add_fixed_categories`; `item_suspects`; `find_rows`, `apply_row_edits`; `calculate`, `summary_derive`; v6: `artifacts`, `artifact_check`; v7: `set_item_category`, `move_entries`, `query_entries`, `artifact_photo`, `orphan_photos`, `migrate`, `migration_status`, `fill_sources`; v8: `duplicate_groups`, `duplicates_remove_exact`, `duplicates_resolve`, `remove_rows`; pure `mask_lines` |
| `chobo_ledger_apply(store, event)` | one event in the fixture format → `{event_id, outcome, duplicate_of, lines?, decisions_needed}` |
| `chobo_ledger_decide(store, decision)` | `{"key", "decision": keep | delete (= skip) | replace}` |
| `chobo_ledger_period(store, spec)` | `{"kind", "start", "end", "as_of"?, "with_fixed"?, "convert"?}` → the period document |
| `chobo_store_export_csv(store, opts)` | `{"bom"?=true, "from"?, "to"?}` → CSV text |
| `chobo_store_backup(store, opts)` | `{"path"}` → `{path, schema_version, bytes, pages}` (also `op: "backup"`) |
| `chobo_store_restore(store, opts)` | `{"path"}` → `{path, schema_from, schema_version}` (also `op: "restore"`) |

Python: `chobo_core.store_open(json) -> (status, Store)`; `Store.op / apply / decide / period /
export_csv / backup / restore` return `(status, json_or_None)` like the other calls.

## Categories, rules and the classifier (schema v4)
The contract is `jev/docs/category-rules-contract.md`; the reference `jev/chobo_jev/classifier.py` and
`jev/chobo_jev/sim/household_ledger.py`. Code: `src/store/classifier.{h,cpp}` (engine),
`src/store/categories.cpp` (tree, rule events, apply to past, propose_rule).

**Classifiers are data.** `data/classifiers/<name>.json` (format `chobo-classifier-v1`) are copied from
`jev/chobo_jev/data/classifier-*.json` by `tools/spec/extract_classifier_spec.py` (which adds a `source`
{file, sha256} key) and embedded; a generated registry lists them, so several classifiers sit side by side and
the spec hash covers them. The engine contains no category, shop-type or item-type id. Lexicon patterns run
on pyre with re.ASCII semantics (`\b` / `\B` are only accepted in that mode).

**Turning it on.** `setup {"classifier": "household"}` (fixture v2: the top-level `classifier`). A book
without a classifier behaves exactly as before (no `classification`, no `by_group`): all v1 output is
byte-identical. `setup` also takes `user_rules` and an optional `parent` per category (any depth; a cycle or
an unknown parent is refused).

**Tree.** Categories keep their position (`ord`); `book()` returns them in pre-order, which is the order of
`by_category`, `by_group`, the dominant tie-break and `categories`. A deleted category stays as a row with
`deleted_to` (the alias), so ids are never reused and later rows with a deleted id are filed under the target
(`finish_row` resolves every row, from any source).

**Events** (`chobo_ledger_apply`, ids share the event-id namespace; each is one undo step):

| event | outcome |
|---|---|
| `category` add `{id, label, parent}` / rename `{id, label}` / move `{id, parent}` | `{outcome: applied}` |
| `category` delete `{id, reassign_to}` | `{outcome: applied, rows_changed, rules_retargeted, reparented}`. Items, adjustments and `main_category` that name the deleted id get `reassign_to`; an artifact whose allocation that would move (its main_category steered the remainder and becomes one of its item categories) keeps the part the remainder was on as main_category (pass15b): rows, `artifact_check` and period totals unchanged |
| `rule` add `{rule}` / remove `{rule_id}` | `{outcome: applied}` (remove: `active` false, `removed` = received date) |
| `rule` apply_to_past `{rule_id, user_decision?}` | `{outcome: applied \| declined, would_change}`; without `user_decision`: `needs_confirmation` + `decisions_needed`, answered with `chobo_ledger_decide {key, decision: accept \| decline}` (only the listed rows that still have their `from` category change) |

A receipt event gets `classification` (the full result record of the contract §5) computed at arrival
with the rules, tree, aliases and shop memory of that moment; its classifier input is kept in
`receipt_input` (apply-to-past re-classifies it). The input is the fixture's `receipt.truth` (as the
reference's `receipt_input`), or an app-supplied `receipt.classify` `{store, date, total, items, discount}`;
without either, the rows' store / date and their JPY sum with no items (one virtual item).
`outcomes` lists category/rule events and each receipt's compact classification in arrival order.
Rule records are stored as given, key order kept (the call's JSON text is read again as ordered JSON).

**Ops.** `categories` → `{category_set, classifier, categories: [{id, label, parent}] (pre-order), groups,
deleted: [{id, label, reassigned_to}]}`; `rules`; `budgets` (final, in setup order); `classifiers`;
`classify {receipt, memory?}` (the full record; `memory: false` = as apply-to-past);
`propose_rule {args, created?, rule_id?, origin?}`: validates the arguments of the chat tool
`propose_category_rule` (enums from the classifier's lexicons, category exists, at least one condition,
amount_min ≤ amount_max, `shop` → store key, `valid_from` → `scope.from`), renders a Japanese explanation from
the record (e.g. `品目「お酒」 → 趣味娯楽（今後）`), proposes an id for a missing category (`user_<n>`,
`needs_category`) and a rule id (`u<n>`), and returns the would_change list as if the rule existed. It writes
nothing; the app sends the category `add` (if needed), the rule `add` and `apply_to_past` after the user
confirms. `op: remove` returns the ids of the active rules with exactly those conditions.

**Periods.** Books with a classifier add `by_group` (after `rejected`) and `yoy.by_group`; every figure uses
the final tree.

**Tests.** `household_fixtures_v2` (ctest) replays `jev/tests/fixtures/household-tiny-v2.json` and
`<fixtures dir>/household-fixtures-v2/*.json` (classification of every receipt, every category/rule outcome,
apply-to-past through `decide`, ledger, periods byte-for-byte, end state); `bindings/python/tests/
test_classifier_diff.py` is the random differential test against the reference (random trees, rules, deletes,
apply-to-past, and the full `classify` record of random receipts).

### Contract 1.1 (2026-12-12; jev/docs/category-rules-contract.md §11)
- Setup checks every initial `category_set` id against `^[a-z0-9_]+$`, the same check as a category add.
- A budget's category must exist when the budget is set (§6.4). The fixture runner no longer defers budgets
  for categories added later.
- `ask` info: a shop subtype without its own `ask` uses its parent entry's.
- Apply to past: a receipt with no stored classifier input (from before schema v4) is classified from its
  row: store, date, total = the row's amount, no items, no lines, no discount. So receipt-level rules can
  change it and item-level rules cannot. (Before 1.1 it was skipped.)

## Row edits, payment methods, rows window (2026-12-12)
- `{"op":"update_row", "row_id", "date"?, "category"?, "amount_jpy"?, "payment_method"?, "store"?, "note"?,
  "claim"?, "at", "event_id"?}` → `{event_id, row_id, outcome: "applied", fields}`. One undo step; recorded
  as a book event (source `edit`, default id `edit-<row_id>-<n>`, listed by `outcomes` as
  `{outcome: applied}`), so periods recompute and undo restores the previous values. Single-payment JPY rows
  only: a foreign-currency or mixed-payment row is refused with code `unsupported`. A category goes
  through the alias map and must be live; the payment method must be a defined one (not `mixed`); a store
  edit also changes the row's store key (shop totals, shop memory). The row keeps its id, purchase, source,
  event, links and file; the purchase's duplicate identity (intake: store key, total and date at arrival)
  does not change, so later duplicate checks see the purchase as it arrived. Reference: `source: "edit"`
  `{row_id, fields}` in `household_ledger.replay` (`_edit_event`).
- `info` has `payment_methods: [{id, label, class, brand?, name?}]` in list order; also `{"op":"payment_methods"}`.
- `rows` takes an optional `{start, end}` purchase-date window (inclusive, ISO dates, validated as in
  periods) and gives `file_sha256` (the source file or image, or null) next to `event_id` on every row.
  `file_sha256` is not part of the fixture's ledger; the comparisons drop it.

## Budgets: "no budget from that month on" (pass15f, schema v10)

Owner ruling. A setup budget record may have `monthly: null`: the category has no budget from that month until a
later record for it (a number sets a budget again, a later null clears it again).
- **Op:** `{"op":"setup","budgets":[{"category","from":"YYYY-MM","monthly": int >= 0 | null}]}` (partial setup, one
  undo step, exact undo). A record for the same category and month replaces the earlier one (a number by null and
  null by a number). `monthly` must be present: a missing key, a negative number or a non-integer is refused.
  `{"op":"budgets"}` lists the null records as `"monthly": null`, in setup order. No reorder op.
- **Storage:** schema v10 drops NOT NULL from `budget.monthly` and widens its CHECK to `monthly IS NULL OR
  monthly >= 0` in place (stored rows stay valid; the same procedure as v5 / v7; no data step). A book opened with
  `defer_migration` below v10 refuses a null record with code `unsupported` "a budget with monthly null needs
  schema 10 (run the migration)", before anything is written.
- **Periods:** a category's budget over a window is the sum, over the window's budget months, of the record in force
  in each month; a month whose record in force is null adds nothing, the same as a month before the first record.
  When no month of the window has a budget the category's `budget` is **null, not 0**; `remaining` is null and
  `over` is false. Such a category is listed in `by_category` (and `variable_by_category`) only when it has rows,
  and is left out of `budget_total`, `budgeted_actual`, `over`, `over_categories`, `variable_budget`,
  `variable_remaining`, `budget_all` and the `by_group` budgets. A window that mixes months (a year with
  Jan-Feb budgeted, Mar-Apr cleared, a budget again from May) sums only the budgeted months, as it always did for the
  months before a category's first record. `summary_derive` reads only an integer `budget_yen` (the app passes
  `budget_total` when it is > 0), so a cleared category never gives a budget left or a used percentage.
- **Export → import:** budgets travel in the app's `book-settings.json` as the `budgets` op lists them; the import
  is the app's one partial `setup`, so a null record comes back as null (round trip tested in the combined fuzz and
  the unit test). The CSV and `rows.json` carry no budgets, so `rows.json` readers (v1 and v2) are not affected.
- **An older importer** (a pass15e or earlier core) given `"monthly": null` **refuses**: `setup` reads `monthly`
  as a required integer (`'monthly' must be an integer`, code `invalid_input`) and the whole `setup` call is one
  transaction, so nothing of it is written and no budget of 0 is invented. An older core cannot open a v10 book
  (`schema_too_new`). The Python reference (jev) already read a null `monthly` as no budget.
- Tests: "pass15f: a budget record with monthly null is no budget from that month on (set, clear, re-set)" (month,
  quarter and year; per category and totals; the budgets op; round trip into a fresh book; replace number ↔ null;
  refusals; exact undo), "pass15f: schema 10 widens budget.monthly; a deferred v9 book refuses…", jev
  `test_household_budget_null_is_no_budget`, the household diff and the classifier diff (fixtures with null records,
  own generator), the combined fuzz (budget set / clear op: undo exact, each month's budgets against an
  independent reading of the listed records, and the round trip through the budgets op).

## Fixed costs, budgets and rates for the summary tables (2026-12-13)
The owner's monthly sheet (家計簿) has variable budgets per category, fixed costs per item, a block per foreign
currency and a 支出計 line. All of its arithmetic is here, in integer yen or in integer minor units of the
foreign currency. Reference: `jev/chobo_jev/sim/household_ledger.py` (`summarize(..., with_fixed, convert)`,
`fixed_blocks`). Differential test: `bindings/python/tests/test_household_diff.py`, which compares every period
four ways: the contract's document, currencies apart, with fixed blocks, and with fixed blocks converted.

**Currencies are kept apart (owner ruling, 2026-12-13): "keep currencies separate for now".**
- *Rows.* A foreign row (receipt, manual or fixed) posted in a month that has a rate is stored as before: original
  amount, rate and yen amount. Posted in a month without a rate, it is kept in its own currency: `amount_jpy` and
  `fx_rate` are null (schema v5 makes `log_row.amount_jpy` nullable). No yen amount is ever made up. Such a row:
  - cannot be given an `amount_jpy` or `fx_rate`, nor a mixed payment;
  - is not matched as a duplicate (it has no yen total);
  - appears in `rows` with `amount_jpy: null`;
  - is exported to CSV with the amount cell `9.99 USD`, and imported from it as the same row in USD with no
    yen amount (see "CSV").
  A rate entered later converts budgets only: rows keep what they had when they were posted.
- *Periods: spec `"convert"`, default false.* By default the yen figures count JPY rows only: `total`, `refunds`,
  `claim_total`, `pending`, `by_category`, `budgeted_actual`, `by_payment_method`, `by_source`, `top_shops`,
  `rows` and `yoy`. Foreign rows are outside them and are listed in
  `"other_currencies": [{"currency", "rows", "actual_original", "budget_original"?}]` (currency-code order;
  posted rows only; `budget_original` only with `with_fixed`). The key is always present in this mode, even as
  `[]`. With `"convert": true` (the conversion path, kept but opt-in), foreign rows that have a yen amount count
  in the yen figures as before. This is the contract's document, and the fixture runner and the differential test
  request it. Rows without a yen amount are still outside and listed in `other_currencies`, which appears in this
  mode only when it is non-empty, so contract documents stay byte-identical.

**Fixed-cost blocks: spec `"with_fixed": true`.** Four keys come after `other_currencies` and before `yoy`:
```
"fixed": {"items": [ITEM, …], "total_budget": int, "total_actual": int},     // yen only
"foreign": [{"currency": "USD", "items": [ITEM, …], "budget_original": num, "actual_original": num,
             // only with convert:  "subtotal_jpy": int, "subtotal_actual": int, "missing_rates": ["2027-03"]
            }, …],
"budget_all": int,      // budget_total + fixed.total_budget   (支出計 予算, yen only)
"actual_all": int,      // = total   (支出計 実績, yen only; fixed rows are log rows and count once)
"variable_budget": int,     // = budget_total (やりくり費合計 予算)
"variable_actual": int,     // posted yen rows whose source is not "fixed" (やりくり費合計 実績)
"variable_remaining": int,  // variable_budget - variable_actual
"variable_by_category": {cat: {"actual", "budget", "remaining", "over"}}   // the Budget table: by_category without fixed rows
ITEM = {"id", "label", "currency", "budget": int | null, "actual": int | null,
        "budget_original": num, "actual_original": num,     // foreign items only, in the item's currency
        "rate": num | null,                                  // foreign items, only with convert (may be absent)
        "payment_method": id, "account": label | null}
```
Rules (each one is a decision):
- **Which items:** every fixed item active in at least one budget month of the window (from ≤ month ≤ to), plus
  any item with a posted row in the window. Items are listed in setup order. `fixed.items` holds all items;
  `foreign` repeats the non-JPY items, one block per currency in the order of its first item: this is the
  sheet's USD block.
- **Budget months:** the same months as category budgets: every month of `[start, min(end, as_of)]` that has
  started and is not before the book's first month counts in full. A quarter, a YTD or a year sums its months
  like for like.
- **JPY item:** budget = amount × active months; actual = its posted live rows dated in the window. Not posted
  gives 0.
- **Foreign item, default:** `budget_original` = amount × active months and `actual_original` = its rows'
  original amounts, both in its currency. `budget` and `actual` are null: never a converted value. The block's
  `budget_original` / `actual_original` are the per-currency subtotals. The item's budget is outside the yen
  totals and is counted in `other_currencies[].budget_original`.
- **Foreign item, convert:** `budget` converts each month at that month's rate (half-up per month, as for rows).
  A month without a rate makes it null, gives `"rate": null`, goes into `missing_rates`, and leaves the item out
  of `subtotal_jpy` and `fixed.total_budget` (and in `other_currencies`). `rate` is the common rate of the
  active months: null when one is missing, absent when they differ. `actual` = its rows that have a yen amount.
- **The variable-budget table (やりくり費, 2026-12-12).** Use `variable_by_category` and `variable_*`, not
  `by_category` and `total`, for the Budget page:
  - `variable_by_category` has the same shape and category order as `by_category`. It counts only the posted yen
    rows whose `source` is not `"fixed"`, so a fixed cost is counted once, in the Fixed table. It lists a category
    when it has a budget or such a row.
  - `variable_actual` is the sum of those rows, over every category, including those without a budget.
  - `variable_budget` = `budget_total`.
  - `variable_remaining` = `variable_budget` − `variable_actual`. It can be negative.
  - Reconciliation: `actual_all` = `total` = `variable_actual` + the yen amounts of the posted fixed rows.
    `fixed.total_actual` equals that last part when every fixed item is JPY; with convert, add the foreign
    blocks' `subtotal_actual`.
- **What the totals mean (unchanged):**
  - `total` = every posted yen row in the window, of every source, fixed rows included.
  - `actual_all` = `total`.
  - `budget_total` = the category budgets.
  - `budgeted_actual` = the actual of the categories that have a budget, all sources.
  - `budget_all` = `budget_total` + `fixed.total_budget`.
  - `by_category` = all sources; it is right for the pie chart.
- **`account`:** the label of the item's payment method. Bank accounts and cards are payment methods (the
  sheet's bracketed account), so there is no separate field.
- **`budget_all` / `actual_all`:** yen only. Fixed rows are log rows in their item's category, so `actual_all` =
  `total` (adding the fixed actuals again would count them twice). If a fixed item's category also has a category
  budget, `budget_all` budgets it twice. The app should keep fixed items in categories of their own (光熱費,
  住居費, …) without a category budget.

**Ops** (`chobo_store_op`; each change is one undo step; no new exports):

| need | op |
|---|---|
| list fixed items | `{"op":"fixed_items"}` → `{"fixed_items": [{id, label, category, payment_method, account, day, currency, amount (JPY) \| amount_foreign, from, to}], "next_id": "fixed-<n>"}`: the shape `setup` takes, so an edit can send an entry back |
| add / edit a fixed item | existing `setup` with a partial document: `{"op":"setup","at"?,"fixed_items":[{id, label, category, payment_method, day, currency?="JPY", amount (JPY) \| amount_foreign (other), from, to?}]}`. The id decides add or edit (`next_id` proposes a free one). An edit replaces every field and changes every month's budget; to change an amount from a month on, end the item (`to`) and add a new one from the next month. Checks: category in the set, payment method defined, day 1..31, to ≥ from, currency known. Posted rows keep their amounts. |
| delete a fixed item | `{"op":"fixed_item_delete","id","at"?}` → `{"id","outcome":"deleted"}`. Refused with `in_use` while the item has a live row (end it with `to`, or delete its rows first). Unknown id: `not_found`. |
| set a month's rate | existing `setup`: `{"op":"setup","fx_rates":{"USD":{"2027-03":149.25}}}` (insert or replace; JPY per unit, exact decimal). Rows already posted keep their stored rate. |
| set a category budget | existing `setup`: `{"op":"setup","budgets":[{"category","monthly","from"}]}` (`from` = YYYY-MM; the latest `from` ≤ month is in force; insert or replace for that month). Refused with code `fixed_category` for a fixed-cost category. |
| list category budgets | `{"op":"budgets"}` → `{"budgets": [{"category": id, "monthly": int, "from": "YYYY-MM"}]}`: every budget record of the active set, in the order it was first set (setup order). There is one record per category and `from` month: the amount in force for a month M is the record with the latest `from` ≤ M. A category without a record has no budget (`budget: null` in periods), which is not the same as a budget of 0. Records are never deleted; to stop a budget, set 0 from a month. |
| post a fixed month | existing event `{"event_id","received","source":"fixed","fixed_item","month"}`; `fixed_due {month}` lists what is due. A foreign item in a month without a rate posts in its own currency (no yen amount). |

`setup` returns `info`. Undo of any of these is `{"op":"undo"}`. Tests: `tests/store/test_store.cpp`
"fixed costs in periods…" covers:
- a persona month with rent and a USD item, both default and convert;
- a fixed row and a receipt row posted in USD without a rate (null yen amount, CSV cell, outside the yen
  figures);
- USD and EUR blocks without a rate, and a rate entered later;
- a quarter with differing rates;
- an item starting and ending mid-year;
- list, edit, delete and refusals;
- rate and budget changes, and undo of each to the exact prior state.
"migrations…" opens v1 to v4 books in this core (schema 6).

## Fixed-cost categories in the default set (2026-12-12)
The default household set is now in the core as `{"op":"default_category_set"}` → `{"id":"household-v1",
"categories":[{id, label, parent}]}`. It has 19 entries:
- the 13 variable categories of the owner's sheet (food 食費 … children 子供);
- the group `fixed_costs` 固定費, with five children taken from the sheet's 固定費 block:

| id | label | the sheet's items |
|---|---|---|
| `housing` | 住居費 | loan, rent |
| `utilities` | 光熱費 | electricity, water, gas (the sheet's 光熱費 tab) |
| `communication` | 通信費 | internet, phone |
| `insurance` | 保険 | fire insurance, health insurance |
| `taxes_pension` | 税金・年金 | property tax, resident tax, pension |

A new book passes this list to `setup` as its `category_set`.

**Fixed-cost category.** A category is fixed-cost if it is `fixed_costs` or anywhere under it (`categories[]` carries
`"fixed": true` on it, and no key otherwise; moving a category in or out of the group changes it).
- It takes no category budget (decision 10): a `setup` budget on it is refused with code `fixed_category`. Its
  budget is its fixed items' budget.
- The built-in receipt classifier never proposes it, because its rules name only the variable categories. The app
  should leave fixed-cost categories out of the receipt and item correction pickers (`fixed: true`). A user rule
  may still name one on purpose.

**Existing books.** `{"op":"add_fixed_categories","at"?}` → `{"added":[ids],"skipped":[ids],"undo":bool}`.
- It adds each of the six ids that the book does not have, at the end of the tree, as one undo step.
- An id the book already has is skipped and left exactly as it is, whether live or deleted (ids are never reused).
- A child goes under `fixed_costs` only if that group is live; otherwise it is added at top level.
- Nothing else changes: no label, order, parent, budget or row of an existing category.
- Running it again adds nothing (`undo: false`).
- It needs a schema-4 book with a category set.

A book created before this keeps its categories and has no fixed-cost group until the app calls the op. Call it once
after opening, like the classifier setup.
- A book with the app's old default 13 categories gets the group and its five children.
- If the book already has an `insurance` category (as in the test), that category stays as it is: top level, not
  fixed, with its label. The other five are added.
- Existing budgets are not touched, even on a category the user later moves into the group. Such a budget still
  counts in periods; the refusal applies only to new budgets.

Python reference: `household_ledger.FIXED_GROUP`, `DEFAULT_FIXED`, `fixed_category`, `check_budgets`. In half
of the differential test's ledgers, the fixed-cost group is in the set and a fixed item is in `insurance`.
Test: "fixed-cost categories…".

## Find and edit from chat (ops `find_rows`, `apply_row_edits`, 2026-12-12)
The chat model may only *propose* a change; the app shows a confirm card per proposal and applies what the user
confirmed. Chat tools (template candidate `data/llm/household_chat_findedit.json`, docs/llm-runtime.md):
`find_rows {date_from?, date_to?, shop?, category?, amount?, text?, limit?}` and `propose_row_edit {ref, action:
edit | delete, date?, amount?, category?, store?, payment_method?, note?}` (one row per call).
- `{"op":"find_rows", date_from?, date_to?, shop?, category?, amount?, text?, limit? (default 10, at most 20),
  ref_start? (default 1)}` → `{rows: [{ref, date, shop, amount, category, payment_method, note?}], total_matches,
  truncated, shop_ignored, refs: {ref: row_id}}`. Live rows, newest first. Read-only.
  - `shop`: the row's store key (NFKC, no spaces, casefold) contains the shop's key, or the shop is (part of) an
    alias of the row's store. When the shop matches nothing but another filter was given, the search runs
    without the shop and `shop_ignored` is true (a shop the user wrote in another script: "Sakura Mart" for
    サクラマート). `text`: in the store or the note.
  - The app sends `{rows, total_matches, truncated, shop_ignored}` as the tool result and keeps `refs` for the
    conversation; a second search passes `ref_start` past the refs already given, so refs never repeat.
- `{"op":"apply_row_edits", "edits": [{row_id, action: "edit" | "delete", date?, amount?, category?, store?,
  payment_method?, note?}], "at"}` → `{applied, edits: [{row_id, action, result}], undo: true}`: the proposals the
  user confirmed (the app maps ref → row_id). All or nothing, **one undo step**; each edit is `update_row`
  (`amount` = `amount_jpy`) or `delete_row`, so the same validation applies. Only the fields given change.
  - **Bulk limit: at most 3 rows per call** (code `too_many_rows`). A whole month or every row of a category is
    never changed from chat; the model states the count from `find_rows` and points to the record screen.
  - A delete takes no fields; an edit needs at least one; a row may appear once.

## Chat arithmetic (pure ops `calculate`, `summary_derive`, 2026-12-12)
The chat model must not compute in prose. Two pure ops (no book; no new export):
- `{"op":"calculate","expression"}` answers the chat tool `calculate {expression}` →
  `{"value", "formatted", "exact"}` or `{"error": {"code", "message"}}` (a normal result: the app passes it to the
  model, which can read it). The expression is NFKC-normalised, at most 200 characters:
  - numbers (digits and one `.`, no thousands separators: "1,200" is refused with a message saying so), `+ - * /`
    (also `× ÷`), parentheses (nesting ≤ 30), postfix `%` (`20%` = 0.2), `round(x)` / `round(x, d)` (d 0–6,
    half-up = away from zero at .5), `floor`, `ceil`, `min`, `max`, `sum`, `avg` (1–50 values). Nothing else: no
    names, no code.
  - Exact rationals (128-bit, |numerator|, denominator ≤ 10^30). `value` is exact when it has ≤ 6 decimals,
    else rounded half-up to 6 decimals with `exact: false`; an integer value is a JSON integer. `formatted` has
    thousands commas ("7,926.666667"). Yen are never rounded implicitly: the model writes `round(…)`.
  - Errors: `syntax`, `division_by_zero`, `overflow`, `too_long`.
- `{"op":"summary_derive","result": the app's get_period_summary result, "period_kind"?: "month" | "year",
  "period_end"?, "previous_total_yen"?}` → the same result plus: `days_in_period` (the whole calendar month or year;
  `period_end` overrides; a window that is neither: its own length), `days_elapsed` (from..to), `days_left`,
  `per_day_average_yen` (total / days elapsed, half-up), and with `budget_yen`: `budget_left_yen`,
  `budget_used_pct` (a string "79.3%": one decimal, half-up; percentages are strings so the model does not read 34.1 as yen), `budget_left_per_day_yen` (left / days left, rounded **down**: never
  more than the budget allows; 0 when nothing is left); with `by_category_yen`: `share_pct_by_category` (one
  decimal); with `previous_total_yen`: `difference_yen`, `difference_pct`. Keys of `result` come back sorted.

## Questionable items on the review screen (op `item_suspects`, 2026-12-12)
This op is pure: it needs no book, works like `allocate_receipt`, and adds no export. It marks the items of a model
answer that look wrong, shows where each one was read on the photo, and proposes removals that make the items sum to
a printed figure. The core never applies a removal.
- Code: `src/store/item_suspects.cpp`. Reference: `eval/chobo_eval/item_suspects.py`, which imports the
  qty-markers rules. Differential test: `bindings/python/tests/test_item_suspects_diff.py` (3000 random receipts,
  the fixtures, and 1358 stored answers: 0 differences). Measurement: `eval/experiments/item-suspects`.
- Call: `{"op":"item_suspects","receipt": answer, "lines": OCR lines (str | [str | {text, box?, row?}]),
  "alt_ocr"?: {"engine","lines"}}`.
- Result:
  ```
  {"sum": int, "targets": [{"check", "amount"}], "sum_holds": bool,
   "items": [{"index", "amount", "source": {"amount": [line…] | null, "name": [line…] | null},
              "suspect": bool, "reasons": [...]}],
   "proposals": [{"remove": [index…], "sum", "holds": check, "all_suspect": bool}],
   "remove_marked": {"remove", "sum", "holds"} | null,
   "checked": {...}}          (pass15f, below)
  ```
  Each item also has `reader` and `confirmed` (pass15f, below).
  - `source` gives line indexes into `lines`, best first. The app draws the line's `box` on the photo.
    - `amount`: lines with a price token equal to the amount, nearest to the name's line first. If there are
      none, lines where the number appears at all. Null when the amount is printed nowhere.
    - `name`: lines containing the name (a whole-line match first), else lines contained in the name.
  - `targets`: what the items may sum to. A = the adjustment amounts, S = the two subtotals, T = the two taxes:
    `subtotal` S+A, `subtotal_plus_tax` S+T+A, `subtotal_minus_tax` S−T+A, `total` total+A,
    `total_minus_tax` total−T+A. Only positive values are kept; when two are equal, the first name wins.
- Reasons, in this fixed order. An amount of 0 or a non-integer amount gets only `summary_line`.
  - `qty_token`: the amount equals a standalone quantity-shaped token (`1コ`, `1]`, `12`, `(1)`), and no
    price-formatted token (¥, comma, 円) has that value.
  - `alt_reads_quantity` / `alt_reads_differently`: in the amount's box, the second engine reads a quantity mark
    or other digits.
  - `no_price_format`: an amount under 100 printed without ¥, comma or 円, while two or more other items are.
  - `amount_reused`: one printed number is used as the amount of more items than it is printed. Example: a set
    price given to each component line. An item whose name is on the amount's printed row keeps it.
  - `amount_not_printed`: the amount is on no line.
  - `summary_line`: the name is a subtotal, total, tax, discount, points or tender line.
  - `removal_fixes_sum`: the item is in a smallest removal that makes the sum hold. This is arithmetic only, so it
    alone does not make the item `suspect`.
- `proposals`: only when the sum does not hold.
  - Removals of 1 to 3 items: over every item when there are at most 25, else over the suspect items only.
  - Only the smallest size is listed, at most 5. They are ordered by more suspects, then fewer anchored items
    (name and amount on one row), then indexes.
  - `remove_marked`: removing every suspect item, offered only if that makes the sum a target.
- **Checked facts (pass15f).** The review screen's "Checked" block shows what was verified, not only what looks
  wrong. These are facts only: nothing is guessed, and the op still changes nothing.
  - Where the second reader comes from: the caller passes it. The core never runs a second OCR engine itself.
    - Here: `alt_ocr: {engine, lines}` in this op.
    - In `chobo_extract`: the same `alt_ocr` in opts, used by the date guard (`engines_disagree`).
    - The answer and the receipt check (`chobo_check`) never carry it. So the app must pass the same `alt_ocr` to
      `item_suspects` that it passed to `chobo_extract`.
    - No second reader unless `alt_ocr.lines` is a list with at least one non-blank text (pass15g, round 7): a
      missing or null `alt_ocr`, lines that are not a list (a string, an object, a number), an empty list, or texts
      that are all empty or blank all mean `second_reader: false`. A malformed `alt_ocr` is not refused; it is no
      reader. The reference's `norm_lines` now treats anything but a string or a list as no lines, as the core did.
  - `items[i].reader`: what the second reader saw on the item's amount.
    - `agree`: it reads the same digits in the amount's box. The box is matched as for `alt_reads_*`: best IoU ≥ 0.3,
      each centre inside the other box. The digits compared are those of the first reader's whole line.
    - `differ`: it reads other digits there, or a quantity mark (the same cases as `alt_reads_quantity` and
      `alt_reads_differently`).
    - `not_checked`: everything else. That is: no second reader; an amount that is not an integer above 0; an
      amount printed nowhere; an amount line without a box; no second-reader box at that place; no digits on one
      side.
    - **`agree` is never reported when the second reader did not run.**
  - `items[i].confirmed`: true when all of these hold:
    - the amount is an integer above 0;
    - the item is anchored: its first name line and its nearest amount line are the same line, have the same
      `row`, or have vertically overlapping boxes (the centre of the amount's line is inside the name line's box);
    - the item is not `suspect`.
    So `confirmed` implies not suspect. `removal_fixes_sum` alone does not stop an item from being confirmed,
    because it does not make it suspect.
  - `checked`:
    ```
    {"second_reader": bool,
     "dates": [{"date": ISO, "lines": [line…]}],   every distinct full date printed, in order of first appearance
     "date_count": int,                             also when the date is fine (2+ = say which one was taken)
     "date":  {"value": ISO | null, "lines": [line…], "reader": agree|differ|not_checked},
     "total": {"value": int | null, "lines": [line…], "reader": agree|differ|not_checked},
     "shop":  {"value": str | null, "lines": [line…]},
     "items": {"agree": n, "differ": n, "not_checked": n},   sum = number of items
     "confirmed": n}
    ```
    - `dates`: `find_date_candidates` (not annotated) over the line texts, keeping those with an ISO date. This
      includes expiry or campaign dates; the screen shows them as "also printed".
    - `date.value`: the answer's `date_iso`, else its `date` when ISO, else `parse_date_text(date_text)`.
      - `date.lines`: the lines holding a candidate equal to it. Empty means the date is not printed as read.
      - `date.reader`: `agree` when the second reader's lines hold that date; `differ` when they hold only other
        full dates; else `not_checked`.
    - `total.lines`: the lines with a price token equal to the total, else any number equal to it (the same rule
      as an item's amount source). `total.reader` uses the item rule on the first total line.
    - `shop.lines`: the lines whose text (NFKC, no spaces) contains the merchant.
  - Matched fields with line references: the `values_printed` / `values_on_lines` checks stay booleans; the
    references are `checked.total.lines`, `checked.date.lines` and `checked.shop.lines`. A field "matched" means
    its list is not empty. The receipt check result is unchanged (no ABI change).
  - Tests: `test_item_suspects_diff.py`.
    - Core == reference on 3000 random receipts (now with dates, merchants, second readers that change a date or
      are empty), the fixtures and the 1358 stored answers.
    - Invariants on every case: confirmed ⇒ not suspect; agree + differ + not_checked == item count; no agree,
      differ or checked date/total without a second reader.
    - The invented layouts: no second reader; the same lines as the second reader (date agrees, no item
      differs); changed digits (only items whose amount line kept its digits still agree; the date differs).
    - A hand-made receipt with exact values.
- Measured on stored answers (no model): 8 OCR-variant runs, 5 scorecard runs and the 60 layout fixtures.
  - Correct receipts (checks pass, all fields right): 0 suspect items out of 2026, on 705 receipts.
  - Receipts failing `items_sum_to_subtotals`: 221 suspect items on 84 of 741 receipts.
  - `remove_marked` on real receipts: 8 offered; 6 were true fixes, 1 neutral and 1 dangerous (three identical
    real items whose price the OCR read fewer times). On the layout fixtures: 24 of 24 true fixes.
  - Proposals that are plain arithmetic (not all suspect) are dangerous more often than right: on real data the
    top proposal was a true fix 20 times and dangerous 47 times. The app should show them only as "these would
    make it add up", never preselected.

## Review flow: receipts split by item category, batch approve, rule from an item (2026-12-12)
The owner's review screen saves nothing automatically. It shows a review list with bulk "Approve green" and
"Approve all". Inside a receipt each item has its own category, and items of different categories become an
explicit split, shown before saving. Reference: `jev/chobo_jev/sim/household_ledger.py` (`allocate_receipt`,
`split_receipt_rows`). Tests:
- `bindings/python/tests/test_allocate_diff.py`: 3000 random receipts, core vs reference, 0 differences;
- `test_household_diff.py`: receipts with item categories in every random ledger, 0 differences;
- `tests/store/test_store.cpp` "review flow…".

**Receipt event with item categories.** The usual receipt event, plus:
```
"item_categories": [{"index": 0, "category": "hobbies"}, …]     // items not listed keep the row's category
"receipt": {"ocr_lines": […], "classify": {"store", "total", "items": [{"name","amount","tax_rate"}],
            "adjustments"?: [{"label","amount","tax_rate": 8|10|null, "item"?: index}], "tax_8"?, "tax_10"?}}
"rows": [ ONE row: the receipt total, its category (the receipt's own), payment method, store, date ]
```
- `index` is the 0-based position in `receipt.classify.items`. The items, adjustments and taxes are those of
  the extraction (receipt schema v3). `adjustments[].item` attaches a discount to its item.
- The single row must be JPY with one payment method; otherwise the code is `unsupported`.
- The core computes the parts and posts them in **one event, one undo step**:
  - rows `<row_id>-c1…cn`, in the order of each category's first item;
  - the same `purchase_id`, with `same_purchase` links among them;
  - the purchase total is unchanged, so duplicate protection sees the receipt as before.
- If only one category results, the single row is kept and takes that category.
- The result gains `"allocation"` (below) and `"rows": [{row_id, category, amount_jpy}]`.
- **Preview:** the same event with `"options":{"dry_run":true}` returns
  `{"dry_run":true,"event_id","allocation","rows"}` and writes nothing.
- **Pure op:** `{"op":"allocate_receipt","total","default_category","items","adjustments"?,"tax_8"?,"tax_10"?,
  "item_categories"?}` returns the allocation alone, without a book.

**The allocation rule** (integer yen; every split is `split_amounts`' rule: half-up per part, remainder to the
largest part, the first on a tie):
0. **Items without a tax rate** (`tax_rate` absent or null, 2026-12-12: the model did not read it). The user never
   has to type a rate to give an item its own category.
   - The receipt's rates are the rates of its items plus each rate with a printed tax (`tax_8` / `tax_10` > 0).
   - If there is exactly one such rate, the item takes it. It is reported in `rate_assumed: [{index, tax_rate}]`
     and is from then on treated like the item had that rate.
   - Otherwise (both rates, or none known) the item goes into a third group, "rate unknown", reported in
     `rate_unknown: [index…]`. This group is counted by amount only: in inclusive mode it takes its net amount.
   - In exclusive mode, the group takes the printed taxes' share of its amount:
     `u` = split(`tax_8` + `tax_10`) over [8 %+10 % net, unknown net]. The two rates give `u` up in proportion
     to their printed taxes. Example: 1000 at 8 %, 1000 at 10 %, 1000 unknown, taxes 80 + 100: `u` = 60, so
     8 % gives up 27 and 10 % gives up 33. The parts are 1053 / 1067 / 1060.
   - Point use (step 4) is spread over all three groups. A receipt discount at a rate stays with that rate's
     items.
   - Both keys appear only when non-empty, so allocations without rate-less items are unchanged. The preview
     can say "tax rate assumed" or "tax rate not read" for these items.
1. **Item discounts** (`adjustments` with `item`) come off their item. A discount larger than its item is
   refused.
2. **Per tax rate** (8 %, 10 %): the rate's net items, less that rate's receipt-level discounts (`tax_rate`
   8 or 10, no `item`).
3. **Tax-exclusive or tax-inclusive**, decided from the data:
   - exclusive if printed taxes exist (`tax_8` + `tax_10` > 0) and items − discounts − points + taxes = total;
   - otherwise inclusive if items − discounts − points = total;
   - otherwise whichever of the two is closer to the total, with ties going to inclusive.
   - When exclusive, each rate's printed tax is added to that rate.
4. **Point use and discounts without a rate** (`tax_rate` null, no `item`) are spread over the two rates in
   proportion to their amounts after step 3. Points larger than the items are refused.
5. **Each rate's amount** is spread over the categories of that rate's items in proportion to their net item
   amounts (by item count if all of them are 0 yen).
6. **Unexplained remainder:** `unallocated` = total − sum of the parts (positive or negative) is **added to the
   main category** and reported. It is never spread.
   - The **main category** is the largest part. On a tie it is the receipt's own category if that is among
     the tied, else the first in item order.
   - A part that would become negative refuses the event with code `unallocatable`; the app then saves the
     receipt unsplit.
   - Zero parts are dropped.

The parts always sum exactly to the receipt total. `allocation` =
`{"mode": "inclusive"|"exclusive", "parts": [{"category","amount","items":[index…]}], "main_category",
"unallocated", "rate_assumed"?: [{"index","tax_rate"}], "rate_unknown"?: [index…]}`.

**Batch approve.** `{"op":"apply_batch","at"?,"events":[event, …]}`, for receipt and manual events, gives
**one undo action** for everything applied:
- Each event runs in its own savepoint and gets one entry in `events`:
  - `applied` (`outcome` = the apply result);
  - `held`: a possible duplicate. It is not applied and nothing is stored, so its event id stays free for
    after the user's decision;
  - `rejected`: the same receipt again, or invalid. `error` = `{code, message}`.
- Result: `{"applied","held","rejected","events":[{"event_id","result","outcome"?|"error"?}],"undo": bool}`.
- If nothing was applied, nothing is written and no undo action exists (`undo: false`).

**Rule from an item.** `{"op":"propose_item_rule","item_label","category","shop"?,"created"?,"rule_id"?,
"explanation"?}` returns `propose_rule`'s document (`valid`, `problems`, `rule`, `explanation`,
`would_change`, `needs_category`) plus `item_label` and `item_word`.
- `item_word` is the label after NFKC, without trailing size, count or price tokens (any token with a digit,
  `P`, `L`, `ml`, `g`, `個`, `本`, `袋`, `パック`, …). For example `ﾌﾟﾘﾝ 3P` → `プリン` and
  `明治おいしい牛乳 1000ml ¥258` → `明治おいしい牛乳`.
- The rule matches items whose normalised name contains the word. `origin` is `"review"`.
- The app confirms with the existing rule event (`source: "rule"`).

## Artifacts and items (schema v6, step 1, 2026-12-12)
The owner's data model is artifact → M items → N categories. Step 1 adds the artifacts and their items and keeps
`log_row` exactly as before: the ledger, the periods, the CSV and every edit op work on rows as they did. The rows
become a **materialised view** of their artifact, and the core keeps the two consistent. Edits on items (step 2) and
duplicates of artifacts are not built yet. Code: `src/store/artifacts.cpp`. Reference: `household_ledger.py`
(`new_artifact`, `enrich_receipt`, `derive`, `reconcile`; `replay(..., artifacts=)`). Differential tests:
`test_household_diff.py` and `test_classifier_diff.py` compare every artifact document (0 differences); unit tests
"artifacts…" and "artifact sources…" in `tests/store/test_store.cpp`.

**Tables.**
- `artifact`: `id` (normally the intake key: the event id, or `<event>/<line>` for an import line), `kind`
  (`receipt_photo`, `screenshot`, `manual`, `import`, `fixed`), `file_sha256`, `image` (`present` / `absent` /
  `unknown`), `image_w`, `image_h`, `orientation`, `added_at` (the event's `received`), `scan_date`, `purchase_date`,
  `time`, `shop`, `currency`, `printed_total`, `tax_8`, `tax_10` (minor units of the currency), `main_category`,
  `itemised`, `lines` (JSON `[{text, box?, poly?, row?, score?}]`; indexes are stable) and `sources` (JSON
  `{total, shop, date}`: line indexes).
- `item`: `(artifact_id, idx)`, `name`, `amount` (minor units), `qty`, `tax_rate` (8, 10 or null), `category`,
  `origin` (`rule`, `app`, `user`, `import`, `fixed`, `migrated`), `removed` (null, or why the item does not count),
  `price_lines` and `name_lines` (JSON line indexes, or null).
- `adjustment`: `(artifact_id, idx)`, `label`, `amount`, `tax_rate`, `item_idx`, `category`, `kind`.
  - `receipt`: a discount or point use printed on the receipt. A positive amount reduces, as in `allocate_receipt`.
  - `row_edit`: a per-category correction. Its amount is **added** to its category; it keeps the derived parts equal to
    the rows after row edits. Its index follows the receipt adjustments.
- `log_row.artifact_id`. All three tables are in the undo journal.

**Filling at apply.** Every purchase intake makes one artifact in `accept`: receipt, manual, fixed, an import line,
a companion's pending row, and a held import line when it is resolved.
- Common: `shop`, `purchase_date`, `currency` and `main_category` come from the first row. `printed_total` is the sum of
  the rows' `amount_original` in minor units. There is one item per row: name = note, else store; amount; category.
- Origin by kind: manual `user` (and `itemised` 1); fixed `fixed`; import `import`; receipt `app`, or `rule` when the
  book's classification at arrival has that category as its `label`. A payment method is not stored on the artifact:
  it stays on the rows.
- A receipt event is then enriched:
  - `lines`: `receipt.lines` (objects `{text, box, poly, row, score}`, or strings). Without them, `ocr_lines` become
    `[{text}]`.
  - `receipt.image {w, h, orientation, present}` and `receipt.scan_date` are stored. `orientation` is the number of
    degrees clockwise (0, 90, 180 or 270; 0 is the normal case) that the stored photo must be turned to match the
    coordinates of the lines; any other value is refused. No EXIF meaning.
  - `time` is read by the core from the lines (the app sends none; a `receipt.time` is ignored): the first `H:MM` /
    `HH:MM` in line order, after NFKC, with hours 0-23, minutes 00-59 and no digit right before or after (so not inside
    a phone number, `12:345` or `112:30`), as `"HH:MM"`, else null. Reference `receipt_time` in `household_ledger.py`.
  - Items: when `receipt.classify.items` has integer amounts, and the event has `item_categories` or all its rows share
    one category, the items are replaced by those items (name, amount, tax rate, qty if an integer).
    - Categories: `item_categories` (resolved, origin `user`); the other items take the receipt's own category (the
      row's before a split; origin `rule` / `app` as above).
    - `classify.adjustments` become `receipt` adjustments; `tax_8` and `tax_10` are stored; `itemised` 1.
    - `main_category` = the receipt's own category, so derive reproduces the split's tie-break.
  - Otherwise the row items stay (`itemised` 0).
  - Sources, computed by the core from the lines:
    - `item_suspects` gives each item's `price_lines` (`source.amount`) and `name_lines` (`source.name`).
    - `sources.total`: lines with a price token equal to the printed total; if none, lines where that number appears.
    - `sources.shop`: lines whose store key (NFKC, no spaces, casefold) contains the shop's key.
    - `sources.date`: lines containing the purchase date in a common written form: `2025/12/07`, `2025/12/7`,
      `2025-12-07`, `2025.12.07`, `25/12/07`, `2025年12月7日`, `2025年12月07日`, `令和7年12月7日` (元年 too),
      `R7.12.07`. A form that ends in a digit must not be followed by another digit, so `2025/12/1` is not found in
      `2025/12/17`.

**derive(A) and the invariant.**
- derive(A): if the counted items (not `removed`) are in one category, or there are none, there is one part: the
  printed total, in that category (or the main category).
- With several categories: `allocate_receipt(printed_total, main_category, items with their categories, receipt
  adjustments, tax_8, tax_10)`. If the allocation refuses (a negative item, a discount larger than its item, …),
  each category gets the sum of its items and the rest goes to the main category.
- Then the `row_edit` adjustments are added. Zero parts are dropped.
- **Invariant:** for every artifact with live or held rows, derive(A) equals the sum of those rows' `amount_minor`
  per category. An artifact whose rows were all deleted or discarded is not checked.
- `{"op":"artifact_check"}` lists the violations, so it is always `[]`. It is checked after every step of the unit
  tests, after every fixture replay (`chobo_household`) and in both differential tests.

**Reconcile.** The core reconciles at the end of every call that wrote `log_row`, in the same transaction and the same
undo action.
- TEMP triggers on `log_row` collect the touched artifact ids in a TEMP table.
- `Db::before_commit` runs the reconcile when the outermost transaction commits, so a batch or `apply_row_edits` is
  reconciled once. A call that rolls back reconciles nothing.
- Per touched artifact that has live or held rows:
  1. Items, `row_edit` adjustments and the main category that name a deleted category take its reassignment target,
     as the rows did.
  2. If derive(A) already equals the rows, nothing is written. A call that does not change the purchase therefore adds
     no journal entries (`set_status` journals only its row).
  3. If one category disappeared and one appeared with the same amount (a category edit of a row, an
     apply-to-past change), the items move to the new category (origin `user`), and so do its `row_edit` adjustments
     and the main category.
  4. Otherwise (an amount edit, `delete_row` of one part, `split_row`, two parts merged), the `row_edit` adjustments
     are rewritten. Per category, in derive order: rows − derive without `row_edit`.
     So an amount edit never changes an item: the item level keeps the printed items and shows the edit as a
     `row_edit` adjustment. Example (round 7, documented, unchanged): a 2-row receipt (one item per row, in two categories;
     row 2 is milk 800) whose row 2 is edited to 500 still shows milk at 800 at item level, plus a −300 `row_edit` adjustment
     in its category. The category totals equal the rows; the items stay as printed.
  5. An artifact with exactly one live row takes that row's date and store as `purchase_date` and `shop`.
- `undo` restores the exact prior state, which was consistent, so its reconcile writes nothing. The one exception is
  undoing an action from before the v6 migration. Then the artifacts are repaired, and the repair is not journaled. An
  artifact whose purchase such an undo removed altogether is deleted.

**Migration v5 → v6.** The migration creates the tables. Then, in the same transaction, every purchase intake that has
rows gets its artifact:
- the stored `receipt_input` items, when all its live or held rows share one category (`itemised` 1, origin `migrated`,
  lines from the input);
- otherwise one item per row (`itemised` 0, origin `migrated`).
Each artifact is then reconciled. The writes go to a temporary undo action, which is deleted with its journal entries,
so `undo_list` is unchanged. The same happens when `restore` copies in an older file. Test: "artifacts: migration from a
v5 book…" (`schema_target` 5, then a normal open).

**Ops.**
- `{"op":"artifacts", "from"?, "to"? (purchase date), "ids"?}` → `[{id, kind, file_sha256, image, image_w, image_h,
  orientation, added_at, scan_date, purchase_date, time, shop, currency, printed_total, tax_8, tax_10, main_category,
  itemised (bool), lines, sources, items: [{idx, name, amount, qty, tax_rate, category, origin, removed, price_lines,
  name_lines}], adjustments: [{idx, label, amount, tax_rate, item_idx, category, kind}], rows: [row ids, live and held,
  in entry order], derived: [{category, amount}]}]`.
  - The artifacts are listed in the order they were added. Only artifacts that have rows are listed: a discarded
    duplicate has `rows: []`.
  - Needs schema 6 (code `unsupported`).
- `{"op":"artifact_check"}` → `[{id, rows, derived}]` (always empty).

**Export / import (`chobo-rows-v2`).**
- `export_book` writes format `chobo-rows-v2`. Each `lines[]` and `pending[]` entry gains `"artifact"` (keeping
  `event_id` and `file_sha256`). `artifacts` holds the documents of the artifacts those rows belong to, without
  `rows` and `derived`.
- Rows are grouped by the `artifact` key, not by `event_id`: the lines of one import share an event but each has its
  own artifact.
- On import of a v2 file:
  - The rows whose entries name the same artifact (and whose details were restored) share one artifact again.
  - It keeps the id of the first such row's intake and gets the exported kind, image facts, dates, shop, totals,
    taxes, main category, items, adjustments, lines and sources. The other rows' own artifacts are dropped.
  - It is then reconciled. A row that did not come back gives a `row_edit` adjustment.
  - An exported artifact that does not fit the book (an unknown category, a bad value) is skipped: its rows keep one
    artifact each.
- A v1 file imports as before, with one artifact per line (kind `import`).
- Round trip (test "artifacts…"): export → fresh book → import gives the same `artifacts` documents, apart from `id`,
  `added_at` and `rows`.
- `eval/chobo_eval/private_set.py` reads both `chobo-rows-v1` and `chobo-rows-v2` (v2: artifact ids and documents are preferred for linking and truth).

## Review fixes to step 1, item edits, entries query, photos, deferred migration (schema v7, 2026-12-13)
Code: `src/store/artifacts.cpp`, `query.cpp`, `mask.cpp`, `ledger.cpp`. Reference: `household_ledger.py`
(`derive_full`, `sync_unallocated`, `move_items`, `query_entries`, `receipt_time`). Differential tests: household and
classifier diffs (every artifact document), `test_query_diff.py` (query_entries against the reference, every page).

**Schema v7.** `adjustment.kind` also takes `unallocated`; table `artifact_photo` (outside the undo journal).

**Category delete.** The reassignment rewrites the items, adjustments and `main_category` of **every** artifact (also
those whose rows are all deleted, so an undo of the delete_row brings back a consistent artifact), in the category
event's undo action. Test: "review fix 1…" (undo restores artifacts and rows exactly).

**The unallocated remainder.** `printed_total` of a receipt is `classify.total` (JPY). The part of it that the items do
not explain is stored as an adjustment of kind `unallocated` (label `unallocated`, signed: negative when the items are
more than the total), on the category that receives it: the allocation's main category, the single category, or the
main category on the fallback (allocation refused). `artifacts` gives `allocation`: `rule`, `fallback` or null.
`artifact_check` also checks Σ derive without row edits == printed total, Σ rows == printed total + Σ row edits, and
the stored remainder. Test: "review fix 2…".

**Export masking.** Receipt text can contain the card's last four digits (or more), member and point-card numbers,
phone numbers and the 宛名 name. `export_book` option `lines`: `"masked"` (default), `"full"`, `"none"` (texts empty).
Masking hides identifiers only; rules in "Review fixes A-E" below (B). Round 5 adds: a phone written with
spaces (`080 1234 5678`, `03 1234 5678`; 携帯 is a keyword), a number after a keyword and a hyphen
(`お客様番号-123456789012`: no minus sign; a signed number of 10+ digits is never an amount), and the local part of an
e-mail address (`****@example.com`); the real-set property is unchanged (0 losses; the pass15c counts). Boxes, rows and the line count are kept; the
book's own lines stay unmasked.

**Import of a book.** Rows of one exported artifact (v2), or of one event id (v1: the parts of a split receipt), are
never possible duplicates of each other, so a receipt split into equal parts is not held. A held line keeps its link to
its artifact and rejoins it on `import_resolve`. Test "review fix 4…": export → fresh book → import gives exactly the
same period totals (v2 and v1), and importing the same file again adds nothing.

**Migration off the launch path.** Open option `"defer_migration": true`: an older book opens at its own version (a
newer one is refused, `schema_too_new`) and
works as before; ops:
- `{"op":"migration_status"}` → `{schema_version, schema_latest, pending, sources_pending}`;
- `{"op":"migrate", "pre_migration_backup"?}` → `{schema_from, schema_version, migrated}`. Each version step is one
  transaction: a killed migration leaves the book at its last version (test "review fix 5…").
- The migration does not compute line sources (`price_lines`, `name_lines`, `sources`): an artifact viewed before they
  are stored gets them computed on the fly; `{"op":"fill_sources", "limit"? (200)}` → `{filled, remaining}` stores
  them in batches (run until remaining is 0). Neither is an undo step; the migration writes no undo journal.
- Without the option the migration runs at open, as before. Measured on the PC (2026-12-13, 5,000 receipts of 2-8
  items, v5 → v7): 0.45-0.6 s CPU, 0.9-1.3 s wall on a loaded machine (before: 5.2-5.7 s). The data steps write no
  undo journal (its triggers are dropped for the step and reinstalled), prepared statements are reused (`Db` keeps a
  cache), and a single-category receipt without discounts or printed taxes derives without the allocator.

**Item edits (each one undo step; each returns `moves: [{from_cat, to_cat, amount}]`, the period effect).**
- `{"op":"set_item_category", artifact_id, idx, category, at}` → `{artifact_id, idx, category, moves, rows, undo}`.
  The item's origin becomes `user`; the artifact's rows are rebuilt from derive (a category part that disappears keeps
  its row id for the new category; new parts get `<purchase>-c<n>` rows linked as `same_purchase`). No change:
  `undo: false`.
- `update_row` with `category`: when the row is the artifact's only row in its category, its items move with it;
  the result has `moves`.
- `{"op":"move_entries", entries: [{row_id} | {artifact_id, idx}], category, at}` → `{moved, moves, artifacts, undo}`.
  A row that shares its category with another live row of the artifact moves as a row (row_edit).
- Refused (code `held`, `unsupported`, `not_found`): held rows, foreign-currency or mixed-payment artifacts.
- Apply-to-past (`rule`) changes items' origin to `rule`, except items with origin `user`.

**Entries query (MVP).** `{"op":"query_entries", "level": "row"|"item", "filters": {from, to, category (subtree),
artifact_id, state: counted|held|deleted}, "sort": "date_desc"|"amount_desc", "page": {size (1-100, 50), after: the previous page's next}}` →
`{level, entries, totals, next}` (totals: "Review fixes A-E", C and D). Other filters, `group_by` and `worth_a_look` fail with code
`unsupported` ("not supported yet"). `find_rows` is unchanged.

**Rows.** The `rows` op gives each row's `artifact_id` (schema 6); option `"order":"entry"` lists rows in entry order.

**Photos.** The link to a photo is its `file_sha256`; the artifact stores no path.
- `{"op":"artifact_photo", artifact_id, present}` → `{artifact_id, image}`: whether the photo file is kept (false: the
  user deleted it, or photos are not kept at save). **Not undoable**: it is outside the undo journal, so no undo brings
  `image` back to `present`.
- `{"op":"orphan_photos"}` → `{photos: [{file_sha256, artifacts, since}]}`: photo hashes that no artifact with live or
  held rows references. A delete of their rows can still be undone while its undo action exists: the app deletes a
  file only when `since` (the latest change of those rows) is older than its undo window. Test: "app interface…".

## Review fixes A-E (2026-12-13)
Code: `backup.cpp`, `mask.cpp`, `query.cpp`, `ledger.cpp`. Tests: `test_store.cpp` "review fix A…", "review fix B…",
"item edits…"; `bindings/python/tests/test_migration_lockstep.py` (restore of the v5 file in the fuzz),
`test_mask_property.py`, `test_query_totals.py`.

**A. Restore uses the open's migration.** `restore` stages the file (`<book>.restore-tmp`), opens it as a `Ledger`
(the one `run_migrations`, every hook), requires the latest schema, then copies it over the open book in one backup
step. A failing restore (the staging fails, a refusal, an old file that does not migrate) leaves rows, schema and
artifacts untouched (test: a directory in the way of the staging file). v5 and v6 backups restored into a current book
give schema 9 (8 when this was written), `artifact_check` [] and the same month totals; the lockstep fuzz restores its v5 book into a fresh
current book and compares totals and outcomes with the book built at the latest schema. Rechecked: a kill during the
`writable_schema` step leaves a book that opens (schema 6 or 8, integrity ok, reopens at 8); deferred-migration misuse
fails with `unsupported … needs schema 6`.

**B. Masking (`mask_lines`; pure op `{"op":"mask_lines","lines":[…]}` → `{lines}` for tests).** Never masked:
registration numbers (T + 13 digits, also `T-`, `T:` and `T ` forms, with or without 登録番号), dates, times,
amounts (after ¥ ￥ \ or a sign, before 円, `,` thousands), quantities (`2 x 129`, `@129`), a single `*` or `X`
next to digits (an OCR's ¥). Masked: a digit group with a mask-mark run (`****1234`, `XXXX-1234`) and 3+ digits;
any non-amount group of 10+ digits (cards 12-19 digits grouped or not, member numbers, phones without separators); a
phone form `0d-d-d`, `0d.d.d`, `(0d)d-d`; a card split over two consecutive lines (each only a digit group of 4+,
together 12-19); after a keyword (カード 会員 ポイント 承認 端末 電話 番号, ASCII card / point / tel / member / phone
on word boundaries, never inside another word) only an identifier-like group of 6+ digits that is not an amount;
the name before 様 / 御中 / 殿; after 宛名 the rest of the line, or the next line when it has no digit.
Property test over invented receipts (60 layout fixtures × 2 line forms, household fixtures) and the 164 labelled
validation receipts read in place (counts only): every labelled total, item amount, date and registration number
that is readable before masking is readable after: 0 losses (real set: 1,610 amounts, 263 dates, 476
registration numbers, 57 dates glued to a time or a number). Pass15 recheck (2026-12-13): dates are found before
the groups (19yy/20yy, month, day with - / .; the day takes 2 digits) and never masked, also when OCR glued them to
a time (`2025-12-3012:34:56`) or a number (`2025/12/301234-5678901`: the number is masked); a hyphen after letters
(`ID-123456-78-9012`) and a sign before a multi-block number (`-1234-5-6-7-8-9012`) are no amount; a card printed
4 + the rest (`8275 174496103`) is one group; a 5-9 digit number after a masked card on the same line (an approval
or slip number) is masked. **Remaining, decided and kept** (real set, counts and shapes only): 12 lines that
still hold a 12+ digit-like run: receipt / transaction numbers after `No-` (`No-0000002010885-0001`: not
personal, the duplicate check reads them; pass15e: not after a keyword, `会員No-12345678` is a member number and is
masked like `会員No.12345678`); a 5-digit item code before a masked 13-digit JAN product code (5 lines,
`ddddd *************`: the JAN codes start 45 / 49, product barcodes, masked by the 10+ rule, harmless; the
5-digit codes are item / department codes, no labelled amount); one line of hyphen-split codes
(`ddd-dddddd- -dddd-d-d--d-dddd`, no group reaches 10 digits); one 5-digit number beside a printed expiry mask
(`ddddd XX/XX`). 4 digits or fewer beside a mask are always kept: prices, quantities, expiry, last-four already
printed by the shop.

**C. Query totals use the period inclusion rule.** `totals: {count, amount, pending: {count, amount},
other_currencies: [{currency, count, amount_minor}]}` (+ item level: `adjustments`, `unallocated`, and in `pending`
too). `count` / `amount`: posted JPY rows, exactly the period's `total` **without `convert`** (the default period):
a converted period (`convert: true`) adds foreign rows at their yen value, query_entries never does; pending JPY rows are reported in `pending` (the period's `pending`
{rows, amount}); foreign rows in `other_currencies` (minor units, never added to yen). Entries gained `status` and
`currency`. Fuzz (`test_query_totals.py`): random status changes, edits, deletes, item moves and undos; after every step,
for every month and category subtree, row-level amount == period total / by_category actual, pending == period
pending, other currency counts == the period's.

**D. Item-level totals, per status.** An item belongs wholly to its category's first counted row of the artifact
(its date, state and status: the deterministic split of items to rows), and so does the artifact's stored remainder
(`unallocated`). Per (artifact, category) and status: `adjustments` = the yen amount of the rows that pass the
filters − their items − their remainder (discounts, coupons, rounding, row edits, a split_row part). So
`amount + adjustments + unallocated` == the row level's `amount` (posted), and `pending.amount +
pending.adjustments + pending.unallocated` == the row level's `pending.amount`, also when one category's rows
differ in status (split_row, then set_status on one part: e.g. food 27 posted / 53 pending, items 80 in the
posted row → posted: items 80, adjustments -53; pending: items 0, adjustments 53). Unit test "item-level totals per
status…", fuzz `test_query_totals.py` (split_row + set_status).

**E. Round trip: `flagged`.** After export → import into a fresh book, a period's `flagged` can be 1 in the source and
0 in the copy: `flagged` counts intakes that were held as possible duplicates, including ones discarded (delete/skip),
which have no row. The export carries rows, not the intake history of discarded duplicates, so the copy cannot
reproduce the count; kept flagged rows do keep `flag` and count the same. Equal by design is not possible without
exporting discarded intakes; all money figures are equal. The same holds for `rejected` (rejected same files /
receipts are intake history). A shop's display spelling in `top_shops` is its first entered row's; an import enters
rows in the file's date order, so the spelling can differ (ｽｰﾊﾟｰA / スーパーA, the same shop key).

## Book policies (setup keys, 2026-12-13)
- `duplicates`: `"count"` (default) | `"hold"`. count: a scan, manual entry or chat entry always counts on arrival:
  no same-receipt rejection, no ≤3-day hold. Possible duplicates are found afterwards (`duplicate_groups`, below).
  An import counts every line too (owner's ruling 2026-12-13): no line-level hold in count mode; the file-level
  idempotence (the same file twice → `rejected_same_file`) is unchanged. Already held rows stay listable and
  resolvable. hold: the v1 rules ("Events and duplicate protection (v1)"). The fixture contract's documents and
  the differential tests use hold unless the fixture says `"duplicates":"count"` (runners inject it).
- `rule_include_user`: default `false`. Apply-to-past (`rule` apply_to_past, its decide, batch apply) skips
  protected rows: a row is skipped when an item of its artifact in the row's category has origin `user` (a manual
  entry's items, `set_item_category`, `update_row` category, `move_entries`, a review-screen item category, a
  receipt whose classifier asked (`label: "ask"`) and the user answered with the category: pass15d),
  `import` or `migrated` (provisional, pending the owner: nothing says the category was the app's). The result has
  `skipped: {user, migrated, import}` (a row counts once, user > import > migrated) and `skipped_user` (=
  skipped.user, kept for compatibility). Per call `"include_user": true` (on the rule event, or the decide) moves
  all of them and drops both keys.
- The preview is what happens (pass15c, 2026-12-13): `would_change` (propose_rule, propose_item_rule, the
  apply_to_past result and its decide) lists exactly the rows that will change with the flags in force (the
  book's `rule_include_user`, or `include_user` passed to the preview / event / decide), and `would_skip: {user,
  import, migrated, split_receipts}` (always present since pass15d) counts what the rule matches but leaves:
  protected rows per origin (`user` also counts the rows an ITEM rule leaves because the user re-filed them by
  hand, contract §7 "filed differently by hand", whatever include_user says), and the rows of split purchases
  (below) that the rule would otherwise change. Every key counts ROWS (pass15e: a 3-row split purchase adds 3 to
  `split_receipts`); `split_purchases`, next to `would_skip` in the same results, counts the purchases those rows
  belong to (the app's wording "N split receipts stay"). Pass15f gives both units: `would_skip` stays in ROWS (the
  invariant's unit), and `would_skip_purchases: {user, import, migrated, split_receipts}` counts distinct purchases
  per key (for sentences; `user` = the purchases of the protected user rows and of the hand-filed rows together).
  `split_purchases` is kept as an alias of `would_skip_purchases.split_receipts` (deprecated; read the object).
  Both are in propose_rule, propose_item_rule, the apply_to_past result and its decide; mirror
  `household_ledger.preview` (returns would_skip_purchases). Invariant (pass15d/e): the rows the rule matches ==
  `len(would_change)` + Σ `would_skip`, with either flag; asserted against an independent count of the matched rows
  in the combined fuzz (the classifier's verdict on each live row's purchase with the rule stored, both flags) and
  the classifier diff (the Python reference's own count per apply_to_past: the rows it would change + hand-filed
  + split rows). Test "pass15e: would_skip counts rows…". `skipped` / `skipped_user` stay
  the protection counts of the applied list (without the hand-filed rows). A needs_confirmation result keeps the
  full list and the hand-filed / split counts internally, so a decide with `include_user: true` still moves the
  protected rows (never shown in `outcomes`). Test "pass15d: an item rule leaves a row the user re-filed by hand…".
  Tests: "apply to past skips rows the user filed…" (preview count == applied), the classifier diff (every
  apply_to_past: the rows moved are exactly the preview), the combined fuzz (propose_rule preview == the rows
  apply_to_past moves); mirror `household_ledger.preview`.
  Rows of a split purchase (several rows: split by item category at arrival, by `set_item_category`, by
  `split_row`) are not eligible at all (contract §7, "the user split it by hand"): a shop rule leaves the
  rule-filed part of such a receipt too. Making them eligible and relying on the per-row protection is a contract
  change (proposed, not made). Test "app pass15: a receipt split by set_item_category…".
- Origins after a migration (v5 → v6 backfill, and the v9 repair of books migrated before): from the history, as
  the native path sets them: a manual entry `user`; a row where an applied apply-to-past moved it `rule`. Then the
  evidence of an edit, in order (pass15b): the undo journal (the oldest category it recorded for the row differs
  from the current one), then the book's events (an `update_row` event of the row, `edit-<row id>-<n>`). An edit →
  `user` (an import line or a fixed cost too, as natively); else an import line `import`, a fixed cost `fixed`. A
  receipt row known to be unedited (the journal holds its insertion, so its whole history; or, with the journal
  missing or truncated, every `update_row` event names its row and the row is no `split_row` part): a part after
  the first of a receipt split by item category at arrival (`<id>-c<n>`) `user` (it exists because the user gave
  items its category); the first part `migrated` (it may hold such items or none); otherwise `rule` when its
  category is the stored arrival classification's label (receipt_input), `user` when that label is `ask` (the
  classifier asked and the user answered: pass15d, natively too), else `app`. No evidence either way (no
  whole journal and an edit under a caller's own event id, or a `split_row` part) → `migrated` (protected): never
  `rule` / `app` without evidence. Known limit: a receipt whose item categories the user set to the row's own
  category (no split) left no trace in a v5 book; it migrates as `rule` / `app`. Test: "skip-user: the user's
  choices made before the migration…" (missing and truncated journal, v5 → 9 and v8 → 9: the native result;
  no evidence: `migrated`). Native and migrated books give the same apply-to-past result (lockstep fuzz,
  `test_migration_lockstep.py`, 24 seeds; unit test "skip-user: the user's choices made before the migration…"). Fixture documents without the key mean
  `true` (v1 behaviour). Test: "apply to past skips rows the user filed…"; differential: classifier diff (random
  policy), `household_ledger.py` `apply_listed(user_filed=…)`.

## Duplicates (stage 1, schema v8, 2026-12-13)
Code: `src/store/duplicates.cpp`, `receipt_number` in `mask.cpp`. Reference: `household_ledger.py`
`duplicate_groups`, `duplicates_remove_exact`, `duplicates_resolve`, `remove_rows`, `receipt_number`. Tests:
`test_store.cpp` "duplicates stage 1…", `bindings/python/tests/test_duplicates_diff.py` (40 seeds of planted
duplicates against the reference, actions and undo, amount_leaving == totals change), `test_undo_exact.py`.

**Candidates.** Artifacts other than fixed, currency JPY, with live rows only (an artifact with a held row, or a live
row without a yen amount, is left out). Order: arrival (`added_at`, then rowid); the earliest is kept. `amount`: its
posted JPY rows. Two members never come from the same intake (an import line is its own intake). Same kind only
(receipt photo with receipt photo, manual with manual…).

**Exact copies** (`x-` keys): same image (both photo / screenshot with equal `file_sha256`), or the same receipt:
same shop key, date, printed total, an equal time (`receipt_time`, both present), the same non-empty item list
(name, amount) and receipt numbers that do not differ. `reason`: `same_image` when every copy is the same photo, else
`same_receipt`. A genuine repeat (another time, another receipt number, no time) is never exact.

**Same content** (`c-` keys, the rest): same shop key, date and printed total > 0, and for every pair the times and
the receipt numbers do not differ (missing is not different). `fields`: shop, date, total, items, photo, time,
receipt_no, each `{field, same, values}` (same: all present and equal). `tier`: score = 2·time same + 2·receipt no
same + items same; ≥3 strong, 2 medium, else weak.

**Receipt number.** After a strict keyword (レシート 取引 伝票 会計券), then optional space / `.` `#` `:` / 番号 /
No: digits with single hyphens; refused when a `/ : 年 月 ,` or `.digit` follows (a date, time or amount). Read from the
artifact's stored lines (masked numbers in an imported book's lines can change grouping there).

**Keys.** prefix + first 16 hex of sha256 of the members' artifact ids (sorted, joined by newline): stable across calls
and restarts; a group with a new or lost member gets a new key (so a `separate` group comes back when a new copy
arrives).

**Ops** (each action one undo step, journaled; `at` optional, the action time):
- `{"op":"duplicate_groups","stage":1}` → `{stage, exact_copies: [{key, reason, keep, remove: [entry], amount_leaving}],
  exact_amount_leaving, same_content: [{key, entries (earliest first), fields, amount_leaving, tier}]}`;
  entry `{row_id, event_id, artifact_id, date, shop, amount, added_at, row_ids}` (row_ids: all the artifact's
  rows; row_id is the first). Read-only. Another stage → `invalid_input`.
- `{"op":"duplicates_remove_exact"}` → `{groups, removed: [row ids], amount_leaving, undo}`: deletes every exact
  group's copies (all their rows).
- `{"op":"duplicates_resolve", key, action: same|separate|later}` → `{key, action, removed, amount_leaving, undo}`.
  same: deletes all but the earliest; separate: remembered (`dup_separate`), the group is not listed again;
  later: nothing (`undo: false`). Unknown key: code `not_found`.
- `{"op":"remove_rows", row_ids}` → `{removed, amount_leaving, undo: true}`; a row that is not live: `not_found`.
- `amount_leaving`: the posted JPY rows removed, exactly the change of the period totals (tested).

**Export / import reproduces the book.** rows.json carries each line's state: counted rows are the CSV lines and
`pending`; held rows (possible duplicates awaiting the user) are in `held: [entry + status, duplicate_of_artifact]`
(present only when there is one); `duplicates_separate: [{key, members (row ids), decided_at}]` the groups marked
separate whose members are all exported. Copies removed as duplicates (`same`, `remove_rows`) are deleted rows: not
exported, like any deleted row. On import of our own export (a file with its rows.json companion): no line is held
or flagged, not against each other, not against the file's other rows (in hold mode only against rows already in
the target book); a held entry is held again against the restored row it was held against (counted when that row is
not in the file); separate decisions are restored with the new artifact ids (new key). So three counted copies come
back as three counted entries, the same totals, the same held rows, the same groups (keys and ids aside). Tests:
"duplicates stage 1…" (D: into a count and a hold book), lockstep fuzz (every seed: money figures, held rows,
canonical duplicate groups equal after export → import).

**An import never refuses the whole file for one line (pass15b, pass15d, round 5).** What cannot be imported is left
out, the rest is imported, and the result lists every entry left out in ONE list, `not_imported`, each
`{location, code, reason}`:
- `location`: where in the file, never a row id: `{"file":"csv","line":N}` (the CSV line number, 1 = the header) or
  `{"file":"rows_json","section":"lines"|"pending"|"held"|"artifacts","index":i}` (0-based; `index` null when the
  whole section is unreadable);
- `code` (stable): `bad_date`, `bad_amount`, `bad_claim`, `bad_payment` (a CSV line that cannot be read; the reason
  joins all of the line's problems with "; "), `missing_csv_line` (a `lines` entry whose CSV line is not in the file:
  cut short or removed), `malformed_section`, `malformed_entry`, `unknown_currency`, `does_not_fit` (a category,
  payment method, fixed item, amounts or rate this book does not have), `not_placed` (the entry could not be stored),
  `duplicate_entry` (the same entry twice in rows.json: the first is used), `artifact_details_invalid` (a purchase's
  details do not fit; its rows ARE imported, without the details, and counted in
  `details.restored_without_details`);
- `reason`: plain text for the log, not for display.
The list is absent when nothing was left out. The old `rejected` list of the apply result (the same CSV lines) is
gone (pass15d): `not_imported` is the one name; the app's importer already reads only `not_imported`, so no alias is
kept. A plain CSV keeps `on_reject`'s default, refuse: nothing is imported; with `on_reject: "skip"`, or for our own
export, unreadable lines are listed. A `split_row` part of a fixed cost has source `fixed` and no `fixed_item` (the link stays on the
first part): accepted.
- The dry run (`options.dry_run`, pass15e) IS the import: `Ledger::import_dry_run` runs the real path
  (`Ledger::apply` with the event less `dry_run`: the event checks, the schema refusals, `on_reject`, the matching,
  the details) inside a savepoint that is rolled back, so every table is byte-identical afterwards (the undo journal
  and `sqlite_sequence` included) and the event id stays free. No count is computed for the dry run alone.
  - The import goes through: the result is the real run's result, every field (`details`, `lines`, `held`,
    `not_imported`, …), plus exactly two keys: `dry_run: true` and `preview` (the file as read, which the real
    result does not carry: `same_file_as`, `header_line`, `columns`, and `rows`, one per CSV line
    `{line, status: ok|held|rejected, reasons, values, category_id, payment_method_id, unmapped}`; `status` is the
    line as read, for the review screen; what the import does with it is the rest of the result). The ids in the
    result (keys `<event_id>/<line>`) are the real run's, as long as the real run uses the same event id.
  - The import is refused (a plain CSV with an unreadable line and `on_reject` refuse, the default; a deferred
    book that cannot hold the file: `needs schema 7/8`; a used event id; …): the dry run returns, with rc 0,
    `{dry_run: true, will_refuse: true, refusal: {status, code, message}, not_imported, preview?}`. `refusal` is the
    real run's `chobo_last_error` object, the same status (= the real rc), code and message; `not_imported` lists the
    lines that cause an `on_reject` refusal (`[]` for the others); `preview` is absent when the file cannot be read
    at all. `will_refuse` is absent when the import goes through. (Decision 2026-12-13: rc stays 0 on a refusal
    so the line list comes back; the real rc is `refusal.status`.)
  - **Contract for the app: the dry run answers for exactly the options it was given.** Send the real import the
    SAME event (file, rows_json, `on_reject`, `payment_map`, `range`, mappings…) with only `dry_run` dropped, and the
    same event id if the ids shown in the preview are to match. A dry run without `on_reject` followed by a real
    import with `on_reject: "skip"` previews a refusal that the real import will not give.
  - App migration from pass15d: `dry.rows` → `dry.preview.rows`; `dry.same_file_as` → `dry.preview.same_file_as`;
    `dry.summary.details` → `dry.details`; `dry.summary` is gone (count `not_imported` / `held` / `lines` of the
    result instead); check `dry.will_refuse` first and show `dry.refusal.message`.
  - The file's own settings (pass15f): with `options.apply_settings: true` and `file.settings` (the export's
    `book-settings.json`: book_start, classifier, category_set, deleted_categories, payment_methods, rules,
    budgets, fixed_items, fx_rates; an object or its JSON text) the import first brings them into the book, in the
    same transaction and undo step, on the same path for the dry run and the real import
    (`Ledger::import_settings`): one partial setup (book_start when the file's is earlier, the classifier when the
    book has none, the file's categories merged into the active set, payment methods, budgets (null records
    included), fx_rates, fixed items without `account`), then each deleted category whose id and target are both
    live (category delete event `<event_id>-catdel-<id>`), then each active rule the book does not have (rule add
    event `<event_id>-rule-<rule_id>`, the file's key order). This is what the app did with its own calls before the
    import (book_exchange.dart settingsSetup / confirm); a refused import now leaves no settings behind either. The
    dry run's `preview` reads the lines against the book with the file's settings (applied in a second savepoint,
    rolled back). Without the option nothing changes.
  - The file's category deletes (pass15g, round 7): a `deleted_categories` entry is applied ONLY when this book does
    not use the category. "Uses" is judged on the book before the file's settings come in: live or held rows, purchase
    items or adjustments, budget records, active rules, fixed items. A book that is only set up uses nothing, so the
    delete applies there. Otherwise the delete is skipped and reported; the book's own rows, budgets and rules stay.
    `options.settings_deletes: "force"` applies it anyway (default `"unused"`; anything else is `invalid_input`).
  - The file's own lines in a category the file deleted follow its `reassigned_to` (through the file's chain of
    deletes and this book's own), as the source book re-filed them. This works whether or not the delete was applied
    here; a category this book still has (a skipped delete) keeps its lines. The caller's `category_map` comes first.
  - The effects, in the result of both runs (the dry run equals the real run), under `settings`:
    ```
    {"categories_added": [id…],                      active ids the book did not have
     "categories_deleted": [{"id", "reassigned_to"}],
     "deletes_skipped": [{"id", "reason", …}],        reason in_use (+ "uses": [rows|items|budgets|rules|fixed_items]),
                                                      missing_target (+ "reassigned_to"), not_in_book
     "rows_refiled": n,                               the book's own rows moved by the deletes (0 unless forced)
     "budgets_added": n, "budgets_replaced": n, "budgets_removed": n,   records keyed (category, from); replaced =
                                                      another monthly, null included; removed = by a delete
     "payment_methods_added": n, "fixed_items_added": n, "rules_added": n}
    ```
    The key is present only with `apply_settings`.
  - Per line (pass15f): with a rows.json companion each `lines[i]` and `held[i]` has `details: true|false`
    (restored with its details, or without), the import's own decision (a line whose artifact details are reported
    `artifact_details_invalid` turns false), so `details.restored` / `restored_without_details` are the counts of
    those flags plus nothing else.
  - **Order of operations for the app:** (1) the dry run: the import event with `options {apply_settings: true,
    on_reject: <the same as the real run>, dry_run: true}` and `file {csv, rows_json?, settings}`; show its
    `preview.rows`, `lines[].details`, `details`, `held`, `not_imported`, or `refusal` when `will_refuse`;
    (2) on confirm: the same event without `dry_run` (and the same `event_id` if the ids in the preview should match);
    no separate setup, category delete or rule add calls; (3) the duplicate decisions it returns. The result is the
    dry run's, given the same book.
  - Removed with this (they were the dry run's own accounting and could disagree with the import): `summary`
    (`{ok, held, rejected}` and `summary.details`), the per-line `details: true|false`, and the preview's copies of
    `unmapped` and `ignored_columns` (the result's own are there). The app reads `details` (not
    `summary.details`) and `preview.rows` / `preview.same_file_as` (not `rows` / `same_file_as`).
- CSV lines are matched to their `lines` entries by number, then a line that no longer fits its entry is tried
  against the unused entries (a line removed from the middle shifts the numbers): only the lost lines are reported;
  an edited line is imported without details (counted in `restored_without_details`).
- Identity of a repeated entry: a `lines` entry's line number, an artifact's id, a `pending` / `held` entry's
  `entry` key (exports write `"entry": "p<n>"` / `"h<n>"` since pass15d; an older export: the whole entry).
- Artifact details fit when every category exists, every field reads, and the counted items leave no remainder
  larger than the printed total itself: |printed_total − Σ counted items| ≤ |printed_total| (an item of 99999 on a
  300 receipt does not fit).
- A book opened with `defer_migration` at an older schema refuses an import whose file holds data it cannot store,
  before anything is written: unallocated remainders in a v6 book (`this file needs schema 7 (run the migration)`),
  purchases marked separate in a v6 / v7 book (`... needs schema 8 ...`); code `unsupported`.
Tests: "pass15b: export -> import of split, pending fixed rows…", "round 5: a damaged export is imported as far as
it goes…" (cut short, a middle line removed, repeated entries, bad details, deferred v5 / v6 / v7 / v8 books, a plain
CSV with on_reject default / refuse / skip; each time `dry_run_is_real`: the tables byte-identical after the dry run,
the whole dry-run result == the real result plus `dry_run` and `preview`, or will_refuse with the real error), the
combined fuzz (every 10 steps a damaged copy: the CSV cut short or a line removed, posted money in == money out + the
reported lines' amounts; or repeated entries, artifact details that do not fit, a plain CSV with an unreadable line
and each on_reject; the dry run checked whole against the real run every time).

## Build id: every test run names its build (pass15e process fix)

Tests and recorders used to import whichever `chobo_core` was installed in the venv, not the build they meant to
test. Every build now identifies itself:
- `chobo_core.build_id()` (Python binding only; no C ABI export, the count stays 32) → `{"name", "source_hash"}`.
  `name` is the CMake cache variable `CHOBO_BUILD_NAME` (default `worktree`). `source_hash` is the first 16 hex
  characters of the sha256 of the manifest `"<sha256 of the file>  <relative path>\n"` over every file under
  `core/src`, `core/include`, `core/data`, `core/cmake`, `bindings/python/src` and `core/CMakeLists.txt` (no
  `__pycache__` / `*.pyc`), sorted by relative path. `cmake/build_id.cmake` computes it at BUILD time, on every
  build (target `chobo_build_id_gen`), so it can never go stale; the generated `chobo_build_id.h` is rewritten
  only when the id changes.
- `chobo_store_tests` prints `chobo build id: name=… source_hash=…` at start.
- `python -I core/tools/source_hash.py <tree root>` (stdlib only) computes the same hash from any tree, e.g. a
  snapshot.
- `bindings/python/tests/conftest.py` (and the `__main__` of every test script: the fuzz, the diffs) runs
  `_build_check.check()`. It prints the build id and `chobo_core.__file__` once, and fails with "tests are not
  running against this tree's build" when the loaded `source_hash` is not the hash of the tree the tests live in
  (`bindings/python/tests/../../..`). `CHOBO_EXPECT_BUILD=<name or hash>` additionally asserts that build.
- Recorders (the app's included) call `build_id()` and assert it before recording.

Snapshot procedure: build the snapshot with `-DCHOBO_BUILD_NAME=<snapshot>` (the binding:
`-C cmake.define.CHOBO_BUILD_NAME=<snapshot>`), run the tests from the snapshot's own tree (its
`bindings/python/tests`, optionally with `CHOBO_EXPECT_BUILD=<snapshot>`), and record the printed id
(name and source_hash) in the changelog entry of the snapshot.

## Combined fuzz: required before every snapshot

`bindings/python/tests/test_combined_fuzz.py` (ported from the schema review's scripts, pass15b) runs, per seed, a
book in the default policies through receipts (copies too), fixed costs, item edits, row edits, `split_row` (fixed
rows too), `set_status` (pending fixed parts), category deletes, the duplicate ops, `remove_rows`, restore of a
backup, undo, and rule add + apply_to_past; after every operation artifact_check is `[]`, a failed operation changed
nothing, a successful one is undone exactly and redone, a category delete keeps the period totals, apply_to_past
moves exactly the preview's rows, and propose_rule's rows matched == would_change + Σ would_skip with either flag
(shop and item rules; matched counted directly from the rule's conditions: the classifier's verdict on each live
row's purchase with the rule stored, pass15e); every 10 steps export → import gives the same money figures and no
`not_imported`, and a damaged copy (cut short, or a line removed) reports every lost line, or another damage
(repeated entries, bad details, a plain CSV) imports or refuses; every import's dry run is checked whole against
the real run and the tables are byte-identical after it (pass15e). Its second test is the v5 lockstep (a schema-5 book and its migrated copy take the same history:
the same results, period documents and rows). The normal run is 12 seeds; **the long run,
`CHOBO_FUZZ_SEEDS=300` (or `python test_combined_fuzz.py 300`, which prints seeds, operations and failures), must
pass before every snapshot.**

**Schema v8.** `dup_separate(key PRIMARY KEY, members JSON, decided_at)`, journaled. Migration: create the table.
**Schema v9** (no table change): the origin repair above.

**Errors.** A schema too old for an op: code `unsupported`, message `<what> needs schema N` (e.g. `query_entries needs
schema 6`, `artifact_photo needs schema 7`) or, for duplicates, `duplicates need schema 8 (run the migration)`;
status 2 (CHOBO_ERR_INVALID_INPUT). A bad `stage`: code `invalid_input`.

## Events and duplicate protection (v1)
- receipt / manual: rows as given (validated: category in the active set, currency known, parts add up,
  a foreign row's JPY amount recomputed from the stored month rate; a disagreeing `amount_jpy` or
  `fx_rate` is refused). import: the core parses the CSV itself. fixed: the core builds the row from
  the fixed item and the month (day clamped to the month's end; before `book_start` refused).
- Same file (sha256 of the CSV bytes) → `rejected_same_file`, lines unchecked. Same receipt (sha256 of
  the NFKC, whitespace-free OCR lines) → `rejected_same_receipt`, even if the first was rejected or
  deleted. Otherwise a non-fixed purchase with total > 0 is matched against purchases in the ledger:
  same store key (NFKC, whitespace removed, casefold), same total, dates ≤ 3 days apart; the earliest
  by arrival is `duplicate_of`.
- **Nothing is merged or dropped silently.** A flagged purchase is stored `held`: it counts in no figure
  and matches nothing until `chobo_ledger_decide`. keep → in the ledger with `flag`; delete/skip →
  `discarded`, counted only in `flagged` / `deleted_duplicates`; replace (v1.1 UI) → the new purchase
  enters and the earlier one is deleted (undoable), linked `replaces`.

## Periods
One function for month, quarter, quarter-to-date, year-to-date and year: window `[start, min(end, as_of)]`,
figures, budgets (every started month counts in full, never before the book's first month), and the
year-on-year block with the trimmed partial previous year, exactly as the contract's sections 5–7.
Output keeps the contract's key order (category-set order, payment-method order, then other ids
alphabetically) and is written byte-for-byte like `json.dumps(doc, ensure_ascii=False,
separators=(",", ":"))` of the reference's dict.

## Money and rounding
- All amounts are int64 (yen, or the currency's minor unit for `amount_original`); intermediates are
  128-bit. No floating point in any amount or percentage.
- JSON numbers that arrive as floats (USD amounts, rates) are read as the shortest round-trip decimal,
  i.e. `Decimal(str(x))` as the reference does, and stored as exact decimals.
- Half-up = away from zero at exactly .5, on exact rationals: FX per row (`minor × rate / 10^(digits +
  scale)`), never on sums, each month its own rate; split allocation (each part half-up, the remainder
  to the largest part, the first on a tie); `pct = round_half_up((this − last) × 1000 / |last|)` tenths.
- `pct` is written as a JSON float with one decimal; a negative change that rounds to zero is `-0.0`,
  which is what the reference writes.

## CSV (owner's log layout)
`日付,カテゴリ,金額,支払方法,請求,店舗,メモ`; date `YYYY/MM/DD`, category and payment method by label
(ids also accepted on import), amount = integer JPY (negative for refunds), claim `0|1`. Export: UTF-8
with BOM (for Excel), LF line ends, RFC 4180 quoting, posted rows in the ledger, by date then entry
order. Import accepts BOM or not, LF or CRLF, quoted fields with commas, quotes and newlines; it marks
rows `import` and goes through the same duplicate rules. Not in the contract (this core's choice):
a mixed payment is written `label:amount+label:amount`.

**Rows kept in another currency (2026-12-13).** The amount cell is the amount, one space, and the ISO code:
`9.99 USD`, `-2.5 EUR`, `5000 KRW`. The amount is written in the currency's minor units, with no thousands
separators. The importer reads exactly that form back as a row in that currency with `amount_jpy` and `fx_rate`
null. It does this even if the importing book now has a rate for that month: a rate converts budgets, never rows.
- An unknown code, or more decimals than the currency has, rejects the line.
- A mixed payment on such a line rejects it.
- Yen cells are read as before.
- In preview and held lines, `values` carries `"amount": 9.99, "currency": "USD"`. The `currency` key is present
  only for such lines.

**What a CSV alone does not carry** (export → empty book with the same setup → import gives the same `rows`
documents apart from these; test "CSV round trip: export, fresh book, import…"):
- `row_id`, `purchase_id`, `event_id`, `file_sha256` (the import's own), `flag`, `links`, and the duplicate
  history (including the receipt content keys, so the same receipt photographed again is not recognised).
- `source`: every row comes back as `import`. A fixed row therefore no longer marks its month as posted:
  `fixed_due` lists that month again.
- pending rows (only posted rows are exported).
- the order of rows that share a date.
- the original currency, amount and rate of a foreign row that was **converted** when it was posted: it comes
  back as a JPY row of its yen amount.

### Export for restore: the CSV and its rows.json companion (2026-12-13)
The app's export zip holds two members: the owner's CSV, unchanged and spreadsheet-safe, and `rows.json`. The
companion carries what the CSV cannot.
- **Export:** `{"op":"export_book","bom"?,"from"?,"to"?}` → `{"csv": text, "rows_json": object}`. The `csv` is
  byte-equal to `export_csv` with the same options. `rows_json`:
  ```
  {"format": "chobo-rows-v2",        // v1 before schema v6 (no "artifact" keys, no "artifacts")
   "lines":   [{"line": 2, "date", "currency", "amount_original": "9.99", "amount_jpy": int|null,
                "fx_rate": "150.5"|null, "source", "fixed_item": id|null, "month": "YYYY-MM"|null,
                "event_id": id|null, "file_sha256": hex|null, "artifact": id|null}, …],
   "pending": [{"date", "category" (id), "currency", "amount_original", "amount_jpy", "fx_rate",
                "payment_method" (id), "payment_parts": [{method, amount}]|null, "store", "claim", "note",
                "source", "fixed_item", "month", "event_id", "file_sha256", "artifact"}, …],
   "artifacts": [ARTIFACT, …]}      // v2: the `artifacts` op documents of the exported rows, without rows / derived
  ```
  - **Row ids for linking (2026-12-12).** These two keys are optional and the format stays `chobo-rows-v1`:
    - `event_id` is the book event that made the row, from `intake.event_id`: the app's receipt event
      (`rcpt-<time>-<sha8>`), a manual event or an import event. The rows of a split receipt share it.
    - `file_sha256` is the hash the row stores (`log_row.file_sha256`): the receipt event's `file_sha256`, which
      is the scan image's hash, or the imported file's hash; null if the event gave none.
    - They link the phone's scan folders to book rows in `eval/chobo_eval/private_set.py`.
    - On import, `event_id` is ignored: restored rows belong to the import event, and event ids are never
      reused. `file_sha256` is kept as it was, including null. Without the key (older files), a restored row
      keeps the imported file's hash as before.
  - `lines` has one entry per CSV data line, keyed by the CSV record number (the header is record 1).
  - Amounts and rates are exact decimal **strings**.
  - Pending rows are only in `pending`, never in the CSV, so a spreadsheet of the CSV shows posted spending
    only.
- **Import:** the usual import event, with `file.rows_json` beside `file.csv`. `rows_json` may be the object or
  the member's JSON text.
  - A line keeps its details only if its entry still fits it: same date and yen amount; for a foreign cell,
    the same currency and original amount with no yen amount; for a converted row, the original amount at the
    entry's rate gives the line's yen amount again; a known source; for a fixed row, an item that exists in
    this book.
  - Otherwise the line is imported as plain CSV and counted as `restored_without_details`. A held line keeps
    its entry in its `values.rows_json` and gets the details when it is resolved.
  - Restored details: the source; the fixed link (`fixed_item` + `month`, so `fixed_due` is the same as
    before); and a converted row's currency, original amount and rate (its yen amount is the CSV's). The fixed
    link is skipped when that month is already posted in this book.
  - Pending rows are added as pending rows. One that does not fit this book (unknown category, amounts that
    disagree) refuses the whole import: there is no CSV line to fall back to.
  - The result gains `"details": {"restored", "restored_without_details", "pending"}`. The dry run gives the
    same `details` (it is the import, rolled back; pass15e).
- **Still not carried:** row ids, the event id (see above), links, flags, the duplicate history and receipt content keys, and the order of
  rows that share a date.
- Test: export → fresh book → import with the companion gives identical `rows` documents (apart from ids,
  event_id, file_sha256, flag and links) and identical `fixed_due` for every month. Re-exporting gives the same
  CSV and the same companion, apart from `event_id`, which becomes the import's. A companion without the id keys
  restores the same, and a split receipt's rows all carry its `event_id` and `file_sha256`. Changed entries are counted as `restored_without_details`.

Round trip on the fixtures: identical period documents apart from `by_source`, `flagged`, `deleted_duplicates`,
`rejected`, `pending`.

**Tolerant import (the owner's own sheet).** `chobo_ledger_apply` with `source: "import"` reads
`file.csv` (text) or `file.cells` (rows of cells, e.g. a block taken from a larger sheet), with
`options`: `default_year`, `default_month`, `category_map` / `payment_map` ({label: id}, kept by the app),
`on_reject` (`refuse` = default for a plain CSV: nothing is imported if a line cannot be read; `skip`), `range`
({`row`, `col`, `rows`?, `cols`?}, 1-based sheet coordinates: a block at any offset of a larger grid) and
`dry_run`. Code: `src/store/sheet.{h,cpp}` (pure reader), `Ledger::apply_import` / `import_preview`.
- Header: the first non-empty row; columns found by name in any order after NFKC and removing all
  whitespace, through `data/store/import_aliases.json` (日付; カテゴリ|費目; 金額; 支払方法; 請求; 店舗|購入場所;
  メモ|補足). 請求 and メモ may be missing (= 0 / empty). Unknown columns are ignored and listed
  (`ignored_columns`); two columns for one field, or a missing required one, refuse the file.
- Amounts: `¥`/`￥`/`\`/`円`, thousands commas (groups of three only), full-width digits, negatives as
  `-`, `−`, `△`, `▲` or `(…)`; whole yen only. Dates: `YYYY/MM/DD`, `YYYY-MM-DD`, `YYYY年M月D日`, an optional
  weekday `(火)`; `M/D`, `M月D日` need `default_year`, `D日`/`D` also `default_month` (otherwise the line is
  refused with that reason: no year is ever guessed); era forms (`令和9年1月8日` …) go through the dates
  module. 請求: 1/0, TRUE/FALSE, ○/×, empty. Blank rows are skipped.
- Labels are matched to the book's category set and payment methods by label (NFKC, trimmed), then by
  id, then through the maps. Nothing is created: a line with an unknown label is HELD (`import_hold`,
  outside every figure) and reported in `held` and `unmapped` ({kind: {label: count}}).
  `{"op":"import_resolve","category_map"?,"payment_map"?}` posts the held lines the maps now cover
  (through the normal duplicate rules; undoable); `import_held` lists them; `import_discard {keys}`
  drops them.
- Dry run (`options.dry_run: true`): the import itself, rolled back (pass15e; see "An import never refuses the
  whole file…"): the real result plus `dry_run: true` and `preview` {`same_file_as`, `header_line`, `columns`
  (the column found per field), `rows`: per line `{line, status: ok|held|rejected, reasons, values, category_id,
  payment_method_id, unmapped}`}; a refusal comes back as `will_refuse: true` with the real error in `refusal`.
- The import_file key is the sha256 of the CSV bytes (of the cells' JSON for `cells`), extended by the
  range when one is given, so two blocks of the same file are two imports.
- This core's own export still imports exactly as before (same keys, row ids, outcomes; the result has
  `held` / `unmapped` / `not_imported` / `ignored_columns` only when they apply). Export is unchanged.
- Tests with invented data: `tests/store/test_store.cpp` "sheet reader…" and "tolerant import…".

**Formula-injection guard.** On export, a text cell (category, payment method, store, note) that starts
with `=` `+` `-` `@` TAB or CR gets a leading apostrophe, so a spreadsheet shows it as text instead of
running it. A cell that already starts with an apostrophe followed by one of those characters or by a
second apostrophe gets one too, which makes the guard exactly reversible. Import removes that one
apostrophe from the same four columns and leaves other text (`'tis`) alone. The date, amount and claim
columns are never escaped: a refund stays the number `-500`. Tested: unit cases, export → import →
export byte-equal with hostile store names and notes.

## Backup and restore
- `backup {"path"}`: SQLite's online backup API copies every page of the open book in one step (one
  consistent read snapshot; writers on other connections are not blocked for long, and the copy never
  holds half an event). The copy goes to `<path>.tmp`, must pass `PRAGMA quick_check`, is checkpointed
  so it is a single self-contained file, and is renamed over `<path>`: the target is either the old
  file or the complete new copy. The copy is a normal book (WAL mode) that `chobo_store_open` can open.
- `restore {"path"}`: the file is opened read-only and checked before anything changes: SQLite file,
  `quick_check` ok, `user_version` ≥ 1 with a `meta` table (else `not_a_book`), not newer than this core
  (`schema_too_new`), not the open book itself. Then the file is copied to `<book>.restore-tmp`, opened there
  as a book (the same migrations as open, `run_migrations`: no second path) and checked to be at the latest
  schema; only then the backup API copies the staged book over the open one in one step (the handle stays
  valid). Any failure before that last step leaves the open book untouched. The undo journal travels with the book,
  so after a restore `undo` steps back through the backup's own history; the restore itself is not an
  undo step.
- Tests (`tests/store/test_store.cpp` "backup and restore"): exact state after restore, the copy opens
  on its own, refusals leave the book unchanged (missing file, junk file, plain SQLite file, schema 99,
  self), a v1 backup restored into a v2 core is migrated and its undo still works.

## v1 vs prepared for v1.1
v1: everything above. Prepared, not active: `screenshot` source value, receipt identity columns,
`image_phash`, `shop_alias`, `replace` decision, pending → posted (`set_status`). Not built:
cross-currency duplicate matching, perceptual hashing, overlapping-screenshot row matching, `.xlsx`.
