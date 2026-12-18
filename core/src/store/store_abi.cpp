// chobo_store_* / chobo_ledger_*: the household store behind the C ABI (include/chobo.h).
#include <memory>

#include "chobo.h"
#include "store/abi_bridge.h"
#include "store/ledger.h"

struct chobo_store_s {
    std::unique_ptr<chobo::store::Ledger> ledger;
};

namespace {

using chobo::abi::set_error;

template <class F>
int store_call(F&& f) {
    return chobo::abi::guarded_call([&]() -> int {
        try {
            return f();
        } catch (const chobo::store::StoreError& e) {
            return set_error(e.status, e.code.c_str(), e.what());
        }
    });
}

template <class F>
int doc_call(chobo_store_t* s, const char* in, char** out, F&& f) {
    if (out) *out = nullptr;
    if (!s || !s->ledger || !in || !out) return set_error(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "store, input or out is NULL");
    return store_call([&] {
        chobo::J j = chobo::abi::parse_input(in);
        s->ledger->set_raw(in);  // rule records keep their key order (read again as ordered JSON)
        *out = chobo::abi::dup_string(chobo::store::py_dumps(f(*s->ledger, j)));
        return chobo::abi::set_ok();
    });
}

}  // namespace

extern "C" {

int chobo_store_open(const char* config_json, chobo_store_t** out) {
    if (!out) return set_error(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "out is NULL");
    *out = nullptr;
    if (!config_json) return set_error(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "config_json is NULL");
    return store_call([&] {
        chobo::J cfg = chobo::abi::parse_input(config_json);
        if (!cfg.is_object() || !cfg.contains("path") || !cfg["path"].is_string())
            return set_error(CHOBO_ERR_INVALID_INPUT, "invalid_input", "config needs \"path\" (a file, or \":memory:\")");
        auto h = std::make_unique<chobo_store_s>();
        h->ledger = std::make_unique<chobo::store::Ledger>(cfg["path"].get<std::string>(), cfg);
        *out = h.release();
        return chobo::abi::set_ok();
    });
}

void chobo_store_close(chobo_store_t* s) { std::unique_ptr<chobo_store_s> owned(s); }

int chobo_store_op(chobo_store_t* s, const char* op_json, char** out_json) {
    return doc_call(s, op_json, out_json, [](chobo::store::Ledger& l, const chobo::J& j) { return l.op(j); });
}

int chobo_ledger_apply(chobo_store_t* s, const char* event_json, char** out_json) {
    return doc_call(s, event_json, out_json, [](chobo::store::Ledger& l, const chobo::J& j) { return l.apply(j); });
}

int chobo_ledger_decide(chobo_store_t* s, const char* decision_json, char** out_json) {
    return doc_call(s, decision_json, out_json, [](chobo::store::Ledger& l, const chobo::J& j) { return l.decide(j); });
}

int chobo_ledger_period(chobo_store_t* s, const char* spec_json, char** out_json) {
    return doc_call(s, spec_json, out_json, [](chobo::store::Ledger& l, const chobo::J& j) { return l.period(j); });
}

int chobo_store_export_csv(chobo_store_t* s, const char* opts_json, char** out_csv) {
    if (out_csv) *out_csv = nullptr;
    if (!s || !s->ledger || !out_csv) return set_error(CHOBO_ERR_INVALID_ARGUMENT, "invalid_argument", "store or out is NULL");
    return store_call([&] {
        chobo::J j = opts_json && *opts_json ? chobo::abi::parse_input(opts_json) : chobo::J::object();
        *out_csv = chobo::abi::dup_string(s->ledger->export_csv(j));
        return chobo::abi::set_ok();
    });
}

int chobo_store_backup(chobo_store_t* s, const char* opts_json, char** out_json) {
    return doc_call(s, opts_json, out_json, [](chobo::store::Ledger& l, const chobo::J& j) { return l.backup(j); });
}

int chobo_store_restore(chobo_store_t* s, const char* opts_json, char** out_json) {
    return doc_call(s, opts_json, out_json, [](chobo::store::Ledger& l, const chobo::J& j) { return l.restore(j); });
}

}  // extern "C"
