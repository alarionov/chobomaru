// chobo_extract and chobo_chat_turn on top of the runtime: the whole receipt pipeline the scorecard
// scores (model call -> JSON parse -> date parser -> checks v3b -> accept / ask), and one chat turn.
#pragma once

#include "llm/requests.h"
#include "util/pyjson.h"

namespace chobo::llm {

class Runtime;
struct TurnResult;

// After the model call: the decision for one receipt. content = the model's reply text (or null on a
// failed call), opts = {"today" (scan date, required), "rules"?="safe", "min_date"?}.
J decide_receipt(const OJ& ocr_lines, const J& content, const J& opts);

J turn_json(const TurnResult& r);

}  // namespace chobo::llm
