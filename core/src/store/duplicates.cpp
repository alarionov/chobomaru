// Duplicates, stage 1 (2026-12-13): the same receipt saved more than once, found in the book after the fact.
// docs/store-and-periods.md "Duplicates (stage 1)". Read-only op duplicate_groups; actions duplicates_remove_exact,
// duplicates_resolve and remove_rows (each one undo step). Python reference: jev/chobo_jev/sim/household_ledger.py
// duplicate_groups; differential test bindings/python/tests/test_duplicates_diff.py.
#include <algorithm>
#include <functional>
#include <map>
#include <set>

#include "chobo.h"
#include "store/args.h"
#include "store/ledger.h"
#include "store/text.h"

namespace chobo::store {
using namespace args;

namespace {

struct DupItem {
    std::string name;
    int64_t amount = 0;
    bool operator==(const DupItem& o) const { return name == o.name && amount == o.amount; }
};

struct Cand {
    std::string id, kind, event_id, origin, added_at, date, shop, shop_key;  // origin: the intake (an import line is its own)
    std::optional<std::string> file, time, number;
    std::optional<int64_t> printed_total;
    std::vector<DupItem> items;
    std::vector<std::string> row_ids;  // live rows, entry order
    int64_t amount = 0;                // posted live rows, yen
};

bool scan_kind(const std::string& k) { return k == "receipt_photo" || k == "screenshot"; }

bool differ(const std::optional<std::string>& a, const std::optional<std::string>& b) { return a && b && *a != *b; }

// the same receipt read twice: same shop, date, printed total and time, the same non-empty item list, and receipt
// numbers that do not differ
bool same_receipt(const Cand& a, const Cand& b) {
    return !a.shop_key.empty() && a.shop_key == b.shop_key && a.date == b.date && a.printed_total && b.printed_total &&
           *a.printed_total == *b.printed_total && a.time && b.time && *a.time == *b.time && !a.items.empty() &&
           a.items == b.items && !differ(a.number, b.number);
}

bool same_image(const Cand& a, const Cand& b) { return scan_kind(a.kind) && scan_kind(b.kind) && a.file && b.file && *a.file == *b.file; }

std::string group_key(const char* prefix, const std::vector<const Cand*>& m) {
    std::vector<std::string> ids;
    for (const Cand* c : m) ids.push_back(c->id);
    std::sort(ids.begin(), ids.end());
    std::string j;
    for (size_t i = 0; i < ids.size(); ++i) j += (i ? "\n" : "") + ids[i];
    return std::string(prefix) + sha256_hex(j).substr(0, 16);
}

OJ entry_doc(const Cand& c) {
    OJ e;
    e["row_id"] = c.row_ids.front();
    e["event_id"] = c.event_id;
    e["artifact_id"] = c.id;
    e["date"] = c.date;
    e["shop"] = c.shop;
    e["amount"] = c.amount;
    e["added_at"] = c.added_at;
    e["row_ids"] = c.row_ids;
    return e;
}

OJ opt_doc(const std::optional<std::string>& v) { return v ? OJ(*v) : OJ(nullptr); }

bool all_same(const std::vector<const Cand*>& m, const std::function<std::optional<std::string>(const Cand&)>& f) {
    auto v0 = f(*m[0]);
    if (!v0) return false;
    for (const Cand* c : m) {
        auto v = f(*c);
        if (!v || *v != *v0) return false;
    }
    return true;
}

struct Group {
    std::vector<const Cand*> m;
    std::set<std::string> events;
};

}  // namespace

// The groups of the book as they are now (separate ones included); `separate` gets the stored decisions.
namespace {
struct Groups {
    std::vector<Cand> cands;
    std::vector<Group> exact, content;
};
}  // namespace

static Groups compute_groups(Db& db) {
    Groups g;
    std::map<std::string, size_t> at;
    {
        Stmt s(db, "SELECT id, kind, file_sha256, added_at, purchase_date, time, shop, currency, printed_total, lines FROM artifact "
                   "WHERE kind<>'fixed' ORDER BY added_at, rowid");
        while (s.step()) {
            if (s.text(7) != "JPY") continue;
            Cand c;
            c.id = s.text(0), c.kind = s.text(1), c.file = s.opt_text(2), c.added_at = s.text(3), c.date = s.text(4);
            c.time = s.opt_text(5), c.shop = s.text(6), c.shop_key = store_key(c.shop), c.printed_total = s.opt_i64(8);
            std::vector<std::string> texts;
            for (const J& l : J::parse(s.text(9)))
                if (l.is_object() && l.contains("text") && l["text"].is_string()) texts.push_back(l["text"].get<std::string>());
                else if (l.is_string()) texts.push_back(l.get<std::string>());
            c.number = receipt_number(texts);
            at[c.id] = g.cands.size();
            g.cands.push_back(std::move(c));
        }
    }
    std::set<std::string> bad;  // held rows, or a live row without a yen amount
    {
        Stmt s(db, "SELECT r.artifact_id, r.row_id, r.state, r.status, r.amount_jpy, i.event_id, i.key FROM log_row r JOIN intake i ON "
                   "i.key=r.intake_key WHERE r.artifact_id IS NOT NULL AND r.state IN ('live','held') ORDER BY r.ord");
        while (s.step()) {
            auto it = at.find(s.text(0));
            if (it == at.end()) continue;
            Cand& c = g.cands[it->second];
            if (s.text(2) == "held" || s.null(4)) {
                bad.insert(c.id);
                continue;
            }
            if (c.row_ids.empty()) c.event_id = s.text(5), c.origin = s.text(6);
            c.row_ids.push_back(s.text(1));
            if (s.text(3) == "posted") c.amount += s.i64(4);
        }
    }
    {
        Stmt s(db, "SELECT artifact_id, name, amount FROM item WHERE removed IS NULL ORDER BY artifact_id, idx");
        while (s.step()) {
            auto it = at.find(s.text(0));
            if (it != at.end()) g.cands[it->second].items.push_back(DupItem{s.text(1), s.i64(2)});
        }
    }
    std::vector<const Cand*> live;
    for (const Cand& c : g.cands)
        if (!c.row_ids.empty() && !bad.count(c.id)) live.push_back(&c);
    // 1a exact copies: each candidate (earliest first) joins the first group whose keeper it copies
    std::vector<Group> ex;
    for (const Cand* c : live) {
        bool placed = false;
        for (Group& gr : ex) {
            const Cand* k = gr.m[0];
            if (k->kind != c->kind || gr.events.count(c->origin)) continue;
            if (same_image(*k, *c) || same_receipt(*k, *c)) {
                gr.m.push_back(c), gr.events.insert(c->origin), placed = true;
                break;
            }
        }
        if (!placed) ex.push_back(Group{{c}, {c->origin}});
    }
    std::set<const Cand*> in_exact;
    for (Group& gr : ex)
        if (gr.m.size() > 1) {
            for (const Cand* c : gr.m) in_exact.insert(c);
            g.exact.push_back(gr);
        }
    // 1b same content: same kind, shop, date and printed total; a different time or receipt number is another purchase
    std::vector<Group> co;
    for (const Cand* c : live) {
        if (in_exact.count(c) || c->shop_key.empty() || !c->printed_total || *c->printed_total <= 0) continue;
        bool placed = false;
        for (Group& gr : co) {
            const Cand* k = gr.m[0];
            if (k->kind != c->kind || k->shop_key != c->shop_key || k->date != c->date || *k->printed_total != *c->printed_total ||
                gr.events.count(c->origin))
                continue;
            bool ok = true;
            for (const Cand* x : gr.m)
                if (differ(x->time, c->time) || differ(x->number, c->number)) ok = false;
            if (ok) {
                gr.m.push_back(c), gr.events.insert(c->origin), placed = true;
                break;
            }
        }
        if (!placed) co.push_back(Group{{c}, {c->origin}});
    }
    for (Group& gr : co)
        if (gr.m.size() > 1) g.content.push_back(gr);
    return g;
}

namespace {
struct Listed {
    std::string key;
    bool exact = false;
    std::vector<const Cand*> m;  // keeper / first entry first
    int64_t leaving = 0;
};

std::vector<Listed> listed(const Groups& g, Db& db) {
    std::set<std::string> sep;
    {
        Stmt s(db, "SELECT key FROM dup_separate");
        while (s.step()) sep.insert(s.text(0));
    }
    std::vector<Listed> out;
    for (int pass = 0; pass < 2; ++pass)
        for (const Group& gr : pass == 0 ? g.exact : g.content) {
            Listed l;
            l.exact = pass == 0;
            l.key = group_key(l.exact ? "x-" : "c-", gr.m);
            if (sep.count(l.key)) continue;
            l.m = gr.m;
            for (size_t i = 1; i < gr.m.size(); ++i) l.leaving += gr.m[i]->amount;
            out.push_back(std::move(l));
        }
    return out;
}

void need_v8(Db& db) {
    if (scalar_i64(db, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='dup_separate'") == 0)
        fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "duplicates need schema 8 (run the migration)");
}
}  // namespace

// {"op":"duplicate_groups", "stage"?: 1} -> {stage, exact_copies, exact_amount_leaving, same_content}
OJ Ledger::duplicate_groups(const J& in) {
    if (in.contains("stage") && !in["stage"].is_null() && in["stage"] != 1)
        invalid("duplicate_groups: stage must be 1 (the only stage so far)");
    need_v8(db_);
    const Groups g = compute_groups(db_);
    OJ exact = OJ::array(), content = OJ::array();
    int64_t exact_leaving = 0;
    for (const Listed& l : listed(g, db_)) {
        const auto& m = l.m;
        if (l.exact) {
            bool img = true;
            for (const Cand* c : m)
                if (!same_image(*m[0], *c)) img = false;
            OJ rm = OJ::array();
            for (size_t i = 1; i < m.size(); ++i) rm.push_back(entry_doc(*m[i]));
            exact.push_back(OJ{{"key", l.key}, {"reason", img ? "same_image" : "same_receipt"}, {"keep", entry_doc(*m[0])}, {"remove", rm},
                               {"amount_leaving", l.leaving}});
            exact_leaving += l.leaving;
            continue;
        }
        OJ entries = OJ::array(), fields = OJ::array();
        for (const Cand* c : m) entries.push_back(entry_doc(*c));
        auto field = [&](const char* name, bool same, const std::function<OJ(const Cand&)>& v) {
            OJ vals = OJ::array();
            for (const Cand* c : m) vals.push_back(v(*c));
            fields.push_back(OJ{{"field", name}, {"same", same}, {"values", vals}});
        };
        bool items_same = !m[0]->items.empty();
        for (const Cand* c : m)
            if (!(c->items == m[0]->items)) items_same = false;
        const bool time_same = all_same(m, [](const Cand& c) { return c.time; });
        const bool no_same = all_same(m, [](const Cand& c) { return c.number; });
        const bool photo_same = all_same(m, [](const Cand& c) { return c.file; });
        field("shop", true, [](const Cand& c) { return OJ(c.shop); });
        field("date", true, [](const Cand& c) { return OJ(c.date); });
        field("total", true, [](const Cand& c) { return OJ(*c.printed_total); });
        field("items", items_same, [](const Cand& c) {
            OJ a = OJ::array();
            for (const auto& it : c.items) a.push_back(OJ{{"name", it.name}, {"amount", it.amount}});
            return a;
        });
        field("photo", photo_same, [](const Cand& c) { return opt_doc(c.file); });
        field("time", time_same, [](const Cand& c) { return opt_doc(c.time); });
        field("receipt_no", no_same, [](const Cand& c) { return opt_doc(c.number); });
        const int score = 2 * time_same + 2 * no_same + items_same;
        content.push_back(OJ{{"key", l.key}, {"entries", entries}, {"fields", fields}, {"amount_leaving", l.leaving},
                             {"tier", score >= 3 ? "strong" : score == 2 ? "medium" : "weak"}});
    }
    return OJ{{"stage", 1}, {"exact_copies", exact}, {"exact_amount_leaving", exact_leaving}, {"same_content", content}};
}

// Deletes live rows (as delete_row does) inside the caller's transaction and undo action; returns the yen that leave
// the period totals (the posted JPY rows' amounts).
int64_t Ledger::remove_live_rows(const std::vector<std::string>& ids, const std::string& at) {
    int64_t leaving = 0;
    for (const auto& id : ids) {
        std::string intake;
        {
            Stmt s(db_, "SELECT intake_key, status, amount_jpy, currency FROM log_row WHERE row_id=? AND state='live'");
            s.args(id);
            if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no live row " + id);
            intake = s.text(0);
            // the period totals' rule: posted rows in yen (a foreign row is outside them, also when converted)
            if (s.text(1) == "posted" && s.text(3) == "JPY" && !s.null(2)) leaving += s.i64(2);
        }
        Stmt(db_, "UPDATE log_row SET state='deleted', deleted_at=?, updated_at=? WHERE row_id=?").args(at, at, id).run();
        Stmt(db_, "UPDATE intake SET in_ledger=0 WHERE key=? AND NOT EXISTS (SELECT 1 FROM log_row WHERE intake_key=? AND state='live')")
            .args(intake, intake)
            .run();
    }
    return leaving;
}

// {"op":"remove_rows", "row_ids": [...], "at"?} -> {removed, amount_leaving, undo: true}: one undo step
OJ Ledger::remove_rows(const J& in) {
    const J& ids = opt_arr(in, "row_ids");
    if (ids.empty()) invalid("remove_rows: 'row_ids' must be a non-empty array");
    std::vector<std::string> v;
    std::set<std::string> seen;
    for (const J& x : ids) {
        if (!x.is_string()) invalid("remove_rows: row ids must be strings");
        if (!seen.insert(x.get<std::string>()).second) invalid("remove_rows: a row appears twice");
        v.push_back(x.get<std::string>());
    }
    const std::string at = opt_str(in, "at");
    Tx tx(db_);
    begin_action("remove_rows " + std::to_string(v.size()), at);
    const int64_t leaving = remove_live_rows(v, at);
    tx.commit();
    return OJ{{"removed", v}, {"amount_leaving", leaving}, {"undo", true}};
}

namespace {
std::vector<std::string> rows_of(const std::vector<const Cand*>& m, size_t from) {
    std::vector<std::string> v;
    for (size_t i = from; i < m.size(); ++i) v.insert(v.end(), m[i]->row_ids.begin(), m[i]->row_ids.end());
    return v;
}
}  // namespace

// {"op":"duplicates_remove_exact", "at"?} -> {groups, removed: [row ids], amount_leaving, undo}
OJ Ledger::duplicates_remove_exact(const J& in) {
    need_v8(db_);
    const Groups g = compute_groups(db_);
    std::vector<std::string> ids;
    int64_t groups = 0;
    for (const Listed& l : listed(g, db_))
        if (l.exact) {
            ++groups;
            for (const auto& id : rows_of(l.m, 1)) ids.push_back(id);
        }
    if (ids.empty()) return OJ{{"groups", 0}, {"removed", OJ::array()}, {"amount_leaving", 0}, {"undo", false}};
    const std::string at = opt_str(in, "at");
    Tx tx(db_);
    begin_action("duplicates_remove_exact " + std::to_string(groups), at);
    const int64_t leaving = remove_live_rows(ids, at);
    tx.commit();
    return OJ{{"groups", groups}, {"removed", ids}, {"amount_leaving", leaving}, {"undo", true}};
}

// {"op":"duplicates_resolve", "key", "action": same | separate | later, "at"?} -> {key, action, removed, amount_leaving, undo}
OJ Ledger::duplicates_resolve(const J& in) {
    need_v8(db_);
    const std::string key = req_str(in, "key"), action = req_str(in, "action");
    if (action != "same" && action != "separate" && action != "later") invalid("duplicates_resolve: action must be same, separate or later");
    const Groups g = compute_groups(db_);
    const auto ls = listed(g, db_);
    auto it = std::find_if(ls.begin(), ls.end(), [&](const Listed& l) { return l.key == key; });
    if (it == ls.end()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no duplicate group " + key + " (the book changed, or it was resolved)");
    OJ out{{"key", key}, {"action", action}, {"removed", OJ::array()}, {"amount_leaving", 0}, {"undo", false}};
    if (action == "later") return out;
    const std::string at = opt_str(in, "at");
    Tx tx(db_);
    begin_action("duplicates_resolve " + action + " " + key, at);
    if (action == "same") {
        const auto ids = rows_of(it->m, 1);
        out["removed"] = ids;
        out["amount_leaving"] = remove_live_rows(ids, at);
    } else {
        std::vector<std::string> members;
        for (const Cand* c : it->m) members.push_back(c->id);
        std::sort(members.begin(), members.end());
        Stmt(db_, "INSERT INTO dup_separate(key,members,decided_at) VALUES(?,?,?)").args(key, py_dumps(OJ(members)), at).run();
    }
    tx.commit();
    out["undo"] = true;
    return out;
}

// rows.json import: the exported "separate" decisions whose members all came back, under their new artifact ids
void Ledger::restore_separate(const J& comp, const std::map<std::string, std::string>& joined) {
    if (!comp.is_object() || !comp.contains("duplicates_separate") || !comp["duplicates_separate"].is_array()) return;
    if (scalar_i64(db_, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='dup_separate'") == 0) return;
    for (const J& d : comp["duplicates_separate"]) {
        if (!d.is_object() || !d.contains("members") || !d["members"].is_array()) continue;
        std::vector<Cand> tmp;
        bool ok = true;
        std::set<std::string> ids;
        for (const J& m : d["members"]) {
            auto j = m.is_string() ? joined.find(m.get<std::string>()) : joined.end();
            if (j == joined.end() || !ids.insert(j->second).second) {
                ok = false;
                break;
            }
        }
        if (!ok || ids.size() < 2) continue;
        for (const auto& id : ids) {
            Cand c;
            c.id = id;
            tmp.push_back(c);
        }
        std::vector<const Cand*> m;
        for (const Cand& c : tmp) m.push_back(&c);
        const char* prefix = d.value("key", std::string()).rfind("x-", 0) == 0 ? "x-" : "c-";
        Stmt(db_, "INSERT OR IGNORE INTO dup_separate(key,members,decided_at) VALUES(?,?,?)")
            .args(group_key(prefix, m), py_dumps(OJ(std::vector<std::string>(ids.begin(), ids.end()))), d.value("decided_at", std::string()))
            .run();
    }
}

}  // namespace chobo::store
