// Date guard: after the date step has filled a date, flag readings that look unsafe. It never changes the date
// and never fills one. Port of eval/experiments/date-guard/dateguard/guard.py (signals weekday, window, engines;
// the OCR-confidence signal is left out: measured useless). Docs: docs/llm-runtime.md "Date guard".
#pragma once

#include <optional>
#include <string>
#include <vector>

#include "dates/civil.h"
#include "util/pyjson.h"

namespace chobo::dates {

struct GuardConfig {
    bool weekday = true;
    std::optional<long> max_age_days = 400;  // nullopt: no age window
    long max_future_days = 1;                // later than the scan date + this: after_scan_date
    bool engines = true;
};

// 0 = Monday .. 6 = Sunday (date.weekday()), or -1: the first weekday printed in the texts, in order
int printed_weekday(const std::vector<std::string>& texts);
int weekday_of(const civil::Date& d);

// lines: the OCR lines (a str with newlines, or [str | {"text", "box"?: [x0,y0,x1,y1], "row"?}]);
// refs: (line index, printed text) of every parser survivor that gave date_iso.
// Returns the reasons in a fixed order: weekday_mismatch, after_scan_date | older_than_max_age, engines_disagree.
std::vector<std::string> date_guard(const std::string& date_iso, const civil::Date& scan, const J& lines,
                                    const std::vector<std::pair<long, std::string>>& refs, bool second_ran,
                                    const J& second_iso, const GuardConfig& cfg);

GuardConfig guard_config(const J& opts);  // opts["date_guard"]: {weekday?, max_age_days? (null = off), max_future_days?, engines?}

}  // namespace chobo::dates
