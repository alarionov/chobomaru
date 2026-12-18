// Built instead of store_abi.cpp when the SQLite amalgamation is not in CHOBO_THIRD_PARTY_DIR/sqlite:
// every store call fails with CHOBO_ERR_UNIMPLEMENTED.
#include "chobo.h"
#include "store/abi_bridge.h"

namespace {
int no_store(char** out) {
    if (out) *out = nullptr;
    return chobo::abi::set_error(CHOBO_ERR_UNIMPLEMENTED, "unimplemented", "built without the SQLite store");
}
}  // namespace

extern "C" {
int chobo_store_open(const char*, chobo_store_t** out) {
    if (out) *out = nullptr;
    return no_store(nullptr);
}
void chobo_store_close(chobo_store_t*) {}
int chobo_store_op(chobo_store_t*, const char*, char** out) { return no_store(out); }
int chobo_ledger_apply(chobo_store_t*, const char*, char** out) { return no_store(out); }
int chobo_ledger_decide(chobo_store_t*, const char*, char** out) { return no_store(out); }
int chobo_ledger_period(chobo_store_t*, const char*, char** out) { return no_store(out); }
int chobo_store_export_csv(chobo_store_t*, const char*, char** out) { return no_store(out); }
int chobo_store_backup(chobo_store_t*, const char*, char** out) { return no_store(out); }
int chobo_store_restore(chobo_store_t*, const char*, char** out) { return no_store(out); }
}
