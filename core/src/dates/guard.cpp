#include "dates/guard.h"

#include <algorithm>

#include "unicode/ucd.h"
#include "util/pyhelp.h"

namespace chobo::dates {

namespace {
using uc::u32;

const u32 kWdJa = U"月火水木金土日";
const char* const kWdEn[] = {"mon", "tue", "wed", "thu", "fri", "sat", "sun"};

int ja_index(char32_t c) {
    auto p = kWdJa.find(c);
    return p == u32::npos ? -1 : int(p);
}
char32_t lower_ascii(char32_t c) { return c >= U'A' && c <= U'Z' ? c + 32 : c; }
bool ascii_letter(char32_t c) { return (c >= U'a' && c <= U'z') || (c >= U'A' && c <= U'Z'); }
size_t skip_space(const u32& s, size_t j) {
    while (j < s.size() && uc::is_space(s[j])) ++j;
    return j;
}
bool open_br(char32_t c) { return c == U'(' || c == U'['; }
bool close_br(char32_t c) { return c == U')' || c == U']'; }

// [(\[]\s*([月火水木金土日])\s*(?:曜日?)?\s*[)\]]
int bracket_at(const u32& s, size_t i) {
    if (!open_br(s[i])) return -1;
    size_t j = skip_space(s, i + 1);
    if (j >= s.size()) return -1;
    int wd = ja_index(s[j]);
    if (wd < 0) return -1;
    j = skip_space(s, j + 1);
    if (j < s.size() && s[j] == U'曜') {
        ++j;
        if (j < s.size() && s[j] == U'日') ++j;
    }
    j = skip_space(s, j);
    return j < s.size() && close_br(s[j]) ? wd : -1;
}
// ([月火水木金土日])\s*曜
int youbi_at(const u32& s, size_t i) {
    int wd = ja_index(s[i]);
    if (wd < 0) return -1;
    size_t j = skip_space(s, i + 1);
    return j < s.size() && s[j] == U'曜' ? wd : -1;
}
// [(\[]\s*(mon|tue|wed|thu|fri|sat|sun)[a-z]*\.?\s*[)\]]   (case-insensitive)
int english_at(const u32& s, size_t i) {
    if (!open_br(s[i])) return -1;
    size_t j = skip_space(s, i + 1);
    if (j + 3 > s.size()) return -1;
    int wd = -1;
    for (int k = 0; k < 7 && wd < 0; ++k) {
        bool ok = true;
        for (int c = 0; c < 3; ++c) ok = ok && lower_ascii(s[j + c]) == char32_t(kWdEn[k][c]);
        if (ok) wd = k;
    }
    if (wd < 0) return -1;
    j += 3;
    while (j < s.size() && ascii_letter(s[j])) ++j;
    if (j < s.size() && s[j] == U'.') ++j;
    j = skip_space(s, j);
    return j < s.size() && close_br(s[j]) ? wd : -1;
}

double num(const J& v) { return v.is_number() ? v.get<double>() : 0.0; }
bool has_box(const J& l) { return l.is_object() && l.contains("box") && l["box"].is_array() && l["box"].size() >= 4; }
bool has_row(const J& l) { return l.is_object() && l.contains("row") && !l["row"].is_null(); }

std::vector<std::string> line_texts(const J& lines) {
    std::vector<std::string> out;
    if (lines.is_string()) {
        const std::string& t = lines.get_ref<const std::string&>();
        for (size_t a = 0;;) {
            size_t b = t.find('\n', a);
            out.push_back(t.substr(a, b == std::string::npos ? std::string::npos : b - a));
            if (b == std::string::npos) break;
            a = b + 1;
        }
        return out;
    }
    for (const auto& l : lines) {
        const J& t = l.is_object() ? l.value("text", J("")) : l;
        out.push_back(t.is_string() ? t.get<std::string>() : std::string());
    }
    return out;
}

// the date's own box from the printed date on, then the boxes of the same printed row to its right, in x order
std::vector<std::string> text_after_date(const J& lines, const std::vector<std::string>& texts, size_t idx,
                                         const std::string& date_text) {
    std::string own = texts[idx];
    if (!date_text.empty()) {
        auto p = own.find(date_text);
        if (p != std::string::npos) own = own.substr(p);
    }
    std::vector<std::string> out{own};
    if (!lines.is_array() || !has_box(lines[idx])) return out;
    const J& me = lines[idx];
    const J& b = me["box"];
    const double cy = (num(b[1]) + num(b[3])) / 2, mid = num(b[0]) + (num(b[2]) - num(b[0])) / 2;
    std::vector<std::pair<double, size_t>> right;
    for (size_t i = 0; i < lines.size(); ++i) {
        if (i == idx || !has_box(lines[i])) continue;
        const J& o = lines[i];
        const J& ob = o["box"];
        bool same = has_row(me) && has_row(o) ? o["row"] == me["row"] : num(ob[1]) <= cy && cy <= num(ob[3]);
        if (same && num(ob[0]) >= mid) right.emplace_back(num(ob[0]), i);
    }
    std::stable_sort(right.begin(), right.end(), [](const auto& x, const auto& y) { return x.first < y.first; });
    for (const auto& r : right) out.push_back(texts[r.second]);
    return out;
}
}  // namespace

int weekday_of(const civil::Date& d) { return int((d.ordinal() + 6) % 7); }

int printed_weekday(const std::vector<std::string>& texts) {
    for (const auto& t : texts) {
        u32 s = uc::nfkc(py::U(t));
        int best = -1;
        size_t best_at = 0;
        auto first = [&](int (*f)(const u32&, size_t)) {
            for (size_t i = 0; i < s.size(); ++i) {
                int wd = f(s, i);
                if (wd < 0) continue;
                if (best < 0 || i < best_at || (i == best_at && wd < best)) best = wd, best_at = i;
                return;
            }
        };
        first(bracket_at);
        first(youbi_at);
        first(english_at);
        if (best >= 0) return best;
    }
    return -1;
}

std::vector<std::string> date_guard(const std::string& date_iso, const civil::Date& scan, const J& lines,
                                    const std::vector<std::pair<long, std::string>>& refs, bool second_ran,
                                    const J& second_iso, const GuardConfig& cfg) {
    std::vector<std::string> reasons;
    const civil::Date d = civil::from_iso(J(date_iso));
    if (cfg.weekday) {
        const std::vector<std::string> texts = line_texts(lines);
        bool match = false, mismatch = false;
        for (const auto& [li, t] : refs) {
            if (li < 0 || size_t(li) >= texts.size()) continue;
            int wd = printed_weekday(text_after_date(lines, texts, size_t(li), t));
            if (wd < 0) continue;
            (wd == weekday_of(d) ? match : mismatch) = true;
        }
        if (mismatch && !match) reasons.push_back("weekday_mismatch");
    }
    if (d.ordinal() > scan.ordinal() + cfg.max_future_days) reasons.push_back("after_scan_date");
    else if (cfg.max_age_days && d.ordinal() < scan.ordinal() - *cfg.max_age_days) reasons.push_back("older_than_max_age");
    if (cfg.engines && second_ran && !(second_iso.is_string() && second_iso.get<std::string>() == date_iso))
        reasons.push_back("engines_disagree");
    return reasons;
}

GuardConfig guard_config(const J& opts) {
    GuardConfig c;
    if (!opts.is_object() || !opts.contains("date_guard")) return c;
    const J& g = opts.at("date_guard");
    if (!g.is_object()) throw PyError("ValueError", "date_guard must be an object");
    auto flag = [&](const char* k, bool& v) {
        if (!g.contains(k)) return;
        if (!g[k].is_boolean()) throw PyError("ValueError", std::string("date_guard.") + k + " must be true or false");
        v = g[k].get<bool>();
    };
    auto days = [&](const char* k) -> long {
        if (!g[k].is_number_integer() || g[k].get<long>() < 0 || g[k].get<long>() > 3650000)
            throw PyError("ValueError", std::string("date_guard.") + k + " must be a whole number of days >= 0");
        return g[k].get<long>();
    };
    flag("weekday", c.weekday);
    flag("engines", c.engines);
    if (g.contains("max_age_days")) c.max_age_days = g["max_age_days"].is_null() ? std::nullopt : std::optional<long>(days("max_age_days"));
    if (g.contains("max_future_days")) c.max_future_days = days("max_future_days");
    return c;
}

}  // namespace chobo::dates
