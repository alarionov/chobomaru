#include "dates/dates.h"

#include <algorithm>
#include <map>
#include <optional>
#include <unordered_map>
#include <utility>
#include <vector>

#include "regex/pyre.h"
#include "unicode/ucd.h"
#include "util/embedded.h"

namespace chobo::dates {

using civil::Date;
using uc::u32;
using uc::u32v;

namespace {

// ------------------------------------------------------------ small Python-like helpers

u32 U(std::string_view s) {
    u32 o;
    if (!uc::utf8_to_u32(s, o)) throw PyError("UnicodeError", "ill-formed UTF-8");
    return o;
}

u32 Ustr(const J& v) {
    if (!v.is_string()) throw PyError("TypeError", "expected str");
    return U(v.get_ref<const std::string&>());
}

std::string S(u32v s) { return uc::to_utf8(s); }

long pyint(u32v digits) {  // int(s) for a run of decimal digits (any script)
    if (digits.empty()) throw PyError("ValueError", "invalid literal for int()");
    long v = 0;
    for (char32_t c : digits) {
        int d = uc::decimal_value(c);
        if (d < 0) throw PyError("ValueError", "invalid literal for int()");
        v = v * 10 + d;
        if (v > 1'000'000'000L) v = 1'000'000'000L;  // only compared with small bounds below
    }
    return v;
}

bool contains(u32v hay, u32v needle) { return hay.find(needle) != u32v::npos; }

J iso_or_null(long y, long m, long d) {
    auto r = civil::make(y, m, d);
    return r ? J(r->iso()) : J(nullptr);
}

// x in container (Python `in` for list / str / dict)
bool py_in(const std::string& x, const J& container) {
    if (container.is_array()) {
        for (const auto& e : container)
            if (e.is_string() && e.get_ref<const std::string&>() == x) return true;
        return false;
    }
    if (container.is_string()) return container.get_ref<const std::string&>().find(x) != std::string::npos;
    if (container.is_object()) return container.contains(x);
    throw PyError("TypeError", "argument of type is not iterable");
}

bool eq_one(const J& v) {  // v == 1 in Python (True == 1, 1.0 == 1)
    if (v.is_boolean()) return v.get<bool>();
    if (v.is_number_integer() || v.is_number_unsigned()) return v.get<int64_t>() == 1;
    if (v.is_number_float()) return v.get<double>() == 1.0;
    return false;
}

const J& at(const J& obj, const char* key) {  // obj[key] with KeyError / TypeError
    if (!obj.is_object()) throw PyError("TypeError", "object is not subscriptable by str");
    auto it = obj.find(key);
    if (it == obj.end()) throw PyError("KeyError", key);
    return *it;
}

J get(const J& obj, const char* key, J dflt = nullptr) {  // dict.get
    if (!obj.is_object()) throw PyError("AttributeError", "object has no attribute 'get'");
    auto it = obj.find(key);
    return it == obj.end() ? dflt : *it;
}

// ------------------------------------------------------------ the spec (data/rules/dates_spec.json)

struct Spec {
    pyre::FoldTable fold;
    std::unordered_map<char32_t, std::pair<u32, u32>> case_map;  // cp -> (upper, lower)
    pyre::Regex TIME, WEEKDAY, WESTERN, ERA, EN[3], FIND[5], LINE_TIME, RANGE_AFTER, RANGE_BEFORE, YY_SEP, YY_KANJI,
        ERA_BEFORE, DMY, NOYEAR, RELATIVE, IS_ISO, RULE_TOKENS;
    Date min_date;
    std::map<std::string, long> era_offset;
    std::vector<std::pair<std::string, long>> yy_readings;
    long yy_window_years = 7;
    std::map<std::string, long> months;
    std::vector<std::pair<std::string, std::vector<u32>>> context_keywords;
    std::vector<std::string> distractor_contexts;
    std::vector<u32> issue_words, expiry_keywords, old_keywords;
    std::vector<std::string> rules;
    std::vector<std::pair<std::string, RuleSet>> presets;
    RuleSet annotated_rules;
    std::vector<J> relative_offsets;
    std::string ref_sha256;

    bool distractor(const J& ctx) const {
        for (auto& d : distractor_contexts)
            if (ctx == d) return true;
        return false;
    }
    u32 upper(u32v s) const { return map_case(s, true); }
    u32 lower(u32v s) const { return map_case(s, false); }
    u32 map_case(u32v s, bool up) const {
        u32 o;
        for (char32_t c : s) {
            if (c < 0x80) {
                if (up && c >= 'a' && c <= 'z') c -= 32;
                if (!up && c >= 'A' && c <= 'Z') c += 32;
                o.push_back(c);
                continue;
            }
            auto it = case_map.find(c);
            if (it == case_map.end()) o.push_back(c);  // only letters of the fold sets can reach here
            else o += up ? it->second.first : it->second.second;
        }
        return o;
    }
};

std::vector<u32> u32list(const J& a) {
    std::vector<u32> o;
    for (const auto& x : a) o.push_back(Ustr(x));
    return o;
}

Spec load_spec() {
    Spec s;
    J j = J::parse(embedded::dates_spec_json());
    for (auto& [letter, cps] : j.at("ignorecase_fold").items()) {
        u32 set;
        for (const auto& c : cps) set.push_back(char32_t(c.get<uint32_t>()));
        s.fold.sets[size_t(letter[0])] = set;
    }
    for (auto& [hex, m] : j.at("case_map").items())
        s.case_map[char32_t(std::stoul(hex, nullptr, 16))] = {Ustr(m.at("upper")), Ustr(m.at("lower"))};
    auto re = [&](const char* name) {
        const J& p = j.at("patterns").at(name);
        return pyre::Regex(Ustr(p.at("pattern")), p.at("flags").get<std::string>() == "I", &s.fold);
    };
    s.TIME = re("TIME");
    s.WEEKDAY = re("WEEKDAY");
    s.WESTERN = re("WESTERN");
    s.ERA = re("ERA");
    for (int i = 0; i < 3; ++i) s.EN[i] = re(("EN" + std::to_string(i)).c_str());
    for (int i = 0; i < 5; ++i) s.FIND[i] = re(("FIND" + std::to_string(i)).c_str());
    s.LINE_TIME = re("LINE_TIME");
    s.RANGE_AFTER = re("RANGE_AFTER");
    s.RANGE_BEFORE = re("RANGE_BEFORE");
    s.YY_SEP = re("YY_SEP");
    s.YY_KANJI = re("YY_KANJI");
    s.ERA_BEFORE = re("ERA_BEFORE");
    s.DMY = re("DMY");
    s.NOYEAR = re("NOYEAR");
    s.RELATIVE = re("RELATIVE");
    s.IS_ISO = re("IS_ISO");
    s.RULE_TOKENS = re("RULE_TOKENS");
    s.min_date = civil::from_iso(j.at("min_date"));
    for (auto& [k, v] : j.at("era_offset").items()) s.era_offset[k] = v.get<long>();
    for (const auto& r : j.at("yy_readings")) s.yy_readings.emplace_back(r.at(0).get<std::string>(), r.at(1).get<long>());
    s.yy_window_years = j.at("yy_window_years").get<long>();
    for (auto& [k, v] : j.at("months").items()) s.months[k] = v.get<long>();
    for (const auto& kv : j.at("context_keywords"))
        s.context_keywords.emplace_back(kv.at(0).get<std::string>(), u32list(kv.at(1)));
    s.distractor_contexts = j.at("distractor_contexts").get<std::vector<std::string>>();
    s.issue_words = u32list(j.at("issue_words"));
    s.expiry_keywords = u32list(j.at("expiry_keywords"));
    s.old_keywords = u32list(j.at("old_keywords"));
    s.rules = j.at("rules").get<std::vector<std::string>>();
    for (const auto& p : j.at("rule_presets")) {
        auto v = p.at(1).get<std::vector<std::string>>();
        s.presets.emplace_back(p.at(0).get<std::string>(), RuleSet(v.begin(), v.end()));
    }
    auto ar = j.at("annotated_rules").get<std::vector<std::string>>();
    s.annotated_rules = RuleSet(ar.begin(), ar.end());
    for (const auto& r : j.at("relative")) s.relative_offsets.push_back(r.at(1));
    s.ref_sha256 = j.at("reference").at("sha256").get<std::string>();
    return s;
}

const Spec& SP() {
    static const Spec s = load_spec();
    return s;
}

bool any_word_in(const std::vector<u32>& words, u32v hay) {
    for (auto& w : words)
        if (contains(hay, w)) return true;
    return false;
}

// ------------------------------------------------------------ parse_date_text

u32 strip_tail(u32 s) {
    const Spec& sp = SP();
    while (true) {
        u32 t = uc::strip(sp.WEEKDAY.sub_empty(sp.TIME.sub_empty(s)));
        if (t == s) return s;
        s = std::move(t);
    }
}

std::optional<long> en_year(const pyre::Match& m, u32v s, int g_era, int g_n, int g_western) {
    const Spec& sp = SP();
    if (m.has(g_western) && !m.str(s, g_western).empty()) return pyint(m.str(s, g_western));
    u32 n = m.str(s, g_n);
    long nv = sp.lower(n) == U("1st") ? 1 : pyint(n);
    std::string era = S(sp.upper(m.str(s, g_era)));
    auto it = sp.era_offset.find(era);
    if (it == sp.era_offset.end()) return std::nullopt;  // 'Reİwa': re.I matched, but no era name
    return it->second + nv;
}

J parse_text_u32(const u32& text) {
    const Spec& sp = SP();
    u32 s = strip_tail(uc::strip(uc::nfkc(text)));
    if (s.empty()) return nullptr;
    pyre::Match m;
    if (sp.WESTERN.fullmatch(s, m)) return iso_or_null(pyint(m.str(s, 1)), pyint(m.str(s, 2)), pyint(m.str(s, 3)));
    if (sp.ERA.fullmatch(s, m)) {
        u32 g2 = m.str(s, 2);
        long n = g2 == U("元") ? 1 : pyint(g2);
        std::string era = S(sp.upper(m.str(s, 1)));
        auto it = sp.era_offset.find(era);
        if (it == sp.era_offset.end()) throw PyError("KeyError", era);
        return iso_or_null(it->second + n, pyint(m.str(s, 3)), pyint(m.str(s, 4)));
    }
    for (int i = 0; i < 3; ++i) {
        if (!sp.EN[i].fullmatch(s, m)) continue;
        std::optional<long> year;
        u32 mon, day;
        if (i == 0) { year = en_year(m, s, 1, 2, 3); mon = m.str(s, 4); day = m.str(s, 5); }
        else if (i == 1) { mon = m.str(s, 1); day = m.str(s, 2); year = en_year(m, s, 3, 4, 5); }
        else { day = m.str(s, 1); mon = m.str(s, 2); year = en_year(m, s, 3, 4, 5); }
        auto it = sp.months.find(S(sp.lower(mon)));
        if (it == sp.months.end() || !year) return nullptr;
        return iso_or_null(*year, it->second, pyint(day));
    }
    return nullptr;
}

// ------------------------------------------------------------ scanning

std::vector<u32> lines_of(const J& v) {
    std::vector<u32> out;
    if (v.is_string()) {
        u32 s = Ustr(v);
        size_t a = 0;
        while (true) {
            size_t b = s.find(U'\n', a);
            out.push_back(s.substr(a, b == u32::npos ? u32::npos : b - a));
            if (b == u32::npos) break;
            a = b + 1;
        }
        return out;
    }
    if (!v.is_array()) throw PyError("TypeError", "lines must be a str or a list");
    for (const auto& x : v) {
        if (x.is_object()) out.push_back(Ustr(at(x, "text")));
        else if (x.is_string()) out.push_back(Ustr(x));
        else if (x.is_null()) out.push_back(U("None"));
        else if (x.is_boolean()) out.push_back(U(x.get<bool>() ? "True" : "False"));
        else if (x.is_number_integer() || x.is_number_unsigned()) out.push_back(U(x.dump()));
        else throw PyError("TypeError", "unsupported line value");
    }
    return out;
}

std::pair<u32, std::vector<size_t>> nfkc_with_map(u32v s) {
    u32 out;
    std::vector<size_t> idx;
    for (size_t i = 0; i < s.size(); ++i) {
        u32 n = uc::nfkc(s.substr(i, 1));
        out += n;
        idx.insert(idx.end(), n.size(), i);
    }
    return {out, idx};
}

std::string line_context_u32(u32v line) {
    const Spec& sp = SP();
    u32 n = uc::nfkc(line);
    pyre::Match m;
    bool issue = sp.LINE_TIME.search(n, m) || any_word_in(sp.issue_words, n);
    for (auto& [label, words] : sp.context_keywords) {
        if (any_word_in(words, n)) {
            bool distr = std::find(sp.distractor_contexts.begin(), sp.distractor_contexts.end(), label) !=
                         sp.distractor_contexts.end();
            return issue && distr ? "mixed" : label;
        }
    }
    return issue ? "issue" : "plain";
}

bool inside_hyphen_number(u32v norm, size_t start, size_t stop) {
    if (norm.substr(start, stop - start).find(U'-') == u32v::npos) return false;
    bool before = start >= 2 && norm[start - 1] == U'-' && uc::is_digit(norm[start - 2]);
    bool after = stop + 1 < norm.size() && norm[stop] == U'-' && uc::is_digit(norm[stop + 1]);
    return before || after;
}

J yy_readings(long yy, long month, long day) {
    J out = J::array();
    for (auto& [name, off] : SP().yy_readings) {
        J iso = iso_or_null(off + yy, month, day);
        if (!iso.is_null()) out.push_back({{"reading", name}, {"iso", iso}});
    }
    return out;
}

struct Found {
    size_t start, stop;
    u32 printed;
    J iso;
    std::string form;  // "" = ordinary date
    J readings;
};

std::vector<Found> extended_matches(const u32& norm) {
    const Spec& sp = SP();
    std::vector<Found> out;
    for (int which = 0; which < 2; ++which) {
        const pyre::Regex& pat = which == 0 ? sp.YY_SEP : sp.YY_KANJI;
        for (const auto& m : pat.finditer(norm)) {
            pyre::Match em;
            if (sp.ERA_BEFORE.search(norm, em, 0, size_t(m.start()))) continue;
            long yy = pyint(m.str(norm, 1));
            long mo = pyint(m.str(norm, which == 0 ? 3 : 2));
            long d = pyint(m.str(norm, which == 0 ? 4 : 3));
            J rs = yy_readings(yy, mo, d);
            if (!rs.empty()) out.push_back({size_t(m.start()), size_t(m.end()), {}, nullptr, "yy", rs});
        }
    }
    for (const auto& m : sp.DMY.finditer(norm)) {
        long a = pyint(m.str(norm, 1)), b = pyint(m.str(norm, 3)), y = pyint(m.str(norm, 4));
        J iso;
        if (a > 12 && !(iso = iso_or_null(y, b, a)).is_null()) {
            out.push_back({size_t(m.start()), size_t(m.end()), {}, iso, "dmy",
                           J::array({{{"reading", "day_first"}, {"iso", iso}}})});
        } else {
            J rs = J::array();
            J df = iso_or_null(y, b, a), mf = iso_or_null(y, a, b);
            if (!df.is_null()) rs.push_back({{"reading", "day_first"}, {"iso", df}});
            if (!mf.is_null()) rs.push_back({{"reading", "month_first"}, {"iso", mf}});
            if (!rs.empty()) out.push_back({size_t(m.start()), size_t(m.end()), {}, nullptr, "dmy", rs});
        }
    }
    for (const auto& m : sp.NOYEAR.finditer(norm)) {
        long mo, d;
        if (m.has(1)) { mo = pyint(m.str(norm, 1)); d = pyint(m.str(norm, 2)); }
        else { mo = pyint(m.str(norm, 3)); d = pyint(m.str(norm, 4)); }
        if (civil::valid(2000, mo, d)) out.push_back({size_t(m.start()), size_t(m.end()), {}, nullptr, "no_year", J::array()});
    }
    return out;
}

J scan(const J& lines_or_text, bool annotate, bool extended) {
    const Spec& sp = SP();
    J out = J::array();
    std::vector<u32> lines = lines_of(lines_or_text);
    for (size_t li = 0; li < lines.size(); ++li) {
        const u32& line = lines[li];
        auto [norm, idx] = nfkc_with_map(line);
        std::vector<Found> found;
        for (const auto& pat : sp.FIND) {
            for (const auto& m : pat.finditer(norm)) {
                size_t a = idx[size_t(m.start())], b = idx[size_t(m.end()) - 1] + 1;
                u32 printed = uc::strip(u32v(line).substr(a, b - a));
                if (inside_hyphen_number(norm, size_t(m.start()), size_t(m.end()))) continue;
                J iso = parse_text_u32(printed);
                if (!iso.is_null()) found.push_back({size_t(m.start()), size_t(m.end()), printed, iso, "", nullptr});
            }
        }
        if (extended) {
            for (auto& f : extended_matches(norm)) {
                size_t a = idx[f.start], b = idx[f.stop - 1] + 1;
                f.printed = uc::strip(u32v(line).substr(a, b - a));
                found.push_back(std::move(f));
            }
        }
        std::stable_sort(found.begin(), found.end(), [](const Found& x, const Found& y) {
            bool fx = !x.form.empty(), fy = !y.form.empty();
            if (x.start != y.start) return x.start < y.start;
            if (fx != fy) return !fx;
            return x.stop > y.stop;
        });
        std::string ctx = line_context_u32(line);
        u32 whole = uc::nfkc(line);
        J kw = J::array();
        if (any_word_in(sp.expiry_keywords, whole)) kw.push_back("expiry");
        if (any_word_in(sp.old_keywords, whole)) kw.push_back("old");
        pyre::Match tm;
        bool issue_signal = sp.LINE_TIME.search(whole, tm) || any_word_in(sp.issue_words, whole);
        size_t first = out.size();
        long end = -1;
        for (auto& f : found) {
            if (long(f.start) < end) continue;  // overlaps an earlier (longer) match
            end = long(f.stop);
            J c = {{"text", S(f.printed)}, {"iso", f.iso}, {"line", li}, {"context", ctx}};
            if (!f.form.empty()) {
                c["form"] = f.form;
                c["readings"] = f.readings;
                if (f.form == "yy") c["two_digit_year"] = true;
            }
            if (annotate) {
                pyre::Match rm;
                c["range"] = sp.RANGE_AFTER.match(norm, rm, f.stop) || sp.RANGE_BEFORE.search(norm, rm, 0, f.start);
                c["kw"] = kw;
                c["issue_signal"] = issue_signal;
            }
            out.push_back(std::move(c));
        }
        if (annotate) {
            std::set<std::string> keys;
            for (size_t k = first; k < out.size(); ++k) {
                const J& c = out[k];
                if (c.value("form", "") == "no_year") continue;
                keys.insert(c["iso"].is_null() ? c["text"].get<std::string>() : c["iso"].get<std::string>());
            }
            for (size_t k = first; k < out.size(); ++k) {
                J& c = out[k];
                bool ny = c.value("form", "") == "no_year";
                c["line_dates"] = keys.size() + (ny ? 1 : 0);
            }
        }
    }
    return out;
}

// ------------------------------------------------------------ resolution

bool is_month_end(const Date& d) { return d.plus_days(1).d == 1; }

std::optional<Date> add_months(const Date& d, int n) {
    long t = d.m - 1 + n;
    long y = t / 12, m = t % 12;  // t >= 0 here
    auto r = civil::make(d.y + y, m + 1, d.d);
    return r;
}

bool kw_clear(const J& c) { return !truthy(get(c, "issue_signal", false)) && eq_one(get(c, "line_dates", 1)); }

J settle_readings(const J& c0, const Date& scan, const RuleSet& rules, const Date& min_date) {
    J c = c0;
    if (!c.is_object()) throw PyError("TypeError", "candidate must be a dict");
    J form = get(c, "form");
    if (form == "yy") {
        J rs = J::array();
        for (const auto& r : at(c, "readings"))
            if (at(r, "reading") != "reiwa" || rules.count("yy_reiwa")) rs.push_back(r);
        auto [lo, hi] = yy_window(scan);
        J inwin = J::array();
        for (const auto& r : rs) {
            Date d = civil::from_iso(at(r, "iso"));
            if (lo <= d && d <= hi) inwin.push_back(r);
        }
        if (inwin.size() == 1) {
            c["iso"] = at(inwin[0], "iso");
            c["reading"] = at(inwin[0], "reading");
            c["readings"] = rs;
        } else {
            c["iso"] = nullptr;
            c["ambiguous"] = true;
            c["ambiguity"] = inwin.empty() ? "none_in_window" : "several_in_window";
            std::vector<std::pair<long, J>> rest;
            for (const auto& r : rs) {
                if (std::find(inwin.begin(), inwin.end(), r) != inwin.end()) continue;
                Date d = civil::from_iso(at(r, "iso"));
                long dist = d < lo ? lo.ordinal() - d.ordinal() : d > hi ? d.ordinal() - hi.ordinal() : 0;
                rest.emplace_back(dist, r);
            }
            std::stable_sort(rest.begin(), rest.end(), [](auto& a, auto& b) { return a.first < b.first; });
            J all = inwin;
            for (auto& r : rest) all.push_back(r.second);
            c["readings"] = all;
        }
    } else if (form == "dmy" && get(c, "iso").is_null()) {
        c["ambiguous"] = true;
        c["ambiguity"] = "day_month_order";
        std::vector<std::pair<bool, J>> rs;
        for (const auto& r : at(c, "readings")) {
            Date d = civil::from_iso(at(r, "iso"));
            rs.emplace_back(!(min_date <= d && d <= scan), r);
        }
        std::stable_sort(rs.begin(), rs.end(), [](auto& a, auto& b) { return !a.first && b.first; });
        J out = J::array();
        for (auto& r : rs) out.push_back(r.second);
        c["readings"] = out;
    }
    return c;
}

J rank_signals(const J& survivors) {
    std::vector<Date> ds;  // the set of dates
    for (const auto& c : survivors) {
        Date d = civil::from_iso(at(c, "iso"));
        if (std::find(ds.begin(), ds.end(), d) == ds.end()) ds.push_back(d);
    }
    J out = J::object();
    for (const Date& d : ds) {
        std::vector<Date> others;
        for (const Date& e : ds)
            if (!(e == d)) others.push_back(e);
        J sig = J::array();
        if (!others.empty() && is_month_end(d)) sig.push_back("month_end");
        bool off = false;
        for (const Date& e : others)
            for (int k : {6, 12}) {
                auto a = add_months(e, k);
                if (a && *a == d) off = true;
            }
        if (off) sig.push_back("month_offset");
        bool gap = false;
        for (const Date& e : others)
            if (e.ordinal() - d.ordinal() > 365) gap = true;
        if (gap) sig.push_back("age_gap");
        out[d.iso()] = sig;
    }
    return out;
}

bool issue_like(const J& ctx) { return ctx == "issue" || ctx == "mixed"; }

J rank(const J& survivors) {
    J sig = rank_signals(survivors);
    std::vector<std::pair<std::pair<bool, size_t>, J>> v;
    for (const auto& c : survivors) {
        const J& s = at(sig, at(c, "iso").get<std::string>().c_str());
        v.push_back({{!issue_like(at(c, "context")), s.size()}, c});
    }
    std::stable_sort(v.begin(), v.end(), [](auto& a, auto& b) { return a.first < b.first; });
    J out = J::array();
    for (auto& x : v) out.push_back(x.second);
    return out;
}

J subset(const J& c, std::initializer_list<const char*> keys) {
    J o = J::object();
    for (const char* k : keys) o[k] = at(c, k);
    return o;
}

}  // namespace

// ------------------------------------------------------------ public functions

std::string spec_reference_sha256() { return SP().ref_sha256; }
Date min_date() { return SP().min_date; }

J parse_date_text(const J& text) {
    if (!text.is_string()) return nullptr;
    return parse_text_u32(Ustr(text));
}

bool is_iso(const J& s) {
    if (!s.is_string()) return false;
    pyre::Match m;
    return SP().IS_ISO.fullmatch(Ustr(s), m);
}

std::string line_context(const J& line) { return line_context_u32(Ustr(line)); }

J find_date_candidates(const J& lines_or_text, bool annotate, const J& extended) {
    bool ext = extended.is_null() ? annotate : truthy(extended);
    J all = scan(lines_or_text, annotate, ext);
    J out = J::array();
    for (auto& c : all)
        if (c.value("form", "") != "no_year") out.push_back(std::move(c));
    return out;
}

J find_no_year_dates(const J& lines_or_text) {
    J all = scan(lines_or_text, true, true);
    J out = J::array();
    for (auto& c : all)
        if (c.value("form", "") == "no_year") out.push_back(std::move(c));
    return out;
}

RuleSet parse_rules(const J& spec) {
    const Spec& sp = SP();
    RuleSet rules;
    if (!spec.is_string()) {
        if (spec.is_array()) {
            for (const auto& x : spec)  // frozenset(spec) fails on the first unhashable element
                if (x.is_array() || x.is_object()) throw PyError("TypeError", "unhashable type");
            for (const auto& x : spec) {
                if (!x.is_string()) throw PyError("ValueError", "unknown rules");
                rules.insert(x.get<std::string>());
            }
        } else if (spec.is_object()) {
            for (auto it = spec.begin(); it != spec.end(); ++it) rules.insert(it.key());
        } else throw PyError("TypeError", "object is not iterable");
    } else {
        u32 s = Ustr(spec);
        auto toks = sp.RULE_TOKENS.finditer(s);
        if (toks.empty()) throw PyError("ValueError", "empty rule spec");
        for (const auto& m : toks) {
            std::string sign = S(m.str(s, 1)), name = S(m.str(s, 2));
            const RuleSet* names = nullptr;
            RuleSet single;
            for (auto& [pn, pr] : sp.presets)
                if (pn == name) { names = &pr; break; }
            if (!names) {
                if (std::find(sp.rules.begin(), sp.rules.end(), name) == sp.rules.end())
                    throw PyError("ValueError", "unknown rule or preset: " + name);
                single = {name};
                names = &single;
            }
            if (sign == "-") for (auto& r : *names) rules.erase(r);
            else rules.insert(names->begin(), names->end());
        }
    }
    for (auto& r : rules)
        if (std::find(sp.rules.begin(), sp.rules.end(), r) == sp.rules.end())
            throw PyError("ValueError", "unknown rules");
    return rules;
}

std::string rules_label(const J& spec) {
    const Spec& sp = SP();
    RuleSet rules = parse_rules(spec);
    const std::pair<std::string, RuleSet>* best = nullptr;
    std::pair<size_t, bool> best_key{};
    for (auto& p : sp.presets) {
        size_t diff = 0;
        for (auto& r : rules) diff += !p.second.count(r);
        for (auto& r : p.second) diff += !rules.count(r);
        std::pair<size_t, bool> key{diff, p.first != "baseline"};
        if (!best || key < best_key) { best = &p; best_key = key; }
    }
    std::string out = best->first;
    for (auto& r : sp.rules)
        if (rules.count(r) && !best->second.count(r)) out += "+" + r;
    for (auto& r : sp.rules)
        if (best->second.count(r) && !rules.count(r)) out += "-" + r;
    return out;
}

std::pair<Date, Date> yy_window(const Date& scan) {
    long y = scan.y - SP().yy_window_years;
    auto lo = civil::make(y, scan.m, scan.d);
    if (!lo) {
        lo = civil::make(y, scan.m, 28);
        if (!lo) throw PyError("ValueError", "year is out of range");
    }
    return {*lo, scan.plus_days(1)};
}

J resolve_receipt_date(const J& candidates, const Date& scan, const Date& min_date, const RuleSet& rules,
                       const J& no_year_in) {
    const Spec& sp = SP();
    if (!candidates.is_array()) throw PyError("TypeError", "candidates must be a list");
    if (!no_year_in.is_null() && !no_year_in.is_array()) throw PyError("TypeError", "no_year must be a list");
    bool needs_annot = false;
    for (auto& r : sp.annotated_rules) needs_annot |= rules.count(r) > 0;
    if (needs_annot)
        for (const auto& c : candidates) {
            if (!c.is_object()) throw PyError("TypeError", "candidate must be a dict");
            if (!c.contains("range") || !c.contains("kw"))
                throw PyError("ValueError", "rules R2/R3a/R4a need find_date_candidates(..., annotate=True)");
        }
    J settled = J::array();
    for (const auto& c : candidates) settled.push_back(settle_readings(c, scan, rules, min_date));
    if (no_year_in.is_array())
        for (const auto& c : no_year_in) settled.push_back(settle_readings(c, scan, rules, min_date));
    J no_year = J::array(), cands = J::array();
    for (auto& c : settled) {
        // a two-digit-year date with no reading left is not a date: dropped like any other non-date
        if (truthy(get(c, "ambiguous")) && !truthy(at(c, "readings"))) continue;
        if (get(c, "form") == "no_year") { no_year.push_back(c); continue; }
        const J& iso = at(c, "iso");
        bool plaus = false;
        if (!iso.is_null()) {
            Date d = civil::from_iso(iso);
            plaus = min_date <= d && d <= scan;
        }
        J x = c;
        x["plausible"] = plaus;
        cands.push_back(std::move(x));
    }
    auto has = [&](const char* r) { return rules.count(r) > 0; };
    std::vector<std::vector<std::string>> why;
    for (const auto& c : cands) {
        std::vector<std::pair<const char*, bool>> conds;
        bool r2 = truthy(get(c, "range", false));
        J kw = get(c, "kw", J::array());
        bool r3a = py_in("expiry", kw) && kw_clear(c);
        bool r4a = py_in("old", kw) && kw_clear(c);
        if (truthy(get(c, "ambiguous"))) {
            conds = {{"R2", r2}, {"R3a", r3a}, {"R4a", r4a}};
        } else {
            Date d = civil::from_iso(at(c, "iso"));
            Date scan1 = scan.plus_days(1);
            conds = {{"min", d < min_date}, {"max", d > scan}, {"R1", d > scan1}, {"R2", r2}, {"R3a", r3a}, {"R4a", r4a}};
        }
        std::vector<std::string> w;
        for (auto& [r, cond] : conds)
            if (has(r) && cond) w.push_back(r);
        why.push_back(std::move(w));
    }
    std::vector<size_t> step1;
    for (size_t i = 0; i < cands.size(); ++i)
        if (why[i].empty()) step1.push_back(i);
    if (has("ctx")) {
        std::vector<size_t> primary;
        for (size_t i : step1)
            if (!sp.distractor(at(cands[i], "context"))) primary.push_back(i);
        if (!primary.empty()) {
            for (size_t i : step1)
                if (std::find(primary.begin(), primary.end(), i) == primary.end()) why[i].push_back("ctx");
            step1 = primary;
        }
    }
    std::vector<Date> dates;
    for (size_t i : step1) {
        if (truthy(get(cands[i], "ambiguous"))) continue;
        Date d = civil::from_iso(at(cands[i], "iso"));
        if (std::find(dates.begin(), dates.end(), d) == dates.end()) dates.push_back(d);
    }
    for (size_t i : step1) {
        if (truthy(get(cands[i], "ambiguous"))) continue;
        Date d = civil::from_iso(at(cands[i], "iso"));
        std::vector<Date> others;
        for (auto& e : dates)
            if (!(e == d)) others.push_back(e);
        if (has("R3b") && !others.empty() && is_month_end(d)) why[i].push_back("R3b");
        if (has("R3c")) {
            bool hit = false;
            for (auto& e : others)
                for (int k : {6, 12}) {
                    auto a = add_months(e, k);
                    if (a && *a == d) hit = true;
                }
            if (hit) why[i].push_back("R3c");
        }
        if (has("R4b")) {
            bool hit = false;
            for (auto& e : others)
                if (e.ordinal() - d.ordinal() > 365) hit = true;
            if (hit) why[i].push_back("R4b");
        }
    }
    J surv = J::array();
    for (size_t i : step1)
        if (why[i].empty()) surv.push_back(cands[i]);
    std::vector<J> distinct;
    for (const auto& c : surv) {
        const J& iso = at(c, "iso");
        if (std::find(distinct.begin(), distinct.end(), iso) == distinct.end()) distinct.push_back(iso);
    }
    J iso = nullptr, yy_info = nullptr;
    std::string status;
    bool any_amb = false;
    for (const auto& c : surv) any_amb |= truthy(get(c, "ambiguous"));
    if (any_amb) {
        status = "ambiguous";
    } else if (distinct.size() == 1) {
        iso = distinct[0];
        std::set<std::string> needed;
        for (size_t i = 0; i < cands.size(); ++i)
            if (at(cands[i], "iso") != iso) needed.insert(why[i].begin(), why[i].end());
        auto subset_of = [&](std::initializer_list<const char*> allowed) {
            for (auto& r : needed)
                if (std::none_of(allowed.begin(), allowed.end(), [&](const char* a) { return r == a; })) return false;
            return true;
        };
        status = subset_of({"min", "max"}) ? "unique" : subset_of({"min", "max", "ctx"}) ? "preferred" : "excluded";
        for (const auto& c : surv)
            if (truthy(get(c, "two_digit_year"))) {
                yy_info = {{"text", at(c, "text")}, {"reading", at(c, "reading")}};
                break;
            }
    } else {
        status = step1.empty() ? "none" : "conflict";
    }
    J ny_offered = J::array();
    for (const auto& c : no_year) {
        bool clear = kw_clear(c);
        bool hit = truthy(get(c, "range", false));
        if (!hit && has("R3a") && py_in("expiry", get(c, "kw", J::array())) && clear) hit = true;
        if (!hit && has("R4a") && py_in("old", get(c, "kw", J::array())) && clear) hit = true;
        if (!hit) ny_offered.push_back(c);
    }
    if (status == "none" && !ny_offered.empty()) status = "no_year";
    J rep = J::array();
    for (const auto& c : surv) {
        if (truthy(get(c, "ambiguous"))) {
            const J& rs = at(c, "readings");
            if (!rs.is_array()) throw PyError("TypeError", "readings must be a list");
            if (rs.empty()) throw PyError("IndexError", "list index out of range");
            J x = c;
            x["iso"] = at(rs[0], "iso");
            rep.push_back(std::move(x));
        } else rep.push_back(c);
    }
    J ranked = J::array();
    for (const auto& c : rank(rep)) {
        if (truthy(get(c, "ambiguous"))) {
            for (const auto& r : at(c, "readings")) {
                J x = c;
                x["iso"] = at(r, "iso");
                x["reading"] = at(r, "reading");
                ranked.push_back(std::move(x));
            }
        } else ranked.push_back(c);
    }
    J dropped = J::array();
    for (size_t i = 0; i < cands.size(); ++i)
        if (!why[i].empty()) {
            J d = subset(cands[i], {"text", "iso", "line", "context"});
            d["rules"] = why[i];
            dropped.push_back(std::move(d));
        }
    J all_cands = cands;
    for (const auto& c : no_year) {
        J x = c;
        x["plausible"] = false;
        all_cands.push_back(std::move(x));
    }
    J rules_out = J::array();
    for (auto& r : sp.rules)
        if (rules.count(r)) rules_out.push_back(r);
    J ny_out = J::array();
    if (status == "no_year")
        for (const auto& c : ny_offered) ny_out.push_back(subset(c, {"text", "line", "context"}));
    return {{"date", iso},
            {"status", status},
            {"candidates", all_cands},
            {"rules", rules_out},
            {"scan_date", scan.iso()},
            {"survivors", ranked},
            {"dropped", dropped},
            {"rank_signals", rank_signals(rep)},
            {"default", ranked.empty() ? J(nullptr) : at(ranked[0], "iso")},
            {"no_year", ny_out},
            {"two_digit_year", yy_info}};
}

J convert_printed_date(const J& text, const Date& scan, bool yy_reiwa) {
    J iso = parse_date_text(text);
    if (truthy(iso)) return {{"iso", iso}, {"how", "parse"}, {"status", "unique"}, {"reading", nullptr}};
    if (!text.is_string() || uc::strip(Ustr(text)).empty())
        return {{"iso", nullptr}, {"how", nullptr}, {"status", "none"}, {"reading", nullptr}};
    RuleSet rules;
    if (yy_reiwa) rules.insert("yy_reiwa");
    J one = J::array({text});
    J res = resolve_receipt_date(find_date_candidates(one, true, nullptr), scan, SP().min_date, rules,
                                 find_no_year_dates(one));
    const J& yy = res["two_digit_year"];
    return {{"iso", res["date"]},
            {"how", truthy(res["date"]) ? J("finder") : J(nullptr)},
            {"status", res["status"]},
            {"reading", truthy(yy) ? at(yy, "reading") : J(nullptr)}};
}

namespace {
// dict.setdefault(c["text"], c) over a sequence, keeping first-insertion order
J dedupe_by_text(const std::vector<J>& seq) {
    std::vector<J> keys;
    J out = J::array();
    for (const auto& c : seq) {
        const J& t = at(c, "text");
        if (std::find(keys.begin(), keys.end(), t) != keys.end()) continue;
        keys.push_back(t);
        out.push_back(c);
    }
    return out;
}
}  // namespace

J choice_candidates(const J& resolution) {
    const Spec& sp = SP();
    J surv = get(resolution, "survivors");
    if (truthy(surv)) {
        if (!surv.is_array()) throw PyError("TypeError", "survivors must be a list");
        return dedupe_by_text(std::vector<J>(surv.begin(), surv.end()));
    }
    std::vector<J> ok, primary;
    for (const auto& c : at(resolution, "candidates"))
        if (truthy(at(c, "plausible"))) ok.push_back(c);
    for (const auto& c : ok)
        if (!sp.distractor(at(c, "context"))) primary.push_back(c);
    J offered = dedupe_by_text(primary.empty() ? ok : primary);
    std::vector<J> v(offered.begin(), offered.end());
    std::stable_sort(v.begin(), v.end(), [](const J& a, const J& b) {
        return !issue_like(at(a, "context")) < !issue_like(at(b, "context"));
    });
    return J(v);
}

J suggested_candidate(const J& resolution) {
    J offered = choice_candidates(resolution);
    std::vector<J> issue_dates;
    for (const auto& c : offered)
        if (issue_like(at(c, "context"))) {
            const J& iso = at(c, "iso");
            if (std::find(issue_dates.begin(), issue_dates.end(), iso) == issue_dates.end()) issue_dates.push_back(iso);
        }
    return !offered.empty() && issue_dates.size() == 1 ? offered[0] : J(nullptr);
}

J find_relative_dates(const J& text, const Date& today) {
    const Spec& sp = SP();
    u32 s = uc::nfkc(Ustr(text));
    J out = J::array();
    for (const auto& m : sp.RELATIVE.finditer(s)) {
        u32 g0 = m.str(s, 0);
        bool ascii = std::all_of(g0.begin(), g0.end(), [](char32_t c) { return c < 0x80; });
        if (ascii && ((m.start() && uc::is_alpha(s[size_t(m.start()) - 1])) ||
                      (size_t(m.end()) < s.size() && uc::is_alpha(s[size_t(m.end())]))))
            continue;
        std::string_view name = sp.RELATIVE.group_name(m.lastindex);
        size_t k = size_t(std::stoul(std::string(name.substr(1))));
        const J& off = sp.relative_offsets.at(k);
        Date d;
        if (off.is_string()) {  // last_month_end
            d = Date{today.y, today.m, 1}.plus_days(-1);
        } else {
            d = today.plus_days(off.get<long>());
        }
        out.push_back({{"text", S(g0)}, {"iso", d.iso()}, {"context", "relative"}});
    }
    return out;
}

// ------------------------------------------------------------ JSON entry point

namespace {

Date date_arg(const J& in, const char* key, std::optional<Date> dflt = std::nullopt) {
    auto it = in.find(key);
    if (it == in.end() || it->is_null()) {
        if (dflt) return *dflt;
        throw PyError("ValueError", std::string("missing ") + key);
    }
    return civil::from_iso(*it);
}

J arg(const J& in, const char* key, J dflt = nullptr) {
    auto it = in.find(key);
    return it == in.end() ? dflt : *it;
}

}  // namespace

J run_op(const J& in) {
    if (!in.is_object()) throw PyError("TypeError", "input must be an object");
    std::string op = arg(in, "op", "").is_string() ? arg(in, "op", "").get<std::string>() : "";
    if (op == "receipt") {
        J lines = arg(in, "lines");
        Date scan = date_arg(in, "scan_date");
        Date mn = date_arg(in, "min_date", SP().min_date);
        RuleSet rules = parse_rules(arg(in, "rules", "safe"));
        J res = resolve_receipt_date(find_date_candidates(lines, true, nullptr), scan, mn, rules, find_no_year_dates(lines));
        return {{"resolution", res}, {"offered", choice_candidates(res)}, {"suggested", suggested_candidate(res)}};
    }
    if (op == "resolve") {  // arguments converted in a fixed order (C++ leaves call-argument order unspecified)
        Date scan = date_arg(in, "scan_date");
        Date mn = date_arg(in, "min_date", SP().min_date);
        RuleSet rules = parse_rules(arg(in, "rules", "baseline"));
        return resolve_receipt_date(arg(in, "candidates"), scan, mn, rules, arg(in, "no_year"));
    }
    if (op == "find") return find_date_candidates(arg(in, "lines"), truthy(arg(in, "annotate", false)), arg(in, "extended"));
    if (op == "find_no_year") return find_no_year_dates(arg(in, "lines"));
    if (op == "parse") return parse_date_text(arg(in, "text"));
    if (op == "is_iso") return is_iso(arg(in, "s"));
    if (op == "line_context") return line_context(arg(in, "line"));
    if (op == "convert") {
        Date scan = date_arg(in, "scan_date");
        return convert_printed_date(arg(in, "text"), scan, truthy(arg(in, "yy_reiwa", false)));
    }
    if (op == "choice") return choice_candidates(arg(in, "resolution"));
    if (op == "suggested") return suggested_candidate(arg(in, "resolution"));
    if (op == "relative") return find_relative_dates(arg(in, "text"), date_arg(in, "today"));
    if (op == "parse_rules") {
        RuleSet r = parse_rules(arg(in, "spec"));
        return J(std::vector<std::string>(r.begin(), r.end()));
    }
    if (op == "rules_label") return rules_label(arg(in, "spec"));
    if (op == "yy_window") {
        auto [lo, hi] = yy_window(date_arg(in, "scan_date"));
        return J::array({lo.iso(), hi.iso()});
    }
    // Self-test ops of the Unicode layer (not part of the reference): compared exhaustively with
    // Python's unicodedata / str methods by bindings/python/tests/test_unicode_layer.py.
    if (op == "_nfkc") return S(uc::nfkc(Ustr(arg(in, "text"))));
    if (op == "_nfkc_each" || op == "_props") {
        u32 t = Ustr(arg(in, "text"));
        J out = J::array();
        for (char32_t c : t) {
            if (op == "_nfkc_each") out.push_back(S(uc::nfkc(u32(1, c))));
            else out.push_back(J::array({uc::decimal_value(c), uc::is_digit(c), uc::is_space(c), uc::is_alpha(c)}));
        }
        return out;
    }
    throw PyError("ValueError", "unknown op: " + op);
}

}  // namespace chobo::dates
