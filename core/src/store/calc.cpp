#include "store/calc.h"

#include <string>
#include <vector>

#include "dates/civil.h"
#include "store/args.h"
#include "store/db.h"
#include "unicode/ucd.h"
#include "util/pyhelp.h"

namespace chobo::store {

using namespace args;

namespace {
using i128 = __int128;
const i128 kLimit = [] {
    i128 v = 1;
    for (int i = 0; i < 30; ++i) v *= 10;
    return v;
}();

struct CalcError {
    std::string code, message;
};

i128 iabs(i128 v) { return v < 0 ? -v : v; }
i128 gcd(i128 a, i128 b) {
    a = iabs(a), b = iabs(b);
    while (b) {
        i128 t = a % b;
        a = b, b = t;
    }
    return a;
}

struct Q {  // exact rational, d > 0, reduced, |n|, d <= 10^30
    i128 n = 0, d = 1;
};
Q make(i128 n, i128 d) {
    if (d == 0) throw CalcError{"division_by_zero", "division by zero"};
    if (d < 0) n = -n, d = -d;
    i128 g = gcd(n, d);
    if (g > 1) n /= g, d /= g;
    if (iabs(n) > kLimit || d > kLimit) throw CalcError{"overflow", "a number is too large"};
    return {n, d};
}
i128 mul(i128 a, i128 b) {
    i128 r;
    if (__builtin_mul_overflow(a, b, &r)) throw CalcError{"overflow", "a number is too large"};
    return r;
}
i128 add(i128 a, i128 b) {
    i128 r;
    if (__builtin_add_overflow(a, b, &r)) throw CalcError{"overflow", "a number is too large"};
    return r;
}
Q operator+(Q a, Q b) { return make(add(mul(a.n, b.d), mul(b.n, a.d)), mul(a.d, b.d)); }
Q operator-(Q a) { return {-a.n, a.d}; }
Q operator-(Q a, Q b) { return a + (-b); }
Q operator*(Q a, Q b) {
    i128 g1 = gcd(a.n, b.d), g2 = gcd(b.n, a.d);
    if (g1 == 0) g1 = 1;
    if (g2 == 0) g2 = 1;
    return make(mul(a.n / g1, b.n / g2), mul(a.d / g2, b.d / g1));
}
Q operator/(Q a, Q b) {
    if (b.n == 0) throw CalcError{"division_by_zero", "division by zero"};
    return a * Q{b.d * (b.n < 0 ? -1 : 1), iabs(b.n)};
}
bool lt(Q a, Q b) { return mul(a.n, b.d) < mul(b.n, a.d); }
i128 floor_div(i128 n, i128 d) { return n >= 0 ? n / d : -((-n + d - 1) / d); }
Q qfloor(Q a) { return {floor_div(a.n, a.d), 1}; }
Q qceil(Q a) { return {-floor_div(-a.n, a.d), 1}; }
i128 pow10(int k) {
    i128 v = 1;
    while (k-- > 0) v *= 10;
    return v;
}
Q qround(Q a, int digits) {  // half-up: away from zero at exactly .5
    const i128 s = pow10(digits);
    Q x = a * Q{s, 1};
    i128 m = (iabs(x.n) * 2 + x.d) / (2 * x.d);
    return make(x.n < 0 ? -m : m, s);
}

struct Parser {
    std::u32string s;
    size_t i = 0;
    int depth = 0, in_args = 0;
    void ws() {
        while (i < s.size() && uc::is_space(s[i])) ++i;
    }
    [[noreturn]] void bad(const std::string& m) { throw CalcError{"syntax", m}; }
    bool eat(char32_t c) {
        ws();
        if (i < s.size() && s[i] == c) return ++i, true;
        return false;
    }
    Q number() {
        ws();
        i128 n = 0, d = 1;
        size_t start = i, digits = 0;
        bool dot = false;
        while (i < s.size() && ((s[i] >= U'0' && s[i] <= U'9') || (s[i] == U'.' && !dot))) {
            if (s[i] == U'.') dot = true;
            else {
                if (++digits > 24) throw CalcError{"overflow", "a number is too long"};
                n = n * 10 + (s[i] - U'0');
                if (dot) d *= 10;
            }
            ++i;
        }
        if (digits == 0) {
            i = start;
            bad("a number was expected at position " + std::to_string(start + 1));
        }
        // a thousands separator: at the top level any comma after a number; in a list "1,200" (no space, three
        // digits) is ambiguous, so it is refused too
        if (i < s.size() && s[i] == U',') {
            size_t k = i + 1;
            while (k < s.size() && s[k] >= U'0' && s[k] <= U'9') ++k;
            if (in_args == 0 || (k - i - 1 == 3 && (k == s.size() || s[k] != U'.')))
                bad("write numbers without thousands separators (1200, not 1,200)");
        }
        return make(n, d);
    }
    Q expr() {
        if (++depth > 30) bad("the expression is nested too deeply");
        Q v = term();
        for (;;) {
            if (eat(U'+')) v = v + term();
            else if (eat(U'-')) v = v - term();
            else break;
        }
        --depth;
        return v;
    }
    Q term() {
        Q v = unary();
        for (;;) {
            if (eat(U'*') || eat(U'×')) v = v * unary();
            else if (eat(U'/') || eat(U'÷')) v = v / unary();
            else break;
        }
        return v;
    }
    Q unary() {
        if (eat(U'-')) return -unary();
        if (eat(U'+')) return unary();
        Q v = primary();
        while (eat(U'%')) v = v / Q{100, 1};  // postfix percent: 20% = 0.2
        return v;
    }
    std::vector<Q> args() {
        std::vector<Q> out;
        if (!eat(U'(')) bad("'(' expected after a function name");
        ++in_args;
        struct Dec {
            int& n;
            ~Dec() { --n; }
        } dec{in_args};
        if (eat(U')')) return out;
        for (;;) {
            out.push_back(expr());
            if (out.size() > 50) bad("at most 50 values in a list");
            if (eat(U')')) return out;
            if (!eat(U',')) bad("',' or ')' expected at position " + std::to_string(i + 1));
        }
    }
    Q primary() {
        ws();
        if (eat(U'(')) {
            Q v = expr();
            if (!eat(U')')) bad("')' expected at position " + std::to_string(i + 1));
            return v;
        }
        if (i < s.size() && s[i] >= U'a' && s[i] <= U'z') {
            size_t a = i;
            while (i < s.size() && s[i] >= U'a' && s[i] <= U'z') ++i;
            const std::string f = py::S(s.substr(a, i - a));
            std::vector<Q> v = args();
            auto need = [&](size_t lo, size_t hi) {
                if (v.size() < lo || v.size() > hi) bad(f + ": wrong number of values");
            };
            if (f == "round") {
                need(1, 2);
                int digits = 0;
                if (v.size() == 2) {
                    if (v[1].d != 1 || v[1].n < 0 || v[1].n > 6) bad("round: digits must be 0 to 6");
                    digits = int(v[1].n);
                }
                return qround(v[0], digits);
            }
            if (f == "floor") return need(1, 1), qfloor(v[0]);
            if (f == "ceil") return need(1, 1), qceil(v[0]);
            if (f == "min" || f == "max") {
                need(1, 50);
                Q r = v[0];
                for (const Q& x : v)
                    if (f == "min" ? lt(x, r) : lt(r, x)) r = x;
                return r;
            }
            if (f == "sum" || f == "avg") {
                need(1, 50);
                Q r;
                for (const Q& x : v) r = r + x;
                return f == "sum" ? r : r / Q{i128(v.size()), 1};
            }
            bad("unknown function " + f + " (round, floor, ceil, min, max, sum, avg)");
        }
        return number();
    }
};

std::string i128_text(i128 v) {
    if (v == 0) return "0";
    bool neg = v < 0;
    v = iabs(v);
    std::string t;
    while (v) t.insert(t.begin(), char('0' + int(v % 10))), v /= 10;
    return neg ? "-" + t : t;
}
std::string grouped(const std::string& digits) {
    std::string out;
    for (size_t k = 0; k < digits.size(); ++k) {
        if (k && (digits.size() - k) % 3 == 0) out.push_back(',');
        out.push_back(digits[k]);
    }
    return out;
}
// the value as decimal text: exact when it has at most 6 decimals, else rounded half-up to 6
std::pair<std::string, bool> decimal_text(Q v) {
    bool exact = true;
    int k = 0;
    while (k <= 6 && pow10(k) % v.d != 0) ++k;
    if (k > 6) exact = false, k = 6, v = qround(v, 6);
    const i128 s = pow10(k);
    const i128 scaled = v.n * (s / v.d);
    const bool neg = scaled < 0;
    const std::string t = i128_text(iabs(scaled));
    std::string ip = t.size() > size_t(k) ? t.substr(0, t.size() - k) : "0";
    std::string fp = k ? std::string(size_t(k) > t.size() ? size_t(k) - t.size() : 0, '0') + t.substr(t.size() > size_t(k) ? t.size() - k : 0) : "";
    while (!fp.empty() && fp.back() == '0') fp.pop_back();
    return {(neg ? "-" : "") + ip + (fp.empty() ? "" : "." + fp), exact};
}
OJ error_doc(const std::string& code, const std::string& message) { return OJ{{"error", OJ{{"code", code}, {"message", message}}}}; }

i128 days_between(const std::string& a, const std::string& b) {  // inclusive day count
    return i128(date_of(b, "to").ordinal() - date_of(a, "from").ordinal() + 1);
}
}  // namespace

OJ calculate(const J& in) {
    if (!in.contains("expression") || !in["expression"].is_string()) invalid("calculate: 'expression' must be a string");
    const std::u32string e = uc::nfkc(py::Ustr(in["expression"]));
    if (e.size() > 200) return error_doc("too_long", "the expression is longer than 200 characters");
    try {
        Parser p{e};
        Q v = p.expr();
        p.ws();
        if (p.i != e.size()) p.bad("unexpected text at position " + std::to_string(p.i + 1));
        auto [text, exact] = decimal_text(v);
        const bool neg = !text.empty() && text[0] == '-';
        const std::string body = neg ? text.substr(1) : text;
        const size_t dot = body.find('.');
        const std::string formatted =
            (neg ? "-" : "") + grouped(body.substr(0, dot)) + (dot == std::string::npos ? "" : body.substr(dot));
        OJ value;
        if (dot == std::string::npos && body.size() <= 18) value = std::stoll(text);
        else if (body.size() <= 16) value = float_token(text);
        else value = text;  // too long for a JSON number that round-trips: the text
        return OJ{{"value", value}, {"formatted", formatted}, {"exact", exact}};
    } catch (const CalcError& err) {
        return error_doc(err.code, err.message);
    }
}

OJ summary_derive(const J& in) {
    if (!in.contains("result") || !in["result"].is_object()) invalid("summary_derive: 'result' must be the summary object");
    const J& r = in["result"];
    OJ out = OJ::parse(r.dump());
    const std::string from = req_str(r, "from"), to = req_str(r, "to");
    const civil::Date f = date_of(from, "from"), t = date_of(to, "to");
    if (t < f) invalid("summary_derive: to is before from");
    // the whole period: given, else the calendar month or year that 'from' starts (as_of clips 'to')
    std::string end = in.contains("period_end") && in["period_end"].is_string() ? in["period_end"].get<std::string>() : std::string();
    if (end.empty()) {
        // period_kind "year" (or a window from Jan 1 that leaves its month): the calendar year; "month" (or a
        // window inside one month from its 1st): the calendar month; otherwise the window itself
        const std::string kind = in.contains("period_kind") && in["period_kind"].is_string() ? in["period_kind"].get<std::string>() : "";
        char b[11];
        if (kind == "year" || (kind.empty() && f.d == 1 && f.m == 1 && (t.y != f.y || t.m != f.m))) {
            std::snprintf(b, sizeof b, "%04d-12-31", f.y);
            end = b;
        } else if (kind == "month" || (kind.empty() && f.d == 1 && t.y == f.y && t.m == f.m)) {
            std::snprintf(b, sizeof b, "%04d-%02d-%02d", f.y, f.m, civil::days_in_month(f.y, f.m));
            end = b;
        } else {
            end = to;
        }
    }
    if (date_of(end, "period_end") < t) invalid("summary_derive: period_end is before to");
    const int64_t days_in = int64_t(days_between(from, end)), elapsed = int64_t(days_between(from, to));
    const int64_t total = r.contains("total_yen") ? req_int(r, "total_yen") : 0;
    auto half_up_div = [](int64_t n, int64_t d) {  // n / d, half-up (away from zero)
        int64_t m = (std::llabs(n) * 2 + d) / (2 * d);
        return n < 0 ? -m : m;
    };
    out["days_in_period"] = days_in;
    out["days_elapsed"] = elapsed;
    out["days_left"] = days_in - elapsed;
    out["per_day_average_yen"] = half_up_div(total, elapsed);  // spent so far / days elapsed
    if (r.contains("budget_yen") && r["budget_yen"].is_number_integer()) {
        const int64_t budget = r["budget_yen"].get<int64_t>(), left = budget - total;
        out["budget_left_yen"] = left;
        out["budget_used_pct"] = budget > 0 ? OJ(decimal_text(qround(make(i128(total) * 100, budget), 1)).first + "%") : OJ(nullptr);
        // what may still be spent per remaining day: rounded down (never more than the budget allows)
        out["budget_left_per_day_yen"] = days_in - elapsed > 0 && left > 0 ? OJ(left / (days_in - elapsed)) : OJ(0);
    }
    if (r.contains("by_category_yen") && r["by_category_yen"].is_object() && total > 0) {
        OJ share = OJ::object();
        for (const auto& kv : r["by_category_yen"].items())
            if (kv.value().is_number_integer())
                share[kv.key()] = decimal_text(qround(make(i128(kv.value().get<int64_t>()) * 100, total), 1)).first + "%";
        out["share_pct_by_category"] = share;
    }
    if (in.contains("previous_total_yen") && in["previous_total_yen"].is_number_integer()) {
        const int64_t prev = in["previous_total_yen"].get<int64_t>();
        out["previous_total_yen"] = prev;
        out["difference_yen"] = total - prev;
        out["difference_pct"] = prev > 0 ? OJ(decimal_text(qround(make(i128(total - prev) * 100, prev), 1)).first + "%") : OJ(nullptr);
    }
    return out;
}

}  // namespace chobo::store
