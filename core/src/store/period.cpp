// The period engine: one function for month, quarter, quarter-to-date, year-to-date and year
// (docs/household-year-fixture.md sections 5-7). Integer arithmetic only.
#include <algorithm>
#include <cstdio>
#include <map>

#include "chobo.h"
#include "dates/civil.h"
#include "store/ledger.h"
#include "store/money.h"

namespace chobo::store {
namespace {

civil::Date iso(const std::string& s, const char* what) {
    try {
        return civil::from_iso(J(s));
    } catch (const PyError&) {
        invalid(std::string(what) + ": not a date YYYY-MM-DD: " + s);
    }
}

// same calendar date `years` later; 29 February becomes 28 February
civil::Date shift_year(civil::Date d, int years) {
    civil::Date r{d.y + years, d.m, d.d};
    if (!civil::valid(r.y, r.m, r.d)) r.d = 28;
    return r;
}

std::string month_key(int y, int m) {
    char b[16];
    std::snprintf(b, sizeof b, "%04d-%02d", y, m);
    return b;
}

struct PRow {
    std::string row_id, date, category, payment_method, store, store_key, status, source;
    int64_t amount = 0;
    bool claim = false;
    std::string currency;
    int64_t minor = 0;
    bool yen = true;  // in the yen figures: a JPY row, or (convert) a foreign row with a yen amount
};

}  // namespace

// An amount in a currency's minor units as the JSON number the reference writes (an integer for zero-digit
// currencies, else a float like a row's amount_original)
static OJ original_json(int64_t minor, int digits) {
    if (digits == 0) return OJ(minor);
    return float_token(dec_float_token(minor_to_dec(minor, digits)));
}

// Fixed items in force in the window (docs/store-and-periods.md "Fixed costs ..."). Budget months = `months` (the
// window's months from the book's first month) between the item's from and to. A JPY item: budget = amount per month,
// actual = its posted rows. A foreign item is kept in its own currency: budget_original = amount per month,
// actual_original = its posted rows' original amounts; its yen budget/actual are null unless the spec converts
// (convert: each month at that month's rate, half-up per month; a month without a rate makes the budget null and is
// listed in missing_rates; actual = the rows that have a yen amount). `outside` collects, per currency, the foreign
// budgets that are not in the yen totals.
void Ledger::fixed_blocks(OJ& doc, const Book& b, const std::vector<std::string>& months, const std::string& lo_s,
                          const std::string& hi_s, bool convert, std::map<std::string, i128>& outside, i128& total_budget) {
    std::map<std::string, std::map<std::string, std::string>> rates;  // currency -> month -> rate text
    {
        Stmt s(db_, "SELECT currency, month, rate FROM fx_rate");
        while (s.step()) rates[s.text(0)][s.text(1)] = s.text(2);
    }
    struct Act {
        i128 jpy = 0, minor = 0;
        bool any = false;
    };
    std::map<std::string, Act> actual;
    {
        Stmt s(db_, "SELECT f.item_id, r.amount_jpy, r.amount_minor, r.currency FROM fixed_actual f JOIN log_row r ON "
                    "r.row_id=f.row_id WHERE r.state='live' AND r.status='posted' AND r.date BETWEEN ? AND ?");
        s.args(lo_s, hi_s);
        while (s.step()) {
            Act& a = actual[s.text(0)];
            a.any = true;
            a.minor += s.i64(2);
            const bool in_yen = convert ? !s.null(1) : s.text(3) == "JPY";
            if (in_yen) a.jpy += s.i64(1);
        }
    }
    std::map<std::string, std::string> method_label(b.methods.begin(), b.methods.end());
    struct Block {
        OJ items = OJ::array();
        i128 budget_minor = 0, actual_minor = 0, budget_jpy = 0, actual_jpy = 0;
        std::vector<std::string> missing;
    };
    std::vector<std::pair<std::string, Block>> foreign;  // currency blocks, in the order of their first item
    OJ items = OJ::array();
    i128 total_actual = 0;
    total_budget = 0;
    Stmt s(db_, "SELECT id, label, payment_method, currency, amount_minor, from_month, to_month FROM fixed_item ORDER BY ord");
    while (s.step()) {
        const std::string id = s.text(0), cur = s.text(3), from = s.text(5);
        const auto to = s.opt_text(6);
        const int64_t minor = s.i64(4);
        std::vector<std::string> active;
        for (const auto& m : months)
            if (m >= from && (!to || m <= *to)) active.push_back(m);
        auto ai = actual.find(id);
        if (active.empty() && ai == actual.end()) continue;
        const Act act = ai == actual.end() ? Act{} : ai->second;
        OJ it;
        it["id"] = id;
        it["label"] = s.text(1);
        it["currency"] = cur;
        const int digits = b.currency_digits.count(cur) ? b.currency_digits.at(cur) : 0;
        const i128 budget_minor = i128(minor) * i128(active.size());
        std::optional<i128> bud;  // yen budget
        std::vector<std::string> missing;
        std::optional<std::string> rate;  // the one rate of all active months
        bool rates_differ = false;
        if (cur == "JPY") {
            bud = budget_minor;
        } else if (convert) {
            bud = 0;
            for (const auto& m : active) {
                auto ci = rates.find(cur);
                if (ci == rates.end() || !ci->second.count(m)) {
                    missing.push_back(m);
                    continue;
                }
                const std::string& r = ci->second.at(m);
                if (!rate) rate = r;
                else if (*rate != r) rates_differ = true;  // stored as canonical decimal text
                *bud += fx_to_jpy(minor, digits, parse_decimal(r));
            }
            if (!missing.empty()) bud.reset();
        }
        const bool yen_actual = cur == "JPY" || convert;
        it["budget"] = bud ? OJ(checked(*bud, "fixed budget")) : OJ(nullptr);
        it["actual"] = yen_actual ? OJ(checked(act.jpy, "fixed actual")) : OJ(nullptr);
        if (cur != "JPY") {
            it["budget_original"] = original_json(checked(budget_minor, "budget_original"), digits);
            it["actual_original"] = original_json(checked(act.minor, "actual_original"), digits);
            if (convert) {
                if (!missing.empty()) it["rate"] = nullptr;
                else if (rate && !rates_differ) it["rate"] = float_token(*rate);
            }
        }
        const std::string pm = s.text(2);
        it["payment_method"] = pm;
        auto li = method_label.find(pm);
        it["account"] = li == method_label.end() ? OJ(nullptr) : OJ(li->second);
        items.push_back(it);
        if (bud) total_budget += *bud;
        if (yen_actual) total_actual += act.jpy;
        if (cur != "JPY") {
            if (!bud) outside[cur] += budget_minor;  // kept in its own currency: outside the yen totals
            auto fi = std::find_if(foreign.begin(), foreign.end(), [&](const auto& x) { return x.first == cur; });
            if (fi == foreign.end()) fi = foreign.insert(foreign.end(), {cur, Block{}});
            Block& bl = fi->second;
            bl.items.push_back(it);
            bl.budget_minor += budget_minor;
            bl.actual_minor += act.minor;
            if (bud) bl.budget_jpy += *bud;
            bl.actual_jpy += act.jpy;
            for (const auto& m : missing)
                if (std::find(bl.missing.begin(), bl.missing.end(), m) == bl.missing.end()) bl.missing.push_back(m);
        }
    }
    OJ fixed;
    fixed["items"] = items;
    fixed["total_budget"] = checked(total_budget, "fixed total_budget");
    fixed["total_actual"] = checked(total_actual, "fixed total_actual");
    doc["fixed"] = fixed;
    OJ fo = OJ::array();
    for (auto& [cur, bl] : foreign) {
        const int digits = b.currency_digits.count(cur) ? b.currency_digits.at(cur) : 0;
        OJ x{{"currency", cur}, {"items", bl.items}, {"budget_original", original_json(checked(bl.budget_minor, "budget_original"), digits)},
             {"actual_original", original_json(checked(bl.actual_minor, "actual_original"), digits)}};
        if (convert) {
            std::sort(bl.missing.begin(), bl.missing.end());
            OJ m = OJ::array();
            for (const auto& v : bl.missing) m.push_back(v);
            x["subtotal_jpy"] = checked(bl.budget_jpy, "subtotal_jpy");
            x["subtotal_actual"] = checked(bl.actual_jpy, "subtotal_actual");
            x["missing_rates"] = m;
        }
        fo.push_back(x);
    }
    doc["foreign"] = fo;
}

OJ Ledger::period(const J& spec) {
    if (!spec.is_object()) invalid("period spec must be a JSON object");
    auto str = [&](const char* k) -> std::string {
        auto it = spec.find(k);
        if (it == spec.end() || !it->is_string()) invalid(std::string("'") + k + "' must be a string");
        return it->get<std::string>();
    };
    const std::string kind = str("kind");
    static const char* kinds[] = {"month", "quarter", "quarter_to_date", "year_to_date", "year"};
    if (std::find_if(std::begin(kinds), std::end(kinds), [&](const char* k) { return kind == k; }) == std::end(kinds))
        invalid("unknown period kind " + kind);
    const civil::Date start = iso(str("start"), "start"), end = iso(str("end"), "end");
    if (end < start) invalid("period end before start");
    std::optional<civil::Date> as_of;
    if (spec.contains("as_of") && !spec["as_of"].is_null()) as_of = iso(str("as_of"), "as_of");
    const civil::Date hi = as_of && *as_of < end ? *as_of : end;
    bool with_fixed = false;  // the fixed-cost blocks (docs/store-and-periods.md "Fixed costs in periods")
    if (spec.contains("with_fixed")) {
        if (!spec["with_fixed"].is_boolean()) invalid("'with_fixed' must be true or false");
        with_fixed = spec["with_fixed"].get<bool>();
    }
    // currencies are kept separate (owner ruling 2026-12-13): by default a foreign-currency row is in no yen figure
    // and is reported in other_currencies; "convert": true counts the foreign rows that have a yen amount (the
    // contract's documents and fixtures)
    bool convert = false;
    if (spec.contains("convert")) {
        if (!spec["convert"].is_boolean()) invalid("'convert' must be true or false");
        convert = spec["convert"].get<bool>();
    }
    Book b = book();
    if (b.book_start.empty()) fail_code(CHOBO_ERR_INVALID_INPUT, "not_set_up", "the book is not set up");
    const civil::Date book_start = iso(b.book_start, "book_start");
    const std::string lo_s = start.iso(), hi_s = hi.iso();

    // ---- rows in the window (ledger only: held, discarded and deleted rows count nowhere)
    std::vector<PRow> rows;
    {
        Stmt s(db_, "SELECT row_id,date,category,amount_jpy,payment_method,store,store_key,claim,status,source,currency,"
                    "amount_minor FROM log_row WHERE state='live' AND date BETWEEN ? AND ? ORDER BY date, row_id");
        s.args(lo_s, hi_s);
        while (s.step())
            rows.push_back(PRow{s.text(0), s.text(1), s.text(2), s.text(4), s.text(5), s.text(6), s.text(8), s.text(9),
                                s.i64(3), s.i64(7) != 0, s.text(10), s.i64(11),
                                convert ? !s.null(3) : s.text(10) == "JPY"});
    }
    std::map<std::string, std::vector<std::pair<std::string, int64_t>>> parts;
    {
        Stmt s(db_, "SELECT p.row_id, p.method, p.amount FROM payment_part p JOIN log_row r ON r.row_id=p.row_id "
                    "WHERE r.state='live' AND r.date BETWEEN ? AND ? ORDER BY p.row_id, p.idx");
        s.args(lo_s, hi_s);
        while (s.step()) parts[s.text(0)].emplace_back(s.text(1), s.i64(2));
    }

    i128 total = 0, refunds = 0, claim = 0, pend_amount = 0;
    int64_t pend_rows = 0, posted_rows = 0;
    std::map<std::string, i128> cat_actual, pm_sum, src_sum;
    std::map<std::string, bool> cat_seen;
    std::map<std::string, i128> var_actual;  // with_fixed: posted yen rows whose source is not "fixed"
    std::map<std::string, bool> var_seen;
    i128 var_total = 0;
    struct Shop {
        std::string store;
        i128 amount = 0;
        int64_t rows = 0;
        size_t first = 0;
    };
    std::map<std::string, Shop> shops;
    struct Other {
        int64_t rows = 0;
        i128 minor = 0, budget = 0;
    };
    std::map<std::string, Other> other;  // currency -> what is outside the yen figures
    for (const auto& r : rows) {
        if (!r.yen) {
            if (r.status == "posted") {
                Other& o = other[r.currency];
                ++o.rows;
                o.minor += r.minor;
            }
            continue;
        }
        if (r.status == "pending") {
            ++pend_rows;
            pend_amount += r.amount;
            continue;
        }
        ++posted_rows;
        total += r.amount;
        if (r.amount < 0) refunds += r.amount;
        if (r.claim) claim += r.amount;
        cat_actual[r.category] += r.amount;
        cat_seen[r.category] = true;
        if (r.source != "fixed") var_actual[r.category] += r.amount, var_seen[r.category] = true, var_total += r.amount;
        auto pi = parts.find(r.row_id);
        if (r.payment_method == "mixed" && pi != parts.end())
            for (const auto& p : pi->second) pm_sum[p.first] += p.second;
        else pm_sum[r.payment_method] += r.amount;
        src_sum[r.source] += r.amount;
        if (!r.store_key.empty()) {
            auto [it, fresh] = shops.try_emplace(r.store_key);
            if (fresh) it->second.store = r.store, it->second.first = shops.size();
            it->second.amount += r.amount;
            ++it->second.rows;
        }
    }

    // ---- budgets: every month that intersects [start, hi] and is not before the book's first month
    std::vector<std::string> months;
    const std::string book_month = month_key(book_start.y, book_start.m);
    for (int y = start.y, m = start.m; y < hi.y || (y == hi.y && m <= hi.m);) {
        std::string k = month_key(y, m);
        if (k >= book_month) months.push_back(k);
        if (++m == 13) m = 1, ++y;
    }
    // category -> (from, monthly) ascending; monthly null (pass15f): no budget from that month until a later record
    std::map<std::string, std::vector<std::pair<std::string, std::optional<int64_t>>>> budgets;
    {
        Stmt s(db_, "SELECT category, from_month, monthly FROM budget WHERE set_id=? ORDER BY category, from_month");
        s.args(b.set_id);
        while (s.step())
            budgets[s.text(0)].emplace_back(s.text(1), s.opt_i64(2));
    }

    OJ doc;
    doc["kind"] = kind;
    doc["start"] = start.iso();
    doc["end"] = end.iso();
    if (as_of) doc["as_of"] = as_of->iso();
    doc["total"] = checked(total, "total");
    doc["refunds"] = checked(refunds, "refunds");
    doc["claim_total"] = checked(claim, "claim_total");
    doc["pending"] = OJ{{"rows", pend_rows}, {"amount", checked(pend_amount, "pending")}};
    OJ by_cat = OJ::object();
    i128 budget_total = 0, budgeted_actual = 0;
    OJ over_cats = OJ::array();
    std::map<std::string, std::optional<i128>> cat_budget;  // v4 by_group: each category's budget over the window
    for (const auto& [cat, label] : b.categories) {
        std::optional<i128> bud;
        auto bi = budgets.find(cat);
        if (bi != budgets.end())
            for (const auto& mk : months) {
                const std::pair<std::string, std::optional<int64_t>>* in_force = nullptr;
                for (const auto& x : bi->second)
                    if (x.first <= mk) in_force = &x;
                // a month whose record in force is null has no budget: it adds nothing (the budget stays null when
                // no month of the window has one, so the category is outside budget_total and never over)
                if (in_force && in_force->second) bud = bud.value_or(0) + *in_force->second;
            }
        cat_budget[cat] = bud;
        if (!bud && !cat_seen.count(cat)) continue;
        i128 act = cat_actual.count(cat) ? cat_actual[cat] : 0;
        OJ c;
        c["actual"] = checked(act, "actual");
        c["budget"] = bud ? OJ(checked(*bud, "budget")) : OJ(nullptr);
        c["remaining"] = bud ? OJ(checked(*bud - act, "remaining")) : OJ(nullptr);
        bool over = bud && act > *bud;
        c["over"] = over;
        if (bud) budget_total += *bud, budgeted_actual += act;
        if (over) over_cats.push_back(cat);
        by_cat[cat] = c;
    }
    doc["by_category"] = by_cat;
    doc["budget_total"] = checked(budget_total, "budget_total");
    doc["budgeted_actual"] = checked(budgeted_actual, "budgeted_actual");
    doc["over"] = budget_total != 0 && budgeted_actual > budget_total;
    doc["over_categories"] = over_cats;
    OJ by_pm = OJ::object();
    for (const auto& [id, label] : b.methods)
        if (pm_sum.count(id)) by_pm[id] = checked(pm_sum[id], "by_payment_method");
    for (const auto& [id, v] : pm_sum)  // ids outside the list, alphabetically (std::map order = code point order)
        if (!by_pm.contains(id)) by_pm[id] = checked(v, "by_payment_method");
    doc["by_payment_method"] = by_pm;
    OJ by_src = OJ::object();
    for (const char* s : {"receipt", "manual", "import", "fixed"}) by_src[s] = checked(src_sum.count(s) ? src_sum[s] : 0, "by_source");
    doc["by_source"] = by_src;
    std::vector<const Shop*> sv;
    for (const auto& kv : shops) sv.push_back(&kv.second);
    std::sort(sv.begin(), sv.end(), [](const Shop* a, const Shop* b2) {
        if (a->amount != b2->amount) return a->amount > b2->amount;
        if (a->rows != b2->rows) return a->rows > b2->rows;
        if (a->store != b2->store) return a->store < b2->store;  // char_traits<char>: unsigned bytes = code points
        return a->first < b2->first;
    });
    OJ top = OJ::array();
    for (size_t i = 0; i < sv.size() && i < 5; ++i)
        top.push_back(OJ{{"store", sv[i]->store}, {"amount", checked(sv[i]->amount, "top_shops")}, {"rows", sv[i]->rows}});
    doc["top_shops"] = top;
    doc["rows"] = posted_rows;
    auto count = [&](const char* where) {
        Stmt s(db_, std::string("SELECT count(*) FROM intake WHERE count_date BETWEEN ? AND ? AND ") + where);
        s.args(lo_s, hi_s);
        s.step();
        return s.i64(0);
    };
    doc["flagged"] = count("kind='purchase' AND outcome='flagged_possible_duplicate'");
    doc["deleted_duplicates"] = count("kind='purchase' AND outcome='flagged_possible_duplicate' AND decision='delete'");
    doc["rejected"] = count("kind IN ('purchase','file') AND outcome IN ('rejected_same_receipt','rejected_same_file')");
    // v4 (books with a classifier): group totals over each group's subtree, in tree pre-order (contract §6.2)
    std::vector<std::pair<std::string, std::vector<std::string>>> groups;
    if (!b.classifier.empty())
        for (const auto& [cat, label] : b.categories)
            if (!b.children(cat).empty()) groups.emplace_back(cat, b.subtree(cat));
    if (!b.classifier.empty()) {
        OJ bg = OJ::object();
        for (const auto& [g, members] : groups) {
            i128 act = 0;
            std::optional<i128> bud;
            OJ m = OJ::array();
            for (const auto& c : members) {
                m.push_back(c);
                if (cat_actual.count(c)) act += cat_actual[c];
                auto bi = cat_budget.find(c);
                if (bi != cat_budget.end() && bi->second) bud = bud.value_or(0) + *bi->second;
            }
            OJ x;
            x["members"] = m;
            x["actual"] = checked(act, "actual");
            x["budget"] = bud ? OJ(checked(*bud, "budget")) : OJ(nullptr);
            x["remaining"] = bud ? OJ(checked(*bud - act, "remaining")) : OJ(nullptr);
            x["over"] = bud && act > *bud;
            bg[g] = x;
        }
        doc["by_group"] = bg;
    }

    {
        OJ fixed_doc;
        std::map<std::string, i128> outside;
        i128 fixed_budget = 0;
        if (with_fixed) fixed_blocks(fixed_doc, b, months, lo_s, hi_s, convert, outside, fixed_budget);
        for (const auto& [cur, v] : outside) other[cur].budget += v;
        if (!convert || !other.empty()) {
            OJ oc = OJ::array();
            for (const auto& [cur, o] : other) {  // currency code order
                const int digits = b.currency_digits.count(cur) ? b.currency_digits.at(cur) : 0;
                OJ x{{"currency", cur}, {"rows", o.rows}, {"actual_original", original_json(checked(o.minor, "actual_original"), digits)}};
                if (with_fixed) x["budget_original"] = original_json(checked(o.budget, "budget_original"), digits);
                oc.push_back(x);
            }
            doc["other_currencies"] = oc;
        }
        if (with_fixed) {
            doc["fixed"] = fixed_doc["fixed"];
            doc["foreign"] = fixed_doc["foreign"];
            doc["budget_all"] = checked(budget_total + fixed_budget, "budget_all");
            doc["actual_all"] = checked(total, "actual_all");
            // the variable-budget table (やりくり費): rows that are not fixed-cost rows; same budgets as by_category
            doc["variable_budget"] = checked(budget_total, "variable_budget");
            doc["variable_actual"] = checked(var_total, "variable_actual");
            doc["variable_remaining"] = checked(budget_total - var_total, "variable_remaining");
            OJ vb = OJ::object();
            for (const auto& [cat, label] : b.categories) {
                const auto& bud = cat_budget[cat];
                if (!bud && !var_seen.count(cat)) continue;
                i128 act = var_actual.count(cat) ? var_actual[cat] : 0;
                OJ c;
                c["actual"] = checked(act, "actual");
                c["budget"] = bud ? OJ(checked(*bud, "budget")) : OJ(nullptr);
                c["remaining"] = bud ? OJ(checked(*bud - act, "remaining")) : OJ(nullptr);
                c["over"] = bool(bud && act > *bud);
                vb[cat] = c;
            }
            doc["variable_by_category"] = vb;
        }
    }

    // ---- year-on-year
    civil::Date ls = shift_year(start, -1), le = shift_year(hi, -1);
    if (le < book_start) {
        doc["yoy"] = nullptr;
        return doc;
    }
    bool partial = ls < book_start;
    if (partial) ls = book_start;
    civil::Date ts = partial ? shift_year(ls, 1) : start;
    auto sums = [&](const civil::Date& a, const civil::Date& z) {
        std::map<std::string, i128> m;
        Stmt s(db_, std::string("SELECT category, sum(amount_jpy) FROM log_row WHERE state='live' AND status='posted' AND ") +
                        (convert ? "amount_jpy IS NOT NULL" : "currency='JPY'") + " AND date BETWEEN ? AND ? GROUP BY category");
        s.args(a.iso(), z.iso());
        while (s.step()) m[s.text(0)] = s.i64(1);
        return m;
    };
    auto tm = sums(ts, hi), lm = sums(ls, le);
    i128 tt = 0, lt = 0;
    for (const auto& kv : tm) tt += kv.second;
    for (const auto& kv : lm) lt += kv.second;
    auto cmp = [](i128 t, i128 l) {
        int64_t t64 = checked(t, "yoy"), l64 = checked(l, "yoy");
        std::string p = pct_token(t64, l64);
        return OJ{{"this", t64}, {"last", l64}, {"diff", checked(t - l, "yoy")}, {"pct", p == "null" ? OJ(nullptr) : float_token(p)}};
    };
    OJ y;
    y["window_this"] = OJ::array({ts.iso(), hi.iso()});
    y["window_last"] = OJ::array({ls.iso(), le.iso()});
    y["partial"] = partial;
    y["total"] = cmp(tt, lt);
    OJ yc = OJ::object();
    for (const auto& [cat, label] : b.categories) {
        i128 t = tm.count(cat) ? tm[cat] : 0, l = lm.count(cat) ? lm[cat] : 0;
        if (t != 0 || l != 0) yc[cat] = cmp(t, l);
    }
    y["by_category"] = yc;
    if (!b.classifier.empty()) {
        OJ yg = OJ::object();
        for (const auto& [g, members] : groups) {
            i128 t = 0, l = 0;
            for (const auto& c : members) {
                if (tm.count(c)) t += tm[c];
                if (lm.count(c)) l += lm[c];
            }
            yg[g] = cmp(t, l);
        }
        y["by_group"] = yg;
    }
    doc["yoy"] = y;
    return doc;
}

}  // namespace chobo::store
