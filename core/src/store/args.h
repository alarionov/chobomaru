// Small argument readers shared by the store's JSON entry points (throw StoreError(invalid_input)).
#pragma once

#include <cstdint>
#include <string>

#include "dates/civil.h"
#include "store/db.h"
#include "util/pyjson.h"

namespace chobo::store::args {

inline const std::string& req_str(const J& o, const char* k) {
    auto it = o.find(k);
    if (it == o.end() || !it->is_string()) invalid(std::string("'") + k + "' must be a string");
    return it->get_ref<const std::string&>();
}
inline std::string opt_str(const J& o, const char* k, const std::string& def = "") {
    auto it = o.find(k);
    if (it == o.end() || it->is_null()) return def;
    if (!it->is_string()) invalid(std::string("'") + k + "' must be a string");
    return it->get<std::string>();
}
inline const J& opt_arr(const J& o, const char* k) {
    static const J empty = J::array();
    auto it = o.find(k);
    if (it == o.end() || it->is_null()) return empty;
    if (!it->is_array()) invalid(std::string("'") + k + "' must be an array");
    return *it;
}
inline int64_t req_int(const J& o, const char* k) {
    auto it = o.find(k);
    if (it == o.end() || !it->is_number_integer()) invalid(std::string("'") + k + "' must be an integer");
    if (it->is_number_unsigned() && it->get<uint64_t>() > uint64_t(INT64_MAX)) invalid(std::string("'") + k + "' is too large");
    return it->get<int64_t>();
}

inline civil::Date date_of(const std::string& s, const char* what) {
    try {
        return civil::from_iso(J(s));
    } catch (const PyError&) {
        invalid(std::string(what) + ": not a date YYYY-MM-DD: " + s);
    }
}
inline std::string month_of(const std::string& iso) { return iso.substr(0, 7); }
inline void check_month(const std::string& m, const char* what) {
    if (m.size() != 7) invalid(std::string(what) + ": not a month YYYY-MM: " + m);
    date_of(m + "-01", what);
}

// a category id: lower-case ASCII letters, digits and '_' (contract §1)
inline bool valid_category_id(const std::string& id) {
    if (id.empty()) return false;
    for (char c : id)
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_')) return false;
    return true;
}
}  // namespace chobo::store::args
