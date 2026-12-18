// Port of eval/chobo_eval/dates.py (frozen reference; see core/data/rules/dates_spec.json for its
// sha256). Function names and behaviour follow the Python; values are JSON (nlohmann::json) so
// candidate dictionaries pass through with all their keys, as Python dicts do.
#pragma once

#include <set>
#include <string>

#include "dates/civil.h"
#include "util/pyjson.h"

namespace chobo::dates {

using RuleSet = std::set<std::string>;

J parse_date_text(const J& text);
bool is_iso(const J& s);
std::string line_context(const J& line);
J find_date_candidates(const J& lines_or_text, bool annotate, const J& extended /* null = annotate */);
J find_no_year_dates(const J& lines_or_text);
RuleSet parse_rules(const J& spec);
std::string rules_label(const J& spec);
std::pair<civil::Date, civil::Date> yy_window(const civil::Date& scan);
J resolve_receipt_date(const J& candidates, const civil::Date& scan, const civil::Date& min_date, const RuleSet& rules,
                       const J& no_year);
J convert_printed_date(const J& text, const civil::Date& scan, bool yy_reiwa);
J choice_candidates(const J& resolution);
J suggested_candidate(const J& resolution);
J find_relative_dates(const J& text, const civil::Date& today);
civil::Date min_date();

// The JSON entry point behind chobo_dates(): {"op", ...} -> result value.
J run_op(const J& input);

std::string spec_reference_sha256();

}  // namespace chobo::dates
