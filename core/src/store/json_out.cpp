#include "store/json_out.h"

#include <charconv>
#include <cstdio>
#include <cstdlib>
#if defined(__APPLE__)
#include <xlocale.h>
#endif

#include "util/pyjson.h"

namespace chobo::store {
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

void dump(const OJ& v, std::string& o) {
    switch (v.type()) {
        case OJ::value_t::null: o += "null"; break;
        case OJ::value_t::boolean: o += v.get<bool>() ? "true" : "false"; break;
        case OJ::value_t::number_integer: o += std::to_string(v.get<int64_t>()); break;
        case OJ::value_t::number_unsigned: o += std::to_string(v.get<uint64_t>()); break;
        case OJ::value_t::number_float: o += py_float_repr(v.get<double>()); break;
        case OJ::value_t::string: dump_string(v.get_ref<const std::string&>(), o); break;
        case OJ::value_t::array: {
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
        case OJ::value_t::object: {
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

std::string py_dumps(const OJ& v) {
    std::string o;
    dump(v, o);
    return o;
}

OJ float_token(const std::string& decimal_text) {
    double d = 0;
#if defined(__ANDROID__)
    // NDK r28 libc++ has no floating-point std::from_chars. Bionic's strtod is correctly rounded and
    // locale-independent (bionic's locales never change the decimal point), so the value is the same.
    d = std::strtod(decimal_text.c_str(), nullptr);
#elif defined(__APPLE__)
    // Apple's libc++ has floating-point std::from_chars only from iOS 26 / macOS 26 (the iOS build targets
    // 16.3). Darwin's strtod_l is correctly rounded (gdtoa), and LC_C_LOCALE pins the decimal point.
    d = strtod_l(decimal_text.c_str(), nullptr, LC_C_LOCALE);
#else
    std::from_chars(decimal_text.data(), decimal_text.data() + decimal_text.size(), d);  // locale-independent
#endif
    return OJ(d);
}

}  // namespace chobo::store
