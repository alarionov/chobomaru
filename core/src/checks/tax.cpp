#include "checks/tax.h"

#include "util/pyhelp.h"

namespace chobo::tax {

namespace {

i128 gcd128(i128 a, i128 b) {
    if (a < 0) a = -a;
    if (b < 0) b = -b;
    while (b) {
        i128 t = a % b;
        a = b;
        b = t;
    }
    return a;
}

int64_t fit64(i128 v) {
    if (v > INT64_MAX || v < INT64_MIN) throw py::LimitError("result does not fit in int64");
    return int64_t(v);
}

// Python divmod for den > 0, num >= 0 (checked by the caller): plain truncating division agrees.
}  // namespace

int64_t div_round(i128 num, i128 den, const std::string& mode) {
    if (num < 0 || den <= 0) throw PyError("ValueError", "expected num >= 0 and den > 0");
    i128 q = num / den, r = num % den;
    if (mode == "floor") return fit64(q);
    if (mode == "ceil") return fit64(q + (r ? 1 : 0));
    if (mode == "half_up") return fit64(q + (2 * r >= den ? 1 : 0));
    throw PyError("ValueError", "unknown rounding mode: " + mode);
}

Frac exact_tax(int64_t subtotal, int64_t rate, bool inclusive) {
    i128 num = i128(subtotal) * rate, den = inclusive ? i128(100) + rate : i128(100);
    if (den == 0) throw PyError("ZeroDivisionError", "Fraction(" + std::to_string(int64_t(num)) + ", 0)");
    if (den < 0) {
        num = -num;
        den = -den;
    }
    i128 g = gcd128(num, den);
    if (g > 1) {
        num /= g;
        den /= g;
    }
    return {num, den};
}

int64_t tax_for(int64_t subtotal, int64_t rate, bool inclusive, const std::string& mode) {
    return div_round(i128(subtotal) * rate, inclusive ? i128(100) + rate : i128(100), mode);
}

bool within_one(i128 t, const Frac& e) {
    i128 d = t * e.den - e.num;  // |t - num/den| <= 1  <=>  |t*den - num| <= den
    if (d < 0) d = -d;
    return d <= e.den;
}

J summarize(const J& items, bool inclusive, const std::string& mode) {
    if (!items.is_array()) throw PyError("TypeError", "expected a list");
    const J& its = items;
    J out = J::object();
    i128 total = 0;
    for (int rate : RATES) {
        i128 sub = 0;
        for (const auto& it : its) {
            const J tr = py::at(it, "tax_rate");  // a copy: py::at takes a temporary key
            bool match = (tr.is_number_integer() || tr.is_number_unsigned()) && !tr.is_boolean() && tr.get<int64_t>() == rate;
            if (tr.is_number_float()) throw py::LimitError("float values are not supported");
            if (match) sub += py::money(py::at(it, "amount"));
        }
        int64_t s = fit64(sub);
        int64_t tax = tax_for(s, rate, inclusive, mode);
        out["subtotal_" + std::to_string(rate)] = s;
        out["tax_" + std::to_string(rate)] = tax;
        total += inclusive ? i128(s) : i128(s) + tax;
    }
    out["total"] = fit64(total);
    return out;
}

namespace {

J arg(const J& in, const char* key, J dflt = nullptr) {
    auto it = in.find(key);
    return it == in.end() ? dflt : *it;
}

std::string mode_arg(const J& in) {  // a non-string mode matches no mode: ValueError when it is used
    J m = arg(in, "mode", "floor");
    return m.is_string() ? m.get<std::string>() : std::string("\x01not-a-mode");
}

}  // namespace

J run_op(const J& in) {
    if (!in.is_object()) throw PyError("TypeError", "input must be an object");
    py::check_numbers(in);
    J opj = arg(in, "op", "");
    std::string op = opj.is_string() ? opj.get<std::string>() : "";
    // arguments converted one by one, in the reference's order (C++ leaves call-argument order unspecified)
    if (op == "div_round") {
        int64_t num = py::money(arg(in, "num")), den = py::money(arg(in, "den"));
        return div_round(num, den, mode_arg(in));
    }
    if (op == "exact_tax") {
        int64_t s = py::money(arg(in, "subtotal")), r = py::money(arg(in, "rate"));
        Frac f = exact_tax(s, r, truthy(arg(in, "inclusive")));
        return J::array({fit64(f.num), fit64(f.den)});
    }
    if (op == "tax_for") {
        int64_t s = py::money(arg(in, "subtotal")), r = py::money(arg(in, "rate"));
        return tax_for(s, r, truthy(arg(in, "inclusive")), mode_arg(in));
    }
    if (op == "summarize") return summarize(arg(in, "items"), truthy(arg(in, "inclusive")), mode_arg(in));
    throw PyError("ValueError", "unknown op: " + op);
}

}  // namespace chobo::tax
