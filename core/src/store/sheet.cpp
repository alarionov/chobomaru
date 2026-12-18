#include "store/sheet.h"

#include <algorithm>

#include "dates/civil.h"
#include "dates/dates.h"
#include "store/csv.h"
#include "store/db.h"
#include "unicode/ucd.h"
#include "util/embedded.h"

namespace chobo::store::sheet {
namespace {

uc::u32 to32(std::string_view s) {
    uc::u32 u;
    if (!uc::utf8_to_u32(s, u)) invalid("text is not valid UTF-8");
    return u;
}

struct Alias {
    Field field;
    bool required;
    std::vector<std::string> keys;  // normalised names
};

const std::vector<Alias>& aliases() {
    static const std::vector<Alias> a = [] {
        std::vector<Alias> out;
        J doc = J::parse(embedded::store_import_aliases_json());
        for (const J& c : doc.at("columns")) {
            const std::string f = c.at("field").get<std::string>();
            int idx = -1;
            for (int k = 0; k < kFieldCount; ++k)
                if (f == field_name(Field(k))) idx = k;
            if (idx < 0) throw std::logic_error("import_aliases.json: unknown field " + f);
            Alias al{Field(idx), c.at("required").get<bool>(), {}};
            for (const J& n : c.at("names")) al.keys.push_back(norm_key(n.get<std::string>()));
            out.push_back(std::move(al));
        }
        return out;
    }();
    return a;
}

bool all_digits(std::string_view s) {
    return !s.empty() && std::all_of(s.begin(), s.end(), [](char c) { return c >= '0' && c <= '9'; });
}

// splits "a<sep>b<sep>c" where every piece is digits; returns false on any other shape
bool split_digits(std::string_view s, std::string_view seps, std::vector<int>& out) {
    out.clear();
    size_t i = 0;
    while (true) {
        size_t j = s.find_first_of(seps, i);
        std::string_view p = s.substr(i, j == std::string_view::npos ? std::string_view::npos : j - i);
        if (!all_digits(p) || p.size() > 4) return false;
        out.push_back(std::stoi(std::string(p)));
        if (j == std::string_view::npos) return true;
        i = j + 1;
    }
}

bool strip_suffix(std::string& s, std::string_view suf) {
    if (s.size() >= suf.size() && s.compare(s.size() - suf.size(), suf.size(), suf) == 0) {
        s.resize(s.size() - suf.size());
        return true;
    }
    return false;
}

bool strip_prefix(std::string& s, std::string_view pre) {
    if (s.compare(0, pre.size(), pre) == 0) {
        s.erase(0, pre.size());
        return true;
    }
    return false;
}

// "Y年M月D日", "M月D日", "D日" -> numbers in order; false if the text has another shape
bool kanji_date(std::string s, std::vector<int>& out) {
    out.clear();
    if (!strip_suffix(s, "日")) return false;
    std::vector<std::string> parts;
    for (const char* sep : {"年", "月"}) {
        size_t p = s.find(sep);
        if (p != std::string::npos) {
            parts.push_back(s.substr(0, p));
            s.erase(0, p + std::string_view(sep).size());
        } else parts.push_back("");
    }
    parts.push_back(s);
    // year present needs month; allowed shapes: Y M D, M D, D
    if (!parts[0].empty() && parts[1].empty()) return false;
    for (const auto& p : parts) {
        if (p.empty()) continue;
        if (!all_digits(p) || p.size() > 4) return false;
        out.push_back(std::stoi(p));
    }
    if (parts[0].empty() && !parts[1].empty() && s.empty()) return false;
    return !out.empty();
}

std::string trim(std::string_view s) { return uc::to_utf8(uc::strip(to32(s))); }

}  // namespace

const char* field_name(Field f) {
    static const char* n[] = {"date", "category", "amount", "payment_method", "claim", "store", "note"};
    return n[f];
}

std::string norm_key(std::string_view s) {
    uc::u32 n = uc::nfkc(to32(s));
    n.erase(std::remove_if(n.begin(), n.end(), [](char32_t c) { return uc::is_space(c); }), n.end());
    return uc::to_utf8(n);
}

std::string norm_label(std::string_view s) { return uc::to_utf8(uc::strip(uc::nfkc(to32(s)))); }

Grid from_csv(std::string_view text) {
    Grid g;
    for (auto& r : csv::parse(text)) g.push_back(GridRow{r.line, std::move(r.fields)});
    return g;
}

Grid from_cells(const J& rows) {
    if (!rows.is_array()) invalid("file.cells must be an array of rows");
    Grid g;
    int line = 0;
    for (const J& r : rows) {
        ++line;
        if (!r.is_array()) invalid("file.cells: row " + std::to_string(line) + " is not an array");
        GridRow gr{line, {}};
        for (const J& c : r) {
            if (c.is_string()) gr.cells.push_back(c.get<std::string>());
            else if (c.is_null()) gr.cells.emplace_back();
            else if (c.is_number_integer() || c.is_boolean()) gr.cells.push_back(c.is_boolean() ? (c.get<bool>() ? "TRUE" : "FALSE") : c.dump());
            else invalid("file.cells: row " + std::to_string(line) + " has a cell that is not text, an integer, a boolean or null");
        }
        g.push_back(std::move(gr));
    }
    return g;
}

Grid take_range(const Grid& g, const J& range) {
    if (!range.is_object()) invalid("options.range must be an object {row, col, rows?, cols?}");
    auto num = [&](const char* k, bool req) -> long {
        auto it = range.find(k);
        if (it == range.end() || it->is_null()) {
            if (req) invalid(std::string("options.range.") + k + " is required");
            return -1;
        }
        if (!it->is_number_integer() || it->get<long>() < 1) invalid(std::string("options.range.") + k + " must be an integer >= 1");
        return it->get<long>();
    };
    const long r0 = num("row", true), c0 = num("col", true), nr = num("rows", false), nc = num("cols", false);
    Grid out;
    for (const auto& row : g) {
        if (row.line < r0 || (nr > 0 && row.line >= r0 + nr)) continue;
        GridRow x{row.line, {}};
        for (long c = c0 - 1; c < long(row.cells.size()) && (nc < 0 || c < c0 - 1 + nc); ++c) x.cells.push_back(row.cells[size_t(c)]);
        out.push_back(std::move(x));
    }
    return out;
}

Header read_header(const Grid& g, size_t& first) {
    size_t i = 0;
    auto blank = [](const GridRow& r) {
        return std::all_of(r.cells.begin(), r.cells.end(), [](const std::string& c) { return norm_key(c).empty(); });
    };
    while (i < g.size() && blank(g[i])) ++i;
    if (i == g.size()) invalid("import: no header row (the range or file is empty)");
    Header h;
    h.line = g[i].line;
    h.col.fill(-1);
    for (size_t c = 0; c < g[i].cells.size(); ++c) {
        const std::string& text = g[i].cells[c];
        std::string k = norm_key(text);
        if (k.empty()) continue;
        bool found = false;
        for (const Alias& a : aliases()) {
            if (std::find(a.keys.begin(), a.keys.end(), k) == a.keys.end()) continue;
            if (h.col[a.field] >= 0)
                invalid("import: two columns name " + std::string(field_name(a.field)) + ": '" + h.name[a.field] + "' and '" + text + "'");
            h.col[a.field] = int(c), h.name[a.field] = text, found = true;
        }
        if (!found) h.ignored.push_back(text);
    }
    std::string missing;
    for (const Alias& a : aliases())
        if (a.required && h.col[a.field] < 0) missing += (missing.empty() ? "" : ", ") + std::string(field_name(a.field));
    if (!missing.empty()) invalid("import: the header row (line " + std::to_string(h.line) + ") has no column for " + missing);
    first = i + 1;
    return h;
}

std::optional<int64_t> parse_amount(std::string_view cell, std::string& why) {
    std::string s = norm_label(cell);  // NFKC: full-width digits, ￥ -> ¥, （） -> ()
    if (s.empty()) {
        why = "amount is empty";
        return std::nullopt;
    }
    bool neg = false;
    if (s.size() >= 2 && s.front() == '(' && s.back() == ')') neg = true, s = trim(s.substr(1, s.size() - 2));
    for (int pass = 0; pass < 2; ++pass) {  // sign and currency mark in either order: -¥500, ¥-500
        for (std::string_view m : {"-", "\xE2\x88\x92" /* − */, "\xE2\x96\xB3" /* △ */, "\xE2\x96\xB2" /* ▲ */})
            if (strip_prefix(s, m)) {
                if (neg) {
                    why = "amount has two minus signs: " + std::string(cell);
                    return std::nullopt;
                }
                neg = true;
                s = trim(s);
            }
        for (std::string_view m : {"\xC2\xA5" /* ¥ */, "\\"})
            if (strip_prefix(s, m)) s = trim(s);
    }
    if (strip_suffix(s, "円")) s = trim(s);
    std::string digits;
    if (s.find(',') != std::string::npos) {  // thousands commas: 1-3 digits, then groups of exactly three
        size_t i = 0, k = 0;
        while (true) {
            size_t j = s.find(',', i);
            std::string_view g = std::string_view(s).substr(i, j == std::string::npos ? std::string::npos : j - i);
            bool ok = all_digits(g) && (k == 0 ? g.size() <= 3 : g.size() == 3);
            if (!ok) {
                why = "amount has misplaced commas: " + std::string(cell);
                return std::nullopt;
            }
            digits += g;
            if (j == std::string::npos) break;
            i = j + 1, ++k;
        }
    } else digits = s;
    if (!all_digits(digits)) {
        why = digits.find('.') != std::string::npos ? "amount must be whole yen: " + std::string(cell)
                                                     : "amount is not a number: " + std::string(cell);
        return std::nullopt;
    }
    if (digits.size() > 15) {
        why = "amount is too large: " + std::string(cell);
        return std::nullopt;
    }
    int64_t v = std::stoll(digits);
    return neg ? -v : v;
}

std::optional<std::string> parse_date(std::string_view cell, const DateOptions& o, std::string& why) {
    const std::string raw(cell);
    std::string s = norm_label(cell);
    if (s.empty()) {
        why = "date is empty";
        return std::nullopt;
    }
    // a trailing weekday as sheets print it: 2027/01/10(日), 1月10日 (日)
    for (std::string_view wd : {"月", "火", "水", "木", "金", "土", "日"}) {
        std::string suf = "(" + std::string(wd) + ")";
        if (strip_suffix(s, suf)) {
            s = trim(s);
            break;
        }
    }
    std::vector<int> n;
    int y = 0, m = 0, d = 0;
    bool have_year = true, have_month = true;
    if (split_digits(s, "/-.", n) && (n.size() == 3 || n.size() == 2)) {
        if (n.size() == 3) {
            if (std::to_string(n[0]).size() != 4 || s.find_first_of("/-.") != 4) {
                why = "date must start with a four-digit year (YYYY/MM/DD): " + raw;
                return std::nullopt;
            }
            y = n[0], m = n[1], d = n[2];
        } else have_year = false, m = n[0], d = n[1];
    } else if (kanji_date(s, n)) {
        if (n.size() == 3) y = n[0], m = n[1], d = n[2];
        else if (n.size() == 2) have_year = false, m = n[0], d = n[1];
        else have_year = have_month = false, d = n[0];
    } else if (all_digits(s) && s.size() <= 2) {
        have_year = have_month = false, d = std::stoi(s);
    } else {
        // era forms (令和6年1月10日, R6.1.10, …): the dates module, which also reads the receipt dates
        civil::Date scan = civil::from_iso(J(o.scan_iso));
        J r = dates::convert_printed_date(J(raw), scan, false);
        if (r.value("status", std::string()) == "unique" && r.at("iso").is_string()) return r.at("iso").get<std::string>();
        why = "unrecognised date: " + raw;
        return std::nullopt;
    }
    if (!have_month) {
        if (!o.default_month || !o.default_year) {
            why = "date has no month or year: " + raw + " (pass the import options default_year and default_month)";
            return std::nullopt;
        }
        m = *o.default_month;
    }
    if (!have_year) {
        if (!o.default_year) {
            why = "date has no year: " + raw + " (pass the import option default_year)";
            return std::nullopt;
        }
        y = *o.default_year;
    }
    if (!civil::valid(y, m, d)) {
        why = "no such date: " + raw;
        return std::nullopt;
    }
    return civil::Date{y, m, d}.iso();
}

std::optional<bool> parse_claim(std::string_view cell) {
    std::string s = norm_label(cell);
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    if (s.empty() || s == "0" || s == "false" || s == "\xC3\x97" /* × */) return false;
    if (s == "1" || s == "true" || s == "\xE2\x97\x8B" /* ○ */) return true;
    return std::nullopt;
}

}  // namespace chobo::store::sheet
