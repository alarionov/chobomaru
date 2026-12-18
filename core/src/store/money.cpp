#include "store/money.h"

#include <cstdlib>
#include <limits>

#include "chobo.h"

namespace chobo::store {
namespace {
i128 pow10(int n) {
    i128 r = 1;
    while (n-- > 0) r *= 10;
    return r;
}
i128 abs128(i128 v) { return v < 0 ? -v : v; }
}  // namespace

int64_t checked(i128 v, const char* what) {
    if (v > std::numeric_limits<int64_t>::max() || v < std::numeric_limits<int64_t>::min())
        throw StoreError(CHOBO_ERR_LIMIT, "limit", std::string(what) + ": amount out of range");
    return int64_t(v);
}

Dec parse_decimal(std::string_view s) {
    Dec d;
    size_t i = 0;
    bool neg = false;
    if (i < s.size() && (s[i] == '-' || s[i] == '+')) neg = s[i++] == '-';
    i128 m = 0;
    bool digits = false, point = false;
    for (; i < s.size(); ++i) {
        char c = s[i];
        if (c >= '0' && c <= '9') {
            m = m * 10 + (c - '0');
            digits = true;
            if (point) ++d.scale;
            if (m > std::numeric_limits<int64_t>::max() || d.scale > 12) invalid("decimal out of range: " + std::string(s));
        } else if (c == '.' && !point) point = true;
        else invalid("not a plain decimal number: " + std::string(s));
    }
    if (!digits) invalid("not a decimal number: " + std::string(s));
    d.mant = int64_t(neg ? -m : m);
    while (d.scale > 0 && d.mant % 10 == 0) d.mant /= 10, --d.scale;  // canonical: no trailing zeros
    return d;
}

Dec json_decimal(const J& v, const char* what) {
    if (v.is_number_integer()) {
        if (v.is_number_unsigned() && v.get<uint64_t>() > uint64_t(std::numeric_limits<int64_t>::max()))
            throw StoreError(CHOBO_ERR_LIMIT, "limit", std::string(what) + ": out of range");
        return Dec{v.get<int64_t>(), 0};
    }
    if (v.is_number_float()) {
        std::string r = py_float_repr(v.get<double>());
        if (r.find_first_of("eEna") != std::string::npos) invalid(std::string(what) + ": unsupported number " + r);
        return parse_decimal(r);
    }
    invalid(std::string(what) + " must be a number");
}

std::string dec_text(Dec d) {
    bool neg = d.mant < 0;
    std::string digits = std::to_string(neg ? 0 - uint64_t(d.mant) : uint64_t(d.mant));
    if (d.scale > 0) {
        if (digits.size() <= size_t(d.scale)) digits.insert(0, size_t(d.scale) + 1 - digits.size(), '0');
        digits.insert(digits.size() - size_t(d.scale), ".");
    }
    return neg ? "-" + digits : digits;
}

std::string dec_float_token(Dec d) {
    std::string t = dec_text(d);
    if (t.find('.') == std::string::npos) t += ".0";
    return t;
}

int64_t div_half_up(i128 num, i128 den) {
    if (den == 0) invalid("division by zero");
    bool neg = (num < 0) != (den < 0);
    i128 a = abs128(num), b = abs128(den);
    i128 q = (2 * a + b) / (2 * b);  // floor(a/b + 1/2)
    return checked(neg ? -q : q, "rounding");
}

int64_t fx_to_jpy(int64_t minor, int digits, Dec rate) {
    return div_half_up(i128(minor) * rate.mant, pow10(digits + rate.scale));
}

int64_t to_minor(Dec amount, int digits, const char* what) {
    if (amount.scale > digits) invalid(std::string(what) + ": more decimals than the currency has");
    return checked(i128(amount.mant) * pow10(digits - amount.scale), what);
}

Dec minor_to_dec(int64_t minor, int digits) {
    Dec d{minor, digits};
    while (d.scale > 0 && d.mant % 10 == 0) d.mant /= 10, --d.scale;
    return d;
}

std::string pct_token(int64_t this_amount, int64_t last_amount) {
    if (last_amount == 0) return "null";
    i128 diff = i128(this_amount) - last_amount;
    int64_t tenths = div_half_up(diff * 1000, abs128(last_amount));
    bool neg = tenths < 0 || (tenths == 0 && diff < 0);
    i128 a = abs128(tenths);
    std::string s = std::to_string(int64_t(a / 10)) + "." + std::to_string(int64_t(a % 10));
    return neg ? "-" + s : s;
}

std::vector<int64_t> split_alloc(int64_t total, const std::vector<int64_t>& weights) {
    i128 w = 0;
    for (int64_t x : weights) {
        if (x < 0) invalid("split weights must be >= 0");
        w += x;
    }
    if (weights.empty() || w == 0) invalid("split needs positive weights");
    std::vector<int64_t> parts;
    i128 sum = 0;
    size_t largest = 0;
    for (size_t i = 0; i < weights.size(); ++i) {
        parts.push_back(div_half_up(i128(total) * weights[i], w));
        sum += parts.back();
        if (parts[i] > parts[largest]) largest = i;
    }
    parts[largest] = checked(parts[largest] + (i128(total) - sum), "split");
    return parts;
}

}  // namespace chobo::store
