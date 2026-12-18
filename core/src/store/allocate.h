// Allocation of a receipt's total over item categories (review screen: per-item categories, explicit split).
// The rule, in integer yen: docs/store-and-periods.md "Receipts split by item category". Reference:
// jev/chobo_jev/sim/household_ledger.py allocate_receipt (differential test bindings/python/tests/test_allocate_diff.py).
#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "store/json_out.h"
#include "util/pyjson.h"

namespace chobo::store {

struct AllocPart {
    std::string category;
    int64_t amount = 0;
    std::vector<int64_t> items;  // item indices (0-based) in this part
};

struct Allocation {
    std::string mode;  // "inclusive" | "exclusive"
    std::vector<AllocPart> parts;  // categories in order of their first item; zero parts dropped
    std::string main_category;
    int64_t unallocated = 0;  // total - explained amount, added to the main category's part
    std::vector<std::pair<int64_t, int>> rate_assumed;  // items without tax_rate given the receipt's only rate
    std::vector<int64_t> rate_unknown;                  // items without tax_rate on a receipt with both rates
};

// receipt: {"items": [{name, amount, tax_rate}], "adjustments"?: [{label, amount, tax_rate, item?}],
//           "tax_8"?, "tax_10"?}; item_categories: [{index, category}]. Throws invalid on bad input,
// fail_code "unallocatable" when a part would be negative.
Allocation allocate_receipt(int64_t total, const std::string& default_category, const J& receipt, const J& item_categories);
OJ allocation_doc(const Allocation& a);

}  // namespace chobo::store
