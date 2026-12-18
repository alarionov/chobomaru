// Proleptic Gregorian dates with Python `datetime.date` semantics (years 1..9999; going out of
// range raises OverflowError for arithmetic and ValueError for construction, as Python does).
#pragma once

#include <cstdio>
#include <optional>
#include <string>

#include "util/pyjson.h"

namespace chobo::civil {

inline bool leap(long y) { return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0; }
inline int days_in_month(long y, long m) {
    static const int d[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    return m == 2 && leap(y) ? 29 : d[m - 1];
}
inline bool valid(long y, long m, long d) {
    return y >= 1 && y <= 9999 && m >= 1 && m <= 12 && d >= 1 && d <= days_in_month(y, m);
}

struct Date {
    int y = 1, m = 1, d = 1;
    // days since 0001-01-01 == 1 (date.toordinal)
    long ordinal() const {
        long yy = y - 1;
        long n = yy * 365 + yy / 4 - yy / 100 + yy / 400;
        for (int k = 1; k < m; ++k) n += days_in_month(y, k);
        return n + d;
    }
    static Date from_ordinal(long n) {  // n in [1, 3652059]
        Date r;
        long lo = 1, hi = 9999;
        while (lo < hi) {  // largest year whose Jan 1 ordinal <= n
            long mid = (lo + hi + 1) / 2;
            long yy = mid - 1;
            if (yy * 365 + yy / 4 - yy / 100 + yy / 400 + 1 <= n) lo = mid;
            else hi = mid - 1;
        }
        r.y = int(lo);
        long yy = lo - 1;
        long rem = n - (yy * 365 + yy / 4 - yy / 100 + yy / 400);
        r.m = 1;
        while (rem > days_in_month(r.y, r.m)) rem -= days_in_month(r.y, r.m++);
        r.d = int(rem);
        return r;
    }
    Date plus_days(long k) const {
        long n = ordinal() + k;
        if (n < 1 || n > 3652059) throw PyError("OverflowError", "date value out of range");
        return from_ordinal(n);
    }
    std::string iso() const {
        char b[40];
        std::snprintf(b, sizeof b, "%04d-%02d-%02d", y, m, d);
        return b;
    }
    friend bool operator==(const Date& a, const Date& b) { return a.y == b.y && a.m == b.m && a.d == b.d; }
    friend bool operator<(const Date& a, const Date& b) { return a.ordinal() < b.ordinal(); }
    friend bool operator<=(const Date& a, const Date& b) { return a.ordinal() <= b.ordinal(); }
    friend bool operator>(const Date& a, const Date& b) { return b < a; }
};

inline std::optional<Date> make(long y, long m, long d) {
    if (!valid(y, m, d)) return std::nullopt;
    return Date{int(y), int(m), int(d)};
}

// date.fromisoformat for the form the reference produces ("YYYY-MM-DD"). Other forms that
// Python 3.12 would also accept (YYYYMMDD, week dates) are rejected with ValueError.
inline Date from_iso(const J& v) {
    if (!v.is_string()) throw PyError("TypeError", "fromisoformat: argument must be str");
    const std::string& s = v.get_ref<const std::string&>();
    auto dig = [&](size_t i) { return s[i] >= '0' && s[i] <= '9'; };
    if (s.size() != 10 || s[4] != '-' || s[7] != '-' || !dig(0) || !dig(1) || !dig(2) || !dig(3) || !dig(5) ||
        !dig(6) || !dig(8) || !dig(9))
        throw PyError("ValueError", "Invalid isoformat string");
    long y = std::stol(s.substr(0, 4)), m = std::stol(s.substr(5, 2)), d = std::stol(s.substr(8, 2));
    auto r = make(y, m, d);
    if (!r) throw PyError("ValueError", "Invalid isoformat string");
    return *r;
}

}  // namespace chobo::civil
