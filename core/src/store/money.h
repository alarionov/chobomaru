// Exact money arithmetic: integers only (int64 amounts, i128 intermediates), half-up rounding
// (away from zero for .5) as docs/household-year-fixture.md section 8 states. No floating point.
#pragma once

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "store/db.h"
#include "util/pyjson.h"

namespace chobo::store {

__extension__ typedef __int128 i128;  // exact intermediates (GCC/Clang)

struct Dec {  // value = mant / 10^scale, scale 0..12
    int64_t mant = 0;
    int scale = 0;
};

Dec parse_decimal(std::string_view s);         // "-12.345" (no exponent); throws invalid
// A JSON number as the decimal the Python reference sees: integers exactly; a float through
// float.__repr__ (Decimal(str(x)) in the reference), i.e. the shortest round-trip decimal.
Dec json_decimal(const J& v, const char* what);
std::string dec_text(Dec d);                   // "148.65", "-4", "0.5"
// the decimal as a JSON number token that json.dumps would write for float(d) (e.g. "4.0")
std::string dec_float_token(Dec d);

int64_t checked(i128 v, const char* what);
// round_half_up(num / den), den != 0, exact
int64_t div_half_up(i128 num, i128 den);
// amount in minor units (10^-digits) of a currency at `rate` JPY per unit -> integer yen, half-up
int64_t fx_to_jpy(int64_t minor, int digits, Dec rate);
// minor units from a decimal amount; throws invalid if it has more decimals than the currency
int64_t to_minor(Dec amount, int digits, const char* what);
Dec minor_to_dec(int64_t minor, int digits);

// yoy percentage: round_half_up((this - last) / |last| * 100, 1 decimal) as a JSON number token,
// "null" when last == 0. A negative change that rounds to zero is "-0.0" (what json.dumps writes
// for the reference's float(Decimal("-0.0"))).
std::string pct_token(int64_t this_amount, int64_t last_amount);

// Split a total over parts in proportion to weights (item amounts): each part half-up, the
// remainder (total - sum of parts) goes to the largest part (the first one on a tie).
std::vector<int64_t> split_alloc(int64_t total, const std::vector<int64_t>& weights);

}  // namespace chobo::store
