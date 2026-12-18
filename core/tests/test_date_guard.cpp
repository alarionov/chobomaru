// Date guard (dates/guard.cpp; reference eval/experiments/date-guard/dateguard/guard.py).
#include <doctest/doctest.h>

#include "dates/guard.h"
#include "llm/pipeline.h"

using chobo::J;
using OJ = nlohmann::ordered_json;
namespace dg = chobo::dates;
namespace civil = chobo::civil;

namespace {
J decide(const std::string& lines, J opts) {
    if (!opts.contains("today")) opts["today"] = "2026-12-12";
    return chobo::llm::decide_receipt(OJ::parse(lines), J(nullptr), opts);
}
std::vector<std::string> reasons(const J& r) {
    std::vector<std::string> v;
    if (r.contains("date_reasons"))
        for (const auto& x : r["date_reasons"]) v.push_back(x.get<std::string>());
    return v;
}
using V = std::vector<std::string>;
}  // namespace

TEST_CASE("date guard: printed weekday forms") {
    CHECK(dg::printed_weekday({"(水)"}) == 2);
    CHECK(dg::printed_weekday({"（水）"}) == 2);  // full-width brackets via NFKC
    CHECK(dg::printed_weekday({"[水曜日]"}) == 2);
    CHECK(dg::printed_weekday({"（火曜日）"}) == 1);
    CHECK(dg::printed_weekday({"水曜"}) == 2);
    CHECK(dg::printed_weekday({"火 曜"}) == 1);
    CHECK(dg::printed_weekday({"(Wed)"}) == 2);
    CHECK(dg::printed_weekday({"(WEDNESDAY)"}) == 2);
    CHECK(dg::printed_weekday({"[tue.]"}) == 1);
    CHECK(dg::printed_weekday({"( Tue )"}) == 1);
    CHECK(dg::printed_weekday({"Tue"}) == -1);         // English only in brackets
    CHECK(dg::printed_weekday({"1月6日"}) == -1);      // 月/日 of the date itself are not weekdays
    CHECK(dg::printed_weekday({"", "12:30", "(土)"}) == 5);
    CHECK(dg::printed_weekday({"(月)(火)"}) == 0);     // the first one printed
    CHECK(dg::weekday_of(civil::Date{2016, 1, 6}) == 2);
    CHECK(dg::weekday_of(civil::Date{2024, 2, 29}) == 3);
}

TEST_CASE("date guard: weekday next to the date, era and two-digit years, leap day, year boundary") {
    // matches: nothing changes, no new keys
    J ok = decide(R"J(["スーパーA","2026年1月6日(火) 12:30","合計 ¥500"])J", {{"today", "2026-01-10"}});
    CHECK(ok["date_iso"] == "2026-01-06");
    CHECK(ok["date_flagged"] == false);
    CHECK(!ok.contains("date_reasons"));
    CHECK(!ok.contains("date_max_age_days"));
    J bad = decide(R"J(["スーパーA","2026年1月6日(水) 12:30","合計 ¥500"])J", {{"today", "2026-01-10"}});
    CHECK(bad["date_iso"] == "2026-01-06");  // never changed
    CHECK(bad["date_flagged"] == true);
    CHECK(reasons(bad) == V{"weekday_mismatch"});
    CHECK(bad["date_max_age_days"] == 400);
    CHECK(bad["decision"] == "ask");
    // era year
    CHECK(!decide(R"J(["令和8年1月6日(火)"])J", {{"today", "2026-01-10"}}).contains("date_reasons"));
    CHECK(reasons(decide(R"J(["令和8年1月6日 水曜"])J", {{"today", "2026-01-10"}})) == V{"weekday_mismatch"});
    // two-digit year
    J yy = decide(R"J(["26/01/06(Tue) 12:30"])J", {{"today", "2026-01-10"}});
    CHECK(yy["date_iso"] == "2026-01-06");
    CHECK(!yy.contains("date_reasons"));
    CHECK(reasons(decide(R"J(["26/01/06(Sun) 12:30"])J", {{"today", "2026-01-10"}})) == V{"weekday_mismatch"});
    // leap day
    CHECK(!decide(R"J(["2024/02/29(木)"])J", {{"today", "2024-03-01"}}).contains("date_reasons"));
    CHECK(reasons(decide(R"J(["2024/02/29(金)"])J", {{"today", "2024-03-01"}})) == V{"weekday_mismatch"});
    // 12/31 scanned on 1/1
    J ny = decide(R"J(["2025/12/31(水)"])J", {{"today", "2026-01-01"}});
    CHECK(ny["date_iso"] == "2025-12-31");
    CHECK(!ny.contains("date_reasons"));
    // weekday in the next box of the same row; a box on the next row or left of the date is not looked at
    const std::string boxed = R"J([{"text":"(月)","box":[0,0,30,20],"row":0},{"text":"2016/01/06","box":[40,0,160,20],"row":0},
        {"text":"(水)","box":[170,0,200,20],"row":0},{"text":"(金)","box":[170,30,200,50],"row":1}])J";
    CHECK(!decide(boxed, {{"today", "2016-02-01"}}).contains("date_reasons"));
    const std::string overlap = R"J([{"text":"2016/01/06","box":[40,0,160,20]},{"text":"(木)","box":[170,2,200,22]}])J";
    CHECK(reasons(decide(overlap, {{"today", "2016-02-01"}})) == V{"weekday_mismatch"});
    CHECK(!decide(overlap, {{"today", "2016-02-01"}, {"date_guard", {{"weekday", false}}}}).contains("date_reasons"));
}

TEST_CASE("date guard: window, scan_date, second engine, parser reasons") {
    // 400 days before 2026-12-12 is 2025-11-07: inside; one day more is outside
    CHECK(!decide(R"J(["2025/11/07"])J", J::object()).contains("date_reasons"));
    J old = decide(R"J(["2025/11/06"])J", J::object());
    CHECK(old["date_iso"] == "2025-11-06");
    CHECK(reasons(old) == V{"older_than_max_age"});
    CHECK(!decide(R"J(["2025/11/06"])J", {{"date_guard", {{"max_age_days", nullptr}}}}).contains("date_reasons"));
    J longer = decide(R"J(["2025/11/06"])J", {{"date_guard", {{"max_age_days", 800}}}});
    CHECK(!longer.contains("date_reasons"));
    // the photo's date: the window counts from it
    J ex = decide(R"J(["2026/01/06(火)"])J", {{"today", "2026-12-12"}, {"scan_date", "2026-01-07"}, {"scan_date_source", "exif"}});
    CHECK(!ex.contains("date_reasons"));
    J after = decide(R"J(["2026/01/09(金)"])J", {{"today", "2026-12-12"}, {"scan_date", "2026-01-07"}});
    CHECK(reasons(after) == V{"after_scan_date"});
    CHECK(!decide(R"J(["2026/01/08(木)"])J", {{"today", "2026-12-12"}, {"scan_date", "2026-01-07"}}).contains("date_reasons"));  // +1 day
    // direct: the year boundary of the window
    const J text("x");
    CHECK(dg::date_guard("2026-01-01", civil::Date{2025, 12, 31}, text, {}, false, nullptr, {}).empty());
    CHECK(dg::date_guard("2026-01-02", civil::Date{2025, 12, 31}, text, {}, false, nullptr, {}) == V{"after_scan_date"});
    // a second engine
    const std::string one = R"J(["店","2026/12/01 10:00","合計 300"])J";
    CHECK(!decide(one, {{"alt_ocr", {{"engine", "vision"}, {"lines", {"店", "2026/12/01 10:00"}}}}}).contains("date_reasons"));
    J dis = decide(one, {{"alt_ocr", {{"engine", "vision"}, {"lines", {"店", "2026/12/07 10:00"}}}}});
    CHECK(reasons(dis) == V{"engines_disagree"});
    CHECK(dis["alt_date"] == "2026-12-07");
    CHECK(dis["date_iso"] == "2026-12-01");
    J none = decide(one, {{"alt_ocr", {{"engine", "vision"}, {"lines", {{{"text", "店"}}}}}}});
    CHECK(reasons(none) == V{"engines_disagree"});
    CHECK(none["alt_date"].is_null());
    CHECK(!decide(one, {{"alt_ocr", {{"engine", "vision"}, {"lines", {"x"}}}}, {"date_guard", {{"engines", false}}}}).contains("date_reasons"));
    // all reasons in their order
    J all = decide(R"J(["2024/02/29(金)"])J", {{"alt_ocr", {{"engine", "vision"}, {"lines", {"x"}}}}});
    CHECK(reasons(all) == V{"weekday_mismatch", "older_than_max_age", "engines_disagree"});
    // the parser's own flags are in the same list
    J nod = decide(R"J(["店","合計 300"])J", J::object());
    CHECK(nod["date_flagged"] == true);
    CHECK(reasons(nod) == V{"none"});
    CHECK_THROWS(decide(one, {{"date_guard", {{"max_age_days", -1}}}}));
}
