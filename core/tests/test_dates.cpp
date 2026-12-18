// Unit tests of the date scanner pieces (expected values from the Python reference's tests).
#include <doctest/doctest.h>

#include "dates/dates.h"

using chobo::J;
namespace d = chobo::dates;
using chobo::civil::Date;

static const Date SCAN{2026, 12, 10};

TEST_CASE("parse_date_text") {
    CHECK(d::parse_date_text("2026年05月11日(月) 14:30") == "2026-05-11");
    CHECK(d::parse_date_text("Ｒ８年０５月１１日（月曜日）　１４：３０") == "2026-05-11");
    CHECK(d::parse_date_text("令和元年5月1日") == "2019-05-01");
    CHECK(d::parse_date_text("㋿8年2月3日") == "2026-02-03");
    CHECK(d::parse_date_text("January 15, Reiwa 8") == "2026-01-15");
    CHECK(d::parse_date_text("25 February 2026") == "2026-02-25");
    CHECK(d::parse_date_text("2026/02/30").is_null());
    CHECK(d::parse_date_text("R8.5.11.3").is_null());
    CHECK(d::parse_date_text("Smarch 3, 2026").is_null());
    CHECK(d::parse_date_text(20260511).is_null());
    CHECK(d::parse_date_text("٢٠٢٦/٥/١١") == "2026-05-11");  // \d is Unicode
}

TEST_CASE("line_context") {
    CHECK(d::line_context("令和8年5月11日") == "plain");
    CHECK(d::line_context("R8年05月11日 １４：３０") == "issue");
    CHECK(d::line_context("返品・交換は2026年6月16日まで") == "return");
    CHECK(d::line_context("お取扱日 有効期限 取引区分 2025/12/27") == "mixed");
}

TEST_CASE("find_date_candidates keeps printed text and drops serial numbers") {
    J c = d::find_date_candidates("２０26/05/１1(月) １3:08", false, nullptr);
    REQUIRE(c.size() == 1);
    CHECK(c[0]["text"] == "２０26/05/１1(月)");
    CHECK(c[0]["iso"] == "2026-05-11");
    CHECK(d::find_date_candidates(J::array({"0469-2026-01-02-32-0157"}), true, nullptr).empty());
    CHECK(d::find_date_candidates("TR8.5.11", false, nullptr).empty());
    CHECK(d::find_date_candidates("25.04.27に買った", false, nullptr).empty());  // tool messages: no extended forms
}

TEST_CASE("extended forms: two-digit years, day-first, no year") {
    J c = d::find_date_candidates(J::array({"’25.04.27 17:28"}), true, nullptr);
    REQUIRE(c.size() == 1);
    CHECK(c[0]["form"] == "yy");
    CHECK(c[0]["readings"].size() == 3);
    for (const char* line : {"1.480", "TEL 0120-25-0427", "25/12/05/金", "125.04.27", "25.02.30", "ver.10.5.1"})
        CHECK_MESSAGE(d::find_date_candidates(J::array({line}), true, nullptr).empty(), line);
    J ny = d::find_no_year_dates(J::array({"12月22日(月) 17:28"}));
    REQUIRE(ny.size() == 1);
    CHECK(ny[0]["text"] == "12月22日(月)");
}

TEST_CASE("yy_window and rules") {
    auto w = d::yy_window(SCAN);
    CHECK(w.first.iso() == "2019-12-10");
    CHECK(w.second.iso() == "2026-12-11");
    auto w2 = d::yy_window(Date{2028, 2, 29});
    CHECK(w2.first.iso() == "2021-02-28");
    CHECK(d::parse_rules("safe") == d::RuleSet{"min", "max", "ctx", "R1", "R2", "R3a", "R4a"});
    CHECK(d::parse_rules("all,-R3b,-R4b").count("R3c") == 1);
    CHECK_THROWS_AS(d::parse_rules("baseline,R9"), chobo::PyError);
    CHECK(d::rules_label("baseline,R4a") == "baseline+R4a");
    CHECK(d::rules_label("all-R3b") == "all-R3b");
}

TEST_CASE("resolve: keyword on the purchase line is not dropped, ambiguous never fills") {
    auto res = [](J lines, const char* rules) {
        return d::resolve_receipt_date(d::find_date_candidates(lines, true, nullptr), SCAN, d::min_date(),
                                       d::parse_rules(rules), d::find_no_year_dates(lines));
    };
    J r = res(J::array({"2026/05/11 14:32", "ポイント有効期限 2026/11/30"}), "safe");
    CHECK(r["date"] == "2026-05-11");
    r = res(J::array({"2026/05/11 14:32 ポイント付与 12P", "2026/05/02"}), "safe");
    CHECK(r["status"] == "conflict");
    CHECK(r["survivors"][0]["iso"] == "2026-05-11");
    r = res(J::array({"05/12/2025"}), "safe");
    CHECK(r["status"] == "ambiguous");
    CHECK(r["date"].is_null());
    r = res(J::array({"07.04.27 10:00"}), "safe+yy_reiwa");
    CHECK(r["date"] == "2025-04-27");
    CHECK(r["two_digit_year"]["reading"] == "reiwa");
    r = res(J::array({"スーパー", "12月22日(月) 17:28"}), "safe");
    CHECK(r["status"] == "no_year");
    r = res(J::array({"26.02.29", "2026/05/11 14:30"}), "safe");  // no reading left: dropped (fixed slice 2)
    CHECK(r["date"] == "2026-05-11");
    CHECK(d::parse_date_text("Reİwa 8, January 15").is_null());
}

TEST_CASE("relative dates") {
    J r = d::find_relative_dates("一昨日と昨日、todays, notoday, 先月末", Date{2026, 3, 2});
    REQUIRE(r.size() == 3);
    CHECK(r[0]["iso"] == "2026-02-28");
    CHECK(r[2]["iso"] == "2026-02-28");
}
