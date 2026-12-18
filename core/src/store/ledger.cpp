#include "store/ledger.h"
#include "store/allocate.h"
#include "store/item_suspects.h"
#include "store/calc.h"

#include <functional>
#include <tuple>

#include <algorithm>
#include <optional>
#include <set>

#include "chobo.h"
#include "dates/civil.h"
#include "sqlite3.h"
#include "store/csv.h"
#include "store/money.h"
#include "store/schema.h"
#include "store/sheet.h"
#include "store/text.h"
#include "store/args.h"
#include "store/classifier.h"

namespace chobo::store {
using namespace args;
namespace {

constexpr int kDupWindowDays = 3;

struct Intake {
    std::string key, event_id, kind, source, received, outcome;
    std::optional<int64_t> line;
    std::optional<std::string> purchase_date, count_date, duplicate_of, file_sha256, receipt_key;
    std::optional<int64_t> purchase_day, total;
    std::string store_key;
    bool in_ledger = false;
    std::optional<std::string> rid_shop, rid_datetime, rid_number;
    std::optional<int64_t> rid_total;
};

void insert_intake(Db& db, int64_t seq, const Intake& x) {
    Stmt s(db,
           "INSERT INTO intake(key,seq,event_id,line,kind,source,received,purchase_date,purchase_day,count_date,outcome,"
           "duplicate_of,decision,in_ledger,total,store_key,file_sha256,receipt_key,rid_shop,rid_datetime,rid_total,rid_number)"
           " VALUES(?,?,?,?,?,?,?,?,?,?,?,?,NULL,?,?,?,?,?,?,?,?,?)");
    s.args(x.key, seq, x.event_id, x.line, x.kind, x.source, x.received, x.purchase_date, x.purchase_day, x.count_date,
           x.outcome, x.duplicate_of, x.in_ledger, x.total, x.store_key, x.file_sha256, x.receipt_key, x.rid_shop,
           x.rid_datetime, x.rid_total, x.rid_number)
        .run();
}

OJ null_or(const std::optional<std::string>& s) { return s ? OJ(*s) : OJ(nullptr); }

}  // namespace

// ---------------------------------------------------------------- open

Ledger::Ledger(const std::string& path, const J& opts) : db_(path, !opts.is_object() || opts.value("create", true)) {
    // WAL: readers never block the writer and a crash mid-transaction leaves the last committed state.
    // synchronous=FULL: a committed event survives power loss too (NORMAL would only survive app crashes).
    db_.exec("PRAGMA journal_mode=WAL");
    std::string sync = opts.is_object() ? opts.value("synchronous", std::string("full")) : "full";
    if (sync != "full" && sync != "normal") invalid("synchronous must be full or normal");
    db_.exec("PRAGMA synchronous=" + sync);
    db_.exec("PRAGMA foreign_keys=ON");
    int target = opts.is_object() ? opts.value("schema_target", 0) : 0;
    opened_from_ = schema_version(db_);
    // a book written by a newer core is refused on every open, deferred or not (round 7: a deferred open used to read
    // it as if it were this core's schema, e.g. a null budget as 0, and accepted writes)
    if (opened_from_ > schema_latest())
        fail_code(CHOBO_ERR_INVALID_INPUT, "schema_too_new",
                  "database schema " + std::to_string(opened_from_) + " is newer than this core (" + std::to_string(schema_latest()) + ")");
    // defer_migration: an existing older book opens at its own version (usable as it is); the app runs the op
    // `migrate` off the launch path. A new file is always created at the latest version.
    const bool defer = opts.is_object() && opts.value("defer_migration", false) && opened_from_ >= 1;
    if (!defer) run_migrations(target, opts.is_object() && opts.contains("pre_migration_backup") ? opts["pre_migration_backup"] : J());
    unalloc_ = schema_version(db_) >= 7;
    if (schema_version(db_) >= 6) artifacts_ready();
    db_.before_commit = [this] { reconcile_touched(); };  // every call that changed rows keeps its artifacts consistent
}

// The pending migrations, each in one transaction (a killed migration leaves the book at its last version). The app's
// snapshot (pre_migration_backup) is taken first, from the unmigrated file, only when a migration will run.
int Ledger::run_migrations(int target, const J& backup_path) {
    const int from = schema_version(db_);
    if (!backup_path.is_null()) {
        if (!backup_path.is_string()) invalid("pre_migration_backup must be a path");
        if (from >= 1 && from < schema_latest() && (target <= 0 || from < target)) backup(J{{"path", backup_path}});
    }
    migrate(db_, target, [this](int v) {
        if (v == 6) backfill_artifacts();                     // the artifacts of the existing purchases
        if (v == 7) unalloc_ = true, backfill_unallocated();  // their remainders
        if (v == 9) repair_migrated_origins();                // origins from the history (books migrated before)
    });
    return from;
}

// {"op":"migrate", "pre_migration_backup"?}: runs what a book opened with defer_migration still needs ->
// {schema_from, schema_version, migrated}. Not an undo step.
OJ Ledger::migrate_op(const J& in) {
    const int from = run_migrations(0, in.contains("pre_migration_backup") ? in["pre_migration_backup"] : J());
    unalloc_ = schema_version(db_) >= 7;
    if (schema_version(db_) >= 6 && !art_) artifacts_ready();
    return OJ{{"schema_from", from}, {"schema_version", schema_version(db_)}, {"migrated", from != schema_version(db_)}};
}

// {"op":"migration_status"} -> {schema_version, schema_latest, pending, sources_pending}: sources_pending = artifacts
// whose line sources are not computed yet (the migration leaves them to the op fill_sources).
OJ Ledger::migration_status() {
    const int v = schema_version(db_);
    const int64_t n = v >= 6 ? scalar_i64(db_, "SELECT count(*) FROM artifact WHERE sources='{}' AND lines<>'[]'") : 0;
    return OJ{{"schema_version", v}, {"schema_latest", schema_latest()}, {"pending", v < schema_latest()}, {"sources_pending", n}};
}

// {"op":"fill_sources", "limit"? (default 200)}: computes the line sources of up to `limit` artifacts that have none
// yet (after a migration) -> {filled, remaining}. Run it in the background until remaining is 0. Not an undo step.
OJ Ledger::fill_sources_op(const J& in) {
    if (!art_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "fill_sources needs schema 6");
    const int64_t limit = in.contains("limit") && !in["limit"].is_null() ? req_int(in, "limit") : 200;
    if (limit < 1) invalid("fill_sources: limit must be at least 1");
    std::vector<std::string> ids;
    {
        Stmt s(db_, "SELECT id FROM artifact WHERE sources='{}' AND lines<>'[]' ORDER BY rowid LIMIT ?");
        s.args(limit);
        while (s.step()) ids.push_back(s.text(0));
    }
    if (!ids.empty()) {
        Tx tx(db_);
        const int64_t action = scalar_i64(db_, "SELECT coalesce(max(id),0)+1 FROM undo_action");
        Stmt(db_, "INSERT INTO undo_action(id,label,at) VALUES(?,'fill_sources',NULL)").args(action).run();
        for (const auto& id : ids) fill_sources(id);
        Stmt(db_, "DELETE FROM undo_log WHERE action=?").args(action).run();
        Stmt(db_, "DELETE FROM undo_action WHERE id=?").args(action).run();
        tx.commit();
    }
    return OJ{{"filled", int64_t(ids.size())},
              {"remaining", scalar_i64(db_, "SELECT count(*) FROM artifact WHERE sources='{}' AND lines<>'[]'")}};
}

Book Ledger::book() {
    Book b;
    {
        Stmt s(db_, "SELECT key, value FROM meta WHERE key IN ('book_start','active_set','classifier')");
        while (s.step()) (s.text(0) == "book_start" ? b.book_start : s.text(0) == "active_set" ? b.set_id : b.classifier) = s.text(1);
    }
    {
        // the tree in pre-order: roots by position, each followed by its children's subtrees (contract §6)
        std::vector<std::tuple<std::string, std::string, std::optional<std::string>>> live;  // position order
        Stmt s(db_, v4() ? "SELECT id, label, parent, deleted_to FROM category WHERE set_id=? ORDER BY ord, id"
                         : "SELECT id, label, NULL, NULL FROM category WHERE set_id=? ORDER BY ord, id");
        s.args(b.set_id);
        while (s.step()) {
            if (auto to = s.opt_text(3)) b.alias[s.text(0)] = *to;
            else live.emplace_back(s.text(0), s.text(1), s.opt_text(2));
        }
        for (const auto& [id, label, parent] : live) b.parent[id] = parent;
        for (auto& [id, label, parent] : live)
            if (parent && !b.parent.count(*parent)) b.parent[id] = parent = std::nullopt;  // never: a dangling parent is a root
        std::vector<std::string> stack;
        std::function<void(const std::optional<std::string>&, size_t)> walk = [&](const std::optional<std::string>& p, size_t depth) {
            if (depth > live.size()) return;
            for (const auto& [id, label, parent] : live)
                if (b.parent[id] == p) {
                    b.categories.emplace_back(id, label);
                    walk(id, depth + 1);
                }
        };
        walk(std::nullopt, 0);
    }
    {
        Stmt s(db_, "SELECT id, label FROM payment_method ORDER BY ord, id");
        while (s.step()) b.methods.emplace_back(s.text(0), s.text(1));
    }
    {
        Stmt s(db_, "SELECT code, minor_digits FROM currency");
        while (s.step()) b.currency_digits[s.text(0)] = int(s.i64(1));
    }
    return b;
}

bool Ledger::hold_duplicates() {
    Stmt s(db_, "SELECT value FROM meta WHERE key='duplicates'");
    return s.step() && s.text(0) == "hold";
}

bool Ledger::rule_include_user() {
    Stmt s(db_, "SELECT value FROM meta WHERE key='rule_include_user'");
    return s.step() && s.text(0) == "1";
}

int64_t Ledger::next_seq() { return scalar_i64(db_, "SELECT coalesce(max(seq),0)+1 FROM intake"); }

void Ledger::begin_action(const std::string& label, const std::string& at) {
    if (batch_) return;  // apply_batch opened the one action of the batch
    Stmt s(db_, "INSERT INTO undo_action(id,label,at) VALUES((SELECT coalesce(max(id),0)+1 FROM undo_action),?,?)");
    s.args(label, at).run();
}

// ---------------------------------------------------------------- setup

OJ Ledger::setup(const J& in) {
    Tx tx(db_);
    begin_action("setup", opt_str(in, "at"));
    auto meta = [&](const std::string& k, const std::string& v) {
        Stmt(db_, "INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value")
            .args(k, v)
            .run();
    };
    if (in.contains("base_currency") && opt_str(in, "base_currency") != "JPY") invalid("base_currency must be JPY in v1");
    // duplicates (2026-12-13, docs/store-and-periods.md "Duplicates (stage 1)"): "count" (default: scans, manual and chat
    // entries always count; duplicates are found later by duplicate_groups) or "hold" (the fixture contract's v1 rules:
    // the same receipt is rejected, a possible duplicate is held for keep / delete). Import lines are held either way.
    if (in.contains("duplicates") && !in["duplicates"].is_null()) {
        const std::string& p = req_str(in, "duplicates");
        if (p != "count" && p != "hold") invalid("duplicates must be count or hold");
        meta("duplicates", p);
    }
    // rule_include_user: the book's default for apply-to-past on rows the user filed himself (false: they are skipped)
    if (in.contains("rule_include_user") && !in["rule_include_user"].is_null()) {
        if (!in["rule_include_user"].is_boolean()) invalid("rule_include_user must be a boolean");
        meta("rule_include_user", in["rule_include_user"].get<bool>() ? "1" : "0");
    }
    if (in.contains("book_start")) {
        const std::string& bs = req_str(in, "book_start");
        date_of(bs, "book_start");
        meta("book_start", bs);
    }
    if (in.contains("category_set")) {
        const J& cs = in.at("category_set");
        const std::string& sid = req_str(cs, "id");
        Stmt(db_, "INSERT INTO category_set(id,label) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET label=excluded.label")
            .args(sid, opt_str(cs, "label"))
            .run();
        int64_t ord = 0;
        for (const J& c : opt_arr(cs, "categories")) {
            if (!valid_category_id(req_str(c, "id"))) invalid("category id must be lower-case [a-z0-9_]: " + req_str(c, "id"));
            std::optional<std::string> parent;  // v4: optional parent (any depth)
            if (c.contains("parent") && !c["parent"].is_null()) parent = req_str(c, "parent");
            if (!v4()) {
                if (parent) invalid("category parents need schema 4");
                Stmt(db_, "INSERT INTO category(set_id,id,label,ord) VALUES(?,?,?,?) ON CONFLICT(set_id,id) DO UPDATE SET "
                          "label=excluded.label, ord=excluded.ord")
                    .args(sid, req_str(c, "id"), req_str(c, "label"), ++ord)
                    .run();
                continue;
            }
            Stmt(db_, "INSERT INTO category(set_id,id,label,ord,parent) VALUES(?,?,?,?,?) ON CONFLICT(set_id,id) DO UPDATE SET "
                      "label=excluded.label, ord=excluded.ord, parent=excluded.parent")
                .args(sid, req_str(c, "id"), req_str(c, "label"), ++ord, parent)
                .run();
        }
        if (v4()) {
            Stmt s(db_, "SELECT id, parent FROM category WHERE set_id=? AND parent IS NOT NULL AND parent NOT IN "
                        "(SELECT id FROM category WHERE set_id=?1 AND deleted_to IS NULL)");
            s.args(sid);
            if (s.step()) invalid("category " + s.text(0) + ": parent " + s.text(1) + " is not in the set");
        }
        meta("active_set", sid);
        Book t = book();
        if (t.categories.size() != t.parent.size()) invalid("category_set: the parents form a cycle");
    }
    if ((in.contains("classifier") || in.contains("user_rules")) && !v4()) invalid("classifier and user_rules need schema 4");
    if (in.contains("classifier") && !in["classifier"].is_null()) {  // v4: the book's classifier (data file name)
        const std::string& cl = req_str(in, "classifier");
        clf::Classifier::get(cl);  // must exist
        meta("classifier", cl);
    }
    if (in.contains("user_rules")) {
        OJ raw = raw_ordered(in);
        store_user_rules(opt_arr(in, "user_rules"), raw.is_object() && raw.contains("user_rules") ? raw["user_rules"] : OJ(nullptr));
    }
    int64_t ord = scalar_i64(db_, "SELECT coalesce(max(ord),0) FROM payment_method");
    for (const J& p : opt_arr(in, "payment_methods")) {
        if (req_str(p, "id") == "mixed") invalid("'mixed' is reserved for rows with payment_parts");
        Stmt(db_, "INSERT INTO payment_method(id,class,label,brand,name,ord) VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE "
                  "SET class=excluded.class, label=excluded.label, brand=excluded.brand, name=excluded.name")
            .args(req_str(p, "id"), req_str(p, "class"), req_str(p, "label"),
                  p.contains("brand") ? std::optional<std::string>(opt_str(p, "brand")) : std::nullopt,
                  p.contains("name") ? std::optional<std::string>(opt_str(p, "name")) : std::nullopt, ++ord)
            .run();
    }
    std::string sid;
    {
        Stmt s(db_, "SELECT value FROM meta WHERE key='active_set'");
        if (s.step()) sid = s.text(0);
    }
    auto known_category = [&](const std::string& c, const char* what) {
        Stmt q(db_, "SELECT 1 FROM category WHERE set_id=? AND id=?");
        q.args(sid, c);
        if (!q.step()) invalid(std::string(what) + ": category '" + c + "' is not in the active category set");
    };
    for (const J& x : opt_arr(in, "budgets")) {
        if (sid.empty()) invalid("budgets need a category set");
        known_category(req_str(x, "category"), "budget");
        if (v4() && fixed_category(book(), req_str(x, "category")))
            fail_code(CHOBO_ERR_INVALID_INPUT, "fixed_category",
                      "budget: category '" + req_str(x, "category") + "' is a fixed-cost category; its budget is its fixed items'");
        const std::string& from = req_str(x, "from");
        check_month(from, "budget from");
        // monthly null (pass15f): no budget for the category from that month until a later record
        std::optional<int64_t> monthly;
        if (!x.contains("monthly") || !x["monthly"].is_null()) {
            monthly = req_int(x, "monthly");
            if (*monthly < 0) invalid("budget must be >= 0");
        } else if (schema_version(db_) < 10) {
            fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "a budget with monthly null needs schema 10 (run the migration)");
        }
        Stmt(db_, "INSERT INTO budget(set_id,category,from_month,monthly) VALUES(?,?,?,?) ON CONFLICT(set_id,category,"
                  "from_month) DO UPDATE SET monthly=excluded.monthly")
            .args(sid, req_str(x, "category"), from, monthly)
            .run();
    }
    if (in.contains("fx_rates")) {
        const J& fr = in.at("fx_rates");
        if (!fr.is_object()) invalid("fx_rates must be an object");
        for (auto it = fr.begin(); it != fr.end(); ++it) {
            if (!it->is_object()) invalid("fx_rates." + it.key() + " must be an object");
            for (auto m = it->begin(); m != it->end(); ++m) {
                check_month(m.key(), "fx month");
                Dec r = json_decimal(*m, "fx rate");
                if (r.mant <= 0) invalid("fx rate must be > 0");
                Stmt(db_, "INSERT INTO fx_rate(currency,month,rate) VALUES(?,?,?) ON CONFLICT(currency,month) DO UPDATE "
                          "SET rate=excluded.rate")
                    .args(it.key(), m.key(), dec_text(r))
                    .run();
            }
        }
    }
    Book b = book();
    ord = scalar_i64(db_, "SELECT coalesce(max(ord),0) FROM fixed_item");
    for (const J& f : opt_arr(in, "fixed_items")) {
        known_category(req_str(f, "category"), "fixed item");
        std::string cur = opt_str(f, "currency", "JPY");
        auto d = b.currency_digits.find(cur);
        if (d == b.currency_digits.end()) invalid("unknown currency " + cur);
        int64_t minor;
        if (cur == "JPY") minor = req_int(f, "amount");
        else minor = to_minor(json_decimal(f.at("amount_foreign"), "amount_foreign"), d->second, "amount_foreign");
        const std::string& from = req_str(f, "from");
        check_month(from, "fixed item from");
        std::string to = opt_str(f, "to");
        if (!to.empty()) check_month(to, "fixed item to");
        if (!to.empty() && to < from) invalid("fixed item " + req_str(f, "id") + ": to before from");
        int64_t day = req_int(f, "day");
        if (day < 1 || day > 31) invalid("fixed item " + req_str(f, "id") + ": day must be 1..31");
        {
            Stmt q(db_, "SELECT 1 FROM payment_method WHERE id=?");
            q.args(req_str(f, "payment_method"));
            if (!q.step()) invalid("fixed item " + req_str(f, "id") + ": payment method '" + req_str(f, "payment_method") + "' is not defined");
        }
        Stmt(db_, "INSERT INTO fixed_item(id,label,set_id,category,payment_method,day,currency,amount_minor,from_month,"
                  "to_month,ord) VALUES(?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET label=excluded.label, "
                  "category=excluded.category, payment_method=excluded.payment_method, day=excluded.day, "
                  "currency=excluded.currency, amount_minor=excluded.amount_minor, from_month=excluded.from_month, "
                  "to_month=excluded.to_month")
            .args(req_str(f, "id"), req_str(f, "label"), b.set_id, req_str(f, "category"), req_str(f, "payment_method"),
                  day, cur, minor, from, to.empty() ? std::optional<std::string>() : std::optional<std::string>(to), ++ord)
            .run();
    }
    tx.commit();
    return info();
}

OJ Ledger::info() {
    OJ o;
    o["schema_version"] = schema_version(db_);
    o["schema_latest"] = schema_latest();
    o["schema_opened_from"] = opened_from_;  // < schema_version: this open migrated the book (0: created)
    o["sqlite"] = sqlite3_libversion();
    {
        Stmt s(db_, "PRAGMA journal_mode");
        o["journal_mode"] = s.step() ? s.text(0) : "";
    }
    Book b = book();
    o["book_start"] = b.book_start.empty() ? OJ(nullptr) : OJ(b.book_start);
    o["category_set"] = b.set_id.empty() ? OJ(nullptr) : OJ(b.set_id);
    o["rows_live"] = scalar_i64(db_, "SELECT count(*) FROM log_row WHERE state='live'");
    o["rows_held"] = scalar_i64(db_, "SELECT count(*) FROM log_row WHERE state='held'");
    o["intake"] = scalar_i64(db_, "SELECT count(*) FROM intake");
    o["payment_methods"] = payment_methods_doc();
    o["undo_depth"] = scalar_i64(db_, "SELECT count(*) FROM undo_action");
    return o;
}

// ---------------------------------------------------------------- rows

void Ledger::finish_row(const Book& b, Row& r) {
    date_of(r.date, "row date");
    r.category = b.resolve(r.category);  // a deleted category's rows go to its reassignment target (§6.3)
    if (std::none_of(b.categories.begin(), b.categories.end(), [&](const auto& c) { return c.first == r.category; }))
        invalid("row " + r.row_id + ": category '" + r.category + "' is not in the active category set");
    if (r.status != "posted" && r.status != "pending") invalid("row " + r.row_id + ": status must be posted or pending");
    if (r.payment_method.empty()) invalid("row " + r.row_id + ": payment_method is required");
    if (r.payment_method == "mixed") {
        if (r.parts.size() < 2) invalid("row " + r.row_id + ": a mixed payment needs >= 2 payment_parts");
        i128 sum = 0;
        for (const auto& p : r.parts) {
            if (p.first.empty() || p.first == "mixed") invalid("row " + r.row_id + ": bad payment part method");
            sum += p.second;
        }
        if (sum != r.amount_jpy) invalid("row " + r.row_id + ": payment_parts do not add up to amount_jpy");
    } else if (!r.parts.empty()) invalid("row " + r.row_id + ": payment_parts need payment_method 'mixed'");
    for (const auto& l : r.links)
        if (l.first != "same_purchase" && l.first != "refund_of") invalid("row " + r.row_id + ": unknown link type " + l.first);
}

Row Ledger::parse_row(const Book& b, const J& j, const std::string& event_id, size_t idx) {
    if (!j.is_object()) invalid("row must be an object");
    Row r;
    r.row_id = opt_str(j, "row_id", idx ? event_id + "-" + std::to_string(idx) : event_id);
    r.purchase_id = opt_str(j, "purchase_id", event_id);
    r.date = req_str(j, "date");
    date_of(r.date, "row date");
    r.category = req_str(j, "category");
    r.currency = opt_str(j, "currency", "JPY");
    auto d = b.currency_digits.find(r.currency);
    if (d == b.currency_digits.end()) invalid("row " + r.row_id + ": unknown currency " + r.currency);
    std::optional<int64_t> given_jpy;
    if (j.contains("amount_jpy") && !j["amount_jpy"].is_null()) given_jpy = req_int(j, "amount_jpy");
    if (r.currency == "JPY") {
        if (j.contains("amount_original") && !j["amount_original"].is_null())
            r.amount_minor = to_minor(json_decimal(j["amount_original"], "amount_original"), 0, "amount_original");
        else if (given_jpy) r.amount_minor = *given_jpy;
        else invalid("row " + r.row_id + ": amount is required");
        r.amount_jpy = r.amount_minor;
        if (j.contains("fx_rate") && !j["fx_rate"].is_null()) invalid("row " + r.row_id + ": fx_rate must be null for JPY");
    } else {
        r.amount_minor = to_minor(json_decimal(j.at("amount_original"), "amount_original"), d->second, "amount_original");
        Stmt s(db_, "SELECT rate FROM fx_rate WHERE currency=? AND month=?");
        s.args(r.currency, month_of(r.date));
        if (!s.step()) {  // no rate for the month: the row stays in its own currency (no yen amount is made up)
            if (given_jpy || (j.contains("fx_rate") && !j["fx_rate"].is_null()))
                invalid("row " + r.row_id + ": no " + r.currency + " rate stored for " + month_of(r.date) +
                        " (without a rate the row is kept in " + r.currency + ": give neither amount_jpy nor fx_rate)");
            if (!opt_arr(j, "payment_parts").empty())
                fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "row " + r.row_id + ": a mixed payment needs a yen amount");
            r.no_rate = true;
            r.amount_jpy = 0;
        } else {
            r.fx_rate = s.text(0);
            if (j.contains("fx_rate") && !j["fx_rate"].is_null() && dec_text(json_decimal(j["fx_rate"], "fx_rate")) != r.fx_rate)
                invalid("row " + r.row_id + ": fx_rate differs from the stored rate of the month (" + r.fx_rate + ")");
            r.amount_jpy = fx_to_jpy(r.amount_minor, d->second, parse_decimal(r.fx_rate));
        }
    }
    if (given_jpy && *given_jpy != r.amount_jpy)
        invalid("row " + r.row_id + ": amount_jpy " + std::to_string(*given_jpy) + " differs from the computed " +
                std::to_string(r.amount_jpy));
    r.payment_method = req_str(j, "payment_method");
    for (const J& p : opt_arr(j, "payment_parts")) r.parts.emplace_back(req_str(p, "method"), req_int(p, "amount"));
    r.store = opt_str(j, "store");
    r.note = opt_str(j, "note");
    r.status = opt_str(j, "status", "posted");
    if (j.contains("claim") && !j["claim"].is_null()) {
        if (!j["claim"].is_boolean()) invalid("row " + r.row_id + ": claim must be a boolean");
        r.claim = j["claim"].get<bool>();
    }
    for (const J& l : opt_arr(j, "links")) r.links.emplace_back(req_str(l, "type"), req_str(l, "row"));
    finish_row(b, r);
    return r;
}

void Ledger::insert_row(const Row& r, const std::string& intake_key, const std::string& source, const std::string& state,
                        bool flagged, const std::string& at) {
    int64_t ord = scalar_i64(db_, "SELECT coalesce(max(rowid),0)+1 FROM log_row");  // entry order (O(log n))
    std::string sid;
    {
        Stmt s(db_, "SELECT value FROM meta WHERE key='active_set'");
        if (s.step()) sid = s.text(0);
    }
    Stmt ins(db_,
         std::string("INSERT INTO log_row(row_id,purchase_id,intake_key,source,date,set_id,category,currency,amount_minor,amount_jpy,"
                     "fx_rate,payment_method,store,store_key,claim,note,status,state,flag,file_sha256,ord,created_at,updated_at") +
             (art_ ? ",artifact_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
                   : ") VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"));
    ins.args(r.row_id, r.purchase_id, intake_key, source, r.date, sid, r.category, r.currency, r.amount_minor,
              r.no_rate ? std::optional<int64_t>() : std::optional<int64_t>(r.amount_jpy),
              r.fx_rate.empty() ? std::optional<std::string>() : std::optional<std::string>(r.fx_rate), r.payment_method,
              r.store, store_key(r.store), r.claim, r.note, r.status, state,
              flagged ? std::optional<std::string>("possible_duplicate") : std::nullopt,
              r.file_sha256.empty() ? std::optional<std::string>() : std::optional<std::string>(r.file_sha256), ord, at, at);
    if (art_) ins.bind(24, r.artifact_id.empty() ? intake_key : r.artifact_id);
    ins.run();
    int64_t i = 0;
    for (const auto& p : r.parts)
        Stmt(db_, "INSERT INTO payment_part(row_id,idx,method,amount) VALUES(?,?,?,?)").args(r.row_id, ++i, p.first, p.second).run();
    i = 0;
    for (const auto& l : r.links)
        Stmt(db_, "INSERT INTO row_link(row_id,idx,type,target) VALUES(?,?,?,?)").args(r.row_id, ++i, l.first, l.second).run();
}

// ---------------------------------------------------------------- intake

OJ Ledger::accept(const Book&, const std::string& key, const std::string& event_id, std::optional<int64_t> line,
                  const std::string& source, const std::string& received, std::vector<Row> rows, const J& extra,
                  const std::string& artifact_kind) {
    if (rows.empty()) invalid("event " + key + " has no rows");
    i128 total = 0;
    bool no_rate = false;  // a purchase kept in a foreign currency has no yen total: not matched as a duplicate
    for (const auto& r : rows) total += r.amount_jpy, no_rate = no_rate || r.no_rate;
    Intake x;
    x.key = key, x.event_id = event_id, x.line = line, x.kind = "purchase", x.source = source, x.received = received;
    if (!no_rate) x.total = checked(total, "purchase total");
    x.store_key = store_key(rows[0].store);
    x.purchase_date = x.count_date = rows[0].date;
    x.purchase_day = date_of(rows[0].date, "date").ordinal();
    x.receipt_key = extra.contains("receipt_key") ? std::optional<std::string>(extra["receipt_key"].get<std::string>()) : std::nullopt;
    if (!rows[0].file_sha256.empty()) x.file_sha256 = rows[0].file_sha256;
    if (extra.contains("identity")) {  // receipt identity by content (shop, date-time, total, number): stored for v1.1
        const J& id = extra["identity"];
        x.rid_shop = opt_str(id, "shop");
        x.rid_datetime = opt_str(id, "datetime");
        x.rid_number = opt_str(id, "number");
        if (id.contains("total") && id["total"].is_number_integer()) x.rid_total = id["total"].get<int64_t>();
    }
    std::optional<std::string> dup;
    // a scan, an entry or an import line always counts (duplicates: count, the default; owner's ruling 2026-12-13);
    // in hold mode every purchase is matched (an import of our own export only against rows already in the book)
    if (extra.contains("held_against") && extra["held_against"].is_string()) dup = extra["held_against"].get<std::string>();
    const bool match = hold_duplicates();
    if (!dup && match && source != "fixed" && x.total && *x.total > 0 && !x.store_key.empty()) {
        // siblings (rows of one import that were one purchase when exported: a split receipt's parts) are never
        // possible duplicates of each other
        std::set<std::string> sib;
        for (const J& k : extra.contains("siblings") ? extra["siblings"] : J::array()) sib.insert(k.get<std::string>());
        // a chobo export (a file with its rows.json companion) holds counted rows only: its rows are never held against
        // each other, only against rows already in the book (same_file: this import's event id)
        const std::string same_file = extra.contains("same_file") ? extra["same_file"].get<std::string>() : std::string();
        Stmt s(db_, "SELECT key, event_id FROM intake WHERE kind='purchase' AND in_ledger=1 AND source<>'fixed' AND store_key=? AND "
                    "total=? AND purchase_day BETWEEN ? AND ? ORDER BY seq");
        s.args(x.store_key, *x.total, *x.purchase_day - kDupWindowDays, *x.purchase_day + kDupWindowDays);
        while (!dup && s.step())
            if (!sib.count(s.text(0)) && (same_file.empty() || s.text(1) != same_file)) dup = s.text(0);
    }
    x.outcome = dup ? "flagged_possible_duplicate" : "added";
    x.duplicate_of = dup;
    x.in_ledger = !dup;
    insert_intake(db_, next_seq(), x);
    for (const auto& r : rows) insert_row(r, key, source, dup ? "held" : "live", bool(dup), received);
    if (art_ && rows[0].artifact_id.empty()) {  // schema v6: the purchase's artifact, one item per row (a receipt is enriched by apply)
        // (a resolved held import line may join the artifact of its exported artifact instead: import_resolve)
        static const std::map<std::string, std::string> kKind = {
            {"receipt", "receipt_photo"}, {"screenshot", "screenshot"}, {"manual", "manual"}, {"import", "import"}, {"fixed", "fixed"}};
        create_artifact(key, !artifact_kind.empty() ? artifact_kind : kKind.count(source) ? kKind.at(source) : "manual", received, rows);
    }
    OJ o;
    o["key"] = key;
    o["outcome"] = x.outcome;
    o["duplicate_of"] = null_or(dup);
    if (dup) {
        OJ c;
        Stmt s(db_, "SELECT purchase_date, total, (SELECT store FROM log_row WHERE intake_key=intake.key ORDER BY ord LIMIT 1),"
                    " source FROM intake WHERE key=?");
        s.args(*dup);
        if (s.step()) {
            c["key"] = *dup;
            c["date"] = s.text(0);
            c["total"] = s.i64(1);
            c["store"] = s.text(2);
            c["source"] = s.text(3);
        }
        o["candidate"] = c;
        o["choices"] = OJ::array({"keep", "delete", "replace"});
    }
    return o;
}

OJ Ledger::apply(const J& ev) {
    if (!ev.is_object()) invalid("event must be a JSON object");
    if (ev.value("source", std::string()) == "import" && ev.contains("options") && ev["options"].is_object() &&
        ev["options"].value("dry_run", false))
        return import_dry_run(ev);  // the real import, rolled back (pass15e)
    if (ev.value("source", std::string()) == "receipt" && ev.contains("options") && ev["options"].is_object() &&
        ev["options"].value("dry_run", false))
        return receipt_preview(ev);  // the split for the review screen; nothing is written
    const std::string eid = req_str(ev, "event_id");
    const std::string received = req_str(ev, "received");
    const std::string source = req_str(ev, "source");
    if (eid.empty() || eid.find('/') != std::string::npos) invalid("event_id must be non-empty without '/'");
    date_of(received.substr(0, 10), "received");
    if (event_known(eid)) fail_code(CHOBO_ERR_INVALID_INPUT, "duplicate_event", "event " + eid + " was already applied");
    Book b = book();
    if (source == "category" || source == "rule") {  // v4: the tree and the user rules (contract §6-§8)
        if (!v4()) invalid("category and rule events need schema 4");
        Tx tx(db_);
        begin_action("apply " + source + " " + eid, received);
        OJ out = apply_book_event(b, ev, eid, received);
        tx.commit();
        return out;
    }
    if (b.book_start.empty() || b.set_id.empty()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_set_up", "the book is not set up");
    Tx tx(db_);
    begin_action("apply " + source + " " + eid, received);
    OJ decisions = OJ::array();
    OJ out;
    out["event_id"] = eid;
    if (source == "import") {
        OJ settings_effects = nullptr;
        if (import_settings_of(ev)) {  // pass15f: the file's own settings first, in the same transaction and undo step
            settings_effects = import_settings(ev, eid, received);
            b = book();
        }
        out = apply_import(b, ev, eid, received);
        if (!settings_effects.is_null()) out["settings"] = settings_effects;  // pass15g: what the settings changed
    } else if (source == "receipt" || source == "manual" || source == "fixed") {
        std::vector<Row> rows;
        J extra = J::object();
        if (source == "fixed") {
            rows.push_back(fixed_row(b, req_str(ev, "fixed_item"), req_str(ev, "month"), eid));
        } else {
            const J& jr = opt_arr(ev, "rows");
            for (size_t i = 0; i < jr.size(); ++i) rows.push_back(parse_row(b, jr[i], eid, jr.size() > 1 ? i + 1 : 0));
            std::string fh = opt_str(ev, "file_sha256");  // hash of the source image, stored with the rows
            for (auto& r : rows) r.file_sha256 = fh;
        }
        if (rows.empty()) invalid("event " + eid + " has no rows");
        const std::string own_category = rows[0].category;  // the receipt's own category (before an item split)
        const bool one_category =
            std::all_of(rows.begin(), rows.end(), [&](const Row& r) { return r.category == own_category; });
        OJ alloc = nullptr;
        if (ev.contains("item_categories") && !ev["item_categories"].is_null()) {
            if (source != "receipt") invalid("item_categories is for receipt events");
            rows = split_by_items(b, ev, std::move(rows), alloc);
        }
        if (source == "receipt") {
            const J& rc = ev.at("receipt");
            std::vector<std::string> lines;
            for (const J& l : opt_arr(rc, "ocr_lines")) {
                if (!l.is_string()) invalid("ocr_lines must be strings");
                lines.push_back(l.get<std::string>());
            }
            if (lines.empty()) invalid("receipt.ocr_lines is required");
            std::string ck = receipt_content_key(lines);
            extra["receipt_key"] = ck;
            if (rc.contains("identity")) extra["identity"] = rc["identity"];
            Stmt s(db_, "SELECT intake_key FROM receipt_seen WHERE content_key=?");
            s.args(ck);
            if (s.step() && hold_duplicates()) {  // duplicates: count (default) takes the same receipt again
                Intake x;
                x.key = x.event_id = eid, x.kind = "purchase", x.source = source, x.received = received;
                x.outcome = "rejected_same_receipt";
                x.duplicate_of = s.text(0);
                x.purchase_date = x.count_date = rows[0].date;
                x.receipt_key = ck;
                insert_intake(db_, next_seq(), x);
                out["outcome"] = x.outcome;
                out["duplicate_of"] = *x.duplicate_of;
                out["decisions_needed"] = OJ::array();
                tx.commit();
                return out;
            }
        }
        J input;
        OJ cls = nullptr;
        if (source == "receipt") {
            // the classification at arrival, before the rows enter the ledger (contract §8)
            input = receipt_input(ev, rows);
            if (!b.classifier.empty()) cls = classify_input(b, input, true);
        }
        OJ a = accept(b, eid, eid, std::nullopt, source, received, rows, extra);
        if (source == "receipt") {
            Stmt(db_, "INSERT OR IGNORE INTO receipt_seen(content_key,intake_key) VALUES(?,?)").args(extra["receipt_key"].get<std::string>(), eid).run();
            if (v4())
                Stmt(db_, "INSERT INTO receipt_input(intake_key,input,classification) VALUES(?,?,?)")
                .args(eid, input.dump(), cls.is_null() ? std::optional<std::string>() : std::optional<std::string>(py_dumps(clf::Classifier::compact(cls))))
                .run();
            if (art_) enrich_receipt(b, eid, ev, one_category, own_category, cls);
        }
        if (source == "fixed")
            Stmt(db_, "INSERT INTO fixed_actual(item_id,month,row_id) VALUES(?,?,?)").args(req_str(ev, "fixed_item"), req_str(ev, "month"), rows[0].row_id).run();
        out["outcome"] = a["outcome"];
        out["duplicate_of"] = a["duplicate_of"];
        if (a["outcome"] == "flagged_possible_duplicate") decisions.push_back(a);
        out["decisions_needed"] = decisions;
        if (!cls.is_null()) out["classification"] = cls;
        if (!alloc.is_null()) {
            out["allocation"] = alloc;
            OJ rs = OJ::array();
            for (const auto& r : rows) rs.push_back(OJ{{"row_id", r.row_id}, {"category", r.category}, {"amount_jpy", r.amount_jpy}});
            out["rows"] = rs;
        }
    } else invalid("unknown source " + source);
    tx.commit();
    return out;
}

namespace {

struct ImportOpts {
    sheet::DateOptions dates;
    std::vector<std::pair<std::string, std::string>> cat_map, pay_map;  // normalised label -> id
    bool dry_run = false, skip_rejected = false;
    J range;  // null: the whole grid
    std::map<std::string, int> digits;  // the book's currencies (a foreign amount cell, as the export writes it)
    std::map<std::string, std::string> deleted_to;  // pass15g: the file's own deleted categories -> this book's target
};

std::vector<std::pair<std::string, std::string>> read_map(const J& o, const char* k,
                                                          const std::vector<std::pair<std::string, std::string>>& valid) {
    std::vector<std::pair<std::string, std::string>> out;
    auto it = o.find(k);
    if (it == o.end() || it->is_null()) return out;
    if (!it->is_object()) invalid(std::string("options.") + k + " must be an object {label: id}");
    for (auto e = it->begin(); e != it->end(); ++e) {
        if (!e->is_string()) invalid(std::string("options.") + k + ": the id for '" + e.key() + "' must be a string");
        const std::string id = e->get<std::string>();
        bool ok = std::any_of(valid.begin(), valid.end(), [&](const auto& p) { return p.first == id; });
        if (!ok) invalid(std::string("options.") + k + ": '" + e.key() + "' maps to unknown id '" + id + "'");
        out.emplace_back(sheet::norm_label(e.key()), id);
    }
    return out;
}

// The file's own deleted categories (options.apply_settings with file.settings.deleted_categories), each with the live
// category of this book its rows go to: the file's reassigned_to, followed through the file's chain of deletes and
// this book's own; entries that reach no live category are left out (their lines stay unmapped).
struct FileDeleted {
    std::string id, label, to;
};
std::vector<FileDeleted> file_deleted_categories(const J& ev, const Book& b) {
    std::vector<FileDeleted> out;
    if (!ev.contains("options") || !ev["options"].is_object() || ev["options"].value("apply_settings", J(false)) != true ||
        !ev.contains("file") || !ev["file"].is_object() || !ev["file"].contains("settings"))
        return out;
    J st = ev["file"]["settings"];
    if (st.is_string()) st = J::parse(st.get<std::string>(), nullptr, false);
    if (!st.is_object() || !st.contains("deleted_categories") || !st["deleted_categories"].is_array()) return out;
    std::map<std::string, std::string> next;
    for (const J& d : st["deleted_categories"])
        if (d.is_object() && d.contains("id") && d["id"].is_string() && d.contains("reassigned_to") && d["reassigned_to"].is_string())
            next.emplace(d["id"].get<std::string>(), d["reassigned_to"].get<std::string>());
    auto is_live = [&](const std::string& id) {
        return std::any_of(b.categories.begin(), b.categories.end(), [&](const auto& c) { return c.first == id; });
    };
    for (const J& d : st["deleted_categories"]) {
        if (!d.is_object() || !d.contains("id") || !d["id"].is_string()) continue;
        std::string to = d["id"].get<std::string>();
        for (int hop = 0; hop < 64 && !is_live(to); ++hop) {
            auto n = next.find(to);
            if (n != next.end()) to = n->second;
            else {  // this book's own delete of it
                const std::string r = b.resolve(to);
                if (r == to) break;
                to = r;
            }
        }
        if (!is_live(to)) continue;
        out.push_back({d["id"].get<std::string>(), d.contains("label") && d["label"].is_string() ? d["label"].get<std::string>() : "", to});
    }
    return out;
}

ImportOpts read_import_opts(const J& ev, const Book& b, const std::string& received) {
    ImportOpts o;
    o.dates.scan_iso = received.substr(0, 10);
    o.digits = b.currency_digits;
    auto it = ev.find("options");
    if (it == ev.end() || it->is_null()) return o;
    const J& j = *it;
    if (!j.is_object()) invalid("options must be an object");
    for (const char* k : {"default_year", "default_month"}) {
        auto v = j.find(k);
        if (v == j.end() || v->is_null()) continue;
        if (!v->is_number_integer()) invalid(std::string("options.") + k + " must be an integer");
        int x = v->get<int>();
        if (std::string(k) == "default_month" ? (x < 1 || x > 12) : (x < 1 || x > 9999)) invalid(std::string("options.") + k + " is out of range");
        (std::string(k) == "default_year" ? o.dates.default_year : o.dates.default_month) = x;
    }
    o.cat_map = read_map(j, "category_map", b.categories);
    o.pay_map = read_map(j, "payment_map", b.methods);
    // pass15g: with apply_settings, a category the file itself deleted maps the file's lines to its target (followed
    // through the file's chain and this book's own deletes), as the source book re-filed them; after the caller's map
    for (const auto& d : file_deleted_categories(ev, b)) {
        o.deleted_to[d.id] = d.to;
        for (const std::string& k : {d.label, d.id})
            if (!k.empty()) o.cat_map.emplace_back(sheet::norm_label(k), d.to);
    }
    o.dry_run = j.value("dry_run", false);
    std::string rej = j.value("on_reject", std::string("refuse"));
    if (rej != "refuse" && rej != "skip") invalid("options.on_reject must be refuse or skip");
    o.skip_rejected = rej == "skip";
    if (j.contains("range") && !j["range"].is_null()) o.range = j["range"];
    return o;
}

// label -> id: the set's label, then its id, then the user's mapping (all compared after NFKC + strip)
std::string resolve_label(const std::vector<std::pair<std::string, std::string>>& set,
                          const std::vector<std::pair<std::string, std::string>>& map, const std::string& label) {
    const std::string n = sheet::norm_label(label);
    for (const auto& p : set)
        if (sheet::norm_label(p.second) == n) return p.first;
    for (const auto& p : set)
        if (p.first == n) return p.first;
    for (const auto& p : map)
        if (p.first == n) return p.second;
    return "";
}

// one data line of an import, parsed (labels kept so a held line can be resolved later)
struct ImportLine {
    int line = 0;
    std::vector<std::string> reasons, codes;  // why it cannot be read; codes: the stable not_imported code per reason
    std::vector<std::string> unmapped_cat, unmapped_pay;
    void refuse(const char* code, const std::string& why) { reasons.push_back(why), codes.push_back(code); }
    std::string date, cat_label, pay_label, store, note;
    std::string currency = "JPY";  // another currency: the export's "9.99 USD" cell; amount is then in its minor units
    int64_t amount = 0;
    bool claim = false;
    const char* status() const { return !reasons.empty() ? "rejected" : (unmapped_cat.empty() && unmapped_pay.empty()) ? "ok" : "held"; }
};

OJ line_values(const ImportLine& l, const std::map<std::string, int>& digits) {
    OJ v = OJ::object();
    v["date"] = l.date.empty() ? OJ(nullptr) : OJ(l.date);
    v["category"] = l.cat_label;
    if (l.currency == "JPY") v["amount"] = l.amount;
    else {  // the amount as written, in its currency (the key is present only for such a line)
        const int dg = digits.at(l.currency);
        if (dg) v["amount"] = float_token(dec_float_token(minor_to_dec(l.amount, dg)));
        else v["amount"] = l.amount;
        v["currency"] = l.currency;
    }
    v["payment_method"] = l.pay_label;
    v["claim"] = l.claim;
    v["store"] = l.store;
    v["note"] = l.note;
    return v;
}

ImportLine line_from_values(int line, const J& v, const std::map<std::string, int>& digits) {
    ImportLine l;
    l.line = line;
    l.date = v.at("date").get<std::string>();
    l.cat_label = v.at("category").get<std::string>();
    if (v.contains("currency")) {  // a line in another currency (held): back to minor units
        l.currency = v.at("currency").get<std::string>();
        auto d = digits.find(l.currency);
        if (d == digits.end()) invalid("held line: unknown currency " + l.currency);
        l.amount = to_minor(json_decimal(v.at("amount"), "amount"), d->second, "amount");
    } else l.amount = v.at("amount").get<int64_t>();
    l.pay_label = v.at("payment_method").get<std::string>();
    l.claim = v.at("claim").get<bool>();
    l.store = v.at("store").get<std::string>();
    l.note = v.at("note").get<std::string>();
    return l;
}

// The labels of a line -> ids and payment parts; records unmapped labels on the line. A payment cell is
// one method, or this core's mixed form "label:amount+label:amount".
void map_labels(const Book& b, const ImportOpts& o, ImportLine& l, Row& r) {
    l.unmapped_cat.clear(), l.unmapped_pay.clear();
    r.category = resolve_label(b.categories, o.cat_map, l.cat_label);
    if (r.category.empty()) l.unmapped_cat.push_back(l.cat_label);
    r.parts.clear();
    r.payment_method = resolve_label(b.methods, o.pay_map, l.pay_label);
    if (!r.payment_method.empty()) return;
    const std::string& f = l.pay_label;
    std::vector<std::pair<std::string, int64_t>> parts;
    std::vector<std::string> missing;
    bool shape = f.find(':') != std::string::npos;
    for (size_t pos = 0; shape && pos <= f.size();) {
        size_t plus = f.find('+', pos);
        std::string piece = f.substr(pos, plus == std::string::npos ? std::string::npos : plus - pos);
        size_t colon = piece.rfind(':');
        std::string why;
        std::optional<int64_t> amt;
        if (colon != std::string::npos) amt = sheet::parse_amount(piece.substr(colon + 1), why);
        if (colon == std::string::npos || !amt) {
            shape = false;
            break;
        }
        std::string label = piece.substr(0, colon), m = resolve_label(b.methods, o.pay_map, label);
        if (m.empty()) missing.push_back(label);
        parts.emplace_back(m, *amt);
        if (plus == std::string::npos) break;
        pos = plus + 1;
    }
    if (shape && parts.size() >= 2) {
        if (l.currency != "JPY") {
            l.refuse("bad_payment", "a mixed payment needs a yen amount: " + f);
            return;
        }
        if (!missing.empty()) {
            l.unmapped_pay = missing;
            return;
        }
        int64_t sum = 0;
        for (const auto& p : parts) sum += p.second;
        if (sum != l.amount) l.refuse("bad_payment", "payment parts do not add up to the amount: " + f);
        r.payment_method = "mixed";
        r.parts = parts;
        return;
    }
    l.unmapped_pay.push_back(f);
}

Row import_row(const Book& b, const ImportOpts& o, ImportLine& l, const std::string& eid, const std::string& sha) {
    Row r;
    r.row_id = r.purchase_id = eid + "-" + std::to_string(l.line);
    r.date = l.date;
    r.amount_minor = r.amount_jpy = l.amount;
    r.currency = "JPY";
    if (l.currency != "JPY") {  // kept in its own currency, as exported: no yen amount, whatever rates exist now
        r.currency = l.currency;
        r.amount_jpy = 0;
        r.no_rate = true;
    }
    r.claim = l.claim;
    r.store = l.store;
    r.note = l.note;
    r.file_sha256 = sha;
    map_labels(b, o, l, r);
    return r;
}

// The cell the export writes for a row kept in another currency: "<amount> <ISO code>" (e.g. "9.99 USD",
// "-5 KRW"), in the currency's minor units. nullopt: not that form (a yen cell). A pair with an empty
// currency: that form, but unreadable (why says so).
std::optional<std::pair<std::string, int64_t>> foreign_amount(const std::string& cell, const std::map<std::string, int>& digits,
                                                              std::string& why) {
    size_t sp = cell.rfind(' ');
    if (sp == std::string::npos || cell.size() - sp != 4) return std::nullopt;
    std::string code = cell.substr(sp + 1), num = cell.substr(0, sp);
    for (char c : code)
        if (c < 'A' || c > 'Z') return std::nullopt;
    if (code == "JPY") return std::nullopt;
    auto d = digits.find(code);
    try {
        if (d == digits.end()) invalid("unknown currency " + code);
        return std::make_pair(code, to_minor(parse_decimal(num), d->second, "amount"));
    } catch (const StoreError&) {
        why = "amount in " + code + " cannot be read: " + cell;
        return std::make_pair(std::string(), int64_t(0));
    }
}

std::vector<ImportLine> parse_lines(const sheet::Grid& g, const sheet::Header& h, size_t first, const ImportOpts& o) {
    using namespace sheet;
    std::vector<ImportLine> out;
    for (size_t k = first; k < g.size(); ++k) {
        const auto& cells = g[k].cells;
        auto cell = [&](Field f) -> std::string {
            int c = h.col[f];
            return c >= 0 && size_t(c) < cells.size() ? cells[size_t(c)] : std::string();
        };
        bool blank = true;
        for (int f = 0; f < kFieldCount; ++f)
            if (!norm_key(cell(Field(f))).empty()) blank = false;
        if (blank) continue;  // empty rows of a sheet (or rows with data only in ignored columns)
        ImportLine l;
        l.line = g[k].line;
        std::string why;
        if (auto d = parse_date(cell(kDate), o.dates, why)) l.date = *d;
        else l.refuse("bad_date", why);
        if (auto fa = foreign_amount(cell(kAmount), o.digits, why)) {
            if (fa->first.empty()) l.refuse("bad_amount", why);
            else l.currency = fa->first, l.amount = fa->second;
        } else if (auto a = parse_amount(cell(kAmount), why)) l.amount = *a;
        else l.refuse("bad_amount", why);
        if (auto c = parse_claim(cell(kClaim))) l.claim = *c;
        else l.refuse("bad_claim", "請求 must be 1/0, TRUE/FALSE, ○/× or empty: " + cell(kClaim));
        l.cat_label = csv::unescape_text(cell(kCategory));  // the export's formula guard
        l.pay_label = csv::unescape_text(cell(kPayment));
        l.store = csv::unescape_text(cell(kStore));
        l.note = csv::unescape_text(cell(kNote));
        out.push_back(std::move(l));
    }
    return out;
}

void count_unmapped(OJ& doc, const char* kind, const std::vector<std::string>& labels) {
    for (const auto& s : labels) {
        if (!doc.contains(kind)) doc[kind] = OJ::object();
        OJ& m = doc[kind];
        m[s] = (m.contains(s) ? m[s].get<int64_t>() : 0) + 1;
    }
}

OJ unmapped_doc(const ImportLine& l) {
    OJ u = OJ::object();
    if (!l.unmapped_cat.empty()) u["category"] = l.unmapped_cat;
    if (!l.unmapped_pay.empty()) u["payment_method"] = l.unmapped_pay;
    return u;
}

// grid, dedupe hash and header of an import event
struct ImportInput {
    sheet::Grid grid;
    std::string sha;  // import_file key: sha256 of the CSV bytes (or of the cells' JSON), + the range if one is given
};

// file.rows_json (object, or its JSON text): the export's companion; null when absent
J companion_of(const J& ev) {
    const J& file = ev.at("file");
    if (!file.contains("rows_json") || file["rows_json"].is_null()) return J();
    J c = file["rows_json"].is_string() ? J::parse(file["rows_json"].get<std::string>(), nullptr, false) : file["rows_json"];
    if (!c.is_object() || (c.value("format", std::string()) != "chobo-rows-v1" && c.value("format", std::string()) != "chobo-rows-v2"))
        invalid("file.rows_json must be the export's companion (format chobo-rows-v1 or chobo-rows-v2)");
    if (c.contains("lines") && !c["lines"].is_array()) invalid("rows_json.lines must be an array");
    return c;
}

// one entry of not_imported (pass15d): where in the file (never a row id), a stable code, the reason in plain text
OJ not_imported_entry(OJ location, const std::string& code, const std::string& reason) {
    return OJ{{"location", std::move(location)}, {"code", code}, {"reason", reason}};
}

// A companion entry repeated in rows.json (the same section and identity: a line number, a pending / held entry's
// "entry" key (older exports: the whole entry), an artifact id): the first is used, the others are marked and
// reported as duplicate_entry (round-5 review). A marked entry is skipped everywhere.
const char* kDupMark = "_duplicate_entry";
void dedupe_companion(J& comp, OJ& not_imported) {
    if (!comp.is_object()) return;
    for (const char* section : {"lines", "pending", "held", "artifacts"}) {
        if (!comp.contains(section) || !comp[section].is_array()) continue;
        std::set<std::string> seen;
        J& list = comp[section];
        for (size_t i = 0; i < list.size(); ++i) {
            const J& e = list[i];
            if (!e.is_object()) continue;
            std::string id;
            const std::string sec = section;
            if (sec == "lines") {
                if (!e.contains("line") || !e["line"].is_number_integer()) continue;
                id = std::to_string(e["line"].get<int64_t>());
            } else if (sec == "artifacts") {
                if (!e.contains("id") || !e["id"].is_string()) continue;
                id = e["id"].get<std::string>();
            } else {
                id = e.contains("entry") && e["entry"].is_string() ? "e:" + e["entry"].get<std::string>() : "d:" + e.dump();
            }
            if (seen.insert(id).second) continue;
            not_imported.push_back(not_imported_entry(OJ{{"file", "rows_json"}, {"section", sec}, {"index", int64_t(i)}},
                                                      "duplicate_entry", "the same entry appears twice in rows.json: the first is used"));
            list[i] = J{{kDupMark, true}};
        }
    }
}

// The companion entries of the CSV lines (round-5 review): by line number first; a line that no longer fits its
// entry is tried against the entries not used yet (a line removed from the middle shifts the numbers). An entry that
// no CSV line uses, and whose line number is not a CSV line that is there (edited: imported without details, or
// unreadable: reported as such), is a line missing from the file (cut short): reported as missing_csv_line.
template <class Line, class Fits>
std::map<int64_t, const J*> match_lines(const J& comp, const std::vector<Line>& parsed, Fits fits, OJ* not_imported) {
    std::map<int64_t, const J*> out;
    if (!comp.is_object() || !comp.contains("lines") || !comp["lines"].is_array()) return out;
    const J& list = comp["lines"];
    std::map<int64_t, size_t> by_num;
    for (size_t i = 0; i < list.size(); ++i)
        if (list[i].is_object() && list[i].contains("line") && list[i]["line"].is_number_integer())
            by_num.emplace(list[i]["line"].get<int64_t>(), i);
    std::vector<bool> used(list.size(), false);
    std::set<int64_t> present, unmatched;
    for (const auto& l : parsed) {
        present.insert(l.line);
        if (!l.reasons.empty()) continue;
        auto it = by_num.find(l.line);
        if (it != by_num.end() && fits(list[it->second], l)) used[it->second] = true, out[l.line] = &list[it->second];
        else unmatched.insert(l.line);
    }
    for (const auto& l : parsed) {
        if (!unmatched.count(l.line)) continue;
        for (size_t i = 0; i < list.size(); ++i)
            if (!used[i] && list[i].is_object() && list[i].contains("line") && fits(list[i], l)) {
                used[i] = true, out[l.line] = &list[i];
                unmatched.erase(l.line);
                break;
            }
    }
    if (not_imported)
        for (size_t i = 0; i < list.size(); ++i) {
            if (used[i] || !list[i].is_object() || !list[i].contains("line") || !list[i]["line"].is_number_integer()) continue;
            const int64_t n = list[i]["line"].get<int64_t>();
            bool there = false;  // the CSV line of that number is there and not used by another entry
            for (const auto& l : parsed)
                if (l.line == n && (!l.reasons.empty() || unmatched.count(n))) there = true;
            if (there) continue;
            not_imported->push_back(not_imported_entry(
                OJ{{"file", "rows_json"}, {"section", "lines"}, {"index", int64_t(i)}}, "missing_csv_line",
                "CSV line " + std::to_string(n) + " is not in the file (cut short or edited): its row was not imported"));
        }
    return out;
}

ImportInput import_input(const J& ev, const ImportOpts& o) {
    const J& file = ev.at("file");
    ImportInput in;
    if (file.contains("csv")) {
        const std::string& text = req_str(file, "csv");
        in.sha = sha256_hex(text);
        if (file.contains("sha256") && opt_str(file, "sha256") != in.sha) invalid("file.sha256 does not match the CSV bytes");
        in.grid = sheet::from_csv(text);
    } else if (file.contains("cells")) {
        in.sha = sha256_hex(file["cells"].dump());
        in.grid = sheet::from_cells(file["cells"]);
    } else invalid("import file needs \"csv\" (text) or \"cells\" (rows of cells)");
    if (!o.range.is_null()) {
        in.grid = sheet::take_range(in.grid, o.range);
        in.sha = sha256_hex(in.sha + "|range:" + o.range.dump());
    }
    return in;
}

}  // namespace

// Dry run: parse and map every line, write nothing.
// options.apply_settings (pass15f): the import brings the file's own settings (file.settings: the export's
// book-settings.json, as an object or its JSON text) into the book before its lines, on the same path for the dry
// run and the real import. Without the option the import reads only the CSV and its rows.json, as before.
bool Ledger::import_settings_of(const J& ev) {
    if (!ev.contains("options") || !ev["options"].is_object() || !ev["options"].contains("apply_settings")) return false;
    const J& o = ev["options"]["apply_settings"];
    if (!o.is_boolean()) invalid("options.apply_settings must be true or false");
    if (!o.get<bool>()) return false;
    if (!ev.contains("file") || !ev["file"].is_object() || !ev["file"].contains("settings") || ev["file"]["settings"].is_null())
        invalid("options.apply_settings needs file.settings (the export's book-settings.json)");
    return true;
}

// The file's settings, as the app used to bring them with its own calls before the import (book_exchange.dart
// settingsSetup and confirm): one partial setup (book_start when the file's is earlier, the classifier when the book
// has none, the file's categories merged into the active set, payment methods, budgets, fx_rates, fixed items
// without their `account`), then the file's deleted categories (a category delete event "<event_id>-catdel-<id>"
// when the category and its target are both live), then its active rules this book does not have (a rule add event
// "<event_id>-rule-<rule_id>"). Part of the import's transaction and undo step: a refused import leaves nothing.
OJ Ledger::import_settings(const J& ev, const std::string& eid, const std::string& received) {
    const J& f = ev["file"];
    OJ raw_ev = raw_ordered(ev);  // the call's own key order (rule records keep theirs)
    OJ st;
    if (f["settings"].is_string()) {
        st = OJ::parse(f["settings"].get<std::string>(), nullptr, false);
        if (st.is_discarded()) invalid("file.settings is not JSON");
    } else if (raw_ev.contains("file") && raw_ev["file"].is_object() && raw_ev["file"].contains("settings")) {
        st = raw_ev["file"]["settings"];
    } else {
        st = OJ::parse(f["settings"].dump());
    }
    if (!st.is_object()) invalid("file.settings must be an object");
    auto arr = [&](const char* k) {
        if (!st.contains(k) || st[k].is_null()) return OJ::array();
        if (!st[k].is_array()) invalid(std::string("file.settings.") + k + " must be an array");
        return st[k];
    };
    std::string deletes_mode = "unused";  // pass15g: a file's category delete applies only where the book does not use it
    if (ev.contains("options") && ev["options"].is_object() && ev["options"].contains("settings_deletes") &&
        !ev["options"]["settings_deletes"].is_null()) {
        const J& m = ev["options"]["settings_deletes"];
        if (!m.is_string() || (m != "unused" && m != "force")) invalid("options.settings_deletes must be unused or force");
        deletes_mode = m.get<std::string>();
    }
    struct BatchOn {  // the parts below are this import's action, not undo steps of their own
        bool& f;
        bool was;
        ~BatchOn() { f = was; }
    } guard{batch_, batch_};
    batch_ = true;
    // the book as it is before the settings: what it uses, and what the report compares against
    const Book b0 = book();
    auto snapshot = [&]() {
        const Book bb = book();
        OJ snap = OJ::object();
        OJ cats = OJ::array(), bud = OJ::object(), pms = OJ::array(), fixed = OJ::array(), rules = OJ::array();
        for (const auto& c : bb.categories) cats.push_back(c.first);
        {
            Stmt q(db_, "SELECT category, from_month, monthly FROM budget WHERE set_id=? ORDER BY category, from_month");
            q.args(bb.set_id);
            while (q.step()) bud[q.text(0) + "@" + q.text(1)] = q.null(2) ? OJ(nullptr) : OJ(q.i64(2));
        }
        {
            Stmt q(db_, "SELECT id FROM payment_method ORDER BY id");
            while (q.step()) pms.push_back(q.text(0));
        }
        {
            Stmt q(db_, "SELECT id FROM fixed_item ORDER BY id");
            while (q.step()) fixed.push_back(q.text(0));
        }
        for (const OJ& r : user_rules()) rules.push_back(r["rule_id"]);
        snap["categories"] = cats, snap["budgets"] = bud, snap["payment_methods"] = pms, snap["fixed_items"] = fixed;
        snap["rules"] = rules;
        return snap;
    };
    const OJ before = snapshot();
    // what the book itself uses a category for (before the file's settings come in): rows (live or held), purchase
    // items and adjustments, budget records, rules, fixed items
    auto uses_of = [&](const std::string& id) {
        OJ u = OJ::array();
        auto any = [&](const char* sql, bool with_set) {
            Stmt q(db_, sql);
            if (with_set) q.args(b0.set_id, id);
            else q.args(id);
            return q.step();
        };
        if (any("SELECT 1 FROM log_row WHERE category=? AND state<>'discarded' LIMIT 1", false)) u.push_back("rows");
        if (art_ && (any("SELECT 1 FROM item WHERE category=? LIMIT 1", false) ||
                     any("SELECT 1 FROM adjustment WHERE category=? LIMIT 1", false)))
            u.push_back("items");
        if (any("SELECT 1 FROM budget WHERE set_id=? AND category=? LIMIT 1", true)) u.push_back("budgets");
        for (const OJ& r : user_rules())
            if (r.value("active", OJ(true)) != false && r.contains("action") && r["action"].is_object() &&
                r["action"].value("category", std::string()) == id) {
                u.push_back("rules");
                break;
            }
        if (any("SELECT 1 FROM fixed_item WHERE set_id=? AND category=? LIMIT 1", true)) u.push_back("fixed_items");
        return u;
    };
    std::map<std::string, OJ> uses;
    for (const OJ& d : arr("deleted_categories"))
        if (d.is_object() && d.contains("id") && d["id"].is_string() && b0.parent.count(d["id"].get<std::string>()))
            uses[d["id"].get<std::string>()] = uses_of(d["id"].get<std::string>());
    {
        const Book b = book();
        J doc = J::object();
        doc["op"] = "setup";
        if (st.contains("book_start") && st["book_start"].is_string()) {
            const std::string there = st["book_start"].get<std::string>();
            if (b.book_start.empty() || there < b.book_start) doc["book_start"] = there;
        }
        if (b.classifier.empty() && st.contains("classifier") && st["classifier"].is_string()) doc["classifier"] = J(st["classifier"]);
        if (st.contains("category_set") && st["category_set"].is_object()) {
            const OJ& cs = st["category_set"];
            J cats = J::array();
            if (cs.contains("categories") && cs["categories"].is_array())
                for (const OJ& c : cs["categories"]) {
                    if (!c.is_object()) invalid("file.settings.category_set.categories: an entry is not an object");
                    cats.push_back(J{{"id", J(c.value("id", OJ(nullptr)))}, {"label", J(c.value("label", OJ(nullptr)))},
                                     {"parent", J(c.value("parent", OJ(nullptr)))}});
                }
            if (!cats.empty())
                doc["category_set"] = J{{"id", !b.set_id.empty() ? J(b.set_id) : J(cs.value("id", OJ(nullptr)))}, {"categories", cats}};
        }
        for (const char* k : {"payment_methods", "budgets"}) {
            OJ a = arr(k);
            if (!a.empty()) doc[k] = J::parse(a.dump());
        }
        if (st.contains("fx_rates") && st["fx_rates"].is_object() && !st["fx_rates"].empty()) doc["fx_rates"] = J::parse(st["fx_rates"].dump());
        J fixed = J::array();
        for (const OJ& x : arr("fixed_items")) {
            if (!x.is_object()) invalid("file.settings.fixed_items: an entry is not an object");
            J y = J::parse(x.dump());
            y.erase("account");
            fixed.push_back(y);
        }
        if (!fixed.empty()) doc["fixed_items"] = fixed;
        if (doc.size() > 1) setup(doc);
    }
    std::set<std::string> live;
    const OJ cdoc = categories_doc();  // kept: a range over a member of a temporary would dangle
    for (const OJ& c : cdoc["categories"]) live.insert(c["id"].get<std::string>());
    OJ deleted = OJ::array(), skipped = OJ::array();
    int64_t refiled = 0;
    for (const OJ& d : arr("deleted_categories")) {
        if (!d.is_object() || !d.contains("id") || !d["id"].is_string() || !d.contains("reassigned_to") || !d["reassigned_to"].is_string())
            invalid("file.settings.deleted_categories: an entry needs id and reassigned_to");
        const std::string id = d["id"].get<std::string>(), to = d["reassigned_to"].get<std::string>();
        if (!live.count(id)) {  // nothing to delete here (never in this book, or deleted already)
            skipped.push_back(OJ{{"id", id}, {"reason", "not_in_book"}});
            continue;
        }
        if (!live.count(to) || to == id) {
            skipped.push_back(OJ{{"id", id}, {"reason", "missing_target"}, {"reassigned_to", to}});
            continue;
        }
        auto u = uses.find(id);
        if (deletes_mode != "force" && u != uses.end() && !u->second.empty()) {
            skipped.push_back(OJ{{"id", id}, {"reason", "in_use"}, {"uses", u->second}});
            continue;
        }
        const std::string sub = eid + "-catdel-" + id;
        J e{{"event_id", sub}, {"received", received}, {"source", "category"}, {"op", "delete"},
            {"category", J{{"id", id}, {"reassign_to", to}}}};
        OJ r = apply_book_event(book(), e, sub, received);
        if (r.contains("rows_changed") && r["rows_changed"].is_array()) refiled += int64_t(r["rows_changed"].size());
        deleted.push_back(OJ{{"id", id}, {"reassigned_to", to}});
        live.erase(id);
    }
    std::set<std::string> have;
    const OJ rdoc = rules_doc(J::object());
    for (const OJ& r : rdoc["rules"]) have.insert(r["rule_id"].get<std::string>());
    for (const OJ& r : arr("rules")) {
        if (!r.is_object() || !r.contains("rule_id") || !r["rule_id"].is_string()) invalid("file.settings.rules: an entry needs rule_id");
        if (r.value("active", OJ(true)) == false || have.count(r["rule_id"].get<std::string>())) continue;
        OJ rule = OJ::object();
        for (auto it = r.begin(); it != r.end(); ++it)
            if (it.key() != "active" && it.key() != "removed") rule[it.key()] = it.value();
        const std::string sub = eid + "-rule-" + r["rule_id"].get<std::string>();
        OJ e{{"event_id", sub}, {"received", received}, {"source", "rule"}, {"op", "add"}, {"rule", rule}};
        const std::string keep = raw_;
        raw_ = e.dump();  // the rule record keeps the file's key order
        try {
            apply_book_event(book(), J::parse(raw_), sub, received);
        } catch (...) {
            raw_ = keep;
            throw;
        }
        raw_ = keep;
        have.insert(r["rule_id"].get<std::string>());
    }
    // the report: what the settings changed in this book (the same in the dry run and the real import)
    const OJ after = snapshot();
    auto added = [&](const char* k) {
        OJ out = OJ::array();
        std::set<std::string> had;
        for (const OJ& x : before[k]) had.insert(x.get<std::string>());
        for (const OJ& x : after[k])
            if (!had.count(x.get<std::string>())) out.push_back(x);
        return out;
    };
    int64_t b_added = 0, b_replaced = 0, b_removed = 0;
    for (auto it = after["budgets"].begin(); it != after["budgets"].end(); ++it) {
        if (!before["budgets"].contains(it.key())) ++b_added;
        else if (before["budgets"][it.key()] != it.value()) ++b_replaced;
    }
    for (auto it = before["budgets"].begin(); it != before["budgets"].end(); ++it)
        if (!after["budgets"].contains(it.key())) ++b_removed;
    OJ cats_added = OJ::array();
    for (const OJ& c : added("categories"))
        if (!std::any_of(deleted.begin(), deleted.end(), [&](const OJ& d) { return d["id"] == c; })) cats_added.push_back(c);
    return OJ{{"categories_added", cats_added},
              {"categories_deleted", deleted},
              {"deletes_skipped", skipped},
              {"rows_refiled", refiled},
              {"budgets_added", b_added},
              {"budgets_replaced", b_replaced},
              {"budgets_removed", b_removed},
              {"payment_methods_added", int64_t(added("payment_methods").size())},
              {"fixed_items_added", int64_t(added("fixed_items").size())},
              {"rules_added", int64_t(added("rules").size())}};
}

// The dry run of an import (pass15e): the real import, the same code path (Ledger::apply with the event less its
// dry_run option), run inside a savepoint that is rolled back, so the tables are byte-identical afterwards (the undo
// journal included). Its result is the real result plus two keys: dry_run (true) and preview (the file as read:
// same_file_as, header_line, columns, one entry per CSV line with its values, the ids it maps to, and its status as
// read: ok, held for an unmapped label, rejected when it cannot be read). Where the real run refuses, the dry run
// returns {dry_run, will_refuse: true, refusal: the real run's chobo_last_error object {status, code, message},
// not_imported: the lines that cause it (on_reject refuse), preview}. No count is computed here: the counts are the
// import's own (lines, held, details, not_imported).
OJ Ledger::import_dry_run(const J& ev) {
    J real = ev;
    real["options"].erase("dry_run");
    OJ res, refusal;
    bool refused = false;
    refused_lines_ = OJ::array();
    {
        struct Rollback {  // whatever happens inside, nothing stays
            Db& db;
            int depth;
            ~Rollback() {
                sqlite3_exec(db.raw(), "ROLLBACK TO import_dry_run", nullptr, nullptr, nullptr);
                sqlite3_exec(db.raw(), "RELEASE import_dry_run", nullptr, nullptr, nullptr);
                db.tx_depth = depth;
            }
        } guard{db_, db_.tx_depth};
        db_.exec("SAVEPOINT import_dry_run");
        db_.tx_depth = guard.depth + 1;  // the real path's Tx nests in the savepoint (its commit does not end it)
        try {
            res = apply(real);
        } catch (const StoreError& err) {
            refused = true;
            refusal = OJ{{"status", err.status}, {"code", err.code}, {"message", std::string(err.what())}};
        }
    }
    OJ preview = nullptr;
    try {
        if (import_settings_of(ev)) {  // the file as read against the book with the file's settings (pass15f), rolled back
            struct Rollback {
                Db& db;
                int depth;
                ~Rollback() {
                    sqlite3_exec(db.raw(), "ROLLBACK TO import_dry_run_settings", nullptr, nullptr, nullptr);
                    sqlite3_exec(db.raw(), "RELEASE import_dry_run_settings", nullptr, nullptr, nullptr);
                    db.tx_depth = depth;
                }
            } guard{db_, db_.tx_depth};
            db_.exec("SAVEPOINT import_dry_run_settings");
            db_.tx_depth = guard.depth + 1;
            begin_action("dry run settings", req_str(ev, "received"));
            import_settings(ev, ev.value("event_id", std::string("dry-run")), req_str(ev, "received"));
            preview = import_preview(ev);
        } else {
            preview = import_preview(ev);
        }
    } catch (const StoreError&) {  // the file (or its settings) cannot be read at all: the refusal says why
        preview = nullptr;
    }
    if (refused) {
        OJ out{{"dry_run", true}, {"will_refuse", true}, {"refusal", refusal}, {"not_imported", refused_lines_}};
        if (!preview.is_null()) out["preview"] = preview;
        return out;
    }
    res["dry_run"] = true;
    res["preview"] = preview;
    return res;
}

// the file as read, for the dry run's preview: no import accounting (that is the import's own result)
OJ Ledger::import_preview(const J& ev) {
    const std::string received = req_str(ev, "received");
    date_of(received.substr(0, 10), "received");
    Book b = book();
    ImportOpts o = read_import_opts(ev, b, received);
    ImportInput in = import_input(ev, o);
    OJ out = OJ::object();
    {
        Stmt s(db_, "SELECT intake_key FROM import_file WHERE sha256=?");
        s.args(in.sha);
        out["same_file_as"] = s.step() ? OJ(s.text(0)) : OJ(nullptr);
    }
    size_t first = 0;
    sheet::Header h = sheet::read_header(in.grid, first);
    OJ cols = OJ::object();
    for (int f = 0; f < sheet::kFieldCount; ++f)
        cols[sheet::field_name(sheet::Field(f))] = h.col[f] >= 0 ? OJ(h.name[f]) : OJ(nullptr);
    out["header_line"] = h.line;
    out["columns"] = cols;
    std::vector<ImportLine> lines = parse_lines(in.grid, h, first, o);
    OJ rows = OJ::array();
    for (auto& l : lines) {
        Row r = import_row(b, o, l, "preview", in.sha);
        OJ x = OJ::object();
        x["line"] = l.line;
        x["status"] = l.status();
        x["reasons"] = l.reasons;
        x["values"] = line_values(l, b.currency_digits);
        x["category_id"] = r.category.empty() ? OJ(nullptr) : OJ(r.category);
        x["payment_method_id"] = r.payment_method.empty() ? OJ(nullptr) : OJ(r.payment_method);
        x["unmapped"] = unmapped_doc(l);
        rows.push_back(x);
    }
    out["rows"] = rows;
    return out;
}

OJ Ledger::apply_import(const Book& b, const J& ev, const std::string& eid, const std::string& received) {
    ImportOpts o = read_import_opts(ev, b, received);
    ImportInput in = import_input(ev, o);
    const std::string& sha = in.sha;
    OJ out;
    out["event_id"] = eid;
    OJ lines = OJ::array(), decisions = OJ::array();
    Stmt s(db_, "SELECT intake_key FROM import_file WHERE sha256=?");
    s.args(sha);
    if (s.step()) {  // rule 1: same file, rejected as a whole; its lines are not checked further
        std::string first = s.text(0);
        Intake x;
        x.key = x.event_id = eid, x.kind = "file", x.source = "import", x.received = received;
        x.outcome = "rejected_same_file", x.duplicate_of = first, x.count_date = received.substr(0, 10), x.file_sha256 = sha;
        insert_intake(db_, next_seq(), x);
        std::vector<int> data_lines;
        try {
            size_t f0 = 0;
            sheet::Header h = sheet::read_header(in.grid, f0);
            for (const auto& l : parse_lines(in.grid, h, f0, o)) data_lines.push_back(l.line);
        } catch (const StoreError&) {
        }
        for (int line : data_lines) {
            Intake y = x;
            y.key = eid + "/" + std::to_string(line), y.kind = "file_line", y.line = line, y.count_date.reset();
            insert_intake(db_, next_seq(), y);
            lines.push_back(OJ{{"line", line}, {"key", y.key}, {"outcome", y.outcome}, {"duplicate_of", first}});
        }
        out["outcome"] = x.outcome;
        out["duplicate_of"] = first;
        out["lines"] = lines;
        out["decisions_needed"] = decisions;
        return out;
    }
    size_t first = 0;
    sheet::Header h = sheet::read_header(in.grid, first);
    std::vector<ImportLine> parsed = parse_lines(in.grid, h, first, o);
    std::vector<Row> rows;
    std::string refused;
    int n_refused = 0;
    for (auto& l : parsed) {
        rows.push_back(import_row(b, o, l, eid, sha));
        if (!l.reasons.empty() && ++n_refused <= 5) {
            refused += (refused.empty() ? "" : "; ") + std::string("line ") + std::to_string(l.line) + ": ";
            for (size_t k = 0; k < l.reasons.size(); ++k) refused += (k ? ", " : "") + l.reasons[k];
        }
    }
    // our own export (with its rows.json companion) never refuses the whole file for one line: such lines are left out
    // and reported in not_imported; a plain CSV keeps the option's default (refuse: the user fixes the file)
    const bool own_export = !companion_of(ev).is_null() && !(ev.contains("options") && ev["options"].is_object() &&
                                                            ev["options"].contains("on_reject"));
    if (n_refused && !o.skip_rejected && !own_export) {
        refused_lines_ = OJ::array();  // the dry run lists them (pass15e)
        for (const auto& l : parsed)
            if (!l.reasons.empty()) {
                std::string why;
                for (size_t k = 0; k < l.reasons.size(); ++k) why += (k ? "; " : "") + l.reasons[k];
                refused_lines_.push_back(not_imported_entry(OJ{{"file", "csv"}, {"line", l.line}}, l.codes[0], why));
            }
        invalid("import: " + std::to_string(n_refused) + " line(s) cannot be read (" + refused +
                "); nothing was imported. Fix them, or pass options.on_reject = \"skip\"");
    }
    // a book whose migration was deferred cannot hold everything a newer export carries: refused before anything is
    // written (round-5 review), never a half import or a raw constraint error
    if (const J c0 = companion_of(ev); c0.is_object()) {
        if (art_ && !unalloc_ && c0.contains("artifacts") && c0["artifacts"].is_array())
            for (const J& d : c0["artifacts"])
                if (d.is_object() && d.contains("adjustments") && d["adjustments"].is_array())
                    for (const J& a : d["adjustments"])
                        if (a.is_object() && a.value("kind", std::string()) == "unallocated")
                            fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "this file needs schema 7 (run the migration)");
        if (c0.contains("duplicates_separate") && c0["duplicates_separate"].is_array() && !c0["duplicates_separate"].empty() &&
            !scalar_i64(db_, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='dup_separate'"))
            fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "this file needs schema 8 (run the migration)");
    }
    Intake x;
    x.key = x.event_id = eid, x.kind = "file", x.source = "import", x.received = received, x.outcome = "added";
    x.file_sha256 = sha;
    insert_intake(db_, next_seq(), x);
    const J& file = ev.at("file");
    Stmt(db_, "INSERT INTO import_file(sha256,intake_key,file_id,name) VALUES(?,?,?,?)")
        .args(sha, eid, opt_str(file, "file_id"), opt_str(file, "name"))
        .run();
    OJ held = OJ::array(), unmapped = OJ::object(), not_imported = OJ::array();
    J comp = companion_of(ev);
    dedupe_companion(comp, not_imported);
    const auto by_line = match_lines(comp, parsed, [&](const J& e, const ImportLine& l) {
        return companion_match(b, e, l.date, l.currency, l.amount).has_value();
    }, &not_imported);
    int64_t n_det = 0, n_nodet = 0;
    std::map<std::string, size_t> line_at;  // a CSV line's intake key -> its entry in `lines`
    std::vector<ArtLink> art_links;  // rows.json v2: rows that shared an artifact
    std::vector<std::pair<std::string, std::string>> held_art;  // held line key -> its exported artifact
    std::map<std::string, J> siblings;  // exported purchase -> the intake keys of its lines so far
    // duplicates stage 1: purchases the user marked separate are siblings of each other (never held against each other)
    std::map<std::string, std::set<std::string>> peers;  // "a:<exported artifact>" -> its separate peers
    if (comp.is_object() && comp.contains("duplicates_separate") && comp["duplicates_separate"].is_array())
        for (const J& d : comp["duplicates_separate"])
            if (d.is_object() && d.contains("members") && d["members"].is_array())
                for (const J& m1 : d["members"])
                    for (const J& m2 : d["members"])
                        if (m1.is_string() && m2.is_string() && m1 != m2) peers["a:" + m1.get<std::string>()].insert("a:" + m2.get<std::string>());
    auto sibs = [&](const std::string& group) {
        J v = siblings[group];
        for (const auto& p : peers[group])
            for (const J& k : siblings[p]) v.push_back(k);
        return v;
    };
    auto link = [&](const J* entry, const std::string& row_id, const std::string& key) {
        if (entry && entry->contains("artifact") && (*entry)["artifact"].is_string())
            art_links.push_back(ArtLink{(*entry)["artifact"].get<std::string>(), row_id, key});
    };
    for (size_t k = 0; k < parsed.size(); ++k) {
        ImportLine& l = parsed[k];
        const std::string key = eid + "/" + std::to_string(l.line);
        const std::string st = l.status();
        if (st == "rejected") {  // left out (on_reject skip, or our own export): listed in not_imported
            std::string why;
            for (size_t i = 0; i < l.reasons.size(); ++i) why += (i ? "; " : "") + l.reasons[i];
            not_imported.push_back(not_imported_entry(OJ{{"file", "csv"}, {"line", l.line}}, l.codes[0], why));
            continue;
        }
        const J* entry = nullptr;
        std::optional<Detail> d;
        if (!comp.is_null()) {  // a line whose companion entry no longer matches it is restored as plain CSV
            auto it = by_line.find(l.line);
            if (it != by_line.end() && (d = companion_match(b, *it->second, l.date, l.currency, l.amount))) entry = it->second;
            (d ? n_det : n_nodet) += 1;
        }
        if (st == "held") {
            count_unmapped(unmapped, "category", l.unmapped_cat);
            count_unmapped(unmapped, "payment_method", l.unmapped_pay);
            OJ vals = line_values(l, b.currency_digits);
            vals["file_sha256"] = sha;
            if (entry) vals["rows_json"] = OJ::parse(entry->dump());
            Stmt(db_, "INSERT INTO import_hold(key,event_id,line,received,row,unmapped,ord) VALUES(?,?,?,?,?,?,"
                      "(SELECT coalesce(max(ord),0)+1 FROM import_hold))")
                .args(key, eid, int64_t(l.line), received, py_dumps(vals), py_dumps(unmapped_doc(l)))
                .run();
            if (entry && entry->contains("artifact") && (*entry)["artifact"].is_string())
                held_art.emplace_back(key, (*entry)["artifact"].get<std::string>());
            held.push_back(OJ{{"line", l.line}, {"key", key}, {"unmapped", unmapped_doc(l)}});
            if (!comp.is_null()) held.back()["details"] = bool(d);
            continue;
        }
        Row& r = rows[k];
        if (d) apply_detail(r, *d);
        finish_row(b, r);
        // the exported purchase it belonged to: v2 its artifact, v1 its event
        std::string group;
        if (entry && entry->contains("artifact") && (*entry)["artifact"].is_string()) group = "a:" + (*entry)["artifact"].get<std::string>();
        else if (entry && entry->contains("event_id") && (*entry)["event_id"].is_string()) group = "e:" + (*entry)["event_id"].get<std::string>();
        J extra = J::object();
        if (!group.empty()) extra["siblings"] = sibs(group);
        if (!comp.is_null()) extra["same_file"] = eid;
        OJ a = accept(b, key, eid, l.line, d ? d->source : std::string("import"), received, {r}, extra, "import");
        if (!group.empty()) siblings[group].push_back(key);
        if (d && a["outcome"] == "added") link_fixed(*d, r.row_id);
        link(entry, r.row_id, key);
        lines.push_back(OJ{{"line", l.line}, {"key", a["key"]}, {"outcome", a["outcome"]}, {"duplicate_of", a["duplicate_of"]}});
        if (!comp.is_null()) {  // pass15f: restored with its details or without (the count's own decision, per line)
            lines.back()["details"] = bool(d);
            line_at[key] = lines.size() - 1;
        }
        if (a["outcome"] == "flagged_possible_duplicate") decisions.push_back(a);
    }
    if (!comp.is_null()) {  // the pending rows (not in the CSV)
        std::vector<Detail> dets;
        std::vector<size_t> pidx, hidx;
        std::vector<Row> pend = companion_pending(b, comp, eid, dets, "pending", &pidx, &not_imported);
        // each companion row in its own savepoint: one that cannot be placed is left out and reported
        auto placed = [&](const std::string& section, size_t index, const std::function<void()>& f) {
            db_.exec("SAVEPOINT import_entry");
            try {
                f();
                db_.exec("RELEASE import_entry");
            } catch (const StoreError& err) {
                db_.exec("ROLLBACK TO import_entry");
                db_.exec("RELEASE import_entry");
                not_imported.push_back(not_imported_entry(OJ{{"file", "rows_json"}, {"section", section}, {"index", int64_t(index)}},
                                                          "not_placed", err.what()));
            }
        };
        for (size_t i = 0; i < pend.size(); ++i) placed("pending", pidx[i], [&] {
            const J& pe = comp["pending"][pidx[i]];
            std::string group;
            if (pe.contains("artifact") && pe["artifact"].is_string()) group = "a:" + pe["artifact"].get<std::string>();
            else if (pe.contains("event_id") && pe["event_id"].is_string()) group = "e:" + pe["event_id"].get<std::string>();
            J extra = J::object();
            if (!group.empty()) extra["siblings"] = sibs(group);
            extra["same_file"] = eid;
            OJ a = accept(b, eid + "/p" + std::to_string(i + 1), eid, std::nullopt, dets[i].source, received, {pend[i]}, extra,
                          "import");
            if (!group.empty()) siblings[group].push_back(eid + "/p" + std::to_string(i + 1));
            if (a["outcome"] == "added") link_fixed(dets[i], pend[i].row_id);
            link(&pe, pend[i].row_id, eid + "/p" + std::to_string(i + 1));
            if (a["outcome"] == "flagged_possible_duplicate") decisions.push_back(a);
        });
        // held rows (v8 exports): held again against the restored row they were held against (never against other
        // rows); one whose original is not in the file is counted
        std::vector<Detail> hdets;
        std::vector<Row> hrows = companion_pending(b, comp, eid, hdets, "held", &hidx, &not_imported);
        for (size_t i = 0; i < hrows.size(); ++i) placed("held", hidx[i], [&] {
            const J& he = comp["held"][hidx[i]];
            const std::string hkey = eid + "/h" + std::to_string(i + 1);
            J extra = J::object();
            extra["same_file"] = eid;
            if (he.contains("duplicate_of_artifact") && he["duplicate_of_artifact"].is_string())
                for (const auto& l : art_links)
                    if (l.exported == he["duplicate_of_artifact"].get<std::string>()) {
                        extra["held_against"] = l.artifact;  // the restored line's intake key
                        break;
                    }
            OJ a = accept(b, hkey, eid, std::nullopt, hdets[i].source, received, {hrows[i]}, extra, "import");
            link(&he, hrows[i].row_id, hkey);
            if (a["outcome"] == "flagged_possible_duplicate") decisions.push_back(a);
        });
        // artifact details that do not fit: the rows stay as imported (without the details), reported
        std::vector<std::pair<size_t, std::string>> bad_docs;
        const auto joined = restore_artifacts(b, comp, art_links, &bad_docs, o.deleted_to);
        for (const auto& [i, why] : bad_docs) {
            const std::string ex = comp["artifacts"][i]["id"].get<std::string>();
            for (const auto& l : art_links) {
                const auto slash = l.artifact.rfind('/');
                const std::string tail = slash == std::string::npos ? "" : l.artifact.substr(slash + 1);
                if (l.exported == ex && !tail.empty() && std::all_of(tail.begin(), tail.end(), [](char c) { return c >= '0' && c <= '9'; })) {
                    --n_det, ++n_nodet;  // a CSV line restored without its details after all
                    if (auto li = line_at.find(l.artifact); li != line_at.end()) lines[li->second]["details"] = false;
                }
            }
            not_imported.push_back(not_imported_entry(OJ{{"file", "rows_json"}, {"section", "artifacts"}, {"index", int64_t(i)}},
                                                      "artifact_details_invalid",
                                                      "the purchase's details do not fit (" + why + "): its rows were imported without them"));
        }
        out["details"] = OJ{{"restored", n_det}, {"restored_without_details", n_nodet}, {"pending", int64_t(pend.size())}};
        if (!hrows.empty()) out["details"]["held"] = int64_t(hrows.size());
        restore_separate(comp, joined);  // groups marked separate stay separate under the new artifact ids
        // a held line joins its exported artifact when it is resolved: the artifact that holds the other lines of it
        // (artifact_join), or, when none of them was imported, the exported document itself (artifact_doc)
        for (const auto& [key, ex] : held_art) {
            OJ vals;
            {
                Stmt hs(db_, "SELECT row FROM import_hold WHERE key=?");
                hs.args(key);
                if (!hs.step()) continue;
                vals = OJ::parse(hs.text(0));
            }
            if (auto j = joined.find(ex); j != joined.end()) vals["artifact_join"] = j->second;
            else
                for (const J& d : comp.contains("artifacts") && comp["artifacts"].is_array() ? comp["artifacts"] : J::array())
                    if (d.is_object() && d.value("id", std::string()) == ex) vals["artifact_doc"] = OJ::parse(d.dump());
            Stmt(db_, "UPDATE import_hold SET row=? WHERE key=?").args(py_dumps(vals), key).run();
        }
    }
    out["outcome"] = "added";
    out["duplicate_of"] = nullptr;
    out["lines"] = lines;
    out["decisions_needed"] = decisions;
    // present only when they apply, so a clean import of this core's own export reads as before
    if (!held.empty()) out["held"] = held, out["unmapped"] = unmapped;
    // what was left out (pass15b: never the whole file; pass15d: one list, one shape): unreadable CSV lines and
    // companion entries that do not fit or cannot be placed. (The old `rejected` list of the same lines is gone.)
    if (!not_imported.empty()) out["not_imported"] = not_imported;
    if (!h.ignored.empty()) out["ignored_columns"] = h.ignored;
    return out;
}

// Held import lines: list, resolve with a label mapping, or discard.
OJ Ledger::import_held_doc() {
    OJ out = OJ::array();
    Stmt s(db_, "SELECT key, event_id, line, received, row, unmapped FROM import_hold ORDER BY ord");
    while (s.step())
        out.push_back(OJ{{"key", s.text(0)}, {"event_id", s.text(1)}, {"line", s.i64(2)}, {"received", s.text(3)},
                         {"values", OJ::parse(s.text(4))}, {"unmapped", OJ::parse(s.text(5))}});
    return out;
}

OJ Ledger::import_resolve(const J& in) {
    Book b = book();
    ImportOpts o;
    o.cat_map = read_map(in, "category_map", b.categories);
    o.pay_map = read_map(in, "payment_map", b.methods);
    const std::string at = opt_str(in, "at");
    struct Held {
        std::string key, eid, received, row;
        int64_t line;
    };
    std::vector<Held> all;
    {
        Stmt s(db_, "SELECT key, event_id, line, received, row FROM import_hold ORDER BY ord");
        while (s.step()) all.push_back(Held{s.text(0), s.text(1), s.text(3), s.text(4), s.i64(2)});
    }
    Tx tx(db_);
    begin_action("import_resolve", at);
    OJ resolved = OJ::array(), decisions = OJ::array(), unmapped = OJ::object();
    int64_t still = 0;
    for (const Held& hd : all) {
        J vals;
        {  // read again: an earlier line of this call may have given it its artifact to join
            Stmt s(db_, "SELECT row FROM import_hold WHERE key=?");
            s.args(hd.key);
            vals = J::parse(s.step() ? s.text(0) : hd.row);
        }
        ImportLine l = line_from_values(int(hd.line), vals, b.currency_digits);
        Row r = import_row(b, o, l, hd.eid, vals.value("file_sha256", std::string()));
        if (!l.reasons.empty()) invalid("held line " + hd.key + ": " + l.reasons[0]);
        if (std::string(l.status()) == "held") {
            ++still;
            count_unmapped(unmapped, "category", l.unmapped_cat);
            count_unmapped(unmapped, "payment_method", l.unmapped_pay);
            continue;
        }
        std::optional<Detail> d;
        if (vals.contains("rows_json")) d = companion_match(b, vals["rows_json"], l.date, l.currency, l.amount);
        if (d) apply_detail(r, *d);
        finish_row(b, r);
        Stmt(db_, "DELETE FROM import_hold WHERE key=?").args(hd.key).run();
        // rows.json v2: the line joins the artifact of its exported artifact (schema v6 step 2)
        const std::string ex = d && art_ && vals["rows_json"].contains("artifact") && vals["rows_json"]["artifact"].is_string()
                                   ? vals["rows_json"]["artifact"].get<std::string>() : std::string();
        if (!ex.empty() && vals.contains("artifact_join") && vals["artifact_join"].is_string()) {
            Stmt s(db_, "SELECT 1 FROM artifact WHERE id=?");
            s.args(vals["artifact_join"].get<std::string>());
            if (s.step()) r.artifact_id = vals["artifact_join"].get<std::string>();
        }
        OJ a = accept(b, hd.key, hd.eid, hd.line, d ? d->source : std::string("import"), hd.received, {r}, J::object(), "import");
        if (d && a["outcome"] == "added") link_fixed(*d, r.row_id);
        if (!ex.empty() && r.artifact_id.empty() && vals.contains("artifact_doc")) {
            const J comp{{"format", "chobo-rows-v2"}, {"artifacts", J::array({vals["artifact_doc"]})}};
            const auto joined = restore_artifacts(b, comp, {ArtLink{ex, r.row_id, hd.key}});
            if (joined.count(ex)) {  // the other held lines of that artifact join this one
                std::vector<std::pair<std::string, std::string>> rest;
                {
                    Stmt s(db_, "SELECT key, row FROM import_hold WHERE event_id=?");
                    s.args(hd.eid);
                    while (s.step()) rest.emplace_back(s.text(0), s.text(1));
                }
                for (const auto& [k, row] : rest) {
                    OJ v = OJ::parse(row);
                    if (!v.contains("rows_json") || !v["rows_json"].is_object() || v["rows_json"].value("artifact", std::string()) != ex) continue;
                    v.erase("artifact_doc");
                    v["artifact_join"] = joined.at(ex);
                    Stmt(db_, "UPDATE import_hold SET row=? WHERE key=?").args(py_dumps(v), k).run();
                }
            }
        }
        resolved.push_back(OJ{{"key", a["key"]}, {"line", hd.line}, {"outcome", a["outcome"]}, {"duplicate_of", a["duplicate_of"]}});
        if (a["outcome"] == "flagged_possible_duplicate") decisions.push_back(a);
    }
    tx.commit();
    return OJ{{"resolved", resolved}, {"still_held", still}, {"unmapped", unmapped}, {"decisions_needed", decisions}};
}

OJ Ledger::import_discard(const J& in) {
    const J& keys = opt_arr(in, "keys");
    Tx tx(db_);
    begin_action("import_discard", opt_str(in, "at"));
    int64_t n = 0;
    for (const J& k : keys) {
        if (!k.is_string()) invalid("keys must be strings");
        Stmt(db_, "DELETE FROM import_hold WHERE key=?").args(k.get<std::string>()).run();
        if (db_.changes() == 0) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no held import line " + k.get<std::string>());
        ++n;
    }
    tx.commit();
    return OJ{{"discarded", n}};
}

// ---------------------------------------------------------------- fixed items (list, delete)

OJ Ledger::fixed_items_doc() {  // in the shape setup takes, so an edit can send an entry back with changes
    Book b = book();
    std::map<std::string, std::string> method_label(b.methods.begin(), b.methods.end());
    OJ items = OJ::array();
    std::set<std::string> ids;
    Stmt s(db_, "SELECT id, label, category, payment_method, day, currency, amount_minor, from_month, to_month "
                "FROM fixed_item ORDER BY ord");
    while (s.step()) {
        OJ it;
        const std::string cur = s.text(5), pm = s.text(3);
        ids.insert(s.text(0));
        it["id"] = s.text(0);
        it["label"] = s.text(1);
        it["category"] = b.resolve(s.text(2));
        it["payment_method"] = pm;
        auto li = method_label.find(pm);
        it["account"] = li == method_label.end() ? OJ(nullptr) : OJ(li->second);
        it["day"] = s.i64(4);
        it["currency"] = cur;
        const int digits = b.currency_digits.count(cur) ? b.currency_digits.at(cur) : 0;
        if (cur == "JPY") it["amount"] = s.i64(6);
        else if (digits == 0) it["amount_foreign"] = s.i64(6);
        else it["amount_foreign"] = float_token(dec_float_token(minor_to_dec(s.i64(6), digits)));
        it["from"] = s.text(7);
        auto to = s.opt_text(8);
        it["to"] = to ? OJ(*to) : OJ(nullptr);
        items.push_back(it);
    }
    int n = 1;
    while (ids.count("fixed-" + std::to_string(n))) ++n;
    return OJ{{"fixed_items", items}, {"next_id", "fixed-" + std::to_string(n)}};
}

OJ Ledger::fixed_item_delete(const J& in) {
    const std::string id = req_str(in, "id");
    Tx tx(db_);
    {
        Stmt s(db_, "SELECT 1 FROM fixed_item WHERE id=?");
        s.args(id);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no fixed item " + id);
    }
    {
        Stmt s(db_, "SELECT f.month FROM fixed_actual f JOIN log_row r ON r.row_id=f.row_id WHERE f.item_id=? AND "
                    "r.state='live' ORDER BY f.month");
        s.args(id);
        if (s.step())
            fail_code(CHOBO_ERR_INVALID_INPUT, "in_use",
                      "fixed item " + id + " has a posted row (" + s.text(0) +
                          "): end it with 'to' in setup, or delete its rows first");
    }
    begin_action("fixed_item_delete " + id, opt_str(in, "at"));
    Stmt(db_, "DELETE FROM fixed_actual WHERE item_id=?").args(id).run();
    Stmt(db_, "DELETE FROM fixed_item WHERE id=?").args(id).run();
    tx.commit();
    return OJ{{"id", id}, {"outcome", "deleted"}};
}

Row Ledger::fixed_row(const Book& b, const std::string& item, const std::string& month, const std::string& eid) {
    check_month(month, "fixed month");
    Stmt s(db_, "SELECT label, category, payment_method, day, currency, amount_minor, from_month, to_month FROM fixed_item WHERE id=?");
    s.args(item);
    if (!s.step()) invalid("unknown fixed item " + item);
    std::optional<std::string> to = s.opt_text(7);
    if (month < s.text(6) || (to && month > *to)) invalid("fixed item " + item + " is not active in " + month);
    Row r;
    r.row_id = r.purchase_id = eid;
    int y = std::stoi(month.substr(0, 4)), m = std::stoi(month.substr(5, 2));
    int day = std::min<int>(int(s.i64(3)), civil::days_in_month(y, m));  // a day past the month's end -> last day
    r.date = civil::Date{y, m, day}.iso();
    if (r.date < b.book_start) invalid("fixed item " + item + " falls before the book start");
    r.category = s.text(1);
    r.payment_method = s.text(2);
    r.currency = s.text(4);
    r.amount_minor = s.i64(5);
    r.store = s.text(0);
    if (r.currency == "JPY") r.amount_jpy = r.amount_minor;
    else {
        Stmt q(db_, "SELECT rate FROM fx_rate WHERE currency=? AND month=?");
        q.args(r.currency, month);
        if (q.step()) {
            r.fx_rate = q.text(0);
            r.amount_jpy = fx_to_jpy(r.amount_minor, b.currency_digits.at(r.currency), parse_decimal(r.fx_rate));
        } else {
            r.no_rate = true;  // no rate for the month: posted in its own currency, no yen amount
        }
    }
    finish_row(b, r);
    return r;
}

// ---------------------------------------------------------------- decisions, undo, edits

OJ Ledger::decide(const J& d) {
    if (!d.is_object()) invalid("decision must be a JSON object");
    const std::string key = req_str(d, "key");
    std::string dec = req_str(d, "decision");
    if (v4()) {
        Stmt s(db_, "SELECT 1 FROM book_event WHERE event_id=?");
        s.args(key);
        if (s.step()) return decide_book_event(key, dec, opt_str(d, "at"), include_user_of(d, rule_include_user()));  // apply_to_past: accept | decline
    }
    if (dec == "skip") dec = "delete";  // the UI's "skip": the new purchase does not enter the ledger
    if (dec != "keep" && dec != "delete" && dec != "replace") invalid("decision must be keep, delete (skip) or replace");
    std::string outcome, received;
    std::optional<std::string> prior, dup;
    {
        Stmt s(db_, "SELECT outcome, decision, duplicate_of, received FROM intake WHERE key=?");
        s.args(key);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no intake " + key);
        outcome = s.text(0), prior = s.opt_text(1), dup = s.opt_text(2), received = s.text(3);
    }
    if (outcome != "flagged_possible_duplicate" || prior)
        fail_code(CHOBO_ERR_INVALID_INPUT, "conflict", key + " is not waiting for a decision");
    std::string at = opt_str(d, "at", received);
    Tx tx(db_);
    begin_action("decide " + key + " " + dec, at);
    if (dec == "delete") {
        Stmt(db_, "UPDATE log_row SET state='discarded', deleted_at=?, updated_at=? WHERE intake_key=? AND state='held'").args(at, at, key).run();
        Stmt(db_, "UPDATE intake SET decision='delete', in_ledger=0 WHERE key=?").args(key).run();
    } else {
        Stmt(db_, "UPDATE log_row SET state='live', updated_at=? WHERE intake_key=? AND state='held'").args(at, key).run();
        Stmt(db_, "UPDATE intake SET decision=?, in_ledger=1 WHERE key=?").args(dec, key).run();
        if (dec == "replace" && dup) {
            std::string target;
            {
                Stmt s(db_, "SELECT row_id FROM log_row WHERE intake_key=? AND state='live' ORDER BY ord LIMIT 1");
                s.args(*dup);
                if (s.step()) target = s.text(0);
            }
            Stmt(db_, "UPDATE log_row SET state='deleted', deleted_at=?, updated_at=? WHERE intake_key=? AND state='live'").args(at, at, *dup).run();
            Stmt(db_, "UPDATE intake SET in_ledger=0 WHERE key=?").args(*dup).run();
            if (!target.empty()) {
                Stmt s(db_, "SELECT row_id FROM log_row WHERE intake_key=?");
                s.args(key);
                std::vector<std::string> ids;
                while (s.step()) ids.push_back(s.text(0));
                for (const auto& id : ids)
                    Stmt(db_, "INSERT INTO row_link(row_id,idx,type,target) VALUES(?,(SELECT coalesce(max(idx),0)+1 FROM row_link WHERE row_id=?),'replaces',?)")
                        .args(id, id, target)
                        .run();
            }
        }
    }
    tx.commit();
    OJ o;
    o["key"] = key;
    o["decision"] = dec;
    o["duplicate_of"] = null_or(dup);
    return o;
}

OJ Ledger::undo() {
    Tx tx(db_);
    int64_t id = scalar_i64(db_, "SELECT coalesce(max(id),0) FROM undo_action");
    if (!id) fail_code(CHOBO_ERR_INVALID_INPUT, "nothing_to_undo", "the undo journal is empty");
    std::string label;
    {
        Stmt s(db_, "SELECT label FROM undo_action WHERE id=?");
        s.args(id);
        s.step();
        label = s.text(0);
    }
    std::vector<std::string> sqls;
    {
        Stmt s(db_, "SELECT sql FROM undo_log WHERE action=? ORDER BY seq DESC");
        s.args(id);
        while (s.step()) sqls.push_back(s.text(0));
    }
    db_.exec("PRAGMA defer_foreign_keys=ON");
    for (const auto& q : sqls) db_.exec(q);
    if (art_) {
        // The prior state is consistent, so this writes nothing; except after undoing an action from before the v6
        // migration, whose rows the migration's artifacts do not match: the repair is not an undo step of its own.
        const int64_t mark = scalar_i64(db_, "SELECT coalesce(max(seq),0) FROM undo_log");
        reconcile_touched();
        Stmt(db_, "DELETE FROM undo_log WHERE seq>?").args(mark).run();
    }
    Stmt(db_, "DELETE FROM undo_log WHERE action=?").args(id).run();
    Stmt(db_, "DELETE FROM undo_action WHERE id=?").args(id).run();
    tx.commit();
    OJ o;
    o["undone"] = label;
    o["statements"] = sqls.size();
    return o;
}

OJ Ledger::delete_row(const J& in) {
    const std::string id = req_str(in, "row_id");
    std::string at = opt_str(in, "at"), intake;
    {
        Stmt s(db_, "SELECT intake_key FROM log_row WHERE row_id=? AND state='live'");
        s.args(id);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no live row " + id);
        intake = s.text(0);
    }
    Tx tx(db_);
    begin_action("delete " + id, at);
    Stmt(db_, "UPDATE log_row SET state='deleted', deleted_at=?, updated_at=? WHERE row_id=?").args(at, at, id).run();
    Stmt(db_, "UPDATE intake SET in_ledger=0 WHERE key=? AND NOT EXISTS (SELECT 1 FROM log_row WHERE intake_key=? AND state='live')")
        .args(intake, intake)
        .run();
    tx.commit();
    return OJ{{"deleted", id}};
}

// {"row_id", "parts": [{"category", "weight"}], "at"?}: one row -> one row per part, amounts in
// proportion to the weights (split_alloc), linked same_purchase; the original row is deleted.
OJ Ledger::split_row(const J& in) {
    const std::string id = req_str(in, "row_id");
    Book b = book();
    Row r;
    std::string intake, source, state, at = opt_str(in, "at");
    {
        Stmt s(db_, std::string("SELECT purchase_id,intake_key,source,date,category,currency,amount_jpy,payment_method,store,claim,note,status,"
                                "state,file_sha256,") + (art_ ? "artifact_id" : "NULL") + " FROM log_row WHERE row_id=?");
        s.args(id);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no row " + id);
        r.purchase_id = s.text(0), intake = s.text(1), source = s.text(2), r.date = s.text(3), r.category = s.text(4);
        r.currency = s.text(5), r.amount_jpy = s.i64(6), r.payment_method = s.text(7), r.store = s.text(8);
        r.claim = s.i64(9) != 0, r.note = s.text(10), r.status = s.text(11), state = s.text(12), r.file_sha256 = s.text(13);
        r.artifact_id = s.text(14);
    }
    if (state != "live") invalid("row " + id + " is not in the ledger");
    if (r.currency != "JPY" || r.payment_method == "mixed") invalid("v1 splits JPY rows with a single payment method only");
    const J& parts = opt_arr(in, "parts");
    if (parts.size() < 2) invalid("a split needs >= 2 parts");
    std::vector<int64_t> w;
    for (const J& p : parts) w.push_back(req_int(p, "weight"));
    std::vector<int64_t> amounts = split_alloc(r.amount_jpy, w);
    Tx tx(db_);
    begin_action("split " + id, at);
    Stmt(db_, "UPDATE log_row SET state='deleted', deleted_at=?, updated_at=? WHERE row_id=?").args(at, at, id).run();
    std::vector<std::string> ids;
    for (size_t i = 0; i < parts.size(); ++i) ids.push_back(id + "-s" + std::to_string(i + 1));
    OJ out = OJ::array();
    for (size_t i = 0; i < parts.size(); ++i) {
        Row p = r;
        p.row_id = ids[i];
        p.category = req_str(parts[i], "category");
        p.amount_minor = p.amount_jpy = amounts[i];
        for (size_t k = 0; k < ids.size(); ++k)
            if (k != i) p.links.emplace_back("same_purchase", ids[k]);
        finish_row(b, p);
        insert_row(p, intake, source, "live", false, at);
        out.push_back(OJ{{"row_id", p.row_id}, {"category", p.category}, {"amount_jpy", p.amount_jpy}});
    }
    tx.commit();
    return OJ{{"split", id}, {"rows", out}};
}

// ---------------------------------------------------------------- documents

OJ Ledger::rows_doc(const J& in) {
    bool all = in.value("all", false);
    // optional {start, end}: inclusive purchase-date window, the same date rules as periods
    std::string lo = "0000-00-00", hi = "9999-99-99";
    if (in.contains("start") && !in["start"].is_null()) lo = date_of(req_str(in, "start"), "start").iso();
    if (in.contains("end") && !in["end"].is_null()) hi = date_of(req_str(in, "end"), "end").iso();
    if (lo > hi) invalid("rows: start is after end");
    Book b = book();
    OJ out = OJ::array();
    // order "entry" (schema v6): in entry order (the query reference's input)
    const bool entry = opt_str(in, "order") == "entry" && art_;
    Stmt s(db_, std::string("SELECT row_id,purchase_id,date,category,currency,amount_minor,amount_jpy,fx_rate,payment_method,store,"
                            "claim,note,status,source,intake_key,flag,state,file_sha256,") + (art_ ? "artifact_id" : "NULL") +
                    " FROM log_row WHERE date BETWEEN ? AND ?" + (all ? "" : " AND state='live'") + (entry ? " ORDER BY ord" : " ORDER BY date, row_id"));
    s.args(lo, hi);
    while (s.step()) {
        OJ r;
        std::string id = s.text(0), cur = s.text(4);
        r["row_id"] = id;
        r["purchase_id"] = s.text(1);
        r["date"] = s.text(2);
        r["category"] = s.text(3);
        r["currency"] = cur;
        int digits = b.currency_digits.count(cur) ? b.currency_digits[cur] : 0;
        if (digits == 0) r["amount_original"] = s.i64(5);
        else r["amount_original"] = float_token(dec_float_token(minor_to_dec(s.i64(5), digits)));
        r["amount_jpy"] = s.null(6) ? OJ(nullptr) : OJ(s.i64(6));  // null: kept in its own currency (no rate)
        auto fx = s.opt_text(7);
        r["fx_rate"] = fx ? float_token(*fx) : OJ(nullptr);
        std::string pm = s.text(8);
        r["payment_method"] = pm;
        if (pm == "mixed") {
            OJ parts = OJ::array();
            Stmt p(db_, "SELECT method, amount FROM payment_part WHERE row_id=? ORDER BY idx");
            p.args(id);
            while (p.step()) parts.push_back(OJ{{"method", p.text(0)}, {"amount", p.i64(1)}});
            r["payment_parts"] = parts;
        } else r["payment_parts"] = nullptr;
        r["store"] = s.text(9);
        r["claim"] = s.i64(10) != 0;
        r["note"] = s.text(11);
        r["status"] = s.text(12);
        OJ links = OJ::array();
        {
            Stmt l(db_, "SELECT type, target FROM row_link WHERE row_id=? ORDER BY idx");
            l.args(id);
            while (l.step()) links.push_back(OJ{{"type", l.text(0)}, {"row", l.text(1)}});
        }
        r["links"] = links;
        r["source"] = s.text(13);
        r["event_id"] = s.text(14);
        r["flag"] = null_or(s.opt_text(15));
        if (all) r["state"] = s.text(16);
        r["file_sha256"] = null_or(s.opt_text(17));  // the source file / image (not part of the fixture's ledger)
        if (art_) r["artifact_id"] = null_or(s.opt_text(18));  // schema v6: the artifact the row is a view of
        out.push_back(r);
    }
    return out;
}

OJ Ledger::payment_methods_doc() {
    OJ out = OJ::array();
    Stmt s(db_, "SELECT id, label, class, brand, name FROM payment_method ORDER BY ord, id");
    while (s.step()) {
        OJ m{{"id", s.text(0)}, {"label", s.text(1)}, {"class", s.text(2)}};
        if (auto v = s.opt_text(3)) m["brand"] = *v;
        if (auto v = s.opt_text(4)) m["name"] = *v;
        out.push_back(m);
    }
    return out;
}

// {"op":"update_row", row_id, date?, category?, amount_jpy?, payment_method?, store?, note?, claim?, at, event_id?}:
// the user's edit of one row, one undo step, recorded as a book event (source "edit"). Single-payment JPY
// rows only; the row keeps its id, purchase, source, event, links and file. The purchase's duplicate identity
// (intake: store key, total, date at arrival) is not changed, so later duplicate checks are unaffected.
OJ Ledger::update_row(const J& in) {
    const std::string id = req_str(in, "row_id");
    const std::string at = req_str(in, "at");
    Book b = book();
    std::string cur, pm, state;
    {
        Stmt s(db_, "SELECT currency, payment_method, state FROM log_row WHERE row_id=?");
        s.args(id);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no row " + id);
        cur = s.text(0), pm = s.text(1), state = s.text(2);
    }
    if (state != "live") fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "row " + id + " is not in the ledger (" + state + ")");
    if (cur != "JPY") fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "editing a foreign-currency row is not supported yet");
    if (pm == "mixed") fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "editing a row with a mixed payment is not supported yet");
    std::string eid = opt_str(in, "event_id");
    if (eid.empty())
        for (int n = 1;; ++n) {
            eid = "edit-" + id + "-" + std::to_string(n);
            if (!event_known(eid)) break;
        }
    else if (event_known(eid)) fail_code(CHOBO_ERR_INVALID_INPUT, "duplicate_event", "event " + eid + " was already applied");
    std::vector<std::pair<std::string, std::optional<std::string>>> text;  // column -> value
    std::optional<int64_t> amount;
    std::optional<bool> claim;
    OJ fields = OJ::object();
    if (in.contains("date")) {
        const std::string& d = req_str(in, "date");
        date_of(d, "date");
        text.emplace_back("date", d);
        fields["date"] = d;
    }
    if (in.contains("category")) {
        std::string c = b.resolve(req_str(in, "category"));
        if (!b.parent.count(c)) invalid("category '" + c + "' is not in the active category set");
        text.emplace_back("category", c);
        fields["category"] = c;
    }
    if (in.contains("amount_jpy")) {
        amount = req_int(in, "amount_jpy");
        fields["amount_jpy"] = *amount;
    }
    if (in.contains("payment_method")) {
        const std::string& m = req_str(in, "payment_method");
        if (m == "mixed" || std::none_of(b.methods.begin(), b.methods.end(), [&](const auto& x) { return x.first == m; }))
            invalid("unknown payment method " + m);
        text.emplace_back("payment_method", m);
        fields["payment_method"] = m;
    }
    if (in.contains("store")) {
        std::string st = opt_str(in, "store");
        text.emplace_back("store", st);
        text.emplace_back("store_key", store_key(st));
        fields["store"] = st;
    }
    if (in.contains("note")) {
        text.emplace_back("note", opt_str(in, "note"));
        fields["note"] = opt_str(in, "note");
    }
    if (in.contains("claim")) {
        if (!in["claim"].is_boolean()) invalid("claim must be true or false");
        claim = in["claim"].get<bool>();
        fields["claim"] = *claim;
    }
    if (fields.empty()) invalid("update_row: nothing to change");
    Tx tx(db_);
    begin_action("edit " + id, at);
    OJ moves = nullptr;
    if (fields.contains("category")) {  // schema v6 step 2: the row's items follow it (the user's: origin user)
        std::string art, old;
        int64_t amt = 0;
        {
            Stmt s(db_, std::string("SELECT category, amount_jpy, ") + (art_ ? "artifact_id" : "NULL") + " FROM log_row WHERE row_id=?");
            s.args(id);
            s.step();
            old = s.text(0), amt = s.i64(1), art = s.text(2);
        }
        const std::string to = fields["category"].get<std::string>();
        moves = OJ::array();
        if (old != to) {
            moves.push_back(OJ{{"from_cat", old}, {"to_cat", to}, {"amount", amount ? *amount : amt}});
            if (!art.empty() && sole_row_of(art, id, old)) move_items(art, old, to, false);
        }
    }
    for (const auto& [col, v] : text)
        Stmt(db_, "UPDATE log_row SET " + col + "=? WHERE row_id=?").args(v, id).run();
    if (amount) Stmt(db_, "UPDATE log_row SET amount_minor=?, amount_jpy=? WHERE row_id=?").args(*amount, *amount, id).run();
    if (claim) Stmt(db_, "UPDATE log_row SET claim=? WHERE row_id=?").args(int64_t(*claim), id).run();
    Stmt(db_, "UPDATE log_row SET updated_at=? WHERE row_id=?").args(at, id).run();
    OJ res{{"outcome", "applied"}};
    if (v4())
        Stmt(db_, "INSERT INTO book_event(event_id,seq,source,op,received,result) VALUES(?,?,?,?,?,?)")
            .args(eid, next_seq(), std::string("edit"), std::string("update_row"), at, py_dumps(res))
            .run();
    tx.commit();
    OJ out{{"event_id", eid}, {"row_id", id}, {"outcome", "applied"}, {"fields", fields}};
    if (!moves.is_null()) out["moves"] = moves;
    return out;
}

OJ Ledger::outcomes_doc() {
    OJ out = OJ::object();
    // intake outcomes and (v4) category / rule events, in arrival order; a receipt's classification at arrival
    Stmt s(db_, v4() ? "SELECT key, outcome, duplicate_of, decision, NULL, seq, 1, (SELECT classification FROM receipt_input "
                       "WHERE intake_key=intake.key) FROM intake UNION ALL SELECT event_id, NULL, NULL, NULL, result, seq, 0, NULL "
                       "FROM book_event ORDER BY 6, 7, 1"
                     : "SELECT key, outcome, duplicate_of, decision, NULL, seq, 1, NULL FROM intake ORDER BY seq");
    while (s.step()) {
        if (auto r = s.opt_text(4)) {
            OJ o = OJ::parse(*r);
            if (o.is_object()) o.erase("would_change_all"), o.erase("would_skip_rule");  // kept for the decide, not shown
            out[s.text(0)] = o;
            continue;
        }
        OJ o;
        o["outcome"] = s.text(1);
        o["duplicate_of"] = null_or(s.opt_text(2));
        if (s.text(1) == "flagged_possible_duplicate") o["user_decision"] = null_or(s.opt_text(3));
        if (auto c = s.opt_text(7)) o["classification"] = OJ::parse(*c);
        out[s.text(0)] = o;
    }
    return out;
}

std::string Ledger::export_csv(const J& opts, OJ* lines) {
    Book b = book();
    bool bom = opts.is_object() ? opts.value("bom", true) : true;
    std::string from = opts.is_object() ? opts.value("from", std::string("0000-00-00")) : "0000-00-00";
    std::string to = opts.is_object() ? opts.value("to", std::string("9999-99-99")) : "9999-99-99";
    auto label = [](const std::vector<std::pair<std::string, std::string>>& v, const std::string& id) {
        for (const auto& p : v)
            if (p.first == id) return p.second;
        return id;
    };
    std::string o = bom ? "\xEF\xBB\xBF" : "";
    o += csv::kHeader;
    o += "\n";
    Stmt s(db_, "SELECT row_id,date,category,amount_jpy,payment_method,claim,store,note,currency,amount_minor,fx_rate,source,"
                "(SELECT item_id FROM fixed_actual f WHERE f.row_id=log_row.row_id),"
                "(SELECT month FROM fixed_actual f WHERE f.row_id=log_row.row_id),"
                "(SELECT event_id FROM intake i WHERE i.key=log_row.intake_key), file_sha256, " +
                    std::string(art_ ? "artifact_id" : "NULL") + " FROM log_row WHERE state='live' AND "
                "status='posted' AND date BETWEEN ? AND ? ORDER BY date, ord");
    s.args(from, to);
    int line = 1;  // CSV record number; the header is 1
    while (s.step()) {
        ++line;
        if (lines) {
            const std::string cur = s.text(8);
            const int dg = b.currency_digits.count(cur) ? b.currency_digits.at(cur) : 0;
            OJ e = OJ::object();
            e["line"] = line;
            e["date"] = s.text(1);
            e["currency"] = cur;
            e["amount_original"] = dec_text(minor_to_dec(s.i64(9), dg));  // exact decimal text
            e["amount_jpy"] = s.null(3) ? OJ(nullptr) : OJ(s.i64(3));
            e["fx_rate"] = null_or(s.opt_text(10));
            e["source"] = s.text(11);
            e["fixed_item"] = null_or(s.opt_text(12));
            e["month"] = null_or(s.opt_text(13));
            e["event_id"] = null_or(s.opt_text(14));     // the book event that made the row (split rows share it)
            e["file_sha256"] = null_or(s.opt_text(15));  // the scan image (receipt) or the imported file (import)
            if (art_) e["artifact"] = null_or(s.opt_text(16));  // rows.json v2: the entry of "artifacts" it is a view of
            lines->push_back(e);
        }
        std::string d = s.text(1);
        std::replace(d.begin(), d.end(), '-', '/');
        std::string pm = s.text(4), pay;
        if (pm == "mixed") {
            Stmt p(db_, "SELECT method, amount FROM payment_part WHERE row_id=? ORDER BY idx");
            p.args(s.text(0));
            while (p.step()) pay += (pay.empty() ? "" : "+") + label(b.methods, p.text(0)) + ":" + std::to_string(p.i64(1));
        } else pay = label(b.methods, pm);
        auto text = [](const std::string& t) { return csv::field(csv::escape_text(t)); };  // formula-injection guard
        // a row kept in its own currency (no rate) has no yen amount: the cell says so ("9.99 USD"); the importer
        // refuses such a line instead of reading a made-up yen amount
        std::string amount = std::to_string(s.i64(3));
        if (s.null(3)) {
            const int digits = b.currency_digits.count(s.text(8)) ? b.currency_digits.at(s.text(8)) : 0;
            amount = (digits ? dec_text(minor_to_dec(s.i64(9), digits)) : std::to_string(s.i64(9))) + " " + s.text(8);
        }
        o += csv::field(d) + "," + text(label(b.categories, s.text(2))) + "," + csv::field(amount) + "," + text(pay) +
             "," + (s.i64(5) ? "1" : "0") + "," + text(s.text(6)) + "," + text(s.text(7)) + "\n";
    }
    return o;
}

// The two members of the app's export zip: the owner's CSV and its rows.json companion (the details a CSV
// cannot carry, keyed by CSV data line, and the pending rows, which stay out of the CSV).
OJ Ledger::export_book(const J& opts) {
    OJ lines = OJ::array();
    std::string csv = export_csv(opts, &lines);
    Book b = book();
    std::string from = opts.is_object() ? opts.value("from", std::string("0000-00-00")) : "0000-00-00";
    std::string to = opts.is_object() ? opts.value("to", std::string("9999-99-99")) : "9999-99-99";
    OJ pending = OJ::array();
    // pending (live, not in the CSV) and held rows (possible duplicates awaiting the user, schema v8 exports):
    // the same entry form; a held entry adds its status and what it is held against
    OJ held = OJ::array();
    for (const bool is_held : {false, true}) {
    OJ& list = is_held ? held : pending;
    Stmt s(db_, "SELECT row_id,date,category,currency,amount_minor,amount_jpy,fx_rate,payment_method,store,claim,note,source,"
                "(SELECT item_id FROM fixed_actual f WHERE f.row_id=log_row.row_id),"
                "(SELECT month FROM fixed_actual f WHERE f.row_id=log_row.row_id),"
                "(SELECT event_id FROM intake i WHERE i.key=log_row.intake_key), file_sha256, " +
                    std::string(art_ ? "artifact_id" : "NULL") + ", status, "
                "(SELECT d.artifact_id FROM intake i JOIN log_row d ON d.intake_key=i.duplicate_of WHERE i.key=log_row.intake_key "
                "ORDER BY d.ord LIMIT 1) FROM log_row WHERE " +
                    std::string(is_held ? "state='held'" : "state='live' AND status='pending'") +
                " AND date BETWEEN ? AND ? ORDER BY date, ord");
    s.args(from, to);
    while (s.step()) {
        const std::string cur = s.text(3);
        const int dg = b.currency_digits.count(cur) ? b.currency_digits.at(cur) : 0;
        OJ e = OJ::object();
        e["date"] = s.text(1);
        e["category"] = s.text(2);
        e["currency"] = cur;
        e["amount_original"] = dec_text(minor_to_dec(s.i64(4), dg));
        e["amount_jpy"] = s.null(5) ? OJ(nullptr) : OJ(s.i64(5));
        e["fx_rate"] = null_or(s.opt_text(6));
        e["payment_method"] = s.text(7);
        OJ parts = nullptr;
        if (s.text(7) == "mixed") {
            parts = OJ::array();
            Stmt p(db_, "SELECT method, amount FROM payment_part WHERE row_id=? ORDER BY idx");
            p.args(s.text(0));
            while (p.step()) parts.push_back(OJ{{"method", p.text(0)}, {"amount", p.i64(1)}});
        }
        e["payment_parts"] = parts;
        e["store"] = s.text(8);
        e["claim"] = s.i64(9) != 0;
        e["note"] = s.text(10);
        e["source"] = s.text(11);
        e["fixed_item"] = null_or(s.opt_text(12));
        e["month"] = null_or(s.opt_text(13));
        e["event_id"] = null_or(s.opt_text(14));
        e["file_sha256"] = null_or(s.opt_text(15));
        if (art_) e["artifact"] = null_or(s.opt_text(16));
        e["entry"] = std::string(is_held ? "h" : "p") + std::to_string(list.size() + 1);  // identity within the file
        if (is_held) {
            e["status"] = s.text(17);
            if (art_) e["duplicate_of_artifact"] = null_or(s.opt_text(18));
        }
        list.push_back(e);
    }
    }
    OJ rj = OJ::object();
    rj["format"] = art_ ? "chobo-rows-v2" : "chobo-rows-v1";
    rj["lines"] = lines;
    rj["pending"] = pending;
    if (!held.empty() && art_) rj["held"] = held;  // present only when there is one, so other exports stay as they were
    if (art_) {  // the artifacts the exported rows are views of, without their row ids and derived parts
        std::vector<std::string> ids;
        for (const OJ* list : {&lines, &pending, &held})
            for (const OJ& e : *list)
                if (e["artifact"].is_string()) ids.push_back(e["artifact"].get<std::string>());
        const std::string lm = opts.is_object() ? opts.value("lines", std::string("masked")) : "masked";
        if (lm != "masked" && lm != "full" && lm != "none") invalid("export_book: lines must be masked, full or none");
        rj["artifacts"] = export_artifacts(ids, lm);
        // duplicates stage 1 (schema v8): the groups marked separate whose members are all exported; present only when
        // there is one, so other exports stay as they were
        if (scalar_i64(db_, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='dup_separate'")) {
            const std::set<std::string> exported(ids.begin(), ids.end());
            OJ sep = OJ::array();
            Stmt q(db_, "SELECT key, members, decided_at FROM dup_separate ORDER BY rowid");
            while (q.step()) {
                OJ m = OJ::parse(q.text(1));
                bool all = true;
                for (const OJ& x : m) all = all && exported.count(x.get<std::string>());
                if (all) sep.push_back(OJ{{"key", q.text(0)}, {"members", m}, {"decided_at", null_or(q.opt_text(2))}});
            }
            if (!sep.empty()) rj["duplicates_separate"] = sep;
        }
    }
    return OJ{{"csv", csv}, {"rows_json", rj}};
}

// ---- receipts split by item category (review screen)
std::vector<Row> Ledger::split_by_items(const Book& b, const J& ev, std::vector<Row> rows, OJ& doc) {
    if (rows.size() != 1) invalid("item_categories needs exactly one row (the receipt total)");
    Row base = rows[0];
    if (base.currency != "JPY" || base.payment_method == "mixed")
        fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "item_categories: v1 splits JPY receipts with one payment method");
    const J& rc = ev.at("receipt");
    const J facts = rc.contains("classify") && rc["classify"].is_object() ? rc["classify"] : J();
    if (facts.is_null()) invalid("item_categories needs receipt.classify with the items");
    J ic = ev["item_categories"];
    for (const J& x : ic.is_array() ? ic : J::array())  // categories as the book knows them (deleted ones resolved)
        if (x.is_object() && x.contains("category") && x["category"].is_string()) {
            std::string c = b.resolve(x["category"].get<std::string>());
            if (std::none_of(b.categories.begin(), b.categories.end(), [&](const auto& p) { return p.first == c; }))
                invalid("item_categories: category '" + c + "' is not in the active category set");
        }
    Allocation a = allocate_receipt(base.amount_jpy, base.category, facts, ic);
    for (auto& p : a.parts) p.category = b.resolve(p.category);
    doc = allocation_doc(a);
    std::vector<Row> out;
    if (a.parts.size() <= 1) {
        base.category = a.parts.empty() ? b.resolve(a.main_category) : a.parts[0].category;
        out.push_back(base);
        return out;
    }
    std::vector<std::string> ids;
    for (size_t k = 0; k < a.parts.size(); ++k) ids.push_back(base.row_id + "-c" + std::to_string(k + 1));
    for (size_t k = 0; k < a.parts.size(); ++k) {
        Row r = base;
        r.row_id = ids[k];
        r.category = a.parts[k].category;
        r.amount_minor = r.amount_jpy = a.parts[k].amount;
        r.links.clear();
        for (size_t j = 0; j < ids.size(); ++j)
            if (j != k) r.links.emplace_back("same_purchase", ids[j]);
        finish_row(b, r);
        out.push_back(r);
    }
    return out;
}

OJ Ledger::receipt_preview(const J& ev) {
    const std::string eid = req_str(ev, "event_id");
    Book b = book();
    std::vector<Row> rows;
    const J& jr = opt_arr(ev, "rows");
    for (size_t i = 0; i < jr.size(); ++i) rows.push_back(parse_row(b, jr[i], eid, jr.size() > 1 ? i + 1 : 0));
    if (rows.empty()) invalid("event " + eid + " has no rows");
    OJ alloc = nullptr;
    if (ev.contains("item_categories") && !ev["item_categories"].is_null()) rows = split_by_items(b, ev, std::move(rows), alloc);
    OJ rs = OJ::array();
    for (const auto& r : rows) rs.push_back(OJ{{"row_id", r.row_id}, {"category", r.category}, {"amount_jpy", r.amount_jpy}});
    return OJ{{"dry_run", true}, {"event_id", eid}, {"allocation", alloc}, {"rows", rs}};
}

// ---- several events as one undo action (the review list's "Approve green" / "Approve all")
OJ Ledger::apply_batch(const J& in) {
    const J& evs = opt_arr(in, "events");
    if (evs.empty()) invalid("apply_batch: 'events' must be a non-empty array");
    Tx tx(db_);
    begin_action("apply_batch " + std::to_string(evs.size()), opt_str(in, "at"));
    batch_ = true;
    struct Reset {
        bool& f;
        ~Reset() { f = false; }
    } reset{batch_};
    OJ results = OJ::array();
    int64_t n_applied = 0, n_held = 0, n_rejected = 0;
    for (size_t i = 0; i < evs.size(); ++i) {
        const J& ev = evs[i];
        OJ r = OJ::object();
        r["event_id"] = ev.is_object() && ev.contains("event_id") && ev["event_id"].is_string() ? OJ(ev["event_id"].get<std::string>()) : OJ(nullptr);
        const std::string src = ev.is_object() ? ev.value("source", std::string()) : std::string();
        db_.exec("SAVEPOINT batch_event");
        try {
            if (src != "receipt" && src != "manual") invalid("apply_batch takes receipt and manual events");
            OJ o = apply(ev);
            const std::string outcome = o.value("outcome", std::string());
            if (outcome == "added") {
                db_.exec("RELEASE batch_event");
                r["result"] = "applied";
                r["outcome"] = o;
                ++n_applied;
            } else {  // a possible duplicate (held for the user) or the same receipt again: nothing is applied
                db_.exec("ROLLBACK TO batch_event");
                db_.exec("RELEASE batch_event");
                r["result"] = outcome == "flagged_possible_duplicate" ? "held" : "rejected";
                r["outcome"] = o;
                (outcome == "flagged_possible_duplicate" ? n_held : n_rejected) += 1;
            }
        } catch (const StoreError& e) {
            db_.exec("ROLLBACK TO batch_event");
            db_.exec("RELEASE batch_event");
            r["result"] = "rejected";
            r["error"] = OJ{{"code", e.code}, {"message", e.what()}};
            ++n_rejected;
        }
        results.push_back(r);
    }
    if (n_applied == 0) return OJ{{"applied", 0}, {"held", n_held}, {"rejected", n_rejected}, {"events", results}, {"undo", false}};
    tx.commit();
    return OJ{{"applied", n_applied}, {"held", n_held}, {"rejected", n_rejected}, {"events", results}, {"undo", true}};
}

// ---- find and edit from chat (docs/store-and-periods.md "Find and edit from chat")
namespace {
constexpr int64_t kFindDefault = 10, kFindMax = 20;
constexpr size_t kMaxRowEdits = 3;  // the most rows one confirmation may change (bulk requests are refused)
}  // namespace

// {"op":"find_rows", date_from?, date_to?, shop?, category?, amount?, text?, limit?, ref_start?} -> {rows: [{ref,
// date, shop, amount, category, payment_method, note?}], total_matches, truncated, shop_ignored, refs: {ref: row_id}}.
// Live rows, newest first. shop: the store key contains the shop's key (NFKC, no spaces, casefold) or the shop is
// an alias of the row's store; when the shop matches nothing but other filters were given, the search runs
// without it and says so (a shop name the user wrote in another script). text: in the store or the note.
// The app sends {rows, total_matches, truncated, shop_ignored} to the model and keeps refs for the conversation.
OJ Ledger::find_rows(const J& in) {
    auto opt_date = [&](const char* k) -> std::string {
        return in.contains(k) && !in[k].is_null() ? date_of(req_str(in, k), k).iso() : std::string();
    };
    const std::string lo = opt_date("date_from"), hi = opt_date("date_to");
    if (!lo.empty() && !hi.empty() && lo > hi) invalid("find_rows: date_from is after date_to");
    auto opt_s = [&](const char* k) { return in.contains(k) && !in[k].is_null() ? req_str(in, k) : std::string(); };
    const std::string shop = store_key(opt_s("shop")), category = opt_s("category"), text = store_key(opt_s("text"));
    std::optional<int64_t> amount;
    if (in.contains("amount") && !in["amount"].is_null()) amount = req_int(in, "amount");
    int64_t limit = in.contains("limit") && !in["limit"].is_null() ? req_int(in, "limit") : kFindDefault;
    if (limit < 1) invalid("find_rows: limit must be at least 1");
    limit = std::min(limit, kFindMax);
    int64_t ref_start = in.contains("ref_start") && !in["ref_start"].is_null() ? req_int(in, "ref_start") : 1;
    if (ref_start < 1) invalid("find_rows: ref_start must be at least 1");

    struct Row {
        std::string id, date, category, pm, store, skey, note;
        int64_t amount;
    };
    std::vector<Row> all;
    {
        Stmt s(db_, "SELECT row_id, date, category, coalesce(amount_jpy, 0), payment_method, store, store_key, note FROM log_row "
                    "WHERE state='live' ORDER BY date DESC, ord DESC, row_id");
        while (s.step()) all.push_back({s.text(0), s.text(1), s.text(2), s.text(4), s.text(5), s.text(6), s.text(7), s.i64(3)});
    }
    std::set<std::string> alias_targets;  // store keys the shop is an alias of
    if (!shop.empty()) {
        Stmt a(db_, "SELECT store_key FROM shop_alias WHERE instr(alias_key, ?) > 0");
        a.args(shop);
        while (a.step()) alias_targets.insert(a.text(0));
    }
    auto match = [&](const Row& r, bool use_shop) {
        if (!lo.empty() && r.date < lo) return false;
        if (!hi.empty() && r.date > hi) return false;
        if (!category.empty() && r.category != category) return false;
        if (amount && r.amount != *amount) return false;
        if (!text.empty() && r.skey.find(text) == std::string::npos && store_key(r.note).find(text) == std::string::npos) return false;
        if (use_shop && !shop.empty() && r.skey.find(shop) == std::string::npos && !alias_targets.count(r.skey)) return false;
        return true;
    };
    std::vector<const Row*> hits;
    for (const auto& r : all)
        if (match(r, true)) hits.push_back(&r);
    bool shop_ignored = false;
    const bool other_filters = !lo.empty() || !hi.empty() || !category.empty() || amount || !text.empty();
    if (hits.empty() && !shop.empty() && other_filters) {
        shop_ignored = true;
        for (const auto& r : all)
            if (match(r, false)) hits.push_back(&r);
    }
    OJ rows = OJ::array(), refs = OJ::object();
    for (size_t i = 0; i < hits.size() && int64_t(i) < limit; ++i) {
        const Row& r = *hits[i];
        const std::string ref = "r" + std::to_string(ref_start + int64_t(i));
        OJ o{{"ref", ref}, {"date", r.date}, {"shop", r.store}, {"amount", r.amount}, {"category", r.category},
             {"payment_method", r.pm}};
        if (!r.note.empty()) o["note"] = r.note;
        rows.push_back(o);
        refs[ref] = r.id;
    }
    return OJ{{"rows", rows}, {"total_matches", int64_t(hits.size())}, {"truncated", int64_t(hits.size()) > limit},
              {"shop_ignored", shop_ignored}, {"refs", refs}};
}

// {"op":"apply_row_edits", "edits": [{row_id, action: "edit" | "delete", date?, amount?, category?, store?,
// payment_method?, note?}], at}: the proposals the user confirmed, all or nothing, one undo step. More than
// kMaxRowEdits rows is refused (code too_many_rows): bulk changes are not made from chat.
OJ Ledger::apply_row_edits(const J& in) {
    const J& eds = opt_arr(in, "edits");
    const std::string at = req_str(in, "at");
    if (eds.empty()) invalid("apply_row_edits: 'edits' must be a non-empty array");
    if (eds.size() > kMaxRowEdits)
        fail_code(CHOBO_ERR_INVALID_INPUT, "too_many_rows",
                  "apply_row_edits: at most " + std::to_string(kMaxRowEdits) + " rows per confirmation, got " + std::to_string(eds.size()));
    std::set<std::string> seen;
    for (const auto& e : eds) {
        if (!e.is_object()) invalid("apply_row_edits: each edit must be an object");
        const std::string action = req_str(e, "action");
        if (action != "edit" && action != "delete") invalid("apply_row_edits: action must be edit or delete");
        if (!seen.insert(req_str(e, "row_id")).second) invalid("apply_row_edits: a row appears twice");
        for (const auto& kv : e.items())
            if (kv.key() != "row_id" && kv.key() != "action" && kv.key() != "date" && kv.key() != "amount" && kv.key() != "category" &&
                kv.key() != "store" && kv.key() != "payment_method" && kv.key() != "note")
                invalid("apply_row_edits: unknown field " + kv.key());
        if (action == "delete" && e.size() != 2) invalid("apply_row_edits: a delete takes no fields");
        if (action == "edit" && e.size() == 2) invalid("apply_row_edits: an edit needs at least one field");
    }
    Tx tx(db_);
    begin_action("row_edits " + std::to_string(eds.size()), at);
    batch_ = true;
    struct Reset {
        bool& f;
        ~Reset() { f = false; }
    } reset{batch_};
    OJ results = OJ::array();
    for (const auto& e : eds) {
        J u = J::object();
        u["row_id"] = e["row_id"];
        u["at"] = at;
        if (e["action"] == "delete") {
            results.push_back(OJ{{"row_id", e["row_id"].get<std::string>()}, {"action", "delete"}, {"result", delete_row(u)}});
            continue;
        }
        for (const auto& kv : e.items())
            if (kv.key() != "row_id" && kv.key() != "action") u[kv.key() == "amount" ? "amount_jpy" : kv.key()] = kv.value();
        results.push_back(OJ{{"row_id", e["row_id"].get<std::string>()}, {"action", "edit"}, {"result", update_row(u)}});
    }
    tx.commit();
    return OJ{{"applied", int64_t(eds.size())}, {"edits", results}, {"undo", true}};
}

// ---- rows.json on import
std::optional<Ledger::Detail> Ledger::companion_match(const Book& b, const J& e, const std::string& date,
                                                      const std::string& currency, int64_t amount) noexcept {
    try {
        if (!e.is_object() || req_str(e, "date") != date) return std::nullopt;
        Detail d;
        d.currency = req_str(e, "currency");
        auto dg = b.currency_digits.find(d.currency);
        if (dg == b.currency_digits.end()) return std::nullopt;
        d.minor = to_minor(parse_decimal(req_str(e, "amount_original")), dg->second, "amount_original");
        const J& jpy = e.at("amount_jpy");
        if (e.contains("fx_rate") && !e["fx_rate"].is_null()) d.fx_rate = dec_text(parse_decimal(req_str(e, "fx_rate")));
        if (currency != "JPY") {  // a "9.99 USD" cell: the same currency and amount, no yen amount, no rate
            if (d.currency != currency || d.minor != amount || !jpy.is_null() || !d.fx_rate.empty()) return std::nullopt;
        } else {  // a yen cell: the yen amount; a converted row's original amount and rate must give it again
            if (!jpy.is_number_integer() || jpy.get<int64_t>() != amount) return std::nullopt;
            if (d.currency == "JPY") {
                if (d.minor != amount || !d.fx_rate.empty()) return std::nullopt;
            } else if (d.fx_rate.empty() || fx_to_jpy(d.minor, dg->second, parse_decimal(d.fx_rate)) != amount)
                return std::nullopt;
        }
        d.source = req_str(e, "source");
        static const std::set<std::string> kSources = {"receipt", "manual", "import", "fixed", "screenshot"};
        if (!kSources.count(d.source)) return std::nullopt;
        if (e.contains("fixed_item") && !e["fixed_item"].is_null()) {
            d.fixed_item = req_str(e, "fixed_item");
            d.month = req_str(e, "month");
            Stmt q(db_, "SELECT 1 FROM fixed_item WHERE id=?");
            q.args(d.fixed_item);
            if (!q.step()) return std::nullopt;  // the item is not in this book's setup
        }
        // a fixed-cost row without its fixed item: a split_row part (the link stays with the first part)
        if (e.contains("file_sha256") && (e["file_sha256"].is_null() ||
                                          (e["file_sha256"].is_string() && e["file_sha256"].get_ref<const std::string&>().size() <= 128))) {
            d.has_file = true;
            if (e["file_sha256"].is_string()) d.file_sha256 = e["file_sha256"].get<std::string>();
        }
        return d;
    } catch (...) {
        return std::nullopt;
    }
}

void Ledger::apply_detail(Row& r, const Detail& d) {
    if (d.has_file) r.file_sha256 = d.file_sha256;
    if (d.currency != "JPY" && !r.no_rate) {  // converted when posted: its original currency, amount and rate again
        r.currency = d.currency;
        r.amount_minor = d.minor;
        r.fx_rate = d.fx_rate;
    }
}

void Ledger::link_fixed(const Detail& d, const std::string& row_id) {
    if (d.fixed_item.empty()) return;
    Stmt q(db_, "SELECT 1 FROM fixed_actual f JOIN log_row r ON r.row_id=f.row_id WHERE f.item_id=? AND f.month=? AND r.state='live'");
    q.args(d.fixed_item, d.month);
    if (q.step()) return;  // that month is posted already in this book
    Stmt(db_, "INSERT INTO fixed_actual(item_id,month,row_id) VALUES(?,?,?)").args(d.fixed_item, d.month, row_id).run();
}


std::vector<Row> Ledger::companion_pending(const Book& b, const J& comp, const std::string& eid, std::vector<Detail>& details,
                                           const std::string& section, std::vector<size_t>* index, OJ* not_imported) {
    std::vector<Row> out;
    if (!comp.is_object() || !comp.contains(section)) return out;
    const J& pend = comp[section];
    if (!pend.is_array()) {
        if (not_imported)
            not_imported->push_back(not_imported_entry(OJ{{"file", "rows_json"}, {"section", section}, {"index", nullptr}},
                                                       "malformed_section", "rows_json." + section + " must be an array"));
        return out;
    }
    const std::string tag = section == "pending" ? "-p" : "-h";
    for (size_t i = 0; i < pend.size(); ++i) {
        const J& e = pend[i];
        const std::string where = "rows_json." + section + "[" + std::to_string(i) + "]";
      if (e.is_object() && e.contains(kDupMark)) continue;  // a repeated entry: reported by dedupe_companion
      const char* code = "malformed_entry";  // the stage reached: what the not_imported code says
      try {  // an entry that does not fit is left out and reported (never the whole file, pass15b)
        if (!e.is_object()) invalid(where + " must be an object");
        Row r;
        r.row_id = r.purchase_id = eid + tag + std::to_string(i + 1);
        r.date = req_str(e, "date");
        r.category = req_str(e, "category");
        r.currency = req_str(e, "currency");
        const J& jpy = e.at("amount_jpy");
        std::string date = r.date, cur = r.currency;
        int64_t amt = 0;
        if (jpy.is_null()) {
            auto dg = b.currency_digits.find(cur);
            if (dg == b.currency_digits.end()) {
                code = "unknown_currency";
                invalid(where + ": unknown currency " + cur);
            }
            amt = to_minor(parse_decimal(req_str(e, "amount_original")), dg->second, "amount_original");
        } else {
            cur = "JPY";
            amt = req_int(e, "amount_jpy");
        }
        auto d = companion_match(b, e, date, cur, amt);
        code = "does_not_fit";
        if (!d) invalid(where + ": its amounts, rate, source or fixed item do not fit this book");
        r.amount_minor = d->minor;
        r.amount_jpy = jpy.is_null() ? 0 : amt;
        r.no_rate = jpy.is_null();
        r.fx_rate = d->fx_rate;
        r.payment_method = req_str(e, "payment_method");
        if (e.contains("payment_parts") && e["payment_parts"].is_array())
            for (const J& p : e["payment_parts"]) r.parts.emplace_back(req_str(p, "method"), req_int(p, "amount"));
        r.store = opt_str(e, "store");
        r.note = opt_str(e, "note");
        r.claim = e.value("claim", false);
        r.status = section == "pending" ? "pending" : opt_str(e, "status", "posted");
        if (r.status != "pending" && r.status != "posted") invalid(where + ": status must be pending or posted");
        if (d->has_file) r.file_sha256 = d->file_sha256;
        finish_row(b, r);
        out.push_back(r);
        details.push_back(*d);
        if (index) index->push_back(i);
      } catch (const StoreError& x) {
        if (!not_imported) throw;
        not_imported->push_back(not_imported_entry(OJ{{"file", "rows_json"}, {"section", section}, {"index", int64_t(i)}}, code,
                                                   x.what()));
      }
    }
    return out;
}

OJ Ledger::op(const J& in) {
    if (!in.is_object()) invalid("op must be a JSON object");
    const std::string op = req_str(in, "op");
    if (op == "setup") return setup(in);
    if (op == "info") return info();
    if (op == "rows") return rows_doc(in);
    if (op == "outcomes") return outcomes_doc();
    if (op == "undo") return undo();
    if (op == "undo_list") {
        OJ out = OJ::array();
        Stmt s(db_, "SELECT id, label, at FROM undo_action ORDER BY id DESC");
        while (s.step()) out.push_back(OJ{{"id", s.i64(0)}, {"label", s.text(1)}, {"at", null_or(s.opt_text(2))}});
        return out;
    }
    if (op == "pending_decisions") {
        OJ out = OJ::array();
        Stmt s(db_, "SELECT key, duplicate_of FROM intake WHERE outcome='flagged_possible_duplicate' AND decision IS NULL ORDER BY seq");
        while (s.step()) out.push_back(OJ{{"key", s.text(0)}, {"duplicate_of", s.text(1)}});
        return out;
    }
    if (op == "delete_row") return delete_row(in);
    if (op == "remove_rows") return remove_rows(in);                          // several rows, one undo step
    if (op == "duplicate_groups") return duplicate_groups(in);                // duplicates stage 1 (read-only)
    if (op == "duplicates_remove_exact") return duplicates_remove_exact(in);  // every extra exact copy, one undo step
    if (op == "duplicates_resolve") return duplicates_resolve(in);            // same | separate | later
    if (op == "artifacts") return artifacts_doc(in);        // schema v6: artifacts, items, adjustments, rows, derived parts
    if (op == "artifact_check") return artifact_check();    // artifacts whose rows differ from derive(A): always empty
    if (op == "split_row") return split_row(in);
    if (op == "apply_batch") return apply_batch(in);
    if (op == "propose_item_rule") return propose_item_rule(in);
    if (op == "allocate_receipt") {  // the allocation rule alone (differential test, previews without a book)
        J ic = in.contains("item_categories") ? in["item_categories"] : J::array();
        return allocation_doc(allocate_receipt(req_int(in, "total"), req_str(in, "default_category"), in, ic));
    }
    if (op == "split_amounts") {  // the allocation rule alone: {"total", "weights"}
        std::vector<int64_t> w;
        for (const J& x : opt_arr(in, "weights")) {
            if (!x.is_number_integer()) invalid("weights must be integers");
            w.push_back(x.get<int64_t>());
        }
        OJ out = OJ::array();
        for (int64_t a : split_alloc(req_int(in, "total"), w)) out.push_back(a);
        return out;
    }
    if (op == "set_status") {
        const std::string id = req_str(in, "row_id"), st = req_str(in, "status");
        if (st != "posted" && st != "pending") invalid("status must be posted or pending");
        Tx tx(db_);
        begin_action("status " + id + " " + st, opt_str(in, "at"));
        Stmt(db_, "UPDATE log_row SET status=?, updated_at=? WHERE row_id=? AND state='live'").args(st, opt_str(in, "at"), id).run();
        if (db_.changes() != 1) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no live row " + id);
        tx.commit();
        return OJ{{"row_id", id}, {"status", st}};
    }
    if (op == "fixed_due") {  // items active in the month that have no row yet
        const std::string m = req_str(in, "month");
        check_month(m, "month");
        OJ out = OJ::array();
        Stmt s(db_, "SELECT id FROM fixed_item WHERE from_month<=?1 AND (to_month IS NULL OR to_month>=?1) AND NOT EXISTS "
                    "(SELECT 1 FROM fixed_actual WHERE item_id=fixed_item.id AND month=?1) ORDER BY ord");
        s.args(m);
        while (s.step()) out.push_back(OJ{{"fixed_item", s.text(0)}, {"month", m}});
        return out;
    }
    if (op == "fixed_items") return fixed_items_doc();
    if (op == "fixed_item_delete") return fixed_item_delete(in);
    if (op == "export_csv") return OJ{{"csv", export_csv(in)}};
    if (op == "export_book") return export_book(in);
    if (op == "import_held") return import_held_doc();
    if (op == "import_resolve") return import_resolve(in);
    if (op == "import_discard") return import_discard(in);
    if (op == "update_row") return update_row(in);
    if (op == "find_rows") return find_rows(in);
    if (op == "artifact_photo") return artifact_photo(in);       // the photo file kept or not (not an undo step)
    if (op == "orphan_photos") return orphan_photos();            // photo hashes no live artifact references
    if (op == "migrate") return migrate_op(in);                   // a book opened with defer_migration
    if (op == "migration_status") return migration_status();
    if (op == "fill_sources") return fill_sources_op(in);         // line sources left by the migration, in batches
    if (op == "set_item_category") return set_item_category(in);  // schema v6 step 2: one item to another category
    if (op == "move_entries") return move_entries(in);            // rows and / or items to one category, one undo step
    if (op == "query_entries") return query_entries(in);          // rows or items of a period / an artifact (read-only)
    if (op == "apply_row_edits") return apply_row_edits(in);
    if (op == "payment_methods") return OJ{{"payment_methods", payment_methods_doc()}};
    if (op == "categories") return categories_doc();
    if (op == "rules") return rules_doc(in);
    if (op == "budgets") {
        OJ out = OJ::array();
        Stmt s(db_, "SELECT category, monthly, from_month FROM budget WHERE set_id=(SELECT value FROM meta WHERE key='active_set') "
                    "ORDER BY rowid");
        while (s.step())
            out.push_back(OJ{{"category", s.text(0)}, {"monthly", s.null(1) ? OJ(nullptr) : OJ(s.i64(1))}, {"from", s.text(2)}});
        return OJ{{"budgets", out}};
    }
    if (op == "classifiers") {
        OJ out = OJ::array();
        for (const auto& n : clf::Classifier::names()) {
            const clf::Classifier& c = clf::Classifier::get(n);
            out.push_back(OJ{{"name", n}, {"classifier_id", c.id()}, {"version", c.data().value("version", J(nullptr))}});
        }
        return OJ{{"classifiers", out}};
    }
    if (op == "classify") return classify_op(in);
    if (op == "default_category_set") return default_category_set_doc();
    if (op == "calculate") return calculate(in);            // pure: the chat tool calculate
    if (op == "summary_derive") return summary_derive(in);  // pure: derived numbers of a summary result
    if (op == "item_suspects") {  // pure: the review screen's questionable items (docs/store-and-periods.md)
        const J& alt = in.contains("alt_ocr") && in["alt_ocr"].is_object() && in["alt_ocr"].contains("lines") ? in["alt_ocr"]["lines"] : J();
        if (!in.contains("receipt") || !in["receipt"].is_object()) invalid("item_suspects: 'receipt' must be the answer object");
        return item_suspects(in["receipt"], in.contains("lines") ? in["lines"] : J::array(), alt);
    }
    if (op == "mask_lines") {  // pure: the export masking of one receipt's line texts (docs "Export masking")
        std::vector<std::string> v;
        for (const J& x : opt_arr(in, "lines")) {
            if (!x.is_string()) invalid("mask_lines: lines must be strings");
            v.push_back(x.get<std::string>());
        }
        return OJ{{"lines", mask_lines(v)}};
    }
    if (op == "add_fixed_categories") return add_fixed_categories(in);
    if (op == "propose_rule") return propose_rule(in);
    if (op == "backup") return backup(in);
    if (op == "restore") return restore(in);
    invalid("unknown op " + op);
}

}  // namespace chobo::store
