// The query op over rows and items (schema v6, step 2, MVP). docs/store-and-periods.md "Item edits and the query op
// (schema v6, step 2)". Read-only. Python reference: jev/chobo_jev/sim/household_ledger.py query_entries; differential
// test bindings/python/tests/test_query_diff.py.
#include <algorithm>
#include <array>
#include <map>
#include <set>
#include <tuple>

#include "chobo.h"
#include "store/args.h"
#include "store/ledger.h"

namespace chobo::store {
using namespace args;

namespace {

constexpr int64_t kPageDefault = 50, kPageMax = 100;

std::string state_of(const std::string& s) { return s == "live" ? "counted" : s == "held" ? "held" : "deleted"; }
std::string kind_of(const std::string& src) {
    if (src == "receipt") return "receipt_photo";
    if (src == "screenshot" || src == "manual" || src == "import" || src == "fixed") return src;
    return "manual";
}

struct ItemQ {
    int64_t idx = 0, amount = 0;
    std::string name, category, origin;
};
struct ArtQ {
    std::string id, kind, purchase_date, shop, currency;
    int64_t pos = 0;
    bool split = false;
    std::vector<ItemQ> items;  // counted items (not removed)
};
struct RowQ {
    std::string row_id, artifact, date, store, note, category, pm, source, state, status, currency;
    int64_t amount = 0, ord = 0, minor = 0;
};
struct Ent {
    const RowQ* row = nullptr;  // row level: the row; item level: the item's row (may be null)
    const ArtQ* art = nullptr;
    const ItemQ* item = nullptr;  // item level
    std::string date, shop, category, state, status = "posted", currency = "JPY";
    int64_t amount = 0, t1 = 0, t2 = 0;  // t1, t2: entry order (rows: ord; items: artifact order, idx)
    std::vector<const ItemQ*> items;     // row level: the counted items of the row's category in its artifact
};

std::string hex(const std::string& s) {
    static const char* d = "0123456789abcdef";
    std::string o;
    for (unsigned char c : s) o += d[c >> 4], o += d[c & 15];
    return o;
}
[[noreturn]] void bad_cursor() { invalid("page.after is not a cursor of this query"); }
std::string unhex(const std::string& s) {
    auto v = [](char c) -> int { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1; };
    if (s.size() % 2) bad_cursor();
    std::string o;
    for (size_t i = 0; i < s.size(); i += 2) {
        int a = v(s[i]), b = v(s[i + 1]);
        if (a < 0 || b < 0) bad_cursor();
        o += char(a * 16 + b);
    }
    return o;
}

}  // namespace

// {"op":"query_entries", level?: "row"|"item", filters?: {from?, to?, category?, artifact_id?, state?},
//  sort?: "date_desc"|"amount_desc", page?: {size?, after?}} -> {level, entries, totals: {count, amount}, next}
OJ Ledger::query_entries(const J& in) {
    if (!art_) fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "query_entries needs schema 6");
    for (auto it = in.begin(); it != in.end(); ++it)
        if (it.key() != "op" && it.key() != "level" && it.key() != "filters" && it.key() != "sort" && it.key() != "page")
            fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "query_entries: " + it.key() + " is not supported yet");
    const std::string level = opt_str(in, "level", "row");
    if (level != "row" && level != "item") invalid("query_entries: level must be row or item");
    const J f = in.contains("filters") && !in["filters"].is_null() ? in["filters"] : J::object();
    if (!f.is_object()) invalid("query_entries: filters must be an object");
    for (auto it = f.begin(); it != f.end(); ++it)
        if (it.key() != "from" && it.key() != "to" && it.key() != "category" && it.key() != "artifact_id" && it.key() != "state")
            fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "query_entries: filter " + it.key() + " is not supported yet");
    const std::string sort = opt_str(in, "sort", "date_desc");
    if (sort != "date_desc" && sort != "amount_desc")
        fail_code(CHOBO_ERR_INVALID_INPUT, "unsupported", "query_entries: sort " + sort + " is not supported yet");
    int64_t size = kPageDefault;
    std::string after;
    if (in.contains("page") && !in["page"].is_null()) {
        const J& p = in["page"];
        if (!p.is_object()) invalid("query_entries: page must be an object");
        if (p.contains("size") && !p["size"].is_null()) size = req_int(p, "size");
        if (size < 1 || size > kPageMax) invalid("query_entries: page.size must be 1.." + std::to_string(kPageMax));
        after = opt_str(p, "after");
    }
    const Book b = book();
    auto opt_date = [&](const char* k) { return f.contains(k) && !f[k].is_null() ? date_of(req_str(f, k), k).iso() : std::string(); };
    const std::string lo = opt_date("from"), hi = opt_date("to");
    if (!lo.empty() && !hi.empty() && lo > hi) invalid("query_entries: from is after to");
    std::optional<std::set<std::string>> cats;  // a category and its subcategories (the tree)
    if (f.contains("category") && !f["category"].is_null()) {
        const std::string c = req_str(f, "category"), r = b.resolve(c);
        if (!b.parent.count(r)) invalid("query_entries: no category " + c);
        const auto sub = b.subtree(r);
        cats.emplace(sub.begin(), sub.end());
    }
    const std::string only = f.contains("artifact_id") && !f["artifact_id"].is_null() ? req_str(f, "artifact_id") : std::string();
    std::set<std::string> states{"counted"};
    if (f.contains("state") && !f["state"].is_null()) {
        if (!f["state"].is_array()) invalid("filters.state must be an array");
        states.clear();
        for (const J& x : f["state"]) {
            if (!x.is_string() || (x != "counted" && x != "held" && x != "deleted")) invalid("filters.state: counted, held or deleted");
            states.insert(x.get<std::string>());
        }
    }

    // ---- the book as entries
    std::vector<RowQ> rows;
    {
        Stmt s(db_, "SELECT row_id, coalesce(artifact_id,''), date, store, note, category, payment_method, source, state, "
                    "coalesce(amount_jpy,0), ord, status, currency, amount_minor FROM log_row ORDER BY ord");
        while (s.step())
            rows.push_back(RowQ{s.text(0), s.text(1), s.text(2), s.text(3), s.text(4), s.text(5), s.text(6), s.text(7), state_of(s.text(8)),
                                s.text(11), s.text(12), s.i64(9), s.i64(10), s.i64(13)});
    }
    std::map<std::string, ArtQ> arts;
    {
        Stmt s(db_, "SELECT id, kind, purchase_date, shop, currency, rowid FROM artifact");
        while (s.step()) arts[s.text(0)] = ArtQ{s.text(0), s.text(1), s.text(2), s.text(3), s.text(4), s.i64(5), false, {}};
    }
    {
        Stmt s(db_, "SELECT artifact_id, idx, name, amount, category, origin FROM item WHERE removed IS NULL ORDER BY artifact_id, idx");
        while (s.step())
            if (arts.count(s.text(0))) arts[s.text(0)].items.push_back(ItemQ{s.i64(1), s.i64(3), s.text(2), s.text(4), s.text(5)});
    }
    std::map<std::string, std::vector<const RowQ*>> rows_of;
    {
        std::map<std::string, std::set<std::string>> cats_of;
        for (const auto& r : rows) {
            if (r.artifact.empty()) continue;
            rows_of[r.artifact].push_back(&r);
            if (r.state == "counted" || r.state == "held") cats_of[r.artifact].insert(r.category);
        }
        for (auto& [id, a] : arts) a.split = cats_of[id].size() >= 2;
    }
    std::vector<Ent> all;
    if (level == "row") {
        for (const auto& r : rows) {
            if (!only.empty() && r.artifact != only) continue;
            Ent e;
            auto a = arts.find(r.artifact);
            e.row = &r, e.art = a == arts.end() ? nullptr : &a->second;
            e.date = r.date, e.shop = r.store, e.category = r.category, e.state = r.state, e.amount = r.amount, e.t1 = r.ord;
            e.status = r.status, e.currency = r.currency;
            if (e.art)
                for (const auto& it : e.art->items)
                    if (it.category == r.category) e.items.push_back(&it);
            all.push_back(std::move(e));
        }
    } else {
        std::vector<const ArtQ*> order;
        for (const auto& [id, a] : arts)
            if (rows_of.count(id) && (only.empty() || id == only)) order.push_back(&a);
        std::sort(order.begin(), order.end(), [](const ArtQ* x, const ArtQ* y) { return x->pos < y->pos; });
        auto rank = [](const std::string& st) { return st == "counted" ? 0 : st == "held" ? 1 : 2; };
        for (const ArtQ* a : order)
            for (const auto& it : a->items) {
                const RowQ* best = nullptr;  // the item's row: of its category, counted before held before deleted
                for (const RowQ* r : rows_of[a->id])
                    if (r->category == it.category && (!best || rank(r->state) < rank(best->state))) best = r;
                Ent e;
                e.row = best, e.art = a, e.item = &it;
                e.date = best ? best->date : a->purchase_date;
                e.shop = best ? best->store : a->shop;
                e.category = it.category, e.amount = it.amount, e.state = best ? best->state : "deleted";
                e.status = best ? best->status : "posted", e.currency = a->currency;
                e.t1 = a->pos, e.t2 = it.idx;
                all.push_back(std::move(e));
            }
    }
    // totals (review fixes C and D, 2026-12-13): the periods' inclusion rule. `amount`: posted entries in yen (JPY);
    // pending ones are in `pending`; entries in another currency are in `other_currencies` (minor units of that
    // currency, never added to yen). Item level also gives `adjustments` and `unallocated` (yen): what the rows of the
    // same artifact categories carry beyond their items (receipt discounts and points spread by the allocation, row
    // edits; the remainder the items do not explain), so amount + adjustments + unallocated = the row-level amount.
    auto passes = [&](const std::string& state, const std::string& date, const std::string& cat) {
        return states.count(state) && (lo.empty() || date >= lo) && (hi.empty() || date <= hi) && (!cats || cats->count(cat));
    };
    std::vector<const Ent*> hits;
    int64_t total = 0, pend_n = 0, pend_amount = 0;
    std::map<std::string, std::pair<int64_t, int64_t>> other;  // currency -> (count, minor units)
    for (const auto& e : all) {
        if (!passes(e.state, e.date, e.category)) continue;
        hits.push_back(&e);
        if (e.currency == "JPY") {
            if (e.status == "posted") total += e.amount;
            else ++pend_n, pend_amount += e.amount;
        } else if (e.status == "posted") {
            auto& o = other[e.currency];
            o.first += 1, o.second += e.item ? e.amount : e.row->minor;
        }
    }
    // item level per status (posted / pending): the rows of each (artifact, category) that pass the filters against
    // the items of that category. An item belongs wholly to its category's first counted row (`best` above: its date,
    // state and status), and so does the artifact's stored remainder (unallocated); adjustments = those rows' yen
    // amount - their items - the remainder. So per status: items + adjustments + unallocated = the row-level amount,
    // also when one category's rows differ in status (split_row, then set_status on one part).
    int64_t adjustments[2] = {0, 0}, unallocated[2] = {0, 0};  // [0] posted, [1] pending
    if (level == "item") {
        using Key2 = std::pair<std::string, std::string>;
        std::map<Key2, std::array<int64_t, 2>> rowsum, itemsum;
        for (const auto& r : rows)
            if (!r.artifact.empty() && (only.empty() || r.artifact == only) && r.currency == "JPY" && passes(r.state, r.date, r.category))
                rowsum[{r.artifact, r.category}][r.status == "posted" ? 0 : 1] += r.amount;
        for (const Ent* e : hits)
            if (e->item && e->currency == "JPY") itemsum[{e->art->id, e->category}][e->status == "posted" ? 0 : 1] += e->amount;
        std::map<std::string, std::pair<std::string, int64_t>> un;  // artifact -> its stored remainder (category, amount)
        {
            Stmt s(db_, "SELECT artifact_id, category, amount FROM adjustment WHERE kind='unallocated'");
            while (s.step()) un[s.text(0)] = {s.opt_text(1).value_or(""), s.i64(2)};
        }
        auto rank = [](const std::string& st) { return st == "counted" ? 0 : st == "held" ? 1 : 2; };
        for (const auto& [k, sums] : rowsum) {
            int64_t u[2] = {0, 0};
            if (auto x = un.find(k.first); x != un.end() && x->second.first == k.second) {
                const RowQ* best = nullptr;  // as for the items: the category's first counted row
                for (const RowQ* r : rows_of[k.first])
                    if (r->category == k.second && (!best || rank(r->state) < rank(best->state))) best = r;
                if (best && best->currency == "JPY" && passes(best->state, best->date, best->category))
                    u[best->status == "posted" ? 0 : 1] = x->second.second;
            }
            const auto it = itemsum.find(k);
            for (int st = 0; st < 2; ++st) {
                unallocated[st] += u[st];
                adjustments[st] += sums[st] - (it == itemsum.end() ? 0 : it->second[st]) - u[st];
            }
        }
    }

    // ---- order (date_desc: newest first, then latest entered; amount_desc: largest first, then as date_desc) and page
    using Key = std::tuple<int64_t, std::string, int64_t, int64_t>;  // amount, date, t1, t2
    auto key_of = [](const Ent* e) { return Key{e->amount, e->date, e->t1, e->t2}; };
    auto less = [&](const Key& ka, const Key& kb) {  // ka comes first
        const auto& [a1, d1, x1, y1] = ka;
        const auto& [a2, d2, x2, y2] = kb;
        if (sort == "amount_desc" && a1 != a2) return a1 > a2;
        return std::tie(d2, x2, y2) < std::tie(d1, x1, y1);
    };
    std::stable_sort(hits.begin(), hits.end(), [&](const Ent* x, const Ent* y) { return less(key_of(x), key_of(y)); });
    const std::string tag = level + "|" + sort;
    size_t start = 0;
    if (!after.empty()) {  // keyset: the entries after the cursor's position, so a page never repeats or skips one
        J c = J::parse(unhex(after), nullptr, false);
        if (!c.is_array() || c.size() != 5 || c[0] != tag || !c[1].is_number_integer() || !c[2].is_string() || !c[3].is_number_integer() ||
            !c[4].is_number_integer())
            bad_cursor();
        const Key ck{c[1].get<int64_t>(), c[2].get<std::string>(), c[3].get<int64_t>(), c[4].get<int64_t>()};
        while (start < hits.size() && !less(ck, key_of(hits[start]))) ++start;
    }
    const size_t end = std::min(hits.size(), start + size_t(size));
    OJ list = OJ::array();
    for (size_t i = start; i < end; ++i) {
        const Ent& e = *hits[i];
        OJ o = OJ::object();
        if (e.item) {
            o["artifact_id"] = e.art->id;
            o["idx"] = e.item->idx;
            o["name"] = e.item->name;
            o["amount"] = e.amount;
            o["category"] = e.category;
            o["origin"] = e.item->origin;
            o["date"] = e.date;
            o["shop"] = e.shop;
            o["row_id"] = e.row ? OJ(e.row->row_id) : OJ(nullptr);
            o["state"] = e.state;
            o["status"] = e.status;
            o["currency"] = e.currency;
        } else {
            std::set<std::string> og;
            for (const ItemQ* it : e.items) og.insert(it->origin);
            o["row_id"] = e.row->row_id;
            o["artifact_id"] = e.art ? OJ(e.art->id) : OJ(nullptr);
            o["date"] = e.date;
            o["shop"] = e.shop;
            o["amount"] = e.amount;
            o["category"] = e.category;
            o["payment_method"] = e.row->pm;
            o["source"] = e.art ? e.art->kind : kind_of(e.row->source);
            o["state"] = e.state;
            o["origin"] = og.empty() ? OJ(nullptr) : og.size() == 1 ? OJ(*og.begin()) : OJ("mixed");
            o["items_n"] = int64_t(e.items.size());
            o["split"] = e.art && e.art->split;
            o["note"] = e.row->note;
            o["status"] = e.status;
            o["currency"] = e.currency;
        }
        list.push_back(o);
    }
    OJ out = OJ::object();
    out["level"] = level;
    out["entries"] = list;
    OJ oc = OJ::array();
    for (const auto& [cur, v] : other) oc.push_back(OJ{{"currency", cur}, {"count", v.first}, {"amount_minor", v.second}});
    OJ tot{{"count", int64_t(hits.size())}, {"amount", total}};
    if (level == "item") tot["adjustments"] = adjustments[0], tot["unallocated"] = unallocated[0];
    tot["pending"] = OJ{{"count", pend_n}, {"amount", pend_amount}};
    if (level == "item") tot["pending"]["adjustments"] = adjustments[1], tot["pending"]["unallocated"] = unallocated[1];
    tot["other_currencies"] = oc;
    out["totals"] = tot;
    if (end < hits.size()) {
        const auto [a, d, x, y] = key_of(hits[end - 1]);
        out["next"] = hex(py_dumps(OJ::array({tag, a, d, x, y})));
    } else out["next"] = nullptr;
    return out;
}

}  // namespace chobo::store
