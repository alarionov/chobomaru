#include <doctest/doctest.h>

#include "checks/checks.h"
#include "checks/schema_v3.h"
#include "checks/tax.h"
#include "regex/pyre.h"
#include "util/pyhelp.h"

using chobo::J;
namespace tax = chobo::tax;
namespace ck = chobo::checks;

TEST_CASE("pyre sub with group references and findall") {
    chobo::pyre::Regex sep(U"(?<=\\d)\\s*([,.])\\s*(?=\\d{3}(?!\\d))", false, nullptr);
    CHECK(sep.sub(U"¥ 3 , 133 and 1 . 913", U"\\1") == U"¥ 3,133 and 1.913");
    chobo::pyre::Regex rate(U"(?<![\\d.])(8|10)(?:\\.0+)?%", false, nullptr);
    CHECK(rate.findall(U"8% 10.0% 18% 1.8%") == std::vector<std::u32string>{U"8", U"10"});
    chobo::pyre::Regex tok(U"[0-9]+", false, nullptr);
    CHECK(tok.findall(U"a1b22") == std::vector<std::u32string>{U"1", U"22"});
    CHECK_THROWS(tok.sub(U"1", U"\\g<0>"));  // only \1..\9 templates are supported
}

TEST_CASE("div_round: every mode at its boundaries") {
    CHECK(tax::div_round(799, 10, "floor") == 79);
    CHECK(tax::div_round(799, 10, "ceil") == 80);
    CHECK(tax::div_round(794, 10, "half_up") == 79);
    CHECK(tax::div_round(795, 10, "half_up") == 80);
    CHECK(tax::div_round(800, 10, "ceil") == 80);
    CHECK(tax::div_round(0, 7, "ceil") == 0);
    CHECK_THROWS_AS(tax::div_round(-1, 10, "floor"), chobo::PyError);
    CHECK_THROWS_AS(tax::div_round(1, 0, "floor"), chobo::PyError);
    CHECK_THROWS_AS(tax::div_round(1, 1, "banker"), chobo::PyError);
    // 10^15 * 10 / 100 is exact in __int128; a quotient beyond int64 is a declared limit
    CHECK(tax::tax_for(1'000'000'000'000'000, 10, false, "floor") == 100'000'000'000'000);
    CHECK_THROWS_AS(tax::tax_for(1'000'000'000'000'000, 1'000'000'000'000'000, false, "floor"), chobo::py::LimitError);
}

TEST_CASE("exact tax is a reduced fraction; within_one is exact") {
    auto f = tax::exact_tax(760, 8, true);
    CHECK((f.num == 1520 && f.den == 27));
    CHECK(tax::within_one(56, f));   // 56.29...
    CHECK(tax::within_one(57, f));
    CHECK_FALSE(tax::within_one(55, f));
    CHECK_FALSE(tax::within_one(58, f));
    CHECK_THROWS_AS(tax::exact_tax(1, -100, true), chobo::PyError);  // ZeroDivisionError
}

TEST_CASE("summarize: one rounding per rate") {
    J items = J::array({{{"amount", 105}, {"tax_rate", 8}}, {{"amount", 105}, {"tax_rate", 8}}, {{"amount", 105}, {"tax_rate", 8}}});
    J s = tax::summarize(items, false, "floor");
    CHECK(s["tax_8"] == 25);
    CHECK(s["total"] == 340);
    items.push_back({{"amount", -400}, {"tax_rate", 8}});
    CHECK_THROWS_AS(tax::summarize(items, false, "floor"), chobo::PyError);  // negative base: ValueError
}

TEST_CASE("schema v3: stable codes") {
    J ok = J::parse(R"({"merchant":"店","date_text":null,"registration_number":"T1234567890123\n","items":[{"name":"a","amount":0,"tax_rate":8}],
        "adjustments":[],"subtotal_8":0,"tax_8":null,"subtotal_10":0,"tax_10":0,"total":0})");
    CHECK(ck::schema_v3_errors(ok, true).empty());  // Python's $ also matches before a final newline
    CHECK(ck::schema_v3_errors(ok, false) == std::vector<std::string>{":additionalProperties"});
    J bad = ok;
    bad["items"][0] = {{"name", ""}, {"amount", -1}, {"tax_rate", "8"}};
    bad.erase("total");
    CHECK(ck::schema_v3_errors(bad, true) ==
          std::vector<std::string>{"/items/0/amount:minimum", "/items/0/name:minLength", "/items/0/tax_rate:enum",
                                   "/items/0/tax_rate:type", ":required:total"});  // byte order, as Python sorted()
    CHECK(ck::schema_v3_errors(J::array(), true) == std::vector<std::string>{":type"});
}

TEST_CASE("check v3b: limits and the scan date are required") {
    J o = {{"text", "合計 ¥790"}};
    CHECK_THROWS_AS(ck::run_check(J::object(), o), chobo::PyError);  // no today: the core never reads the clock
    o["today"] = "2026-12-10";
    CHECK_THROWS_AS(ck::run_check(J{{"total", 1.5}}, o), chobo::py::LimitError);
    CHECK_THROWS_AS(ck::run_check(J{{"total", 1'000'000'000'000'001}}, o), chobo::py::LimitError);
    J r = ck::run_check(J::object(), o);
    CHECK(r["checks"]["schema_valid"] == false);
}
