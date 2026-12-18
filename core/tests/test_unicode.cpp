#include <doctest/doctest.h>

#include "unicode/ucd.h"

using namespace chobo::uc;

static u32 u(const char* s) {
    u32 o;
    REQUIRE(utf8_to_u32(s, o));
    return o;
}

TEST_CASE("utf8 round trip and rejection of ill-formed input") {
    u32 o;
    CHECK(utf8_to_u32("a\xc3\xa9\xe6\x97\xa5\xf0\x9d\x9f\x8f", o));
    CHECK(o == U"aé日\U0001D7CF");
    CHECK(to_utf8(o) == "a\xc3\xa9\xe6\x97\xa5\xf0\x9d\x9f\x8f");
    CHECK_FALSE(utf8_to_u32("\xc0\x80", o));          // overlong
    CHECK_FALSE(utf8_to_u32("\xed\xa0\x80", o));      // surrogate
    CHECK_FALSE(utf8_to_u32("\xf4\x90\x80\x80", o));  // > U+10FFFF
    CHECK_FALSE(utf8_to_u32("\xe6\x97", o));          // truncated
}

TEST_CASE("NFKC as Python's unicodedata 15.0") {
    CHECK(nfkc(u("２０２６年５月１１日（月）")) == u("2026年5月11日(月)"));
    CHECK(nfkc(u("㋿8年")) == u("令和8年"));
    CHECK(nfkc(u("ﾎﾟｲﾝﾄ")) == u("ポイント"));                 // half-width kana compose
    CHECK(nfkc(u("ﾎ")) + nfkc(u("ﾟ")) == u("ポ"));       // per character: no composition
    CHECK(nfkc(u("e\xcc\x81")) == u("\xc3\xa9"));             // e + combining acute -> é
    CHECK(nfkc(u("\xe1\x84\x80\xe1\x85\xa1\xe1\x86\xa8")) == u("\xea\xb0\x81"));  // L V T -> 각
    CHECK(nfkc(u("①²𝟏")) == u("121"));
    CHECK(nfkc(u("\xe2\x84\xaa")) == u("K"));                 // Kelvin sign
    CHECK(nfkc(u("\xc5\xbf")) == u("s"));                     // long s
    CHECK(nfkc(u("İ")) == u("İ"));                            // stays composed
    CHECK(nfkc(u("　")) == u(" "));
}

TEST_CASE("character classes") {
    CHECK(decimal_value(U'7') == 7);
    CHECK(decimal_value(U'٣') == 3);     // Arabic-Indic three: \d in Python
    CHECK(decimal_value(U'\U0001D7D0') == 2); // mathematical bold two
    CHECK(decimal_value(U'²') == -1);    // superscript two: isdigit, not isdecimal
    CHECK(is_digit(U'²'));
    CHECK(is_digit(U'①'));               // circled one
    CHECK_FALSE(is_decimal(U'一'));       // 一: numeric, not a digit
    CHECK(is_space(U'\x1c'));                 // Python str.isspace includes the separators
    CHECK(is_space(U'　'));
    CHECK(is_space(U'\u0085'));
    CHECK_FALSE(is_space(U'​'));         // zero width space is not whitespace
    CHECK(is_alpha(U'あ'));
    CHECK_FALSE(is_alpha(U'1'));
    CHECK(strip(u(" 　a b\x1f\n")) == u("a b"));
}
