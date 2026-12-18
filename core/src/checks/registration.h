// Registration number (適格請求書発行事業者登録番号) by code from the OCR lines: the extract post-step that fills
// a null model answer. Port of eval/chobo_eval/registration.py (the reference; identical output, compared by
// bindings/python/tests/test_registration_diff.py). Rules: docs/llm-runtime.md "Registration number by code".
#pragma once

#include <string>
#include <vector>

#include "util/pyjson.h"

namespace chobo::checks {

bool registration_check_digit_ok(const std::string& d13);  // 13 ASCII digits, first = 法人番号 check digit

// [{number, line, anchor: "T" | "keyword", check_digit}], distinct numbers in order of first finding
J registration_candidates(const std::vector<std::string>& lines);

// {number: "T…" | null, line: int | null, candidates}: number = the single candidate passing the check digit
J registration_fallback(const std::vector<std::string>& lines);

}  // namespace chobo::checks
