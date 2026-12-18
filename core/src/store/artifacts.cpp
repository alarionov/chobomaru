// Artifacts, items and adjustments (schema v6, step 1). The ledger rows (log_row) stay as they are; each purchase
// also has an artifact (the photo, screenshot, entry, import line or fixed month it came from) with its items, and
// the rows are a materialised view of the artifact: per category, derive(A) == the sum of its live / held rows.
// docs/store-and-periods.md "Artifacts and items (schema v6, step 1)". Reference: jev/chobo_jev/sim/household_ledger.py
// (artifacts in replay); differential test bindings/python/tests/test_household_diff.py.
#include <cstdlib>
#include <algorithm>
#include <map>
#include <set>

#include "chobo.h"
#include "sqlite3.h"
#include "store/allocate.h"
#include "store/args.h"
#include "store/item_suspects.h"
#include "store/ledger.h"
#include "store/schema.h"
#include "store/text.h"

namespace chobo::store {
using namespace args;

namespace {

struct ItemRec {
    int64_t idx = 0;
    std::string name;
    int64_t amount = 0;
    std::optional<int64_t> qty, tax_rate;
    std::string category, origin;
    std::optional<std::string> removed, price_lines, name_lines;
};
struct AdjRec {
    int64_t idx = 0;
    std::string label;
    int64_t amount = 0;
    std::optional<int64_t> tax_rate, item_idx;
    std::optional<std::string> category;
    std::string kind;
};
struct Art {
    std::string id, main_category;
    std::optional<int64_t> printed_total, tax_8, tax_10;
    std::vector<ItemRec> items;
    std::vector<AdjRec> adjs;
};
using Parts = std::vector<std::pair<std::string, int64_t>>;  // category -> amount, in order

const std::set<std::string> kKinds = {"receipt_photo", "screenshot", "manual", "import", "fixed"};
const std::set<std::string> kOrigins = {"rule", "app", "user", "import", "fixed", "migrated"};

std::string kind_of_source(const std::string& src) {
    if (src == "receipt") return "receipt_photo";
    if (src == "screenshot" || src == "manual" || src == "import" || src == "fixed") return src;
    return "manual";
}
std::string origin_of_kind(const std::string& kind) {
    if (kind == "manual") return "user";
    if (kind == "import" || kind == "fixed") return kind;
    return "app";  // receipt / screenshot: enrich_receipt sets rule or app
}

std::optional<Art> load(Db& db, const std::string& id) {
    Art a;
    {
        Stmt s(db, "SELECT main_category, printed_total, tax_8, tax_10 FROM artifact WHERE id=?");
        s.args(id);
        if (!s.step()) return std::nullopt;
        a.id = id, a.main_category = s.text(0), a.printed_total = s.opt_i64(1), a.tax_8 = s.opt_i64(2), a.tax_10 = s.opt_i64(3);
    }
    {
        Stmt s(db, "SELECT idx, name, amount, qty, tax_rate, category, origin, removed, price_lines, name_lines FROM item "
                   "WHERE artifact_id=? ORDER BY idx");
        s.args(id);
        while (s.step())
            a.items.push_back(ItemRec{s.i64(0), s.text(1), s.i64(2), s.opt_i64(3), s.opt_i64(4), s.text(5), s.text(6),
                                      s.opt_text(7), s.opt_text(8), s.opt_text(9)});
    }
    {
        Stmt s(db, "SELECT idx, label, amount, tax_rate, item_idx, category, kind FROM adjustment WHERE artifact_id=? ORDER BY idx");
        s.args(id);
        while (s.step()) a.adjs.push_back(AdjRec{s.i64(0), s.text(1), s.i64(2), s.opt_i64(3), s.opt_i64(4), s.opt_text(5), s.text(6)});
    }
    return a;
}

void insert_item(Db& db, const std::string& id, const ItemRec& it) {
    Stmt(db, "INSERT INTO item(artifact_id,idx,name,amount,qty,tax_rate,category,origin,removed,price_lines,name_lines) "
             "VALUES(?,?,?,?,?,?,?,?,?,?,?)")
        .args(id, it.idx, it.name, it.amount, it.qty, it.tax_rate, it.category, it.origin, it.removed, it.price_lines, it.name_lines)
        .run();
}
void insert_adj(Db& db, const std::string& id, const AdjRec& a) {
    Stmt(db, "INSERT INTO adjustment(artifact_id,idx,label,amount,tax_rate,item_idx,category,kind) VALUES(?,?,?,?,?,?,?,?)")
        .args(id, a.idx, a.label, a.amount, a.tax_rate, a.item_idx, a.category, a.kind)
        .run();
}

void add_to(Parts& p, const std::string& c, int64_t v) {
    for (auto& x : p)
        if (x.first == c) {
            x.second += v;
            return;
        }
    p.emplace_back(c, v);
}
int64_t amount_in(const Parts& p, const std::string& c) {
    for (const auto& x : p)
        if (x.first == c) return x.second;
    return 0;
}
bool has(const Parts& p, const std::string& c) {
    return std::any_of(p.begin(), p.end(), [&](const auto& x) { return x.first == c; });
}
Parts nonzero(Parts p) {
    p.erase(std::remove_if(p.begin(), p.end(), [](const auto& x) { return x.second == 0; }), p.end());
    return p;
}
bool same(const Parts& a, const Parts& b) {
    if (a.size() != b.size()) return false;
    return std::all_of(a.begin(), a.end(), [&](const auto& x) { return has(b, x.first) && amount_in(b, x.first) == x.second; });
}

// derive(A): the per-category parts of the artifact. No counted items (none, or all removed): one part, the printed
// total, in the main category. Otherwise allocate_receipt(printed total, main category, the counted items with their
// categories, the receipt adjustments, the printed taxes): its parts; items in one category give one part, the printed
// total. When the allocation refuses (a negative item, a discount larger than its item, ...) the fallback: each
// category's item sum, the rest to the main category (one category: the printed total). Then the row_edit
// adjustments are added. Zero parts are dropped.
// The remainder: what the items do not explain (printed total - explained; the allocation's `unallocated`, in the
// fallback printed total - the items' sum), and the category it went to. It is stored as the artifact's `unallocated`
// adjustment (sync_unallocated); derive never adds that adjustment, it is already in the parts.
struct Derived {
    Parts parts;
    const char* mode = nullptr;  // "rule" | "fallback" | nullptr (no counted items)
    std::string un_cat;
    int64_t un_amount = 0;
};
Derived derive_full(const Art& a, bool row_edits) {
    std::vector<const ItemRec*> counted;
    for (const auto& it : a.items)
        if (!it.removed) counted.push_back(&it);
    std::vector<std::string> cats;
    for (const auto* it : counted)
        if (std::find(cats.begin(), cats.end(), it->category) == cats.end()) cats.push_back(it->category);
    const int64_t total = a.printed_total.value_or(0);
    Derived out;
    bool simple = cats.size() == 1 && total >= 0 && a.tax_8.value_or(0) == 0 && a.tax_10.value_or(0) == 0 &&
                  std::none_of(a.adjs.begin(), a.adjs.end(), [](const AdjRec& x) { return x.kind == "receipt"; });
    int64_t item_sum = 0;
    for (const auto* it : counted) simple = simple && it->amount >= 0, item_sum += it->amount;
    if (cats.empty()) {
        out.parts.emplace_back(a.main_category, total);
    } else if (simple) {
        // one category, no discounts, no printed taxes, no negative item: what allocate_receipt gives (inclusive, the
        // items' sum explained, the rest unallocated) without building its input (the common case; the migration)
        out.mode = "rule";
        out.un_amount = total - item_sum;
        out.parts.emplace_back(cats[0], total);
        out.un_cat = cats[0];
    } else {
        try {
            J items = J::array(), ic = J::array(), adjs = J::array();
            std::map<int64_t, int64_t> pos;  // item idx -> position among the counted items
            for (size_t k = 0; k < counted.size(); ++k) {
                items.push_back(J{{"amount", counted[k]->amount}, {"tax_rate", counted[k]->tax_rate ? J(*counted[k]->tax_rate) : J(nullptr)}});
                ic.push_back(J{{"index", int64_t(k)}, {"category", counted[k]->category}});
                pos[counted[k]->idx] = int64_t(k);
            }
            for (const auto& x : a.adjs) {
                if (x.kind != "receipt") continue;
                J j{{"amount", x.amount}, {"tax_rate", x.tax_rate ? J(*x.tax_rate) : J(nullptr)}};
                if (x.item_idx) {
                    auto p = pos.find(*x.item_idx);
                    if (p == pos.end()) continue;  // the discount of a removed item
                    j["item"] = p->second;
                }
                adjs.push_back(j);
            }
            J facts{{"items", items}, {"adjustments", adjs}};
            if (a.tax_8) facts["tax_8"] = *a.tax_8;
            if (a.tax_10) facts["tax_10"] = *a.tax_10;
            Allocation al = allocate_receipt(total, a.main_category, facts, ic);
            out.mode = "rule";
            out.un_amount = al.unallocated;
            if (cats.size() == 1) {
                out.parts.emplace_back(cats[0], total);
                out.un_cat = cats[0];
            } else {
                for (const auto& p : al.parts) out.parts.emplace_back(p.category, p.amount);
                out.un_cat = al.main_category;
            }
        } catch (const StoreError&) {
            out.parts.clear();
            out.mode = "fallback";
            int64_t sum = 0;
            for (const auto* it : counted) add_to(out.parts, it->category, it->amount), sum += it->amount;
            out.un_amount = total - sum;
            if (cats.size() == 1) {
                out.parts = Parts{{cats[0], total}};
                out.un_cat = cats[0];
            } else {
                add_to(out.parts, a.main_category, total - sum);
                out.un_cat = a.main_category;
            }
        }
    }
    if (row_edits)
        for (const auto& x : a.adjs)
            if (x.kind == "row_edit" && x.category) add_to(out.parts, *x.category, x.amount);
    out.parts = nonzero(out.parts);
    return out;
}
Parts derive(const Art& a, bool row_edits) { return derive_full(a, row_edits).parts; }

// the next index for a row_edit adjustment: after every other adjustment (receipt, unallocated)
int64_t next_idx(const std::vector<AdjRec>& adjs) {
    int64_t n = 0;
    for (const auto& x : adjs)
        if (x.kind != "row_edit") n = std::max(n, x.idx + 1);
    return n;
}

// Keeps the artifact's `unallocated` adjustment equal to derive's remainder: present when it is not 0, updated in
// place, else inserted after every other adjustment. Returns whether it wrote.
bool sync_unallocated(Db& db, const Art& a, bool enabled) {
    if (!enabled) return false;
    const Derived d = derive_full(a, false);
    const AdjRec* have = nullptr;
    for (const auto& x : a.adjs)
        if (x.kind == "unallocated") have = &x;
    if (!d.mode || d.un_amount == 0) {
        if (!have) return false;
        Stmt(db, "DELETE FROM adjustment WHERE artifact_id=? AND idx=?").args(a.id, have->idx).run();
        return true;
    }
    if (have) {
        if (have->amount == d.un_amount && have->category == d.un_cat) return false;
        Stmt(db, "UPDATE adjustment SET amount=?, category=? WHERE artifact_id=? AND idx=?").args(d.un_amount, d.un_cat, a.id, have->idx).run();
        return true;
    }
    int64_t idx = 0;
    for (const auto& x : a.adjs) idx = std::max(idx, x.idx + 1);
    AdjRec x;
    x.idx = idx;
    x.label = "unallocated";
    x.amount = d.un_amount;
    x.category = d.un_cat;
    x.kind = "unallocated";
    insert_adj(db, a.id, x);
    return true;
}

OJ col(const Stmt& s, int i) {  // a column as JSON by its stored type
    switch (s.type(i)) {
        case SQLITE_NULL: return nullptr;
        case SQLITE_INTEGER: return s.i64(i);
        case SQLITE_FLOAT: return s.f64(i);
        default: return s.text(i);
    }
}
OJ json_col(const Stmt& s, int i) {  // a JSON text column, parsed (null stays null)
    if (s.null(i)) return nullptr;
    OJ v = OJ::parse(s.text(i), nullptr, false);
    return v.is_discarded() ? OJ(nullptr) : v;
}
OJ to_oj(const J& j) { return OJ::parse(j.dump()); }
// a line {text, box?, poly?, row?, score?} in that key order (JSON from the C ABI arrives with sorted keys)
OJ ordered_line(const J& l) {
    if (l.is_string()) return OJ{{"text", l.get<std::string>()}};
    OJ o = OJ::object();
    for (const char* k : {"text", "box", "poly", "row", "score"})
        if (l.contains(k)) o[k] = to_oj(l[k]);
    return o;
}
OJ ordered_sources(const J& s) {
    OJ o = OJ::object();
    for (const char* k : {"total", "shop", "date"})
        if (s.contains(k)) o[k] = to_oj(s[k]);
    for (auto it = s.begin(); it != s.end(); ++it)
        if (!o.contains(it.key())) o[it.key()] = to_oj(it.value());
    return o;
}
OJ parts_doc(const Parts& p) {
    OJ out = OJ::array();
    for (const auto& [c, v] : p) out.push_back(OJ{{"category", c}, {"amount", v}});
    return out;
}
std::optional<int64_t> int_or_null(const J& o, const char* k) {
    auto it = o.find(k);
    if (it == o.end() || !it->is_number_integer()) return std::nullopt;
    if (it->is_number_unsigned() && it->get<uint64_t>() > uint64_t(INT64_MAX)) return std::nullopt;
    return it->get<int64_t>();
}
std::optional<int64_t> rate_or_null(const J& o, const char* k) {
    auto r = int_or_null(o, k);
    return r && (*r == 8 || *r == 10) ? r : std::nullopt;
}
std::optional<std::string> str_or_null(const J& o, const char* k) {
    auto it = o.find(k);
    if (it == o.end() || !it->is_string()) return std::nullopt;
    return it->get<std::string>();
}

}  // namespace

// ---------------------------------------------------------------- touched artifacts (one reconcile per transaction)

void Ledger::artifacts_ready() {
    db_.exec("CREATE TEMP TABLE IF NOT EXISTS touched_artifact(id TEXT PRIMARY KEY)");
    drop_artifact_triggers();
    db_.exec("CREATE TEMP TRIGGER touch_art_i AFTER INSERT ON log_row WHEN new.artifact_id IS NOT NULL BEGIN "
             "INSERT OR IGNORE INTO touched_artifact(id) VALUES(new.artifact_id); END;");
    db_.exec("CREATE TEMP TRIGGER touch_art_u AFTER UPDATE ON log_row BEGIN "
             "INSERT OR IGNORE INTO touched_artifact(id) SELECT new.artifact_id WHERE new.artifact_id IS NOT NULL; "
             "INSERT OR IGNORE INTO touched_artifact(id) SELECT old.artifact_id WHERE old.artifact_id IS NOT NULL; END;");
    db_.exec("CREATE TEMP TRIGGER touch_art_d AFTER DELETE ON log_row WHEN old.artifact_id IS NOT NULL BEGIN "
             "INSERT OR IGNORE INTO touched_artifact(id) VALUES(old.artifact_id); END;");
    db_.exec("DELETE FROM temp.touched_artifact");
    art_ = true;
}

void Ledger::drop_artifact_triggers() {
    art_ = false;
    db_.exec("DROP TRIGGER IF EXISTS temp.touch_art_i; DROP TRIGGER IF EXISTS temp.touch_art_u; "
             "DROP TRIGGER IF EXISTS temp.touch_art_d;");
}

void Ledger::reconcile_touched() {
    if (!art_) return;
    std::vector<std::string> ids;
    {
        Stmt s(db_, "SELECT id FROM temp.touched_artifact ORDER BY rowid");
        while (s.step()) ids.push_back(s.text(0));
    }
    if (ids.empty()) return;
    db_.exec("DELETE FROM temp.touched_artifact");
    const Book b = book();
    for (const auto& id : ids) reconcile(b, id);
}

// ---------------------------------------------------------------- building

void Ledger::create_artifact(const std::string& key, const std::string& kind, const std::string& received,
                             const std::vector<Row>& rows) {
    {
        // an artifact whose rows an undo across the v6 migration removed: replaced (journaled: undo brings it back)
        Stmt s(db_, "SELECT 1 FROM artifact WHERE id=?");
        s.args(key);
        if (s.step()) {
            Stmt q(db_, "SELECT 1 FROM log_row WHERE artifact_id=?");
            q.args(key);
            if (q.step()) fail_code(CHOBO_ERR_INTERNAL, "conflict", "artifact " + key + " exists");
            Stmt(db_, "DELETE FROM item WHERE artifact_id=?").args(key).run();
            Stmt(db_, "DELETE FROM adjustment WHERE artifact_id=?").args(key).run();
            Stmt(db_, "DELETE FROM artifact WHERE id=?").args(key).run();
        }
    }
    i128 total = 0;
    for (const auto& r : rows) total += r.amount_minor;
    const Row& r0 = rows.at(0);
    Stmt(db_, "INSERT INTO artifact(id,kind,file_sha256,added_at,purchase_date,shop,currency,printed_total,main_category,itemised) "
              "VALUES(?,?,?,?,?,?,?,?,?,?)")
        .args(key, kind, r0.file_sha256.empty() ? std::optional<std::string>() : std::optional<std::string>(r0.file_sha256), received,
              r0.date, r0.store, r0.currency, checked(total, "printed total"), r0.category, int64_t(kind == "manual"))
        .run();
    const std::string origin = origin_of_kind(kind);
    for (size_t k = 0; k < rows.size(); ++k) {
        ItemRec it;
        it.idx = int64_t(k);
        it.name = rows[k].note.empty() ? rows[k].store : rows[k].note;
        it.amount = rows[k].amount_minor;
        it.category = rows[k].category;
        it.origin = origin;
        insert_item(db_, key, it);
    }
}

// A receipt's artifact gets its lines, image facts and, when the app sent them, its items: receipt.classify.items
// (categories from item_categories, else the row's), the receipt's adjustments and printed taxes.
void Ledger::enrich_receipt(const Book& b, const std::string& key, const J& ev, bool one_category, const std::string& own,
                            const OJ& cls) {
    const J& rc = ev.at("receipt");
    OJ lines = OJ::array();
    if (rc.contains("lines") && rc["lines"].is_array() && !rc["lines"].empty()) {
        for (const J& l : rc["lines"]) {
            if (!l.is_string() && (!l.is_object() || !l.contains("text") || !l["text"].is_string()))
                invalid("receipt.lines entries must be objects {text, box?, poly?, row?, score?}");
            lines.push_back(ordered_line(l));
        }
    } else {
        for (const J& l : opt_arr(rc, "ocr_lines"))
            if (l.is_string()) lines.push_back(ordered_line(l));
    }
    std::string image = "unknown";
    std::optional<int64_t> w, h;
    J orient;
    if (rc.contains("image") && !rc["image"].is_null()) {
        const J& im = rc["image"];
        if (!im.is_object()) invalid("receipt.image must be an object {w, h, orientation, present}");
        if (im.contains("present") && im["present"].is_boolean()) image = im["present"].get<bool>() ? "present" : "absent";
        w = int_or_null(im, "w"), h = int_or_null(im, "h");
        // degrees clockwise the stored photo must turn to match the lines' coordinates: 0 (the normal case), 90, 180, 270
        if (im.contains("orientation") && !im["orientation"].is_null()) {
            auto o = int_or_null(im, "orientation");
            if (!o || (*o != 0 && *o != 90 && *o != 180 && *o != 270)) invalid("receipt.image.orientation must be 0, 90, 180 or 270");
            orient = *o;
        }
    }
    {
        Stmt s(db_, "UPDATE artifact SET lines=?, image=?, image_w=?, image_h=?, orientation=?, time=?, scan_date=? WHERE id=?");
        s.bind(1, py_dumps(lines)).bind(2, image).bind(3, w).bind(4, h);
        if (orient.is_number_integer()) s.bind(5, orient.get<int64_t>());
        else if (orient.is_string()) s.bind(5, orient.get<std::string>());
        else s.bind(5, nullptr);
        std::vector<std::string> texts;  // the time of purchase: read by the core from the lines (the app sends none)
        for (const auto& l : lines) texts.push_back(l["text"].get<std::string>());
        s.bind(6, receipt_time(texts)).bind(7, str_or_null(rc, "scan_date")).bind(8, key);
        s.run();
    }
    const std::string label = cls.is_object() && cls.contains("label") && cls["label"].is_string() ? cls["label"].get<std::string>() : "";
    // the classifier's label decided it: "rule"; the classifier asked ("ask") and the user answered with the row's
    // category: "user" (pass15d); otherwise the app's choice
    auto auto_origin = [&](const std::string& c) { return !label.empty() && label == c ? "rule" : label == "ask" ? "user" : "app"; };
    const J facts = rc.contains("classify") && rc["classify"].is_object() ? rc["classify"] : J();
    const bool split = ev.contains("item_categories") && !ev["item_categories"].is_null();
    bool usable = facts.is_object() && facts.contains("items") && facts["items"].is_array() && !facts["items"].empty();
    if (usable)
        for (const J& it : facts["items"])
            if (!it.is_object() || !int_or_null(it, "amount")) usable = false;
    if (usable && (split || one_category)) {
        std::map<int64_t, std::string> ic;
        if (split)
            for (const J& x : ev["item_categories"])
                if (x.is_object() && int_or_null(x, "index") && x.contains("category") && x["category"].is_string())
                    ic[*int_or_null(x, "index")] = b.resolve(x["category"].get<std::string>());
        Stmt(db_, "DELETE FROM item WHERE artifact_id=?").args(key).run();
        const J& its = facts["items"];
        for (size_t k = 0; k < its.size(); ++k) {
            ItemRec it;
            it.idx = int64_t(k);
            it.name = str_or_null(its[k], "name").value_or("");
            it.amount = *int_or_null(its[k], "amount");
            it.qty = int_or_null(its[k], "qty");
            it.tax_rate = rate_or_null(its[k], "tax_rate");
            auto c = ic.find(int64_t(k));
            it.category = c != ic.end() ? c->second : own;
            it.origin = c != ic.end() ? "user" : auto_origin(it.category);
            insert_item(db_, key, it);
        }
        int64_t k = 0;
        for (const J& a : facts.contains("adjustments") && facts["adjustments"].is_array() ? facts["adjustments"] : J::array()) {
            if (!a.is_object() || !int_or_null(a, "amount")) continue;
            AdjRec x;
            x.idx = k++;
            x.label = str_or_null(a, "label").value_or("");
            x.amount = *int_or_null(a, "amount");
            x.tax_rate = rate_or_null(a, "tax_rate");
            x.item_idx = int_or_null(a, "item");
            x.kind = "receipt";
            insert_adj(db_, key, x);
        }
        Stmt(db_, "UPDATE artifact SET itemised=1, main_category=?, tax_8=?, tax_10=? WHERE id=?")
            .args(own, int_or_null(facts, "tax_8"), int_or_null(facts, "tax_10"), key)
            .run();
    } else {
        Stmt s(db_, "SELECT idx, category FROM item WHERE artifact_id=? ORDER BY idx");
        s.args(key);
        std::vector<std::pair<int64_t, std::string>> v;
        while (s.step()) v.emplace_back(s.i64(0), s.text(1));
        for (const auto& [i, c] : v)
            if (const std::string o = auto_origin(c); o != "app")  // rule, or user (an answered "ask")
                Stmt(db_, "UPDATE item SET origin=? WHERE artifact_id=? AND idx=?").args(o, key, i).run();
    }
    if (auto t = facts.is_object() ? int_or_null(facts, "total") : std::nullopt)  // what was printed (rows may differ: row_edit)
        Stmt(db_, "UPDATE artifact SET printed_total=? WHERE id=? AND currency='JPY'").args(*t, key).run();
    fill_sources(key);
}

// The line sources of an artifact: each item's price_lines / name_lines (item_suspects) and artifact.sources. write:
// store them; else only return them (an artifact viewed before the op fill_sources reached it).
OJ Ledger::fill_sources(const std::string& id, bool write) {
    J lines;
    std::optional<int64_t> total;
    std::string shop, date;
    {
        Stmt s(db_, "SELECT lines, printed_total, shop, purchase_date FROM artifact WHERE id=?");
        s.args(id);
        if (!s.step()) return nullptr;
        lines = J::parse(s.text(0), nullptr, false);
        total = s.opt_i64(1), shop = s.text(2), date = s.text(3);
    }
    if (!lines.is_array() || lines.empty()) return nullptr;
    std::vector<int64_t> idx;
    J items = J::array();
    {
        Stmt s(db_, "SELECT idx, name, amount, tax_rate FROM item WHERE artifact_id=? ORDER BY idx");
        s.args(id);
        while (s.step()) {
            idx.push_back(s.i64(0));
            items.push_back(J{{"name", s.text(1)}, {"amount", s.i64(2)}, {"tax_rate", s.null(3) ? J(nullptr) : J(s.i64(3))}});
        }
    }
    OJ r;
    try {
        r = item_suspects(J{{"items", items}}, lines, J());
    } catch (const std::exception&) {
        r = nullptr;
    }
    OJ out{{"items", OJ::array()}, {"sources", nullptr}};
    for (size_t k = 0; k < idx.size(); ++k) {
        std::optional<std::string> pl, nl;
        if (r.is_object() && r["items"].size() > k) {
            const OJ& src = r["items"][k]["source"];
            if (!src["amount"].is_null()) pl = src["amount"].dump();
            if (!src["name"].is_null()) nl = src["name"].dump();
        }
        out["items"].push_back(OJ{{"price_lines", pl ? OJ::parse(*pl) : OJ(nullptr)}, {"name_lines", nl ? OJ::parse(*nl) : OJ(nullptr)}});
        if (write)
            Stmt(db_, "UPDATE item SET price_lines=?, name_lines=? WHERE artifact_id=? AND idx=? AND "
                      "(price_lines IS NOT ? OR name_lines IS NOT ?)")
                .args(pl, nl, id, idx[k], pl, nl)
                .run();
    }
    out["sources"] = artifact_sources(lines, total, shop, date);
    if (write) {
        const std::string src = py_dumps(out["sources"]);
        Stmt(db_, "UPDATE artifact SET sources=? WHERE id=? AND sources IS NOT ?").args(src, id, src).run();
    }
    return out;
}

// ---------------------------------------------------------------- consistency

// Makes derive(A) equal the artifact's live / held rows, per category. Writes nothing when they are equal already.
// 1. items (and row_edit adjustments, main category) in a deleted category take its reassignment target;
// 2. one category gone and one new one with the same amount: the items move (origin user);
// 3. otherwise the row_edit adjustments are rewritten: rows - derive-without-them, per category.
// Then an artifact with exactly one live row takes that row's date and store.
void Ledger::reconcile(const Book& b, const std::string& id) {
    auto a = load(db_, id);
    if (!a) return;
    struct R {
        std::string category, date, store, state;
        int64_t amount;
    };
    std::vector<R> rows;
    {
        Stmt s(db_, "SELECT category, amount_minor, date, store, state FROM log_row WHERE artifact_id=? AND state IN ('live','held') "
                    "ORDER BY ord");
        s.args(id);
        while (s.step()) rows.push_back(R{s.text(0), s.text(2), s.text(3), s.text(4), s.i64(1)});
    }
    if (rows.empty()) {
        // no rows at all: an undo across the v6 migration removed the purchase (undo journals none of this)
        Stmt q(db_, "SELECT 1 FROM log_row WHERE artifact_id=?");
        q.args(id);
        if (!q.step()) {
            Stmt(db_, "DELETE FROM item WHERE artifact_id=?").args(id).run();
            Stmt(db_, "DELETE FROM adjustment WHERE artifact_id=?").args(id).run();
            Stmt(db_, "DELETE FROM artifact WHERE id=?").args(id).run();
        }
        return;  // deleted or discarded: nothing to keep equal
    }
    for (auto& it : a->items) {
        const std::string c = b.resolve(it.category);
        if (c == it.category) continue;
        Stmt(db_, "UPDATE item SET category=? WHERE artifact_id=? AND idx=?").args(c, id, it.idx).run();
        it.category = c;
    }
    for (auto& x : a->adjs) {
        if (!x.category || b.resolve(*x.category) == *x.category) continue;
        x.category = b.resolve(*x.category);
        Stmt(db_, "UPDATE adjustment SET category=? WHERE artifact_id=? AND idx=?").args(*x.category, id, x.idx).run();
    }
    if (b.resolve(a->main_category) != a->main_category) {
        a->main_category = b.resolve(a->main_category);
        Stmt(db_, "UPDATE artifact SET main_category=? WHERE id=?").args(a->main_category, id).run();
    }
    if (sync_unallocated(db_, *a, unalloc_)) a = load(db_, id);
    Parts have;
    for (const auto& r : rows) add_to(have, r.category, r.amount);
    have = nonzero(have);
    Parts d = derive(*a, true);
    if (!same(have, d)) {
        std::vector<std::string> gone, came;
        for (const auto& x : d)
            if (!has(have, x.first)) gone.push_back(x.first);
        for (const auto& x : have)
            if (!has(d, x.first)) came.push_back(x.first);
        bool done = false;
        if (gone.size() == 1 && came.size() == 1 && amount_in(d, gone[0]) == amount_in(have, came[0])) {
            const std::string& from = gone[0];
            const std::string& to = came[0];
            Stmt(db_, "UPDATE item SET category=?, origin='user' WHERE artifact_id=? AND category=?").args(to, id, from).run();
            Stmt(db_, "UPDATE adjustment SET category=? WHERE artifact_id=? AND kind='row_edit' AND category=?").args(to, id, from).run();
            for (auto& it : a->items)
                if (it.category == from) it.category = to, it.origin = "user";
            for (auto& x : a->adjs)
                if (x.kind == "row_edit" && x.category == from) x.category = to;
            if (a->main_category == from) {
                a->main_category = to;
                Stmt(db_, "UPDATE artifact SET main_category=? WHERE id=?").args(to, id).run();
            }
            d = derive(*a, true);
            done = same(have, d);
        }
        if (!done) {
            const Parts d0 = derive(*a, false);
            Parts want;
            for (const auto& x : d0) want.emplace_back(x.first, 0);
            for (const auto& x : have)
                if (!has(want, x.first)) want.emplace_back(x.first, 0);
            for (auto& x : want) x.second = amount_in(have, x.first) - amount_in(d0, x.first);
            want = nonzero(want);
            Stmt(db_, "DELETE FROM adjustment WHERE artifact_id=? AND kind='row_edit'").args(id).run();
            int64_t next = next_idx(a->adjs);
            for (const auto& [c, v] : want) {
                AdjRec x;
                x.idx = next++;
                x.label = "row_edit";
                x.amount = v;
                x.category = c;
                x.kind = "row_edit";
                insert_adj(db_, id, x);
            }
        }
    }
    if (unalloc_)
        if (auto now = load(db_, id)) sync_unallocated(db_, *now, unalloc_);  // a category moved by step 2 takes its remainder along
    const R* live = nullptr;
    int n_live = 0;
    for (const auto& r : rows)
        if (r.state == "live") ++n_live, live = &r;
    if (n_live == 1)
        Stmt(db_, "UPDATE artifact SET purchase_date=?, shop=? WHERE id=? AND (purchase_date<>? OR shop<>?)")
            .args(live->date, live->store, id, live->date, live->store)
            .run();
}

// ---------------------------------------------------------------- migration v5 -> v6

// The origin of a migrated item from what the book's history shows (review 2026-12-13), as the native path would have
// set it: a manual entry is the user's; an import line "import", a fixed cost "fixed"; a receipt row whose category is
// where an applied apply-to-past moved it "rule"; a receipt row with evidence of an edit (the undo journal's oldest
// recorded category differs, or an update_row event of the row) "user"; a row with no evidence either way (no whole
// journal history and edits not attributable) "migrated" (protected);
// an unedited receipt row "rule" when its category is its stored arrival classification's label, else "user" for a
// split part after the first (an item category the user gave), else "app".
std::string Ledger::history_origin(const std::string& intake_key, const std::string& source, const std::string& kind,
                                   const std::string& category, const std::vector<std::string>& row_ids) {
    if (source == "manual") return "user";
    const bool imported = kind == "import" || source == "import", fixed = kind == "fixed" || source == "fixed";
    if (!rule_moves_) {  // the rows applied apply-to-past events moved, and where to (the latest one wins)
        rule_moves_.emplace();
        if (scalar_i64(db_, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='book_event'")) {
            Stmt s(db_, "SELECT result FROM book_event WHERE op='apply_to_past' ORDER BY seq");
            while (s.step()) {
                J r = J::parse(s.text(0), nullptr, false);
                if (!r.is_object() || r.value("outcome", std::string()) != "applied" || !r.contains("would_change")) continue;
                for (const J& x : r["would_change"])
                    if (x.is_object() && x.contains("row_id") && x.contains("to") && x["row_id"].is_string() && x["to"].is_string())
                        (*rule_moves_)[x["row_id"].get<std::string>()] = x["to"].get<std::string>();
            }
        }
    }
    for (const auto& r : row_ids)
        if (auto m = rule_moves_->find(r); m != rule_moves_->end() && m->second == category) return "rule";
    // Evidence, in order (pass15b review): the undo journal, then the book's events. The journal records each row's
    // insertion ("DELETE FROM log_row WHERE rowid=N", its undo) and every update's old values; a row whose insertion
    // is in it has its whole history there. An update_row is also a book event ("edit-<row id>-<n>" when the caller
    // gave no event id).
    if (!arrival_cat_) {
        arrival_cat_.emplace(), journal_rows_.emplace(), edit_events_.emplace();
        edits_attributable_ = true;
        Stmt s(db_, "SELECT sql FROM undo_log WHERE sql LIKE 'UPDATE log_row SET %' OR sql LIKE 'DELETE FROM log_row WHERE rowid=%' ORDER BY seq");
        while (s.step()) {
            const std::string q = s.text(0);
            const auto w = q.rfind("WHERE rowid=");
            if (w == std::string::npos) continue;
            const int64_t rowid = std::strtoll(q.c_str() + w + 12, nullptr, 10);
            if (q.rfind("DELETE", 0) == 0) {
                journal_rows_->insert(rowid);
                continue;
            }
            const auto c = q.find("\"category\"='");
            if (c == std::string::npos || arrival_cat_->count(rowid)) continue;
            std::string v;
            for (size_t i = c + 12; i < q.size(); ++i) {  // an SQL string literal: '' is a quote
                if (q[i] == '\'') {
                    if (i + 1 < q.size() && q[i + 1] == '\'') {
                        v += '\'', ++i;
                        continue;
                    }
                    break;
                }
                v += q[i];
            }
            (*arrival_cat_)[rowid] = v;
        }
        if (scalar_i64(db_, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='book_event'")) {
            Stmt e(db_, "SELECT event_id FROM book_event WHERE op='update_row'");
            while (e.step()) {
                const std::string id = e.text(0);
                const auto dash = id.rfind('-');
                if (id.rfind("edit-", 0) == 0 && dash != std::string::npos && dash > 5) edit_events_->insert(id.substr(5, dash - 5));
                else edits_attributable_ = false;  // an edit under the caller's own event id: its row is unknown
            }
        } else {
            edits_attributable_ = false;  // before schema 4 edits were not events
        }
    }
    bool edited = false, known_unedited = true;
    for (const auto& r : row_ids) {
        Stmt e(db_, "SELECT rowid, category FROM log_row WHERE row_id=?");
        e.args(r);
        if (!e.step()) continue;
        const int64_t rowid = e.i64(0);
        auto a = arrival_cat_->find(rowid);
        if (a != arrival_cat_->end() && a->second != e.text(1)) edited = true;  // the journal shows another category
        if (edit_events_->count(r)) edited = true;                                // an update_row of this row
        const bool journal_whole = journal_rows_->count(rowid) > 0;
        // without the journal's whole history: unedited only when every edit is an attributable event and the row is
        // not a split_row part (split_row is no event)
        bool split_row_part = false;  // split_row names its parts <row id>-s<n>
        if (const auto k = r.rfind("-s"); k != std::string::npos && k + 2 < r.size())
            split_row_part = std::all_of(r.begin() + long(k + 2), r.end(), [](char ch) { return ch >= '0' && ch <= '9'; });
        if (!journal_whole && !(edits_attributable_ && !split_row_part)) known_unedited = false;
    }
    if (edited) return "user";  // natively an edit makes the items "user" (an import line or a fixed cost too)
    if (imported) return "import";
    if (fixed) return "fixed";
    if (!known_unedited) return "migrated";  // no evidence either way: protected
    // a receipt split by item category at arrival (split_by_items names the rows <row id>-c<n>): a part after the
    // first exists only because the user gave items its category on the review screen ("user"); the first part may
    // hold such items too, or none: no evidence either way, "migrated" (protected)
    auto by_items = [](const std::string& r) {
        const auto k = r.rfind("-c");
        return k != std::string::npos && k + 2 < r.size() &&
               std::all_of(r.begin() + long(k + 2), r.end(), [](char ch) { return ch >= '0' && ch <= '9'; });
    };
    if (!row_ids.empty() && by_items(row_ids[0])) {
        Stmt q(db_, "SELECT row_id FROM log_row WHERE intake_key=? ORDER BY ord LIMIT 1");
        q.args(intake_key);
        if (q.step() && q.text(0) != row_ids[0]) return "user";
        Stmt n(db_, "SELECT count(DISTINCT category) FROM log_row WHERE intake_key=?");
        n.args(intake_key);
        if (n.step() && n.i64(0) > 1) return "migrated";
    }
    if (scalar_i64(db_, "SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='receipt_input'")) {
        Stmt s(db_, "SELECT classification FROM receipt_input WHERE intake_key=?");
        s.args(intake_key);
        if (s.step() && !s.null(0)) {
            J c = J::parse(s.text(0), nullptr, false);
            // a label that is no category: "ask" (the classifier asked, the user answered: "user", as natively), else the app's
            if (c.is_object() && c.contains("label") && c["label"].is_string()) {
                const std::string label = c["label"].get<std::string>();
                Stmt k(db_, "SELECT 1 FROM category WHERE id=?");
                k.args(label);
                if (!k.step()) return label == "ask" ? "user" : "app";  // asked: the user answered (pass15d)
                // unedited: the category chosen at arrival. The classifier's label: "rule"; another one: the user chose
                // it on the review screen, or the app did; natively "app" (a split receipt's item categories, the
                // user's, are rows of their own category: see the caller), so "app" here too
                return label == category ? "rule" : "app";
            }
        }
    }
    return "app";  // unedited, no classification: the app's arrival category (natively "app")
}

// migration v8 -> v9: books migrated before history_origin existed have every migrated item at "migrated"; derive
// them again from the history (items of an artifact made from an intake: the artifact id is the intake key)
void Ledger::repair_migrated_origins() {
    set_undo_journal(db_, false);  // not an undo step (reinstalled below)
    struct It {
        std::string art, source, kind, category;
        int64_t idx;
    };
    std::vector<It> its;
    {
        Stmt s(db_, "SELECT i.artifact_id, i.idx, i.category, a.kind, coalesce(n.source,'') FROM item i JOIN artifact a ON "
                    "a.id=i.artifact_id LEFT JOIN intake n ON n.key=i.artifact_id WHERE i.origin='migrated' ORDER BY a.rowid, i.idx");
        while (s.step()) its.push_back(It{s.text(0), s.text(4), s.text(3), s.text(2), s.i64(1)});
    }
    rule_moves_.reset(), arrival_cat_.reset(), journal_rows_.reset(), edit_events_.reset();
    for (const auto& it : its) {
        std::vector<std::string> rows;
        Stmt q(db_, "SELECT row_id FROM log_row WHERE artifact_id=? AND category=? ORDER BY ord");
        q.args(it.art, it.category);
        while (q.step()) rows.push_back(q.text(0));
        const std::string o = history_origin(it.art, it.source, it.kind, it.category, rows);
        if (o != "migrated")
            Stmt(db_, "UPDATE item SET origin=? WHERE artifact_id=? AND idx=?").args(o, it.art, it.idx).run();
    }
    rule_moves_.reset(), arrival_cat_.reset(), journal_rows_.reset(), edit_events_.reset();
    set_undo_journal(db_, true);
}

// Every purchase that has rows gets its artifact: the stored receipt input's items when all the purchase's rows share
// one category (itemised), else one item per row; origins from the history (history_origin). Then reconciled. The writes go to a
// temporary undo action that is dropped afterwards: the migration is not a user action.
void Ledger::backfill_artifacts() {
    set_undo_journal(db_, false);  // not an undo step (reinstalled below)
    struct In {
        std::string key, source, received;
        std::optional<std::string> file;
    };
    std::vector<In> intakes;
    {
        Stmt s(db_, "SELECT key, source, received, file_sha256 FROM intake WHERE kind='purchase' AND EXISTS "
                    "(SELECT 1 FROM log_row WHERE intake_key=intake.key) ORDER BY seq");
        while (s.step()) intakes.push_back(In{s.text(0), s.text(1), s.text(2), s.opt_text(3)});
    }
    const Book b = book();
    for (const auto& in : intakes) {
        struct R {
            std::string date, category, currency, store, note, state, file;
            int64_t amount;
            std::string row_id;
        };
        std::vector<R> all, act;
        {
            Stmt s(db_, "SELECT date, category, currency, store, note, state, coalesce(file_sha256,''), amount_minor, row_id FROM log_row "
                        "WHERE intake_key=? ORDER BY ord");
            s.args(in.key);
            while (s.step())
                all.push_back(R{s.text(0), s.text(1), s.text(2), s.text(3), s.text(4), s.text(5), s.text(6), s.i64(7), s.text(8)});
        }
        for (const auto& r : all)
            if (r.state == "live" || r.state == "held") act.push_back(r);
        const std::vector<R>& use = act.empty() ? all : act;
        const std::string kind = in.key.find('/') != std::string::npos ? "import" : kind_of_source(in.source);
        int64_t total = 0;
        bool one = true;
        for (const auto& r : use) total += r.amount, one = one && r.category == use[0].category;
        J input;
        {
            Stmt s(db_, "SELECT input FROM receipt_input WHERE intake_key=?");
            s.args(in.key);
            if (s.step()) input = J::parse(s.text(0), nullptr, false);
        }
        J lines = J::array();
        if (input.is_object() && input.contains("lines") && input["lines"].is_array())
            for (const J& l : input["lines"])
                if (l.is_string()) lines.push_back(J{{"text", l}});
        bool itemised = one && input.is_object() && input.contains("items") && input["items"].is_array() && !input["items"].empty();
        if (itemised)
            for (const J& it : input["items"])
                if (!it.is_object() || !int_or_null(it, "amount")) itemised = false;
        std::optional<std::string> file = in.file;
        if (!use[0].file.empty()) file = use[0].file;
        Stmt(db_, "INSERT INTO artifact(id,kind,file_sha256,added_at,purchase_date,shop,currency,printed_total,main_category,itemised,lines) "
                  "VALUES(?,?,?,?,?,?,?,?,?,?,?)")
            .args(in.key, kind, file, in.received, use[0].date, use[0].store, use[0].currency, total, use[0].category,
                  int64_t(itemised), lines.dump())
            .run();
        std::vector<std::string> use_ids;
        for (const auto& r : use) use_ids.push_back(r.row_id);
        if (itemised) {
            const std::string origin = history_origin(in.key, in.source, kind, use[0].category, use_ids);
            const J& its = input["items"];
            for (size_t k = 0; k < its.size(); ++k) {
                ItemRec it;
                it.idx = int64_t(k);
                it.name = str_or_null(its[k], "name").value_or("");
                it.amount = *int_or_null(its[k], "amount");
                it.tax_rate = rate_or_null(its[k], "tax_rate");
                it.category = use[0].category;
                it.origin = origin;
                insert_item(db_, in.key, it);
            }
        } else {
            for (size_t k = 0; k < use.size(); ++k) {
                ItemRec it;
                it.idx = int64_t(k);
                it.name = use[k].note.empty() ? use[k].store : use[k].note;
                it.amount = use[k].amount;
                it.category = use[k].category;
                it.origin = history_origin(in.key, in.source, kind, use[k].category, {use[k].row_id});
                insert_item(db_, in.key, it);
            }
        }
        Stmt(db_, "UPDATE log_row SET artifact_id=? WHERE intake_key=?").args(in.key, in.key).run();
        // line sources: not here (half the migration's time); the op fill_sources computes them later
    }
    for (const auto& in : intakes) reconcile(b, in.key);
    rule_moves_.reset(), arrival_cat_.reset(), journal_rows_.reset(), edit_events_.reset();
    set_undo_journal(db_, true);
}

// migration v6 -> v7: every artifact that has rows gets its unallocated adjustment; not an undo step
void Ledger::backfill_unallocated() {
    set_undo_journal(db_, false);  // not an undo step (reinstalled below)
    std::vector<std::string> ids;
    {
        Stmt s(db_, "SELECT id FROM artifact WHERE EXISTS (SELECT 1 FROM log_row WHERE artifact_id=artifact.id) ORDER BY rowid");
        while (s.step()) ids.push_back(s.text(0));
    }
    for (const auto& id : ids)
        if (auto a = load(db_, id)) sync_unallocated(db_, *a, unalloc_);
    set_undo_journal(db_, true);
}

// ---------------------------------------------------------------- category delete (pass15b)

// A deleted category's id becomes `to` in every item, adjustment and main_category. main_category steers the
// allocator only when it is not one of the items' categories (the allocator then picks the main part itself); moving
// it onto an item category would move the stored remainder to another part and the rows would no longer match. So
// the derive before and after is compared (with from renamed to to); when they differ, main_category becomes the part
// the remainder was on, which gives the same allocation. The rows are never touched here (they were renamed too).
void Ledger::reassign_category_in_artifacts(const std::string& from, const std::string& to) {
    auto renamed = [&](Parts p) {
        Parts out;
        for (auto& [c, v] : p) add_to(out, c == from ? to : c, v);
        return nonzero(out);
    };
    std::vector<std::pair<std::string, Derived>> before;
    {
        std::vector<std::string> ids;
        Stmt s(db_, "SELECT id FROM artifact WHERE main_category=? ORDER BY rowid");
        s.args(from);
        while (s.step()) ids.push_back(s.text(0));
        for (const auto& id : ids)
            if (auto a = load(db_, id)) before.emplace_back(id, derive_full(*a, true));
    }
    Stmt(db_, "UPDATE item SET category=? WHERE category=?").args(to, from).run();
    Stmt(db_, "UPDATE adjustment SET category=? WHERE category=?").args(to, from).run();
    Stmt(db_, "UPDATE artifact SET main_category=? WHERE main_category=?").args(to, from).run();
    for (const auto& [id, old] : before) {
        const Parts want = renamed(old.parts);
        auto a = load(db_, id);
        if (!a || derive_full(*a, true).parts == want || old.un_cat.empty()) continue;
        const std::string keep = old.un_cat == from ? to : old.un_cat;
        Stmt(db_, "UPDATE artifact SET main_category=? WHERE id=?").args(keep, id).run();
    }
}

// ---------------------------------------------------------------- documents

OJ Ledger::artifact_doc(const std::string& id, bool for_export) {
    OJ o = OJ::object();
    Stmt s(db_, "SELECT id, kind, file_sha256, image, image_w, image_h, orientation, added_at, scan_date, purchase_date, time, shop, "
                "currency, printed_total, tax_8, tax_10, main_category, itemised, lines, sources FROM artifact WHERE id=?");
    s.args(id);
    if (!s.step()) return nullptr;
    const char* names[] = {"id", "kind", "file_sha256", "image", "image_w", "image_h", "orientation", "added_at", "scan_date",
                           "purchase_date", "time", "shop", "currency", "printed_total", "tax_8", "tax_10", "main_category"};
    for (int i = 0; i < 17; ++i) o[names[i]] = col(s, i);
    if (unalloc_) {  // schema v7: the photo's state as the op artifact_photo last set it (outside the undo journal)
        Stmt p(db_, "SELECT present FROM artifact_photo WHERE artifact_id=?");
        p.args(id);
        if (p.step()) o["image"] = p.i64(0) ? "present" : "absent";
    }
    o["itemised"] = s.i64(17) != 0;
    o["lines"] = json_col(s, 18);
    o["sources"] = json_col(s, 19);
    OJ items = OJ::array();
    {
        Stmt q(db_, "SELECT idx, name, amount, qty, tax_rate, category, origin, removed, price_lines, name_lines FROM item "
                    "WHERE artifact_id=? ORDER BY idx");
        q.args(id);
        while (q.step())
            items.push_back(OJ{{"idx", q.i64(0)}, {"name", q.text(1)}, {"amount", q.i64(2)}, {"qty", col(q, 3)}, {"tax_rate", col(q, 4)},
                               {"category", q.text(5)}, {"origin", q.text(6)}, {"removed", col(q, 7)}, {"price_lines", json_col(q, 8)},
                               {"name_lines", json_col(q, 9)}});
    }
    o["items"] = items;
    OJ adjs = OJ::array();
    {
        Stmt q(db_, "SELECT idx, label, amount, tax_rate, item_idx, category, kind FROM adjustment WHERE artifact_id=? ORDER BY idx");
        q.args(id);
        while (q.step())
            adjs.push_back(OJ{{"idx", q.i64(0)}, {"label", q.text(1)}, {"amount", q.i64(2)}, {"tax_rate", col(q, 3)},
                              {"item_idx", col(q, 4)}, {"category", col(q, 5)}, {"kind", q.text(6)}});
    }
    o["adjustments"] = adjs;
    if (py_dumps(o["sources"]) == "{}" && o["lines"].is_array() && !o["lines"].empty()) {  // not filled yet (migration)
        OJ f = fill_sources(id, false);
        if (f.is_object()) {
            o["sources"] = f["sources"];
            for (size_t k = 0; k < o["items"].size() && k < f["items"].size(); ++k) {
                o["items"][k]["price_lines"] = f["items"][k]["price_lines"];
                o["items"][k]["name_lines"] = f["items"][k]["name_lines"];
            }
        }
    }
    if (for_export) return o;
    OJ rows = OJ::array();
    {
        Stmt q(db_, "SELECT row_id FROM log_row WHERE artifact_id=? AND state IN ('live','held') ORDER BY ord");
        q.args(id);
        while (q.step()) rows.push_back(q.text(0));
    }
    o["rows"] = rows;
    const Derived d = derive_full(*load(db_, id), true);
    o["derived"] = parts_doc(d.parts);
    o["allocation"] = d.mode ? OJ(d.mode) : OJ(nullptr);  // "rule" | "fallback" (the allocation refused) | null
    return o;
}

// {"op":"artifacts", from?, to?, ids?}: the artifacts that have rows, in the order they were added
OJ Ledger::artifacts_doc(const J& in) {
    if (!art_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "artifacts need schema 6");
    std::string lo = "0000-00-00", hi = "9999-99-99";
    if (in.contains("from") && !in["from"].is_null()) lo = date_of(req_str(in, "from"), "from").iso();
    if (in.contains("to") && !in["to"].is_null()) hi = date_of(req_str(in, "to"), "to").iso();
    std::optional<std::set<std::string>> only;
    if (in.contains("ids") && !in["ids"].is_null()) {
        only.emplace();
        for (const J& x : opt_arr(in, "ids")) {
            if (!x.is_string()) invalid("ids must be strings");
            only->insert(x.get<std::string>());
        }
    }
    std::vector<std::string> ids;
    {
        Stmt s(db_, "SELECT id FROM artifact WHERE purchase_date BETWEEN ? AND ? AND EXISTS "
                    "(SELECT 1 FROM log_row WHERE artifact_id=artifact.id) ORDER BY rowid");
        s.args(lo, hi);
        while (s.step())
            if (!only || only->count(s.text(0))) ids.push_back(s.text(0));
    }
    OJ out = OJ::array();
    for (const auto& id : ids) out.push_back(artifact_doc(id, false));
    return out;
}

// {"op":"artifact_check"}: the artifacts whose live / held rows differ from derive(A) (always empty)
OJ Ledger::artifact_check() {
    if (!art_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "artifacts need schema 6");
    OJ out = OJ::array();
    std::vector<std::string> ids;
    {
        Stmt s(db_, "SELECT id FROM artifact WHERE EXISTS (SELECT 1 FROM log_row WHERE artifact_id=artifact.id AND "
                    "state IN ('live','held')) ORDER BY rowid");
        while (s.step()) ids.push_back(s.text(0));
    }
    for (const auto& id : ids) {
        Parts have;
        Stmt s(db_, "SELECT category, amount_minor FROM log_row WHERE artifact_id=? AND state IN ('live','held') ORDER BY ord");
        s.args(id);
        while (s.step()) add_to(have, s.text(0), s.i64(1));
        have = nonzero(have);
        const auto a = load(db_, id);
        const Parts d = derive(*a, true);
        if (!same(have, d)) out.push_back(OJ{{"id", id}, {"rows", parts_doc(have)}, {"derived", parts_doc(d)}});
        // the totals: the items' parts (with the unallocated remainder) make the printed total, and the rows are the
        // printed total plus the row_edit adjustments
        const Derived x = derive_full(*a, false);
        int64_t parts = 0, rows = 0, edits = 0, un = 0;
        std::string un_cat;
        for (const auto& p : x.parts) parts += p.second;
        for (const auto& p : have) rows += p.second;
        for (const auto& j : a->adjs) {
            if (j.kind == "row_edit") edits += j.amount;
            if (j.kind == "unallocated") un = j.amount, un_cat = j.category.value_or("");
        }
        const int64_t total = a->printed_total.value_or(0);
        const bool un_ok = !unalloc_ || (x.mode && x.un_amount != 0 ? un == x.un_amount && un_cat == x.un_cat : un == 0);
        if (parts != total || rows != total + edits || !un_ok)
            out.push_back(OJ{{"id", id}, {"printed_total", total}, {"parts", parts}, {"rows_total", rows}, {"row_edits", edits},
                             {"unallocated", un}, {"unallocated_expected", x.mode ? x.un_amount : 0}});
    }
    {  // rows of a purchase without an artifact
        Stmt s(db_, "SELECT row_id FROM log_row WHERE state IN ('live','held') AND (artifact_id IS NULL OR artifact_id NOT IN "
                    "(SELECT id FROM artifact)) ORDER BY ord");
        while (s.step()) out.push_back(OJ{{"row_without_artifact", s.text(0)}});
    }
    return out;
}

// lines: "masked" (the default: mask_line on every text), "full" (as stored), "none" (texts emptied). Positions (box,
// poly, row, score) and the line count are kept either way, so a restored book still draws its receipts.
OJ Ledger::export_artifacts(const std::vector<std::string>& ids, const std::string& lines) {
    std::set<std::string> want(ids.begin(), ids.end());
    OJ out = OJ::array();
    Stmt s(db_, "SELECT id FROM artifact ORDER BY rowid");
    std::vector<std::string> order;
    while (s.step())
        if (want.count(s.text(0))) order.push_back(s.text(0));
    for (const auto& id : order) {
        OJ d = artifact_doc(id, true);
        if (lines != "full" && d["lines"].is_array()) {
            std::vector<std::string> texts;
            for (auto& l : d["lines"])
                texts.push_back(l.is_object() && l.contains("text") && l["text"].is_string() ? l["text"].get<std::string>() : std::string());
            const auto masked = lines == "none" ? std::vector<std::string>(texts.size()) : mask_lines(texts);
            size_t k = 0;
            for (auto& l : d["lines"]) {
                if (l.is_object() && l.contains("text") && l["text"].is_string()) l["text"] = masked[k];
                ++k;
            }
        }
        out.push_back(d);
    }
    return out;
}

// rows.json v2 on import: the rows that shared an artifact share one again, with its items, adjustments, lines and
// sources. The artifact keeps the id of the intake of its first imported row; the other rows' own artifacts go.
// An exported artifact that does not fit this book (unknown category, bad values) is skipped: its rows keep the
// artifacts the import made for them. Returns exported id -> the artifact that now holds its rows.
std::map<std::string, std::string> Ledger::restore_artifacts(const Book& b, const J& comp, const std::vector<ArtLink>& links,
                                                             std::vector<std::pair<size_t, std::string>>* bad,
                                                             const std::map<std::string, std::string>& file_deleted) {
    std::map<std::string, std::string> done;
    if (!art_ || !comp.is_object() || comp.value("format", std::string()) != "chobo-rows-v2" || !comp.contains("artifacts") ||
        !comp["artifacts"].is_array())
        return done;
    std::map<std::string, const J*> docs;
    std::map<std::string, size_t> doc_index;
    for (size_t i = 0; i < comp["artifacts"].size(); ++i) {
        const J& d = comp["artifacts"][i];
        if (d.is_object() && d.contains("id") && d["id"].is_string() && !docs.count(d["id"].get<std::string>()))
            docs[d["id"].get<std::string>()] = &d, doc_index[d["id"].get<std::string>()] = i;
    }
    std::vector<std::string> order;
    std::map<std::string, std::vector<const ArtLink*>> groups;
    for (const auto& l : links) {
        if (!docs.count(l.exported)) continue;
        if (!groups.count(l.exported)) order.push_back(l.exported);
        groups[l.exported].push_back(&l);
    }
    auto live_category = [&](const std::string& c) {
        std::string r = b.resolve(c);
        if (!b.parent.count(r)) {  // pass15g: a category the file itself deleted goes where the file sent it
            auto f = file_deleted.find(c);
            if (f != file_deleted.end()) r = f->second;
        }
        if (!b.parent.count(r)) invalid("unknown category " + c);
        return r;
    };
    for (const auto& ex : order) {
        const J& d = *docs[ex];
        struct Head {
            std::string kind, image, purchase_date, shop, currency, main;
            std::optional<std::string> file, scan_date, time;
            std::optional<int64_t> w, h, total, t8, t10;
            J orient;
            OJ lines = OJ::array(), sources = OJ::object();
            bool itemised = false;
        } hd;
        std::vector<ItemRec> items;
        std::vector<AdjRec> adjs;
        try {  // read and check everything before writing anything
            hd.kind = req_str(d, "kind");
            if (!kKinds.count(hd.kind)) invalid("kind");
            hd.image = opt_str(d, "image", "unknown");
            if (hd.image != "present" && hd.image != "absent" && hd.image != "unknown") invalid("image");
            hd.purchase_date = date_of(req_str(d, "purchase_date"), "purchase_date").iso();
            hd.shop = req_str(d, "shop");
            hd.currency = req_str(d, "currency");
            if (!b.currency_digits.count(hd.currency)) invalid("currency");
            hd.main = live_category(req_str(d, "main_category"));
            hd.file = str_or_null(d, "file_sha256"), hd.scan_date = str_or_null(d, "scan_date"), hd.time = str_or_null(d, "time");
            hd.w = int_or_null(d, "image_w"), hd.h = int_or_null(d, "image_h");
            hd.total = int_or_null(d, "printed_total"), hd.t8 = int_or_null(d, "tax_8"), hd.t10 = int_or_null(d, "tax_10");
            if (auto o = int_or_null(d, "orientation"); o && (*o == 0 || *o == 90 || *o == 180 || *o == 270)) hd.orient = *o;
            hd.itemised = d.contains("itemised") && ((d["itemised"].is_boolean() && d["itemised"].get<bool>()) ||
                                                     (d["itemised"].is_number_integer() && d["itemised"].get<int64_t>() != 0));
            if (d.contains("lines") && d["lines"].is_array())
                for (const J& l : d["lines"]) {
                    if (!l.is_object() && !l.is_string()) invalid("lines");
                    hd.lines.push_back(ordered_line(l));
                }
            if (d.contains("sources") && d["sources"].is_object()) hd.sources = ordered_sources(d["sources"]);
            std::set<int64_t> seen;
            for (const J& x : opt_arr(d, "items")) {
                ItemRec it;
                it.idx = req_int(x, "idx");
                if (!seen.insert(it.idx).second) invalid("item idx twice");
                it.name = opt_str(x, "name");
                it.amount = req_int(x, "amount");
                it.qty = int_or_null(x, "qty");
                it.tax_rate = rate_or_null(x, "tax_rate");
                it.category = live_category(req_str(x, "category"));
                it.origin = req_str(x, "origin");
                if (!kOrigins.count(it.origin)) invalid("origin");
                it.removed = str_or_null(x, "removed");
                if (x.contains("price_lines") && x["price_lines"].is_array()) it.price_lines = x["price_lines"].dump();
                if (x.contains("name_lines") && x["name_lines"].is_array()) it.name_lines = x["name_lines"].dump();
                items.push_back(it);
            }
            seen.clear();
            for (const J& x : opt_arr(d, "adjustments")) {
                AdjRec a;
                a.idx = req_int(x, "idx");
                if (!seen.insert(a.idx).second) invalid("adjustment idx twice");
                a.label = opt_str(x, "label");
                a.amount = req_int(x, "amount");
                a.tax_rate = rate_or_null(x, "tax_rate");
                a.item_idx = int_or_null(x, "item_idx");
                if (auto c = str_or_null(x, "category")) a.category = live_category(*c);
                a.kind = req_str(x, "kind");
                if (a.kind != "receipt" && a.kind != "row_edit" && a.kind != "unallocated") invalid("adjustment kind");
                adjs.push_back(a);
            }
            // the details must fit the purchase (round-5 review): the counted items may not leave a remainder larger
            // than the printed total itself (|total - items| <= |total|), e.g. an item of 99999 on a 300 receipt
            if (hd.total && !items.empty()) {
                int64_t sum = 0;
                for (const auto& it : items)
                    if (!it.removed) sum += it.amount;
                if (std::llabs(*hd.total - sum) > std::llabs(*hd.total))
                    invalid("the items add up to " + std::to_string(sum) + " on a printed total of " + std::to_string(*hd.total));
            }
        } catch (const StoreError& x) {
            if (bad) bad->emplace_back(doc_index[ex], x.what());
            continue;
        }
        const auto& g = groups[ex];
        const std::string target = g[0]->artifact;
        for (const auto* l : g) {
            Stmt(db_, "UPDATE log_row SET artifact_id=? WHERE row_id=?").args(target, l->row_id).run();
            Stmt(db_, "DELETE FROM item WHERE artifact_id=?").args(l->artifact).run();
            Stmt(db_, "DELETE FROM adjustment WHERE artifact_id=?").args(l->artifact).run();
            if (l->artifact != target) Stmt(db_, "DELETE FROM artifact WHERE id=?").args(l->artifact).run();
        }
        Stmt s(db_, "UPDATE artifact SET kind=?, file_sha256=?, image=?, image_w=?, image_h=?, orientation=?, scan_date=?, purchase_date=?, "
                    "time=?, shop=?, currency=?, printed_total=?, tax_8=?, tax_10=?, main_category=?, itemised=?, lines=?, sources=? WHERE id=?");
        s.bind(1, hd.kind).bind(2, hd.file).bind(3, hd.image).bind(4, hd.w).bind(5, hd.h);
        if (hd.orient.is_number_integer()) s.bind(6, hd.orient.get<int64_t>());
        else if (hd.orient.is_string()) s.bind(6, hd.orient.get<std::string>());
        else s.bind(6, nullptr);
        s.bind(7, hd.scan_date).bind(8, hd.purchase_date).bind(9, hd.time).bind(10, hd.shop).bind(11, hd.currency).bind(12, hd.total);
        s.bind(13, hd.t8).bind(14, hd.t10).bind(15, hd.main).bind(16, int64_t(hd.itemised)).bind(17, py_dumps(hd.lines));
        s.bind(18, py_dumps(hd.sources)).bind(19, target);
        s.run();
        for (const auto& it : items) insert_item(db_, target, it);
        for (const auto& a : adjs) insert_adj(db_, target, a);
        done[ex] = target;
    }
    return done;
}

// ---------------------------------------------------------------- photos (schema v7)

// {"op":"artifact_photo", artifact_id, present}: whether the photo file of the artifact is kept (false: the user
// deleted it, or photos are not kept). Not an undo step and never undone: a deleted file cannot come back.
OJ Ledger::artifact_photo(const J& in) {
    if (!unalloc_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "artifact_photo needs schema 7");
    const std::string id = req_str(in, "artifact_id");
    if (!in.contains("present") || !in["present"].is_boolean()) invalid("artifact_photo: present must be true or false");
    {
        Stmt s(db_, "SELECT 1 FROM artifact WHERE id=?");
        s.args(id);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no artifact " + id);
    }
    const bool present = in["present"].get<bool>();
    Tx tx(db_);
    Stmt(db_, "INSERT INTO artifact_photo(artifact_id, present) VALUES(?,?) ON CONFLICT(artifact_id) DO UPDATE SET present=excluded.present")
        .args(id, int64_t(present))
        .run();
    tx.commit();
    return OJ{{"artifact_id", id}, {"image", present ? "present" : "absent"}};
}

// {"op":"orphan_photos"} -> {"photos": [{file_sha256, artifacts, since}]}: the photo hashes (receipt photos and
// screenshots) that no artifact with live or held rows references any more. Every such deletion is still undoable
// while its undo action exists: the app deletes a file only once `since` (the latest change of those rows) is older
// than its undo window.
OJ Ledger::orphan_photos() {
    if (!art_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "orphan_photos needs schema 6");
    OJ out = OJ::array();
    Stmt s(db_, "SELECT a.file_sha256, group_concat(a.id, char(31)), "
                "(SELECT max(coalesce(r.deleted_at, r.updated_at)) FROM log_row r JOIN artifact b ON r.artifact_id=b.id "
                " WHERE b.file_sha256=a.file_sha256) "
                "FROM artifact a WHERE a.kind IN ('receipt_photo','screenshot') AND a.file_sha256 IS NOT NULL "
                "GROUP BY a.file_sha256 HAVING NOT EXISTS (SELECT 1 FROM artifact b JOIN log_row r ON r.artifact_id=b.id "
                " WHERE b.file_sha256=a.file_sha256 AND r.state IN ('live','held')) ORDER BY min(a.rowid)");
    while (s.step()) {
        OJ ids = OJ::array();
        std::string all = s.text(1);
        size_t i = 0;
        while (i <= all.size()) {
            size_t j = all.find('\x1f', i);
            if (j == std::string::npos) j = all.size();
            ids.push_back(all.substr(i, j - i));
            i = j + 1;
        }
        out.push_back(OJ{{"file_sha256", s.text(0)}, {"artifacts", ids}, {"since", s.null(2) ? OJ(nullptr) : OJ(s.text(2))}});
    }
    return OJ{{"photos", out}};
}

// ---------------------------------------------------------------- item edits (schema v6, step 2)
// docs/store-and-periods.md "Item edits and the query op (schema v6, step 2)". The user edits items; the artifact's
// live rows are then rebuilt from derive(A) (rebuild_rows). Each op is one undo step; the reconcile at commit finds
// the rows equal to derive(A) and writes nothing more.

namespace {
// The amounts that moved between categories: per category after - before; what one category lost goes to the
// categories that gained, in order (before's order for the losers, after's for the gainers).
void add_moves(OJ& out, const Parts& before, const Parts& after) {
    std::vector<std::string> cats;
    for (const Parts* p : {&before, &after})
        for (const auto& x : *p)
            if (std::find(cats.begin(), cats.end(), x.first) == cats.end()) cats.push_back(x.first);
    Parts src, dst;
    for (const auto& c : cats) {
        const int64_t d = amount_in(after, c) - amount_in(before, c);
        if (d < 0) src.emplace_back(c, -d);
        if (d > 0) dst.emplace_back(c, d);
    }
    std::stable_sort(dst.begin(), dst.end(), [&](const auto& x, const auto& y) {
        auto pos = [&](const std::string& c) {
            for (size_t i = 0; i < after.size(); ++i)
                if (after[i].first == c) return i;
            return after.size();
        };
        return pos(x.first) < pos(y.first);
    });
    size_t i = 0, j = 0;
    while (i < src.size() && j < dst.size()) {
        const int64_t m = std::min(src[i].second, dst[j].second);
        bool merged = false;
        for (auto& o : out)
            if (o["from_cat"] == src[i].first && o["to_cat"] == dst[j].first) {
                o["amount"] = o["amount"].get<int64_t>() + m;
                merged = true;
            }
        if (!merged) out.push_back(OJ{{"from_cat", src[i].first}, {"to_cat", dst[j].first}, {"amount", m}});
        if ((src[i].second -= m) == 0) ++i;
        if ((dst[j].second -= m) == 0) ++j;
    }
}
}  // namespace

// derive(A) with its row edits (minor units of the artifact's currency): the parts its live rows must equal
Ledger::CatAmounts Ledger::derived_parts(const std::string& id) {
    auto a = load(db_, id);
    return a ? derive_full(*a, true).parts : CatAmounts{};
}

Ledger::CatAmounts Ledger::live_parts(const std::string& id) {
    Parts p;
    Stmt s(db_, "SELECT category, amount_minor FROM log_row WHERE artifact_id=? AND state='live' ORDER BY ord");
    s.args(id);
    while (s.step()) add_to(p, s.text(0), s.i64(1));
    return p;
}

void Ledger::append_moves(OJ& out, const CatAmounts& before, const CatAmounts& after) { add_moves(out, before, after); }

// True when no other live / held row of the row's artifact is in `category`: the row is that category's view, so the
// category's items are the row's items.
bool Ledger::sole_row_of(const std::string& artifact, const std::string& row_id, const std::string& category) {
    Stmt s(db_, "SELECT 1 FROM log_row WHERE artifact_id=? AND row_id<>? AND category=? AND state IN ('live','held')");
    s.args(artifact, row_id, category);
    return !s.step();
}

// The items of `from` go to `to`, and so do the row_edit adjustments of `from` and the main category (as reconcile
// does for one category replaced by another). Origin: the user's edit sets user; a rule applied to past rows (by_rule)
// sets rule, except on items the user filed (origin user stays).
void Ledger::move_items(const std::string& id, const std::string& from, const std::string& to, bool by_rule) {
    if (from == to) return;
    if (by_rule)
        Stmt(db_, "UPDATE item SET category=?, origin=CASE WHEN origin='user' THEN 'user' ELSE 'rule' END WHERE artifact_id=? AND category=?")
            .args(to, id, from)
            .run();
    else Stmt(db_, "UPDATE item SET category=?, origin='user' WHERE artifact_id=? AND category=?").args(to, id, from).run();
    Stmt(db_, "UPDATE adjustment SET category=? WHERE artifact_id=? AND kind='row_edit' AND category=?").args(to, id, from).run();
    Stmt(db_, "UPDATE artifact SET main_category=? WHERE id=? AND main_category=?").args(to, id, from).run();
}

// An artifact whose rows an item edit may rebuild: it has live rows, none held (a duplicate decision is open), all in
// yen with one and the same single payment method.
void Ledger::check_editable(const std::string& id) {
    {
        Stmt s(db_, "SELECT 1 FROM artifact WHERE id=?");
        s.args(id);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no artifact " + id);
    }
    Stmt s(db_, "SELECT state, currency, payment_method FROM log_row WHERE artifact_id=? AND state IN ('live','held') ORDER BY ord");
    s.args(id);
    int live = 0;
    std::string pm;
    while (s.step()) {
        if (s.text(0) == "held") fail_code(CHOBO_ERR_INVALID_INPUT, "held", "artifact " + id + " waits for a duplicate decision");
        if (s.text(1) != "JPY") fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "item edits on foreign-currency rows are not supported yet");
        if (s.text(2) == "mixed") fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "item edits on a mixed payment are not supported yet");
        if (live++ && s.text(2) != pm)
            fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "item edits on rows with different payment methods are not supported yet");
        pm = s.text(2);
    }
    if (!live) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "artifact " + id + " has no rows in the ledger");
}

// Makes the artifact's live rows equal derive(A), per category:
// - a category that still has rows keeps them (and their ids); the first of them takes any difference;
// - a category whose rows vanished: those rows are reused, in entry order, for the categories that are new (the row
//   keeps its id, date, payment, store, note and links: a whole row moved keeps its id, as update_row does); rows
//   left over go to state 'deleted' (as delete_row and split_row do; undoable);
// - a new category with no row to reuse gets a new row `<purchase_id>-c<n>` (the first n not used), a copy of the
//   artifact's first live row, linked same_purchase with every other live row of the artifact (both ways).
void Ledger::rebuild_rows(const std::string& id, const std::string& at) {
    auto a = load(db_, id);
    if (!a) return;
    if (sync_unallocated(db_, *a, unalloc_)) a = load(db_, id);
    const Parts want = derive(*a, true);
    struct LR {
        std::string row_id, category;
        int64_t amount;
    };
    std::vector<LR> rows;
    {
        Stmt s(db_, "SELECT row_id, category, amount_minor FROM log_row WHERE artifact_id=? AND state='live' ORDER BY ord");
        s.args(id);
        while (s.step()) rows.push_back(LR{s.text(0), s.text(1), s.i64(2)});
    }
    if (rows.empty()) return;
    const std::string first = rows[0].row_id;
    Parts fresh;
    for (const auto& [c, v] : want) {
        LR* head = nullptr;
        int64_t sum = 0;
        for (auto& r : rows)
            if (r.category == c) sum += r.amount, head = head ? head : &r;
        if (!head) {
            fresh.emplace_back(c, v);
            continue;
        }
        if (sum != v)
            Stmt(db_, "UPDATE log_row SET amount_minor=?, amount_jpy=?, updated_at=? WHERE row_id=?")
                .args(head->amount + v - sum, head->amount + v - sum, at, head->row_id)
                .run();
    }
    std::vector<const LR*> vanished;
    for (const auto& r : rows)
        if (!has(want, r.category)) vanished.push_back(&r);
    size_t k = 0;
    for (; k < vanished.size() && k < fresh.size(); ++k)
        Stmt(db_, "UPDATE log_row SET category=?, amount_minor=?, amount_jpy=?, updated_at=? WHERE row_id=?")
            .args(fresh[k].first, fresh[k].second, fresh[k].second, at, vanished[k]->row_id)
            .run();
    for (size_t i = k; i < vanished.size(); ++i)
        Stmt(db_, "UPDATE log_row SET state='deleted', deleted_at=?, updated_at=? WHERE row_id=?").args(at, at, vanished[i]->row_id).run();
    if (k >= fresh.size()) return;
    Row t;
    std::string intake, source;
    {
        Stmt s(db_, "SELECT purchase_id, intake_key, source, date, payment_method, store, claim, note, status, file_sha256 FROM log_row "
                    "WHERE row_id=?");
        s.args(first);
        s.step();
        t.purchase_id = s.text(0), intake = s.text(1), source = s.text(2), t.date = s.text(3), t.payment_method = s.text(4);
        t.store = s.text(5), t.claim = s.i64(6) != 0, t.note = s.text(7), t.status = s.text(8), t.file_sha256 = s.text(9);
    }
    t.currency = "JPY";
    t.artifact_id = id;
    std::vector<std::string> live;
    {
        Stmt s(db_, "SELECT row_id FROM log_row WHERE artifact_id=? AND state='live' ORDER BY ord");
        s.args(id);
        while (s.step()) live.push_back(s.text(0));
    }
    int n = 0;
    auto taken = [&](const std::string& rid) {
        Stmt s(db_, "SELECT 1 FROM log_row WHERE row_id=?");
        s.args(rid);
        return s.step();
    };
    std::vector<std::string> made;
    for (size_t i = k; i < fresh.size(); ++i) {
        std::string rid;
        do rid = t.purchase_id + "-c" + std::to_string(++n);
        while (taken(rid));
        Row r = t;
        r.row_id = rid;
        r.category = fresh[i].first;
        r.amount_minor = r.amount_jpy = fresh[i].second;
        for (const auto& o : live) r.links.emplace_back("same_purchase", o);
        for (const auto& o : made) r.links.emplace_back("same_purchase", o);
        insert_row(r, intake, source, "live", false, at);
        made.push_back(rid);
    }
    for (const auto& o : live)
        for (const auto& m : made)
            Stmt(db_, "INSERT INTO row_link(row_id,idx,type,target) VALUES(?,(SELECT coalesce(max(idx),0)+1 FROM row_link WHERE row_id=?1),"
                      "'same_purchase',?)")
                .args(o, m)
                .run();
    for (size_t x = 0; x < made.size(); ++x)  // the earlier new rows link to the later ones too
        for (size_t y = x + 1; y < made.size(); ++y)
            Stmt(db_, "INSERT INTO row_link(row_id,idx,type,target) VALUES(?,(SELECT coalesce(max(idx),0)+1 FROM row_link WHERE row_id=?1),"
                      "'same_purchase',?)")
                .args(made[x], made[y])
                .run();
}

namespace {
OJ live_rows_doc(Db& db, const std::string& id) {
    OJ out = OJ::array();
    Stmt s(db, "SELECT row_id, category, amount_jpy FROM log_row WHERE artifact_id=? AND state='live' ORDER BY ord");
    s.args(id);
    while (s.step()) out.push_back(OJ{{"row_id", s.text(0)}, {"category", s.text(1)}, {"amount_jpy", s.i64(2)}});
    return out;
}
}  // namespace

// {"op":"set_item_category", artifact_id, idx, category, at}: one item to another category (origin user); the rows are
// rebuilt from derive(A), so an unsplit receipt becomes a split. One undo step. -> {artifact_id, idx, category, moves,
// rows: the artifact's live rows, undo}. Nothing changes (undo false) when the item is already the user's in that category.
OJ Ledger::set_item_category(const J& in) {
    if (!art_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "item edits need schema 6");
    const std::string id = req_str(in, "artifact_id"), at = req_str(in, "at");
    const int64_t idx = req_int(in, "idx");
    const Book b = book();
    const std::string c = b.resolve(req_str(in, "category"));
    if (!b.parent.count(c)) invalid("category '" + c + "' is not in the active category set");
    check_editable(id);
    std::string old, origin;
    {
        Stmt s(db_, "SELECT category, origin FROM item WHERE artifact_id=? AND idx=?");
        s.args(id, idx);
        if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no item " + std::to_string(idx) + " in artifact " + id);
        old = s.text(0), origin = s.text(1);
    }
    OJ out{{"artifact_id", id}, {"idx", idx}, {"category", c}, {"moves", OJ::array()}};
    if (old == c && origin == "user") {
        out["rows"] = live_rows_doc(db_, id);
        out["undo"] = false;
        return out;
    }
    Tx tx(db_);
    begin_action("item " + id + "/" + std::to_string(idx), at);
    const Parts before = live_parts(id);
    set_item(id, idx, old, c);
    rebuild_rows(id, at);
    add_moves(out["moves"], before, live_parts(id));
    tx.commit();
    out["rows"] = live_rows_doc(db_, id);
    out["undo"] = true;
    return out;
}

// One item to `to` (origin user). When no counted item is left in its old category, that category's row_edit
// adjustments and the main category follow it (as for a whole category moved).
void Ledger::set_item(const std::string& id, int64_t idx, const std::string& from, const std::string& to) {
    Stmt(db_, "UPDATE item SET category=?, origin='user' WHERE artifact_id=? AND idx=?").args(to, id, idx).run();
    if (from == to) return;
    Stmt s(db_, "SELECT 1 FROM item WHERE artifact_id=? AND category=? AND removed IS NULL");
    s.args(id, from);
    if (s.step()) return;
    Stmt(db_, "UPDATE adjustment SET category=? WHERE artifact_id=? AND kind='row_edit' AND category=?").args(to, id, from).run();
    Stmt(db_, "UPDATE artifact SET main_category=? WHERE id=? AND main_category=?").args(to, id, from).run();
}

// {"op":"move_entries", entries: [{row_id} | {artifact_id, idx}], category, at}: rows and / or items to one category,
// all or nothing, one undo step. A row: its category's items move (origin user) and the artifact's rows are rebuilt; a
// row that shares its category with another live row of its artifact (an entry of several rows) moves as a row (its
// items stay; reconcile writes row_edit adjustments). -> {moved, moves (summed over everything), artifacts, undo}.
OJ Ledger::move_entries(const J& in) {
    if (!art_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "item edits need schema 6");
    const J& es = opt_arr(in, "entries");
    const std::string at = req_str(in, "at");
    if (es.empty()) invalid("move_entries: 'entries' must be a non-empty array");
    const Book b = book();
    const std::string c = b.resolve(req_str(in, "category"));
    if (!b.parent.count(c)) invalid("category '" + c + "' is not in the active category set");
    struct E {
        std::string row_id, artifact, from;
        int64_t idx = -1;
        bool as_row = false;
        bool noop = false;
    };
    std::vector<E> v;
    std::set<std::string> seen;
    std::vector<std::string> arts;  // artifacts whose rows are rebuilt, in entry order
    auto touch = [&](const std::string& a) {
        if (std::find(arts.begin(), arts.end(), a) == arts.end()) arts.push_back(a);
    };
    for (const J& e : es) {
        if (!e.is_object()) invalid("move_entries: each entry must be an object");
        E x;
        if (e.contains("row_id")) {
            if (e.size() != 1) invalid("move_entries: an entry is {row_id} or {artifact_id, idx}");
            x.row_id = req_str(e, "row_id");
            if (!seen.insert("r:" + x.row_id).second) invalid("move_entries: an entry appears twice");
            Stmt s(db_, "SELECT artifact_id, category, state FROM log_row WHERE row_id=?");
            s.args(x.row_id);
            if (!s.step() || s.text(2) != "live") fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no live row " + x.row_id);
            x.artifact = s.text(0), x.from = s.text(1);
            x.as_row = !sole_row_of(x.artifact, x.row_id, x.from);
            if (x.as_row) {
                Stmt q(db_, "SELECT currency, payment_method FROM log_row WHERE row_id=?");
                q.args(x.row_id);
                q.step();
                if (q.text(0) != "JPY" || q.text(1) == "mixed") check_editable(x.artifact);  // the same refusal
                x.noop = x.from == c;
            } else {
                Stmt q(db_, "SELECT 1 FROM item WHERE artifact_id=? AND category=? AND (category<>? OR origin<>'user')");
                q.args(x.artifact, x.from, c);
                x.noop = x.from == c && !q.step();
            }
        } else {
            if (e.size() != 2) invalid("move_entries: an entry is {row_id} or {artifact_id, idx}");
            x.artifact = req_str(e, "artifact_id");
            x.idx = req_int(e, "idx");
            if (!seen.insert("i:" + x.artifact + "/" + std::to_string(x.idx)).second) invalid("move_entries: an entry appears twice");
            Stmt s(db_, "SELECT category, origin FROM item WHERE artifact_id=? AND idx=?");
            s.args(x.artifact, x.idx);
            if (!s.step()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_found", "no item " + std::to_string(x.idx) + " in artifact " + x.artifact);
            x.from = s.text(0);
            x.noop = x.from == c && s.text(1) == "user";
        }
        if (!x.as_row) check_editable(x.artifact);
        v.push_back(x);
    }
    OJ moves = OJ::array(), touched = OJ::array();
    if (std::all_of(v.begin(), v.end(), [](const E& x) { return x.noop; }))
        return OJ{{"moved", 0}, {"moves", moves}, {"artifacts", touched}, {"undo", false}};
    Tx tx(db_);
    begin_action("move " + std::to_string(v.size()) + " to " + c, at);
    std::map<std::string, Parts> before;
    for (const auto& x : v) {
        if (!before.count(x.artifact)) before[x.artifact] = live_parts(x.artifact);
        if (x.noop) continue;
        if (x.as_row) {
            Stmt(db_, "UPDATE log_row SET category=?, updated_at=? WHERE row_id=?").args(c, at, x.row_id).run();
        } else if (x.idx < 0) {
            if (x.from == c) Stmt(db_, "UPDATE item SET origin='user' WHERE artifact_id=? AND category=?").args(x.artifact, c).run();
            else move_items(x.artifact, x.from, c, false);
            touch(x.artifact);
        } else {
            std::string from;
            {
                Stmt s(db_, "SELECT category FROM item WHERE artifact_id=? AND idx=?");  // an earlier entry may have moved it
                s.args(x.artifact, x.idx);
                s.step();
                from = s.text(0);
            }
            set_item(x.artifact, x.idx, from, c);
            touch(x.artifact);
        }
    }
    for (const auto& a : arts) rebuild_rows(a, at);
    reconcile_touched();  // the rows moved as rows: their row_edit adjustments, before the moves are read
    int64_t n = 0;
    std::vector<std::string> order;
    for (const auto& x : v) {
        n += !x.noop;
        if (std::find(order.begin(), order.end(), x.artifact) == order.end()) order.push_back(x.artifact);
    }
    for (const auto& a : order) {
        add_moves(moves, before[a], live_parts(a));
        touched.push_back(a);
    }
    tx.commit();
    return OJ{{"moved", n}, {"moves", moves}, {"artifacts", touched}, {"undo", true}};
}

}  // namespace chobo::store
