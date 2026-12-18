// User categories and groups, user rules, receipt classification and apply-to-past
// (jev/docs/category-rules-contract.md §5-§9; reference: jev/chobo_jev/sim/household_ledger.py).
#include <algorithm>
#include <set>

#include "chobo.h"

#include "store/args.h"
#include "store/classifier.h"
#include "store/ledger.h"
#include "store/schema.h"
#include "store/sheet.h"
#include "store/text.h"

namespace chobo::store {
using namespace args;

namespace {

J to_j(const OJ& o) { return J::parse(o.dump()); }
OJ to_oj(const J& j) { return OJ::parse(j.dump()); }
OJ opt_oj(const std::optional<std::string>& s) { return s ? OJ(*s) : OJ(nullptr); }

// Python truthiness of a JSON value (bool(x))
bool truthy(const J& v) {
    if (v.is_null()) return false;
    if (v.is_boolean()) return v.get<bool>();
    if (v.is_number_integer()) return v.get<int64_t>() != 0;
    if (v.is_number_float()) return v.get<double>() != 0;
    if (v.is_string()) return !v.get_ref<const std::string&>().empty();
    return !v.empty();
}
bool is_date(const std::string& s) {
    if (s.size() != 10) return false;
    try {
        civil::from_iso(J(s));
        return true;
    } catch (...) {
        return false;
    }
}
J get_or_null(const J& o, const char* k) {
    if (!o.is_object()) return J(nullptr);
    auto it = o.find(k);
    return it == o.end() ? J(nullptr) : *it;
}

struct LiveRow {
    std::string row_id, purchase_id, source, key, date, category, store, skey, status;
    int64_t amount = 0;
};

}  // namespace

// ---------------------------------------------------------------- the tree

std::string Book::resolve(const std::string& c) const {
    std::string x = c;
    for (size_t guard = 0; guard <= alias.size(); ++guard) {
        auto it = alias.find(x);
        if (it == alias.end()) break;
        x = it->second;
    }
    return x;
}

std::vector<std::string> Book::order() const {
    std::vector<std::string> v;
    for (const auto& c : categories) v.push_back(c.first);
    return v;
}

std::vector<std::string> Book::children(const std::string& c) const {
    std::vector<std::string> v;
    for (const auto& x : categories) {  // pre-order keeps siblings in position order
        auto p = parent.find(x.first);
        if (p != parent.end() && p->second && *p->second == c) v.push_back(x.first);
    }
    return v;
}

std::vector<std::string> Book::subtree(const std::string& c) const {
    std::vector<std::string> out{c};
    for (const auto& k : children(c))
        for (auto& x : subtree(k)) out.push_back(std::move(x));
    return out;
}

OJ Ledger::raw_ordered(const J& parsed) {
    if (!raw_.empty()) {
        OJ o = OJ::parse(raw_, nullptr, false);
        if (!o.is_discarded() && J::parse(o.dump()) == parsed) return o;
    }
    return to_oj(parsed);
}

bool Ledger::v4() { return schema_version(db_) >= 4; }

bool Ledger::event_known(const std::string& eid) {
    {
        Stmt s(db_, "SELECT 1 FROM intake WHERE event_id=? LIMIT 1");
        s.args(eid);
        if (s.step()) return true;
    }
    if (!v4()) return false;
    Stmt s(db_, "SELECT 1 FROM book_event WHERE event_id=?");
    s.args(eid);
    return s.step();
}

// ---------------------------------------------------------------- user rules

namespace {
void check_rule_types(const J& rule);
}  // namespace

std::vector<OJ> Ledger::user_rules() {
    std::vector<OJ> v;
    Stmt s(db_, "SELECT record FROM user_rule ORDER BY ord");
    while (s.step()) v.push_back(OJ::parse(s.text(0)));
    return v;
}

void Ledger::store_user_rules(const J& rules, const OJ& ordered) {
    // setup's `user_rules`: records as given (the fixture's initial rules); replaces nothing that exists
    int64_t ord = scalar_i64(db_, "SELECT coalesce(max(ord),0) FROM user_rule");
    for (size_t i = 0; i < rules.size(); ++i) {
        const J& r = rules[i];
        clf::Rule pr = clf::parse_rule(r);
        Stmt q(db_, "SELECT 1 FROM user_rule WHERE rule_id=?");
        q.args(pr.id);
        if (q.step()) invalid("user rule " + pr.id + " already exists");
        check_rule_types(r);
        OJ rec = ordered.is_array() && i < ordered.size() ? ordered[i] : to_oj(r);
        Stmt(db_, "INSERT INTO user_rule(rule_id,classifier,record,ord) VALUES(?,?,?,?)")
            .args(pr.id, r.value("classifier", std::string("household")), py_dumps(rec), ++ord)
            .run();
    }
}

namespace {

// the active user rules of `classifier`, in book order (reference Book.active_rules)
std::vector<clf::Rule> active_rules(const std::vector<OJ>& recs, const std::string& classifier, const std::string& without) {
    std::vector<clf::Rule> v;
    for (const OJ& o : recs) {
        J r = to_j(o);
        if (r.value("classifier", std::string("household")) != classifier) continue;
        clf::Rule pr = clf::parse_rule(r);
        if (!pr.active || pr.id == without) continue;
        v.push_back(std::move(pr));
    }
    return v;
}

std::vector<LiveRow> live_rows(Db& db) {
    std::vector<LiveRow> v;
    Stmt s(db, "SELECT row_id,purchase_id,source,intake_key,date,category,store,store_key,status,amount_jpy FROM log_row "
               "WHERE state='live' ORDER BY ord");
    while (s.step())
        v.push_back(LiveRow{s.text(0), s.text(1), s.text(2), s.text(3), s.text(4), s.text(5), s.text(6), s.text(7), s.text(8), s.i64(9)});
    return v;
}

std::map<std::string, size_t> purchase_sizes(const std::vector<LiveRow>& rows) {
    std::map<std::string, size_t> n;
    for (const auto& r : rows) ++n[r.purchase_id];
    return n;
}

// store_key -> the latest single-row purchase (contract §5.3; reference shop_memory)
clf::Memory shop_memory(const std::vector<LiveRow>& rows) {
    auto n = purchase_sizes(rows);
    clf::Memory m;
    for (const auto& r : rows)
        if ((r.source == "receipt" || r.source == "manual" || r.source == "import") && r.status == "posted" && r.amount > 0 &&
            n[r.purchase_id] == 1 && !r.skey.empty())
            m[r.skey] = clf::MemoryEntry{r.category, r.row_id};
    return m;
}

}  // namespace

// ---------------------------------------------------------------- classification

J Ledger::receipt_input(const J& ev, const std::vector<Row>& rows) {
    const J& rc = ev.at("receipt");
    J lines = J::array();
    for (const J& l : opt_arr(rc, "ocr_lines"))
        if (l.is_string()) lines.push_back(l);
    // the fixture's truth (reference receipt_input) or the app's own classifier input; both fall back to
    // the first row for store and date
    const J src = rc.contains("truth") && rc["truth"].is_object()      ? rc["truth"]
                  : rc.contains("classify") && rc["classify"].is_object() ? rc["classify"]
                                                                        : J(nullptr);
    const bool truth = rc.contains("truth") && rc["truth"].is_object();
    J store = get_or_null(src, truth ? "merchant" : "store");
    if (!truthy(store)) store = rows.empty() ? J(nullptr) : J(rows[0].store);
    J date = get_or_null(src, "date");
    if (!truthy(date)) date = rows.empty() ? J(nullptr) : J(rows[0].date);
    J total = get_or_null(src, "total");
    if (src.is_null()) {  // no item facts at all: the receipt total is the rows' sum (none for a row without a rate)
        int64_t t = 0;
        bool no_rate = false;
        for (const auto& r : rows) t += r.amount_jpy, no_rate = no_rate || r.no_rate;
        total = no_rate ? J(nullptr) : J(t);
    }
    J items = J::array();
    const J it = get_or_null(src, "items");
    if (it.is_array())
        for (const J& x : it) items.push_back(J{{"name", get_or_null(x, "name")}, {"amount", get_or_null(x, "amount")},
                                                {"tax_rate", get_or_null(x, "tax_rate")}});
    bool discount = truth ? truthy(get_or_null(src, "adjustments")) : truthy(get_or_null(src, "discount"));
    return J{{"store", store}, {"lines", lines}, {"date", date}, {"total", total}, {"items", items}, {"discount", discount}};
}

OJ Ledger::classify_input(const Book& b, const J& input, bool memory, const std::string& without, const J* extra_rule) {
    if (b.classifier.empty()) fail_code(CHOBO_ERR_INVALID_INPUT, "no_classifier", "the book has no classifier (setup: classifier)");
    const clf::Classifier& c = clf::Classifier::get(b.classifier);
    clf::Context ctx;
    ctx.user_rules = active_rules(user_rules(), b.classifier, without);
    if (extra_rule) ctx.user_rules.push_back(clf::parse_rule(*extra_rule));
    clf::Memory mem;
    if (memory) {
        mem = shop_memory(live_rows(db_));
        ctx.memory = &mem;
    }
    ctx.order = b.order();
    ctx.alias = b.alias;
    return c.classify(clf::receipt_from_json(input), ctx);
}

// ---------------------------------------------------------------- apply to past (§7)

// the call's include_user (a boolean), else the book's default (setup rule_include_user)
bool include_user_of(const J& in, bool book_default) {
    if (!in.is_object() || !in.contains("include_user") || in["include_user"].is_null()) return book_default;
    if (!in["include_user"].is_boolean()) invalid("include_user must be a boolean");
    return in["include_user"].get<bool>();
}

OJ Ledger::would_change(const Book& b, const J& rule, std::set<std::string>* split_purchases, int64_t* hand_filed,
                        std::set<std::string>* hand_purchases) {
    // `rule` is a user rule of the book, or (propose_rule) a hypothetical one: then `a` is the book as it is
    // and `b` the book with the rule added
    const clf::Rule pr = clf::parse_rule(rule);
    bool stored;
    {
        Stmt s(db_, "SELECT 1 FROM user_rule WHERE rule_id=?");
        s.args(pr.id);
        stored = s.step();
    }
    const clf::Classifier& c = clf::Classifier::get(b.classifier);
    const std::vector<LiveRow> rows = live_rows(db_);
    auto n = purchase_sizes(rows);
    std::vector<clf::Rule> active = active_rules(user_rules(), b.classifier, stored ? "" : pr.id);
    if (!stored) active.push_back(pr);
    const std::string to_resolved = b.resolve(pr.category);
    struct Change {
        std::string date, row_id, from, to;
    };
    std::vector<Change> out;
    for (const auto& r : rows) {
        // a split purchase is not eligible (contract section 7); counted for would_skip.split_receipts when it would
        // otherwise change
        const bool split = n[r.purchase_id] != 1;
        if (r.source == "fixed" || (split && !split_purchases)) continue;
        if ((pr.from && r.date < *pr.from) || (pr.until && r.date > *pr.until)) continue;
        auto push = [&](Change ch) {
            if (split) split_purchases->insert(r.purchase_id + '\x1f' + r.row_id);
            else out.push_back(std::move(ch));
        };
        if (r.source == "receipt") {
            J input;
            {
                Stmt s(db_, "SELECT input FROM receipt_input WHERE intake_key=?");
                s.args(r.key);
                if (s.step()) {
                    input = J::parse(s.text(0));
                } else {  // a receipt from before schema v4: the input receipt_input builds from the rows alone
                    input = J{{"store", r.store}, {"lines", J::array()}, {"date", r.date}, {"total", r.amount},
                              {"items", J::array()}, {"discount", false}};
                }
            }
            OJ a = stored ? classify_input(b, input, false, pr.id) : classify_input(b, input, false);
            OJ bb = stored ? classify_input(b, input, false) : classify_input(b, input, false, "", &rule);
            const std::string bl = bb["label"].get<std::string>();
            if (bl == "ask" || bl == r.category) continue;
            bool by_rule = false;
            for (const OJ& x : bb["items"])
                if (x["rule"] == pr.id && x["category"] == bl) by_rule = true;
            if (!by_rule) continue;
            if (pr.item_level && r.category != a["label"].get<std::string>()) {  // filed differently by hand: left alone
                // counted (pass15d): would_skip.user (a split purchase: split_receipts)
                if (split) split_purchases->insert(r.purchase_id + '\x1f' + r.row_id);
                else {
                    if (hand_filed) ++*hand_filed;
                    if (hand_purchases) hand_purchases->insert(r.purchase_id);
                }
                continue;
            }
            push(Change{r.date, r.row_id, r.category, bl});
        } else if (!pr.item_level) {
            clf::Classifier::Facts f;
            f.shop_key = store_key(r.store);
            f.shop_type = c.shop_type(r.store.empty() ? J(nullptr) : J(r.store), {});
            f.total = r.amount;
            f.date = r.date;
            f.rate = J(nullptr);
            std::vector<std::pair<size_t, const clf::Rule*>> hits;
            for (size_t i = 0; i < active.size(); ++i)
                if (clf::Classifier::matches(active[i], f)) hits.emplace_back(i, &active[i]);
            if (hits.empty() || clf::Classifier::best(hits)->id != pr.id) continue;
            if (to_resolved != r.category) push(Change{r.date, r.row_id, r.category, to_resolved});
        }
    }
    std::sort(out.begin(), out.end(), [](const Change& x, const Change& y) {
        return x.date != y.date ? x.date < y.date : x.row_id < y.row_id;
    });
    OJ wc = OJ::array();
    for (const auto& x : out) wc.push_back(OJ{{"row_id", x.row_id}, {"from", x.from}, {"to", x.to}});
    return wc;
}

static OJ skipped_doc(const std::map<std::string, int64_t>& skipped) {
    OJ o = OJ::object();
    for (const char* k : {"user", "migrated", "import"}) o[k] = skipped.count(k) ? skipped.at(k) : 0;
    return o;
}

// would_skip: the protected rows per origin (user also counts the rows an item rule leaves because the user filed
// them by hand), and the split purchases the rule would otherwise change
// would_skip counts ROWS (pass15e): user (protected or hand-filed), import, migrated, split_receipts (rows of split
// purchases the rule would otherwise change); split_purchases (next to it) counts those purchases
static OJ would_skip_doc(const std::map<std::string, int64_t>& skipped, size_t split_receipts, int64_t hand_filed = 0) {
    OJ o = OJ::object();
    for (const char* k : {"user", "import", "migrated"}) o[k] = skipped.count(k) ? skipped.at(k) : 0;
    o["user"] = o["user"].get<int64_t>() + hand_filed;
    o["split_receipts"] = int64_t(split_receipts);
    return o;
}

// would_skip_purchases (pass15f): the same keys as would_skip, counting distinct purchases (for sentences; rows are
// the invariant's unit). user: the purchases of the protected user rows and of the hand-filed rows together.
static OJ would_skip_purchases_doc(const std::map<std::string, std::set<std::string>>& prot, const std::set<std::string>& hand,
                                   int64_t split_purchases) {
    OJ o = OJ::object();
    std::set<std::string> user = hand;
    if (prot.count("user")) user.insert(prot.at("user").begin(), prot.at("user").end());
    o["user"] = int64_t(user.size());
    for (const char* k : {"import", "migrated"}) o[k] = prot.count(k) ? int64_t(prot.at(k).size()) : 0;
    o["split_receipts"] = split_purchases;
    return o;
}

// The listed rows without the protected ones (pass15c: the preview is what will change): a row is protected when a
// counted item of its artifact in the row's category has origin user, import or migrated (user > import >
// migrated); they are counted per origin.
OJ Ledger::protect(const OJ& wc, std::map<std::string, int64_t>& skipped,
                   std::map<std::string, std::set<std::string>>* by_purchase) {
    OJ out = OJ::array();
    skipped.clear();
    for (const OJ& x : wc) {
        if (art_) {
            Stmt s(db_, "SELECT i.origin, r.purchase_id FROM log_row r JOIN item i ON i.artifact_id=r.artifact_id WHERE r.row_id=? AND "
                        "r.state='live' AND r.category=? AND i.category=r.category AND i.removed IS NULL AND "
                        "i.origin IN ('user','import','migrated') ORDER BY CASE i.origin WHEN 'user' THEN 0 WHEN 'import' "
                        "THEN 1 ELSE 2 END LIMIT 1");
            s.args(x["row_id"].get<std::string>(), x["from"].get<std::string>());
            if (s.step()) {
                ++skipped[s.text(0)];
                if (by_purchase) (*by_purchase)[s.text(0)].insert(s.text(1));
                continue;
            }
        }
        out.push_back(x);
    }
    return out;
}

// apply-to-past's lists: all eligible rows (kept for a later decide), the rows that will change, would_skip
void Ledger::preview_lists(const Book& b, const J& rule, bool include_user, OJ& all, OJ& wc, OJ& would_skip,
                           std::map<std::string, int64_t>& skipped, OJ* fixed_part) {
    std::set<std::string> split, hand_p;
    int64_t hand = 0;
    all = would_change(b, rule, &split, &hand, &hand_p);
    skipped.clear();
    std::map<std::string, std::set<std::string>> prot_p;
    wc = include_user ? all : protect(all, skipped, &prot_p);
    // split holds "<purchase>\x1f<row>": would_skip counts rows (pass15e); would_skip_purchases the purchases (pass15f)
    std::set<std::string> purchases;
    for (const auto& k : split) purchases.insert(k.substr(0, k.find('\x1f')));
    would_skip = would_skip_doc(skipped, split.size(), hand);
    OJ hp = OJ::array();
    for (const auto& p : hand_p) hp.push_back(p);
    const OJ fp{{"user", hand}, {"split_receipts", int64_t(split.size())}, {"split_purchases", int64_t(purchases.size())},
                {"hand_purchases", hp}};
    if (fixed_part) *fixed_part = fp;
    last_ws_purchases_ = would_skip_purchases_doc(prot_p, hand_p, int64_t(purchases.size()));
}

OJ Ledger::apply_changes(const OJ& wc, const std::string& at, bool include_user, std::map<std::string, int64_t>& skipped) {
    OJ done = OJ::array();
    skipped.clear();
    for (const OJ& x : wc) {
        if (art_ && !include_user) {
            // the owner's rule (2026-12-13): a rule never overrides a category the user chose. A row is protected when
            // a counted item of its artifact in the row's category has origin user (an edit, a review-screen item
            // category, a manual entry), import or migrated (provisional: nothing says the category was the app's);
            // counted per origin (user > import > migrated); include_user moves them anyway.
            Stmt s(db_, "SELECT i.origin FROM log_row r JOIN item i ON i.artifact_id=r.artifact_id WHERE r.row_id=? AND "
                        "r.state='live' AND r.category=? AND i.category=r.category AND i.removed IS NULL AND "
                        "i.origin IN ('user','import','migrated') ORDER BY CASE i.origin WHEN 'user' THEN 0 WHEN 'import' "
                        "THEN 1 ELSE 2 END LIMIT 1");
            s.args(x["row_id"].get<std::string>(), x["from"].get<std::string>());
            if (s.step()) {
                ++skipped[s.text(0)];
                continue;
            }
        }
        if (art_) {  // schema v6 step 2: the row's items follow (origin rule, except on items the user filed)
            Stmt s(db_, "SELECT artifact_id FROM log_row WHERE row_id=? AND state='live' AND category=? AND artifact_id IS NOT NULL");
            s.args(x["row_id"].get<std::string>(), x["from"].get<std::string>());
            if (s.step() && sole_row_of(s.text(0), x["row_id"].get<std::string>(), x["from"].get<std::string>()))
                move_items(s.text(0), x["from"].get<std::string>(), x["to"].get<std::string>(), true);
        }
        // only rows still live and still in the category the list was made from
        Stmt(db_, "UPDATE log_row SET category=?, updated_at=? WHERE row_id=? AND state='live' AND category=?")
            .args(x["to"].get<std::string>(), at, x["row_id"].get<std::string>(), x["from"].get<std::string>())
            .run();
        if (db_.changes()) done.push_back(x["row_id"]);
    }
    return done;
}

// ---------------------------------------------------------------- category and rule events (§6, §7, §8)

OJ Ledger::category_event(const Book& b, const std::string& op, const J& c) {
    if (!c.is_object()) invalid("category event: 'category' must be an object");
    const std::string cid = req_str(c, "id");
    auto live = [&](const std::string& id) { return b.parent.count(id) > 0; };
    auto ancestors = [&](const std::string& id) {
        std::vector<std::string> v;
        auto p = b.parent.at(id);
        while (p && v.size() <= b.parent.size()) {
            v.push_back(*p);
            p = b.parent.count(*p) ? b.parent.at(*p) : std::nullopt;
        }
        return v;
    };
    auto parent_arg = [&]() -> std::optional<std::string> {
        auto it = c.find("parent");
        if (it == c.end() || it->is_null()) return std::nullopt;
        if (!it->is_string()) invalid("category parent must be a string or null");
        return it->get<std::string>();
    };
    if (op == "add") {
        if (!valid_category_id(cid)) invalid("category id must be lower-case [a-z0-9_]: " + cid);
        {
            Stmt s(db_, "SELECT 1 FROM category WHERE set_id=? AND id=?");
            s.args(b.set_id, cid);
            if (s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "conflict", "category " + cid + " exists or was deleted (ids are never reused)");
        }
        auto p = parent_arg();
        if (p && !live(*p)) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "parent category " + *p + " does not exist");
        int64_t ord = scalar_i64(db_, "SELECT coalesce(max(ord),0)+1 FROM category WHERE set_id='" + b.set_id + "'");
        Stmt(db_, "INSERT INTO category(set_id,id,label,ord,parent) VALUES(?,?,?,?,?)").args(b.set_id, cid, req_str(c, "label"), ord, p).run();
        return OJ{{"outcome", "applied"}};
    }
    if (!live(cid)) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no category " + cid);
    if (op == "rename") {
        Stmt(db_, "UPDATE category SET label=? WHERE set_id=? AND id=?").args(req_str(c, "label"), b.set_id, cid).run();
        return OJ{{"outcome", "applied"}};
    }
    if (op == "move") {
        auto p = parent_arg();
        if (p) {
            if (!live(*p)) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "parent category " + *p + " does not exist");
            auto an = ancestors(*p);
            if (*p == cid || std::find(an.begin(), an.end(), cid) != an.end())
                invalid("cannot move " + cid + " under itself or one of its descendants");
        }
        Stmt(db_, "UPDATE category SET parent=? WHERE set_id=? AND id=?").args(p, b.set_id, cid).run();
        return OJ{{"outcome", "applied"}};
    }
    if (op == "delete") {
        const std::string to = req_str(c, "reassign_to");
        if (!live(to) || to == cid) invalid("reassign_to must be another existing category");
        const auto parent = b.parent.at(cid);
        OJ reparented = OJ::array();
        for (const auto& k : b.children(cid)) {
            Stmt(db_, "UPDATE category SET parent=? WHERE set_id=? AND id=?").args(parent, b.set_id, k).run();
            reparented.push_back(k);
        }
        OJ rows = OJ::array();
        {
            Stmt s(db_, "SELECT row_id FROM log_row WHERE state='live' AND category=? ORDER BY ord");
            s.args(cid);
            while (s.step()) rows.push_back(s.text(0));
        }
        // held rows (waiting for a duplicate decision) move too, so they never carry a deleted id
        Stmt(db_, "UPDATE log_row SET category=? WHERE category=? AND state<>'discarded'").args(to, cid).run();
        if (art_) {  // every artifact (also those of deleted rows) names live categories only; journaled with the event
            reassign_category_in_artifacts(cid, to);  // keeps each artifact's allocation (pass15b)
        }
        OJ rules = OJ::array();
        for (OJ rec : user_rules()) {
            if (!rec.contains("action") || !rec["action"].is_object() || rec["action"].value("category", std::string()) != cid) continue;
            rec["action"]["category"] = to;
            const std::string id = rec["rule_id"];
            Stmt(db_, "UPDATE user_rule SET record=? WHERE rule_id=?").args(py_dumps(rec), id).run();
            rules.push_back(id);
        }
        Stmt(db_, "DELETE FROM budget WHERE set_id=? AND category=?").args(b.set_id, cid).run();
        Stmt(db_, "UPDATE category SET deleted_to=? WHERE set_id=? AND id=?").args(to, b.set_id, cid).run();
        return OJ{{"outcome", "applied"}, {"rows_changed", rows}, {"rules_retargeted", rules}, {"reparented", reparented}};
    }
    invalid("unknown category op " + op);
}

namespace {
// lexicon checks of a rule record against its classifier (unknown item / shop types never match: refuse them)
void check_rule_types(const J& rule) {
    const std::string name = rule.value("classifier", std::string("household"));
    const auto names = clf::Classifier::names();
    if (std::find(names.begin(), names.end(), name) == names.end()) invalid("unknown classifier " + name);
    const clf::Classifier& c = clf::Classifier::get(name);
    const J& cond = rule.at("conditions");
    if (cond.contains("item_type") && cond["item_type"].is_string() && !c.knows_item_type(cond["item_type"]))
        invalid("unknown item_type " + cond["item_type"].get<std::string>());
    if (cond.contains("shop_type") && cond["shop_type"].is_string() && !c.knows_shop_type(cond["shop_type"]))
        invalid("unknown shop_type " + cond["shop_type"].get<std::string>());
}
}  // namespace

OJ Ledger::rule_add(const Book& b, J rule, const OJ& ordered) {
    if (!rule.is_object()) invalid("rule event: 'rule' must be an object");
    clf::parse_rule(rule);  // shape
    check_rule_types(rule);
    OJ rec = ordered.is_object() ? ordered : to_oj(rule);
    rec["active"] = true;
    const std::string cat = b.resolve(rec["action"]["category"].get<std::string>());
    rec["action"]["category"] = cat;
    if (!b.parent.count(cat)) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "rule action: no category " + cat);
    const std::string id = rec["rule_id"];
    {
        Stmt s(db_, "SELECT 1 FROM user_rule WHERE rule_id=?");
        s.args(id);
        if (s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "conflict", "rule " + id + " already exists");
    }
    int64_t ord = scalar_i64(db_, "SELECT coalesce(max(ord),0)+1 FROM user_rule");
    Stmt(db_, "INSERT INTO user_rule(rule_id,classifier,record,ord) VALUES(?,?,?,?)")
        .args(id, rec.value("classifier", std::string("household")), py_dumps(rec), ord)
        .run();
    return OJ{{"outcome", "applied"}};
}

OJ Ledger::apply_book_event(const Book& b, const J& ev, const std::string& eid, const std::string& received) {
    const std::string source = req_str(ev, "source"), op = req_str(ev, "op");
    OJ res;
    OJ decisions = OJ::array();
    if (source == "category") {
        if (b.set_id.empty()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_set_up", "the book is not set up");
        if (op != "add" && op != "rename" && op != "move" && op != "delete") invalid("unknown category op " + op);
        res = category_event(b, op, ev.contains("category") ? ev["category"] : J(nullptr));
    } else {
        if (op == "add") {
            if (!ev.contains("rule")) invalid("rule add needs 'rule'");
            OJ raw = raw_ordered(ev);
            res = rule_add(b, ev["rule"], raw.is_object() && raw.contains("rule") ? raw["rule"] : OJ(nullptr));
        } else if (op == "remove" || op == "apply_to_past") {
            const std::string rid = req_str(ev, "rule_id");
            OJ rec;
            {
                Stmt s(db_, "SELECT record FROM user_rule WHERE rule_id=?");
                s.args(rid);
                if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no rule " + rid);
                rec = OJ::parse(s.text(0));
            }
            const bool active = !rec.contains("active") || rec["active"].is_null() || rec["active"] == true;
            if (op == "remove") {
                rec["active"] = false;
                rec["removed"] = received.substr(0, 10);
                Stmt(db_, "UPDATE user_rule SET record=? WHERE rule_id=?").args(py_dumps(rec), rid).run();
                res = OJ{{"outcome", "applied"}};
            } else {
                if (!active) fail_code(CHOBO_ERR_INVALID_INPUT, "conflict", "rule " + rid + " is not active");
                if (b.classifier.empty()) fail_code(CHOBO_ERR_INVALID_INPUT, "no_classifier", "the book has no classifier");
                // would_change: the rows that will change (the protected ones left out unless include_user);
                // would_skip (when the protection applies): what is left out, per origin and split receipts
                // would_skip (always, pass15d): every row the rule matches is in would_change or counted there
                const bool inc = include_user_of(ev, rule_include_user());
                OJ all, wc, ws, fixed_part;
                std::map<std::string, int64_t> skipped;
                preview_lists(b, to_j(rec), inc, all, wc, ws, skipped, &fixed_part);
                std::string dec = opt_str(ev, "user_decision");
                if (dec == "accept") {
                    std::map<std::string, int64_t> none;
                    apply_changes(wc, received, true, none);
                    res = OJ{{"outcome", "applied"}, {"would_change", wc}, {"would_skip", ws}, {"would_skip_purchases", last_ws_purchases_},
                             {"split_purchases", last_ws_purchases_["split_receipts"]}};
                    if (!inc) res["skipped"] = skipped_doc(skipped), res["skipped_user"] = res["skipped"]["user"];
                } else if (dec == "decline") {
                    res = OJ{{"outcome", "declined"}, {"would_change", wc}, {"would_skip", ws}, {"would_skip_purchases", last_ws_purchases_},
                             {"split_purchases", last_ws_purchases_["split_receipts"]}};
                } else if (dec.empty()) {  // shown to the user first: chobo_ledger_decide {key, decision: accept|decline}
                    res = OJ{{"outcome", "needs_confirmation"}, {"would_change", wc}, {"would_skip", ws}, {"would_skip_purchases", last_ws_purchases_},
                             {"split_purchases", last_ws_purchases_["split_receipts"]}};
                    // stored for the decide, not shown: the full list (a decide with include_user) and the counts
                    // that do not depend on the protection
                    if (all != wc) res["would_change_all"] = all;
                    res["would_skip_rule"] = fixed_part;
                    decisions.push_back(OJ{{"key", eid}, {"kind", "apply_to_past"}, {"rule_id", rid}, {"would_change", wc},
                                           {"choices", OJ::array({"accept", "decline"})}});
                } else invalid("user_decision must be accept or decline");
            }
        } else invalid("unknown rule op " + op);
    }
    Stmt(db_, "INSERT INTO book_event(event_id,seq,source,op,received,result) VALUES(?,?,?,?,?,?)")
        .args(eid, next_seq(), source, op, received, py_dumps(res))
        .run();
    OJ out;
    out["event_id"] = eid;
    for (auto it = res.begin(); it != res.end(); ++it)
        if (it.key() != "would_change_all" && it.key() != "would_skip_rule") out[it.key()] = it.value();
    out["decisions_needed"] = decisions;
    return out;
}

OJ Ledger::decide_book_event(const std::string& key, const std::string& dec, const std::string& at, bool include_user) {
    OJ res;
    std::string received;
    {
        Stmt s(db_, "SELECT result, received FROM book_event WHERE event_id=?");
        s.args(key);
        s.step();
        res = OJ::parse(s.text(0));
        received = s.text(1);
    }
    if (res["outcome"] != "needs_confirmation") fail_code(CHOBO_ERR_INVALID_INPUT, "conflict", key + " is not waiting for a decision");
    if (dec != "accept" && dec != "decline") invalid("decision must be accept or decline");
    Tx tx(db_);
    begin_action("decide " + key + " " + dec, at.empty() ? received : at);
    // the eligible rows listed when it was proposed; the protection decided now (include_user of the decide)
    const OJ all = res.contains("would_change_all") ? res["would_change_all"] : res["would_change"];
    std::map<std::string, int64_t> skipped;
    std::map<std::string, std::set<std::string>> prot_p;
    const OJ wc = include_user ? all : protect(all, skipped, &prot_p);
    OJ out{{"outcome", dec == "accept" ? "applied" : "declined"}, {"would_change", wc}};
    {
        const OJ fp = res.contains("would_skip_rule") ? res["would_skip_rule"] : OJ{{"user", 0}, {"split_receipts", 0}};
        out["would_skip"] = would_skip_doc(skipped, size_t(fp["split_receipts"].get<int64_t>()), fp["user"].get<int64_t>());
        std::set<std::string> hand_p;
        for (const OJ& p : fp.value("hand_purchases", OJ::array())) hand_p.insert(p.get<std::string>());
        out["would_skip_purchases"] = would_skip_purchases_doc(prot_p, hand_p, fp.value("split_purchases", int64_t(0)));
        out["split_purchases"] = out["would_skip_purchases"]["split_receipts"];
    }
    if (dec == "accept") {
        std::map<std::string, int64_t> none;
        apply_changes(wc, at.empty() ? received : at, true, none);
        if (!include_user) out["skipped"] = skipped_doc(skipped), out["skipped_user"] = out["skipped"]["user"];
    }
    Stmt(db_, "UPDATE book_event SET result=? WHERE event_id=?").args(py_dumps(out), key).run();
    tx.commit();
    OJ r{{"key", key}, {"decision", dec}};
    for (auto it = out.begin(); it != out.end(); ++it) r[it.key()] = it.value();
    return r;
}

// ---------------------------------------------------------------- read ops

// The default household category set (household-v1): the variable-budget categories of the owner's sheet
// (やりくり費) and the fixed-cost group (固定費, 2026-12-12). A category in the group fixed_costs (or the group itself)
// is a fixed-cost category: it takes no category budget (its budget is the fixed items') and the receipt
// classifier never proposes it (the built-in rules name only variable categories; the app leaves them out of the
// receipt correction form, categories[].fixed).
namespace {
struct DefCat {
    const char *id, *label, *parent;
};
const DefCat kDefaultVariable[] = {
    {"food", "食費", nullptr},       {"treats", "嗜好品", nullptr},   {"dining_out", "外食費", nullptr},
    {"daily_goods", "日用雑貨", nullptr}, {"hobbies", "趣味娯楽", nullptr}, {"beauty", "美容理容", nullptr},
    {"clothing", "被服費", nullptr}, {"leisure", "レジャー", nullptr}, {"medical", "医療費", nullptr},
    {"social", "交際費", nullptr},   {"transport", "交通費", nullptr}, {"other", "その他", nullptr},
    {"children", "子供", nullptr}};
const DefCat kDefaultFixed[] = {
    {"fixed_costs", "固定費", nullptr},          {"housing", "住居費", "fixed_costs"},
    {"utilities", "光熱費", "fixed_costs"},      {"communication", "通信費", "fixed_costs"},
    {"insurance", "保険", "fixed_costs"},        {"taxes_pension", "税金・年金", "fixed_costs"}};
OJ def_cat(const DefCat& c) { return OJ{{"id", c.id}, {"label", c.label}, {"parent", c.parent ? OJ(c.parent) : OJ(nullptr)}}; }
}  // namespace

bool Ledger::fixed_category(const Book& b, const std::string& id) {
    std::optional<std::string> c = id;
    for (size_t n = 0; c && n <= b.parent.size() + 1; ++n) {
        if (*c == "fixed_costs") return true;
        auto it = b.parent.find(*c);
        if (it == b.parent.end()) return false;
        c = it->second;
    }
    return false;
}

OJ default_category_set_doc() {
    OJ cats = OJ::array();
    for (const auto& c : kDefaultVariable) cats.push_back(def_cat(c));
    for (const auto& c : kDefaultFixed) cats.push_back(def_cat(c));
    return OJ{{"id", "household-v1"}, {"categories", cats}};
}

OJ Ledger::add_fixed_categories(const J& in) {
    Book b = book();
    if (!v4() || b.set_id.empty()) invalid("add_fixed_categories needs a schema-4 book with a category set");
    Tx tx(db_);
    begin_action("add_fixed_categories", opt_str(in, "at"));
    OJ added = OJ::array(), skipped = OJ::array();
    for (const auto& c : kDefaultFixed) {
        Stmt q(db_, "SELECT 1 FROM category WHERE set_id=? AND id=?");  // live or deleted: ids are never reused
        q.args(b.set_id, std::string(c.id));
        if (q.step()) {
            skipped.push_back(c.id);
            continue;
        }
        std::optional<std::string> parent;
        if (c.parent) {
            Book now = book();
            if (now.parent.count(c.parent)) parent = c.parent;  // the group may be missing (deleted by the user): top level
        }
        int64_t ord = scalar_i64(db_, "SELECT coalesce(max(ord),0)+1 FROM category WHERE set_id='" + b.set_id + "'");
        Stmt(db_, "INSERT INTO category(set_id,id,label,ord,parent) VALUES(?,?,?,?,?)").args(b.set_id, std::string(c.id), std::string(c.label), ord, parent).run();
        added.push_back(c.id);
    }
    if (added.empty()) return OJ{{"added", added}, {"skipped", skipped}, {"undo", false}};
    tx.commit();
    return OJ{{"added", added}, {"skipped", skipped}, {"undo", true}};
}

OJ Ledger::categories_doc() {
    Book b = book();
    OJ cats = OJ::array();
    for (const auto& [id, label] : b.categories) {  // "fixed": true only on fixed-cost categories (absent otherwise: the contract's shape)
        cats.push_back(OJ{{"id", id}, {"label", label}, {"parent", opt_oj(b.parent.at(id))}});
        if (fixed_category(b, id)) cats.back()["fixed"] = true;
    }
    OJ deleted = OJ::array();
    {
        Stmt s(db_, "SELECT id, label, deleted_to FROM category WHERE set_id=? AND deleted_to IS NOT NULL ORDER BY ord");
        s.args(b.set_id);
        while (s.step()) deleted.push_back(OJ{{"id", s.text(0)}, {"label", s.text(1)}, {"reassigned_to", b.resolve(s.text(0))}});
    }
    OJ groups = OJ::array();
    for (const auto& id : b.order())
        if (!b.children(id).empty()) groups.push_back(id);
    return OJ{{"category_set", b.set_id.empty() ? OJ(nullptr) : OJ(b.set_id)}, {"classifier", b.classifier.empty() ? OJ(nullptr) : OJ(b.classifier)},
              {"categories", cats}, {"groups", groups}, {"deleted", deleted}};
}

OJ Ledger::rules_doc(const J& in) {
    const std::string cl = opt_str(in, "classifier");
    OJ v = OJ::array();
    for (OJ& r : user_rules())
        if (cl.empty() || r.value("classifier", std::string("household")) == cl) v.push_back(std::move(r));
    return OJ{{"rules", v}};
}

OJ Ledger::classify_op(const J& in) {
    Book b = book();
    if (!in.contains("receipt") || !in["receipt"].is_object()) invalid("classify needs 'receipt' (classifier input)");
    return classify_input(b, in["receipt"], in.value("memory", true));
}

// ---------------------------------------------------------------- propose_category_rule (§9)

namespace {
std::string yen(int64_t v) {
    std::string s = std::to_string(v < 0 ? -v : v), o;
    for (size_t i = 0; i < s.size(); ++i) {
        if (i && (s.size() - i) % 3 == 0) o += ',';
        o += s[i];
    }
    return std::string(v < 0 ? "-" : "") + "¥" + o;
}
}  // namespace

OJ Ledger::propose_rule(const J& in) {
    Book b = book();
    if (b.classifier.empty()) fail_code(CHOBO_ERR_INVALID_INPUT, "no_classifier", "the book has no classifier");
    const clf::Classifier& c = clf::Classifier::get(b.classifier);
    const J args = in.contains("args") ? in["args"] : J::object();
    if (!args.is_object()) invalid("propose_rule: 'args' must be the tool call's arguments object");
    std::vector<std::string> problems;
    auto str_arg = [&](const char* k) -> std::optional<std::string> {
        auto it = args.find(k);
        if (it == args.end() || it->is_null()) return std::nullopt;
        if (!it->is_string() || it->get_ref<const std::string&>().empty()) {
            problems.push_back(std::string(k) + " must be a non-empty string");
            return std::nullopt;
        }
        return it->get<std::string>();
    };
    auto int_arg = [&](const char* k) -> std::optional<int64_t> {
        auto it = args.find(k);
        if (it == args.end() || it->is_null()) return std::nullopt;
        if (!it->is_number_integer() || it->get<int64_t>() < 0) {
            problems.push_back(std::string(k) + " must be an integer >= 0");
            return std::nullopt;
        }
        return it->get<int64_t>();
    };
    const std::string op = str_arg("op").value_or("add");
    if (op != "add" && op != "remove") problems.push_back("op must be add or remove");
    J cond = J::object();
    auto word = str_arg("item_word");
    if (word) {
        if (clf::norm(*word).empty()) problems.push_back("item_word is empty after normalisation");
        cond["item_word"] = *word;
    }
    auto it = str_arg("item_type");
    if (it) {
        if (!c.knows_item_type(*it)) problems.push_back("unknown item_type " + *it);
        cond["item_type"] = *it;
    }
    auto shop = str_arg("shop");
    if (shop) {
        std::string k = store_key(*shop);
        if (k.empty()) problems.push_back("shop is empty after normalisation");
        cond["shop"] = k;
    }
    auto st = str_arg("shop_type");
    if (st) {
        if (!c.knows_shop_type(*st)) problems.push_back("unknown shop_type " + *st);
        cond["shop_type"] = *st;
    }
    if (args.contains("tax_rate") && !args["tax_rate"].is_null()) {
        const J& t = args["tax_rate"];
        if (!t.is_number_integer() || (t.get<int64_t>() != 8 && t.get<int64_t>() != 10)) problems.push_back("tax_rate must be 8 or 10");
        else cond["tax_rate"] = t;
    }
    auto amin = int_arg("amount_min"), amax = int_arg("amount_max");
    if (amin || amax) {
        J a = J::object();
        if (amin) a["min"] = *amin;
        if (amax) a["max"] = *amax;
        if (amin && amax && *amin > *amax) problems.push_back("amount_min > amount_max");
        cond["amount"] = a;
    }
    if (cond.empty()) problems.push_back("give at least one condition");
    auto from = str_arg("valid_from");
    if (from && (from->size() != 10 || !is_date(*from))) problems.push_back("valid_from must be a date YYYY-MM-DD");
    auto expl = str_arg("explanation");
    OJ out;
    out["op"] = op;
    // ---- remove: find the active rules with exactly these conditions
    if (op == "remove") {
        OJ matches = OJ::array();
        for (const OJ& r : user_rules()) {
            J rj = to_j(r);
            if (rj.value("classifier", std::string("household")) != b.classifier || !clf::parse_rule(rj).active) continue;
            if (rj.at("conditions") == cond) matches.push_back(r["rule_id"]);
        }
        if (matches.empty() && problems.empty()) problems.push_back("no active rule has these conditions");
        out["valid"] = problems.empty();
        out["problems"] = problems;
        out["rule_ids"] = matches;
        return out;
    }
    // ---- add
    auto cat = str_arg("category");
    auto new_label = str_arg("new_category_label");
    auto new_parent = str_arg("new_category_parent");
    OJ needs = nullptr;
    std::string target;
    if (cat) {
        target = b.resolve(*cat);
        if (!b.parent.count(target)) {
            if (!new_label) problems.push_back("no category " + *cat);
        } else if (new_label) new_label.reset();
    }
    if (target.empty() || !b.parent.count(target)) {
        if (!new_label) {
            if (!cat) problems.push_back("give category or new_category_label");
        } else {
            std::optional<std::string> p = new_parent ? std::optional<std::string>(b.resolve(*new_parent)) : std::nullopt;
            if (p && !b.parent.count(*p)) problems.push_back("no category " + *new_parent), p.reset();
            // the new category's id: user_<n>, the first free n (ids are never reused)
            std::string id;
            for (int n = 1;; ++n) {
                id = "user_" + std::to_string(n);
                Stmt s(db_, "SELECT 1 FROM category WHERE set_id=? AND id=?");
                s.args(b.set_id, id);
                if (!s.step()) break;
            }
            target = id;
            needs = OJ{{"id", id}, {"label", *new_label}, {"parent", opt_oj(p)}};
        }
    }
    std::string rid = opt_str(in, "rule_id");
    if (!rid.empty()) {
        Stmt s(db_, "SELECT 1 FROM user_rule WHERE rule_id=?");
        s.args(rid);
        if (s.step()) problems.push_back("rule " + rid + " already exists");
    } else
        for (int n = 1;; ++n) {
            rid = "u" + std::to_string(n);
            Stmt s(db_, "SELECT 1 FROM user_rule WHERE rule_id=?");
            s.args(rid);
            if (!s.step()) break;
        }
    const std::string created = opt_str(in, "created");  // the app's date: the core never reads the clock
    if (!created.empty() && !is_date(created)) problems.push_back("created must be a date YYYY-MM-DD");
    OJ rec;
    rec["rule_id"] = rid;
    rec["classifier"] = b.classifier;
    rec["conditions"] = to_oj(cond);
    rec["scope"] = from ? OJ{{"from", *from}} : OJ(nullptr);
    rec["action"] = OJ{{"category", target}};
    rec["origin"] = opt_str(in, "origin", "chat");
    rec["created"] = created.empty() ? OJ(nullptr) : OJ(created);
    rec["explanation"] = expl ? OJ(*expl) : OJ("");
    // the core's own rendering, from the record (the model's text is kept in the record)
    auto label_of = [&](const std::string& id) {
        for (const auto& p : b.categories)
            if (p.first == id) return p.second;
        return needs.is_null() ? id : needs["label"].get<std::string>();
    };
    std::vector<std::string> parts;
    if (word) parts.push_back("品名に「" + *word + "」");
    if (it) parts.push_back("品目「" + c.item_type_label(*it) + "」");
    if (shop) parts.push_back("店「" + *shop + "」");
    if (st) parts.push_back("店の種類「" + c.shop_type_label(*st) + "」");
    if (cond.contains("tax_rate")) parts.push_back("税率" + std::to_string(cond["tax_rate"].get<int64_t>()) + "%");
    if (amin && amax) parts.push_back("合計" + yen(*amin) + "〜" + yen(*amax));
    else if (amin) parts.push_back("合計" + yen(*amin) + "以上");
    else if (amax) parts.push_back("合計" + yen(*amax) + "以下");
    std::string text;
    for (size_t i = 0; i < parts.size(); ++i) text += (i ? "・" : "") + parts[i];
    text += " → " + label_of(target);
    text += from ? "（" + *from + "以降）" : "（今後）";
    out["valid"] = problems.empty();
    out["problems"] = problems;
    out["rule"] = rec;
    out["explanation"] = text;
    out["needs_category"] = needs;
    // the preview is what apply-to-past will do (pass15c): with the call's include_user, else the book's default
    const bool inc = include_user_of(in, rule_include_user());
    OJ all = OJ::array(), wc = OJ::array(), ws = would_skip_doc({}, 0);
    std::map<std::string, int64_t> skipped;
    if (problems.empty()) {
        J rj = to_j(rec);
        if (needs.is_null()) preview_lists(b, rj, inc, all, wc, ws, skipped);
        else {  // the category does not exist yet: compute as if it did
            Book b2 = b;
            b2.parent[target] = needs["parent"].is_null() ? std::nullopt : std::optional<std::string>(needs["parent"].get<std::string>());
            b2.categories.emplace_back(target, needs["label"].get<std::string>());
            preview_lists(b2, rj, inc, all, wc, ws, skipped);
        }
    }
    out["would_change"] = wc;
    out["would_skip"] = ws;
    out["would_skip_purchases"] = problems.empty() ? last_ws_purchases_ : would_skip_purchases_doc({}, {}, 0);
    out["split_purchases"] = out["would_skip_purchases"]["split_receipts"];  // alias of would_skip_purchases.split_receipts
    return out;
}

// "This item -> that category next time" from the review screen: an item_word rule built from the item's
// printed label. The word is the label (NFKC) without trailing size / count / price tokens ("1L", "3P", "x2",
// "120g", "¥198"): those change between purchases while the name stays. Then propose_rule (same record,
// checks, explanation and would_change); the app confirms with the existing category/rule event.
static std::string item_word_of(const std::string& label) {
    std::string s = sheet::norm_label(label);
    std::vector<std::string> tok;
    size_t i = 0;
    while (i < s.size()) {
        size_t j = s.find(' ', i);
        if (j == std::string::npos) j = s.size();
        if (j > i) tok.push_back(s.substr(i, j - i));
        i = j + 1;
    }
    static const char* kUnits[] = {"P", "p", "L", "l", "ml", "g", "kg", "個", "本", "枚", "袋", "入", "点", "コ", "ケ", "パック"};
    auto droppable = [](const std::string& t) {
        if (t.find_first_of("0123456789") != std::string::npos) return true;  // 1L, 3P, x2, 198円, ¥198
        for (const char* u : kUnits)
            if (t == u) return true;
        return t == "x" || t == "X" || t == "*" || t == "\xC3\x97";
    };
    while (tok.size() > 1 && droppable(tok.back())) tok.pop_back();
    std::string w;
    for (size_t k = 0; k < tok.size(); ++k) w += (k ? " " : "") + tok[k];
    return w.empty() ? s : w;
}

OJ Ledger::propose_item_rule(const J& in) {
    const std::string label = req_str(in, "item_label");
    J args = J::object();
    args["op"] = "add";
    args["item_word"] = item_word_of(label);
    args["category"] = req_str(in, "category");
    if (in.contains("shop") && !in["shop"].is_null()) args["shop"] = req_str(in, "shop");  // only at this shop
    if (in.contains("explanation")) args["explanation"] = in["explanation"];
    J call = J::object();
    call["args"] = args;
    call["origin"] = opt_str(in, "origin", "review");
    if (in.contains("created")) call["created"] = in["created"];
    if (in.contains("rule_id")) call["rule_id"] = in["rule_id"];
    OJ out = propose_rule(call);
    out["item_label"] = label;
    out["item_word"] = args["item_word"].get<std::string>();
    return out;
}

}  // namespace chobo::store
