#include "llm/runtime.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <optional>

#include <sys/stat.h>

#include "chat.h"
#include "common.h"
#include "llama.h"
#include "sampling.h"

#include "util/sha256.h"

#include "chobo.h"
#include "util/pyhelp.h"

#ifndef CHOBO_LLAMA_BUILD
#define CHOBO_LLAMA_BUILD "unknown"
#endif
#ifndef CHOBO_CORE_VERSION
#define CHOBO_CORE_VERSION "0"
#endif
#ifndef CHOBO_SPEC_HASH
#define CHOBO_SPEC_HASH "0"
#endif

namespace chobo::llm {

namespace {

using Clock = std::chrono::steady_clock;
double ms_since(Clock::time_point t) { return std::chrono::duration<double, std::milli>(Clock::now() - t).count(); }

std::string sha256_bytes(const void* data, size_t n) { return util::sha256_hex(data, n); }

std::string tokens_hash(const std::vector<llama_token>& t) {
    return sha256_bytes(t.data(), t.size() * sizeof(llama_token));
}

enum llama_load_mode load_mode_of(const std::string& s) {
    if (s == "mmap") return LLAMA_LOAD_MODE_MMAP;
    if (s == "none") return LLAMA_LOAD_MODE_NONE;
    if (s == "mlock") return LLAMA_LOAD_MODE_MLOCK;
    if (s == "mmap+mlock") return LLAMA_LOAD_MODE_MMAP_MLOCK;
    throw RuntimeError(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "load_mode must be mmap, none, mlock or mmap+mlock");
}

// the server's string helpers (find_stopping_strings, validate_utf8) for the stop handling
size_t utf8_valid_prefix(const std::string& text) {  // tools/server/server-common.cpp validate_utf8
    size_t len = text.size();
    if (len == 0) return 0;
    for (size_t i = 1; i <= 4 && i <= len; ++i) {
        unsigned char c = static_cast<unsigned char>(text[len - i]);
        if ((c & 0xE0) == 0xC0) { if (i < 2) return len - i; }
        else if ((c & 0xF0) == 0xE0) { if (i < 3) return len - i; }
        else if ((c & 0xF8) == 0xF0) { if (i < 4) return len - i; }
    }
    return len;
}

}  // namespace

std::string file_sha256(const std::string& path) {
    std::FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "file_not_found", "cannot open " + path);
    util::Sha256 st;
    std::vector<unsigned char> buf(1 << 20);
    size_t n;
    while ((n = std::fread(buf.data(), 1, buf.size(), f)) > 0) st.update(buf.data(), n);
    std::fclose(f);
    return st.hex();
}

ModelConfig ModelConfig::from_json(const J& j) {
    ModelConfig c;
    if (!j.is_object()) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "invalid_input", "model config must be an object");
    auto str = [&](const char* k, std::string& dst) {
        if (j.contains(k) && !j.at(k).is_null()) dst = j.at(k).get<std::string>();
    };
    auto num = [&](const char* k, int& dst, int lo, int hi) {
        if (!j.contains(k)) return;
        int v = j.at(k).get<int>();
        if (v < lo || v > hi) throw RuntimeError(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", std::string(k) + " out of range");
        dst = v;
    };
    str("model", c.model_path);
    str("model_sha256", c.model_sha256);
    str("adapter", c.adapter_path);
    str("adapter_sha256", c.adapter_sha256);
    str("load_mode", c.load_mode);
    str("state_dir", c.state_dir);
    num("n_ctx", c.n_ctx, 256, 131072);
    num("n_batch", c.n_batch, 32, 8192);
    num("n_ubatch", c.n_ubatch, 32, 8192);
    num("n_threads", c.n_threads, 1, 64);
    num("n_gpu_layers", c.n_gpu_layers, -1, 999);
    if (j.contains("repack")) c.repack = j.at("repack").get<bool>();
    if (j.contains("warmup")) c.warmup = j.at("warmup").get<bool>();
    if (j.contains("cache_prompt")) c.cache_prompt = j.at("cache_prompt").get<bool>();
    if (j.contains("verify_sha256")) c.verify_sha256 = j.at("verify_sha256").get<bool>();
    if (c.model_path.empty()) throw RuntimeError(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "model path missing");
    // A previously computed model_sha256 with the file's "model_size" (bytes) and/or "model_mtime" (seconds since
    // the epoch, stat st_mtime) at that time: trusted while the file still has them, else the file is hashed
    // again at load (the identity then reports the new hash). Without them, a given model_sha256 is trusted.
    if (!c.model_sha256.empty() && (j.contains("model_size") || j.contains("model_mtime"))) {
        struct stat sb {};
        bool same = ::stat(c.model_path.c_str(), &sb) == 0;
        if (same && j.contains("model_size")) same = j.at("model_size").get<int64_t>() == int64_t(sb.st_size);
        if (same && j.contains("model_mtime")) same = j.at("model_mtime").get<int64_t>() == int64_t(sb.st_mtime);
        if (!same) c.model_sha256.clear();
    }
    (void)load_mode_of(c.load_mode);
    return c;
}

// ------------------------------------------------------------------------------------------ Impl

struct SavedState {
    std::vector<llama_token> tokens;      // the prefix
    std::vector<uint8_t> blob;            // llama_state_seq_get_data of seq 0 (empty: on disk only)
    std::string file;                     // on-disk copy ("" if none)
    std::string key;                      // what the prefix was built from (mode_prepare's key)
    bool adapter = false;
};

struct Runtime::Impl {
    std::vector<llama_token> forced;  // run_reply: the tokens "sampled" instead of the sampler's (tests)
    ModelConfig cfg;
    common_params cp;
    common_init_result_ptr init;
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    const llama_vocab* vocab = nullptr;
    common_chat_templates_ptr tmpls;
    llama_adapter_lora* adapter = nullptr;  // owned (freed in adapter_unload / with the model)
    bool adapter_active = false;
    bool last_adapter_applied = false;      // the weights of the last request (reported by identity())
    std::vector<llama_token> kv;            // tokens in the KV cache of seq 0
    std::map<std::string, SavedState> states;
    std::string state_dir;
    J counters = {{"requests", 0}, {"state_restores", 0}, {"adapter_switches", 0}, {"prompt_tokens", 0},
                  {"cached_tokens", 0}, {"completion_tokens", 0}, {"cancelled", 0}};
    Runtime::Cancel* cancel = nullptr;

    void require_model() const {
        if (!ctx) throw RuntimeError(CHOBO_ERR_INVALID_ARGUMENT, "no_model", "no model is loaded");
    }

    // server_chat_params as llama-server sets them for --jinja and default options
    common_chat_session session_for(const OJ& payload) const;
    std::vector<llama_token> tokenize(const std::string& prompt) const {
        return common_tokenize(vocab, prompt, /*add_special*/ true, /*parse_special*/ true);  // tokenize_mixed
    }
    void set_adapter(bool on);
    // extract runs with the adapter when one is configured; with none, on the plain base model
    bool adapter_for(const std::string& mode) const { return mode == "extract" && !cfg.adapter_path.empty(); }
    // max_batch > 0: at most that many tokens per llama_process call (so per ubatch), else n_batch
    void decode_from(const std::vector<llama_token>& prompt, size_t start, std::vector<double>* batch_ms = nullptr,
                     size_t max_batch = 0);
    size_t keep_prefix(size_t n_common);
    // the request's sampling as llama-server sets it: server defaults (with the model's metadata defaults),
    // the request fields (eval_llama_cmpl_schema), then server_task::apply_chat_session
    common_params_sampling sampling_for(const OJ& payload, const common_chat_session& s, int& n_predict,
                                        std::vector<std::string>& stops) const;
};

constexpr size_t kPrepareBatch = 128;  // tokens per decode call of mode_prepare (cancel latency)

static bool abort_cb(void* data) { return static_cast<Runtime::Cancel*>(data)->load(); }  // between graph nodes

// Every entry point that needs the model (run, mode_prepare, mode_state_import, adapter_load) calls this first:
// memory pressure 3 drops the model but keeps its config and the on-disk saved states, and the next call loads
// it again (before 2026-12-13 only run() did, and mode_prepare after pressure 3 failed with no_model).
void Runtime::reload_if_dropped() {
    Impl& p = *p_;
    if (p.ctx || p.cfg.model_path.empty()) return;
    auto keep = std::move(p.states);
    ModelConfig cfg = p.cfg;
    try {
        load(cfg);  // (load() clears the states and loads the configured adapter)
    } catch (...) {
        p.cfg = cfg;  // a failed reload leaves it as it was: dropped, retried by the next call
        p.states = std::move(keep);
        throw;
    }
    p.states = std::move(keep);
}

Runtime::Runtime() : p_(std::make_unique<Impl>()) { p_->cancel = &cancel; }
Runtime::~Runtime() { unload(); }

bool Runtime::loaded() const { return p_->ctx != nullptr; }

void Runtime::load(const ModelConfig& cfg) {
    unload();
    Impl& p = *p_;
    p.cfg = cfg;
    p.state_dir = cfg.state_dir;
    if (cfg.model_sha256.empty() || cfg.verify_sha256) {
        std::string h = file_sha256(cfg.model_path);
        if (!cfg.model_sha256.empty() && h != cfg.model_sha256)
            throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "sha256_mismatch", "model sha256 differs from model_sha256");
        p.cfg.model_sha256 = h;
    }
    common_params cp;  // llama-server defaults, then the harness's server options (-c 8192 -np 1 --jinja)
    cp.model.path = cfg.model_path;
    cp.n_ctx = cfg.n_ctx;
    cp.n_batch = cfg.n_batch;
    cp.n_ubatch = cfg.n_ubatch;
    cp.n_parallel = 1;
    cp.cpuparams.n_threads = cfg.n_threads;
    cp.cpuparams_batch.n_threads = cfg.n_threads;
    cp.no_extra_bufts = !cfg.repack;
    cp.n_gpu_layers = cfg.n_gpu_layers;  // builds without a GPU backend ignore it
    cp.load_mode = load_mode_of(cfg.load_mode);
    cp.fit_params = false;  // the app sets n_ctx itself; fitting to free memory would make runs differ
    cp.warmup = cfg.warmup;
    cp.lora_init_without_apply = true;
    cp.use_jinja = true;
    p.init = common_init_from_params(cp);
    p.model = p.init ? p.init->model() : nullptr;
    p.ctx = p.init ? p.init->context() : nullptr;
    if (!p.model || !p.ctx) {
        p.init.reset();
        p.model = nullptr;
        p.ctx = nullptr;
        throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "model_load_failed", "cannot load model " + cfg.model_path);
    }
    p.cp = cp;  // with the model's sampling defaults applied (common_init_sampler_from_model)
    p.vocab = llama_model_get_vocab(p.model);
    p.tmpls = common_chat_templates_init(p.model, "");
    llama_set_abort_callback(p.ctx, abort_cb, &cancel);
    p.kv.clear();
    if (!cfg.adapter_path.empty()) adapter_load("receipt", cfg.adapter_path, cfg.adapter_sha256);
}

void Runtime::unload() {
    Impl& p = *p_;
    p.states.clear();  // in-RAM blobs; on-disk copies stay
    p.tmpls.reset();
    if (p.adapter && p.ctx) llama_set_adapters_lora(p.ctx, nullptr, 0, nullptr);
    if (p.adapter) llama_adapter_lora_free(p.adapter);
    p.adapter = nullptr;
    p.adapter_active = false;
    p.init.reset();
    p.model = nullptr;
    p.ctx = nullptr;
    p.vocab = nullptr;
    p.kv.clear();
}

void Runtime::adapter_load(const std::string& name, const std::string& path, const std::string& sha256) {
    Impl& p = *p_;
    reload_if_dropped();
    p.require_model();
    (void)name;
    std::string h = sha256.empty() ? file_sha256(path) : sha256;
    adapter_unload();
    p.adapter = llama_adapter_lora_init(p.model, path.c_str());
    if (!p.adapter) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "adapter_load_failed", "cannot load adapter " + path);
    p.cfg.adapter_path = path;
    p.cfg.adapter_sha256 = h;
}

void Runtime::adapter_unload() {
    Impl& p = *p_;
    if (!p.adapter) return;
    if (p.ctx) llama_set_adapters_lora(p.ctx, nullptr, 0, nullptr);
    if (p.adapter_active) p.kv.clear(), llama_memory_clear(llama_get_memory(p.ctx), true);
    llama_adapter_lora_free(p.adapter);
    p.adapter = nullptr;
    p.adapter_active = false;
    for (auto it = p.states.begin(); it != p.states.end();) {  // adapter states: keep only the on-disk copy
        if (it->second.adapter && it->second.file.empty()) {    // (validated against the adapter on reload)
            it = p.states.erase(it);
        } else {
            if (it->second.adapter) std::vector<uint8_t>().swap(it->second.blob);
            ++it;
        }
    }
}

void Runtime::Impl::set_adapter(bool on) {
    if (on && !adapter) {
        if (cfg.adapter_path.empty()) throw RuntimeError(CHOBO_ERR_INVALID_ARGUMENT, "no_adapter", "no adapter is loaded");
        adapter = llama_adapter_lora_init(model, cfg.adapter_path.c_str());  // reload after memory pressure
        if (!adapter) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "adapter_load_failed", "cannot reload adapter");
    }
    // every request sets the adapter state explicitly
    float scale = 1.0f;
    int32_t rc = on ? llama_set_adapters_lora(ctx, &adapter, 1, &scale) : llama_set_adapters_lora(ctx, nullptr, 0, nullptr);
    if (rc != 0) throw RuntimeError(CHOBO_ERR_INTERNAL, "adapter_set_failed", "llama_set_adapters_lora failed");
    if (on != adapter_active) {  // the KV cache was computed with the other weights
        llama_memory_clear(llama_get_memory(ctx), true);
        kv.clear();
        adapter_active = on;
        counters["adapter_switches"] = counters["adapter_switches"].get<int64_t>() + 1;
    }
}

common_chat_session Runtime::Impl::session_for(const OJ& body) const {
    // tools/server/server-common.cpp oaicompat_chat_params_parse, for the request shapes of the app
    // (no media, no stop, no logprobs); option values are llama-server's defaults with --jinja.
    OJ tools = body.value("tools", OJ());
    bool has_tools = tools.is_array() && !tools.empty();
    OJ tool_choice = body.value("tool_choice", OJ("auto"));
    if (body.contains("grammar") || body.contains("json_schema") || body.contains("stop") || body.contains("logprobs"))
        throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "unsupported_request", "grammar/json_schema/stop/logprobs are not supported");
    OJ json_schema;
    if (body.contains("response_format")) {
        OJ rf = body.value("response_format", OJ::object());
        std::string type = rf.value("type", std::string());
        if (type == "json_object") {
            json_schema = rf.value("schema", OJ::object());
        } else if (type == "json_schema") {
            json_schema = rf.contains("json_schema") ? rf.value("json_schema", OJ::object()).value("schema", OJ::object())
                                                     : rf.value("schema", OJ::object());
        } else if (!type.empty() && type != "text") {
            throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "invalid_input", "response_format type must be text, json_object or json_schema");
        }
    }
    if (json_schema.is_object() && json_schema.empty()) json_schema["type"] = "object";
    if (!body.contains("messages") || !body.at("messages").is_array())
        throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "invalid_input", "'messages' must be an array");
    for (const auto& m : body.at("messages")) {
        if (m.contains("content") && !(m.at("content").is_string() || m.at("content").is_null()))
            throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "unsupported_request", "only text message content is supported");
    }
    auto caps = common_chat_templates_get_caps(tmpls.get());
    common_chat_templates_inputs in;
    in.messages = common_chat_msgs_parse_oaicompat(common_json::parse(body.at("messages").dump()));
    in.tools = common_chat_tools_parse_oaicompat(common_json::parse(tools.dump()));
    in.tool_choice = common_chat_tool_choice_parse_oaicompat(common_json::parse(tool_choice.dump()), in.tools);
    in.json_schema = json_schema.is_null() ? "" : json_schema.dump();
    in.use_jinja = true;
    bool caps_parallel = caps.at("supports_parallel_tool_calls").get<bool>();
    in.parallel_tool_calls = body.value("parallel_tool_calls", caps_parallel);
    in.add_generation_prompt = body.value("add_generation_prompt", true);
    in.continue_final_message = COMMON_CHAT_CONTINUATION_NONE;
    if (cp.prefill_assistant && !in.messages.empty() && in.messages.back().role == "assistant") {
        in.continue_final_message = COMMON_CHAT_CONTINUATION_AUTO;
        in.add_generation_prompt = false;
    }
    in.reasoning_format = cp.reasoning_format;
    // server-context.cpp: enable_thinking = enable_reasoning != 0 && the template supports thinking
    in.enable_thinking = cp.enable_reasoning != 0 && common_chat_templates_support_enable_thinking(tmpls.get());
    if (has_tools && in.tool_choice != COMMON_CHAT_TOOL_CHOICE_NONE && !json_schema.is_null())
        throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "invalid_input", "Cannot use response_format or json_schema with tools.");
    const OJ kwargs = body.value("chat_template_kwargs", OJ::object());  // named: items() of a temporary dangles
    for (const auto& kw : kwargs.items()) in.chat_template_kwargs[kw.key()] = kw.value().dump();
    auto it = in.chat_template_kwargs.find("enable_thinking");
    if (it != in.chat_template_kwargs.end()) {
        if (it->second == "true") in.enable_thinking = true;
        else if (it->second == "false") in.enable_thinking = false;
        else if (!it->second.empty() && it->second[0] == '"')
            throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "invalid_input", "invalid type for \"enable_thinking\"");
    }
    in.force_pure_content = cp.force_pure_content_parser;
    common_chat_session_params sp;
    return common_chat_session(tmpls.get(), vocab, in, sp);
}

common_params_sampling Runtime::Impl::sampling_for(const OJ& payload, const common_chat_session& s, int& n_predict,
                                                   std::vector<std::string>& stops) const {
    for (const auto& field : payload.items()) {  // fields the server would read that the core does not mirror
        static const char* known[] = {"model", "messages", "temperature", "seed", "max_tokens", "chat_template_kwargs",
                                      "tools", "tool_choice", "response_format", "stream", "parallel_tool_calls",
                                      "add_generation_prompt", "tool_opener", "chobo_format", "tool_call_recovery", "chobo_grammar_tools"};
        if (std::find(std::begin(known), std::end(known), field.key()) == std::end(known))
            throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "unsupported_request", "request field not supported: " + field.key());
    }
    common_params_sampling sp = cp.sampling;
    if (payload.contains("temperature")) sp.temp = payload.at("temperature").get<float>();
    if (payload.contains("seed")) sp.seed = payload.at("seed").get<uint32_t>();
    n_predict = payload.contains("max_tokens") ? payload.at("max_tokens").get<int>() : cp.n_predict;
    // oaicompat_chat_params_parse passes the template's thinking tags as reasoning_budget_* fields, which
    // eval_llama_cmpl_schema turns into the reasoning-budget sampler parameters (in this order)
    if (!s.thinking_end_tags().empty()) {
        sp.reasoning_budget_tokens = cp.sampling.reasoning_budget_tokens;
        sp.reasoning_control = false;
        sp.reasoning_budget_start = common_tokenize(vocab, s.thinking_start_tag(), false, true);
        sp.reasoning_budget_end.clear();
        for (const auto& tag : s.thinking_end_tags())
            if (!tag.empty()) sp.reasoning_budget_end.push_back(common_tokenize(vocab, tag, false, true));
        if (!sp.reasoning_budget_end.empty()) {
            llama_tokens forced = sp.reasoning_budget_end.front();
            if (!cp.sampling.reasoning_budget_message.empty()) {
                llama_tokens msg = common_tokenize(vocab, cp.sampling.reasoning_budget_message, false, true);
                forced.insert(forced.begin(), msg.begin(), msg.end());
            }
            sp.reasoning_budget_forced = std::move(forced);
        }
    }
    if (payload.contains("chobo_grammar_tools")) {
        // only these tools may be called this turn (a guard, docs/llm-runtime.md "Find and edit"): the prompt keeps
        // every tool (the cached prefix stays valid); the call grammar is built from the subset
        OJ sub = payload;
        OJ keep = OJ::array();
        const OJ& names = payload.at("chobo_grammar_tools");
        for (const auto& t : payload.value("tools", OJ::array()))
            if (std::find(names.begin(), names.end(), t.at("function").at("name")) != names.end()) keep.push_back(t);
        if (keep.empty()) sub.erase("tools");
        else sub["tools"] = keep;
        sub.erase("chobo_grammar_tools");
        session_for(sub).apply_sampling(sp);
    } else {
        s.apply_sampling(sp);
    }
    if (payload.value("chobo_format", std::string()) == "bare") {
        // option (docs/llm-runtime.md "Extract output format"): the reply is the response_format JSON itself on
        // one line: no thought channel, no ```json fence, at most one space between JSON tokens (a base model
        // given no space at all puts the space it wants after ':' inside the string value)
        std::string g = sp.grammar.grammar;
        size_t root = g.find("\nroot ::= "), space = g.find("\nspace ::= ");
        if (g.find("response-format-schema ::= ") == std::string::npos || root == std::string::npos || space == std::string::npos)
            throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "unsupported_request", "format bare needs a response_format schema");
        auto line_end = [&](size_t at) { return g.find('\n', at + 1); };
        std::string gp;  // the generation prompt the sampler checks first (prefilled)
        for (llama_token t : common_tokenize(vocab, sp.generation_prompt, false, true)) gp += " <[" + std::to_string(t) + "]>";
        std::string root_line = "\nroot ::= " + (gp.empty() ? std::string() : "(" + gp.substr(1) + ")? ") + "response-format-schema";
        // replace the later line first so the earlier offset stays valid
        if (root > space) {
            g.replace(root, line_end(root) - root, root_line);
            g.replace(space, line_end(space) - space, "\nspace ::= | \" \"");
        } else {
            g.replace(space, line_end(space) - space, "\nspace ::= | \" \"");
            g.replace(root, line_end(root) - root, root_line);
        }
        sp.grammar.grammar = g;
        sp.grammar_lazy = false;
        sp.grammar_triggers.clear();
    }
    if (payload.value("tool_opener", std::string()) == "grammar") {
        // experiment (docs/llm-runtime.md): the reply either opens a tool call with the format's opener token,
        // or is text that does not start like a call written without it (a lower-case name or a backquote)
        const std::string g = sp.grammar.grammar;
        size_t root = g.find("root ::= trigger\n"), trig = g.find("trigger ::= | <[");
        if (root == std::string::npos || trig == std::string::npos)
            throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "unsupported_request", "tool_opener: this chat format has no opener trigger");
        std::string id = g.substr(trig + 16, g.find("]>", trig) - trig - 16);
        // the sampler first checks the generation prompt (prefilled) against the grammar: allow it, token by token
        std::string gp;
        for (llama_token t : common_tokenize(vocab, sp.generation_prompt, false, true)) gp += " <[" + std::to_string(t) + "]>";
        sp.grammar.grammar = g.substr(0, root) + "root ::= (" + (gp.empty() ? "" : gp.substr(1)) + ")? (<[" + id +
                             "]> tool-calls-rest | free)\nfree ::= | [^a-z`] trigger\n" + g.substr(root + 17);
        sp.grammar_lazy = false;
    }
    stops = cp.antiprompt;  // "stop": [] falls back to the server's (empty) defaults
    stops.insert(stops.end(), s.additional_stops().begin(), s.additional_stops().end());
    return sp;
}

J Runtime::render(const OJ& payload) const {
    const Impl& p = *p_;
    p.require_model();
    common_chat_session s = p.session_for(payload);
    std::string prompt = s.prompt().str();
    auto toks = p.tokenize(prompt);
    int n_predict = -1;
    std::vector<std::string> stops;
    common_params_sampling sp = p.sampling_for(payload, s, n_predict, stops);
    // the fields of llama-server's generation_settings (server-task.cpp task_params::to_json) that a request
    // of the app can change, with the same names
    J triggers = J::array();
    for (const auto& t : sp.grammar_triggers) {
        J o = {{"type", int(t.type)}, {"value", t.value}};
        if (t.type == COMMON_GRAMMAR_TRIGGER_TYPE_TOKEN) o["token"] = int(t.token);
        triggers.push_back(o);
    }
    J settings_extra;
    J samplers = J::array();
    for (auto st : sp.samplers) samplers.push_back(common_sampler_type_to_str(st));
    J settings = {{"seed", sp.seed},
                  {"temperature", sp.temp},
                  {"top_k", sp.top_k},
                  {"top_p", sp.top_p},
                  {"min_p", sp.min_p},
                  {"typical_p", sp.typ_p},
                  {"repeat_last_n", sp.penalty_last_n},
                  {"repeat_penalty", sp.penalty_repeat},
                  {"presence_penalty", sp.penalty_present},
                  {"frequency_penalty", sp.penalty_freq},
                  {"dry_multiplier", sp.dry_multiplier},
                  {"mirostat", sp.mirostat},
                  {"stop", stops},
                  {"n_predict", n_predict},
                  {"ignore_eos", sp.ignore_eos},
                  {"n_probs", sp.n_probs},
                  {"min_keep", sp.min_keep},
                  {"grammar", common_grammar_value(sp.grammar)},
                  {"grammar_lazy", sp.grammar_lazy},
                  {"grammar_triggers", triggers},
                  {"preserved_tokens", std::vector<llama_token>(sp.preserved_tokens.begin(), sp.preserved_tokens.end())},
                  {"chat_format", common_chat_format_name(s.format())},
                  {"generation_prompt", sp.generation_prompt},
                  {"samplers", samplers}};
    // not in the server's generation_settings; compared through the output text
    settings_extra = {{"reasoning_budget_tokens", sp.reasoning_budget_tokens},
                      {"reasoning_budget_start", sp.reasoning_budget_start},
                      {"reasoning_budget_end", sp.reasoning_budget_end},
                      {"reasoning_budget_forced", sp.reasoning_budget_forced}};
    return {{"prompt", prompt}, {"tokens", toks}, {"generation_settings", settings}, {"reasoning_budget", settings_extra}};
}

// Keeps the first n_common cached tokens of sequence 0 for reuse and drops the rest; returns how many
// are kept. As server_prompt::get_reuse: with sliding-window attention (Gemma: n_swa 512) the SWA layers
// keep only the last window of positions, so a cached prefix is usable only if the cache still holds
// every position the next token attends to (pos_min < pos_eval - n_swa + 2); otherwise the whole prompt
// is decoded again. Without this check a reused prefix silently lost the start of the prompt in the
// SWA layers after a long previous request (found 2026-12-11: merchant "不明" with cache_prompt on).
size_t Runtime::Impl::keep_prefix(size_t n_common) {
    llama_memory_t mem = llama_get_memory(ctx);
    if (n_common > 0) {
        const llama_pos pos_min = llama_memory_seq_pos_min(mem, 0);
        const int32_t n_swa = llama_model_n_swa(model);
        const llama_pos pos_eval = llama_pos(n_common);
        const llama_pos thold = std::max<llama_pos>(0, n_swa > 0 ? pos_eval - n_swa + 2 : pos_eval);
        // usable when the cache still starts at 0, or at/before the first position the next token needs
        const bool usable = pos_min == 0 || (pos_min > 0 && pos_min < thold);
        if (!usable) n_common = 0;
    }
    if (n_common == 0) {
        llama_memory_clear(mem, true);
        kv.clear();
        return 0;
    }
    if (n_common < kv.size()) {
        if (!llama_memory_seq_rm(mem, 0, llama_pos(n_common), -1)) {
            llama_memory_clear(mem, true);
            n_common = 0;
        }
        kv.resize(n_common);
    }
    return n_common;
}

void Runtime::Impl::decode_from(const std::vector<llama_token>& prompt, size_t start, std::vector<double>* batch_ms,
                                size_t max_batch) {
    llama_batch_ext* batch = llama_batch_ext_init(ctx);
    if (!batch) throw RuntimeError(CHOBO_ERR_NO_MEMORY, "no_memory", "cannot allocate a batch");
    struct Free {
        llama_batch_ext* b;
        ~Free() { llama_batch_ext_free(b); }
    } guard{batch};
    const size_t step = max_batch > 0 ? std::min(max_batch, size_t(llama_n_batch(ctx))) : size_t(llama_n_batch(ctx));
    for (size_t i = start; i < prompt.size(); i += step) {
        size_t end = std::min(prompt.size(), i + step);
        llama_batch_ext_clear(batch);
        for (size_t k = i; k < end; ++k) {
            int32_t idx = llama_batch_ext_add_token(batch, 0, prompt[k]);
            if (idx < 0) throw RuntimeError(CHOBO_ERR_INTERNAL, "batch_full", "batch full");
            llama_pos pos = llama_pos(k);
            llama_batch_ext_set_pos(batch, idx, &pos);
            llama_batch_ext_set_output_logits(batch, idx, k + 1 == prompt.size());
        }
        auto tb = Clock::now();
        int32_t rc = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch);
        if (batch_ms) batch_ms->push_back(ms_since(tb));
        if (rc == 2) {  // aborted: what was processed stays; keep kv consistent with the memory
            llama_pos last = llama_memory_seq_pos_max(llama_get_memory(ctx), 0);
            kv.assign(prompt.begin(), prompt.begin() + std::max<llama_pos>(0, last + 1));
            throw RuntimeError(CHOBO_CANCELLED, "cancelled", "cancelled");
        }
        if (rc != 0) {
            llama_memory_clear(llama_get_memory(ctx), true);
            kv.clear();
            throw RuntimeError(CHOBO_ERR_INTERNAL, "decode_failed", "llama_process failed: " + std::to_string(rc));
        }
        kv.assign(prompt.begin(), prompt.begin() + long(end));
    }
}

namespace {
// tool_call_recovery "bare_name" (experiment, docs/llm-runtime.md): the declared tool names; a reply that starts
// with one of them and "{" is a call written without the format's opener (Gemma 4: "<|tool_call>call:")
std::vector<std::string> declared_tools(const OJ& payload) {
    std::vector<std::string> out;
    if (payload.value("tool_call_recovery", std::string()) != "bare_name" || !payload.contains("tools")) return out;
    for (const auto& t : payload.at("tools"))
        if (t.contains("function") && t.at("function").contains("name") && t.at("function").at("name").is_string())
            out.push_back(t.at("function").at("name").get<std::string>());
    return out;
}
// the declared name the text starts with, followed by "{" ("" when none); prefix: the text may still grow into one
std::string bare_call_name(const std::vector<std::string>& names, const std::string& text, bool* prefix = nullptr) {
    size_t a = text.find_first_not_of(" \t\r\n");
    if (prefix) *prefix = false;
    if (a == std::string::npos) {
        if (prefix) *prefix = !names.empty();
        return "";
    }
    const std::string t = text.substr(a);
    for (const auto& n : names) {
        const std::string want = n + "{";
        if (t.compare(0, want.size(), want) == 0) return n;
        if (prefix && t.size() < want.size() && want.compare(0, t.size(), t) == 0) *prefix = true;
    }
    return "";
}
// the chat parser's message into the result; tool calls get a stable id: the model's own, else one derived
// from the prompt and the reply (the core reads no clock and no random source; the same turn gives the same id)
void take_msg(TurnResult& r, const common_chat_msg& msg, const std::string& prompt_hash) {
    r.content = msg.content;
    r.reasoning_content = msg.reasoning_content;
    r.tool_calls = J::array();
    for (size_t i = 0; i < msg.tool_calls.size(); ++i) {
        const auto& tc = msg.tool_calls[i];
        std::string id = tc.id;
        if (id.empty()) {
            std::string seed = prompt_hash + "\n" + r.generated_text + "\n" + std::to_string(i);
            id = "call_" + sha256_bytes(seed.data(), seed.size()).substr(0, 24);
        }
        r.tool_calls.push_back({{"id", id}, {"name", tc.name}, {"arguments", tc.arguments}});
    }
}
}  // namespace

TurnResult Runtime::run_reply(const OJ& payload, const std::string& mode, const std::string& reply,
                              const TokenCallback& on_piece, StreamMode stream) {
    Impl& p = *p_;
    p.require_model();
    p.forced = common_tokenize(p.vocab, reply, false, true);  // control tokens as the model emits them
    struct Clear {
        std::vector<llama_token>& f;
        ~Clear() { f.clear(); }
    } clear{p.forced};
    return run(payload, mode, on_piece, stream);
}

TurnResult Runtime::parse(const OJ& payload, const std::string& reply) const {
    const Impl& p = *p_;
    p.require_model();
    common_chat_session session = p.session_for(payload);
    auto prompt = p.tokenize(session.prompt().str());
    TurnResult r;
    r.generated_text = reply;
    try {
        take_msg(r, session.finish(common_chat_input_tokenize(p.vocab, reply)), tokens_hash(prompt));
        r.finish_reason = r.tool_calls.empty() ? "stop" : "tool_calls";
    } catch (const std::exception& e) {
        r.parse_error = e.what();
        r.finish_reason = "stop";
    }
    return r;
}

TurnResult Runtime::run(const OJ& payload, const std::string& mode, const TokenCallback& on_piece, StreamMode stream) {
    Impl& p = *p_;
    reload_if_dropped();
    p.require_model();
    if (mode != "extract" && mode != "chat") throw RuntimeError(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "mode must be extract or chat");
    Cancel::Scope request{cancel};  // a cancel from now until the return cancels this request
    TurnResult r;
    auto t0 = Clock::now();
    common_chat_session session = p.session_for(payload);
    auto prompt = p.tokenize(session.prompt().str());
    if (prompt.empty()) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "empty_prompt", "empty prompt");
    // the server's slot context: n_ctx capped at the model's training context (n_ctx_slot())
    const int n_slot = std::min(int(llama_n_ctx_seq(p.ctx)), int(llama_model_n_ctx_train(p.model)));
    if (int(prompt.size()) >= n_slot)
        throw RuntimeError(CHOBO_ERR_LIMIT, "context_full",
                           "request (" + std::to_string(prompt.size()) + " tokens) exceeds the available context size (" +
                               std::to_string(n_slot) + " tokens)");
    p.set_adapter(p.adapter_for(mode));
    p.last_adapter_applied = p.adapter_active;

    if (!p.cfg.cache_prompt) {  // no reuse at all: the same numeric path as a fresh llama-server slot
        llama_memory_clear(llama_get_memory(p.ctx), true);
        p.kv.clear();
    }
    // reuse: the KV cache, or the mode's saved prefix state, whichever covers more of the prompt. The KV
    // candidate is first cut to what survives the sliding window (keep_prefix): after a long request a
    // sliding-window cache can no longer serve even the shared mode prefix, and the saved state (which starts
    // at position 0) must then be the fallback, also when it is no longer than the KV's common prefix.
    size_t n_common = 0;
    while (n_common < p.kv.size() && n_common < prompt.size() && p.kv[n_common] == prompt[n_common]) ++n_common;
    if (n_common == prompt.size()) --n_common;  // the last prompt token is always evaluated (as the server)
    n_common = p.keep_prefix(n_common);
    auto st = p.cfg.cache_prompt ? p.states.find(mode) : p.states.end();
    if (st != p.states.end() && st->second.adapter == p.adapter_active && st->second.tokens.size() > n_common &&
        st->second.tokens.size() < prompt.size() &&
        std::equal(st->second.tokens.begin(), st->second.tokens.end(), prompt.begin())) {
        if (st->second.blob.empty() && !st->second.file.empty()) {
            try {
                mode_state_import(mode, st->second.file, st->second.key);
            } catch (const RuntimeError&) {  // refused (e.g. another adapter): drop it, the prompt is decoded
                p.states.erase(mode);
            }
            st = p.states.find(mode);
        }
    }
    if (st != p.states.end() && !st->second.blob.empty() && st->second.adapter == p.adapter_active &&
        st->second.tokens.size() > n_common && st->second.tokens.size() < prompt.size() &&
        std::equal(st->second.tokens.begin(), st->second.tokens.end(), prompt.begin())) {
        SavedState& s = st->second;
        llama_memory_clear(llama_get_memory(p.ctx), true);
        if (llama_state_seq_set_data(p.ctx, s.blob.data(), s.blob.size(), 0) == 0) {
            p.kv.clear();
            n_common = 0;
        } else {
            p.kv = s.tokens;
            n_common = s.tokens.size();
            r.state_restored = true;
            p.counters["state_restores"] = p.counters["state_restores"].get<int64_t>() + 1;
        }
    }
    if (r.state_restored) n_common = p.keep_prefix(n_common);  // (a restored prefix is shorter than the prompt)
    if (n_common == 0) r.state_restored = false;
    r.prompt_tokens = int(prompt.size());
    r.cached_tokens = int(n_common);
    p.decode_from(prompt, n_common, &r.prompt_batches_ms);
    r.prompt_ms = ms_since(t0);

    int n_predict = -1;
    std::vector<std::string> stops;
    common_params_sampling sp = p.sampling_for(payload, session, n_predict, stops);
    common_sampler_ptr smpl;
    try {  // the server answers "Failed to initialize samplers" (e.g. a grammar that rejects the prefill)
        smpl.reset(common_sampler_init(p.model, sp));
    } catch (const std::exception& e) {
        throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "sampler_failed", std::string("Failed to initialize samplers: ") + e.what());
    }
    if (!smpl) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "sampler_failed", "Failed to initialize samplers");
    for (llama_token t : prompt) common_sampler_accept(smpl.get(), t, false);

    auto t1 = Clock::now();
    // server-context.cpp process_token: the generated text keeps the token of every byte (the chat parser
    // tells a special token from the same text typed out), stop strings are cut, a partial stop is held back
    common_chat_input generated;
    size_t n_sent = 0;
    // StreamMode::content: a second parser session fed what would be sent; its content grows monotonically
    // while generating (llama-server's streamed content deltas), the rest (tool calls, thinking) is held back
    std::optional<common_chat_session> live;
    size_t content_sent = 0;
    if (stream == StreamMode::content && on_piece) live.emplace(session);
    const std::vector<std::string> recover = declared_tools(payload);
    common_chat_session recovery_session = session;  // unfed copy: re-parses the reply with the opener in front
    std::vector<llama_token> gen;
    std::string finish = "length";
    llama_batch_ext* batch = llama_batch_ext_init(p.ctx);
    struct Free {
        llama_batch_ext* b;
        ~Free() { llama_batch_ext_free(b); }
    } guard{batch};
    for (int n = 0; n_predict < 0 || n < n_predict; ++n) {
        if (cancel) {
            finish = "cancelled";
            break;
        }
        if (int(p.kv.size()) + 1 >= n_slot) break;  // out of context: finish_reason "length" (STOP_TYPE_LIMIT)
        auto ts = Clock::now();
        llama_token tok;
        if (p.forced.empty()) {
            tok = common_sampler_sample(smpl.get(), p.ctx, -1);
            common_sampler_accept(smpl.get(), tok, true);
        } else {  // run_reply: the given reply, then the end-of-generation token
            const llama_token end = llama_vocab_eot(p.vocab) != LLAMA_TOKEN_NULL ? llama_vocab_eot(p.vocab) : llama_vocab_eos(p.vocab);
            tok = size_t(n) < p.forced.size() ? p.forced[size_t(n)] : end;
        }
        r.sample_ms += ms_since(ts);
        gen.push_back(tok);
        if (gen.size() % 50 == 0) r.gen_profile.push_back({int(gen.size()), ms_since(t1), r.sample_ms});
        const bool special = sp.preserved_tokens.count(tok) > 0;  // accept_special_token (params.special off)
        const std::string piece = common_token_to_piece(p.ctx, tok, special);
        generated.append(piece, tok);
        const bool eog = llama_vocab_is_eog(p.vocab, tok);
        bool stopped = false;
        if (utf8_valid_prefix(generated.text) == generated.text.size()) {
            size_t pos = std::min(n_sent, generated.text.size());
            const std::string str_test = generated.text.substr(pos);
            size_t stop_pos = std::string::npos;  // find_stopping_strings(str_test, piece.size(), true)
            for (const auto& w : stops) {
                if (w.empty()) continue;
                const size_t tmp = w.size() + piece.size();
                size_t at = str_test.find(w, str_test.size() > tmp ? str_test.size() - tmp : 0);
                if (at != std::string::npos && (stop_pos == std::string::npos || at < stop_pos)) stop_pos = at;
            }
            bool send = true;
            if (stop_pos != std::string::npos) {
                generated.truncate(pos + stop_pos);
                pos = std::min(n_sent, generated.text.size());
                stopped = true;
            } else if (!eog) {
                for (const auto& w : stops)
                    if (!w.empty() && string_find_partial_stop(str_test, w) != std::string::npos) send = false;
            }
            if (send) {
                std::string to_send = generated.text.substr(pos);
                if (live && !to_send.empty()) {
                    try {
                        const std::string& c = live->feed(generated.substr(pos)).content;
                        bool maybe = false;  // recovery: hold back content that is, or may become, a bare call
                        const bool hold = !recover.empty() && (!bare_call_name(recover, c, &maybe).empty() || maybe);
                        if (!hold && c.size() > content_sent && c.compare(0, content_sent, c, 0, content_sent) == 0) {
                            on_piece(c.substr(content_sent));
                            content_sent = c.size();
                        }
                    } catch (const std::exception&) {  // a partial reply the parser refuses: the end decides
                    }
                } else if (on_piece && !to_send.empty()) {
                    on_piece(to_send);
                }
                n_sent += to_send.size();
            }
        }
        if (eog || stopped) {
            finish = "stop";
            break;
        }
        llama_batch_ext_clear(batch);
        int32_t idx = llama_batch_ext_add_token(batch, 0, tok);
        llama_pos pos = llama_pos(p.kv.size());
        llama_batch_ext_set_pos(batch, idx, &pos);
        llama_batch_ext_set_output_logits(batch, idx, true);
        auto td = Clock::now();
        int32_t rc = llama_process(p.ctx, LLAMA_PROCESS_TYPE_DECODE, batch);
        r.decode_ms += ms_since(td);
        if (rc == 2) {
            finish = "cancelled";
            break;
        }
        if (rc != 0) throw RuntimeError(CHOBO_ERR_INTERNAL, "decode_failed", "llama_process failed: " + std::to_string(rc));
        p.kv.push_back(tok);
    }
    r.gen_ms = ms_since(t1);
    if (!gen.empty() && (r.gen_profile.empty() || r.gen_profile.back().n != int(gen.size())))
        r.gen_profile.push_back({int(gen.size()), r.gen_ms, r.sample_ms});
    r.generated_text = generated.text;
    r.completion_tokens = int(gen.size());
    r.tokens.assign(gen.begin(), gen.end());
    if (finish == "cancelled") {
        p.counters["cancelled"] = p.counters["cancelled"].get<int64_t>() + 1;
        throw RuntimeError(CHOBO_CANCELLED, "cancelled", "cancelled");
    }
    if (payload.value("chobo_format", std::string()) == "bare") {  // the reply is the JSON: no chat parsing
        // either form is accepted: compact JSON, or (a reply made without the grammar) a ```json fence around it
        std::string t = generated.text;
        auto trim = [](std::string& x) {
            size_t a = x.find_first_not_of(" \t\r\n"), b = x.find_last_not_of(" \t\r\n");
            x = a == std::string::npos ? std::string() : x.substr(a, b - a + 1);
        };
        trim(t);
        if (t.rfind("```json", 0) == 0 && t.size() >= 10 && t.compare(t.size() - 3, 3, "```") == 0) {
            t = t.substr(7, t.size() - 10);
            trim(t);
        }
        r.content = t;
        r.finish_reason = finish;
    } else try {
        common_chat_msg msg = session.finish(generated);
        if (msg.tool_calls.empty() && !recover.empty() && !bare_call_name(recover, msg.content).empty()) {
            // accepted only when the whole reply then parses as calls of declared tools with JSON arguments
            try {
                std::string t = generated.text;
                t.erase(0, t.find_first_not_of(" \t\r\n"));
                common_chat_msg m2 = recovery_session.finish(common_chat_input_tokenize(p.vocab, "<|tool_call>call:" + t));
                bool ok = !m2.tool_calls.empty() && m2.content.find_first_not_of(" \t\r\n") == std::string::npos;
                for (const auto& tc : m2.tool_calls) {
                    ok = ok && std::find(recover.begin(), recover.end(), tc.name) != recover.end();
                    ok = ok && J::accept(tc.arguments.empty() ? std::string("{}") : tc.arguments);
                }
                if (ok) {
                    msg = m2;
                    r.recovered_call = true;
                }
            } catch (const std::exception&) {  // not a call: the reply stays text
            }
        }
        take_msg(r, msg, tokens_hash(prompt));
        r.finish_reason = !msg.tool_calls.empty() ? "tool_calls" : finish;
        // content mode: the rest of the final content (a held-back partial, e.g. text that looked like the
        // start of a tool call and was not)
        if (live && r.content.size() > content_sent && r.content.compare(0, content_sent, r.content, 0, content_sent) == 0)
            on_piece(r.content.substr(content_sent));
    } catch (const std::exception& e) {  // llama-server answers HTTP 500
        r.parse_error = e.what();
        r.finish_reason = finish;
    }
    p.counters["requests"] = p.counters["requests"].get<int64_t>() + 1;
    p.counters["prompt_tokens"] = p.counters["prompt_tokens"].get<int64_t>() + r.prompt_tokens;
    p.counters["cached_tokens"] = p.counters["cached_tokens"].get<int64_t>() + r.cached_tokens;
    p.counters["completion_tokens"] = p.counters["completion_tokens"].get<int64_t>() + r.completion_tokens;
    return r;
}

// ------------------------------------------------------------------------------------------ mode states

void Runtime::mode_prepare(const std::string& mode, const OJ& a, const OJ& b, const std::string& key) {
    Impl& p = *p_;
    reload_if_dropped();
    p.require_model();
    // a request, as run(): a cancel reaches only this call. (Before 2026-12-13 the flag was a plain bool cleared
    // only by run(): a cancelled prepare left it set and the next request came back CANCELLED at its start.)
    Cancel::Scope request{cancel};
    // the fixed prefix: the common tokens of two requests that differ only in their variable part
    auto ta = p.tokenize(p.session_for(a).prompt().str());
    auto tb = p.tokenize(p.session_for(b).prompt().str());
    size_t n = 0;
    while (n < ta.size() && n < tb.size() && ta[n] == tb[n]) ++n;
    if (n == 0) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "no_prefix", "the two requests share no prefix");
    std::vector<llama_token> prefix(ta.begin(), ta.begin() + long(n));
    auto it = p.states.find(mode);
    bool adapter_on = p.adapter_for(mode);
    if (it != p.states.end() && it->second.tokens == prefix && it->second.key == key && it->second.adapter == adapter_on) {
        if (!it->second.blob.empty()) return;
        if (!it->second.file.empty()) {  // after memory pressure: the same state is on disk, read it back
            try {
                mode_state_import(mode, it->second.file, key);
                it = p.states.find(mode);
                if (it != p.states.end() && it->second.tokens == prefix && !it->second.blob.empty()) return;
            } catch (const RuntimeError&) {  // refused or unreadable: decoded again below
            }
        }
    }
    p.set_adapter(adapter_on);
    size_t n_common = 0;
    while (n_common < p.kv.size() && n_common < n && p.kv[n_common] == prefix[n_common]) ++n_common;
    n_common = p.keep_prefix(n_common);
    // in 128-token batches: a cancel is seen between graph nodes, and a node of a 512-token ubatch can take
    // ~140 ms on Gemma 4 E2B (desktop CPU, 4 threads); with 128 the measured worst case is ~10 ms and the
    // prefix decode is not slower (docs/llm-runtime.md "Threads and cancel"). Requests keep n_batch/n_ubatch.
    if (n_common < n) p.decode_from(prefix, n_common, nullptr, kPrepareBatch);
    SavedState s;
    s.tokens = prefix;
    s.key = key;
    s.adapter = adapter_on;
    s.blob.resize(llama_state_seq_get_size(p.ctx, 0));
    size_t got = llama_state_seq_get_data(p.ctx, s.blob.data(), s.blob.size(), 0);
    if (got == 0) throw RuntimeError(CHOBO_ERR_INTERNAL, "state_failed", "llama_state_seq_get_data failed");
    s.blob.resize(got);
    p.states[mode] = std::move(s);
}

namespace {
const char kMagic[8] = {'C', 'H', 'O', 'B', 'O', 'S', 'T', '1'};
}

J Runtime::identity() const {
    const Impl& p = *p_;
    return {{"core_version", CHOBO_CORE_VERSION},
            {"spec_hash", CHOBO_SPEC_HASH},
            {"llama_build", CHOBO_LLAMA_BUILD},
            {"model_sha256", p.cfg.model_sha256.empty() ? J(nullptr) : J(p.cfg.model_sha256)},
            {"adapter_sha256", p.cfg.adapter_sha256.empty() ? J(nullptr) : J(p.cfg.adapter_sha256)},
            // which weights produced the last result: the configured adapter (file name) or null, and whether
            // the last request ran with it (extract with an adapter: true; chat/tools, or no adapter: false)
            {"adapter", p.cfg.adapter_path.empty() ? J(nullptr)
                                                   : J(p.cfg.adapter_path.substr(p.cfg.adapter_path.find_last_of("/\\") + 1))},
            {"adapter_applied", p.last_adapter_applied}};
}

void Runtime::mode_state_export(const std::string& mode, const std::string& path) const {
    const Impl& p = *p_;
    auto it = p.states.find(mode);
    if (it == p.states.end() || (it->second.blob.empty() && it->second.file.empty()))
        throw RuntimeError(CHOBO_ERR_INVALID_ARGUMENT, "no_state", "no saved state for mode " + mode);
    const SavedState& s = it->second;
    if (s.blob.empty()) {  // after memory pressure the state is only on disk, already in this format: copy it
        if (s.file == path) return;
        std::string tmp = path + ".tmp";
        {
            std::ifstream in(s.file, std::ios::binary);
            std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
            out << in.rdbuf();
            if (!in || !out) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "write_failed", "cannot copy " + s.file + " to " + tmp);
        }
        if (std::rename(tmp.c_str(), path.c_str()) != 0) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "write_failed", "cannot rename " + tmp);
        return;
    }
    J h = {{"format", 1},
           {"mode", mode},
           {"model_sha256", p.cfg.model_sha256},
           {"adapter_sha256", s.adapter ? J(p.cfg.adapter_sha256) : J(nullptr)},
           {"prefix_sha256", tokens_hash(s.tokens)},
           {"prompt_key", s.key},
           {"llama_build", CHOBO_LLAMA_BUILD},
           {"tokens", s.tokens},
           {"blob_size", s.blob.size()},
           {"blob_sha256", sha256_bytes(s.blob.data(), s.blob.size())}};
    std::string hs = h.dump();
    std::string tmp = path + ".tmp";
    {
        std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
        uint32_t n = uint32_t(hs.size());
        f.write(kMagic, 8);
        f.write(reinterpret_cast<const char*>(&n), 4);
        f.write(hs.data(), std::streamsize(hs.size()));
        f.write(reinterpret_cast<const char*>(s.blob.data()), std::streamsize(s.blob.size()));
        if (!f) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "write_failed", "cannot write " + tmp);
    }
    if (std::rename(tmp.c_str(), path.c_str()) != 0) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "write_failed", "cannot rename " + tmp);
}

void Runtime::mode_state_import(const std::string& mode, const std::string& path, const std::string& key) {
    Impl& p = *p_;
    reload_if_dropped();
    p.require_model();
    std::ifstream f(path, std::ios::binary);
    if (!f) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "file_not_found", "cannot open " + path);
    char magic[8];
    uint32_t n = 0;
    f.read(magic, 8);
    f.read(reinterpret_cast<char*>(&n), 4);
    if (!f || std::memcmp(magic, kMagic, 8) != 0 || n > (1u << 24))
        throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "state_mismatch", "not a chobo state file");
    std::string hs(n, '\0');
    f.read(hs.data(), n);
    J h = J::parse(hs, nullptr, false);
    if (h.is_discarded() || !h.is_object()) throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "state_mismatch", "bad state header");
    bool adapter_on = p.adapter_for(mode);
    auto mismatch = [&](const std::string& what) {
        throw RuntimeError(CHOBO_ERR_INVALID_INPUT, "state_mismatch", "saved state refused: " + what + " differs");
    };
    if (h.value("format", 0) != 1) mismatch("format");
    if (h.value("mode", "") != mode) mismatch("mode");
    if (h.value("llama_build", "") != CHOBO_LLAMA_BUILD) mismatch("llama build");
    if (h.value("model_sha256", "") != p.cfg.model_sha256) mismatch("model");
    if (adapter_on ? h.value("adapter_sha256", J()) != J(p.cfg.adapter_sha256) : !h.value("adapter_sha256", J()).is_null())
        mismatch("adapter");
    std::vector<llama_token> tokens = h.at("tokens").get<std::vector<llama_token>>();
    if (h.value("prefix_sha256", "") != tokens_hash(tokens)) mismatch("prefix hash");
    if (h.value("prompt_key", "") != key) mismatch("prompt key (system prompt / tools)");
    auto it = p.states.find(mode);  // a prepared prefix of this mode (the current prompt) must be the same
    if (it != p.states.end() && it->second.tokens != tokens) mismatch("prompt prefix");
    std::vector<uint8_t> blob(h.value("blob_size", size_t(0)));
    f.read(reinterpret_cast<char*>(blob.data()), std::streamsize(blob.size()));
    if (!f || h.value("blob_sha256", "") != sha256_bytes(blob.data(), blob.size())) mismatch("blob");
    SavedState s;
    s.tokens = std::move(tokens);
    s.blob = std::move(blob);
    s.file = path;
    s.key = key;
    s.adapter = adapter_on;
    p.states[mode] = std::move(s);
}

void Runtime::memory_pressure(int level) {
    Impl& p = *p_;
    if (level >= 1) {  // drop idle saved states from RAM, keep (or write) the on-disk copy
        for (auto& [mode, s] : p.states) {
            if (s.blob.empty()) continue;
            if (s.file.empty() && !p.state_dir.empty()) {
                s.file = p.state_dir + "/" + mode + ".state";
                mode_state_export(mode, s.file);
            }
            if (!s.file.empty()) std::vector<uint8_t>().swap(s.blob);
        }
    }
    if (level >= 2) adapter_unload();  // reloaded by the next extraction
    if (level >= 3) {                  // reloaded by the next request
        ModelConfig keep = p.cfg;
        auto states = std::move(p.states);
        unload();
        p.cfg = keep;
        for (auto& [mode, s] : states)
            if (!s.file.empty()) p.states[mode] = SavedState{s.tokens, {}, s.file, s.key, s.adapter};
    }
}

J Runtime::metrics() const {
    const Impl& p = *p_;
    J st = J::object();
    for (const auto& [mode, s] : p.states)
        st[mode] = {{"prefix_tokens", s.tokens.size()}, {"in_ram_bytes", s.blob.size()}, {"file", s.file}, {"adapter", s.adapter}};
    J m = {{"loaded", p.ctx != nullptr},
           {"adapter_loaded", p.adapter != nullptr},
           {"adapter_active", p.adapter_active},
           {"kv_tokens", p.kv.size()},
           {"states", st},
           {"counters", p.counters}};
    if (p.model) m["model_size_bytes"] = llama_model_size(p.model);
    m.update(identity());
    return m;
}

}  // namespace chobo::llm
