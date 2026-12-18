// Port of eval/chobo_eval/tax.py: Japanese consumption-tax arithmetic in exact integer math.
// Money is int64 (|x| <= 10^15 on input, checked); products and remainders are computed in __int128 and
// every result is checked to fit int64 (else LimitError). Fractions are kept exact as num/den.
#pragma once

#include <cstdint>
#include <string>

#include "util/pyjson.h"

namespace chobo::tax {

__extension__ typedef __int128 i128;  // GCC/Clang extension, on every target the core builds for

struct Frac {  // a reduced fraction, den > 0 (Python fractions.Fraction)
    i128 num = 0;
    i128 den = 1;
};

inline constexpr int RATES[2] = {8, 10};

int64_t div_round(i128 num, i128 den, const std::string& mode);  // ValueError like the reference
Frac exact_tax(int64_t subtotal, int64_t rate, bool inclusive);   // ZeroDivisionError on 100+rate == 0
int64_t tax_for(int64_t subtotal, int64_t rate, bool inclusive, const std::string& mode);
J summarize(const J& items, bool inclusive, const std::string& mode);

// |t - exact| <= 1 for an integer t and an exact fraction
bool within_one(i128 t, const Frac& exact);

// The JSON entry point behind chobo_tax(): {"op": div_round|exact_tax|tax_for|summarize, ...}.
J run_op(const J& input);

}  // namespace chobo::tax
