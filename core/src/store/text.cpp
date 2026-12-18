#include "store/text.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>

#include "store/db.h"
#include "unicode/ucd.h"
#include "util/sha256.h"

namespace chobo::store {
namespace {

struct Fold {
    char32_t cp;
    char32_t to[3];
};
constexpr Fold kFold[] = {
#include "store/casefold_table.inc"
};

std::u32string to32(std::string_view s) {
    std::u32string u;
    if (!uc::utf8_to_u32(s, u)) throw StoreError(2, "invalid_input", "text is not valid UTF-8");
    return u;
}

std::u32string nfkc_nospace(std::string_view s) {
    std::u32string n = uc::nfkc(to32(s));
    n.erase(std::remove_if(n.begin(), n.end(), [](char32_t c) { return uc::is_space(c); }), n.end());
    return n;
}

}  // namespace

std::string sha256_hex(std::string_view bytes) { return util::sha256_hex(bytes); }

std::u32string casefold(std::u32string_view s) {
    std::u32string o;
    o.reserve(s.size());
    for (char32_t c : s) {
        auto it = std::lower_bound(std::begin(kFold), std::end(kFold), c, [](const Fold& f, char32_t x) { return f.cp < x; });
        if (it != std::end(kFold) && it->cp == c) {
            for (char32_t t : it->to)
                if (t) o.push_back(t);
        } else o.push_back(c);
    }
    return o;
}

std::string store_key(std::string_view store) { return uc::to_utf8(casefold(nfkc_nospace(store))); }

std::string receipt_content_key(const std::vector<std::string>& ocr_lines) {
    std::string t;
    for (size_t i = 0; i < ocr_lines.size(); ++i) {
        if (i) t.push_back('\n');
        t += uc::to_utf8(nfkc_nospace(ocr_lines[i]));
    }
    return sha256_hex(t);
}

}  // namespace chobo::store
