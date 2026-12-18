/* chobo.h: the C ABI of the chobo core (app-architecture.md, section 5).
 *
 * Rules of the boundary:
 *  - All strings are UTF-8. Every document is JSON. Strings returned through `char** out`
 *    are owned by the caller and released with chobo_free(). The `const char*` returned by
 *    chobo_version(), chobo_spec_hash() and chobo_last_error() are owned by the core.
 *  - Functions return an int status (chobo_status). Details of the last failure on the calling
 *    thread are in chobo_last_error(): JSON {"code", "status", "message", ...}.
 *  - No C++ exception, abort() or assert crosses this boundary on bad input.
 *  - The core never reads the clock or the locale: scan dates and options are always passed in.
 *    Known difference from the Python reference (eval/chobo_eval): there, resolve_receipt_date(today=None)
 *    and check_receipt(today=None) fall back to date.today(); the core has no such default and fails
 *    with CHOBO_ERR_INVALID_INPUT (py_exception ValueError) when the scan date / today is missing.
 *  - Deterministic calls (chobo_dates, chobo_check, chobo_tax, chobo_store_query) are re-entrant.
 *  - Threads: each handle (chobo_t, chobo_store_t) is used from one thread at a time; different handles
 *    may be used from different threads at once (no unsynchronized shared state). chobo_cancel may be called
 *    from any thread. chobo_last_error is per thread (the handle argument is ignored).
 */
#ifndef CHOBO_H
#define CHOBO_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#  if defined(CHOBO_BUILDING_SHARED)
#    define CHOBO_API __declspec(dllexport)
#  else
#    define CHOBO_API
#  endif
#else
#  define CHOBO_API __attribute__((visibility("default")))
#endif

typedef enum chobo_status {
    CHOBO_OK = 0,
    CHOBO_ERR_INVALID_ARGUMENT = 1, /* NULL pointer or similar misuse of the API */
    CHOBO_ERR_INVALID_INPUT = 2,    /* malformed or rejected input JSON (the reference would raise) */
    CHOBO_ERR_UNIMPLEMENTED = 3,    /* declared, not built yet */
    CHOBO_ERR_LIMIT = 4,            /* input exceeds a documented size or work limit */
    CHOBO_ERR_NO_MEMORY = 5,
    CHOBO_ERR_INTERNAL = 6,
    CHOBO_CANCELLED = 7
} chobo_status;

typedef struct chobo_s chobo_t;

/* Progress of a long job, 0..1000 (per mille). Return nonzero to request cancellation. */
typedef int (*chobo_progress_cb)(int per_mille, void* user);
/* One generated token piece: `len` UTF-8 bytes, not NUL-terminated; may end inside a character. */
typedef int (*chobo_token_cb)(const char* piece, int len, void* user);

/* {"core": semver, "llama_build": "b13132" | null, "ort": null, "unicode": "15.0.0", ...} */
CHOBO_API const char* chobo_version(void);
/* sha256 (hex) over the data files compiled into the core (patterns, rule tables, Unicode data). */
CHOBO_API const char* chobo_spec_hash(void);

/* config_json: {"data_dir", "threads", "ctx_size", "gpu_layers"}; all optional in this slice. */
CHOBO_API int  chobo_open(const char* config_json, chobo_t** out);
CHOBO_API void chobo_close(chobo_t*);

/* ---- model runtime (built with CHOBO_WITH_LLAMA; otherwise CHOBO_ERR_UNIMPLEMENTED) ----
 * model_json: {"model": path (required), "model_sha256"?: hex (computed at load if absent; checked if
 *   "verify_sha256": true), "adapter"?: LoRA path (loaded, not applied), "adapter_sha256"?, "n_ctx"?=8192,
 *   "n_batch"?=2048, "n_ubatch"?=512, "n_threads"?=4, "repack"?=false (CPU weight repacking: a second copy of
 *   the weights), "load_mode"?="mmap" (mmap | none | mlock | mmap+mlock), "warmup"?=false,
 *   "state_dir"?: where memory pressure writes saved prompt states, "cache_prompt"?=true (false: no KV
 *   reuse between requests, as llama-server --no-cache-prompt; for byte-equality runs)}.
 * Requests are built and rendered exactly as llama-server (--jinja) does for the harness's requests:
 * extraction runs with the adapter ON when one is configured (else on the base model), chat/tool calls with it
 * OFF; every request sets it explicitly. Results carry "adapter" (file name or null) and "adapter_applied".
 *
 * chobo_extract(lines, opts): lines = OCR lines (strings or {"text"}); opts = {"today": scan date (required),
 *   "rules"?, "min_date"?, "dry_run"?: only build (and render, if a model is loaded) the request,
 *   "content"?: decide on this model reply instead of calling the model, "format"?="fenced" | "bare"
 *   (bare: compact JSON from the first token, no thought channel or fence; docs/llm-runtime.md),
 *   "registration_fallback"?=true (a null registration_number is filled by code from the OCR lines when exactly
 *   one anchored candidate passes the check digit; result keys registration_number_source "model"|"code"|null,
 *   registration_line, registration_candidates; docs/llm-runtime.md), "scan_date"? (the photo's date: the date
 *   guard's window counts from it, else from today), "scan_date_source"?, "alt_ocr"? {"engine", "lines"} (a second
 *   engine's lines), "date_guard"? {weekday?, engines?, max_age_days? (400; null = off), max_future_days? (1)}}.
 *   Result: {"decision": "accept"|"ask", "reasons", "receipt", "check", "date", "date_iso", "date_flagged",
 *   "date_reasons"?, "date_max_age_days"?, "alt_date"? (date guard, docs/llm-runtime.md), "json_valid", "model": turn,
 *   identity}.
 * chobo_chat_turn(turn): turn = {"messages": [...] (system + history, incl. assistant tool_calls and
 *   {"role":"tool","tool_call_id","name"?,"content"} results; the strict tool prompt is added as in the
 *   harness), "strict"?=true, "tools"? (the caller's; default the built-in ones), "tool_choice"?} or
 *   {"request": full OpenAI-style body} or {"template": "household", "categories": [{"id","label"}],
 *   "today", "messages"} (the core's household chat request, data/llm/household_chat.json; see
 *   docs/llm-runtime.md); "mode"?="chat" ("extract" = adapter on), "dry_run"?, "tool_opener"?="grammar", "tool_call_recovery"?="bare_name", "normalize_user_digits"? (template turns),
 *   "stream"?="raw" | "content" (the callback gets only the visible content: no tool-call syntax, no
 *   thinking). The callback gets text pieces (never a partial stop string);
 *   returning nonzero cancels (CHOBO_CANCELLED). Result: {"content", "tool_calls": [{"id", "name", "arguments"}],
 *   "finish_reason", "generated_text" (raw model text), "recovered_call", "usage", "timings", "state_restored", core_version, spec_hash,
 *   llama_build, model_sha256, adapter_sha256}. A reply the chat parser refuses fails with code
 *   "parse_failed" (llama-server answers HTTP 500 for it).
 * chobo_mode_prepare(mode): "extract" | "chat" | {"mode", "messages"? (chat system prompt), "tools"?,
 *   "tool_choice"?, "strict"? (chat: as the turns will send them) | "template", "categories", "state_file"?}:
 *   computes (or imports from state_file, refusing on a model / adapter / prompt-prefix / system+tools key /
 *   llama-build mismatch and then rebuilding) the saved KV state of the mode's fixed prompt prefix; restored at the
 *   start of each request of that mode. chobo_mode_state_export writes it to a file.
 * chobo_cancel: from any thread; cancels the model call running on the handle at that moment
 *   (chobo_mode_prepare, chobo_extract, chobo_chat_turn: CHOBO_CANCELLED), stopping between tokens or
 *   inside a decode (measured < 20 ms on desktop for a prefix decode). A cancel while nothing runs, or one
 *   that races the end of a call, is ignored: it never reaches the next call. Not cancellable:
 *   chobo_model_load (use its progress callback), a state_file import.
 * chobo_memory_pressure: 1 = saved states leave RAM (to state_dir), 2 = adapter unloaded, 3 = model
 *   unloaded; everything is reloaded on the next request that needs it. */
CHOBO_API int  chobo_model_load(chobo_t*, const char* model_json, chobo_progress_cb, void* user);
CHOBO_API int  chobo_model_unload(chobo_t*);
CHOBO_API int  chobo_adapter_load(chobo_t*, const char* name, const char* path);
CHOBO_API int  chobo_ocr(chobo_t*, const char* image_json, char** out_lines_json);
CHOBO_API int  chobo_extract(chobo_t*, const char* ocr_lines_json, const char* opts_json, char** out_json);
CHOBO_API int  chobo_check(chobo_t*, const char* receipt_json, const char* opts_json, char** out_json);
CHOBO_API int  chobo_chat_turn(chobo_t*, const char* turn_json, chobo_token_cb, void* user, char** out_json);
CHOBO_API int  chobo_mode_prepare(chobo_t*, const char* mode);
CHOBO_API int  chobo_mode_state_export(chobo_t*, const char* mode, const char* path);
CHOBO_API int  chobo_store_query(chobo_t*, const char* query_json, char** out_json);
CHOBO_API int  chobo_learn(chobo_t*, const char* correction_json, char** out_json);
CHOBO_API void chobo_cancel(chobo_t*);
CHOBO_API int  chobo_memory_pressure(chobo_t*, int level);
CHOBO_API int  chobo_metrics(chobo_t*, char** out_json);

/* Deterministic date logic (port of eval/chobo_eval/dates.py). Not in the original sketch.
 * input_json: {"op": ..., ...}; ops (all dates are ISO "YYYY-MM-DD", always passed in):
 *   receipt      {"lines", "scan_date", "rules"?="safe", "min_date"?}  -> {"resolution", "offered", "suggested"}
 *   resolve      {"candidates", "scan_date", "rules"?="baseline", "min_date"?, "no_year"?}
 *   find         {"lines", "annotate"?=false, "extended"?=null}
 *   find_no_year {"lines"}
 *   parse        {"text"}            convert {"text", "scan_date", "yy_reiwa"?=false}
 *   line_context {"line"}            relative {"text", "today"}
 *   choice / suggested {"resolution"}
 *   parse_rules / rules_label {"spec"}      yy_window {"scan_date"}      is_iso {"s"}
 * "lines": a string (split on "\n"), or a list of strings / {"text": ...} objects.
 * out_json: canonical JSON (sorted keys, UTF-8, no insignificant whitespace). */
CHOBO_API int  chobo_dates(chobo_t*, const char* input_json, char** out_json);

/* chobo_check (declared above): checks v3b (port of eval/chobo_eval/checks_v3.py, the approved default).
 * receipt_json: the model's answer, any JSON value (a non-object fails the schema like any invalid answer).
 * opts_json: {"text": the OCR text the model was given, "today": ISO date (required: the core never reads
 *   the clock), "min_date"?: ISO (default 2015-01-01), "schema"?: "model" (with date_text) | "parser"
 *   (without), "date_ok"?: bool | null (null: the date check converts date_text), "version"?: "v3b"}.
 * out_json: {"data", "checks": {name: bool}, "normalised", "rates_repaired", "original_rates",
 *   "tax_reading", "tax_inclusive_derived", "tax_computed", "computed_tax", "review_reason", "flag_agrees",
 *   "schema_errors": ["<JSON pointer>:<keyword>", ...] (stable codes; [] when the schema holds)}.
 *   The checks stay booleans; the lines where the total, date and shop were found (and the second reader's
 *   agreement) are in the store op item_suspects' "checked" block.
 * Numbers: a float anywhere, or an integer beyond 10^15, fails with CHOBO_ERR_LIMIT (code "limit").
 * With receipt_json NULL, opts_json is a self-test op of the parts: {"op": printed_amounts |
 *   discount_line_amounts | review_reasons | detect_non_taxable | detect_mixed | tax_amount_printed |
 *   rate_supported | schema_errors, ...}. */

/* Consumption-tax arithmetic (port of eval/chobo_eval/tax.py) in exact integer math:
 * {"op": "div_round", "num", "den", "mode"?="floor"|"half_up"|"ceil"} -> int
 * {"op": "exact_tax", "subtotal", "rate", "inclusive"} -> [num, den] (reduced fraction)
 * {"op": "tax_for", "subtotal", "rate", "inclusive", "mode"?} -> int
 * {"op": "summarize", "items": [{"amount", "tax_rate"}], "inclusive", "mode"?}
 *   -> {"subtotal_8", "tax_8", "subtotal_10", "tax_10", "total"}
 * Integers only, |x| <= 10^15 on input; a result beyond int64 fails with CHOBO_ERR_LIMIT. Negative
 * amounts fail like the reference (py_exception ValueError). */
CHOBO_API int  chobo_tax(chobo_t*, const char* input_json, char** out_json);

/* ---- household store and ledger (slice 4; core/docs/store-and-periods.md) ----
 * One SQLite file per household book; a store handle is independent of chobo_t and must be used from
 * one thread at a time. Rules: jev/docs/household-year-fixture.md. Errors: chobo_last_error() as for
 * every call (codes: invalid_input, invalid_json, not_set_up, duplicate_event, not_found, conflict,
 * nothing_to_undo, constraint, schema_too_new, not_a_book, backup_failed, cannot_open, db_error, limit). Output documents keep the
 * contract's key order (category-set order, payment-method order) and are written like Python's
 * json.dumps(ensure_ascii=False, separators=(",", ":")) without sort_keys.
 * chobo_store_open: {"path": file | ":memory:", "create"?=true, "synchronous"?="full"|"normal",
 *   "pre_migration_backup"?: path}; migrates the schema forward (an older book is first copied to
 *   pre_migration_backup when given). info.schema_opened_from < schema_version: this open migrated. Each call below is one transaction and one undo step.
 * chobo_store_op: {"op": "setup" (book_start, category_set, payment_methods, budgets, fx_rates,
 *   fixed_items: the fixture's own fields; partial documents update; a budget {category, from, monthly} with
 *   monthly null = no budget from that month on (schema 10): periods give budget null, outside the totals) | "info" | "rows" ({"all"?}) |
 *   "outcomes" | "pending_decisions" | "undo" | "undo_list" | "delete_row" {"row_id"} |
 *   "split_row" {"row_id", "parts": [{"category", "weight"}]} | "split_amounts" {"total", "weights"} |
 *   "set_status" {"row_id", "status"} | "fixed_due" {"month"} | "allocate_receipt" | "apply_batch" {"events"} |
 *   "propose_item_rule" {"item_label", "category"} | "export_csv" | "export_book" (csv + rows_json companion) | "import_held" |
 *   "import_resolve" {"category_map"?, "payment_map"?} | "import_discard" {"keys"} | "backup" | "restore" |
 *   (schema 4) "categories" | "rules" {"classifier"?} | "budgets" | "classifiers" | "default_category_set" |
 *   "add_fixed_categories" | "item_suspects" {"receipt", "lines", "alt_ocr"?: {engine, lines}} (pure; items[i].reader agree|differ|not_checked
 *   and .confirmed, "checked": {second_reader, dates, date_count, date, total, shop, items, confirmed}: never "agree"
 *   without alt_ocr) | "find_rows" | "apply_row_edits" | "calculate" | "summary_derive" (pure) |
 *   (schema 6/7) "artifacts" | "artifact_check" | "set_item_category" {"artifact_id", "idx", "category", "at"} |
 *   "move_entries" {"entries", "category", "at"} | "query_entries" {"level", "filters", "sort", "page"} |
 *   "artifact_photo" {"artifact_id", "present"} (not undoable) | "orphan_photos" | "migrate" | "migration_status" |
 *   "fill_sources" {"limit"?}; open option "defer_migration"; export_book option "lines": masked|full|none |
 *   (schema 8) "duplicate_groups" {"stage": 1} | "duplicates_remove_exact" {"at"?} |
 *   "duplicates_resolve" {"key", "action": same|separate|later, "at"?} | "remove_rows" {"row_ids", "at"?} |
 *   "mask_lines" {"lines"} (pure) |
 *   "classify" {"receipt": {store, lines?, date?, total?, items: [{name, amount, tax_rate}], discount?}, "memory"?=true} |
 *   "propose_rule" {"args": propose_category_rule arguments, "created"?, "rule_id"?, "origin"?="chat", "include_user"?} ->
 *   {op, valid, problems, rule, explanation, needs_category, would_change (exactly the rows apply_to_past will change),
 *   would_skip {user, import, migrated, split_receipts} (all ROWS): matched rows == len(would_change) + sum(would_skip),
 *   would_skip_purchases {user, import, migrated, split_receipts} (distinct purchases, for sentences),
 *   split_purchases (alias of would_skip_purchases.split_receipts)}
 *   (op remove: {rule_ids}); nothing is
 *   written: the app applies the rule (and needs_category first) as events after the user confirms}.
 *   setup also takes "classifier" (a data/classifiers name, e.g. "household": receipts get a classification,
 *   periods get by_group), "user_rules", and an optional "parent" on each category.
 *   setup policies: "duplicates": count (default: everything counts on arrival) | hold (v1 rules);
 *   "rule_include_user": false (default: apply_to_past skips rows of origin user / import / migrated, result
 *   skipped {user, migrated, import} and skipped_user) | true. An import of our own export restores held rows
 *   (rows_json.held) and holds nothing else; in count mode no import line is held.
 *   Imports (source "import"): file {"csv"} or {"cells"}, options {default_year, default_month, category_map,
 *   payment_map, on_reject: refuse|skip, range {row, col, rows?, cols?}, dry_run, apply_settings (pass15f: file.settings,
 *   the export's book-settings.json, is brought into the book first, same transaction and undo step; pass15g: a file's
 *   category delete applies only where the book does not use the category unless settings_deletes: "force"; the
 *   effects are in the result's "settings": categories_added/_deleted, deletes_skipped [{id, reason}], rows_refiled,
 *   budgets_added/_replaced/_removed, payment_methods_added, fixed_items_added, rules_added)};
 *   with rows.json each lines[i] / held[i] has details true|false; see store-and-periods.md.
 *   An import never refuses our own export for one entry: what is left out is listed in "not_imported":
 *   [{location: {file: csv, line} | {file: rows_json, section, index}, code, reason}] (codes in
 *   store-and-periods.md). A dry run is the import itself, rolled back: the real result plus "dry_run": true and
 *   "preview" {same_file_as, header_line, columns, rows}; where the real run refuses, {dry_run, will_refuse: true,
 *   refusal: the real run's last_error {status, code, message}, not_imported, preview?} with rc 0. The dry run
 *   answers for the options it is given: send the real import the same event less dry_run (same on_reject).
 * chobo_ledger_apply: one event in the fixture's format (receipt | manual | import | fixed) ->
 *   {"event_id", "outcome", "duplicate_of", "lines"? (imports), "decisions_needed": [{"key", "candidate",
 *   "choices"}], "classification"? (receipts, books with a classifier)}. A possible duplicate is held out of
 *   every figure until chobo_ledger_decide is called. Schema 4 adds source "category" (op add | rename | move |
 *   delete, "category": {...}) and source "rule" (op add {"rule"} | remove {"rule_id"} | apply_to_past
 *   {"rule_id", "user_decision"?, "include_user"?}); apply_to_past without user_decision returns outcome "needs_confirmation"
 *   with the would_change list in decisions_needed (choices accept | decline).
 * chobo_ledger_decide: {"key", "decision": "keep" | "delete" | "replace" (duplicates) | "accept" | "decline"
 *   (apply_to_past), "include_user"? (apply_to_past), "at"?}.
 * chobo_ledger_period: {"kind": month | quarter | quarter_to_date | year_to_date | year, "start", "end",
 *   "as_of"?, "convert"?=false, "with_fixed"?=false} -> the period document (contract sections 6-7). Without
 *   convert, currencies are kept apart: the yen figures count JPY rows only and foreign rows are listed in
 *   other_currencies; "convert": true gives the contract's document. with_fixed adds the fixed-cost blocks
 *   (docs/store-and-periods.md).
 * chobo_store_export_csv: opts {"bom"?=true, "from"?, "to"?} -> CSV text (owner's log layout). Text cells
 *   starting with = + - @ TAB or CR get a leading apostrophe (formula-injection guard); the amount column
 *   stays a plain number. Import strips that apostrophe again.
 * chobo_store_backup: {"path"} -> {"path", "schema_version", "bytes", "pages"}: a consistent copy of the
 *   book (SQLite online backup API) written to <path>.tmp, checked and renamed over <path>.
 * chobo_store_restore: {"path"} -> {"path", "schema_from", "schema_version"}: replaces the open book's
 *   content with the backup. Refused, with the book unchanged: not a chobo book / fails quick_check
 *   ("not_a_book"), newer schema ("schema_too_new"), the open book itself (invalid_input). An older
 *   schema is migrated forward. Also available as chobo_store_op {"op": "backup" | "restore", "path"}. */
typedef struct chobo_store_s chobo_store_t;
CHOBO_API int  chobo_store_open(const char* config_json, chobo_store_t** out);
CHOBO_API void chobo_store_close(chobo_store_t*);
CHOBO_API int  chobo_store_op(chobo_store_t*, const char* op_json, char** out_json);
CHOBO_API int  chobo_ledger_apply(chobo_store_t*, const char* event_json, char** out_json);
CHOBO_API int  chobo_ledger_decide(chobo_store_t*, const char* decision_json, char** out_json);
CHOBO_API int  chobo_ledger_period(chobo_store_t*, const char* spec_json, char** out_json);
CHOBO_API int  chobo_store_export_csv(chobo_store_t*, const char* opts_json, char** out_csv);
CHOBO_API int  chobo_store_backup(chobo_store_t*, const char* opts_json, char** out_json);
CHOBO_API int  chobo_store_restore(chobo_store_t*, const char* opts_json, char** out_json);

/* ---- password-protected export container (docs/export-container.md) ----
 * op_json: {"op": "probe", "path"} -> {"protected": false} | {"protected": true, "supported", "version",
 *            "kdf": {"name": "argon2id", "m_kib", "t", "p"} | null}   (no password needed; may be NULL)
 *          {"op": "encrypt", "in", "out"} -> {"out", "bytes_in", "bytes_out"}
 *          {"op": "decrypt", "in", "out"} -> {"out", "bytes"}
 * password: UTF-8 bytes (not NUL-terminated; password_len bytes), normalised to NFC; never stored, logged or
 * returned; the core's copies are wiped. Empty -> code "empty_password". A wrong password and a damaged or
 * altered file give the same error: CHOBO_ERR_INVALID_INPUT, code "wrong_password_or_damaged". A file that is
 * not a container: code "not_protected". Output is written to "<out>.tmp" and renamed; on any failure "out"
 * is untouched and no partial output remains. Files are streamed in 64 KiB chunks. */
CHOBO_API int  chobo_container(const char* op_json, const char* password, size_t password_len, char** out_json);

/* JSON {"code", "status", "message", "py_exception"?} of the last failure on this thread, or "{}". */
CHOBO_API const char* chobo_last_error(chobo_t*);
CHOBO_API void chobo_free(char*);

#ifdef __cplusplus
}
#endif
#endif /* CHOBO_H */
