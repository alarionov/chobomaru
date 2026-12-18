// Thin RAII layer over the SQLite C API (vendored amalgamation, THIRD_PARTY.md).
#pragma once

#include <cstdint>
#include <functional>
#include <map>
#include <vector>
#include <optional>
#include <stdexcept>
#include <string>
#include <string_view>
#include <type_traits>

struct sqlite3;
struct sqlite3_stmt;

namespace chobo::store {

// status is a chobo_status value; code is the stable error code for chobo_last_error.
struct StoreError : std::runtime_error {
    int status;
    std::string code;
    StoreError(int s, std::string c, const std::string& m) : std::runtime_error(m), status(s), code(std::move(c)) {}
};
[[noreturn]] void invalid(const std::string& msg);                 // CHOBO_ERR_INVALID_INPUT, "invalid_input"
[[noreturn]] void fail_code(int status, const char* code, const std::string& msg);

class Db {
public:
    Db(const std::string& path, bool create);
    ~Db();
    Db(const Db&) = delete;
    Db& operator=(const Db&) = delete;
    void exec(const std::string& sql);
    sqlite3* raw() const { return db_; }
    [[noreturn]] void raise(const char* what) const;
    int64_t changes() const;
    int tx_depth = 0;  // 1 inside a Tx; a Tx opened inside another is part of the outer one (apply_batch)
    // run by the outermost Tx just before COMMIT, inside the transaction (the ledger's artifact reconcile, schema v6);
    // a throw rolls the whole transaction back
    std::function<void()> before_commit;

    // prepared statements kept for reuse (Stmt takes one and gives it back reset): preparing is most of the cost of a
    // short statement, and a migration or a reconcile runs the same few thousands of times
    sqlite3_stmt* take(std::string_view sql);
    void give(std::string_view sql, sqlite3_stmt* st);

private:
    sqlite3* db_ = nullptr;
    std::map<std::string, std::vector<sqlite3_stmt*>, std::less<>> cache_;
    size_t cached_ = 0;
};

class Stmt {
public:
    Stmt(Db& db, std::string_view sql);
    ~Stmt();
    Stmt(const Stmt&) = delete;
    Stmt& operator=(const Stmt&) = delete;

    Stmt& bind(int i, int64_t v);
    Stmt& bind(int i, int v) { return bind(i, int64_t(v)); }
    Stmt& bind(int i, bool v) { return bind(i, int64_t(v ? 1 : 0)); }
    Stmt& bind(int i, std::string_view v);
    Stmt& bind(int i, const std::string& v) { return bind(i, std::string_view(v)); }
    Stmt& bind(int i, const char* v) { return bind(i, std::string_view(v)); }
    Stmt& bind(int i, std::nullptr_t);
    Stmt& bind(int i, const std::optional<std::string>& v) { return v ? bind(i, *v) : bind(i, nullptr); }
    Stmt& bind(int i, const std::optional<int64_t>& v) { return v ? bind(i, *v) : bind(i, nullptr); }

    template <class... A>
    Stmt& args(const A&... a) {
        int i = 0;
        (bind(++i, a), ...);
        return *this;
    }
    bool step();  // true: a row is available
    void run() {
        while (step()) {
        }
    }
    void reset();

    int64_t i64(int col) const;
    std::string text(int col) const;
    std::optional<std::string> opt_text(int col) const;
    std::optional<int64_t> opt_i64(int col) const;
    bool null(int col) const;
    int type(int col) const;    // SQLITE_INTEGER, SQLITE_FLOAT, SQLITE_TEXT, SQLITE_BLOB, SQLITE_NULL
    double f64(int col) const;

private:
    Db& db_;
    sqlite3_stmt* st_ = nullptr;
    std::string sql_;
};

// BEGIN IMMEDIATE ... COMMIT; rolls back when destroyed uncommitted.
class Tx {
public:
    explicit Tx(Db& db);
    ~Tx();
    void commit();

private:
    Db& db_;
    bool done_ = false;
    bool nested_ = false;
};

int64_t scalar_i64(Db& db, std::string_view sql);

}  // namespace chobo::store
