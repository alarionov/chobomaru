#include "util/pyjson.h"

#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstdlib>

namespace chobo {
namespace {

void dump_string(const std::string& s, std::string& o) {
    o.push_back('"');
    for (unsigned char c : s) {
        switch (c) {
            case '"': o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            case '\b': o += "\\b"; break;
            case '\f': o += "\\f"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof buf, "\\u%04x", c);
                    o += buf;
                } else o.push_back(char(c));
        }
    }
    o.push_back('"');
}

void dump(const J& v, std::string& o) {
    switch (v.type()) {
        case J::value_t::null: o += "null"; break;
        case J::value_t::boolean: o += v.get<bool>() ? "true" : "false"; break;
        case J::value_t::number_integer: o += std::to_string(v.get<int64_t>()); break;
        case J::value_t::number_unsigned: o += std::to_string(v.get<uint64_t>()); break;
        case J::value_t::number_float: o += py_float_repr(v.get<double>()); break;
        case J::value_t::string: dump_string(v.get_ref<const std::string&>(), o); break;
        case J::value_t::array: {
            o.push_back('[');
            bool first = true;
            for (const auto& x : v) {
                if (!first) o.push_back(',');
                first = false;
                dump(x, o);
            }
            o.push_back(']');
            break;
        }
        case J::value_t::object: {  // std::map: keys in byte order == code point order (Python sort)
            o.push_back('{');
            bool first = true;
            for (auto it = v.begin(); it != v.end(); ++it) {
                if (!first) o.push_back(',');
                first = false;
                dump_string(it.key(), o);
                o.push_back(':');
                dump(it.value(), o);
            }
            o.push_back('}');
            break;
        }
        default: throw PyError("TypeError", "unsupported JSON value");
    }
}

}  // namespace

std::string canonical_dump(const J& v) {
    std::string o;
    dump(v, o);
    return o;
}

// float.__repr__ (repr style 'r'): shortest round-trip digits; fixed notation when the decimal
// exponent is in [-4, 16), else scientific with a sign and at least two exponent digits.
std::string py_float_repr(double d) {
    if (std::isnan(d)) return "NaN";  // json.dumps spelling
    if (std::isinf(d)) return d > 0 ? "Infinity" : "-Infinity";
    char buf[64];
    auto r = std::to_chars(buf, buf + sizeof buf, d, std::chars_format::scientific);
    std::string s(buf, r.ptr);
    bool neg = s[0] == '-';
    if (neg) s.erase(0, 1);
    size_t e = s.find('e');
    std::string mant = s.substr(0, e);
    int exp = std::atoi(s.c_str() + e + 1);
    std::string digits;
    for (char c : mant)
        if (c != '.') digits.push_back(c);
    while (digits.size() > 1 && digits.back() == '0') digits.pop_back();
    int decpt = exp + 1;  // digits d1 d2 ... with the point after decpt digits
    std::string out;
    if (decpt > -4 && decpt <= 16) {
        if (decpt <= 0) out = "0." + std::string(size_t(-decpt), '0') + digits;
        else if (size_t(decpt) >= digits.size()) out = digits + std::string(size_t(decpt) - digits.size(), '0') + ".0";
        else out = digits.substr(0, size_t(decpt)) + "." + digits.substr(size_t(decpt));
    } else {
        out = digits.substr(0, 1);
        if (digits.size() > 1) out += "." + digits.substr(1);
        int x = decpt - 1;
        char eb[16];
        std::snprintf(eb, sizeof eb, "e%c%02d", x < 0 ? '-' : '+', x < 0 ? -x : x);
        out += eb;
    }
    return neg ? "-" + out : out;
}

bool truthy(const J& v) {
    switch (v.type()) {
        case J::value_t::null: return false;
        case J::value_t::boolean: return v.get<bool>();
        case J::value_t::number_integer: return v.get<int64_t>() != 0;
        case J::value_t::number_unsigned: return v.get<uint64_t>() != 0;
        case J::value_t::number_float: return v.get<double>() != 0.0;
        case J::value_t::string: return !v.get_ref<const std::string&>().empty();
        case J::value_t::array: case J::value_t::object: return !v.empty();
        default: return true;
    }
}

}  // namespace chobo
