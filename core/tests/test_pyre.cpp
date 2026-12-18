#include <doctest/doctest.h>

#include "regex/pyre.h"
#include "unicode/ucd.h"

using chobo::pyre::Match;
using chobo::pyre::Regex;

static std::u32string u(const char* s) {
    std::u32string o;
    REQUIRE(chobo::uc::utf8_to_u32(s, o));
    return o;
}

static chobo::pyre::FoldTable fold() {
    chobo::pyre::FoldTable f;
    for (char c = 'a'; c <= 'z'; ++c) {
        f.sets[size_t(c)] = {char32_t(c), char32_t(c - 32)};
        f.sets[size_t(c - 32)] = {char32_t(c), char32_t(c - 32)};
    }
    f.sets['i'] = f.sets['I'] = U"Iiİı";
    return f;
}

TEST_CASE("leftmost, ordered alternation, greedy with backtracking") {
    Regex re(u("a|ab"), false, nullptr);
    Match m;
    REQUIRE(re.search(u("xab"), m));
    CHECK((m.start() == 1 && m.end() == 2));  // first alternative wins, not the longest
    Regex g(u("(\\d{1,2})(\\d)"), false, nullptr);
    REQUIRE(g.fullmatch(u("123"), m));
    CHECK(m.str(u("123"), 1) == u("12"));
    Regex lazy(u("a+?"), false, nullptr);
    REQUIRE(lazy.search(u("aaa"), m));
    CHECK(m.end() == 1);
}

TEST_CASE("lookbehind, lookahead, backreference, $ before a final newline") {
    Match m;
    Regex lb(u("(?<![A-Za-z])R\\d"), false, nullptr);
    CHECK(lb.search(u("R8"), m));
    CHECK_FALSE(lb.search(u("TR8"), m));
    Regex br(u("(\\d{2})([./])(\\d{2})\\2(\\d{2})"), false, nullptr);
    CHECK(br.fullmatch(u("25.04.27"), m));
    CHECK_FALSE(br.fullmatch(u("25.04/27"), m));
    Regex end(u("x\\s*$"), false, nullptr);
    CHECK(end.search(u("ax\n"), m));
    Regex end2(u("x$"), false, nullptr);
    REQUIRE(end2.search(u("ax\n"), m));
    CHECK(m.end() == 2);  // matches before the final newline, like Python
    CHECK_FALSE(end2.search(u("ax\n\n"), m));
    Regex la(u("\\d+(?!\\d|%)"), false, nullptr);
    CHECK_FALSE(la.search(u("12%"), m));  // backtracking cannot escape the lookahead
    REQUIRE(la.search(u("12a"), m));
    CHECK((m.start() == 0 && m.end() == 2));
}

TEST_CASE("Unicode \\d and \\s, and endpos / pos semantics") {
    Match m;
    Regex d(u("\\d{4}"), false, nullptr);
    CHECK(d.fullmatch(u("٢٠٢٦"), m));  // Arabic-Indic digits are \d in Python
    CHECK_FALSE(d.fullmatch(u("²²²²"), m));
    Regex s(u("a\\s+b"), false, nullptr);
    CHECK(s.fullmatch(u("a\x1c　b"), m));
    Regex tail(u("\\d\\s*$"), false, nullptr);
    CHECK(tail.search(u("1 x"), m, 0, 2));    // string treated as "1 "
    Regex lb(u("(?<!\\d)1"), false, nullptr);
    CHECK_FALSE(lb.match(u("21"), m, 1));     // lookbehind sees before pos
}

TEST_CASE("IGNORECASE uses the measured fold sets") {
    auto f = fold();
    Match m;
    Regex era(u("(reiwa|heisei)"), true, &f);
    CHECK(era.fullmatch(u("REIWA"), m));
    CHECK(era.fullmatch(u("Reıwa"), m));   // dotless i
    CHECK(era.fullmatch(u("Reİwa"), m));   // dotted capital I
    Regex cls(u("[A-Za-z]{3}"), true, &f);
    CHECK(cls.fullmatch(u("ıİa"), m));
    Regex nocase(u("[A-Za-z]"), false, &f);
    CHECK_FALSE(nocase.fullmatch(u("ı"), m));
}

TEST_CASE("finditer, sub, named groups, lastindex") {
    auto f = fold();
    Regex re(u("(?P<r0>ab)|(?P<r1>a)"), true, &f);
    auto ms = re.finditer(u("ab a"));
    REQUIRE(ms.size() == 2);
    CHECK(re.group_name(ms[0].lastindex) == "r0");
    CHECK(re.group_name(ms[1].lastindex) == "r1");
    Regex t(u("\\s*\\d{1,2}:\\d{2}\\s*$"), false, nullptr);
    CHECK(t.sub_empty(u("2026/5/11 14:30")) == u("2026/5/11"));
}

TEST_CASE("unsupported syntax is rejected at compile time, budget stops runaway matching") {
    CHECK_THROWS(Regex(u("(?i)a"), false, nullptr));
    CHECK_THROWS(Regex(u("\\w"), false, nullptr));
    CHECK_THROWS(Regex(u("(?<=a+)b"), false, nullptr));
    long saved = Regex::step_budget;
    Regex::step_budget = 1000;
    Regex slow(u("\\s*x"), false, nullptr);
    Match m;
    CHECK_THROWS_AS(slow.search(std::u32string(5000, U' '), m), chobo::pyre::LimitExceeded);
    Regex::step_budget = saved;
}

TEST_CASE("\\b and \\B with re.ASCII word characters; refused without re.ASCII") {
    Match m;
    Regex b(u("\\bnd"), false, nullptr, true);
    CHECK(b.search(u("nd 店"), m));
    CHECK(b.search(u("店nd"), m));     // with re.ASCII 店 is not a word character
    CHECK(!b.search(u("stand"), m));
    Regex ss(u("\\bss\\b"), false, nullptr, true);
    CHECK(ss.search(u("eneos ss"), m));
    CHECK(!ss.search(u("ss_x"), m));    // _ is a word character
    CHECK(!ss.search(u("ss1"), m));
    Regex nb(u("a\\B"), false, nullptr, true);
    CHECK(nb.search(u("ab"), m));
    CHECK(!nb.search(u("a b"), m));
    CHECK_THROWS(Regex(u("\\bx"), false, nullptr));  // Unicode word boundaries are not implemented
}
