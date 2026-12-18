// Shared by the store tests: the C ABI wrapped for tests, and the household fixture replay
// (jev/docs/household-year-fixture.md). Fixtures are read by path, never copied into the repo.
#pragma once

#include <map>
#include <string>
#include <vector>

#include "chobo.h"
#include "store/json_out.h"
#include "util/pyjson.h"

namespace storetest {

using chobo::J;
using chobo::store::OJ;

std::string read_file(const std::string& path);
OJ parse_ordered(const std::string& text);
std::string env_or(const char* name, const std::string& def);

struct Store {
    chobo_store_t* h = nullptr;
    explicit Store(const std::string& path, const std::string& extra_cfg = "");
    ~Store();
    Store(const Store&) = delete;
    Store& operator=(const Store&) = delete;
    // throws std::runtime_error with chobo_last_error() on a non-OK status
    std::string op(const std::string& json);
    std::string apply(const std::string& json);
    std::string decide(const std::string& json);
    std::string period(const std::string& json);
    std::string export_csv(const std::string& json = "{}");
    int try_apply(const std::string& json, std::string& out);  // status, out = result or last_error
};

// the setup document of a fixture (book_start, category_set, payment_methods, budgets, fx_rates, fixed_items)
OJ setup_doc(const OJ& fx);

struct ReplayStats {
    int events = 0, lines = 0, decisions = 0, outcome_diffs = 0;
    std::vector<std::string> diffs;  // human-readable, capped
    double apply_ms = 0;
};
// Applies every event in order, answers each flagged purchase with the fixture's user_decision
// (default keep) through chobo_ledger_decide, and compares every outcome with the expected one.
ReplayStats replay(Store& s, const OJ& fx);

struct PeriodStats {
    int periods = 0, byte_diffs = 0, value_diffs = 0;
    std::vector<std::string> diffs;
};
// every period_spec: core output vs expected.periods[key], byte-for-byte (ordered json.dumps form)
// and value-for-value (canonical sorted form)
PeriodStats compare_periods(Store& s, const OJ& fx);
// value-for-value: rows op vs expected.ledger; returns the number of differing rows (+ count mismatch)
int compare_ledger(Store& s, const OJ& fx, std::vector<std::string>& diffs);
int compare_end_state(Store& s, const OJ& fx, std::vector<std::string>& diffs);  // v2: tree, user rules, budgets
std::string spec_json(const OJ& spec);
std::string canon(const std::string& json_text);  // sorted-key canonical form

}  // namespace storetest
