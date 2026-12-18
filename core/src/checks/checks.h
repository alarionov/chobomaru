// Port of checks v3b (the approved default): eval/chobo_eval/checks_v3.py (version "v3b" paths only),
// the detectors of eval/chobo_eval/review.py, and from eval/chobo_eval/checks.py printed_amounts,
// _items_plausible_v2 and _date_ok. Patterns come verbatim from core/data/rules/checks_spec.json.
//
// Differences from the reference, all declared (the golden test treats them as expected errors):
// - only version "v3b" is ported (v1/v2/v3 are history);
// - today is always given (the reference reads the clock when it is not);
// - numbers: no float anywhere in the input and no integer beyond 10^15 (status LIMIT, code "limit");
// - JSON-schema validation is the hand-written receipt-v3 validator (schema_v3.h); the output adds
//   "schema_errors" (stable codes) which the reference adapter in tools/golden adds on the Python side.
#pragma once

#include <cstdint>
#include <set>
#include <string>
#include <vector>

#include "dates/civil.h"
#include "unicode/ucd.h"
#include "util/pyjson.h"

namespace chobo::checks {

using Amounts = std::set<int64_t>;  // a printed number beyond 10^15 is kept as -1 (equals no valid value)

Amounts printed_amounts(uc::u32v text);
bool detect_non_taxable(const std::vector<uc::u32>& lines);
bool detect_mixed(const std::vector<uc::u32>& lines);
J review_reasons(uc::u32v text);
bool tax_amount_printed(uc::u32v text, int rate, bool split_rows);
bool rate_supported(uc::u32v text, int rate);
Amounts discount_line_amounts(uc::u32v text);

struct CheckOptions {
    std::string text;
    civil::Date today;
    civil::Date min_date;
    bool with_date_text = false;  // schema "model" (true) or "parser" (false)
    J date_ok = nullptr;          // null: the date check converts date_text
};

// check_receipt(data, text, today=..., min_date=..., schema=..., date_ok=..., version="v3b")
J check_receipt_v3b(const J& data, const CheckOptions& opt);

// The JSON entry point behind chobo_check(): answer JSON + options JSON
// {"text", "today", "min_date"?, "schema": "model"|"parser", "date_ok"?: bool|null, "version"?: "v3b"}.
J run_check(const J& answer, const J& options);

// Self-test ops of the parts (detectors, printed_amounts, schema): {"op", ...}.
J run_op(const J& input);

void ensure_spec_loaded();  // throws if the embedded spec does not match this code
J spec_reference();         // {"checks": sha256, "checks_v3": ..., "review": ..., "tax": ...} of the reference

}  // namespace chobo::checks
