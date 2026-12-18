#include "unicode/ucd.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <stdexcept>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "util/embedded.h"

namespace chobo::uc {
namespace {

constexpr char32_t SBase = 0xAC00, LBase = 0x1100, VBase = 0x1161, TBase = 0x11A7;
constexpr int LCount = 19, VCount = 21, TCount = 28, NCount = VCount * TCount, SCount = LCount * NCount;

struct Tables {
    std::string version;
    std::unordered_map<char32_t, u32> decomp;
    std::unordered_map<char32_t, uint8_t> ccc;
    std::unordered_map<uint64_t, char32_t> comp;
    std::unordered_set<char32_t> first;  // can start a composition pair
    std::unordered_map<char32_t, int> decimal;
    std::unordered_set<char32_t> digit_only;
    std::unordered_set<char32_t> space;
    std::vector<std::pair<char32_t, char32_t>> alpha;
};

char32_t hex(std::string_view s) {
    uint32_t v = 0;
    for (char c : s) {
        v <<= 4;
        if (c >= '0' && c <= '9') v |= uint32_t(c - '0');
        else if (c >= 'A' && c <= 'F') v |= uint32_t(c - 'A' + 10);
        else throw std::runtime_error("ucd: bad hex");
    }
    return char32_t(v);
}

std::vector<std::string_view> split(std::string_view s, char sep) {
    std::vector<std::string_view> out;
    size_t a = 0;
    while (true) {
        size_t b = s.find(sep, a);
        out.push_back(s.substr(a, b == std::string_view::npos ? std::string_view::npos : b - a));
        if (b == std::string_view::npos) break;
        a = b + 1;
    }
    return out;
}

Tables load() {
    Tables t;
    std::string_view data = embedded::ucd_txt();
    size_t pos = 0;
    while (pos < data.size()) {
        size_t e = data.find('\n', pos);
        if (e == std::string_view::npos) e = data.size();
        std::string_view line = data.substr(pos, e - pos);
        pos = e + 1;
        if (line.empty() || line[0] == '#') continue;
        auto f = split(line, ' ');
        switch (line[0]) {
            case 'V': t.version = std::string(f.at(1)); break;
            case 'K': {
                u32 d;
                for (auto p : split(f.at(2), ',')) d.push_back(hex(p));
                t.decomp.emplace(hex(f.at(1)), std::move(d));
                break;
            }
            case 'C': t.ccc.emplace(hex(f.at(1)), uint8_t(std::atoi(std::string(f.at(2)).c_str()))); break;
            case 'P': {
                char32_t a = hex(f.at(1)), b = hex(f.at(2));
                t.comp.emplace((uint64_t(a) << 32) | b, hex(f.at(3)));
                t.first.insert(a);
                break;
            }
            case 'N': t.decimal.emplace(hex(f.at(1)), f.at(2)[0] - '0'); break;
            case 'G': t.digit_only.insert(hex(f.at(1))); break;
            case 'W': t.space.insert(hex(f.at(1))); break;
            case 'A': t.alpha.emplace_back(hex(f.at(1)), hex(f.at(2))); break;
            default: throw std::runtime_error("ucd: bad record");
        }
    }
    return t;
}

const Tables& T() {
    static const Tables t = load();
    return t;
}

int ccc(const Tables& t, char32_t c) {
    if (c < 0x300) return 0;
    auto it = t.ccc.find(c);
    return it == t.ccc.end() ? 0 : it->second;
}

}  // namespace

bool utf8_to_u32(std::string_view in, u32& out) {
    out.clear();
    out.reserve(in.size());
    const auto* s = reinterpret_cast<const unsigned char*>(in.data());
    size_t n = in.size(), i = 0;
    while (i < n) {
        unsigned c = s[i];
        if (c < 0x80) { out.push_back(c); ++i; continue; }
        int len;
        char32_t cp, min;
        if ((c & 0xE0) == 0xC0) { len = 2; cp = c & 0x1F; min = 0x80; }
        else if ((c & 0xF0) == 0xE0) { len = 3; cp = c & 0x0F; min = 0x800; }
        else if ((c & 0xF8) == 0xF0) { len = 4; cp = c & 0x07; min = 0x10000; }
        else return false;
        if (i + size_t(len) > n) return false;
        for (int k = 1; k < len; ++k) {
            if ((s[i + k] & 0xC0) != 0x80) return false;
            cp = (cp << 6) | (s[i + k] & 0x3F);
        }
        if (cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp < 0xE000)) return false;
        out.push_back(cp);
        i += size_t(len);
    }
    return true;
}

std::string to_utf8(u32v s) {
    std::string o;
    o.reserve(s.size());
    for (char32_t c : s) {
        if (c < 0x80) o.push_back(char(c));
        else if (c < 0x800) { o.push_back(char(0xC0 | (c >> 6))); o.push_back(char(0x80 | (c & 0x3F))); }
        else if (c < 0x10000) {
            o.push_back(char(0xE0 | (c >> 12)));
            o.push_back(char(0x80 | ((c >> 6) & 0x3F)));
            o.push_back(char(0x80 | (c & 0x3F)));
        } else {
            o.push_back(char(0xF0 | (c >> 18)));
            o.push_back(char(0x80 | ((c >> 12) & 0x3F)));
            o.push_back(char(0x80 | ((c >> 6) & 0x3F)));
            o.push_back(char(0x80 | (c & 0x3F)));
        }
    }
    return o;
}

namespace {
struct Canon {  // canonical decompositions (one step), for NFC: src/unicode/nfc_canon.inc
    char32_t cp, a, b;
};
constexpr Canon kCanon[] = {
#include "unicode/nfc_canon.inc"
};

void canon_decompose(char32_t c, u32& d) {
    auto it = std::lower_bound(std::begin(kCanon), std::end(kCanon), c, [](const Canon& x, char32_t v) { return x.cp < v; });
    if (it == std::end(kCanon) || it->cp != c) {
        d.push_back(c);
        return;
    }
    canon_decompose(it->a, d);
    if (it->b) canon_decompose(it->b, d);
}

u32 normalize(u32v in, bool compat);
}  // namespace

u32 nfkc(u32v in) { return normalize(in, true); }
u32 nfc(u32v in) { return normalize(in, false); }

namespace {
// Follows CPython's unicodedata nfd_nfkd + nfc_nfkc (Modules/unicodedata.c) step by step.
u32 normalize(u32v in, bool compat) {
    const Tables& t = T();
    bool ascii = std::all_of(in.begin(), in.end(), [](char32_t c) { return c < 0x80; });
    if (ascii) return u32(in);
    // decompose (compatibility for NFKC, canonical for NFC)
    u32 d;
    d.reserve(in.size() * 2);
    for (char32_t c : in) {
        if (c >= SBase && c < SBase + SCount) {
            int si = int(c - SBase);
            d.push_back(LBase + si / NCount);
            d.push_back(VBase + (si % NCount) / TCount);
            if (si % TCount) d.push_back(TBase + si % TCount);
            continue;
        }
        if (!compat) {
            canon_decompose(c, d);
            continue;
        }
        auto it = t.decomp.find(c);
        if (it == t.decomp.end()) d.push_back(c);
        else d += it->second;
    }
    // canonical ordering
    if (!d.empty()) {
        int prev = ccc(t, d[0]);
        for (size_t i = 1; i < d.size(); ++i) {
            int cur = ccc(t, d[i]);
            if (prev == 0 || cur == 0 || prev <= cur) { prev = cur; continue; }
            long o = long(i) - 1;
            while (true) {
                std::swap(d[size_t(o)], d[size_t(o) + 1]);
                --o;
                if (o < 0) break;
                prev = ccc(t, d[size_t(o)]);
                if (prev == 0 || prev <= cur) break;
            }
            prev = ccc(t, d[i]);
        }
    }
    // compose
    u32 out;
    out.reserve(d.size());
    std::vector<size_t> skipped;
    size_t len = d.size(), i = 0;
    while (i < len) {
        if (!skipped.empty() && skipped.front() == i) {
            skipped.erase(skipped.begin());
            ++i;
            continue;
        }
        char32_t code = d[i];
        if (code >= LBase && code < LBase + LCount && i + 1 < len && d[i + 1] >= VBase && d[i + 1] < VBase + VCount) {
            int li = int(code - LBase), vi = int(d[i + 1] - VBase);
            code = SBase + char32_t((li * VCount + vi) * TCount);
            i += 2;
            if (i < len && d[i] > TBase && d[i] < TBase + TCount) {
                code += d[i] - TBase;
                ++i;
            }
            out.push_back(code);
            continue;
        }
        if (!t.first.count(code)) {
            out.push_back(code);
            ++i;
            continue;
        }
        size_t i1 = i + 1;
        int comb = 0;
        out.push_back(code);
        while (i1 < len) {
            char32_t code1 = d[i1];
            int comb1 = ccc(t, code1);
            if (comb) {
                if (comb1 == 0) break;
                if (comb >= comb1) { ++i1; continue; }
            }
            auto it = t.comp.find((uint64_t(out.back()) << 32) | code1);
            if (it == t.comp.end()) {
                if (comb1 == 0) break;
                comb = comb1;
                ++i1;
                continue;
            }
            out.back() = it->second;
            skipped.push_back(i1);
            ++i1;
            if (!t.first.count(out.back())) break;
        }
        ++i;
    }
    return out;
}
}  // namespace

int decimal_value(char32_t c) {
    if (c >= '0' && c <= '9') return int(c - '0');
    if (c < 0x80) return -1;
    auto& m = T().decimal;
    auto it = m.find(c);
    return it == m.end() ? -1 : it->second;
}

bool is_decimal(char32_t c) { return decimal_value(c) >= 0; }

bool is_digit(char32_t c) { return is_decimal(c) || (c >= 0x80 && T().digit_only.count(c)); }

bool is_space(char32_t c) {
    if (c < 0x80) return c == ' ' || (c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x1F);
    return T().space.count(c) != 0;
}

bool is_alpha(char32_t c) {
    if (c < 0x80) return (c | 0x20) >= 'a' && (c | 0x20) <= 'z';
    const auto& a = T().alpha;
    auto it = std::upper_bound(a.begin(), a.end(), c,
                               [](char32_t v, const std::pair<char32_t, char32_t>& r) { return v < r.first; });
    if (it == a.begin()) return false;
    --it;
    return c <= it->second;
}

u32 strip(u32v s) {
    size_t a = 0, b = s.size();
    while (a < b && is_space(s[a])) ++a;
    while (b > a && is_space(s[b - 1])) --b;
    return u32(s.substr(a, b - a));
}

std::string unicode_version() { return T().version; }

}  // namespace chobo::uc
