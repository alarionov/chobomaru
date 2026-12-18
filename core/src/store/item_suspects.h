// Questionable receipt items for the review screen (op item_suspects): where each item came from on the OCR
// lines, which items look wrong (fixed reasons), and which removals make the items sum to a printed target.
// Never applied by the core. Reference: eval/chobo_eval/item_suspects.py (differential test
// bindings/python/tests/test_item_suspects_diff.py); measured in eval/experiments/item-suspects.
// Doc: docs/store-and-periods.md "Questionable items".
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "store/json_out.h"
#include "util/pyjson.h"

namespace chobo::store {

// answer: {items: [{name, amount, tax_rate}], adjustments?, subtotal_8?, subtotal_10?, tax_8?, tax_10?, total?};
// lines: str | [str | {text, box?, row?}]; alt_lines: the second engine's lines (null: none).
OJ item_suspects(const J& answer, const J& lines, const J& alt_lines);

// Schema v6 artifact.sources: the indexes of the lines that carry the printed total (a price token equal to it; else
// any number equal to it), the shop (the line's store key contains the shop's) and the purchase date (date_forms, with
// no digit right before or after). lines as for item_suspects.
OJ artifact_sources(const J& lines, std::optional<int64_t> total, const std::string& shop, const std::string& date);
// the written forms of an ISO date looked for on a receipt: 2025/12/07, 2025/12/7, 2025-12-07, 2025.12.07, 25/12/07,
// 2025年12月7日, 2025年12月07日, 令和7年12月7日, R7.12.07 (令和 from 2019-05-01, 元年 too), as store keys
std::vector<std::string> date_forms(const std::string& iso);

}  // namespace chobo::store
