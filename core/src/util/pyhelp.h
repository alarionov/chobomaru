// Small Python-like helpers shared by the ported modules (strings as UTF-32 like Python str,
// dict access raising the reference's exception types).
#pragma once

#include <cstdint>
#include <string>
#include <string_view>

#include "unicode/ucd.h"
#include "util/pyjson.h"

namespace chobo::py {

inline uc::u32 U(std::string_view s) {
    uc::u32 o;
    if (!uc::utf8_to_u32(s, o)) throw PyError("UnicodeError", "ill-formed UTF-8");
    return o;
}
inline uc::u32 Ustr(const J& v) {
    if (!v.is_string()) throw PyError("TypeError", "expected str");
    return U(v.get_ref<const std::string&>());
}
inline std::string S(uc::u32v s) { return uc::to_utf8(s); }
inline bool contains(uc::u32v hay, uc::u32v needle) { return hay.find(needle) != uc::u32v::npos; }

inline const J& at(const J& obj, const std::string& key) {  // obj[key]
    if (!obj.is_object()) throw PyError("TypeError", "object is not subscriptable by str");
    auto it = obj.find(key);
    if (it == obj.end()) throw PyError("KeyError", key);
    return *it;
}
inline J get(const J& obj, const std::string& key, J dflt = nullptr) {  // dict.get
    if (!obj.is_object()) throw PyError("AttributeError", "object has no attribute 'get'");
    auto it = obj.find(key);
    return it == obj.end() ? dflt : *it;
}
inline const J& list(const J& v) {
    if (!v.is_array()) throw PyError("TypeError", "expected a list");
    return v;
}

// Money and counts: integers only (bool, float, str -> TypeError), |x| <= 10^15 (else LimitError).
constexpr int64_t kMoneyLimit = 1'000'000'000'000'000;
struct LimitError : std::runtime_error {
    explicit LimitError(const std::string& m) : std::runtime_error(m) {}
};
inline int64_t money(const J& v) {
    if (v.is_number_integer() && !v.is_number_unsigned()) {
        int64_t x = v.get<int64_t>();
        if (x > kMoneyLimit || x < -kMoneyLimit) throw LimitError("integer beyond 10^15");
        return x;
    }
    if (v.is_number_unsigned()) {
        uint64_t x = v.get<uint64_t>();
        if (x > uint64_t(kMoneyLimit)) throw LimitError("integer beyond 10^15");
        return int64_t(x);
    }
    if (v.is_number_float()) throw LimitError("float values are not supported");
    throw PyError("TypeError", "expected an integer");
}
// Recursive policy check of an input document: no float anywhere, no integer beyond 10^15.
inline void check_numbers(const J& v) {
    switch (v.type()) {
        case J::value_t::number_float: throw LimitError("float values are not supported");
        case J::value_t::number_integer:
        case J::value_t::number_unsigned: (void)money(v); return;
        case J::value_t::array:
        case J::value_t::object:
            for (const auto& x : v) check_numbers(x);
            return;
        default: return;
    }
}

}  // namespace chobo::py
