// The model runtime of the core (llama.cpp b13132, CPU): one model, one optional LoRA adapter, one
// context with one sequence. Requests are the harness's OpenAI-style chat requests (llm/requests.h) and
// are rendered, constrained, sampled and parsed with llama.cpp's own common library the way llama-server
// does it for these request shapes (tools/server/server-common.cpp oaicompat_chat_params_parse,
// server-schema.cpp eval_llama_cmpl_schema, common_chat_session, common_sampler).
//
// Modes: "extract" (adapter ON) and "chat" (adapter OFF). Every request sets the adapter state
// explicitly. Switching the adapter invalidates the KV cache, so each mode keeps one saved prompt state:
// the KV state of the mode's fixed prompt prefix (llama_state_seq_get_data), restored at the start of a
// request whose tokens start with that prefix. A saved state can be exported to a file and imported again
// (validated: model sha256, adapter sha256, prefix-token hash, llama build).
#pragma once

#include <atomic>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include <nlohmann/json.hpp>

#include "util/pyjson.h"

struct llama_model;
struct llama_context;
struct llama_adapter_lora;
struct common_chat_templates;

namespace chobo::llm {

using OJ = nlohmann::ordered_json;

struct RuntimeError : std::runtime_error {  // mapped to a chobo status by the ABI layer
    int status;
    std::string code;
    RuntimeError(int st, std::string c, const std::string& msg) : std::runtime_error(msg), status(st), code(std::move(c)) {}
};

struct ModelConfig {
    std::string model_path;
    std::string model_sha256;   // given by the app (verified when verify_sha256), else computed at load
    bool verify_sha256 = false;
    int n_ctx = 8192;           // as the harness's llama-server (-c 8192 -np 1)
    int n_batch = 2048;         // llama.cpp defaults
    int n_ubatch = 512;
    int n_threads = 4;
    int n_gpu_layers = 0;       // layers offloaded to a GPU backend (Metal on Apple); 0 = CPU only, -1 = all
    bool repack = false;        // CPU weight repacking (extra buffer types): off, it doubles weight memory
    std::string load_mode = "mmap";  // mmap | none | mlock | mmap+mlock (llama_load_mode)
    bool warmup = false;
    std::string adapter_path, adapter_sha256;
    bool cache_prompt = true;   // false: every request starts from an empty KV cache (llama-server --no-cache-prompt)
    std::string state_dir;      // where memory pressure writes saved prompt states ("" = keep them in RAM)
    static ModelConfig from_json(const J& j);
};

struct TurnResult {
    std::string content;
    std::string reasoning_content;  // the model's thinking block, if it wrote one
    std::string parse_error;
    std::vector<int32_t> tokens;    // the sampled tokens (the last one may be the end token)        // the chat parser refused the output (llama-server answers HTTP 500)
    J tool_calls = J::array();      // [{"id", "name", "arguments" (JSON text)}]
    std::string finish_reason;      // stop | length | tool_calls | cancelled
    std::string generated_text;     // the raw generated text before parsing
    int prompt_tokens = 0, completion_tokens = 0, cached_tokens = 0;
    double prompt_ms = 0, gen_ms = 0;
    double sample_ms = 0, decode_ms = 0;  // of gen_ms: sampling (incl. grammar) and the per-token decodes
    // every 50 completion tokens and at the last one: {n, ms since generation start, sample_ms so far}
    struct GenMark {
        int n;
        double ms, sample_ms;
    };
    std::vector<GenMark> gen_profile;
    std::vector<double> prompt_batches_ms;  // one per decoded prompt batch (none when the prompt was cached)
    bool state_restored = false;
    bool recovered_call = false;  // tool_call_recovery: the reply was a call written without the opener
};

using TokenCallback = std::function<void(const std::string& piece)>;

// what the token callback receives: the raw generated text (default, as llama-server's raw stream), or only
// the reply's visible content as the chat parser sees it while generating (tool-call syntax and the thinking
// block never reach the callback; tool calls arrive in the result)
enum class StreamMode { raw, content };

class Runtime {
public:
    Runtime();
    ~Runtime();
    Runtime(const Runtime&) = delete;
    Runtime& operator=(const Runtime&) = delete;

    void load(const ModelConfig& cfg);                  // RuntimeError on failure
    void unload();
    bool loaded() const;
    void adapter_load(const std::string& name, const std::string& path, const std::string& sha256);
    void adapter_unload();

    // the prompt, its tokens and the constraints of a request, without running the model
    J render(const OJ& payload) const;
    // one model call for a request in a mode ("extract": adapter on, "chat": adapter off)
    TurnResult run(const OJ& payload, const std::string& mode, const TokenCallback& on_piece,
                   StreamMode stream = StreamMode::raw);
    // tests: run() with the model's sampled tokens replaced by the tokens of `reply` (control tokens such as
    // <|tool_call> as single tokens), then end of generation: the same streaming, stop and parsing path
    TurnResult run_reply(const OJ& payload, const std::string& mode, const std::string& reply, const TokenCallback& on_piece,
                         StreamMode stream = StreamMode::raw);
    // the chat parser on a given reply text, as at the end of run() (content, reasoning, tool calls with ids)
    TurnResult parse(const OJ& payload, const std::string& reply) const;

    // the fixed prompt prefix of a mode: decode it once and keep its KV state
    // key: the identity of what the prefix was built from (chat: a hash of the system messages and tools);
    // a saved or imported state with another key is never used for this mode
    void mode_prepare(const std::string& mode, const OJ& prefix_payload_a, const OJ& prefix_payload_b,
                      const std::string& key = "");
    void mode_state_export(const std::string& mode, const std::string& path) const;
    void mode_state_import(const std::string& mode, const std::string& path,
                           const std::string& key = "");  // RuntimeError "state_mismatch"

    void memory_pressure(int level);
    J metrics() const;
    J identity() const;  // core_version, spec_hash, llama_build, model_sha256, adapter_sha256

    // Cancel, scoped to the running request (docs/llm-runtime.md "Threads and cancel"). Set from any thread
    // (chobo_cancel, the token callback): it cancels the request running at that moment and nothing else. A cancel
    // while nothing runs, or one that races the end of a request, never reaches the next request: each request
    // gets a new id when it starts, and a cancel names the id it saw.
    class Cancel {
    public:
        void store(bool on) {
            if (on) cancelled_.store(running_.load());  // idle: running_ is 0, which no request has
        }
        Cancel& operator=(bool on) {
            store(on);
            return *this;
        }
        bool load() const {
            uint64_t r = running_.load();
            return r != 0 && cancelled_.load() == r;
        }
        operator bool() const { return load(); }
        // RAII: one request, from start to end (one thread at a time per handle: no nesting)
        struct Scope {
            Cancel& c;
            explicit Scope(Cancel& x) : c(x) { c.running_.store(c.next_.fetch_add(1) + 1); }
            ~Scope() { c.running_.store(0); }
            Scope(const Scope&) = delete;
            Scope& operator=(const Scope&) = delete;
        };

    private:
        std::atomic<uint64_t> next_{0}, running_{0}, cancelled_{0};
    };
    Cancel cancel;

private:
    // after memory pressure 3 (model dropped, config kept): load the model again, keeping the on-disk states
    void reload_if_dropped();
    struct Impl;
    std::unique_ptr<Impl> p_;
};

std::string file_sha256(const std::string& path);  // streaming, constant memory

}  // namespace chobo::llm
