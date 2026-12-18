// Chat arithmetic without the model doing it (docs/store-and-periods.md "Chat arithmetic"):
// - calculate: a small safe evaluator for the chat tool `calculate {expression}` (exact rationals, no code),
// - summary_derive: the derived numbers of a get_period_summary result (per-day average, budget left per day,
//   shares, difference to the previous period), so the reply needs no arithmetic.
// Both are pure ops (no book), routed in Ledger::op; errors the model should read come back as a result
// {"error": {code, message}}, not as a failed call.
#pragma once

#include "store/json_out.h"
#include "util/pyjson.h"

namespace chobo::store {

// {"expression"} -> {"value": number, "formatted": "1,234.5", "exact": bool} | {"error": {code, message}}
OJ calculate(const J& in);
// {"result": the app's get_period_summary result, "period_kind"?: "month" | "year", "period_end"?,
// "previous_total_yen"?} -> the result plus
// the derived fields (see the doc)
OJ summary_derive(const J& in);

}  // namespace chobo::store
