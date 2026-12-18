#include "store/allocate.h"

#include <map>
#include <optional>

#include "chobo.h"
#include "store/args.h"
#include "store/db.h"
#include "store/money.h"

namespace chobo::store {
using namespace args;
namespace {

std::optional<int64_t> opt_int(const J& o, const char* k) {
    auto it = o.find(k);
    if (it == o.end() || it->is_null()) return std::nullopt;
    if (!it->is_number_integer()) invalid(std::string(k) + " must be an integer or null");
    return it->get<int64_t>();
}

int64_t abs64(int64_t x) { return x < 0 ? -x : x; }

}  // namespace

Allocation allocate_receipt(int64_t total, const std::string& default_category, const J& receipt, const J& item_categories) {
    if (!receipt.is_object()) invalid("allocation: receipt facts must be an object");
    const J& items = opt_arr(receipt, "items");
    if (items.empty()) invalid("allocation: the receipt has no items");
    const size_t n = items.size();
    std::vector<int64_t> amount(n);
    std::vector<int> rate(n);  // 8, 10, or 0 = not read
    bool has[2] = {false, false};
    for (size_t i = 0; i < n; ++i) {
        const J& it = items[i];
        if (!it.is_object()) invalid("allocation: items[" + std::to_string(i) + "] must be an object");
        amount[i] = req_int(it, "amount");
        if (amount[i] < 0) invalid("allocation: item amounts must be >= 0");
        const auto r = opt_int(it, "tax_rate");
        if (r && *r != 8 && *r != 10) invalid("allocation: item tax_rate must be 8, 10 or null");
        rate[i] = r ? int(*r) : 0;
        if (r) has[*r == 8 ? 0 : 1] = true;
    }
    const auto t8 = opt_int(receipt, "tax_8"), t10 = opt_int(receipt, "tax_10");
    if (t8.value_or(0) > 0) has[0] = true;
    if (t10.value_or(0) > 0) has[1] = true;
    // 0. items without a rate: the receipt's only rate (items' rates and printed taxes) if there is one; otherwise
    //    (both rates, or none known) a group of their own, without tax of its own
    Allocation out;
    for (size_t i = 0; i < n; ++i) {
        if (rate[i]) continue;
        if (has[0] != has[1]) {
            rate[i] = has[0] ? 8 : 10;
            out.rate_assumed.emplace_back(int64_t(i), rate[i]);
        } else out.rate_unknown.push_back(int64_t(i));
    }
    auto bucket = [&](size_t i) { return rate[i] == 8 ? 0 : rate[i] == 10 ? 1 : 2; };
    // categories per item: listed ones, the rest keep the receipt's category
    std::vector<std::string> cat(n, default_category);
    std::vector<bool> seen(n, false);
    if (!item_categories.is_null() && !item_categories.is_array()) invalid("item_categories must be an array");
    for (const J& ic : item_categories.is_array() ? item_categories : J::array()) {
        const int64_t k = req_int(ic, "index");
        if (k < 0 || size_t(k) >= n) invalid("item_categories: index " + std::to_string(k) + " is not an item");
        if (seen[size_t(k)]) invalid("item_categories: index " + std::to_string(k) + " is listed twice");
        seen[size_t(k)] = true;
        cat[size_t(k)] = req_str(ic, "category");
    }
    // 1. item discounts (adjustments with "item") come off their item
    std::vector<int64_t> net = amount;
    int64_t rate_adj[2] = {0, 0}, points = 0;  // [8%, 10%], tax_rate null and no item
    for (const J& a : opt_arr(receipt, "adjustments")) {
        if (!a.is_object()) invalid("allocation: adjustments must be objects");
        const int64_t v = req_int(a, "amount");
        if (v < 0) invalid("allocation: adjustment amounts must be >= 0 (a discount is a positive amount)");
        auto item = opt_int(a, "item");
        auto r = opt_int(a, "tax_rate");
        if (r && *r != 8 && *r != 10) invalid("allocation: adjustment tax_rate must be 8, 10 or null");
        if (item) {
            if (*item < 0 || size_t(*item) >= n) invalid("allocation: adjustment item " + std::to_string(*item) + " is not an item");
            net[size_t(*item)] -= v;
            if (net[size_t(*item)] < 0) invalid("allocation: a discount is larger than its item");
        } else if (r) rate_adj[*r == 8 ? 0 : 1] += v;
        else points += v;
    }
    // 2. per tax rate: items less the rate's receipt discounts
    int64_t g[3] = {0, 0, 0};  // 8%, 10%, rate unknown
    for (size_t i = 0; i < n; ++i) g[bucket(i)] += net[i];
    for (int r = 0; r < 2; ++r) {
        if (rate_adj[r] > g[r]) invalid("allocation: a discount at a tax rate is larger than that rate's items");
        g[r] -= rate_adj[r];
    }
    // 3. tax-exclusive or tax-inclusive: whichever explains the total; exclusive needs printed taxes
    const int64_t taxes = t8.value_or(0) + t10.value_or(0);
    const int64_t e_incl = g[0] + g[1] + g[2] - points, e_excl = e_incl + taxes;
    bool exclusive = false;
    if (taxes > 0 && e_excl == total) exclusive = true;
    else if (e_incl == total) exclusive = false;
    else if (taxes > 0 && abs64(total - e_excl) < abs64(total - e_incl)) exclusive = true;
    int64_t tx8 = exclusive ? t8.value_or(0) : 0, tx10 = exclusive ? t10.value_or(0) : 0, txu = 0;
    if (exclusive && g[2] > 0 && taxes > 0 && g[0] + g[1] + g[2] > 0) {
        // rate-unknown items take the printed taxes' share of their amount; the rates give it up in proportion
        txu = split_alloc(taxes, {g[0] + g[1], g[2]})[1];
        if (txu > 0) {
            std::vector<int64_t> back = split_alloc(txu, {tx8, tx10});
            tx8 -= back[0], tx10 -= back[1];
        }
    }
    int64_t y[3] = {g[0] + tx8, g[1] + tx10, g[2] + txu};
    // 4. point use / receipt discounts without a rate: over the groups in proportion to their amounts
    if (points > 0) {
        if (points > y[0] + y[1] + y[2]) invalid("allocation: point use is larger than the items");
        std::vector<int64_t> p = g[2] > 0 || !out.rate_unknown.empty() ? split_alloc(points, {y[0], y[1], y[2]})
                                                                        : split_alloc(points, {y[0], y[1]});
        for (size_t k = 0; k < p.size(); ++k) y[k] -= p[k];
    }
    // 5. each rate's amount over its categories in proportion to their net item amounts
    std::vector<std::string> order;  // categories by first item
    std::map<std::string, size_t> pos;
    for (size_t i = 0; i < n; ++i)
        if (!pos.count(cat[i])) pos[cat[i]] = order.size(), order.push_back(cat[i]);
    std::vector<int64_t> part(order.size(), 0);
    for (int r = 0; r < 3; ++r) {
        std::vector<size_t> cats;
        std::vector<int64_t> w;
        std::vector<int64_t> count;
        for (size_t i = 0; i < n; ++i) {
            if (bucket(i) != r) continue;
            size_t c = pos[cat[i]];
            size_t k = 0;
            while (k < cats.size() && cats[k] != c) ++k;
            if (k == cats.size()) cats.push_back(c), w.push_back(0), count.push_back(0);
            w[k] += net[i];
            count[k] += 1;
        }
        if (cats.empty()) continue;  // no items in this group (any tax printed for it stays unexplained)
        int64_t ws = 0;
        for (int64_t x : w) ws += x;
        std::vector<int64_t> s = split_alloc(y[r], ws > 0 ? w : count);  // all items 0 yen: by item count
        for (size_t k = 0; k < cats.size(); ++k) part[cats[k]] += s[k];
    }
    // 6. the main category: the largest part (ties: the receipt's own category if tied, else the first)
    int64_t sum = 0, best = 0;
    for (int64_t x : part) sum += x, best = std::max(best, x);
    size_t main = 0;
    bool found = false;
    if (pos.count(default_category) && part[pos[default_category]] == best) main = pos[default_category], found = true;
    for (size_t k = 0; !found && k < part.size(); ++k)
        if (part[k] == best) main = k, found = true;
    out.mode = exclusive ? "exclusive" : "inclusive";
    out.unallocated = checked(i128(total) - sum, "allocation");
    part[main] = checked(i128(part[main]) + out.unallocated, "allocation");
    out.main_category = order[main];
    for (size_t k = 0; k < order.size(); ++k) {
        if (part[k] < 0)
            fail_code(CHOBO_ERR_INVALID_INPUT, "unallocatable",
                      "allocation: the items explain " + std::to_string(sum) + " yen of " + std::to_string(total) +
                          "; the main category's part would be negative");
        if (part[k] == 0) continue;
        AllocPart p;
        p.category = order[k];
        p.amount = part[k];
        for (size_t i = 0; i < n; ++i)
            if (cat[i] == order[k]) p.items.push_back(int64_t(i));
        out.parts.push_back(std::move(p));
    }
    return out;
}

OJ allocation_doc(const Allocation& a) {
    OJ parts = OJ::array();
    for (const auto& p : a.parts) parts.push_back(OJ{{"category", p.category}, {"amount", p.amount}, {"items", p.items}});
    OJ d{{"mode", a.mode}, {"parts", parts}, {"main_category", a.main_category}, {"unallocated", a.unallocated}};
    if (!a.rate_assumed.empty()) {  // only when some item had no tax_rate
        OJ ra = OJ::array();
        for (const auto& [i, r] : a.rate_assumed) ra.push_back(OJ{{"index", i}, {"tax_rate", r}});
        d["rate_assumed"] = ra;
    }
    if (!a.rate_unknown.empty()) d["rate_unknown"] = a.rate_unknown;
    return d;
}

}  // namespace chobo::store
