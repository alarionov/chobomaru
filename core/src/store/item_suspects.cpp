#include "store/item_suspects.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <functional>
#include <map>
#include <optional>
#include <set>

#include "dates/dates.h"
#include "regex/pyre.h"
#include "unicode/ucd.h"
#include "util/pyhelp.h"
#include "store/text.h"

namespace chobo::store {

namespace {
using uc::u32;

constexpr size_t kMaxAllItems = 25, kMaxRemove = 3, kMaxProposals = 5;
const char* const kSummaryWords[] = {"小計", "合計", "総計", "値引", "割引", "ポイント", "消費税", "内税", "外税", "税込", "税抜",
                                     "対象額", "お預", "預り", "預かり", "お釣", "釣銭", "おつり", "クーポン", "現計", "支払"};

struct Rx {
    // qty-markers rules.py (eval/experiments/qty-markers/qtymark/rules.py), counters longest first
    pyre::Regex qty{U"([(\\[])?\\s*(\\d{1,3})\\s*(セット|set|SET|Set|pcs|PCS|コ|個|点|ケ|ヶ|本|枚|袋|杯|皿|pc|PC)\\s*([)\\]])?", false,
                    nullptr};
    pyre::Regex misread{U"(\\()?\\s*(\\d{1,2})\\s*\\](\\))?", false, nullptr};
    pyre::Regex bare{U"([(\\[])?\\s*(\\d{1,2})\\s*([)\\]])?", false, nullptr};
    pyre::Regex price_token{U"[内外特]?[-−]?[¥\\\\]?[-−]?(\\d{1,3}(?:,\\d{3})+|\\d+)[円外内込※*軽税]?", false, nullptr};
    pyre::Regex number{U"\\d{1,3}(?:,\\d{3})+|\\d+", false, nullptr};
};
const Rx& rx() {
    static const Rx r;
    return r;
}

u32 nfkc_of(const J& v) { return v.is_string() ? uc::nfkc(py::Ustr(v)) : u32(); }
u32 key_of(const J& v) {
    u32 out;
    for (char32_t c : nfkc_of(v))
        if (!uc::is_space(c)) out.push_back(c);
    return out;
}
std::vector<u32> split_ws(const u32& s) {  // str.split()
    std::vector<u32> out;
    size_t i = 0;
    while (i < s.size()) {
        while (i < s.size() && uc::is_space(s[i])) ++i;
        size_t j = i;
        while (j < s.size() && !uc::is_space(s[j])) ++j;
        if (j > i) out.push_back(s.substr(i, j - i));
        i = j;
    }
    return out;
}
// int(digit string): nullopt when too long for int64 (no item amount can equal it)
std::optional<int64_t> to_int(const u32& digits) {
    if (digits.empty() || digits.size() > 18) return std::nullopt;
    int64_t v = 0;
    for (char32_t c : digits) {
        int d = uc::decimal_value(c);
        if (d < 0) return std::nullopt;
        v = v * 10 + d;
    }
    return v;
}
u32 drop_commas(const u32& s) {
    u32 o;
    for (char32_t c : s)
        if (c != U',') o.push_back(c);
    return o;
}
u32 digits_of(const u32& s) {
    u32 o;
    for (char32_t c : s)
        if (uc::is_digit(c)) o.push_back(c);
    return o;
}
bool contains(const u32& hay, const u32& needle) { return hay.find(needle) != u32::npos; }

// rules.token_class, the classes needed here: "qty", "qty_misread", "bare", else ""
std::string token_class(const u32& text) {
    u32 t = uc::strip(uc::nfkc(text));
    pyre::Match m;
    if (rx().qty.fullmatch(t, m)) return "qty";
    if (rx().misread.fullmatch(t, m) && m.has(1) == m.has(3)) return "qty_misread";
    if (rx().bare.fullmatch(t, m)) {
        bool o = m.has(1), c = m.has(3);
        if (!o && !c) return "bare";
        if (o && c && (t[size_t(m.start(1))] == U'(') == (t[size_t(m.start(3))] == U')')) return "bare";
    }
    return "";
}

bool num(const J& v) { return v.is_number(); }
std::optional<std::array<double, 4>> box_of(const J& ln) {
    if (!ln.is_object() || !ln.contains("box")) return std::nullopt;
    const J& b = ln["box"];
    if (!b.is_array() || b.size() < 4) return std::nullopt;
    for (int k = 0; k < 4; ++k)
        if (!num(b[size_t(k)])) return std::nullopt;
    return std::array<double, 4>{b[0].get<double>(), b[1].get<double>(), b[2].get<double>(), b[3].get<double>()};
}
double iou(const std::array<double, 4>& a, const std::array<double, 4>& b) {
    double ix = std::max(0.0, std::min(a[2], b[2]) - std::max(a[0], b[0]));
    double iy = std::max(0.0, std::min(a[3], b[3]) - std::max(a[1], b[1]));
    double inter = ix * iy;
    double u = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter;
    return u > 0 ? inter / u : 0.0;
}
bool centre_in(const std::array<double, 4>& a, const std::array<double, 4>& b) {
    double cx = (a[0] + a[2]) / 2, cy = (a[1] + a[3]) / 2;
    return b[0] <= cx && cx <= b[2] && b[1] <= cy && cy <= b[3];
}

std::vector<J> norm_lines(const J& lines) {
    std::vector<J> out;
    if (lines.is_string()) {
        const std::string& t = lines.get_ref<const std::string&>();
        for (size_t a = 0;;) {
            size_t b = t.find('\n', a);
            out.push_back(J{{"text", t.substr(a, b == std::string::npos ? std::string::npos : b - a)}});
            if (b == std::string::npos) break;
            a = b + 1;
        }
        return out;
    }
    if (!lines.is_array()) return out;
    for (const auto& x : lines) out.push_back(x.is_object() ? x : J{{"text", x.is_string() ? x : J("")}});
    return out;
}
const J& text_of(const J& ln) {
    static const J none;
    auto it = ln.find("text");
    return it == ln.end() ? none : *it;
}
std::optional<int64_t> int_of(const J& v) {
    if (v.is_number_integer() && !(v.is_number_unsigned() && v.get<uint64_t>() > uint64_t(INT64_MAX))) return v.get<int64_t>();
    return std::nullopt;
}
}  // namespace

OJ item_suspects(const J& answer, const J& lines, const J& alt_lines) {
    const std::vector<J> ls = norm_lines(lines);
    std::vector<std::pair<std::array<double, 4>, J>> alt;  // (box, line)
    if (!alt_lines.is_null())
        for (const J& x : norm_lines(alt_lines))
            if (auto b = box_of(x)) alt.emplace_back(*b, x);
    const size_t L = ls.size();
    std::vector<u32> texts(L), keys(L);
    std::map<int64_t, std::vector<std::pair<size_t, u32>>> value_tokens;
    std::set<int64_t> qty_values;
    std::map<int64_t, int64_t> printed;
    std::vector<std::set<int64_t>> nums(L);
    for (size_t i = 0; i < L; ++i) {
        texts[i] = nfkc_of(text_of(ls[i]));
        keys[i] = key_of(text_of(ls[i]));
        for (const u32& t : split_ws(texts[i])) {
            pyre::Match m;
            if (rx().price_token.fullmatch(t, m))
                if (auto v = to_int(drop_commas(m.str(t, 1)))) value_tokens[*v].emplace_back(i, t);
            if (!token_class(t).empty())
                if (auto v = to_int(digits_of(t))) qty_values.insert(*v);
        }
        for (const auto& m : rx().number.finditer(texts[i]))
            if (auto v = to_int(drop_commas(m.str(texts[i])))) {
                printed[*v] += 1;
                nums[i].insert(*v);
            }
    }
    auto price_formatted = [](const u32& t) {
        return contains(t, U"¥") || contains(t, U"\\") || contains(t, U",") || (!t.empty() && t.back() == U'円');
    };
    auto centre_y = [&](size_t i) -> std::optional<double> {
        auto b = box_of(ls[i]);
        if (!b) return std::nullopt;
        return ((*b)[1] + (*b)[3]) / 2;
    };
    auto same_row = [&](size_t i, size_t j) {
        if (i == j) return true;
        const J& ri = ls[i].is_object() && ls[i].contains("row") ? ls[i]["row"] : J();
        const J& rj = ls[j].is_object() && ls[j].contains("row") ? ls[j]["row"] : J();
        if (!ri.is_null() && !rj.is_null() && !ri.is_boolean() && !rj.is_boolean()) return ri == rj;
        auto bi = box_of(ls[i]), bj = box_of(ls[j]);
        if (!bi || !bj) return false;
        double c = ((*bi)[1] + (*bi)[3]) / 2;
        return (*bj)[1] <= c && c <= (*bj)[3];
    };

    const J& its = answer.is_object() && answer.contains("items") && answer["items"].is_array() ? answer["items"] : J::array();
    const size_t n = its.size();
    std::vector<J> items(n);
    std::vector<std::optional<int64_t>> amts(n);
    for (size_t k = 0; k < n; ++k) {
        items[k] = its[k].is_object() ? its[k] : J::object();
        if (items[k].contains("amount")) amts[k] = int_of(items[k]["amount"]);
    }
    std::vector<std::vector<size_t>> src(n), name_src(n);
    std::vector<bool> has_src(n, false), has_name(n, false), anchored(n, false), formatted(n, false);
    std::vector<std::vector<std::string>> reasons(n);
    for (size_t k = 0; k < n; ++k) {
        const u32 nk = key_of(items[k].contains("name") ? items[k]["name"] : J());
        if (!nk.empty()) {
            std::vector<size_t> hit;
            for (size_t i = 0; i < L; ++i)
                if (contains(keys[i], nk)) hit.push_back(i);
            std::stable_sort(hit.begin(), hit.end(), [&](size_t a, size_t b) { return (keys[a] != nk) < (keys[b] != nk); });
            if (hit.empty())
                for (size_t i = 0; i < L; ++i)
                    if (keys[i].size() >= 2 && contains(nk, keys[i])) hit.push_back(i);
            if (!hit.empty()) name_src[k] = hit, has_name[k] = true;
        }
        if (amts[k]) {
            const int64_t a = *amts[k];
            std::vector<size_t> cand;
            auto vt = value_tokens.find(a);
            if (vt != value_tokens.end()) {
                std::set<size_t> s;
                for (const auto& p : vt->second) s.insert(p.first);
                cand.assign(s.begin(), s.end());
            }
            if (cand.empty())
                for (size_t i = 0; i < L; ++i)
                    if (nums[i].count(a)) cand.push_back(i);
            if (!cand.empty() && has_name[k]) {
                const size_t ref = name_src[k][0];
                auto dist = [&](size_t i) {
                    auto ya = centre_y(i), yb = centre_y(ref);
                    return ya && yb ? std::abs(*ya - *yb) : std::abs(double(i) - double(ref));
                };
                std::sort(cand.begin(), cand.end(), [&](size_t x, size_t y) {
                    double dx = dist(x), dy = dist(y);
                    return dx != dy ? dx < dy : x < y;
                });
            }
            if (!cand.empty()) src[k] = cand, has_src[k] = true;
            if (vt != value_tokens.end() && has_src[k])
                for (const auto& p : vt->second)
                    if (std::find(cand.begin(), cand.end(), p.first) != cand.end() && price_formatted(p.second)) formatted[k] = true;
        }
        anchored[k] = has_src[k] && has_name[k] && same_row(src[k][0], name_src[k][0]);
    }
    std::map<int64_t, int64_t> count_items;
    for (const auto& a : amts)
        if (a) count_items[*a] += 1;
    for (size_t k = 0; k < n; ++k) {
        auto& r = reasons[k];
        if (amts[k] && *amts[k] > 0) {
            const int64_t a = *amts[k];
            bool any_fmt = false;
            auto vt = value_tokens.find(a);
            if (vt != value_tokens.end())
                for (const auto& p : vt->second) any_fmt = any_fmt || price_formatted(p.second);
            if (qty_values.count(a) && !any_fmt) r.push_back("qty_token");
            if (!alt.empty() && has_src[k])
                if (auto b = box_of(ls[src[k][0]])) {
                    const J* best = nullptr;
                    double best_iou = 0.3;
                    for (const auto& [ob, o] : alt) {
                        double v = iou(*b, ob);
                        if (v >= best_iou && centre_in(*b, ob) && centre_in(ob, *b)) best = &o, best_iou = v;
                    }
                    if (best) {
                        const J& ot = text_of(*best);
                        const u32 otext = ot.is_string() ? py::Ustr(ot) : u32();
                        const std::string cls = token_class(otext);
                        if (cls == "qty" || cls == "qty_misread") r.push_back("alt_reads_quantity");
                        else {
                            u32 da = digits_of(texts[src[k][0]]), db = digits_of(uc::nfkc(otext));
                            if (!da.empty() && !db.empty() && da != db) r.push_back("alt_reads_differently");
                        }
                    }
                }
            if (a < 100 && has_src[k] && !formatted[k]) {
                int others = 0;
                for (size_t m = 0; m < n; ++m) others += m != k && formatted[m];
                if (others >= 2) r.push_back("no_price_format");
            }
            if (count_items[a] >= 2 && count_items[a] > (printed.count(a) ? printed[a] : 0)) {
                bool any_anchor = false;
                for (size_t m = 0; m < n; ++m) any_anchor = any_anchor || (amts[m] == amts[k] && anchored[m]);
                if (!anchored[k] || !any_anchor) r.push_back("amount_reused");
            }
            bool seen = false;
            for (const auto& s : nums) seen = seen || s.count(a);
            if (!seen) r.push_back("amount_not_printed");
        }
        const u32 nk = key_of(items[k].contains("name") ? items[k]["name"] : J());
        for (const char* w : kSummaryWords)
            if (contains(nk, py::U(w))) {
                r.push_back("summary_line");
                break;
            }
    }
    std::vector<bool> suspect(n);
    for (size_t k = 0; k < n; ++k) suspect[k] = !reasons[k].empty();

    // targets (checks_v3 readings)
    auto g = [&](const char* k) -> int64_t {
        if (!answer.is_object() || !answer.contains(k)) return 0;
        auto v = int_of(answer[k]);
        return v ? *v : 0;
    };
    int64_t adj = 0;
    if (answer.is_object() && answer.contains("adjustments") && answer["adjustments"].is_array())
        for (const J& x : answer["adjustments"])
            if (x.is_object() && x.contains("amount"))
                if (auto v = int_of(x["amount"])) adj += *v;
    const int64_t S = g("subtotal_8") + g("subtotal_10"), T = g("tax_8") + g("tax_10"), tot = g("total");
    OJ targets = OJ::array();
    std::map<int64_t, std::string> tv;
    const std::pair<const char*, int64_t> cands[] = {{"subtotal", S + adj}, {"subtotal_plus_tax", S + T + adj},
                                                     {"subtotal_minus_tax", S - T + adj}, {"total", tot + adj},
                                                     {"total_minus_tax", tot - T + adj}};
    for (const auto& [name, v] : cands) {
        const bool sub = std::string(name).rfind("subtotal", 0) == 0;
        if ((sub && S == 0) || (!sub && tot == 0)) continue;
        if (v > 0 && !tv.count(v)) {
            tv[v] = name;
            targets.push_back(OJ{{"check", name}, {"amount", v}});
        }
    }
    int64_t sum = 0;
    for (const auto& a : amts)
        if (a) sum += *a;
    const bool holds = tv.count(sum) > 0;

    OJ proposals = OJ::array();
    if (!tv.empty() && !holds) {
        std::vector<size_t> idx, pool;
        for (size_t k = 0; k < n; ++k)
            if (amts[k]) idx.push_back(k);
        if (idx.size() <= kMaxAllItems) pool = idx;
        else
            for (size_t k : idx)
                if (suspect[k]) pool.push_back(k);
        struct Found {
            size_t size;
            long neg_sus, anch;
            std::vector<size_t> c;
            int64_t after;
        };
        std::vector<Found> found;
        std::vector<size_t> c;
        std::function<void(size_t, size_t, int64_t)> rec = [&](size_t start, size_t want, int64_t removed) {
            if (c.size() == want) {
                const int64_t after = sum - removed;
                if (tv.count(after)) {
                    long ns = 0, an = 0;
                    for (size_t k : c) ns -= suspect[k], an += anchored[k];
                    found.push_back({want, ns, an, c, after});
                }
                return;
            }
            for (size_t p = start; p < pool.size(); ++p) {
                c.push_back(pool[p]);
                rec(p + 1, want, removed + *amts[pool[p]]);
                c.pop_back();
            }
        };
        for (size_t k = 1; k <= std::min(kMaxRemove, pool.size()) && found.empty(); ++k) rec(0, k, 0);
        std::stable_sort(found.begin(), found.end(), [](const Found& x, const Found& y) {
            if (x.size != y.size) return x.size < y.size;
            if (x.neg_sus != y.neg_sus) return x.neg_sus < y.neg_sus;
            if (x.anch != y.anch) return x.anch < y.anch;
            return x.c < y.c;
        });
        for (size_t p = 0; p < found.size() && p < kMaxProposals; ++p) {
            bool all = true;
            for (size_t k : found[p].c) all = all && suspect[k];
            proposals.push_back(OJ{{"remove", found[p].c}, {"sum", found[p].after}, {"holds", tv[found[p].after]}, {"all_suspect", all}});
        }
        for (const auto& f : found)
            for (size_t k : f.c)
                if (std::find(reasons[k].begin(), reasons[k].end(), "removal_fixes_sum") == reasons[k].end())
                    reasons[k].push_back("removal_fixes_sum");
    }
    OJ remove_marked = nullptr;
    {
        std::vector<size_t> mv;
        int64_t removed = 0;
        for (size_t k = 0; k < n; ++k)
            if (suspect[k] && amts[k]) mv.push_back(k), removed += *amts[k];
        if (!tv.empty() && !holds && !mv.empty() && tv.count(sum - removed))
            remove_marked = OJ{{"remove", mv}, {"sum", sum - removed}, {"holds", tv[sum - removed]}};
    }
    // ---- positive facts (pass15f; eval/chobo_eval/item_suspects.py "Positive facts")
    // a second reader ran only when its lines are a list with at least one non-blank text (round 7: a non-list, or
    // only empty texts, is no reader)
    bool second = false;
    if (alt_lines.is_array())
        for (const J& x : alt_lines) {
            const J& t = x.is_object() ? text_of(x) : x;
            if (t.is_string() && !uc::strip(py::Ustr(t)).empty()) {
                second = true;
                break;
            }
        }
    auto reader_at = [&](size_t i) -> std::string {  // the second reader on the first reader's line i
        if (!second) return "not_checked";
        auto b = box_of(ls[i]);
        if (!b) return "not_checked";
        const J* best = nullptr;
        double best_iou = 0.3;
        for (const auto& [ob, o] : alt) {
            double v = iou(*b, ob);
            if (v >= best_iou && centre_in(*b, ob) && centre_in(ob, *b)) best = &o, best_iou = v;
        }
        if (!best) return "not_checked";
        const J& ot = text_of(*best);
        const u32 otext = ot.is_string() ? py::Ustr(ot) : u32();
        const std::string cls = token_class(otext);
        if (cls == "qty" || cls == "qty_misread") return "differ";
        const u32 da = digits_of(texts[i]), db = digits_of(uc::nfkc(otext));
        if (da.empty() || db.empty()) return "not_checked";
        return da == db ? "agree" : "differ";
    };
    std::vector<std::string> rd(n);
    std::vector<bool> confirmed(n);
    std::map<std::string, int64_t> counts{{"agree", 0}, {"differ", 0}, {"not_checked", 0}};
    int64_t n_confirmed = 0;
    for (size_t k = 0; k < n; ++k) {
        const bool pos = amts[k] && *amts[k] > 0;
        rd[k] = pos && has_src[k] ? reader_at(src[k][0]) : "not_checked";
        counts[rd[k]] += 1;
        confirmed[k] = pos && anchored[k] && !suspect[k];
        n_confirmed += confirmed[k];
    }
    auto texts_json = [](const std::vector<J>& lns) {
        J a = J::array();
        for (const J& x : lns) {
            const J& t = text_of(x);
            a.push_back(t.is_string() ? t : J(""));
        }
        return a;
    };
    std::vector<std::pair<std::string, std::vector<int64_t>>> printed_dates;  // order of first appearance
    std::vector<std::pair<std::string, int64_t>> dcands;
    for (const J& c : dates::find_date_candidates(texts_json(ls), false, J()))
        if (c.contains("iso") && c["iso"].is_string()) dcands.emplace_back(c["iso"].get<std::string>(), c["line"].get<int64_t>());
    for (const auto& [iso, line] : dcands) {
        auto it = std::find_if(printed_dates.begin(), printed_dates.end(), [&](const auto& p) { return p.first == iso; });
        if (it == printed_dates.end()) printed_dates.push_back({iso, {line}});
        else if (std::find(it->second.begin(), it->second.end(), line) == it->second.end()) it->second.push_back(line);
    }
    J dv;
    if (answer.is_object()) {
        for (const char* k : {"date_iso", "date"})
            if (answer.contains(k) && dates::is_iso(answer[k])) {
                dv = answer[k];
                break;
            }
        if (dv.is_null() && answer.contains("date_text") && answer["date_text"].is_string()) dv = dates::parse_date_text(answer["date_text"]);
    }
    std::string d_reader = "not_checked";
    if (!dv.is_null() && second) {
        std::set<std::string> alt_isos;
        for (const J& c : dates::find_date_candidates(texts_json(norm_lines(alt_lines)), false, J()))
            if (c.contains("iso") && c["iso"].is_string()) alt_isos.insert(c["iso"].get<std::string>());
        d_reader = alt_isos.count(dv.get<std::string>()) ? "agree" : !alt_isos.empty() ? "differ" : "not_checked";
    }
    OJ d_lines = OJ::array();
    if (!dv.is_null()) {
        std::set<int64_t> dl;
        for (const auto& [iso, line] : dcands)
            if (iso == dv.get<std::string>()) dl.insert(line);
        for (int64_t x : dl) d_lines.push_back(x);
    }
    std::optional<int64_t> tot_v;
    if (answer.is_object() && answer.contains("total")) tot_v = int_of(answer["total"]);
    std::vector<size_t> t_lines;
    if (tot_v) {
        for (size_t i = 0; i < L; ++i)
            for (const u32& t : split_ws(texts[i])) {
                pyre::Match m;
                if (rx().price_token.fullmatch(t, m) && to_int(drop_commas(m.str(t, 1))) == tot_v) {
                    t_lines.push_back(i);
                    break;
                }
            }
        if (t_lines.empty())
            for (size_t i = 0; i < L; ++i)
                if (nums[i].count(*tot_v)) t_lines.push_back(i);
    }
    const J shop = answer.is_object() && answer.contains("merchant") && answer["merchant"].is_string() ? answer["merchant"] : J();
    const u32 sk = shop.is_null() ? u32() : key_of(shop);
    OJ s_lines = OJ::array();
    for (size_t i = 0; i < L; ++i)
        if (!sk.empty() && contains(keys[i], sk)) s_lines.push_back(i);
    OJ dates_doc = OJ::array();
    for (const auto& [iso, lns] : printed_dates) dates_doc.push_back(OJ{{"date", iso}, {"lines", lns}});
    OJ checked{{"second_reader", second},
               {"dates", dates_doc},
               {"date_count", int64_t(printed_dates.size())},
               {"date", OJ{{"value", dv.is_null() ? OJ(nullptr) : OJ(dv.get<std::string>())}, {"lines", d_lines}, {"reader", d_reader}}},
               {"total", OJ{{"value", tot_v ? OJ(*tot_v) : OJ(nullptr)}, {"lines", t_lines},
                            {"reader", tot_v && *tot_v > 0 && !t_lines.empty() ? reader_at(t_lines[0]) : std::string("not_checked")}}},
               {"shop", OJ{{"value", shop.is_null() ? OJ(nullptr) : OJ(shop.get<std::string>())}, {"lines", s_lines}}},
               {"items", OJ{{"agree", counts["agree"]}, {"differ", counts["differ"]}, {"not_checked", counts["not_checked"]}}},
               {"confirmed", n_confirmed}};
    OJ out_items = OJ::array();
    for (size_t k = 0; k < n; ++k) {
        OJ s{{"amount", has_src[k] ? OJ(src[k]) : OJ(nullptr)}, {"name", has_name[k] ? OJ(name_src[k]) : OJ(nullptr)}};
        out_items.push_back(OJ{{"index", k}, {"amount", amts[k] ? OJ(*amts[k]) : OJ(nullptr)}, {"source", s},
                               {"suspect", bool(suspect[k])}, {"reasons", reasons[k]}, {"reader", rd[k]},
                               {"confirmed", bool(confirmed[k])}});
    }
    return OJ{{"sum", sum},         {"targets", targets},     {"sum_holds", holds}, {"items", out_items},
              {"proposals", proposals}, {"remove_marked", remove_marked}, {"checked", checked}};
}

// ---- where an artifact's printed total, shop and date are on its lines (schema v6 artifact.sources)
namespace {
bool digit(char c) { return c >= '0' && c <= '9'; }
// `cand` occurs in `hay` and does not continue a number ("2025/12/7" is not in "2025/12/17"; "…8日" may be followed by
// the time)
bool has_date_token(const std::string& hay, const std::string& cand) {
    for (size_t p = hay.find(cand); p != std::string::npos; p = hay.find(cand, p + 1)) {
        const size_t e = p + cand.size();
        if ((p == 0 || !digit(cand.front()) || !digit(hay[p - 1])) && (e >= hay.size() || !digit(cand.back()) || !digit(hay[e])))
            return true;
    }
    return false;
}
std::string pad2(int v) { return (v < 10 ? "0" : "") + std::to_string(v); }
}  // namespace

std::vector<std::string> date_forms(const std::string& iso) {
    std::vector<std::string> out;
    if (iso.size() != 10 || iso[4] != '-' || iso[7] != '-') return out;
    int y = 0, m = 0, d = 0;
    try {
        y = std::stoi(iso.substr(0, 4)), m = std::stoi(iso.substr(5, 2)), d = std::stoi(iso.substr(8, 2));
    } catch (...) {
        return out;
    }
    const std::string Y = std::to_string(y), YY = pad2(y % 100), M = std::to_string(m), D = std::to_string(d), MM = pad2(m),
                      DD = pad2(d);
    for (const char* sep : {"/", "-", "."}) {
        out.push_back(Y + sep + MM + sep + DD);
        out.push_back(Y + sep + M + sep + D);
    }
    out.push_back(YY + "/" + MM + "/" + DD);
    out.push_back(Y + "年" + M + "月" + D + "日");
    out.push_back(Y + "年" + MM + "月" + DD + "日");
    if (iso >= "2019-05-01") {  // 令和 (元年 = 2019)
        const int r = y - 2018;
        for (const std::string& R : {std::to_string(r), pad2(r), std::string(r == 1 ? "元" : "")}) {
            if (R.empty()) continue;
            out.push_back("令和" + R + "年" + M + "月" + D + "日");
            out.push_back("令和" + R + "年" + MM + "月" + DD + "日");
            out.push_back("r" + R + "." + MM + "." + DD);  // R7.12.07 (casefolded key)
        }
    }
    std::sort(out.begin(), out.end());
    out.erase(std::unique(out.begin(), out.end()), out.end());
    return out;
}

OJ artifact_sources(const J& lines, std::optional<int64_t> total, const std::string& shop, const std::string& date) {
    const std::vector<J> ls = norm_lines(lines);
    OJ tot = OJ::array(), sh = OJ::array(), dt = OJ::array();
    if (total) {  // a price token equal to the total; else any number equal to it
        for (size_t i = 0; i < ls.size(); ++i)
            for (const u32& t : split_ws(nfkc_of(text_of(ls[i])))) {
                pyre::Match m;
                if (rx().price_token.fullmatch(t, m) && to_int(drop_commas(m.str(t, 1))) == total) {
                    tot.push_back(i);
                    break;
                }
            }
        if (tot.empty())
            for (size_t i = 0; i < ls.size(); ++i) {
                const u32 text = nfkc_of(text_of(ls[i]));
                for (const auto& m : rx().number.finditer(text))
                    if (to_int(drop_commas(m.str(text))) == total) {
                        tot.push_back(i);
                        break;
                    }
            }
    }
    const std::string sk = store_key(shop);
    const std::vector<std::string> forms = date_forms(date);
    for (size_t i = 0; i < ls.size(); ++i) {
        const J& t = text_of(ls[i]);
        const std::string key = store_key(t.is_string() ? t.get_ref<const std::string&>() : std::string());
        if (!sk.empty() && key.find(sk) != std::string::npos) sh.push_back(i);
        for (const auto& f : forms)
            if (has_date_token(key, f)) {
                dt.push_back(i);
                break;
            }
    }
    return OJ{{"total", tot}, {"shop", sh}, {"date", dt}};
}

}  // namespace chobo::store
