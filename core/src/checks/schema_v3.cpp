#include "checks/schema_v3.h"

#include <algorithm>
#include <cstdint>

namespace chobo::checks {

namespace {

using Errs = std::vector<std::string>;

size_t code_points(const std::string& s) {  // len(str): input is valid UTF-8 (nlohmann checked it)
    size_t n = 0;
    for (unsigned char c : s) n += (c & 0xC0) != 0x80;
    return n;
}

bool is_int(const J& v) { return v.is_number_integer(); }  // bool is not an integer (floats are refused earlier)

bool is_number(const J& v) { return v.is_number(); }

bool int_eq(const J& v, int64_t x) { return is_int(v) && v.get<int64_t>() == x; }

// "type": "string" / ["string", "null"], "minLength", "maxLength"
void string_kw(const J& v, const std::string& path, bool nullable, size_t min_len, size_t max_len, Errs& e) {
    if (!(v.is_string() || (nullable && v.is_null()))) e.push_back(path + ":type");
    if (v.is_string()) {
        size_t n = code_points(v.get_ref<const std::string&>());
        if (n < min_len) e.push_back(path + ":minLength");
        if (n > max_len) e.push_back(path + ":maxLength");
    }
}

// "type": "integer" / ["integer", "null"], "minimum"
void int_kw(const J& v, const std::string& path, bool nullable, int64_t minimum, Errs& e) {
    if (!(is_int(v) || (nullable && v.is_null()))) e.push_back(path + ":type");
    if (is_number(v) && v.get<int64_t>() < minimum) e.push_back(path + ":minimum");
}

void object_kw(const J& v, const std::string& path, std::initializer_list<const char*> props,
               std::initializer_list<const char*> required, Errs& e) {
    if (!v.is_object()) return;
    for (const char* r : required)
        if (!v.contains(r)) e.push_back(path + ":required:" + r);
    bool extra = false;
    for (auto it = v.begin(); it != v.end(); ++it)
        if (std::none_of(props.begin(), props.end(), [&](const char* p) { return it.key() == p; })) extra = true;
    if (extra) e.push_back(path + ":additionalProperties");
}

void item(const J& v, const std::string& path, Errs& e) {
    if (!v.is_object()) {
        e.push_back(path + ":type");
        return;
    }
    object_kw(v, path, {"name", "amount", "tax_rate"}, {"name", "amount", "tax_rate"}, e);
    if (auto it = v.find("name"); it != v.end()) string_kw(*it, path + "/name", false, 1, 80, e);
    if (auto it = v.find("amount"); it != v.end()) int_kw(*it, path + "/amount", false, 0, e);
    if (auto it = v.find("tax_rate"); it != v.end()) {
        if (!is_int(*it)) e.push_back(path + "/tax_rate:type");
        if (!(int_eq(*it, 8) || int_eq(*it, 10))) e.push_back(path + "/tax_rate:enum");
    }
}

void adjustment(const J& v, const std::string& path, Errs& e) {
    if (!v.is_object()) {
        e.push_back(path + ":type");
        return;
    }
    object_kw(v, path, {"label", "amount", "tax_rate"}, {"label", "amount", "tax_rate"}, e);
    if (auto it = v.find("label"); it != v.end()) string_kw(*it, path + "/label", false, 1, 40, e);
    if (auto it = v.find("amount"); it != v.end()) int_kw(*it, path + "/amount", false, 1, e);
    if (auto it = v.find("tax_rate"); it != v.end())
        if (!(int_eq(*it, 8) || int_eq(*it, 10) || it->is_null())) e.push_back(path + "/tax_rate:enum");
}

void array_kw(const J& v, const std::string& path, size_t min_items, size_t max_items,
              void (*each)(const J&, const std::string&, Errs&), Errs& e) {
    if (!v.is_array()) {
        e.push_back(path + ":type");
        return;
    }
    if (v.size() < min_items) e.push_back(path + ":minItems");
    if (v.size() > max_items) e.push_back(path + ":maxItems");
    for (size_t i = 0; i < v.size(); ++i) each(v[i], path + "/" + std::to_string(i), e);
}

// "pattern": "^T[0-9]{13}$" with Python re.search semantics ($ also matches before a final "\n")
bool registration_pattern(const std::string& s) {
    size_t n = s.size();
    if (n == 15 && s[14] == '\n') n = 14;
    if (n != 14 || s[0] != 'T') return false;
    for (size_t i = 1; i < 14; ++i)
        if (s[i] < '0' || s[i] > '9') return false;
    return true;
}

}  // namespace

std::vector<std::string> schema_v3_errors(const J& d, bool with_date_text) {
    Errs e;
    if (!d.is_object()) {
        e.push_back(":type");
        return e;
    }
    if (with_date_text)
        object_kw(d, "",
                  {"merchant", "date_text", "registration_number", "items", "adjustments", "subtotal_8", "tax_8",
                   "subtotal_10", "tax_10", "total"},
                  {"merchant", "date_text", "registration_number", "items", "adjustments", "subtotal_8", "tax_8",
                   "subtotal_10", "tax_10", "total"},
                  e);
    else
        object_kw(d, "",
                  {"merchant", "registration_number", "items", "adjustments", "subtotal_8", "tax_8", "subtotal_10",
                   "tax_10", "total"},
                  {"merchant", "registration_number", "items", "adjustments", "subtotal_8", "tax_8", "subtotal_10",
                   "tax_10", "total"},
                  e);
    if (auto it = d.find("merchant"); it != d.end()) string_kw(*it, "/merchant", false, 1, 80, e);
    if (with_date_text)
        if (auto it = d.find("date_text"); it != d.end()) string_kw(*it, "/date_text", true, 1, 40, e);
    if (auto it = d.find("registration_number"); it != d.end()) {
        if (!(it->is_string() || it->is_null())) e.push_back("/registration_number:type");
        if (it->is_string() && !registration_pattern(it->get_ref<const std::string&>()))
            e.push_back("/registration_number:pattern");
    }
    if (auto it = d.find("items"); it != d.end()) array_kw(*it, "/items", 1, 80, item, e);
    if (auto it = d.find("adjustments"); it != d.end()) array_kw(*it, "/adjustments", 0, 20, adjustment, e);
    for (const char* k : {"subtotal_8", "subtotal_10", "total"})
        if (auto it = d.find(k); it != d.end()) int_kw(*it, std::string("/") + k, false, 0, e);
    for (const char* k : {"tax_8", "tax_10"})
        if (auto it = d.find(k); it != d.end()) int_kw(*it, std::string("/") + k, true, 0, e);
    std::sort(e.begin(), e.end());
    return e;
}

}  // namespace chobo::checks
