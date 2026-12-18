// Masking of receipt line texts for export (rows.json v2 "artifacts"; docs/store-and-periods.md "Export masking").
// Receipt text can carry card digits, member and point-card numbers, phone numbers and the 宛名 name. Masking hides
// ONLY identifiers and never touches an amount, a date, a time, a quantity or the invoice registration number (review
// fix B, 2026-12-13). Code rules, no model; the line count, order and every non-identifier character are kept.
// Groups: digit runs joined by single '-' '.' (and spaces between 4-digit blocks, or a 4-digit block and 8-15 more
// digits), with mask marks (* ＊ ● • X x, in runs of 2+: a single one is an amount's ¥ read as *, or a quantity's x).
// Dates (19yy/20yy, month, day with - / .) are never part of a group, also when glued to a time or a number. A group is
// - kept when it is a date (Y-M-D, Y.M.D, D.M.Y forms), when it is T + 13 digits (registration number), or when it
//   is amount-like (¥ / ￥ / \ / @ before at most 2 blocks, a sign before a single block but not a hyphen after a
//   letter, 円 or , after it; "No-" receipt numbers count as kept);
// - masked when it holds a mask mark and 3+ digits (****1234), has 10+ digits (card, phone without separators, member
//   number), is a phone form 0d-d-d / 0d.d.d / (0d)d-d, or follows a keyword (カード, 会員, ポイント, 承認, 端末, 電話,
//   番号, card, point, tel, member; ASCII keywords on word boundaries) on the same line with 6+ digits, or is a 5-9
//   digit single number after a masked card-like group (12+) on the same line;
// - a card split over two lines: two consecutive lines that are each only a digit group, together 12-19 digits.
// Round 5: a phone written with spaces (0d.. d.. d..), a hyphen right after a keyword is no minus sign, and an
// e-mail address loses its local part.
// Names: a line ending in 様 / 御中 / 殿 (after spaces) has everything but the honorific masked; a 宛名 line masks what
// follows it on the line, or the next line when nothing follows and the next line has no digit.
#include <algorithm>
#include <cstdio>
#include <optional>
#include <string>
#include <vector>

#include "store/text.h"
#include "unicode/ucd.h"

namespace chobo::store {
namespace {

bool is_digit(char32_t c) { return (c >= U'0' && c <= U'9') || (c >= U'０' && c <= U'９'); }
int dval(char32_t c) { return c >= U'０' ? int(c - U'０') : int(c - U'0'); }
bool is_x(char32_t c) { return c == U'X' || c == U'x' || c == U'Ｘ' || c == U'ｘ'; }
bool is_star(char32_t c) { return c == U'*' || c == U'＊' || c == U'●' || c == U'•'; }
// a mask mark at i: a star or an X in a run of 2+ of them. A single one is not: "2 x 129", "2X129", and an OCR that
// reads ¥ as * ("*645", "990*") are amounts
bool is_mark(const uc::u32& s, size_t i) {
    auto m = [&](size_t k) { return is_star(s[k]) || is_x(s[k]); };
    if (!m(i)) return false;
    return (i > 0 && m(i - 1)) || (i + 1 < s.size() && m(i + 1));
}
bool is_sep(char32_t c) { return c == U'-' || c == U'‐' || c == U'−' || c == U'－' || c == U'.' || c == U'．'; }
bool is_blank(char32_t c) { return c == U' ' || c == U'　'; }
bool ascii_letter(char32_t c) { return (c >= U'a' && c <= U'z') || (c >= U'A' && c <= U'Z') || (c >= U'ａ' && c <= U'ｚ') || (c >= U'Ａ' && c <= U'Ｚ'); }
char32_t fold(char32_t c) {  // full-width ASCII -> ASCII, upper -> lower (1:1, so positions stay)
    if (c >= U'！' && c <= U'～') c = c - U'！' + U'!';
    if (c >= U'A' && c <= U'Z') c = c - U'A' + U'a';
    return c;
}

int num(const uc::u32& s, size_t b, size_t e) {
    int v = 0;
    for (size_t k = b; k < e && v < 100000; ++k)
        if (is_digit(s[k])) v = v * 10 + dval(s[k]);
    return v;
}

struct Grp {
    size_t b = 0, e = 0;            // [b, e) in the line
    std::vector<int> sizes;         // digits per block
    std::vector<char32_t> seps;     // the separators between blocks
    int digits = 0, marks = 0;
};

// the groups of a line: blocks of digits / marks joined by single '-' or '.'; then consecutive groups that are each
// one 4-character block, separated by one space, merge (a card printed in fours)
// dates written 19yy / 20yy then month and day with one separator (- / .), also when OCR glued them to the next
// token ("2025-12-3012:34:56", "2025/12/301234-567"): the day takes 2 digits when they make a valid day. These
// characters are never part of a group, so a date is never masked.
std::vector<bool> date_spans(const uc::u32& s) {
    std::vector<bool> prot(s.size(), false);
    auto dsep = [](char32_t c) { return c == U'-' || c == U'/' || c == U'.' || c == U'－' || c == U'／' || c == U'．'; };
    for (size_t i = 0; i + 7 < s.size() + 1; ++i) {
        if (i > 0 && is_digit(s[i - 1])) continue;
        if (i + 4 > s.size() || !is_digit(s[i]) || !is_digit(s[i + 1]) || !is_digit(s[i + 2]) || !is_digit(s[i + 3])) continue;
        const int y = num(s, i, i + 4);
        if (y < 1900 || y > 2099) continue;
        size_t k = i + 4;
        if (k >= s.size() || !dsep(s[k])) continue;
        const char32_t sep = s[k++];
        size_t m0 = k;
        while (k < s.size() && is_digit(s[k]) && k - m0 < 2) ++k;
        if (k == m0 || k >= s.size() || s[k] != sep) continue;
        const int mo = num(s, m0, k);
        if (mo < 1 || mo > 12) continue;
        size_t d0 = ++k;
        if (d0 >= s.size() || !is_digit(s[d0])) continue;
        size_t e = d0 + 1;
        if (e < s.size() && is_digit(s[e]) && num(s, d0, e + 1) >= 1 && num(s, d0, e + 1) <= 31) ++e;
        const int d = num(s, d0, e);
        if (d < 1 || d > 31) continue;
        for (size_t q = i; q < e; ++q) prot[q] = true;
        i = e - 1;
    }
    return prot;
}

std::vector<Grp> groups_of(const uc::u32& s) {
    std::vector<Grp> prim;
    const std::vector<bool> prot = date_spans(s);
    auto dig = [&](size_t k) { return is_digit(s[k]) && !prot[k]; };
    size_t i = 0;
    auto block = [&](size_t k, int& d, int& m) {
        size_t j = k;
        while (j < s.size() && (dig(j) || is_mark(s, j))) (dig(j) ? d : m) += 1, ++j;
        return j;
    };
    while (i < s.size()) {
        if (!dig(i) && !is_mark(s, i)) {
            ++i;
            continue;
        }
        Grp g;
        g.b = i;
        int d = 0, m = 0;
        size_t j = block(i, d, m);
        g.sizes.push_back(d + m), g.digits += d, g.marks += m;
        while (j + 1 < s.size() && is_sep(s[j]) && (dig(j + 1) || is_mark(s, j + 1))) {
            int d2 = 0, m2 = 0;
            const char32_t c = s[j];
            j = block(j + 1, d2, m2);
            g.seps.push_back(c), g.sizes.push_back(d2 + m2), g.digits += d2, g.marks += m2;
        }
        g.e = j;
        prim.push_back(g);
        i = j;
    }
    std::vector<Grp> out;
    for (const Grp& g : prim) {
        if (!out.empty()) {
            Grp& p = out.back();
            const bool fours = g.sizes.size() == 1 && g.sizes[0] == 4 && p.sizes.back() == 4 &&
                               std::all_of(p.seps.begin(), p.seps.end(), [](char32_t c) { return is_blank(c); });
            // a card printed 4 + the rest ("1234 567890123456"): 12-19 digits together
            const bool four_rest = p.sizes.size() == 1 && p.sizes[0] == 4 && p.marks == 0 && g.sizes.size() == 1 && g.marks == 0 &&
                                   g.digits >= 8 && p.digits + g.digits >= 12 && p.digits + g.digits <= 19;
            if ((fours || four_rest) && g.b == p.e + 1 && is_blank(s[p.e])) {
                p.seps.push_back(s[p.e]), p.sizes.push_back(4), p.digits += g.digits, p.marks += g.marks, p.e = g.e;
                continue;
            }
        }
        out.push_back(g);
    }
    return out;
}

// a date: three blocks with one separator, Y-M-D / y-M-D / D-M-Y with a valid month and day
bool is_date(const uc::u32& s, const Grp& g) {
    if (g.sizes.size() != 3 || g.marks || g.seps[0] != g.seps[1]) return false;
    std::vector<int> v;
    size_t k = g.b;
    for (int n : g.sizes) {
        v.push_back(num(s, k, k + size_t(n)));
        k += size_t(n) + 1;
    }
    auto md = [](int mo, int d) { return mo >= 1 && mo <= 12 && d >= 1 && d <= 31; };
    const auto& z = g.sizes;
    if ((z[0] == 4 || z[0] == 2 || z[0] == 1) && z[1] <= 2 && z[2] <= 2 && md(v[1], v[2])) return true;
    if (z[0] <= 2 && z[1] <= 2 && z[2] == 4 && (md(v[1], v[0]) || md(v[0], v[1]))) return true;
    return false;
}

bool keyword_ends_at(const uc::u32& s, size_t pos);

bool amount_like(const uc::u32& s, const Grp& g) {
    size_t p = g.b;
    while (p > 0 && is_blank(s[p - 1])) --p;
    if (p > 0) {
        const char32_t c = s[p - 1];
        // ¥ / @ before a price (a decimal one has 2 blocks)
        if ((c == U'¥' || c == U'￥' || c == U'\\' || c == U'＼' || c == U'@' || c == U'＠') && g.sizes.size() <= 2) return true;
        // a sign before a single number (a discount); '-' right after a letter is a hyphen ("No-", "ID-"): an amount
        // only for a receipt number's "No-" (kept: not personal, the duplicate check reads it)
        // (round 5: not a hyphen right after a keyword, "番号-123456789012", and never 10+ digits: no such price)
        if ((c == U'-' || c == U'−' || c == U'－' || c == U'△' || c == U'▲') && g.sizes.size() == 1 && g.digits <= 9 &&
            !keyword_ends_at(s, p - 1)) {
            const bool after_letter = p >= 2 && (ascii_letter(s[p - 2]) || is_digit(s[p - 2]));
            if (!after_letter) return true;
        }
        // (pass15e: not after a keyword, "会員No-12345678" is a member number: masked like "会員No.12345678")
        if ((c == U'-' || c == U'－') && p >= 3 && (fold(s[p - 3]) == U'n') && fold(s[p - 2]) == U'o') {
            size_t k = p - 3;
            while (k > 0 && is_blank(s[k - 1])) --k;
            if (!keyword_ends_at(s, k)) return true;
        }
    }
    size_t q = g.e;
    while (q < s.size() && is_blank(s[q])) ++q;
    return q < s.size() && (s[q] == U'円' || s[q] == U',' || s[q] == U'，');
}

// T + 13 digits, also as OCR prints it: T-, T:, T followed by a space
bool registration(const uc::u32& s, const Grp& g) {
    if (g.sizes.size() != 1 || g.digits != 13 || g.marks || g.b == 0) return false;
    size_t p = g.b - 1;
    if (p > 0 && (s[p] == U'-' || s[p] == U'－' || s[p] == U':' || s[p] == U'：' || is_blank(s[p]))) --p;
    return s[p] == U'T' || s[p] == U'Ｔ';
}

bool phone(const uc::u32& s, const Grp& g) {
    if (g.marks || !(s[g.b] == U'0' || s[g.b] == U'０')) return false;
    const auto& z = g.sizes;
    return z.size() == 3 && z[0] >= 2 && z[0] <= 5 && z[1] >= 1 && z[1] <= 4 && z[2] >= 3 && z[2] <= 4;
}

void star(uc::u32& s, size_t b, size_t e) {
    for (size_t k = b; k < e; ++k)
        if (is_digit(s[k])) s[k] = U'*';
}

// the first position after a keyword on the line, or npos
size_t keyword_end(const uc::u32& s) {
    uc::u32 f;
    for (char32_t c : s) f.push_back(fold(c));
    static const char32_t* jp[] = {U"カード", U"会員", U"ポイント", U"承認", U"端末", U"電話", U"番号", U"携帯"};
    static const char32_t* en[] = {U"card", U"point", U"tel", U"member", U"phone"};
    size_t best = uc::u32::npos;
    for (const char32_t* k : jp) {
        size_t p = f.find(k);
        if (p != uc::u32::npos) best = std::min(best, p + std::char_traits<char32_t>::length(k));
    }
    for (const char32_t* k : en) {
        const size_t n = std::char_traits<char32_t>::length(k);
        for (size_t p = f.find(k); p != uc::u32::npos; p = f.find(k, p + 1)) {
            const bool left = p == 0 || !ascii_letter(f[p - 1]);
            const bool right = p + n >= f.size() || !ascii_letter(f[p + n]);
            if (left && right) {
                best = std::min(best, p + n);
                break;
            }
        }
    }
    return best;
}

// a keyword (keyword_end's list) ends right before pos
bool keyword_ends_at(const uc::u32& s, size_t pos) {
    static const char32_t* jp[] = {U"カード", U"会員", U"ポイント", U"承認", U"端末", U"電話", U"番号", U"携帯"};
    for (const char32_t* k : jp) {
        const size_t n = std::char_traits<char32_t>::length(k);
        if (pos >= n && s.compare(pos - n, n, k) == 0) return true;
    }
    return false;
}

// the line, only a digit / mark group (spaces around): its digit + mark count, else -1
int lone_group(const uc::u32& s) {
    auto gs = groups_of(s);
    if (gs.size() != 1) return -1;
    for (size_t k = 0; k < s.size(); ++k)
        if ((k < gs[0].b || k >= gs[0].e) && !is_blank(s[k]) && !uc::is_space(s[k])) return -1;
    if (is_date(s, gs[0]) || amount_like(s, gs[0])) return -1;
    return gs[0].digits + gs[0].marks;
}

// an e-mail address (round 5): the local part before '@' (letters, digits, . _ % + -), when a domain with a dot
// follows; its characters become '*' (the domain stays). "@120" (a unit price) has no local part: untouched.
void mask_emails(uc::u32& s) {
    auto local = [](char32_t c) {
        c = fold(c);
        return (c >= U'a' && c <= U'z') || (c >= U'0' && c <= U'9') || c == U'.' || c == U'_' || c == U'%' || c == U'+' || c == U'-';
    };
    for (size_t at = 0; at < s.size(); ++at) {
        if (s[at] != U'@' && s[at] != U'＠') continue;
        size_t b = at;
        while (b > 0 && local(s[b - 1])) --b;
        if (b == at) continue;
        size_t e = at + 1;
        bool dot = false, letter = false;
        while (e < s.size() && (local(s[e]))) {
            if (fold(s[e]) == U'.') dot = true;
            if (fold(s[e]) >= U'a' && fold(s[e]) <= U'z') letter = true;
            ++e;
        }
        if (!dot || !letter) continue;
        for (size_t k = b; k < at; ++k) s[k] = U'*';
    }
}

void mask_names(std::vector<uc::u32>& v, std::vector<bool>& done) {
    static const uc::u32 keep = U"様御中殿宛名:：";
    for (size_t i = 0; i < v.size(); ++i) {
        uc::u32& s = v[i];
        size_t last = s.size();
        while (last > 0 && (uc::is_space(s[last - 1]) || s[last - 1] == U'。' || s[last - 1] == U'.')) --last;
        const bool honorific = last > 0 && (s[last - 1] == U'様' || s[last - 1] == U'殿' ||
                                            (last >= 2 && s[last - 2] == U'御' && s[last - 1] == U'中'));
        const size_t at = s.find(U"宛名");
        if (honorific) {
            for (char32_t& c : s)
                if (!uc::is_space(c) && keep.find(c) == uc::u32::npos) c = U'＊';
            done[i] = true;
        } else if (at != uc::u32::npos) {
            bool rest = false;
            for (size_t k = at + 2; k < s.size(); ++k)
                if (!uc::is_space(s[k]) && keep.find(s[k]) == uc::u32::npos) s[k] = U'＊', rest = true;
            done[i] = true;
            if (!rest && i + 1 < v.size()) {
                bool digit = false;
                for (char32_t c : v[i + 1]) digit = digit || is_digit(c);
                if (!digit) {
                    for (char32_t& c : v[i + 1])
                        if (!uc::is_space(c)) c = U'＊';
                    done[i + 1] = true;
                }
            }
        }
    }
}

}  // namespace

std::vector<std::string> mask_lines(const std::vector<std::string>& lines) {
    std::vector<uc::u32> v(lines.size());
    std::vector<bool> ok(lines.size()), done(lines.size());
    for (size_t i = 0; i < lines.size(); ++i) ok[i] = uc::utf8_to_u32(lines[i], v[i]);
    mask_names(v, done);
    // a card split over two lines
    for (size_t i = 0; i + 1 < v.size(); ++i) {
        if (!ok[i] || !ok[i + 1]) continue;
        const int a = lone_group(v[i]), b = lone_group(v[i + 1]);
        if (a >= 4 && b >= 4 && a + b >= 12 && a + b <= 19) star(v[i], 0, v[i].size()), star(v[i + 1], 0, v[i + 1].size());
    }
    for (size_t i = 0; i < v.size(); ++i) {
        if (!ok[i] || done[i]) continue;
        uc::u32& s = v[i];
        const size_t kw = keyword_end(s);
        // (0d)dddd-dddd
        for (size_t p = s.find(U'('); p != uc::u32::npos; p = s.find(U'(', p + 1)) {
            size_t q = p + 1;
            while (q < s.size() && is_digit(s[q])) ++q;
            if (q - p - 1 >= 2 && q - p - 1 <= 5 && (s[p + 1] == U'0' || s[p + 1] == U'０') && q < s.size() && s[q] == U')' && q + 1 < s.size() &&
                is_digit(s[q + 1])) {
                auto gs = groups_of(s.substr(q + 1));
                if (!gs.empty() && gs[0].b == 0 && gs[0].sizes.size() == 2 && gs[0].sizes[1] >= 3) star(s, p, q + 1 + gs[0].e);
            }
        }
        mask_emails(s);
        const auto gs = groups_of(s);
        // a phone written with spaces (round 5): 0d(1-4 more) then 1-4 then 3-4 digits, one space between ("080 1234
        // 5678", "03 1234 5678"); the last two blocks may have merged as fours
        for (size_t k = 0; k + 1 < gs.size(); ++k) {
            const Grp& a = gs[k];
            if (a.sizes.size() != 1 || a.marks || a.digits < 2 || a.digits > 5 || !(s[a.b] == U'0' || s[a.b] == U'０')) continue;
            if (amount_like(s, a)) continue;
            auto spaced = [&](const Grp& x, const Grp& y) { return y.b == x.e + 1 && is_blank(s[x.e]); };
            const Grp& b = gs[k + 1];
            if (!spaced(a, b) || b.marks) continue;
            size_t end = 0;
            if (b.sizes.size() == 2 && is_blank(b.seps[0]) && b.sizes[0] >= 1 && b.sizes[0] <= 4 && b.sizes[1] >= 3 && b.sizes[1] <= 4)
                end = b.e;
            else if (b.sizes.size() == 1 && b.digits >= 1 && b.digits <= 4 && k + 2 < gs.size()) {
                const Grp& c = gs[k + 2];
                if (spaced(b, c) && c.sizes.size() == 1 && !c.marks && c.digits >= 3 && c.digits <= 4) end = c.e;
            }
            if (end) star(s, a.b, end);
        }
        bool card_before = false;  // a masked card-like group (12+ digits or marks) earlier on the line
        for (const Grp& g : gs) {
            if (registration(s, g) || is_date(s, g)) continue;
            const bool amount = amount_like(s, g);
            bool mask = false;
            if (g.marks && g.digits >= 3) mask = true;
            else if (!amount && g.digits >= 10) mask = true;
            else if (!amount && phone(s, g)) mask = true;
            else if (!amount && kw != uc::u32::npos && g.b >= kw && g.digits >= 6) mask = true;
            // a 5-9 digit number right after a masked card (approval / slip number printed beside it): masked; 4
            // digits and less stay (a price, a quantity, an expiry)
            else if (!amount && card_before && g.sizes.size() == 1 && g.digits >= 5 && g.digits <= 9) mask = true;
            if (mask) star(s, g.b, g.e);
            if ((mask || g.marks >= 4) && g.digits + g.marks >= 12) card_before = true;  // masked now, or printed masked
        }
    }
    std::vector<std::string> out(lines.size());
    for (size_t i = 0; i < lines.size(); ++i) out[i] = ok[i] ? uc::to_utf8(v[i]) : std::string();
    return out;
}

std::string mask_line(const std::string& text) { return mask_lines({text})[0]; }

std::optional<std::string> receipt_time(const std::vector<std::string>& lines) {
    auto d = [](char32_t c) { return c >= U'0' && c <= U'9'; };
    for (const auto& line : lines) {
        uc::u32 s;
        if (!uc::utf8_to_u32(line, s)) continue;
        s = uc::nfkc(s);
        for (size_t i = 0; i < s.size(); ++i) {
            if (s[i] != U':' || i == 0 || i + 2 >= s.size() || !d(s[i + 1]) || !d(s[i + 2])) continue;
            if (i + 3 < s.size() && d(s[i + 3])) continue;  // "12:345"
            size_t h0 = i;
            while (h0 > 0 && d(s[h0 - 1]) && i - h0 < 3) --h0;
            const size_t nh = i - h0;
            if (nh == 0 || nh > 2 || (h0 > 0 && d(s[h0 - 1]))) continue;  // no hour, or a longer digit run before
            const int h = nh == 1 ? int(s[h0] - U'0') : int(s[h0] - U'0') * 10 + int(s[h0 + 1] - U'0');
            const int m = int(s[i + 1] - U'0') * 10 + int(s[i + 2] - U'0');
            if (h > 23 || m > 59) continue;
            char b[16];
            std::snprintf(b, sizeof b, "%02d:%02d", h, m);
            return std::string(b);
        }
    }
    return std::nullopt;
}

// docs/store-and-periods.md "Duplicates (stage 1)": a receipt number only after a strict keyword, so a phone, card or
// register number is never read as one. After NFKC, per line in order, at each position: a keyword (レシート, 取引,
// 伝票, 会計券), then any of space / tab / 番号 / No / NO / no / . / # / :, then digits with single hyphens between digit
// groups. The number is refused when the next character is / : 年 月 , or a "." followed by a digit (a date, a time,
// an amount); the search then goes on from the next position.
std::optional<std::string> receipt_number(const std::vector<std::string>& lines) {
    static const std::u32string kw[] = {U"レシート", U"取引", U"伝票", U"会計券"};
    static const std::u32string marks2[] = {U"番号", U"No", U"NO", U"no"};
    auto d = [](char32_t c) { return c >= U'0' && c <= U'9'; };
    for (const auto& line : lines) {
        uc::u32 s;
        if (!uc::utf8_to_u32(line, s)) continue;
        s = uc::nfkc(s);
        const size_t n = s.size();
        for (size_t p = 0; p < n; ++p) {
            for (const auto& k : kw) {
                if (s.compare(p, k.size(), k) != 0) continue;
                size_t i = p + k.size();
                for (bool more = true; more && i < n;) {
                    more = false;
                    if (s[i] == U' ' || s[i] == U'\t' || s[i] == U'.' || s[i] == U'#' || s[i] == U':') {
                        ++i, more = true;
                        continue;
                    }
                    for (const auto& m : marks2)
                        if (s.compare(i, m.size(), m) == 0) {
                            i += m.size(), more = true;
                            break;
                        }
                }
                if (i >= n || !d(s[i])) continue;
                size_t j = i;
                while (j < n && d(s[j])) ++j;
                while (j + 1 < n && s[j] == U'-' && d(s[j + 1])) {
                    ++j;
                    while (j < n && d(s[j])) ++j;
                }
                if (j < n) {
                    const char32_t c = s[j];
                    if (c == U'/' || c == U':' || c == U'年' || c == U'月' || c == U',' || (c == U'.' && j + 1 < n && d(s[j + 1])))
                        continue;
                }
                return uc::to_utf8(s.substr(i, j - i));
            }
        }
    }
    return std::nullopt;
}

}  // namespace chobo::store
