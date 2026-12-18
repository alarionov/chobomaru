#include "checks/registration.h"

#include <set>

#include "util/pyhelp.h"

namespace chobo::checks {
namespace {

using uc::u32;

const u32 kSeparators = U"-‐‑‒–—―−ー.・";
const u32 kMisreadT = U"T17〒ア";  // the T itself (after a keyword it may follow a letter), or misread
const u32 kKeywords[] = {U"登録番号", U"登録No.", U"登録No", U"登録NO.", U"登録NO", U"インボイス番号",
                         U"適格請求書発行事業者登録番号"};

bool digit(char32_t c) { return c >= U'0' && c <= U'9'; }
bool ascii_alnum(char32_t c) { return digit(c) || (c >= U'A' && c <= U'Z') || (c >= U'a' && c <= U'z'); }

u32 norm(const std::string& line) {  // NFKC, all whitespace (str.isspace) removed
    u32 out;
    for (char32_t c : uc::nfkc(py::U(line)))
        if (!uc::is_space(c)) out.push_back(c);
    return out;
}

// 13 digits from s[p] (single separators between them if allowed), not followed by a digit; "" if none
std::string digits_at(const u32& s, size_t p, bool separators) {
    std::string out;
    size_t i = p;
    while (out.size() < 13) {
        if (!out.empty() && separators && i < s.size() && kSeparators.find(s[i]) != u32::npos) ++i;
        if (i >= s.size() || !digit(s[i])) return "";
        out.push_back(char(s[i]));
        ++i;
    }
    if (i < s.size() && digit(s[i])) return "";
    return out;
}

}  // namespace

bool registration_check_digit_ok(const std::string& d13) {
    if (d13.size() != 13) return false;
    for (char c : d13)
        if (c < '0' || c > '9') return false;
    int s = 0, n = 1;
    for (size_t k = 12; k >= 1; --k, ++n) s += (d13[k] - '0') * (n % 2 == 0 ? 2 : 1);
    return d13[0] - '0' == 9 - s % 9;
}

J registration_candidates(const std::vector<std::string>& lines) {
    J out = J::array();
    std::set<std::string> seen;
    auto add = [&](const std::string& d13, size_t i, const char* anchor) {
        std::string n = "T" + d13;
        if (!seen.insert(n).second) return;
        out.push_back({{"number", n}, {"line", int64_t(i)}, {"anchor", anchor},
                       {"check_digit", registration_check_digit_ok(d13)}});
    };
    for (size_t i = 0; i < lines.size(); ++i) {
        u32 s = norm(lines[i]);
        for (size_t p = 0; p < s.size(); ++p) {
            if (s[p] == U'T' && (p == 0 || !ascii_alnum(s[p - 1]))) {
                std::string d = digits_at(s, p + 1, true);
                if (!d.empty()) add(d, i, "T");
            }
            for (const u32& k : kKeywords) {
                if (s.compare(p, k.size(), k) != 0) continue;
                size_t q = p + k.size();
                if (q < s.size() && s[q] == U':') ++q;
                std::string d;
                if (q < s.size() && kMisreadT.find(s[q]) != u32::npos) d = digits_at(s, q + 1, false);
                if (d.empty()) d = digits_at(s, q, false);
                if (!d.empty()) {
                    add(d, i, s[q] == U'T' ? "T" : "keyword");
                    break;
                }
            }
        }
    }
    return out;
}

J registration_fallback(const std::vector<std::string>& lines) {
    J cands = registration_candidates(lines);
    const J* one = nullptr;
    int ok = 0;
    for (const auto& c : cands)
        if (c.at("check_digit").get<bool>() && ok++ == 0) one = &c;
    if (ok != 1) one = nullptr;
    return {{"number", one ? one->at("number") : J(nullptr)}, {"line", one ? one->at("line") : J(nullptr)},
            {"candidates", cands}};
}

}  // namespace chobo::checks
