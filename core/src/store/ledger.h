// The household book over one SQLite file: setup (category sets, payment methods, budgets, rates,
// fixed items), event intake with duplicate protection and explicit user decisions, the undo
// journal, the period engine and CSV export. Rules: docs/household-year-fixture.md (the contract);
// overview: docs/store-and-periods.md.
#pragma once

#include <map>
#include <set>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "store/db.h"
#include "store/json_out.h"
#include "store/money.h"
#include "util/pyjson.h"

namespace chobo::store {

struct Row {
    std::string row_id, purchase_id, date, category, currency;
    int64_t amount_minor = 0, amount_jpy = 0;
    std::string fx_rate;  // exact decimal text, "" for JPY
    bool no_rate = false;  // a foreign row posted without a rate: kept in its own currency, amount_jpy NULL (schema v5)
    std::string payment_method;
    std::vector<std::pair<std::string, int64_t>> parts;  // mixed payments
    std::string store, note, status = "posted";
    bool claim = false;
    std::vector<std::pair<std::string, std::string>> links;  // (type, row)
    std::string file_sha256;
    std::string artifact_id;  // schema v6: the artifact the row is a view of ("" = the intake's own)
};

struct Book {  // setup as read from the database for one call
    std::string book_start, set_id;
    std::vector<std::pair<std::string, std::string>> categories;  // (id, label) in set order
    std::vector<std::pair<std::string, std::string>> methods;     // (id, label) in list order
    std::map<std::string, int> currency_digits;
    // v4: the category tree (categories above are in tree pre-order: roots by position, then children)
    std::map<std::string, std::optional<std::string>> parent;  // live category -> parent
    std::map<std::string, std::string> alias;                   // deleted category -> reassignment target
    std::string classifier;  // the book's classifier ("" = none: no classification, no by_group; v1 output)
    std::string resolve(const std::string& c) const;            // follows alias (transitively)
    std::vector<std::string> order() const;                     // ids in pre-order
    std::vector<std::string> children(const std::string& c) const;
    std::vector<std::string> subtree(const std::string& c) const;  // c, then its descendants in pre-order
};

OJ default_category_set_doc();
bool include_user_of(const J& in, bool book_default);  // apply-to-past: the call's include_user, else the book's  // op default_category_set: household-v1 with the fixed-cost group

class Ledger {
public:
    // opts: {"create"?: true, "schema_target"?: n (tests: stop migrations at version n),
    //        "synchronous"?: "full" | "normal",
    //        "pre_migration_backup"?: path (an older book is first copied there, as `backup` does, then migrated)}
    Ledger(const std::string& path, const J& opts);

    OJ op(const J& in);              // chobo_store_op
    OJ apply(const J& event);        // chobo_ledger_apply
    OJ decide(const J& decision);    // chobo_ledger_decide
    OJ period(const J& spec);        // chobo_ledger_period
    std::string export_csv(const J& opts, OJ* lines = nullptr);  // lines: the rows.json entry of each data line
    OJ export_book(const J& opts);  // op export_book: {"csv", "rows_json"} (docs/store-and-periods.md "Export for restore")
    OJ backup(const J& in);   // {"path"}: consistent copy (online backup API), written via <path>.tmp + rename
    OJ restore(const J& in);  // {"path"}: replace the book's content; refuses newer schemas, migrates older
    Db& db() { return db_; }
    void set_raw(const char* text) { raw_ = text ? text : ""; }  // the call's JSON text (key order of rule records)

private:
    Db db_;
    int opened_from_ = 0;
    bool batch_ = false;  // inside apply_batch: one undo action for all its events  // schema version found at open (before migrations); 0: a new file
    std::string raw_;
    OJ raw_ordered(const J& parsed);  // raw_ as ordered JSON when it is the same document as `parsed`

    Book book();
    int run_migrations(int target, const J& backup_path);  // returns the version before
    OJ migrate_op(const J& in);
    OJ migration_status();
    OJ fill_sources_op(const J& in);
    OJ setup(const J& in);
    OJ undo();
    OJ rows_doc(const J& in);
    OJ outcomes_doc();
    OJ payment_methods_doc();
    OJ update_row(const J& in);
    OJ find_rows(const J& in);        // chat: search live rows (docs/store-and-periods.md "Find and edit from chat")
    OJ apply_row_edits(const J& in);  // chat: the confirmed proposals, at most kMaxRowEdits rows, one undo step
    OJ info();
    Row parse_row(const Book& b, const J& r, const std::string& event_id, size_t idx);
    void finish_row(const Book& b, Row& row);
    OJ accept(const Book& b, const std::string& key, const std::string& event_id, std::optional<int64_t> line,
              const std::string& source, const std::string& received, std::vector<Row> rows, const J& extra,
              const std::string& artifact_kind = "");  // "" = from the source
    OJ apply_import(const Book& b, const J& ev, const std::string& eid, const std::string& received);
    OJ import_preview(const J& ev);
    OJ import_dry_run(const J& ev);  // the real import in a rolled-back savepoint (pass15e)
    bool import_settings_of(const J& ev);  // options.apply_settings (pass15f)
    OJ import_settings(const J& ev, const std::string& eid, const std::string& received);  // the effects (pass15g)
    // a receipt event's item_categories: the single row becomes one row per category (allocate.h)
    std::vector<Row> split_by_items(const Book& b, const J& ev, std::vector<Row> rows, OJ& doc);
    OJ receipt_preview(const J& ev);  // options.dry_run on a receipt event with item_categories
    OJ apply_batch(const J& in);      // op apply_batch: several events, one undo action
    OJ add_fixed_categories(const J& in);  // op add_fixed_categories: the fixed-cost group into an existing book
    static bool fixed_category(const Book& b, const std::string& id);  // in the group fixed_costs (or that group)
    OJ propose_item_rule(const J& in);
    // rows.json companion of an import (file.rows_json): the detail of a CSV line when it still matches it
    struct Detail {
        std::string currency, fx_rate, source, fixed_item, month;
        std::string file_sha256;  // the row's scan / source file, kept through export and import (event_id is not)
        bool has_file = false;    // the entry has the key (null = the row had none); absent: the imported file's hash
        int64_t minor = 0;
    };
    std::optional<Detail> companion_match(const Book& b, const J& entry, const std::string& date, const std::string& currency,
                                          int64_t amount) noexcept;
    void apply_detail(Row& r, const Detail& d);
    void link_fixed(const Detail& d, const std::string& row_id);
    std::vector<Row> companion_pending(const Book& b, const J& comp, const std::string& eid, std::vector<Detail>& details,
                                       const std::string& section = "pending", std::vector<size_t>* index = nullptr,
                                       OJ* not_imported = nullptr);
    OJ import_held_doc();
    OJ import_resolve(const J& in);
    OJ import_discard(const J& in);
    void fixed_blocks(OJ& doc, const Book& b, const std::vector<std::string>& months, const std::string& lo_s,
                      const std::string& hi_s, bool convert, std::map<std::string, i128>& outside, i128& total_budget);
    OJ fixed_items_doc();
    OJ fixed_item_delete(const J& in);
    Row fixed_row(const Book& b, const std::string& item, const std::string& month, const std::string& eid);
    void insert_row(const Row& r, const std::string& intake_key, const std::string& source, const std::string& state,
                    bool flagged, const std::string& at);
    int64_t next_seq();
    bool hold_duplicates();    // meta duplicates = hold (the fixture contract's v1 rules); default count
    bool rule_include_user();  // meta rule_include_user: apply-to-past also moves rows the user filed (default false)

    // ---- duplicates stage 1 (store/duplicates.cpp; docs/store-and-periods.md "Duplicates (stage 1)")
    OJ duplicate_groups(const J& in);
    OJ duplicates_remove_exact(const J& in);
    OJ duplicates_resolve(const J& in);
    OJ remove_rows(const J& in);
    int64_t remove_live_rows(const std::vector<std::string>& row_ids, const std::string& at);  // amount leaving the totals
    void restore_separate(const J& comp, const std::map<std::string, std::string>& joined);  // rows.json import
    void begin_action(const std::string& label, const std::string& at);
    OJ split_row(const J& in);
    OJ delete_row(const J& in);

    // ---- categories, rules, classification (store/categories.cpp)
    J receipt_input(const J& ev, const std::vector<Row>& rows);     // classifier input of a receipt event
    OJ classify_input(const Book& b, const J& input, bool memory,     // the full classifier result
                      const std::string& without = "", const J* extra_rule = nullptr);
    OJ apply_book_event(const Book& b, const J& ev, const std::string& eid, const std::string& received);
    OJ category_event(const Book& b, const std::string& op, const J& c);
    OJ rule_add(const Book& b, J rule, const OJ& ordered);
    OJ would_change(const Book& b, const J& rule, std::set<std::string>* split_purchases = nullptr, int64_t* hand_filed = nullptr,
                    std::set<std::string>* hand_purchases = nullptr);
    OJ protect(const OJ& wc, std::map<std::string, int64_t>& skipped,
               std::map<std::string, std::set<std::string>>* by_purchase = nullptr);
    void preview_lists(const Book& b, const J& rule, bool include_user, OJ& all, OJ& wc, OJ& would_skip,
                       std::map<std::string, int64_t>& skipped, OJ* fixed_part = nullptr);
    std::string history_origin(const std::string& intake_key, const std::string& source, const std::string& kind,
                               const std::string& category, const std::vector<std::string>& row_ids);
    void repair_migrated_origins();
    void reassign_category_in_artifacts(const std::string& from, const std::string& to);
    std::optional<std::map<std::string, std::string>> rule_moves_;  // migration: row -> the category apply-to-past moved it to
    std::optional<std::map<int64_t, std::string>> arrival_cat_;      // migration: log_row rowid -> its oldest journaled category
    std::optional<std::set<int64_t>> journal_rows_;                  // migration: rows whose insertion the journal holds
    std::optional<std::set<std::string>> edit_events_;               // migration: rows with an update_row event
    bool edits_attributable_ = true;                                 // migration: every update_row event names its row
    OJ refused_lines_ = OJ::array();                                 // apply_import: the lines of an on_reject refusal
    OJ last_ws_purchases_ = OJ::object();                            // preview_lists: would_skip_purchases of the last preview
    OJ apply_changes(const OJ& wc, const std::string& at, bool include_user, std::map<std::string, int64_t>& skipped);
    OJ decide_book_event(const std::string& key, const std::string& dec, const std::string& at, bool include_user);
    OJ categories_doc();
    OJ rules_doc(const J& in);
    OJ classify_op(const J& in);
    OJ propose_rule(const J& in);
    void store_user_rules(const J& rules, const OJ& ordered);
    std::vector<OJ> user_rules();  // in book order
    bool event_known(const std::string& eid);
    bool v4();  // schema >= 4 (tests can stop migrations early: schema_target)

    // ---- artifacts and items, schema v6 step 1 (store/artifacts.cpp; docs/store-and-periods.md "Artifacts and items")
    bool unalloc_ = false;    // schema >= 7: the adjustment kind 'unallocated' exists
    bool art_ = false;        // schema >= 6 and the touched-artifact triggers are installed
    void artifacts_ready();   // TEMP table + TEMP triggers on log_row collecting the artifacts a call touched
    void drop_artifact_triggers();
    void create_artifact(const std::string& key, const std::string& kind, const std::string& received, const std::vector<Row>& rows);
    void enrich_receipt(const Book& b, const std::string& key, const J& ev, bool one_category, const std::string& own_category,
                        const OJ& classification);
    OJ fill_sources(const std::string& id, bool write = true);   // item price_lines / name_lines and artifact.sources from the lines
    void reconcile_touched();                   // Db::before_commit: reconcile every artifact the transaction touched
    void reconcile(const Book& b, const std::string& id);
    void backfill_artifacts();                  // migration v5 -> v6: the artifacts of the existing purchases
    void backfill_unallocated();                // migration v6 -> v7: the artifacts' unallocated remainders
    OJ artifacts_doc(const J& in);
    OJ artifact_doc(const std::string& id, bool for_export);
    OJ artifact_check();
    OJ export_artifacts(const std::vector<std::string>& ids, const std::string& lines = "masked");  // rows.json v2 "artifacts"
    struct ArtLink {
        std::string exported, row_id, artifact;  // rows.json artifact id, the imported row, its own new artifact
    };
    // exported artifact id -> the artifact that holds its rows now
    std::map<std::string, std::string> restore_artifacts(const Book& b, const J& comp, const std::vector<ArtLink>& links,
                                                         std::vector<std::pair<size_t, std::string>>* bad = nullptr,
                                                         const std::map<std::string, std::string>& file_deleted = {});

    // ---- item edits, schema v6 step 2 (store/artifacts.cpp; docs/store-and-periods.md "Item edits and the query op")
    using CatAmounts = std::vector<std::pair<std::string, int64_t>>;  // category -> amount, in order
    CatAmounts live_parts(const std::string& artifact);
    CatAmounts derived_parts(const std::string& artifact);           // derive(A), row edits included                // the artifact's live rows per category
    static void append_moves(OJ& out, const CatAmounts& before, const CatAmounts& after);
    bool sole_row_of(const std::string& artifact, const std::string& row_id, const std::string& category);
    void move_items(const std::string& artifact, const std::string& from, const std::string& to, bool by_rule);
    void set_item(const std::string& artifact, int64_t idx, const std::string& from, const std::string& to);
    void check_editable(const std::string& artifact);
    void rebuild_rows(const std::string& artifact, const std::string& at);  // live rows := derive(A)
    OJ set_item_category(const J& in);
    OJ artifact_photo(const J& in);  // schema v7: whether the photo file is kept (never undone)
    OJ orphan_photos();
    OJ move_entries(const J& in);

    // ---- the query op (store/query.cpp)
    OJ query_entries(const J& in);
};

}  // namespace chobo::store
