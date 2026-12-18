#include <doctest/doctest.h>

#include <cstring>
#include <string>

#include <nlohmann/json.hpp>

#include "chobo.h"

TEST_CASE("version, spec hash, handle lifecycle") {
    auto v = nlohmann::json::parse(chobo_version());
    CHECK(v["core"].is_string());
    CHECK(v["unicode"] == "15.0.0");
    CHECK(std::strlen(chobo_spec_hash()) == 64);
    chobo_t* h = nullptr;
    REQUIRE(chobo_open("{\"threads\": 2}", &h) == CHOBO_OK);
    REQUIRE(h != nullptr);
    chobo_close(h);
    chobo_close(nullptr);
    CHECK(chobo_open("[1]", &h) == CHOBO_ERR_INVALID_INPUT);
    CHECK(h == nullptr);
    CHECK(chobo_open("{", &h) == CHOBO_ERR_INVALID_INPUT);
    CHECK(chobo_open("{}", nullptr) == CHOBO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("unimplemented functions report a clear error") {
    chobo_t* h = nullptr;
    REQUIRE(chobo_open(nullptr, &h) == CHOBO_OK);
    char* out = reinterpret_cast<char*>(1);
    CHECK(chobo_ocr(h, "{}", &out) == CHOBO_ERR_UNIMPLEMENTED);
    CHECK(out == nullptr);
    auto e = nlohmann::json::parse(chobo_last_error(h));
    CHECK(e["code"] == "unimplemented");
    CHECK(e["status"] == CHOBO_ERR_UNIMPLEMENTED);
    CHECK(std::string(e["message"]).find("chobo_ocr") != std::string::npos);
    bool with_llama = !nlohmann::json::parse(chobo_version())["llama_build"].is_null();
    // no model loaded: an extraction fails cleanly (no_model with llama, unimplemented without)
    out = reinterpret_cast<char*>(1);
    CHECK(chobo_extract(h, "[\"合計 ¥100\"]", R"({"today":"2026-12-10"})", &out) ==
          (with_llama ? CHOBO_ERR_INVALID_ARGUMENT : CHOBO_ERR_UNIMPLEMENTED));
    CHECK(out == nullptr);
    // the request is built without a model (dry run)
    CHECK(chobo_extract(h, "[\"合計 ¥100\"]", R"({"dry_run":true})", &out) == CHOBO_OK);
    CHECK(std::string(out).find("OCR text:\\n合計 ¥100") != std::string::npos);
    chobo_free(out);
    out = reinterpret_cast<char*>(1);
    CHECK(chobo_check(h, "{}", "{}", &out) == CHOBO_ERR_INVALID_INPUT);  // no "text" / "today"
    CHECK(out == nullptr);
    CHECK(chobo_check(h, "{}", R"({"text":"","today":"2026-12-10"})", &out) == CHOBO_OK);
    chobo_free(out);
    CHECK(chobo_check(h, "{\"total\":1e3}", R"({"text":"","today":"2026-12-10"})", &out) == CHOBO_ERR_LIMIT);
    CHECK(chobo_tax(h, R"({"op":"tax_for","subtotal":999,"rate":8,"inclusive":false})", &out) == CHOBO_OK);
    CHECK(std::string(out) == "79");
    chobo_free(out);
    CHECK(chobo_model_load(h, "{}", nullptr, nullptr) == (with_llama ? CHOBO_ERR_INVALID_ARGUMENT : CHOBO_ERR_UNIMPLEMENTED));
    CHECK(chobo_model_load(h, R"({"model":"/nonexistent.gguf","model_sha256":"00"})", nullptr, nullptr) ==
          (with_llama ? CHOBO_ERR_INVALID_INPUT : CHOBO_ERR_UNIMPLEMENTED));
    CHECK(chobo_memory_pressure(h, 2) == CHOBO_OK);
    CHECK(chobo_memory_pressure(h, 9) == CHOBO_ERR_INVALID_ARGUMENT);
    CHECK(chobo_model_unload(nullptr) == CHOBO_ERR_INVALID_ARGUMENT);
    chobo_cancel(h);
    chobo_close(h);
}

TEST_CASE("chobo_dates: canonical output, errors never escape") {
    chobo_t* h = nullptr;
    REQUIRE(chobo_open(nullptr, &h) == CHOBO_OK);
    char* out = nullptr;
    REQUIRE(chobo_dates(h, R"({"op":"parse","text":"令和8年5月11日"})", &out) == CHOBO_OK);
    CHECK(std::string(out) == "\"2026-05-11\"");
    chobo_free(out);
    REQUIRE(chobo_dates(h, R"({"op":"find","lines":"日付 2026-05-11"})", &out) == CHOBO_OK);
    CHECK(std::string(out) == R"([{"context":"issue","iso":"2026-05-11","line":0,"text":"2026-05-11"}])");
    chobo_free(out);
    REQUIRE(chobo_dates(h, R"({"op":"parse","text":"Reİwa 8, January 15"})", &out) == CHOBO_OK);  // fixed slice 2
    CHECK(std::string(out) == "null");
    chobo_free(out);
    CHECK(chobo_dates(h, "not json", &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(chobo_dates(h, R"({"op":"receipt","lines":[],"scan_date":"2026-02-30"})", &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(chobo_dates(h, R"({"op":"nope"})", &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(out == nullptr);
    CHECK(chobo_dates(nullptr, "{}", &out) == CHOBO_ERR_INVALID_ARGUMENT);
    chobo_close(h);
}
