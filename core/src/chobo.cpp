// The C ABI: handle lifecycle, error model, and the boundary that keeps every C++ exception
// inside the core.
#include "chobo.h"

#include <atomic>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <string>
#include <typeinfo>

#include "checks/checks.h"
#include "checks/tax.h"
#include "crypto/container.h"
#include "dates/dates.h"
#include "util/pyhelp.h"
#include "regex/pyre.h"
#include "unicode/ucd.h"
#include "util/pyjson.h"
#include "util/sha256.h"

#include "llm/pipeline.h"
#include "llm/requests.h"
#include "llm/runtime.h"

#ifdef CHOBO_WITH_LLAMA
#include "llama.h"
#endif

#ifndef CHOBO_SPEC_HASH
#error "CHOBO_SPEC_HASH must be defined by the build (sha256 over core/data)"
#endif
#ifndef CHOBO_CORE_VERSION
#define CHOBO_CORE_VERSION "0.0.0"
#endif

struct chobo_s {
    chobo::J config;
    std::atomic<bool> cancel{false};
#ifdef CHOBO_WITH_LLAMA
    chobo::llm::Runtime rt;
#endif
};

namespace {

constexpr size_t kMaxInputBytes = size_t(16) << 20;  // 16 MiB per input document

thread_local std::string g_last_error = "{}";

// Error messages may quote input bytes (parser errors do): keep last_error valid UTF-8 JSON.
std::string clean_utf8(const std::string& s) {
    std::string o;
    chobo::uc::u32 tmp;
    for (size_t i = 0; i < s.size();) {
        size_t len = 1;
        unsigned char c = static_cast<unsigned char>(s[i]);
        if (c >= 0xF0) len = 4;
        else if (c >= 0xE0) len = 3;
        else if (c >= 0xC0) len = 2;
        if (i + len <= s.size() && chobo::uc::utf8_to_u32(std::string_view(s).substr(i, len), tmp) &&
            (c >= 0x20 || c == '\t')) {
            o.append(s, i, len);
            i += len;
        } else {
            o += "\xEF\xBF\xBD";  // U+FFFD
            ++i;
        }
    }
    return o;
}

int fail(int status, const char* code, const std::string& message, const std::string& py_exception = "") {
    try {
        chobo::J e = {{"status", status}, {"code", code}, {"message", clean_utf8(message)}};
        if (!py_exception.empty()) e["py_exception"] = py_exception;
        g_last_error = chobo::canonical_dump(e);
    } catch (...) {
        g_last_error = "{\"code\":\"internal\",\"status\":6}";
    }
    return status;
}

int ok() {
    g_last_error = "{}";
    return CHOBO_OK;
}

char* dup(const std::string& s) {
    char* p = static_cast<char*>(std::malloc(s.size() + 1));
    if (!p) throw std::bad_alloc();
    std::memcpy(p, s.data(), s.size() + 1);
    return p;
}

template <class F>
int guarded(F&& f) {
    try {
        return f();
    } catch (const chobo::PyError& e) {
        return fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", e.what(), e.type);
    } catch (const chobo::J::exception& e) {
        return fail(CHOBO_ERR_INVALID_INPUT, "invalid_json", e.what());
    } catch (const chobo::pyre::LimitExceeded& e) {
        return fail(CHOBO_ERR_LIMIT, "limit", e.what());
    } catch (const chobo::py::LimitError& e) {
        return fail(CHOBO_ERR_LIMIT, "limit", e.what());
    } catch (const chobo::llm::RuntimeError& e) {
        return fail(e.status, e.code.c_str(), e.what());
    } catch (const std::bad_alloc&) {
        return fail(CHOBO_ERR_NO_MEMORY, "no_memory", "out of memory");
    } catch (const std::exception& e) {
        return fail(CHOBO_ERR_INTERNAL, "internal", std::string(e.what()) + " (" + typeid(e).name() + ")");
    } catch (...) {
        return fail(CHOBO_ERR_INTERNAL, "internal", "unknown exception");
    }
}

int unimplemented(const char* fn) {
    return fail(CHOBO_ERR_UNIMPLEMENTED, "unimplemented", std::string(fn) + " is not implemented in this build");
}

chobo::J parse_input(const char* s) {
    size_t n = std::strlen(s);
    if (n > kMaxInputBytes) throw chobo::pyre::LimitExceeded();
    return chobo::J::parse(s, s + n);
}

std::string version_json() {
    chobo::J v = {{"core", CHOBO_CORE_VERSION},
                  {"spec_hash", CHOBO_SPEC_HASH},
                  {"dates_reference_sha256", chobo::dates::spec_reference_sha256()},
                  {"checks_reference_sha256", chobo::checks::spec_reference()},
                  {"unicode", chobo::uc::unicode_version()},
                  {"ort", nullptr}};
#ifdef CHOBO_WITH_LLAMA
    v["llama_build"] = CHOBO_LLAMA_BUILD;
    v["llama_system_info"] = llama_print_system_info();
#else
    v["llama_build"] = nullptr;
#endif
    return chobo::canonical_dump(v);
}

}  // namespace

extern "C" {

const char* chobo_version(void) {
    static const std::string v = [] {
        try {
            return version_json();
        } catch (...) {
            return std::string("{\"core\":\"" CHOBO_CORE_VERSION "\",\"error\":\"version info unavailable\"}");
        }
    }();
    return v.c_str();
}

const char* chobo_spec_hash(void) { return CHOBO_SPEC_HASH; }

int chobo_open(const char* config_json, chobo_t** out) {
    if (!out) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "out is NULL");
    *out = nullptr;
    return guarded([&] {
        chobo::J cfg = config_json && *config_json ? parse_input(config_json) : chobo::J::object();
        if (!cfg.is_object()) return fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "config must be a JSON object");
        chobo::checks::ensure_spec_loaded();  // a spec / code mismatch fails here, not mid-receipt
        auto h = std::make_unique<chobo_s>();
        h->config = std::move(cfg);
        *out = h.release();  // owned by the caller until chobo_close
        return ok();
    });
}

void chobo_close(chobo_t* h) { std::unique_ptr<chobo_s> owned(h); }

int chobo_model_load(chobo_t* h, const char* model_json, chobo_progress_cb progress, void* user) {
    if (!h || !model_json) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle or model_json is NULL");
#ifdef CHOBO_WITH_LLAMA
    return guarded([&] {
        auto cfg = chobo::llm::ModelConfig::from_json(parse_input(model_json));
        if (progress && progress(0, user)) return fail(CHOBO_CANCELLED, "cancelled", "cancelled by the progress callback");
        h->rt.load(cfg);
        if (progress) progress(1000, user);
        return ok();
    });
#else
    (void)progress, (void)user;
    return unimplemented("chobo_model_load (built without CHOBO_WITH_LLAMA)");
#endif
}
int chobo_model_unload(chobo_t* h) {
    if (!h) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle is NULL");
#ifdef CHOBO_WITH_LLAMA
    return guarded([&] {
        h->rt.unload();
        return ok();
    });
#else
    return unimplemented("chobo_model_unload");
#endif
}
int chobo_adapter_load(chobo_t* h, const char* name, const char* path) {
    if (!h || !name || !path) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle, name or path is NULL");
#ifdef CHOBO_WITH_LLAMA
    return guarded([&] {
        h->rt.adapter_load(name, path, "");
        return ok();
    });
#else
    return unimplemented("chobo_adapter_load");
#endif
}
int chobo_ocr(chobo_t* h, const char*, char** out) {
    if (out) *out = nullptr;
    return h ? unimplemented("chobo_ocr") : fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle is NULL");
}
int chobo_extract(chobo_t* h, const char* ocr_lines_json, const char* opts_json, char** out) {
    if (out) *out = nullptr;
    if (!h || !ocr_lines_json || !out) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle, lines or out is NULL");
    return guarded([&] {
        using chobo::llm::OJ;
        size_t n = std::strlen(ocr_lines_json);
        if (n > kMaxInputBytes) throw chobo::pyre::LimitExceeded();
        OJ lines = OJ::parse(ocr_lines_json, ocr_lines_json + n);
        chobo::J opts = opts_json && *opts_json ? parse_input(opts_json) : chobo::J::object();
        if (!opts.is_object()) return fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "opts must be an object");
        OJ payload = chobo::llm::extract_payload(lines, opts.value("date_mode", "parser"));
        // "format": "fenced" (default: the response_format path of llama-server: optional thought channel,
        // ```json fence, free whitespace) | "bare" (compact JSON from the first token; docs/llm-runtime.md)
        const std::string format = opts.value("format", std::string("fenced"));
        if (format == "bare") payload["chobo_format"] = "bare";
        else if (format != "fenced") return fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "format must be fenced or bare");
        chobo::J res;
        if (opts.value("dry_run", false)) {
            // request_json keeps the key order (the chat template sees it); "request" is canonical (sorted)
            res = {{"request", chobo::J::parse(payload.dump())}, {"request_json", payload.dump()}};
#ifdef CHOBO_WITH_LLAMA
            if (h->rt.loaded()) res["render"] = h->rt.render(payload);
#endif
        } else if (opts.contains("content")) {  // decide on a given model reply (tests, harness replay)
            res = chobo::llm::decide_receipt(lines, opts.at("content"), opts);
        } else {
#ifdef CHOBO_WITH_LLAMA
            auto turn = h->rt.run(payload, "extract", nullptr);
            res = chobo::llm::decide_receipt(lines, turn.parse_error.empty() ? chobo::J(turn.content) : chobo::J(nullptr), opts);
            res["model"] = chobo::llm::turn_json(turn);
            res.update(h->rt.identity());
#else
            return unimplemented("chobo_extract model call (built without CHOBO_WITH_LLAMA)");
#endif
        }
        *out = dup(chobo::canonical_dump(res));
        return ok();
    });
}
int chobo_check(chobo_t* h, const char* receipt_json, const char* opts_json, char** out) {
    if (out) *out = nullptr;
    if (!h || !opts_json || !out) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle, opts or out is NULL");
    return guarded([&] {
        chobo::J opts = parse_input(opts_json);
        chobo::J res = receipt_json ? chobo::checks::run_check(parse_input(receipt_json), opts) : chobo::checks::run_op(opts);
        *out = dup(chobo::canonical_dump(res));
        return ok();
    });
}
int chobo_chat_turn(chobo_t* h, const char* turn_json, chobo_token_cb cb, void* user, char** out) {
    if (out) *out = nullptr;
    if (!h || !turn_json || !out) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle, turn or out is NULL");
    return guarded([&] {
        using chobo::llm::OJ;
        size_t n = std::strlen(turn_json);
        if (n > kMaxInputBytes) throw chobo::pyre::LimitExceeded();
        OJ turn = OJ::parse(turn_json, turn_json + n);  // key order kept (the template renders it)
        if (!turn.is_object()) return fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "turn must be an object");
        // {"messages": [...], "strict"?: true, "tools"?, "tool_choice"?} -> the harness's request (the caller's
        // tools replace the built-in ones); or {"request": {...}} as is
        OJ payload = turn.contains("request")    ? turn.at("request")
                     : turn.contains("template") ? chobo::llm::template_payload(turn)
                         : chobo::llm::chat_payload(turn.at("messages"), turn.value("strict", true),
                                                    turn.value("tools", OJ()), turn.value("tool_choice", OJ()));
        chobo::J res;
        if (turn.value("dry_run", false)) {
            // request_json keeps the key order (the chat template sees it); "request" is canonical (sorted)
            res = {{"request", chobo::J::parse(payload.dump())}, {"request_json", payload.dump()}};
#ifdef CHOBO_WITH_LLAMA
            if (h->rt.loaded()) res["render"] = h->rt.render(payload);
#endif
        } else {
#ifdef CHOBO_WITH_LLAMA
            std::string mode = turn.value("mode", std::string("chat"));
            std::string stream = turn.value("stream", std::string("raw"));
            if (stream != "raw" && stream != "content")
                return fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "stream must be raw or content");
            auto r = h->rt.run(
                payload, mode,
                [&](const std::string& piece) {
                    if (cb && cb(piece.data(), int(piece.size()), user)) h->rt.cancel = true;  // non-zero: cancel
                },
                stream == "content" ? chobo::llm::StreamMode::content : chobo::llm::StreamMode::raw);
            if (!r.parse_error.empty())  // as llama-server: the turn fails; the raw text is in the error
                return fail(CHOBO_ERR_INVALID_INPUT, "parse_failed",
                            r.parse_error + "; generated text: " + r.generated_text.substr(0, 2000));
            if (turn.contains("template")) r.tool_calls = chobo::llm::template_calls(turn, r.tool_calls);
            res = chobo::llm::turn_json(r);
            res.update(h->rt.identity());
#else
            (void)cb, (void)user;
            return unimplemented("chobo_chat_turn (built without CHOBO_WITH_LLAMA)");
#endif
        }
        *out = dup(chobo::canonical_dump(res));
        return ok();
    });
}
int chobo_mode_prepare(chobo_t* h, const char* mode) {
    if (!h || !mode) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle or mode is NULL");
#ifdef CHOBO_WITH_LLAMA
    return guarded([&] {
        // "extract" | {"mode": "extract" | "chat", "messages"?: [system message ...] (chat),
        //              "state_file"?: path of an exported state to import first}
        using chobo::llm::OJ;
        OJ m = mode[0] == '{' ? OJ::parse(mode) : OJ{{"mode", std::string(mode)}};
        std::string name = m.value("mode", std::string());
        OJ a, b;
        std::string key;  // what the prefix is built from: a state for other tools or another prompt is never used
        if (name == "extract") {
            a = chobo::llm::extract_payload(OJ("A"));
            b = chobo::llm::extract_payload(OJ("B"));
        } else if (name == "chat" && m.contains("template")) {  // the template's system message and tools
            OJ ma = m, mb = m;
            ma["messages"] = OJ::array({{{"role", "user"}, {"content", "A"}}});
            mb["messages"] = OJ::array({{{"role", "user"}, {"content", "B"}}});
            ma.erase("today"), mb.erase("today");
            a = chobo::llm::template_payload(ma);
            b = chobo::llm::template_payload(mb);
            OJ id{{"messages", a["messages"][0]}, {"tools", a.value("tools", OJ())}, {"tool_choice", a.value("tool_choice", OJ())}};
            key = "chat:" + chobo::util::sha256_hex(id.dump());
        } else if (name == "chat") {
            OJ msgs = m.value("messages", OJ::array());
            OJ ma = msgs, mb = msgs;
            ma.push_back({{"role", "user"}, {"content", "A"}});
            mb.push_back({{"role", "user"}, {"content", "B"}});
            OJ tools = m.value("tools", OJ()), choice = m.value("tool_choice", OJ());
            a = chobo::llm::chat_payload(ma, m.value("strict", true), tools, choice);
            b = chobo::llm::chat_payload(mb, m.value("strict", true), tools, choice);
            OJ id{{"messages", msgs}, {"tools", a.value("tools", OJ())}, {"tool_choice", a.value("tool_choice", OJ())},
                  {"strict", m.value("strict", true)}};
            key = "chat:" + chobo::util::sha256_hex(id.dump());
        } else {
            return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "mode must be extract or chat");
        }
        std::string imported_error;  // a refused import (mismatch) is rebuilt by mode_prepare below
        if (m.contains("state_file")) {
            try {
                h->rt.mode_state_import(name, m.at("state_file").get<std::string>(), key);
            } catch (const chobo::llm::RuntimeError& e) {
                imported_error = e.what();  // refused: rebuilt below
            }
        }
        h->rt.mode_prepare(name, a, b, key);
        (void)imported_error;
        return ok();
    });
#else
    return unimplemented("chobo_mode_prepare");
#endif
}
int chobo_mode_state_export(chobo_t* h, const char* mode, const char* path) {
    if (!h || !mode || !path) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle, mode or path is NULL");
#ifdef CHOBO_WITH_LLAMA
    return guarded([&] {
        h->rt.mode_state_export(mode, path);
        return ok();
    });
#else
    return unimplemented("chobo_mode_state_export");
#endif
}
int chobo_store_query(chobo_t* h, const char*, char** out) {
    if (out) *out = nullptr;
    return h ? unimplemented("chobo_store_query") : fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle is NULL");
}
int chobo_learn(chobo_t* h, const char*, char** out) {
    if (out) *out = nullptr;
    return h ? unimplemented("chobo_learn") : fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle is NULL");
}
void chobo_cancel(chobo_t* h) {
    if (!h) return;
    h->cancel.store(true);
#ifdef CHOBO_WITH_LLAMA
    h->rt.cancel.store(true);  // checked between tokens and inside llama_process (abort callback)
#endif
}
int chobo_memory_pressure(chobo_t* h, int level) {
    if (!h) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle is NULL");
    if (level < 1 || level > 3) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "level must be 1, 2 or 3");
#ifdef CHOBO_WITH_LLAMA
    return guarded([&] {
        h->rt.memory_pressure(level);  // 1: idle saved states to disk, 2: adapter, 3: model
        return ok();
    });
#else
    return ok();  // nothing is resident in this build
#endif
}
int chobo_metrics(chobo_t* h, char** out) {
    if (out) *out = nullptr;
    if (!h || !out) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle or out is NULL");
#ifdef CHOBO_WITH_LLAMA
    return guarded([&] {
        *out = dup(chobo::canonical_dump(h->rt.metrics()));
        return ok();
    });
#else
    return unimplemented("chobo_metrics");
#endif
}

int chobo_dates(chobo_t* h, const char* input_json, char** out_json) {
    if (out_json) *out_json = nullptr;
    if (!h || !input_json || !out_json)
        return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle, input or out is NULL");
    return guarded([&] {
        chobo::J in = parse_input(input_json);
        std::string s = chobo::canonical_dump(chobo::dates::run_op(in));
        *out_json = dup(s);
        return ok();
    });
}

int chobo_tax(chobo_t* h, const char* input_json, char** out_json) {
    if (out_json) *out_json = nullptr;
    if (!h || !input_json || !out_json)
        return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "handle, input or out is NULL");
    return guarded([&] {
        *out_json = dup(chobo::canonical_dump(chobo::tax::run_op(parse_input(input_json))));
        return ok();
    });
}

int chobo_container(const char* op_json, const char* password, size_t password_len, char** out_json) {
    if (out_json) *out_json = nullptr;
    if (!op_json || !out_json) return fail(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "op or out is NULL");
    return guarded([&] {
        try {
            *out_json = dup(chobo::canonical_dump(chobo::container::run(parse_input(op_json), password, password_len)));
        } catch (const chobo::container::Error& e) {
            return fail(e.status, e.code.c_str(), e.what());
        }
        return ok();
    });
}

const char* chobo_last_error(chobo_t*) { return g_last_error.c_str(); }

void chobo_free(char* p) { std::free(p); }

}  // extern "C"

// ---- the same error model for the store ABI (src/store/store_abi.cpp, slice 4)
#include "store/abi_bridge.h"

namespace chobo::abi {
int guarded_call(const std::function<int()>& f) { return guarded(f); }
int set_error(int status, const char* code, const std::string& message) { return fail(status, code, message); }
int set_ok() { return ok(); }
char* dup_string(const std::string& s) { return dup(s); }
J parse_input(const char* s) { return ::parse_input(s); }
}  // namespace chobo::abi
