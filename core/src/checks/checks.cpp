#include "checks/checks.h"
#include "checks/registration.h"

#include <algorithm>
#include <map>
#include <optional>

#include "checks/schema_v3.h"
#include "checks/tax.h"
#include "dates/dates.h"
#include "regex/pyre.h"
#include "util/embedded.h"
#include "util/pyhelp.h"

namespace chobo::checks {

using py::S;
using py::U;
using tax::i128;
using uc::u32;
using uc::u32v;

namespace {

// ------------------------------------------------------------ the spec (data/rules/checks_spec.json)

struct Spec {
    pyre::Regex QTY_LINE_V2, SPACED_SEP, AMOUNT_TOKEN, TAX_ROW, BASE_ROW, TOTAL_ROW, PRE_TAX_ROW, NOT_ITEM_ROW, DISC_WORD,
        NEG_MARK, NOT_DISC, PCT, AMT, MONEY, NON_TAXABLE, NON_TAXABLE_MARK, NOTE, AMOUNT_ONLY, MARK_IN, MARK_OUT,
        NOT_TAX_WORDS, RATE_IN_LINE, REG_FULL, SEP_CHARS, WS, ROW_PCT, AMOUNT_ONLY_ROW, DISC_PCT, TOTAL_ROW_FIND,
        REVIEW_WS, REVIEW_SEP;
    std::vector<std::string> check_names, readings;
    std::map<std::string, bool> items_include_tax;
};

Spec load_spec() {
    J j = J::parse(embedded::checks_spec_json());
    if (j.at("receipt_schema_v3_sha256").get<std::string>() != kSchemaV3Sha256)
        throw std::runtime_error("checks spec: receipt schema v3 differs from the one schema_v3.cpp implements");
    if (j.at("rates") != J::array({8, 10})) throw std::runtime_error("checks spec: rates differ from tax::RATES");
    auto re = [&](const char* name) {
        const J& p = j.at("patterns").at(name);
        if (p.at("flags").get<std::string>() != "") throw std::runtime_error("checks spec: unexpected flags");
        return pyre::Regex(py::Ustr(p.at("pattern")), false, nullptr);
    };
    Spec s{re("QTY_LINE_V2"),   re("SPACED_SEP"),  re("AMOUNT_TOKEN"),    re("TAX_ROW"),       re("BASE_ROW"),
           re("TOTAL_ROW"),     re("PRE_TAX_ROW"), re("NOT_ITEM_ROW"),    re("DISC_WORD"),     re("NEG_MARK"),
           re("NOT_DISC"),      re("PCT"),         re("AMT"),             re("MONEY"),         re("NON_TAXABLE"),
           re("NON_TAXABLE_MARK"), re("NOTE"),     re("AMOUNT_ONLY"),     re("MARK_IN"),       re("MARK_OUT"),
           re("NOT_TAX_WORDS"), re("RATE_IN_LINE"), re("REG_FULL"),       re("SEP_CHARS"),     re("WS"),
           re("ROW_PCT"),       re("AMOUNT_ONLY_ROW"), re("DISC_PCT"),    re("TOTAL_ROW_FIND"), re("REVIEW_WS"),
           re("REVIEW_SEP"),    {}, {}, {}};
    if (j.at("patterns").at("AMOUNT_ONLY_ROW").at("pattern") != "(?:[¥\\\\#]?-?[\\d,.]+円?\\)?\\s*)+")
        throw std::runtime_error("checks spec: AMOUNT_ONLY_ROW changed; update amount_only_row()");
    s.check_names = j.at("check_names_v3b").get<std::vector<std::string>>();
    s.readings = j.at("tax_readings").get<std::vector<std::string>>();
    s.items_include_tax = j.at("reading_items_include_tax").get<std::map<std::string, bool>>();
    if (s.readings != std::vector<std::string>{"I1", "I2", "I3", "I4"})
        throw std::runtime_error("checks spec: tax readings differ from the ported ones");
    return s;
}

const Spec& SP() {
    static const Spec s = load_spec();
    return s;
}

const u32 kTax = U"税";

// text.split("\n")
std::vector<u32> split_lines(u32v t) {
    std::vector<u32> out;
    size_t start = 0;
    for (;;) {
        size_t p = t.find(U'\n', start);
        if (p == u32v::npos) {
            out.emplace_back(t.substr(start));
            return out;
        }
        out.emplace_back(t.substr(start, p - start));
        start = p + 1;
    }
}

u32 norm(u32v line) { return SP().REVIEW_WS.sub_empty(uc::nfkc(line)); }  // review._norm / checks_v3._norm_line

std::vector<u32> norm_lines(u32v text) {
    std::vector<u32> out;
    for (auto& x : split_lines(text)) out.push_back(norm(x));
    return out;
}

// review._amounts(line) is non-empty (the values themselves are never used)
bool has_amounts(u32v line) { return SP().AMT.search(SP().PCT.sub_empty(line)); }

bool amount_only(u32v line) {
    pyre::Match m;
    return SP().AMOUNT_ONLY.match(line, m);
}

std::set<int> line_rates(u32v line) {
    std::set<int> rates;
    for (auto& g : SP().RATE_IN_LINE.findall(line)) rates.insert(g == U"8" ? 8 : 10);
    if (py::contains(line, U"軽減")) rates.insert(8);
    if (py::contains(line, U"標準")) rates.insert(10);
    return rates;
}

bool tax_amount_printed_lines(const std::vector<u32>& ls, int rate, bool split_rows) {
    for (size_t k = 0; k < ls.size(); ++k) {
        u32 x = ls[k];
        if (split_rows) std::replace(x.begin(), x.end(), U'稅', U'税');
        if (!py::contains(SP().NOT_TAX_WORDS.sub_empty(x), kTax)) continue;
        if (!has_amounts(x) && !(split_rows && k + 1 < ls.size() && amount_only(ls[k + 1]))) continue;
        auto rates = line_rates(x);
        if (rates.empty() || rates.count(rate)) return true;
    }
    return false;
}

bool rate_supported_lines(const std::vector<u32>& ls, int rate) {
    return std::any_of(ls.begin(), ls.end(), [&](const u32& x) { return line_rates(x).count(rate) > 0; });
}

int64_t amount_value(u32v digits_with_seps) {  // int(re.sub(r"[,.]", "", m)) for an ASCII digit run
    int64_t v = 0;
    for (char32_t c : digits_with_seps) {
        if (c == U',' || c == U'.') continue;
        v = v * 10 + int64_t(c - U'0');
        if (v > py::kMoneyLimit) return -1;  // beyond any value an answer may hold
    }
    return v;
}

// ------------------------------------------------------------ checks_v3

int64_t ival(const J& v) { return py::money(v); }
std::string rk(const char* stem, int r) { return stem + std::to_string(r); }
bool null_at(const J& d, const std::string& k) { return d.at(k).is_null(); }

std::vector<int> present_rates(const J& d) {
    std::vector<int> out;
    for (int r : tax::RATES) {
        const J& t = d.at(rk("tax_", r));
        if (ival(d.at(rk("subtotal_", r))) || (!t.is_null() && ival(t))) out.push_back(r);
    }
    return out;
}

std::pair<J, J> repair_rates_v3(const J& d) {
    auto nz = present_rates(d);
    if (nz.size() != 1) return {d, nullptr};
    int r = nz[0];
    J items = J::array(), adj = J::array();
    bool same = true;
    for (const auto& it : d.at("items")) {
        items.push_back(it.at("tax_rate"));
        same &= !it.at("tax_rate").is_null() && ival(it.at("tax_rate")) == r;
    }
    for (const auto& a : d.at("adjustments")) {
        adj.push_back(a.at("tax_rate"));
        same &= !a.at("tax_rate").is_null() && ival(a.at("tax_rate")) == r;
    }
    if (same) return {d, nullptr};
    J fixed = d;
    for (auto& it : fixed["items"]) it["tax_rate"] = r;
    for (auto& a : fixed["adjustments"]) a["tax_rate"] = r;
    return {fixed, J{{"items", items}, {"adjustments", adj}}};
}

bool rate_is(const J& v, int r) { return !v.is_null() && ival(v) == r; }

std::map<int, i128> rate_bases(const J& d) {
    std::map<int, i128> out;
    for (int r : tax::RATES) {
        i128 b = 0;
        for (const auto& it : d.at("items"))
            if (rate_is(it.at("tax_rate"), r)) b += ival(it.at("amount"));
        for (const auto& a : d.at("adjustments"))
            if (rate_is(a.at("tax_rate"), r)) b -= ival(a.at("amount"));
        out[r] = b;
    }
    return out;
}

constexpr i128 kD = 29700;  // lcm(100, 108, 110): every exact tax is a whole number of 1/kD

struct Arith {
    bool items_ok = true, tax_ok = true, total_ok = false;
    std::map<int, i128> computed;
    J checks() const {
        return {{"items_sum_to_subtotals", items_ok}, {"tax_consistent", tax_ok}, {"parts_sum_to_total", total_ok}};
    }
    bool all() const { return items_ok && tax_ok && total_ok; }
};

Arith reading_holds(const J& d, const std::string& reading, const std::map<int, i128>& bases) {
    Arith a;
    i128 total = 0, slack = 0;  // total in units of 1/kD
    bool incl = reading == "I1" || reading == "I3";
    bool adds_tax = reading == "I2" || reading == "I4";
    for (int r : tax::RATES) {
        i128 s = ival(d.at(rk("subtotal_", r))), b = bases.at(r);
        const J& tj = d.at(rk("tax_", r));
        if (tj.is_null()) {
            i128 tv;
            tax::Frac te;
            if (reading == "I1" || reading == "I2") {
                te = tax::exact_tax(int64_t(s), r, incl);
                a.items_ok &= b == s;
                tv = te.num / te.den;  // math.floor of a non-negative fraction
            } else if (reading == "I3") {
                tv = s - b;
                a.tax_ok &= tax::within_one(tv, tax::exact_tax(int64_t(s), r, true));
            } else {
                tv = b - s;
                a.tax_ok &= tax::within_one(tv, tax::exact_tax(int64_t(s), r, false));
            }
            a.tax_ok &= tv >= 0 && (s > 0 || tv == 0);
            a.computed[r] = tv;
            if (adds_tax) {
                total += s * kD + (reading == "I2" ? te.num * (kD / te.den) : tv * kD);
                slack += reading == "I2" ? 1 : 0;
            } else {
                total += s * kD;
            }
            continue;
        }
        i128 t = ival(tj);
        if (reading == "I1" || reading == "I2") a.items_ok &= b == s;
        else if (reading == "I3") a.items_ok &= (s || t || b) ? b + t == s : true;
        else a.items_ok &= (s || t || b) ? b - t == s : true;
        a.tax_ok &= tax::within_one(t, tax::exact_tax(int64_t(s), r, incl));
        a.tax_ok &= s > 0 || t == 0;
        total += (s + (adds_tax ? t : 0)) * kD;
    }
    i128 diff = total - i128(ival(d.at("total"))) * kD;
    if (diff < 0) diff = -diff;
    a.total_ok = diff <= slack * kD;
    return a;
}

bool values_printed_v3(const J& d, const Amounts& nums) {
    for (const char* k : {"subtotal_8", "tax_8", "subtotal_10", "tax_10", "total"}) {
        const J& v = d.at(k);
        if (v.is_null() || ival(v) == 0) continue;
        if (!nums.count(ival(v))) return false;
    }
    for (const auto& a : d.at("adjustments"))
        if (!nums.count(ival(a.at("amount")))) return false;
    return true;
}

bool adjustments_valid(const J& d) {
    for (const auto& a : d.at("adjustments"))
        if (uc::strip(py::Ustr(a.at("label"))).empty() || a.at("tax_rate").is_null()) return false;
    return true;
}

bool tax_null_allowed(const J& d, const std::vector<u32>& ls, bool split_rows) {
    for (int r : tax::RATES)
        if (null_at(d, rk("tax_", r)) && ival(d.at(rk("subtotal_", r))))
            if (!rate_supported_lines(ls, r) || tax_amount_printed_lines(ls, r, split_rows)) return false;
    return true;
}

struct Row {
    u32 text;
    Amounts amounts;
};

// re.fullmatch(r"(?:[¥\\#]?-?[\d,.]+円?\)?\s*)+", s) without backtracking: the backtracking engine takes time
// exponential in the length of a digit run followed by a non-matching character (so does Python's re:
// 0.2 s at 20 digits, minutes at 30). This is a set-of-states simulation of the same regular language;
// load_spec checks the pattern text, test_checks_parts compares it with Python's re on random strings.
bool amount_only_row(u32v s) {
    enum : unsigned { A = 1, B = 2, C = 4, D = 8, E = 16, F = 32, G = 64, DONE = D | E | F | G };
    auto close = [](unsigned st) {
        if (st & DONE) st |= A;  // a complete token may be followed by the next one
        if (st & A) st |= B;     // [¥\\#]? skipped
        if (st & B) st |= C;     // -? skipped
        return st;
    };
    unsigned st = close(A);
    for (char32_t c : s) {
        unsigned nx = 0;
        bool digit = uc::decimal_value(c) >= 0 || c == U',' || c == U'.';
        if ((st & A) && (c == U'¥' || c == U'\\' || c == U'#')) nx |= B;
        if ((st & B) && c == U'-') nx |= C;
        if ((st & (C | D)) && digit) nx |= D;
        if ((st & D) && c == U'円') nx |= E;
        if ((st & (D | E)) && c == U')') nx |= F;
        if ((st & DONE) && uc::is_space(c)) nx |= G;
        st = close(nx);
        if (!st) return false;
    }
    return (st & DONE) != 0;
}

std::vector<Row> row_amounts(u32v text) {
    std::vector<u32> raw;
    for (auto& x : split_lines(text)) raw.push_back(uc::nfkc(x));
    std::vector<Amounts> amts;
    for (auto& x : raw) amts.push_back(printed_amounts(SP().ROW_PCT.sub_empty(x)));
    std::vector<Row> out;
    for (size_t k = 0; k < raw.size(); ++k) {
        Row row{SP().WS.sub_empty(raw[k]), amts[k]};
        if (k + 1 < raw.size()) {
            u32 nxt = uc::strip(raw[k + 1]);
            if (nxt.empty()) nxt = U"x";
            if (amount_only_row(nxt)) row.amounts.insert(amts[k + 1].begin(), amts[k + 1].end());
        }
        out.push_back(std::move(row));
    }
    return out;
}

bool values_on_lines(const J& d, u32v text) {
    const Spec& sp = SP();
    auto rows = row_amounts(text);
    auto on = [&](const pyre::Regex& pat, int64_t v) {
        return std::any_of(rows.begin(), rows.end(),
                           [&](const Row& r) { return pat.search(r.text) && r.amounts.count(v); });
    };
    int64_t tot = ival(d.at("total"));
    bool total_ok = std::any_of(rows.begin(), rows.end(), [&](const Row& r) {
        if (!r.amounts.count(tot)) return false;
        bool pre = sp.PRE_TAX_ROW.search(r.text);
        return (sp.TOTAL_ROW.search(r.text) && !pre) || !(pre || sp.TAX_ROW.search(r.text) || sp.BASE_ROW.search(r.text));
    });
    if (!total_ok) return false;
    for (int r : tax::RATES) {
        const J& tj = d.at(rk("tax_", r));
        int64_t t = tj.is_null() ? 0 : ival(tj), s = ival(d.at(rk("subtotal_", r)));
        if (t && !on(sp.TAX_ROW, t)) return false;
        if (s && !on(sp.BASE_ROW, s)) return false;
    }
    std::vector<const Amounts*> item_rows;
    for (auto& r : rows)
        if (!sp.NOT_ITEM_ROW.search(r.text)) item_rows.push_back(&r.amounts);
    std::vector<int64_t> nz;
    for (const auto& it : d.at("items"))
        if (ival(it.at("amount"))) nz.push_back(ival(it.at("amount")));
    if (nz.size() == 1 && nz[0] == tot) return true;
    return std::all_of(nz.begin(), nz.end(), [&](int64_t v) {
        return std::any_of(item_rows.begin(), item_rows.end(), [&](const Amounts* a) { return a->count(v) > 0; });
    });
}

std::pair<J, J> normalise_v3b(const J& d, u32v text, const std::vector<u32>& ls) {
    J notes = {{"tax_null_to_0", J::array()}, {"tax_0_to_null", J::array()}, {"adjustments_dropped", J::array()}};
    J out = d;
    for (int r : tax::RATES) {
        int64_t s = ival(d.at(rk("subtotal_", r)));
        const J& t = d.at(rk("tax_", r));
        if (t.is_null() && s == 0) {
            out[rk("tax_", r)] = 0;
            notes["tax_null_to_0"].push_back(r);
        } else if (!t.is_null() && ival(t) == 0 && s > 0 && rate_supported_lines(ls, r) &&
                   !tax_amount_printed_lines(ls, r, true)) {
            out[rk("tax_", r)] = nullptr;
            notes["tax_0_to_null"].push_back(r);
        }
    }
    Amounts allowed = discount_line_amounts(text);
    J keep = J::array(), dropped = J::array();
    for (const auto& a : d.at("adjustments"))
        (allowed.count(ival(a.at("amount"))) ? keep : dropped).push_back(a);
    if (keep.size() != d.at("adjustments").size()) {
        notes["adjustments_dropped"] = dropped;
        out["adjustments"] = keep;
    }
    return {out, notes};
}

bool items_plausible_v2(const J& items) {
    bool any_nz = false;
    for (const auto& it : items) {
        if (ival(it.at("amount")) == 0) continue;
        any_nz = true;
        if (SP().QTY_LINE_V2.search(py::Ustr(it.at("name")))) return false;
    }
    return any_nz;
}

bool date_ok_fn(const J& date_text, const civil::Date& today, const civil::Date& min_date) {
    J iso = dates::parse_date_text(date_text);
    if (iso.is_null()) return false;
    civil::Date d = civil::from_iso(iso);
    return min_date <= d && d <= today;
}

std::vector<u32> lines_arg(const J& v) {  // review's text_or_lines
    if (v.is_string()) return norm_lines(py::Ustr(v));
    std::vector<u32> out;
    for (const auto& x : py::list(v)) out.push_back(norm(py::Ustr(x)));
    return out;
}

J amounts_json(const Amounts& a) {
    J out = J::array();
    for (int64_t v : a) out.push_back(v);
    return out;
}

}  // namespace

// ------------------------------------------------------------ public functions

Amounts printed_amounts(u32v text) {
    const Spec& sp = SP();
    u32 t = sp.SPACED_SEP.sub(uc::nfkc(text), U"\\1");
    Amounts out;
    for (auto& m : sp.AMOUNT_TOKEN.findall(t)) out.insert(amount_value(m));
    return out;
}

bool detect_non_taxable(const std::vector<u32>& ls) {
    const Spec& sp = SP();
    for (size_t k = 0; k < ls.size(); ++k) {
        const u32& x = ls[k];
        if (sp.NON_TAXABLE_MARK.search(x) && has_amounts(x)) return true;
        if (!sp.NON_TAXABLE.search(x)) continue;
        if (sp.MONEY.search(sp.PCT.sub_empty(x)) && has_amounts(x)) return true;
        if (!sp.NOTE.search(x) && k + 1 < ls.size() && amount_only(ls[k + 1])) return true;
    }
    return false;
}

bool detect_mixed(const std::vector<u32>& ls) {
    const Spec& sp = SP();
    auto any = [&](auto pred) { return std::any_of(ls.begin(), ls.end(), pred); };
    if (any([&](const u32& x) { return sp.MARK_IN.search(x); }) && any([&](const u32& x) { return sp.MARK_OUT.search(x); }))
        return true;
    if (any([](const u32& x) { return py::contains(x, U"内税対象"); }) &&
        any([](const u32& x) { return py::contains(x, U"外税対象"); }))
        return true;
    return any([](const u32& x) { return py::contains(x, U"小計") && py::contains(x, U"税込"); }) &&
           any([](const u32& x) { return py::contains(x, U"小計") && py::contains(x, U"税抜"); });
}

J review_reasons(u32v text) {
    auto ls = norm_lines(text);
    J out = J::array();
    if (detect_non_taxable(ls)) out.push_back("non_taxable");
    if (detect_mixed(ls)) out.push_back("mixed_inclusive_exclusive");
    return out;
}

bool tax_amount_printed(u32v text, int rate, bool split_rows) {
    return tax_amount_printed_lines(norm_lines(text), rate, split_rows);
}

bool rate_supported(u32v text, int rate) { return rate_supported_lines(norm_lines(text), rate); }

Amounts discount_line_amounts(u32v text) {
    const Spec& sp = SP();
    auto nl = norm_lines(text);
    size_t end = nl.size();
    for (size_t i = 0; i < nl.size(); ++i)
        if (sp.TOTAL_ROW_FIND.search(nl[i]) && !py::contains(nl[i], U"小計")) {
            end = i;
            break;
        }
    Amounts out;
    for (size_t k = 0; k < end; ++k) {
        const u32& x = nl[k];
        if (sp.NOT_DISC.search(x) || !sp.NEG_MARK.search(x)) continue;
        if (sp.DISC_WORD.search(x) || (k && sp.DISC_WORD.search(nl[k - 1]) && !sp.NOT_DISC.search(nl[k - 1]))) {
            auto a = printed_amounts(sp.DISC_PCT.sub_empty(x));
            out.insert(a.begin(), a.end());
        }
    }
    return out;
}

J check_receipt_v3b(const J& data, const CheckOptions& opt) {
    const Spec& sp = SP();
    u32 text = U(opt.text);
    J reasons = review_reasons(text);
    J out = {{"data", data},
             {"rates_repaired", false},
             {"original_rates", nullptr},
             {"tax_reading", J::array()},
             {"flag_agrees", nullptr},
             {"tax_inclusive_derived", nullptr},
             {"tax_computed", false},
             {"computed_tax", J::object()},
             {"review_reason", reasons.empty() ? J(nullptr) : reasons},
             {"normalised", nullptr}};
    auto errors = schema_v3_errors(data, opt.with_date_text);
    out["schema_errors"] = errors;
    if (!errors.empty()) {
        J checks = J::object();
        for (auto& n : sp.check_names) checks[n] = false;
        out["checks"] = checks;
        return out;
    }
    auto ls = norm_lines(text);
    auto [normed, notes] = normalise_v3b(data, text, ls);
    out["normalised"] = notes;
    auto [fixed, original] = repair_rates_v3(normed);
    out["data"] = fixed;
    out["rates_repaired"] = !original.is_null();
    out["original_rates"] = original;
    auto bases = rate_bases(fixed);
    J readings = J::array();
    std::optional<std::string> first;
    for (auto& k : sp.readings)
        if (reading_holds(fixed, k, bases).all()) {
            readings.push_back(k);
            if (!first) first = k;
        }
    Arith arith = reading_holds(fixed, first.value_or("I1"), bases);
    std::set<bool> flags;
    for (const auto& k : readings) flags.insert(sp.items_include_tax.at(k.get<std::string>()));
    J derived = flags.size() == 1 ? J(*flags.begin()) : J(nullptr);
    if (!readings.empty() && !arith.computed.empty()) {
        out["tax_computed"] = true;
        J ct = J::object();
        for (auto& [r, v] : arith.computed) ct[rk("tax_", r)] = int64_t(v);
        out["computed_tax"] = ct;
    }
    const J& reg = fixed.at("registration_number");
    out["tax_reading"] = readings;
    out["tax_inclusive_derived"] = derived;
    pyre::Match m;
    J checks = {{"schema_valid", true},
                {"date_plausible", opt.date_ok.is_null() ? date_ok_fn(py::at(fixed, "date_text"), opt.today, opt.min_date)
                                                         : truthy(opt.date_ok)},
                {"registration_format", reg.is_null() || sp.REG_FULL.fullmatch(py::Ustr(reg), m)},
                {"items_plausible", items_plausible_v2(fixed.at("items"))},
                {"values_printed", values_printed_v3(fixed, printed_amounts(text))},
                {"adjustments_valid", adjustments_valid(fixed)},
                {"tax_null_allowed", tax_null_allowed(fixed, ls, true)},
                {"no_review_reason", reasons.empty()}};
    checks.update(arith.checks());
    checks["values_on_lines"] = values_on_lines(fixed, text);
    out["checks"] = checks;
    return out;
}

void ensure_spec_loaded() { (void)SP(); }

J spec_reference() {
    static const J r = J::parse(embedded::checks_spec_json()).at("reference");
    return r;
}

namespace {

J arg(const J& in, const char* key, J dflt = nullptr) {
    auto it = in.find(key);
    return it == in.end() ? dflt : *it;
}

civil::Date date_arg(const J& in, const char* key, std::optional<civil::Date> dflt = std::nullopt) {
    J v = arg(in, key);
    if (v.is_null()) {
        if (dflt) return *dflt;
        throw PyError("ValueError", std::string("missing ") + key);
    }
    return civil::from_iso(v);
}

}  // namespace

J run_check(const J& answer, const J& o) {
    if (!o.is_object()) throw PyError("TypeError", "options must be an object");
    py::check_numbers(answer);
    J version = arg(o, "version", "v3b");
    if (version != "v3b") throw PyError("ValueError", "only check version v3b is ported to the core");
    CheckOptions opt;
    J text = arg(o, "text");
    if (!text.is_string()) throw PyError("TypeError", "text must be a string");
    opt.text = text.get<std::string>();
    opt.today = date_arg(o, "today");  // required: the core never reads the clock
    opt.min_date = date_arg(o, "min_date", dates::min_date());
    J schema = arg(o, "schema", "model");
    if (schema != "model" && schema != "parser") throw PyError("ValueError", "schema must be model or parser");
    opt.with_date_text = schema == "model";
    opt.date_ok = arg(o, "date_ok");
    return check_receipt_v3b(answer, opt);
}

J run_op(const J& in) {
    if (!in.is_object()) throw PyError("TypeError", "input must be an object");
    J opj = arg(in, "op", "");
    std::string op = opj.is_string() ? opj.get<std::string>() : "";
    if (op == "check") return run_check(arg(in, "answer"), in);
    if (op == "printed_amounts") return amounts_json(printed_amounts(py::Ustr(arg(in, "text"))));
    if (op == "discount_line_amounts") return amounts_json(discount_line_amounts(py::Ustr(arg(in, "text"))));
    if (op == "review_reasons") {
        auto ls = lines_arg(arg(in, "text"));
        J out = J::array();
        if (detect_non_taxable(ls)) out.push_back("non_taxable");
        if (detect_mixed(ls)) out.push_back("mixed_inclusive_exclusive");
        return out;
    }
    if (op == "registration_fallback") {  // the extract post-step's code search (registration.h)
        J ls = arg(in, "lines");
        if (!ls.is_array()) throw PyError("TypeError", "lines must be an array of strings");
        std::vector<std::string> v;
        for (const auto& l : ls) {
            (void)py::Ustr(l);  // a string of well-formed UTF-8
            v.push_back(l.get<std::string>());
        }
        return registration_fallback(v);
    }
    if (op == "detect_non_taxable") return detect_non_taxable(lines_arg(arg(in, "text")));
    if (op == "detect_mixed") return detect_mixed(lines_arg(arg(in, "text")));
    if (op == "tax_amount_printed" || op == "rate_supported") {
        J r = arg(in, "rate");
        if (!r.is_number_integer()) throw PyError("TypeError", "rate must be an integer");
        auto ls = lines_arg(arg(in, "text"));
        int rate = int(std::clamp<int64_t>(r.get<int64_t>(), -1, 1000));
        return op == "rate_supported" ? rate_supported_lines(ls, rate)
                                      : tax_amount_printed_lines(ls, rate, truthy(arg(in, "split_rows", false)));
    }
    if (op == "_amount_only_row") return amount_only_row(py::Ustr(arg(in, "text")));  // self-test
    if (op == "schema_errors") return schema_v3_errors(arg(in, "answer"), arg(in, "schema", "model") == "model");
    throw PyError("ValueError", "unknown op: " + op);
}

}  // namespace chobo::checks
