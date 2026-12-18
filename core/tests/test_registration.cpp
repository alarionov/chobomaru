// Registration number by code (checks/registration.h) and the extract post-step (llm/pipeline.cpp decide_receipt).
#include <doctest/doctest.h>

#include <fstream>
#include <string>

#include "checks/registration.h"
#include "chobo.h"
#include "util/pyjson.h"

using chobo::J;

namespace {

std::vector<std::string> strs(const J& a) {
    std::vector<std::string> v;
    for (const auto& x : a) v.push_back(x.get<std::string>());
    return v;
}

J extract(chobo_t* h, const J& lines, const J& content, J opts = J::object()) {
    opts["today"] = "2026-12-12";
    opts["content"] = content.dump();
    char* out = nullptr;
    int rc = chobo_extract(h, lines.dump().c_str(), opts.dump().c_str(), &out);
    REQUIRE(rc == CHOBO_OK);
    J r = J::parse(out);
    chobo_free(out);
    return r;
}

const char* kNum = "T8291417776317";  // passes the check digit (tests/cases/registration_fallback.jsonl)

J lines_with(const std::string& reg_line) {
    return J::array({"スーパーA", "2026年12月01日", reg_line, "牛乳 ¥198", "8%対象 ¥198", "(内消費税等 ¥14)", "合計 ¥198",
                     "4901234567894"});
}

J answer(const J& reg) {
    return {{"merchant", "スーパーA"}, {"registration_number", reg},
            {"items", J::array({{{"name", "牛乳"}, {"amount", 198}, {"tax_rate", 8}}})}, {"adjustments", J::array()},
            {"subtotal_8", 198}, {"tax_8", 14}, {"subtotal_10", 0}, {"tax_10", 0}, {"total", 198}};
}

}  // namespace

TEST_CASE("registration: golden cases (the Python reference's output)") {
    std::ifstream f(std::string(CHOBO_TEST_CASES_DIR) + "/registration_fallback.jsonl");
    REQUIRE(f);
    std::string line;
    int n = 0;
    while (std::getline(f, line)) {
        if (line.empty()) continue;
        J c = J::parse(line);
        CAPTURE(c.at("name").get<std::string>());
        CHECK(chobo::checks::registration_fallback(strs(c.at("lines"))) == c.at("expect"));
        ++n;
    }
    CHECK(n >= 25);
}

TEST_CASE("registration: check digit") {
    CHECK(chobo::checks::registration_check_digit_ok("8291417776317"));
    CHECK(!chobo::checks::registration_check_digit_ok("9291417776317"));
    CHECK(!chobo::checks::registration_check_digit_ok("829141777631"));
    CHECK(!chobo::checks::registration_check_digit_ok("82914177763１7"));
}

TEST_CASE("registration: normalisations, anchors, ambiguity") {
    using chobo::checks::registration_fallback;
    auto num = [](std::vector<std::string> ls) { return registration_fallback(ls).at("number"); };
    CHECK(num({"登録番号 T8-2914-1777-6317"}) == kNum);       // N1 separators
    CHECK(num({"T8・2914ー1777ｰ6317"}) == kNum);              // N1 middle dot, long vowel marks
    CHECK(num({"登録番号 18291417776317"}) == kNum);          // N2 T read as 1
    CHECK(num({"登録番号：７8291417776317"}) == kNum);        // N2 T read as 7 (full width)
    CHECK(num({"登録No.〒8291417776317"}) == kNum);           // N2 T read as 〒
    CHECK(num({"登録番号 8291417776317"}) == kNum);           // N2 keyword, no T
    CHECK(num({"8291417776317"}).is_null());                 // a barcode-like run: no anchor
    CHECK(num({"18291417776317"}).is_null());                // misread T without the keyword
    CHECK(num({"XT8291417776317"}).is_null());               // T inside a word
    J two = registration_fallback({"T8291417776317", "T6398259791907"});
    CHECK(two.at("number").is_null());
    CHECK(two.at("candidates").size() == 2);
    J bad = registration_fallback({"登録番号 T9291417776317"});
    CHECK(bad.at("number").is_null());
    REQUIRE(bad.at("candidates").size() == 1);
    CHECK(bad.at("candidates")[0].at("check_digit") == false);
}

TEST_CASE("registration: extract fills a null answer by code, never overrides the model, option off") {
    chobo_t* h = nullptr;
    REQUIRE(chobo_open("{}", &h) == CHOBO_OK);
    J ls = lines_with("登録番号 T8-2914-1777-6317");
    J given = extract(h, ls, answer(kNum));  // the model read it
    CHECK(given.at("registration_number_source") == "model");
    CHECK(given.at("registration_line").is_null());
    CHECK(given.at("registration_candidates").empty());

    J filled = extract(h, ls, answer(nullptr));  // the model left it null: code fills it from line 2
    CHECK(filled.at("registration_number_source") == "code");
    CHECK(filled.at("registration_line") == 2);
    CHECK(filled.at("receipt").at("registration_number") == kNum);
    CHECK(filled.at("check").at("checks") == given.at("check").at("checks"));  // printed on its line: same checks
    CHECK(filled.at("check").at("checks").at("registration_format") == true);
    CHECK(filled.at("decision") == given.at("decision"));

    J other = extract(h, ls, answer("T6398259791907"));  // a non-null model answer is never replaced
    CHECK(other.at("registration_number_source") == "model");
    CHECK(other.at("receipt").at("registration_number") == "T6398259791907");

    J off = extract(h, ls, answer(nullptr), {{"registration_fallback", false}});
    CHECK(off.at("registration_number_source").is_null());
    CHECK(off.at("receipt").at("registration_number").is_null());

    J none = extract(h, lines_with("登録番号 T9291417776317"), answer(nullptr));  // fails the check digit
    CHECK(none.at("registration_number_source").is_null());
    CHECK(none.at("receipt").at("registration_number").is_null());
    REQUIRE(none.at("registration_candidates").size() == 1);
    CHECK(none.at("registration_candidates")[0].at("check_digit") == false);

    std::string joined;  // the OCR text as one string: lines split at "\n"
    for (const auto& l : lines_with("T8291417776317")) joined += (joined.empty() ? "" : "\n") + l.get<std::string>();
    J text = extract(h, J(joined), answer(nullptr));
    CHECK(text.at("registration_number_source") == "code");
    CHECK(text.at("registration_line") == 2);

    J objs = J::array();  // lines as {"text": …} objects
    for (const auto& l : ls) objs.push_back({{"text", l}});
    CHECK(extract(h, objs, answer(nullptr)).at("registration_line") == 2);
    chobo_close(h);
}

TEST_CASE("extract replay: an off-schema content fails every check, with or without the registration post-step") {
    // the replayed content is checked with the parser-mode receipt schema (no date_text): an extra key is a
    // schema error, every check is then false (as in the baseline core); the post-step does not change that
    chobo_t* h = nullptr;
    REQUIRE(chobo_open("{}", &h) == CHOBO_OK);
    J ls = lines_with("登録番号 T8291417776317");
    for (bool fallback : {true, false}) {
        CAPTURE(fallback);
        J opts = {{"registration_fallback", fallback}};
        J ok = extract(h, ls, answer(nullptr), opts);
        CHECK(ok.at("check").at("schema_errors").empty());
        J dated = answer(nullptr);
        dated["date_text"] = "2026年12月01日";
        J bad = extract(h, ls, dated, opts);
        CHECK(bad.at("decision") == "ask");
        CHECK(bad.at("check").at("schema_errors") == J::array({":additionalProperties"}));
        CHECK(bad.at("reasons").size() >= 12);
        CHECK(bad.at("registration_number_source") == (fallback ? J("code") : J(nullptr)));
    }
    chobo_close(h);
}
