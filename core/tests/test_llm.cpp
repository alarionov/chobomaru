// Plumbing of the model runtime with a tiny random-weight test model (tools/testmodel/make_tiny_gguf.py):
// load, adapter switch, generation, streaming, cancel, saved prompt states (export / import / refusal),
// memory pressure. The text the tiny model writes is meaningless; only the mechanics are tested.
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <functional>
#include <string>
#include <thread>
#include <vector>

#include <sys/stat.h>
#include <unistd.h>

#include "chobo.h"
#include <doctest/doctest.h>
#include "llm/pipeline.h"
#include "llm/requests.h"
#include "llm/runtime.h"
#include "nlohmann/json.hpp"

using chobo::llm::OJ;
using chobo::llm::Runtime;
using chobo::llm::RuntimeError;
namespace fs = std::filesystem;

namespace {

std::string test_dir() {
    const char* d = std::getenv("CHOBO_TEST_MODEL_DIR");
    return d ? d : "";
}
bool have_model() { return !test_dir().empty() && fs::exists(test_dir() + "/tiny-llama.gguf"); }

chobo::llm::ModelConfig config(bool adapter = true) {
    chobo::llm::ModelConfig c;
    c.model_path = test_dir() + "/tiny-llama.gguf";
    c.n_ctx = 4096;
    c.n_threads = 2;
    if (adapter) c.adapter_path = test_dir() + "/tiny-lora.gguf";
    return c;
}

OJ chat_request(const std::string& user, int max_tokens = 8) {
    OJ msgs = OJ::array({{{"role", "system"}, {"content", "You are a test."}}, {{"role", "user"}, {"content", user}}});
    OJ p = chobo::llm::chat_payload(msgs, true);
    p["max_tokens"] = max_tokens;
    return p;
}

OJ extract_request(const std::string& line) {
    OJ p = chobo::llm::extract_payload(OJ::array({line}));
    p["max_tokens"] = 8;
    return p;
}

std::string tmpdir() {
    fs::path d = fs::temp_directory_path() / ("chobo-test-llm-" + std::to_string(::getpid()));
    fs::create_directories(d);
    return d.string();
}

int code_of(const std::function<void()>& f) {
    try {
        f();
    } catch (const RuntimeError& e) {
        return e.status;
    }
    return 0;
}

}  // namespace

TEST_CASE("llm: a given model_sha256 is trusted while size and mtime match, else re-hashed") {
    namespace fs = std::filesystem;
    std::string f = (fs::temp_directory_path() / ("chobo-hash-" + std::to_string(::getpid()) + ".bin")).string();
    {
        std::ofstream o(f, std::ios::binary);
        o << "weights";
    }
    struct stat sb {};
    REQUIRE(::stat(f.c_str(), &sb) == 0);
    std::string fake(64, 'a');
    using chobo::llm::ModelConfig;
    auto cfg = [&](int64_t size, int64_t mtime) {
        return ModelConfig::from_json({{"model", f}, {"model_sha256", fake}, {"model_size", size}, {"model_mtime", mtime}});
    };
    CHECK(cfg(int64_t(sb.st_size), int64_t(sb.st_mtime)).model_sha256 == fake);      // trusted: no hashing
    CHECK(cfg(int64_t(sb.st_size) + 1, int64_t(sb.st_mtime)).model_sha256.empty());  // changed: hashed at load
    CHECK(cfg(int64_t(sb.st_size), int64_t(sb.st_mtime) - 5).model_sha256.empty());
    CHECK(ModelConfig::from_json({{"model", f}, {"model_sha256", fake}}).model_sha256 == fake);  // as before
    fs::remove(f);
}

TEST_CASE("llm: config validation") {
    using chobo::llm::ModelConfig;
    CHECK(code_of([] { ModelConfig::from_json(chobo::J::object()); }) == CHOBO_ERR_INVALID_ARGUMENT);
    CHECK(code_of([] { ModelConfig::from_json({{"model", "x"}, {"load_mode", "bogus"}}); }) == CHOBO_ERR_INVALID_ARGUMENT);
    CHECK(code_of([] { ModelConfig::from_json({{"model", "x"}, {"n_ctx", 1}}); }) == CHOBO_ERR_INVALID_ARGUMENT);
    auto c = ModelConfig::from_json({{"model", "x"}});
    CHECK(c.repack == false);
    CHECK(c.load_mode == "mmap");
}

TEST_CASE("llm: generation, adapter switch, streaming, cancel" * doctest::skip(!have_model())) {
    Runtime rt;
    rt.load(config());
    REQUIRE(rt.loaded());
    auto m = rt.metrics();
    CHECK(m["adapter_loaded"] == true);
    CHECK(m["model_sha256"].get<std::string>().size() == 64);

    auto rendered = rt.render(chat_request("hello"));
    CHECK(rendered["tokens"].size() > 5);
    CHECK(rendered["prompt"].get<std::string>().find("hello") != std::string::npos);
    CHECK(!rt.render(extract_request("合計 ¥100"))["generation_settings"]["grammar"].get<std::string>().empty());  // JSON schema grammar

    std::string streamed;
    auto r1 = rt.run(chat_request("hello"), "chat", [&](const std::string& p) { streamed += p; });
    CHECK(r1.completion_tokens > 0);
    CHECK(r1.completion_tokens <= 8);
    CHECK(streamed == r1.generated_text);
    // deterministic at temperature 0, with the KV cache reused for the second call
    auto r2 = rt.run(chat_request("hello"), "chat", nullptr);
    CHECK(r2.generated_text == r1.generated_text);
    CHECK(r2.cached_tokens == r2.prompt_tokens - 1);

    // the adapter changes the weights: extract mode runs with it, chat without; a switch clears the cache
    auto e1 = rt.run(extract_request("合計 ¥100"), "extract", nullptr);
    CHECK(e1.cached_tokens == 0);
    CHECK(rt.metrics()["adapter_active"] == true);
    auto r3 = rt.run(chat_request("hello"), "chat", nullptr);
    CHECK(rt.metrics()["adapter_active"] == false);
    CHECK(r3.cached_tokens == 0);
    CHECK(r3.generated_text == r1.generated_text);

    // cancel from the token callback: CANCELLED, and the runtime stays usable
    int pieces = 0;
    CHECK(code_of([&] {
              rt.run(chat_request("hello", 64), "chat", [&](const std::string&) {
                  if (++pieces == 2) rt.cancel = true;
              });
          }) == CHOBO_CANCELLED);
    CHECK(rt.cancel == false);
    CHECK(rt.run(chat_request("hello"), "chat", nullptr).generated_text == r1.generated_text);
    // a cancel while nothing runs is ignored: it never reaches the next call (scoped cancel, 2026-12-13)
    rt.cancel = true;
    CHECK(rt.cancel == false);
    CHECK(rt.run(chat_request("hello"), "chat", nullptr).generated_text == r1.generated_text);
    // (a cancel inside a prompt decode, from another thread: "llm threads" tests below)
}

TEST_CASE("llm: saved prompt states, export / import / refusal, memory pressure" * doctest::skip(!have_model())) {
    std::string dir = tmpdir();
    Runtime rt;
    auto cfg = config();
    cfg.state_dir = dir;
    rt.load(cfg);
    OJ a = chat_request("A"), b = chat_request("B");
    OJ ea = extract_request("A"), eb = extract_request("B");
    rt.mode_prepare("chat", a, b);
    rt.mode_prepare("extract", ea, eb);
    auto st = rt.metrics()["states"];
    CHECK(st["chat"]["prefix_tokens"].get<int>() > 3);
    CHECK(st["extract"]["adapter"] == true);
    // the extract state was prepared last: a chat request restores the chat state
    auto base = rt.run(chat_request("hello"), "chat", nullptr);
    CHECK(base.state_restored);
    CHECK(base.cached_tokens == st["chat"]["prefix_tokens"].get<int>());

    std::string f = dir + "/chat.state";
    rt.mode_state_export("chat", f);
    CHECK(fs::file_size(f) > 100);

    // round trip in a fresh runtime: same output, restored from the file
    {
        Runtime rt2;
        rt2.load(cfg);
        rt2.mode_state_import("chat", f);
        auto r = rt2.run(chat_request("hello"), "chat", nullptr);
        CHECK(r.state_restored);
        CHECK(r.generated_text == base.generated_text);
        // refused: wrong mode, other adapter state
        CHECK(code_of([&] { rt2.mode_state_import("extract", f); }) == CHOBO_ERR_INVALID_INPUT);
    }
    // refused: another model (sha256), a corrupted blob, another llama build
    {
        auto c2 = cfg;
        c2.model_sha256 = std::string(64, '0');
        Runtime rt3;
        rt3.load(c2);
        CHECK(code_of([&] { rt3.mode_state_import("chat", f); }) == CHOBO_ERR_INVALID_INPUT);
    }
    {
        std::string data;
        {
            std::ifstream in(f, std::ios::binary);
            data.assign(std::istreambuf_iterator<char>(in), {});
        }
        std::string bad = data;
        bad[bad.size() - 10] ^= 1;
        std::ofstream(dir + "/bad.state", std::ios::binary) << bad;
        CHECK(code_of([&] { rt.mode_state_import("chat", dir + "/bad.state"); }) == CHOBO_ERR_INVALID_INPUT);
        std::string other = data;
        size_t pos = other.find("\"llama_build\":\"");
        REQUIRE(pos != std::string::npos);
        other[pos + 15] = other[pos + 15] == 'x' ? 'y' : 'x';
        std::ofstream(dir + "/build.state", std::ios::binary) << other;
        CHECK(code_of([&] { rt.mode_state_import("chat", dir + "/build.state"); }) == CHOBO_ERR_INVALID_INPUT);
        std::ofstream(dir + "/junk.state", std::ios::binary) << "not a state";
        CHECK(code_of([&] { rt.mode_state_import("chat", dir + "/junk.state"); }) == CHOBO_ERR_INVALID_INPUT);
    }
    // a different prefix (another system prompt) for the same mode is refused
    {
        OJ msgs = OJ::array({{{"role", "system"}, {"content", "Another system prompt."}}, {{"role", "user"}, {"content", "A"}}});
        OJ msgs2 = msgs;
        msgs2[1]["content"] = "B";
        Runtime rt4;
        rt4.load(cfg);
        rt4.mode_prepare("chat", chobo::llm::chat_payload(msgs, true), chobo::llm::chat_payload(msgs2, true));
        CHECK(code_of([&] { rt4.mode_state_import("chat", f); }) == CHOBO_ERR_INVALID_INPUT);
    }

    // memory pressure 1: states leave RAM (written to state_dir), restored from disk on use
    rt.memory_pressure(1);
    st = rt.metrics()["states"];
    CHECK(st["chat"]["in_ram_bytes"] == 0);
    CHECK(st["extract"]["in_ram_bytes"] == 0);
    auto r = rt.run(chat_request("hello"), "chat", nullptr);  // the KV cache still holds the last chat
    CHECK(r.cached_tokens == r.prompt_tokens - 1);
    CHECK(r.generated_text == base.generated_text);
    r = rt.run(extract_request("hello"), "extract", nullptr);  // adapter switch: the KV is cleared
    CHECK(r.state_restored);                                     // the extract state comes from disk
    r = rt.run(chat_request("hello"), "chat", nullptr);
    CHECK(r.state_restored);
    CHECK(r.generated_text == base.generated_text);
    // 2: adapter unloaded, reloaded by the next extraction
    rt.memory_pressure(2);
    CHECK(rt.metrics()["adapter_loaded"] == false);
    auto e = rt.run(extract_request("hello"), "extract", nullptr);
    CHECK(rt.metrics()["adapter_loaded"] == true);
    CHECK(e.state_restored);
    // 3: model unloaded, reloaded by the next request
    rt.memory_pressure(3);
    CHECK(rt.metrics()["loaded"] == false);
    r = rt.run(chat_request("hello"), "chat", nullptr);
    CHECK(rt.loaded());
    CHECK(r.state_restored);
    CHECK(r.generated_text == base.generated_text);
    fs::remove_all(dir);
}

TEST_CASE("llm: ABI chat turn and extract" * doctest::skip(!have_model())) {
    chobo_t* h = nullptr;
    REQUIRE(chobo_open("{}", &h) == CHOBO_OK);
    nlohmann::json cfg = {{"model", test_dir() + "/tiny-llama.gguf"}, {"adapter", test_dir() + "/tiny-lora.gguf"},
                          {"n_ctx", 4096}, {"n_threads", 2}};
    REQUIRE(chobo_model_load(h, cfg.dump().c_str(), nullptr, nullptr) == CHOBO_OK);
    char* out = nullptr;
    REQUIRE(chobo_mode_prepare(h, "chat") == CHOBO_OK);
    std::string streamed;
    auto cb = [](const char* p, int n, void* u) -> int {
        static_cast<std::string*>(u)->append(p, size_t(n));
        return 0;
    };
    nlohmann::json turn = {{"messages", {{{"role", "user"}, {"content", "hi"}}}}};
    REQUIRE(chobo_chat_turn(h, turn.dump().c_str(), cb, &streamed, &out) == CHOBO_OK);
    auto j = nlohmann::json::parse(out);
    chobo_free(out);
    CHECK(!streamed.empty());  // (generated_text may end in U+FFFD for a cut character; streamed text stops before)
    CHECK(j["generated_text"].get<std::string>().compare(0, streamed.size() / 2, streamed.substr(0, streamed.size() / 2)) == 0);
    CHECK(j["model_sha256"].get<std::string>().size() == 64);
    CHECK(j.contains("llama_build"));
    CHECK(j.contains("spec_hash"));
    // the callback cancels with a non-zero return
    auto stop = [](const char*, int, void*) -> int { return 1; };
    CHECK(chobo_chat_turn(h, turn.dump().c_str(), stop, nullptr, &out) == CHOBO_CANCELLED);
    CHECK(out == nullptr);
    // extract: the tiny model's reply is not valid receipt JSON -> ask
    int rc = chobo_extract(h, R"(["合計 ¥100"])", R"({"today":"2026-12-10"})", &out);
    INFO(std::string(chobo_last_error(h)));
    REQUIRE(rc == CHOBO_OK);
    j = nlohmann::json::parse(out);
    chobo_free(out);
    CHECK(j["decision"] == "ask");
    CHECK(j["model"]["usage"]["prompt_tokens"].get<int>() > 10);
    CHECK(j["adapter"] == "tiny-lora.gguf");  // an adapter is configured: extract runs with it (unchanged)
    CHECK(j["adapter_applied"] == true);
    CHECK(j["adapter_sha256"].get<std::string>().size() == 64);
    REQUIRE(chobo_metrics(h, &out) == CHOBO_OK);
    CHECK(nlohmann::json::parse(out)["counters"]["requests"].get<int>() >= 2);
    chobo_free(out);
    CHECK(chobo_memory_pressure(h, 3) == CHOBO_OK);
    CHECK(chobo_memory_pressure(h, 4) == CHOBO_ERR_INVALID_ARGUMENT);
    CHECK(chobo_model_unload(h) == CHOBO_OK);
    chobo_close(h);
}

TEST_CASE("llm: no adapter configured: extract runs on the base model and says so" * doctest::skip(!have_model())) {
    chobo_t* h = nullptr;
    REQUIRE(chobo_open("{}", &h) == CHOBO_OK);
    nlohmann::json cfg = {{"model", test_dir() + "/tiny-llama.gguf"}, {"n_ctx", 4096}, {"n_threads", 2}};
    REQUIRE(chobo_model_load(h, cfg.dump().c_str(), nullptr, nullptr) == CHOBO_OK);
    char* out = nullptr;
    REQUIRE(chobo_mode_prepare(h, "extract") == CHOBO_OK);  // the prefix state is made without an adapter
    int rc = chobo_extract(h, R"(["合計 ¥100"])", R"({"today":"2026-12-10"})", &out);
    INFO(std::string(chobo_last_error(h)));
    REQUIRE(rc == CHOBO_OK);
    auto j = nlohmann::json::parse(out);
    chobo_free(out);
    CHECK(j["adapter"].is_null());
    CHECK(j["adapter_applied"] == false);
    CHECK(j["adapter_sha256"].is_null());
    CHECK(j["model"]["usage"]["prompt_tokens"].get<int>() > 10);
    REQUIRE(chobo_metrics(h, &out) == CHOBO_OK);
    CHECK(nlohmann::json::parse(out)["counters"]["adapter_switches"] == 0);
    chobo_free(out);
    // a saved extract state of the base model is refused by a runtime that has an adapter (and vice versa)
    std::string path = (fs::temp_directory_path() / ("chobo-noadapter-" + std::to_string(::getpid()) + ".state")).string();
    {
        chobo::llm::Runtime rt;
        rt.load(config(false));
        rt.mode_prepare("extract", extract_request("a"), extract_request("b"));
        rt.run(extract_request("hello"), "extract", nullptr);
        CHECK(rt.identity()["adapter_applied"] == false);
        rt.mode_state_export("extract", path);
    }
    {
        chobo::llm::Runtime rt;
        rt.load(config(true));
        CHECK_THROWS(rt.mode_state_import("extract", path));
        rt.run(extract_request("hello"), "extract", nullptr);
        CHECK(rt.identity()["adapter_applied"] == true);
        rt.run(chat_request("hi"), "chat", nullptr);
        CHECK(rt.identity()["adapter_applied"] == false);
    }
    fs::remove(path);
    // asking for an adapter that cannot load stays an error
    chobo_t* h2 = nullptr;
    REQUIRE(chobo_open("{}", &h2) == CHOBO_OK);
    nlohmann::json bad = {{"model", test_dir() + "/tiny-llama.gguf"}, {"adapter", test_dir() + "/missing-lora.gguf"}, {"n_ctx", 4096}};
    CHECK(chobo_model_load(h2, bad.dump().c_str(), nullptr, nullptr) != CHOBO_OK);
    chobo_close(h2);
    CHECK(chobo_model_unload(h) == CHOBO_OK);
    chobo_close(h);
}

// tiny-swa.gguf (tools/testmodel/make_tiny_swa_gguf.py): gemma2 architecture, sliding window 16
bool have_swa_model() { return !test_dir().empty() && fs::exists(test_dir() + "/tiny-swa.gguf"); }

TEST_CASE("llm: sliding window: after a long request the mode's saved prefix is restored" * doctest::skip(!have_swa_model())) {
    auto cfg = [] {
        chobo::llm::ModelConfig c;
        c.model_path = test_dir() + "/tiny-swa.gguf";
        c.n_ctx = 4096;
        c.n_batch = 32;
        c.n_ubatch = 32;
        c.n_threads = 2;
        return c;
    };
    std::string long_line;
    for (int i = 0; i < 60; ++i) long_line += "牛乳 ¥" + std::to_string(100 + i) + " ";
    chobo::llm::TurnResult cold;
    {
        chobo::llm::Runtime rt;  // reference: the short request on a fresh runtime, no reuse
        auto c = cfg();
        c.cache_prompt = false;
        rt.load(c);
        cold = rt.run(extract_request("合計 ¥100"), "extract", nullptr);
        CHECK(cold.cached_tokens == 0);
    }
    chobo::llm::Runtime rt;
    rt.load(cfg());
    rt.mode_prepare("extract", extract_request("A"), extract_request("B"));
    auto first = rt.run(extract_request("合計 ¥5"), "extract", nullptr);  // the prepared prefix is in the KV
    const int prefix = first.cached_tokens;
    REQUIRE(prefix > 32);  // longer than the window: the window matters
    auto lng = rt.run(extract_request(long_line), "extract", nullptr);
    CHECK(lng.prompt_tokens > prefix + 200);
    CHECK(lng.cached_tokens == prefix);
    // the KV now shares exactly the prefix with the next request, but the window has slid past it:
    // the saved prefix state must be restored instead of decoding the whole prompt again
    auto r = rt.run(extract_request("合計 ¥100"), "extract", nullptr);
    CHECK(r.cached_tokens == prefix);
    CHECK(r.state_restored);
    CHECK(r.content == cold.content);
    CHECK(r.tokens == cold.tokens);
}

TEST_CASE("llm: timings: generation profile every 50 tokens, sampling vs decode, prompt batches" * doctest::skip(!have_model())) {
    chobo::llm::Runtime rt;
    auto c = config(false);
    c.n_batch = 32;
    c.n_ubatch = 32;
    rt.load(c);
    auto r = rt.run(chat_request("hello", 120), "chat", nullptr);
    REQUIRE(r.completion_tokens > 0);
    REQUIRE(!r.gen_profile.empty());
    CHECK(r.gen_profile.back().n == r.completion_tokens);
    for (size_t i = 0; i + 1 < r.gen_profile.size(); ++i) {
        CHECK(r.gen_profile[i].n == int(50 * (i + 1)));
        CHECK(r.gen_profile[i].ms <= r.gen_profile[i + 1].ms);
    }
    CHECK(r.sample_ms + r.decode_ms <= r.gen_ms + 1e-6);
    CHECK(r.prompt_batches_ms.size() == size_t((r.prompt_tokens - r.cached_tokens + 31) / 32));
    nlohmann::json j = chobo::llm::turn_json(r);
    CHECK(j["timings"]["gen_profile"].back()["n"] == r.completion_tokens);
    CHECK(j["timings"].contains("prompt_batches_ms"));
    CHECK(j["timings"].contains("sample_ms"));
}

TEST_CASE("llm: cache_prompt false gives the same text without KV reuse" * doctest::skip(!have_model())) {
    Runtime rt;
    auto c = config();
    c.cache_prompt = false;
    rt.load(c);
    auto a = rt.run(chat_request("hello"), "chat", nullptr);
    auto b = rt.run(chat_request("hello"), "chat", nullptr);
    CHECK(b.cached_tokens == 0);
    CHECK(a.generated_text == b.generated_text);
}

// ------------------------------------------------------------------ chat with the caller's tools (Gemma 4)
// tiny-gemma4.gguf: the tiny model with the chat template of the real Gemma 4 E2B GGUF
// (tools/testmodel/make_tiny_gemma4_gguf.py); gemma4-render-ref.json: llama-server b13132's /apply-template
// for the cases of tests/cases/llm/tool_roundtrip.json (tools/testmodel/render_reference.py).
namespace {
bool have_gemma4() {
    return !test_dir().empty() && fs::exists(test_dir() + "/tiny-gemma4.gguf") && fs::exists(test_dir() + "/gemma4-render-ref.json");
}
OJ read_json(const std::string& path) {
    std::ifstream f(path);
    return OJ::parse(f);
}
chobo::llm::ModelConfig gemma4_config() {
    chobo::llm::ModelConfig c;
    c.model_path = test_dir() + "/tiny-gemma4.gguf";
    c.n_ctx = 4096;
    c.n_threads = 2;
    return c;
}
}  // namespace

TEST_CASE("llm: tool results render through the Gemma 4 template exactly as llama-server" * doctest::skip(!have_gemma4())) {
    OJ spec = read_json(std::string(CHOBO_TEST_CASES_DIR) + "/llm/tool_roundtrip.json");
    OJ ref = read_json(test_dir() + "/gemma4-render-ref.json");
    Runtime rt;
    rt.load(gemma4_config());
    REQUIRE(spec["cases"].size() == ref["cases"].size());
    for (const auto& c : spec["cases"]) {
        const std::string name = c["name"];
        INFO(name);
        OJ body{{"messages", c["messages"]}, {"tools", spec["tools"]}};
        if (c.contains("chat_template_kwargs")) body["chat_template_kwargs"] = c["chat_template_kwargs"];
        std::string got = rt.render(body)["prompt"];
        CHECK(got == ref["cases"][name].get<std::string>());
        // the results are in the prompt: each tool result follows its call, under the call's function name
        CHECK(got.find("<|tool_response>response:") != std::string::npos);
    }
}

TEST_CASE("llm: Gemma 4 tool calls parse with stable ids; content streaming hides tool-call syntax" * doctest::skip(!have_gemma4())) {
    OJ spec = read_json(std::string(CHOBO_TEST_CASES_DIR) + "/llm/tool_roundtrip.json");
    Runtime rt;
    rt.load(gemma4_config());
    OJ msgs = OJ::array({{{"role", "system"}, {"content", "家計簿"}}, {{"role", "user"}, {"content", "今月は？"}}});
    OJ body = chobo::llm::chat_payload(msgs, false, spec["tools"], OJ());
    CHECK(body["tools"] == spec["tools"]);
    CHECK(!body.contains("tool_choice"));
    // the reply text the model writes for two calls (the Gemma 4 call syntax, as rendered back above)
    const std::string reply =
        "<|tool_call>call:month_total{month:<|\"|>2026-11<|\"|>}<tool_call|>"
        "<|tool_call>call:month_total{month:<|\"|>2026-12<|\"|>}<tool_call|>";
    auto r = rt.parse(body, reply);
    INFO(r.parse_error);
    REQUIRE(r.tool_calls.size() == 2);
    CHECK(r.finish_reason == "tool_calls");
    CHECK(r.tool_calls[0]["name"] == "month_total");
    CHECK(nlohmann::json::parse(r.tool_calls[1]["arguments"].get<std::string>()) == nlohmann::json{{"month", "2026-12"}});
    std::string id0 = r.tool_calls[0]["id"], id1 = r.tool_calls[1]["id"];
    CHECK(id0.rfind("call_", 0) == 0);
    CHECK(id0 != id1);
    auto again = rt.parse(body, reply);  // the same turn: the same ids
    CHECK(again.tool_calls[0]["id"] == id0);
    CHECK(again.tool_calls[1]["id"] == id1);
    OJ other = body;
    other["messages"][1]["content"] = "先月は？";
    CHECK(rt.parse(other, reply).tool_calls[0]["id"] != id0);  // another conversation: another id
    // the round trip: the calls with their ids and the results render (tool name resolved by id)
    OJ back = body;
    OJ calls = OJ::array();
    for (const auto& tc : r.tool_calls)
        calls.push_back({{"id", tc["id"]}, {"type", "function"}, {"function", {{"name", tc["name"]}, {"arguments", tc["arguments"]}}}});
    back["messages"].push_back({{"role", "assistant"}, {"content", ""}, {"tool_calls", calls}});
    back["messages"].push_back({{"role", "tool"}, {"tool_call_id", id0}, {"content", "182340"}});
    back["messages"].push_back({{"role", "tool"}, {"tool_call_id", id1}, {"content", "95120"}});
    std::string prompt = rt.render(back)["prompt"];
    CHECK(prompt.find("<|tool_response>response:month_total{value:<|\"|>182340<|\"|>}<tool_response|>"
                      "<|tool_response>response:month_total{value:<|\"|>95120<|\"|>}<tool_response|>") != std::string::npos);
    // plain content parses as content
    auto t = rt.parse(body, "今月は95,120円です。");
    CHECK(t.content == "今月は95,120円です。");
    CHECK(t.tool_calls.empty());
    // streaming: content mode gives exactly the parsed content (none of the raw call text); raw mode all text
    for (int seed : {1, 2, 3, 4, 5}) {
        OJ b = body;
        b["seed"] = seed;
        b["max_tokens"] = 40;
        std::string raw, content;
        auto rr = rt.run(b, "chat", [&](const std::string& s) { raw += s; });
        auto rc = rt.run(b, "chat", [&](const std::string& s) { content += s; }, chobo::llm::StreamMode::content);
        CHECK(rr.generated_text == rc.generated_text);  // same seed, same text
        if (rc.parse_error.empty()) {
            CHECK(content == rc.content);
            CHECK(content.find("<|tool_call>") == std::string::npos);
        }
    }
}

TEST_CASE("llm: ABI chat with the caller's tools: the prepared prefix is theirs, its state is keyed by system + tools" *
          doctest::skip(!have_gemma4())) {
    OJ spec = read_json(std::string(CHOBO_TEST_CASES_DIR) + "/llm/tool_roundtrip.json");
    chobo_t* h = nullptr;
    REQUIRE(chobo_open("{}", &h) == CHOBO_OK);
    nlohmann::json cfg = {{"model", test_dir() + "/tiny-gemma4.gguf"}, {"n_ctx", 4096}, {"n_threads", 2}};
    REQUIRE(chobo_model_load(h, cfg.dump().c_str(), nullptr, nullptr) == CHOBO_OK);
    OJ system = OJ::array({{{"role", "system"}, {"content", "あなたは家計簿アシスタントです。"}}});
    OJ prep{{"mode", "chat"}, {"messages", system}, {"tools", spec["tools"]}, {"strict", false}};
    REQUIRE(chobo_mode_prepare(h, prep.dump().c_str()) == CHOBO_OK);
    char* out = nullptr;
    auto turn_of = [&](const OJ& tools) {
        OJ msgs = system;
        msgs.push_back({{"role", "user"}, {"content", "今月は？"}});
        OJ t{{"messages", msgs}, {"tools", tools}, {"strict", false}, {"stream", "content"}};
        REQUIRE(chobo_chat_turn(h, t.dump().c_str(), nullptr, nullptr, &out) == CHOBO_OK);
        auto j = nlohmann::json::parse(out);
        chobo_free(out);
        return j;
    };
    auto elsewhere = [&] {  // another prompt in the KV cache, so that only the saved state can serve the prefix
        OJ t{{"messages", OJ::array({{{"role", "user"}, {"content", "x"}}})}, {"tools", OJ::array()}, {"strict", false}};
        REQUIRE(chobo_chat_turn(h, t.dump().c_str(), nullptr, nullptr, &out) == CHOBO_OK);
        chobo_free(out);
    };
    elsewhere();
    auto j = turn_of(spec["tools"]);
    CHECK(j["state_restored"] == true);  // the app's prompt now starts with the prepared prefix
    CHECK(j["usage"]["cached_tokens"].get<int>() > 0);
    for (const auto& tc : j["tool_calls"]) CHECK(tc.contains("id"));
    // dry run: the caller's tools and tool_choice are in the request
    OJ dry{{"messages", system}, {"tools", spec["tools"]}, {"tool_choice", "required"}, {"strict", false}, {"dry_run", true}};
    REQUIRE(chobo_chat_turn(h, dry.dump().c_str(), nullptr, nullptr, &out) == CHOBO_OK);
    auto d = nlohmann::json::parse(out);
    chobo_free(out);
    CHECK(d["request"]["tools"] == nlohmann::json::parse(spec["tools"].dump()));
    CHECK(d["request"]["tool_choice"] == "required");
    // the state file is keyed: importing it for another tool set is refused and the prefix is rebuilt
    std::string dir = tmpdir(), path = dir + "/chat.state";
    REQUIRE(chobo_mode_state_export(h, "chat", path.c_str()) == CHOBO_OK);
    OJ fewer = OJ::array({spec["tools"][1]});
    OJ prep2{{"mode", "chat"}, {"messages", system}, {"tools", fewer}, {"strict", false}, {"state_file", path}};
    REQUIRE(chobo_mode_prepare(h, prep2.dump().c_str()) == CHOBO_OK);
    elsewhere();
    CHECK(turn_of(fewer)["state_restored"] == true);  // rebuilt for the new tools
    elsewhere();
    CHECK(turn_of(spec["tools"])["state_restored"] == false);  // the old tool set no longer matches the prefix
    {
        Runtime rt;
        rt.load(gemma4_config());
        CHECK(code_of([&] { rt.mode_state_import("chat", path, "chat:another-key"); }) == CHOBO_ERR_INVALID_INPUT);
    }
    fs::remove_all(dir);
    CHECK(chobo_model_unload(h) == CHOBO_OK);
    chobo_close(h);
}

TEST_CASE("llm: a Gemma 4 tool call generated as control tokens is a tool call, never streamed as content" *
          doctest::skip(!have_gemma4())) {
    // the reply the real E2B writes for a tool call: <|tool_call> and <tool_call|> are single control tokens.
    // Through the whole generation path (stop strings, special-token pieces, partial parsing, final parse).
    OJ spec = read_json(std::string(CHOBO_TEST_CASES_DIR) + "/llm/tool_roundtrip.json");
    Runtime rt;
    rt.load(gemma4_config());
    OJ msgs = OJ::array({{{"role", "system"}, {"content", "家計簿"}}, {{"role", "user"}, {"content", "今月は？"}}});
    OJ body{{"messages", msgs}, {"tools", spec["tools"]}, {"chat_template_kwargs", {{"enable_thinking", false}}}, {"max_tokens", 64}};
    const std::string call = "<|tool_call>call:month_total{month:<|\"|>2026-12<|\"|>}<tool_call|>";
    for (auto mode : {chobo::llm::StreamMode::content, chobo::llm::StreamMode::raw}) {
        std::string streamed;
        auto r = rt.run_reply(body, "chat", call, [&](const std::string& s) { streamed += s; }, mode);
        INFO(r.generated_text, " / ", r.parse_error);
        CHECK(r.generated_text == call);  // the control tokens are kept as text for the parser
        REQUIRE(r.tool_calls.size() == 1);
        CHECK(r.tool_calls[0]["name"] == "month_total");
        CHECK(r.content.empty());
        CHECK(r.finish_reason == "tool_calls");
        if (mode == chobo::llm::StreamMode::content) CHECK(streamed.empty());
        else CHECK(streamed == call);
    }
    // text, then a call: only the text is streamed in content mode
    std::string streamed;
    auto r = rt.run_reply(body, "chat", "確認します。" + call, [&](const std::string& s) { streamed += s; },
                          chobo::llm::StreamMode::content);
    REQUIRE(r.tool_calls.size() == 1);
    CHECK(streamed == r.content);
    CHECK(streamed.find("tool_call") == std::string::npos);
    // the python-style call the app saw is plain text for the template's parser (as llama-server)
    r = rt.run_reply(body, "chat", "month_total(month=\"2026-12\")", nullptr, chobo::llm::StreamMode::content);
    CHECK(r.tool_calls.empty());
    CHECK(r.content == "month_total(month=\"2026-12\")");
    // tool_call_recovery "bare_name": a call written without the opener (what E2B writes for ask_user) becomes a
    // call when the whole reply parses as calls of declared tools; never streamed as content
    const std::string bare = "month_total{month:<|\"|>2026-12<|\"|>}";
    r = rt.run_reply(body, "chat", bare, nullptr, chobo::llm::StreamMode::content);
    CHECK(r.tool_calls.empty());  // off by default: the reply stays text
    OJ rb = body;
    rb["tool_call_recovery"] = "bare_name";
    for (const std::string& reply : {bare, bare + "<tool_call|>", "  " + bare}) {
        streamed.clear();
        r = rt.run_reply(rb, "chat", reply, [&](const std::string& s) { streamed += s; }, chobo::llm::StreamMode::content);
        INFO(reply, " / ", r.parse_error);
        REQUIRE(r.tool_calls.size() == 1);
        CHECK(r.tool_calls[0]["name"] == "month_total");
        CHECK(r.tool_calls[0]["arguments"] == "{\"month\":\"2026-12\"}");
        CHECK(r.recovered_call);
        CHECK(r.content.empty());
        CHECK(streamed.empty());
    }
    // text that mentions a tool, an undeclared name, a call followed by text: text
    for (const std::string& reply : {std::string("month_totalは月の合計です。"), std::string("Use month_total{month:2026-12} to see it."),
                                     std::string("ask_user{question:<|\"|>何？<|\"|>}"), bare + " 以上です。"}) {
        streamed.clear();
        r = rt.run_reply(rb, "chat", reply, [&](const std::string& s) { streamed += s; }, chobo::llm::StreamMode::content);
        INFO(reply);
        CHECK(r.tool_calls.empty());
        CHECK_FALSE(r.recovered_call);
        CHECK(r.content == reply);
    }
}

TEST_CASE("llm: household chat template: system, tools with the caller's categories, today on the last user message") {
    OJ turn = OJ::parse(R"({"template":"household","categories":[{"id":"food","label":"食費"},{"id":"pets","label":"ペット"}],
        "today":"2026-12-12","messages":[{"role":"user","content":"前の質問"},{"role":"assistant","content":"はい"},
        {"role":"user","content":"今月いくら？"}]})");
    OJ p = chobo::llm::template_payload(turn);
    REQUIRE(p["messages"].size() == 4);
    CHECK(p["messages"][0]["role"] == "system");
    CHECK(p["messages"][0]["content"].get<std::string>().find("Rules:") != std::string::npos);  // strict by default
    CHECK(p["messages"][1]["content"] == "前の質問");
    CHECK(p["messages"][3]["content"] == "Today is 2026-12-12 (Saturday).\n今月いくら？");
    std::vector<std::string> names;
    for (const auto& t : p["tools"]) names.push_back(t["function"]["name"]);
    CHECK(names == std::vector<std::string>{"get_period_summary", "get_app_status", "add_manual_entry", "propose_category_rule", "ask_user"});
    CHECK(p["tools"][1]["function"]["parameters"]["properties"].empty());  // get_app_status: no arguments
    const OJ& cat = p["tools"][2]["function"]["parameters"]["properties"]["category"];
    CHECK(cat["enum"] == OJ::array({"food", "pets"}));
    CHECK(cat["description"].get<std::string>().find("food=食費, pets=ペット") != std::string::npos);
    CHECK(!p.contains("tool_choice"));
    CHECK(p["chat_template_kwargs"]["enable_thinking"] == false);
    // the rule tool: category required, with "new" for a category to create; dropped from the model's call
    const OJ& rule = p["tools"][3]["function"]["parameters"];
    CHECK(rule["properties"]["category"]["enum"] == OJ::array({"food", "pets", "new"}));
    chobo::J calls = chobo::J::array({{{"id", "c1"}, {"name", "propose_category_rule"},
                                       {"arguments", R"({"category":"new","new_category_label":"プロテイン代","op":"add"})"}},
                                      {{"id", "c2"}, {"name", "propose_category_rule"}, {"arguments", R"({"category":"food","op":"add"})"}}});
    chobo::J fixed = chobo::llm::template_calls(turn, calls);
    CHECK(fixed[0]["arguments"] == R"({"new_category_label":"プロテイン代","op":"add"})");
    CHECK(fixed[1]["arguments"] == R"({"category":"food","op":"add"})");
    // the system message and tools do not depend on the date or the conversation (the prepared prefix)
    OJ other = turn;
    other["today"] = "2027-01-05";
    other["messages"] = OJ::array({{{"role", "user"}, {"content", "x"}}});
    OJ q = chobo::llm::template_payload(other);
    CHECK(q["messages"][0] == p["messages"][0]);
    CHECK(q["tools"] == p["tools"]);
    CHECK(q["messages"][1]["content"] == "Today is 2027-01-05 (Tuesday).\nx");
    // refusals: a system message, no categories, an unknown template
    OJ bad = turn;
    bad["messages"].push_back({{"role", "system"}, {"content", "x"}});
    CHECK_THROWS(chobo::llm::template_payload(bad));
    bad = turn;
    bad["categories"] = OJ::array();
    CHECK_THROWS(chobo::llm::template_payload(bad));
    bad = turn;
    bad["template"] = "nope";
    CHECK_THROWS(chobo::llm::template_payload(bad));
}

TEST_CASE("llm: household chat template: reply_language hint; ja, absent and unknown give today's prompt") {
    OJ turn = OJ::parse(R"({"template":"household","categories":[{"id":"food","label":"食費"}],"today":"2026-12-12",
        "messages":[{"role":"user","content":"How much did I spend?"}]})");
    const std::string base = chobo::llm::template_payload(turn).dump();
    OJ en = turn;
    en["reply_language"] = "en";
    OJ pe = chobo::llm::template_payload(en);
    CHECK(pe["messages"][1]["content"] == "Today is 2026-12-12 (Saturday). Reply in English.\nHow much did I spend?");
    OJ pb = chobo::llm::template_payload(turn);
    CHECK(pe["messages"][0] == pb["messages"][0]);  // system and tools (the saved-state key and the cached prefix)
    CHECK(pe["tools"] == pb["tools"]);
    for (OJ lang : {OJ("ja"), OJ("fr"), OJ(nullptr), OJ(3)}) {  // empty hint: byte-identical to no field
        OJ t = turn;
        t["reply_language"] = lang;
        CHECK(chobo::llm::template_payload(t).dump() == base);
    }
    CHECK(OJ::parse(base)["messages"][1]["content"] == "Today is 2026-12-12 (Saturday).\nHow much did I spend?");
}

TEST_CASE("llm: tool_opener grammar: a call must open with the opener token, text may not start like a call" *
          doctest::skip(!have_gemma4())) {
    Runtime rt;
    rt.load(gemma4_config());
    OJ turn = OJ::parse(R"({"template":"household","categories":[{"id":"food","label":"食費"}],"today":"2026-12-12",
        "messages":[{"role":"user","content":"今月いくら？"}],"tool_opener":"grammar"})");
    OJ p = chobo::llm::template_payload(turn);
    std::string g = rt.render(p)["generation_settings"]["grammar"];
    INFO(g.substr(0, 400));
    CHECK(g.find("(<[32006]> tool-calls-rest | free)\nfree ::= | [^a-z`] trigger\n") != std::string::npos);
    // through generation: a call with the opener parses; a reply starting like a bare call is refused by the
    // grammar (the forced tokens are checked by the sampler only when sampled, so this is the render check)
    auto r = rt.run_reply(p, "chat", "<|tool_call>call:get_period_summary{period:<|\"|>this_month<|\"|>}<tool_call|>", nullptr);
    REQUIRE(r.tool_calls.size() == 1);
    CHECK(r.tool_calls[0]["name"] == "get_period_summary");
    auto s = rt.run(p, "chat", nullptr);  // the tiny model samples under the grammar without failing
    CHECK(s.parse_error.empty());
}

TEST_CASE("llm: extract format bare: grammar from the first token, compact JSON, no thought or fence" *
          doctest::skip(!have_gemma4())) {
    Runtime rt;
    rt.load(gemma4_config());
    OJ fenced = chobo::llm::extract_payload(OJ::array({"スーパーA", "合計 ¥198"}));
    OJ bare = fenced;
    bare["chobo_format"] = "bare";
    std::string gf = rt.render(fenced)["generation_settings"]["grammar"];
    std::string gb = rt.render(bare)["generation_settings"]["grammar"];
    // the default keeps llama-server's grammar (optional thought channel, fence, free whitespace)
    CHECK(gf.find("\nroot ::= start (thought | )? \"```json\" space response-format-schema space \"```\"") != std::string::npos);
    CHECK(gb.find("\nroot ::= (<[32002]> <[") != std::string::npos);
    CHECK(gb.find("]>)? response-format-schema\n") != std::string::npos);
    CHECK(gb.find("\nspace ::= | \" \"\n") != std::string::npos);
    CHECK(gb.find("```") == std::string::npos);
    CHECK(rt.render(bare)["prompt"] == rt.render(fenced)["prompt"]);  // same prompt (and saved state)
    // the reply is taken as it is; a fenced reply is accepted too
    const std::string json = R"({"merchant":"スーパーA","total":198})";
    auto r = rt.run_reply(bare, "extract", json, nullptr);
    CHECK(r.content == json);
    CHECK(r.parse_error.empty());
    r = rt.run_reply(bare, "extract", "```json\n" + json + "\n```", nullptr);
    CHECK(r.content == json);
    // the tiny model samples under the bare grammar: whatever it writes starts at "{"
    OJ small = bare;
    small["max_tokens"] = 24;
    auto s = rt.run(small, "extract", nullptr);
    CHECK(s.generated_text.rfind("{", 0) == 0);
}

TEST_CASE("llm: guard find_before_edit: propose_row_edit only after one found row or the user's answer") {
    OJ tmpl = read_json(std::string(CHOBO_TEST_CASES_DIR) + "/../../data/llm/household_chat_findedit.json");
    auto turn = [&](const std::string& msgs) {
        OJ t{{"template", tmpl}, {"categories", OJ::array({{{"id", "food"}, {"label", "食費"}}})}, {"today", "2026-12-12"},
             {"messages", OJ::parse(msgs)}};
        return chobo::llm::template_payload(t);
    };
    auto allowed = [](const OJ& p) { return !p.contains("chobo_grammar_tools"); };
    const std::string user = R"({"role":"user","content":"昨日のサクラマートは3000円"})";
    auto call = [](const std::string& id) {
        return R"({"role":"assistant","content":"","tool_calls":[{"id":")" + id + R"(","type":"function","function":{"name":"find_rows","arguments":"{}"}}]})";
    };
    auto result = [](const std::string& id, int n) {
        std::string rows;
        for (int i = 1; i <= n; ++i) rows += std::string(i > 1 ? "," : "") + R"({\"ref\":\"r)" + std::to_string(i) + R"(\"})";
        return R"({"role":"tool","tool_call_id":")" + id + R"(","content":"{\"rows\":[)" + rows + R"(],\"total_matches\":)" + std::to_string(n) + "}\"}";
    };
    OJ p = turn("[" + user + "]");  // no search yet: no proposal
    CHECK_FALSE(allowed(p));
    CHECK(std::find(p["chobo_grammar_tools"].begin(), p["chobo_grammar_tools"].end(), "find_rows") != p["chobo_grammar_tools"].end());
    CHECK(std::find(p["chobo_grammar_tools"].begin(), p["chobo_grammar_tools"].end(), "propose_row_edit") == p["chobo_grammar_tools"].end());
    CHECK(p["tools"].size() == 8);  // the prompt keeps every tool
    CHECK(allowed(turn("[" + user + "," + call("c1") + "," + result("c1", 1) + "]")));
    CHECK_FALSE(allowed(turn("[" + user + "," + call("c1") + "," + result("c1", 2) + "]")));
    CHECK_FALSE(allowed(turn("[" + user + "," + call("c1") + "," + result("c1", 0) + "]")));
    // two rows shown, then the user picks one
    CHECK(allowed(turn("[" + user + "," + call("c1") + "," + result("c1", 2) + R"(,{"role":"assistant","content":"どちら？"},)" + user + "]")));
    // the shipped template has no guard
    OJ plain{{"template", "household"}, {"categories", OJ::array({{{"id", "food"}, {"label", "食費"}}})}, {"today", "2026-12-12"},
             {"messages", OJ::parse("[" + user + "]")}};
    CHECK_FALSE(chobo::llm::template_payload(plain).contains("chobo_grammar_tools"));
}

// ------------------------------------------------------------------------------------------ threads and cancel
// docs/llm-runtime.md "Threads and cancel": chobo_cancel from another thread stops a running mode_prepare (prefix
// decode) within ~100 ms; a cancelled prepare leaves no saved state and no set cancel flag; a store handle used
// on another thread while the model decodes shares nothing with it but thread-safe process state.

namespace {

struct Abi {  // a chobo_t with the tiny model; the calls REQUIRE success unless the status is asked for
    chobo_t* h = nullptr;
    explicit Abi(const nlohmann::json& extra = nlohmann::json::object()) {
        REQUIRE(chobo_open("{}", &h) == CHOBO_OK);
        nlohmann::json cfg = {{"model", test_dir() + "/tiny-llama.gguf"}, {"adapter", test_dir() + "/tiny-lora.gguf"},
                              {"n_ctx", 4096}, {"n_threads", 2}};
        cfg.update(extra);
        if (cfg.contains("adapter") && cfg["adapter"].is_null()) cfg.erase("adapter");
        REQUIRE(chobo_model_load(h, cfg.dump().c_str(), nullptr, nullptr) == CHOBO_OK);
    }
    ~Abi() { chobo_close(h); }
    Abi(const Abi&) = delete;
    Abi& operator=(const Abi&) = delete;
    nlohmann::json take(int rc, char* out, int want = CHOBO_OK) {
        INFO(std::string(chobo_last_error(h)));
        REQUIRE(rc == want);
        nlohmann::json j = out ? nlohmann::json::parse(out) : nlohmann::json();
        chobo_free(out);
        return j;
    }
    nlohmann::json metrics() {
        char* out = nullptr;
        int rc = chobo_metrics(h, &out);  // (before reading out)
        return take(rc, out);
    }
    std::string chat(const std::string& turn) {
        char* out = nullptr;
        int rc = chobo_chat_turn(h, turn.c_str(), nullptr, nullptr, &out);
        auto j = take(rc, out);
        INFO(j.dump().substr(0, 2000));
        REQUIRE(j["generated_text"].is_string());
        return j["generated_text"].get<std::string>();
    }
    std::string extract() {
        char* out = nullptr;
        int rc = chobo_extract(h, R"(["合計 ¥100"])", R"({"today":"2026-12-10"})", &out);
        auto j = take(rc, out);
        INFO(j.dump().substr(0, 2000));
        REQUIRE(j["model"]["generated_text"].is_string());
        return j["model"]["generated_text"].get<std::string>();
    }
};

// a chat prefix long enough that its decode takes a few hundred ms on the tiny model (about 3600 tokens)
int kRules = std::getenv("CHOBO_TEST_RULES") ? std::atoi(std::getenv("CHOBO_TEST_RULES")) : 120;
nlohmann::json long_system(const std::string& tag = "") {
    std::string s = "You keep a household book." + tag;
    for (int i = 0; i < kRules; ++i) s += " Rule " + std::to_string(i) + ": write amounts in yen.";
    return nlohmann::json::array({{{"role", "system"}, {"content", s}}});
}
std::string prepare_doc(const nlohmann::json& system) { return nlohmann::json{{"mode", "chat"}, {"messages", system}}.dump(); }
// turns as {"request": body} with a small max_tokens (the built-in chat request allows 512)
// (key order kept: the template renders the tools as given)
std::string as_turn(OJ body) {
    body["max_tokens"] = 8;
    return "{\"request\":" + body.dump() + "}";
}
std::string short_turn() { return as_turn(chat_request("hi")); }
std::string long_turn(const nlohmann::json& system) {
    OJ m = OJ::parse(system.dump());
    m.push_back({{"role", "user"}, {"content", "hi"}});
    return as_turn(chobo::llm::chat_payload(m, true));
}

using SteadyClock = std::chrono::steady_clock;
double ms_between(SteadyClock::time_point a, SteadyClock::time_point b) { return std::chrono::duration<double, std::milli>(b - a).count(); }

// mode_prepare on a worker thread, chobo_cancel from this thread after `after_ms`; returns the status and the
// time from the chobo_cancel call to the return of mode_prepare
std::pair<int, double> cancel_prepare_after(chobo_t* h, const std::string& doc, double after_ms) {
    std::atomic<int> rc{-1};
    SteadyClock::time_point returned;
    std::thread worker([&] {
        rc = chobo_mode_prepare(h, doc.c_str());
        returned = SteadyClock::now();
    });
    std::this_thread::sleep_for(std::chrono::microseconds(int64_t(after_ms * 1000)));
    auto cancelled = SteadyClock::now();
    chobo_cancel(h);
    worker.join();
    return {rc.load(), ms_between(cancelled, returned)};
}

// the fastest of 3 uncancelled prepares of `doc` on fresh handles
double prepare_ms(const nlohmann::json& extra, const std::string& doc);

long rss_kb() {
    std::ifstream f("/proc/self/statm");
    long pages = 0, resident = 0;
    f >> pages >> resident;
    return resident * (::sysconf(_SC_PAGESIZE) / 1024);
}

}  // namespace

namespace {
double prepare_ms(const nlohmann::json& extra, const std::string& doc) {
    double best = 1e18;
    for (int i = 0; i < 3; ++i) {
        Abi f(extra);
        auto t0 = SteadyClock::now();
        REQUIRE(chobo_mode_prepare(f.h, doc.c_str()) == CHOBO_OK);
        best = std::min(best, ms_between(t0, SteadyClock::now()));
    }
    return best;
}
}  // namespace

TEST_CASE("llm threads: chobo_cancel from another thread stops a running mode_prepare within 100 ms" *
          doctest::skip(!have_model())) {
    // CHOBO_TEST_CANCEL_MODEL=<gguf>: the same measurement on a real model (no adapter, 4 threads); manual runs only
    const char* real = std::getenv("CHOBO_TEST_CANCEL_MODEL");
    nlohmann::json extra = real ? nlohmann::json{{"model", real}, {"adapter", nullptr}, {"n_threads", 4}} : nlohmann::json::object();
    if (std::getenv("CHOBO_TEST_CANCEL_UBATCH")) extra["n_ubatch"] = std::atoi(std::getenv("CHOBO_TEST_CANCEL_UBATCH"));
    Abi m(extra);
    const std::string doc = prepare_doc(long_system());
    // the uncancelled prepare: its duration (the fastest of 3: a cancel at a fraction of it lands inside the decode
    // also when one measurement was slowed by other load on the machine)
    const double full_ms = prepare_ms(extra, doc);
    REQUIRE(chobo_mode_prepare(m.h, doc.c_str()) == CHOBO_OK);
    const int prefix = m.metrics()["states"]["chat"]["prefix_tokens"].get<int>();
    MESSAGE("uncancelled prepare: " << prefix << " tokens in " << full_ms << " ms");
    REQUIRE(full_ms > 60);  // (else the decode is too short to cancel in its middle)

    std::vector<double> lat;
    int missed = 0;
    const int runs = std::getenv("CHOBO_TEST_CANCEL_RUNS") ? std::atoi(std::getenv("CHOBO_TEST_CANCEL_RUNS")) : 9;
    for (int run = 0; run < runs; ++run) {
        Abi fresh(extra);  // nothing cached: the whole prefix is decoded
        const double at = 0.2 + 0.4 * run / std::max(1, runs - 1);  // 20 % .. 60 % of the decode
        auto [rc, ms] = cancel_prepare_after(fresh.h, doc, full_ms * at);
        if (real) MESSAGE("cancel at " << int(at * 100) << " %: " << ms << " ms");
        CHECK((rc == CHOBO_CANCELLED || rc == CHOBO_OK));
        auto mt = fresh.metrics();
        CHECK(mt["counters"]["requests"].get<int>() == 0);
        if (rc != CHOBO_CANCELLED) {  // the decode ended before the cancel (a faster run than measured): no sample
            ++missed;
            continue;
        }
        lat.push_back(ms);
        CHECK(mt["states"].empty());                 // never saved
        CHECK(mt["kv_tokens"].get<int>() < prefix);  // stopped part-way
    }
    CHECK(missed <= runs / 3);
    REQUIRE(!lat.empty());
    std::sort(lat.begin(), lat.end());
    std::string all;
    for (double v : lat) all += " " + std::to_string(int(v * 10) / 10.0).substr(0, 6);
    MESSAGE("cancel latency over " << lat.size() << " runs: median " << lat[lat.size() / 2] << " ms, max " << lat.back() << " ms; all:" << all);
    CHECK(lat[lat.size() / 2] < 100);
    CHECK(lat.back() < 250);  // (headroom for a loaded test machine)
}

TEST_CASE("llm threads: after a cancelled mode_prepare nothing half-built remains" * doctest::skip(!have_model())) {
    std::string dir = tmpdir() + "/cancel-states";
    fs::create_directories(dir);
    const nlohmann::json sys = long_system();
    const std::string doc = prepare_doc(sys);
    // reference outputs from fresh handles: no prefix; and the long-system turn after a whole prepare
    std::string ref_chat, ref_extract, ref_long;
    double full_ms = 0;
    {
        Abi f;
        ref_chat = f.chat(short_turn());
        ref_extract = f.extract();
    }
    {
        Abi f;
        REQUIRE(chobo_mode_prepare(f.h, doc.c_str()) == CHOBO_OK);
        ref_long = f.chat(long_turn(sys));
    }
    full_ms = prepare_ms(nlohmann::json::object(), doc) * 2 / 3;  // (the cancels below land at a third of the decode)

    Abi m({{"state_dir", dir}});
    // 1. cancelled: no state, the flag is cleared, a request without a prefix gives the fresh handle's output
    REQUIRE(cancel_prepare_after(m.h, doc, full_ms / 2).first == CHOBO_CANCELLED);
    auto mt = m.metrics();
    CHECK(mt["states"].empty());
    CHECK(mt["counters"]["cancelled"].get<int>() == 0);  // (counts cancelled turns; a prepare is not a turn)
    CHECK(m.chat(short_turn()) == ref_chat);
    CHECK(m.extract() == ref_extract);
    // 2. cancelled again; the next prepare starts clean (regression: the flag stayed set and cancelled it at once)
    REQUIRE(cancel_prepare_after(m.h, doc, full_ms / 2).first == CHOBO_CANCELLED);
    REQUIRE(chobo_mode_prepare(m.h, doc.c_str()) == CHOBO_OK);
    mt = m.metrics();
    const int prefix = mt["states"]["chat"]["prefix_tokens"].get<int>();
    CHECK(prefix > 1000);
    CHECK(m.chat(long_turn(sys)) == ref_long);  // the state restored is the whole prefix, the fresh handle's
    // 3. a cancelled prepare of another prefix leaves the previous state as it was (never a half-built one)
    const int64_t ram = mt["states"]["chat"]["in_ram_bytes"].get<int64_t>();
    REQUIRE(cancel_prepare_after(m.h, prepare_doc(long_system(" Other.")), full_ms / 2).first == CHOBO_CANCELLED);
    mt = m.metrics();
    CHECK(mt["states"]["chat"]["prefix_tokens"].get<int>() == prefix);
    CHECK(mt["states"]["chat"]["in_ram_bytes"].get<int64_t>() == ram);
    CHECK(m.chat(long_turn(sys)) == ref_long);
    // 4. memory pressure writes only whole states: the one chat state, no file of the cancelled build
    REQUIRE(chobo_memory_pressure(m.h, 1) == CHOBO_OK);
    int files = 0;
    for (const auto& e : fs::directory_iterator(dir)) {
        ++files;
        CHECK(e.path().filename() == "chat.state");
    }
    CHECK(files == 1);
    CHECK(m.chat(long_turn(sys)) == ref_long);
    // 5. repeated cancel / prepare cycles do not grow the resident memory (rough: the KV and the state blob are
    // allocated once; a leak of one blob per cycle would be ~MBs)
    long rss0 = 0;
    for (int i = 0; i < 16; ++i) {
        CHECK(cancel_prepare_after(m.h, prepare_doc(long_system(" Cycle " + std::to_string(i % 2) + ".")), full_ms / 2).first ==
              CHOBO_CANCELLED);
        CHECK(chobo_mode_prepare(m.h, doc.c_str()) == CHOBO_OK);
        if (i == 3) rss0 = rss_kb();
    }
    long rss1 = rss_kb();
    MESSAGE("RSS after 4 cancel/prepare cycles: " << rss0 << " kB, after 16: " << rss1 << " kB; state blob " << ram << " bytes");
    CHECK(rss1 - rss0 < 16 * 1024);
    CHECK(m.chat(long_turn(sys)) == ref_long);
    fs::remove_all(dir);
}

namespace {

const char* kStoreSetup = R"({"op":"setup","book_start":"2027-01-01","category_set":{"id":"s","categories":[
  {"id":"food","label":"食費"},{"id":"dining_out","label":"外食費"},{"id":"other","label":"その他"}]},
  "payment_methods":[{"id":"cash","class":"cash","label":"現金"},{"id":"card","class":"credit_card","label":"カード"}],
  "budgets":[{"category":"food","monthly":30000,"from":"2027-01"}]})";

std::string store_manual(int i) {
    std::string id = "e" + std::to_string(i), date = "2027-01-" + std::string(i % 28 < 9 ? "0" : "") + std::to_string(i % 28 + 1);
    const char* cat = i % 3 == 0 ? "food" : i % 3 == 1 ? "dining_out" : "other";
    return R"({"event_id":")" + id + R"(","received":")" + date + R"(T12:00:00+09:00","source":"manual","rows":[{"row_id":")" + id +
           R"(","date":")" + date + R"(","category":")" + cat + R"(","amount_original":)" + std::to_string(100 + 37 * i) +
           R"(,"payment_method":"cash","store":"店)" + std::to_string(i % 5) + "\"}]}";
}

// one store session on ":memory:": setup, events, queries, undo, a refused event; every result in order
// (rc and document, or rc and the thread's last_error). Thread-local last_error is checked on the way.
std::vector<std::string> store_session(int events) {
    std::vector<std::string> log;
    chobo_store_t* s = nullptr;
    if (chobo_store_open(R"({"path":":memory:"})", &s) != CHOBO_OK) {
        log.push_back(std::string("open failed: ") + chobo_last_error(nullptr));
        return log;
    }
    auto rec = [&](int rc, char*& out) {  // out by reference: read after the call
        log.push_back(std::to_string(rc) + " " + (rc == CHOBO_OK ? std::string(out ? out : "") : std::string(chobo_last_error(nullptr))));
        chobo_free(out);
    };
    char* out = nullptr;
    rec(chobo_store_op(s, kStoreSetup, &out), out);
    for (int i = 0; i < events; ++i) {
        out = nullptr;
        rec(chobo_ledger_apply(s, store_manual(i).c_str(), &out), out);
        if (i % 7 == 6) {
            out = nullptr;
            rec(chobo_store_op(s, R"({"op":"undo"})", &out), out);
        }
        if (i % 5 == 4) {
            out = nullptr;
            rec(chobo_store_op(s, R"({"op":"rows"})", &out), out);
            out = nullptr;
            rec(chobo_ledger_period(s, R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})", &out), out);
        }
        if (i % 11 == 10) {  // refused: unknown category; then the same thread's last_error says so
            out = nullptr;
            rec(chobo_ledger_apply(s, R"({"event_id":"bad","received":"2027-01-03T00:00:00+09:00","source":"manual","rows":[{"row_id":"bad","date":"2027-01-03","category":"nosuch","amount_original":1,"payment_method":"cash","store":"x"}]})", &out), out);
        }
    }
    out = nullptr;
    rec(chobo_ledger_period(s, R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})", &out), out);
    chobo_store_close(s);
    return log;
}

}  // namespace

TEST_CASE("llm threads: a store handle on another thread while the model decodes" * doctest::skip(!have_model())) {
    const nlohmann::json sys = long_system();
    const std::string doc = prepare_doc(sys);
    constexpr int kEvents = 40;
    // single-threaded references
    const std::vector<std::string> ref_store = store_session(kEvents);
    REQUIRE(ref_store.size() > kEvents);
    if (ref_store[0].rfind(std::to_string(CHOBO_ERR_UNIMPLEMENTED) + " ", 0) == 0) return;  // built without the store
    REQUIRE(ref_store[0].rfind("0 ", 0) == 0);
    std::string ref_long, ref_chat;
    {
        Abi f;
        REQUIRE(chobo_mode_prepare(f.h, doc.c_str()) == CHOBO_OK);
        ref_long = f.chat(long_turn(sys));
        ref_chat = f.chat(short_turn());
    }

    // model thread: prepare + turns (each on a fresh handle, so every prepare decodes the whole prefix);
    // store thread: whole sessions, as many as fit, while the model works
    std::atomic<bool> model_done{false};
    std::vector<std::string> model_out;
    std::string model_err = "{}";
    std::thread model([&] {
        for (int round = 0; round < 3; ++round) {
            Abi fresh;
            if (chobo_mode_prepare(fresh.h, doc.c_str()) != CHOBO_OK) model_err = chobo_last_error(fresh.h);
            char* out = nullptr;
            if (chobo_chat_turn(fresh.h, long_turn(sys).c_str(), nullptr, nullptr, &out) == CHOBO_OK)
                model_out.push_back(nlohmann::json::parse(out)["generated_text"].get<std::string>());
            chobo_free(out);
            out = nullptr;
            if (chobo_chat_turn(fresh.h, short_turn().c_str(), nullptr, nullptr, &out) == CHOBO_OK)
                model_out.push_back(nlohmann::json::parse(out)["generated_text"].get<std::string>());
            chobo_free(out);
            if (std::string(chobo_last_error(fresh.h)) != "{}") model_err = chobo_last_error(fresh.h);  // this thread's
        }
        model_done = true;
    });
    int sessions = 0, mismatches = 0;
    while (!model_done || sessions == 0) {
        if (store_session(kEvents) != ref_store) ++mismatches;
        ++sessions;
    }
    model.join();
    MESSAGE("store sessions while the model decoded: " << sessions);
    CHECK(sessions >= 2);
    CHECK(mismatches == 0);
    CHECK(model_err == "{}");  // the store's refused events never show in the model thread's last_error
    REQUIRE(model_out.size() == 6);
    for (size_t i = 0; i < model_out.size(); i += 2) {
        CHECK(model_out[i] == ref_long);
        CHECK(model_out[i + 1] == ref_chat);
    }
}

TEST_CASE("llm threads: a cancel reaches only the running call: idle cancels and late cancels are ignored" *
          doctest::skip(!have_model())) {
    Abi m;
    const std::string ref = m.chat(short_turn());
    // idle: before any call, and between calls
    chobo_cancel(m.h);
    CHECK(m.chat(short_turn()) == ref);
    chobo_cancel(m.h);
    chobo_cancel(m.h);
    CHECK(chobo_mode_prepare(m.h, "chat") == CHOBO_OK);
    chobo_cancel(m.h);
    CHECK(m.extract().size() > 0);
    // a cancel racing the end of a call: the raced call may end either way, the next call always runs
    double call_ms = 1e9;
    for (int i = 0; i < 3; ++i) {  // warm: the KV cache holds the prompt
        auto t0 = SteadyClock::now();
        m.chat(short_turn());
        call_ms = std::min(call_ms, ms_between(t0, SteadyClock::now()));
    }
    int raced_cancelled = 0, raced_ok = 0;
    const std::string turn = short_turn();
    for (int i = 0; i < 60; ++i) {
        std::atomic<int> rc{-1};
        std::thread worker([&] {
            char* out = nullptr;
            rc = chobo_chat_turn(m.h, turn.c_str(), nullptr, nullptr, &out);
            chobo_free(out);
        });
        // from the start of the call to well after its end
        std::this_thread::sleep_for(std::chrono::microseconds(int64_t(call_ms * 1000 * (0.05 + 0.03 * i))));
        chobo_cancel(m.h);
        worker.join();
        CHECK((rc == CHOBO_OK || rc == CHOBO_CANCELLED));
        (rc == CHOBO_OK ? raced_ok : raced_cancelled) += 1;
        CHECK(m.chat(short_turn()) == ref);  // never poisoned
    }
    MESSAGE("raced calls (" << call_ms << " ms each): " << raced_cancelled << " cancelled, " << raced_ok << " finished");
    CHECK(raced_cancelled > 0);  // (the early cancels land inside the call)
    CHECK(raced_ok > 0);
}

TEST_CASE("llm threads: chobo_last_error is per thread: two threads never read each other's error") {
    chobo_t* h = nullptr;
    REQUIRE(chobo_open("{}", &h) == CHOBO_OK);
    char* out = nullptr;
    // reference errors, single-threaded: A = a NULL argument, B = bad JSON (dates), C = a store open refusal
    REQUIRE(chobo_dates(h, nullptr, &out) == CHOBO_ERR_INVALID_ARGUMENT);
    const std::string err_a = chobo_last_error(h);
    REQUIRE(chobo_dates(h, "not json", &out) == CHOBO_ERR_INVALID_INPUT);
    const std::string err_b = chobo_last_error(nullptr);
    chobo_store_t* st = nullptr;
    int st_rc = chobo_store_open(R"({"nopath":1})", &st);
    const std::string err_c = chobo_last_error(nullptr);
    REQUIRE(err_a != err_b);
    std::atomic<int> wrong{0};
    auto loop = [&](int which) {
        for (int i = 0; i < 20000; ++i) {
            char* o = nullptr;
            std::string want;
            if (which == 0) {
                chobo_dates(h, nullptr, &o);
                want = err_a;
            } else if (i % 2 == 0) {
                chobo_dates(h, "not json", &o);
                want = err_b;
            } else {
                chobo_store_t* s = nullptr;
                if (chobo_store_open(R"({"nopath":1})", &s) == CHOBO_OK) chobo_store_close(s);
                want = err_c;
            }
            if (chobo_last_error(which == 0 ? h : nullptr) != want) ++wrong;
            if (i % 100 == 0) {  // a success clears only this thread's error
                const char* v = chobo_spec_hash();
                char* ok_out = nullptr;
                if (chobo_dates(h, R"({"op":"parse","text":"2026-12-13"})", &ok_out) == CHOBO_OK &&
                    std::string(chobo_last_error(h)) != "{}")
                    ++wrong;
                chobo_free(ok_out);
                (void)v;
            }
        }
    };
    std::thread a(loop, 0), b(loop, 1);
    a.join();
    b.join();
    CHECK(wrong == 0);
    CHECK(st_rc != CHOBO_OK);
    chobo_close(h);
}

TEST_CASE("llm threads: a prepared household prefix is used only by turns with the same categories" * doctest::skip(!have_model())) {
    const OJ cats1 = OJ::parse(R"([{"id":"food","label":"食費"},{"id":"pets","label":"ペット"}])");
    const OJ cats2 = OJ::parse(R"([{"id":"food","label":"食費"},{"id":"travel","label":"旅行"}])");
    auto prep = [](const OJ& cats, const std::string& state_file = "") {
        OJ d{{"mode", "chat"}, {"template", "household"}, {"categories", cats}};
        if (!state_file.empty()) d["state_file"] = state_file;
        return d.dump();
    };
    auto turn = [](const OJ& cats) {
        OJ t{{"template", "household"}, {"categories", cats}, {"today", "2026-12-12"},
             {"messages", OJ::array({{{"role", "user"}, {"content", "今月いくら？"}}})}, {"max_tokens", 8}};
        return t.dump();
    };
    auto run = [](Abi& a, const std::string& t) {
        char* out = nullptr;
        int rc = chobo_chat_turn(a.h, t.c_str(), nullptr, nullptr, &out);
        return a.take(rc, out);
    };
    // the categories reach the rendered prompt (else this test would prove nothing)
    {
        Runtime rt;
        rt.load(config(false));
        OJ t = OJ::parse(turn(cats2));
        CHECK(rt.render(chobo::llm::template_payload(t))["prompt"].get<std::string>().find("旅行") != std::string::npos);
    }
    nlohmann::json fresh2;
    {
        Abi f;
        fresh2 = run(f, turn(cats2));
        CHECK(fresh2["state_restored"] == false);
    }
    std::string file = tmpdir() + "/household-cats1.state";
    // (an extract between the calls switches the adapter on, which clears the KV cache: the next chat turn can
    // only start from the saved prefix state, or from nothing)
    {
        Abi m;
        REQUIRE(chobo_mode_prepare(m.h, prep(cats1).c_str()) == CHOBO_OK);
        const int prefix1 = m.metrics()["states"]["chat"]["prefix_tokens"].get<int>();
        m.extract();
        auto same = run(m, turn(cats1));
        CHECK(same["state_restored"] == true);  // control: the matching turn restores it
        CHECK(same["usage"]["cached_tokens"] == prefix1);
        REQUIRE(chobo_mode_state_export(m.h, "chat", file.c_str()) == CHOBO_OK);
        // the categories changed: the stale prefix is not restored; the turn equals a fresh handle's
        m.extract();
        auto r = run(m, turn(cats2));
        CHECK(r["state_restored"] == false);
        CHECK(r["usage"]["cached_tokens"] == 0);
        CHECK(r["generated_text"] == fresh2["generated_text"]);
        // straight after a turn of the old categories, only the tokens both prompts share come from the KV cache
        run(m, turn(cats1));
        r = run(m, turn(cats2));
        CHECK(r["state_restored"] == false);
        CHECK(r["usage"]["cached_tokens"].get<int>() < prefix1);
        CHECK(r["generated_text"] == fresh2["generated_text"]);
        // prepared again for the new categories: the new prefix replaces the old one and is restored (a restore
        // needs the saved tokens to equal the start of the prompt: this is the new prefix)
        REQUIRE(chobo_mode_prepare(m.h, prep(cats2).c_str()) == CHOBO_OK);
        m.extract();
        r = run(m, turn(cats2));
        CHECK(r["state_restored"] == true);
        CHECK(r["generated_text"] == fresh2["generated_text"]);
    }
    {
        // a state file of the old categories is refused (prompt key = sha256 of system message + tools) and rebuilt
        Abi m;
        REQUIRE(chobo_mode_prepare(m.h, prep(cats2, file).c_str()) == CHOBO_OK);
        CHECK(m.metrics()["states"]["chat"]["file"] == "");  // rebuilt in RAM, not the imported file
        m.extract();
        auto r = run(m, turn(cats2));
        CHECK(r["state_restored"] == true);
        CHECK(r["generated_text"] == fresh2["generated_text"]);
    }
    fs::remove(file);
}

// Round-7 finding (2026-12-13): after memory pressure 3, mode_prepare failed with no_model while chat and extract
// reloaded the model. Every entry point now reloads what pressure dropped (model, adapter, saved states from disk).
TEST_CASE("llm: every model entry point works after memory pressure 1, 2 and 3" * doctest::skip(!have_model())) {
    const std::string dir = tmpdir() + "/pressure-entry";
    fs::create_directories(dir);
    const nlohmann::json sys = long_system();
    const std::string chat_doc = prepare_doc(sys);
    const std::string household = R"({"mode":"chat","template":"household","categories":[{"id":"food","label":"食費"}]})";
    // references: a handle that never saw memory pressure
    std::string ref_long, ref_chat, ref_extract;
    {
        Abi f;
        REQUIRE(chobo_mode_prepare(f.h, chat_doc.c_str()) == CHOBO_OK);
        ref_long = f.chat(long_turn(sys));
        ref_chat = f.chat(short_turn());
        ref_extract = f.extract();
    }
    // a handle with prepared chat and extract states, then pressure at `level`
    auto pressed = [&](Abi& m, int level) {
        REQUIRE(chobo_mode_prepare(m.h, chat_doc.c_str()) == CHOBO_OK);
        REQUIRE(chobo_mode_prepare(m.h, "extract") == CHOBO_OK);
        REQUIRE(chobo_memory_pressure(m.h, level) == CHOBO_OK);
        auto mt = m.metrics();
        CHECK(mt["states"]["chat"]["in_ram_bytes"] == 0);
        CHECK(mt["adapter_loaded"] == (level < 2));
        CHECK(mt["loaded"] == (level < 3));
    };
    for (int level = 1; level <= 3; ++level) {
        CAPTURE(level);
        {  // mode_prepare (the same prefix: read back from disk; then another prefix: decoded), then its turn
            Abi m({{"state_dir", dir}});
            pressed(m, level);
            REQUIRE(chobo_mode_prepare(m.h, chat_doc.c_str()) == CHOBO_OK);
            auto mt = m.metrics();
            CHECK(mt["loaded"] == true);
            CHECK(mt["states"]["chat"]["in_ram_bytes"].get<int64_t>() > 0);
            CHECK(m.chat(long_turn(sys)) == ref_long);
            REQUIRE(chobo_mode_prepare(m.h, household.c_str()) == CHOBO_OK);
            REQUIRE(chobo_mode_prepare(m.h, "extract") == CHOBO_OK);
            CHECK(m.extract() == ref_extract);
        }
        {  // mode_prepare with a state_file (import first)
            Abi m({{"state_dir", dir}});
            REQUIRE(chobo_mode_prepare(m.h, chat_doc.c_str()) == CHOBO_OK);
            const std::string f = dir + "/exported-chat.state";
            REQUIRE(chobo_mode_state_export(m.h, "chat", f.c_str()) == CHOBO_OK);
            REQUIRE(chobo_memory_pressure(m.h, level) == CHOBO_OK);
            nlohmann::json d = nlohmann::json::parse(chat_doc);
            d["state_file"] = f;
            REQUIRE(chobo_mode_prepare(m.h, d.dump().c_str()) == CHOBO_OK);
            CHECK(m.chat(long_turn(sys)) == ref_long);
        }
        {  // mode_state_export: the state is on disk only; the export is that state (imports and restores)
            Abi m({{"state_dir", dir}});
            pressed(m, level);
            const std::string f = dir + "/after-pressure-" + std::to_string(level) + ".state";
            REQUIRE(chobo_mode_state_export(m.h, "chat", f.c_str()) == CHOBO_OK);
            REQUIRE(chobo_mode_state_export(m.h, "extract", (f + ".extract").c_str()) == CHOBO_OK);
            Abi other;
            nlohmann::json d = nlohmann::json::parse(chat_doc);
            d["state_file"] = f;
            REQUIRE(chobo_mode_prepare(other.h, d.dump().c_str()) == CHOBO_OK);
            CHECK(other.metrics()["states"]["chat"]["file"] == f);  // imported, not rebuilt
            CHECK(other.chat(long_turn(sys)) == ref_long);
        }
        {  // extract
            Abi m({{"state_dir", dir}});
            pressed(m, level);
            CHECK(m.extract() == ref_extract);
            CHECK(m.metrics()["adapter_loaded"] == true);
        }
        {  // chat_turn
            Abi m({{"state_dir", dir}});
            pressed(m, level);
            CHECK(m.chat(long_turn(sys)) == ref_long);
            CHECK(m.chat(short_turn()) == ref_chat);
        }
    }
    fs::remove_all(dir);
}
