#include "store/db.h"

#include "chobo.h"
#include "sqlite3.h"

namespace chobo::store {

void invalid(const std::string& msg) { throw StoreError(CHOBO_ERR_INVALID_INPUT, "invalid_input", msg); }
void fail_code(int status, const char* code, const std::string& msg) { throw StoreError(status, code, msg); }

Db::Db(const std::string& path, bool create) {
    int flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | (create ? SQLITE_OPEN_CREATE : 0);
    if (path.rfind("file:", 0) == 0) flags |= SQLITE_OPEN_URI;
    int rc = sqlite3_open_v2(path.c_str(), &db_, flags, nullptr);
    if (rc != SQLITE_OK) {
        std::string m = db_ ? sqlite3_errmsg(db_) : sqlite3_errstr(rc);
        sqlite3_close(db_);
        db_ = nullptr;
        throw StoreError(rc == SQLITE_CANTOPEN ? CHOBO_ERR_INVALID_INPUT : CHOBO_ERR_INTERNAL,
                         rc == SQLITE_CANTOPEN ? "cannot_open" : "db_error", "open " + path + ": " + m);
    }
    sqlite3_extended_result_codes(db_, 1);
    sqlite3_busy_timeout(db_, 5000);
}

Db::~Db() {
    for (auto& [sql, v] : cache_)
        for (sqlite3_stmt* st : v) sqlite3_finalize(st);
    sqlite3_close_v2(db_);
}

namespace {
constexpr size_t kCacheMax = 512;  // statements kept at most
}  // namespace

sqlite3_stmt* Db::take(std::string_view sql) {
    auto it = cache_.find(sql);
    if (it != cache_.end() && !it->second.empty()) {
        sqlite3_stmt* st = it->second.back();
        it->second.pop_back();
        --cached_;
        return st;
    }
    sqlite3_stmt* st = nullptr;
    if (sqlite3_prepare_v2(db_, sql.data(), int(sql.size()), &st, nullptr) != SQLITE_OK) {
        sqlite3_finalize(st);
        raise("prepare");
    }
    return st;
}

void Db::give(std::string_view sql, sqlite3_stmt* st) {
    if (!st) return;
    sqlite3_reset(st);
    sqlite3_clear_bindings(st);
    if (cached_ >= kCacheMax) {
        sqlite3_finalize(st);
        return;
    }
    auto it = cache_.find(sql);
    if (it == cache_.end()) it = cache_.emplace(std::string(sql), std::vector<sqlite3_stmt*>()).first;
    it->second.push_back(st);
    ++cached_;
}

void Db::raise(const char* what) const {
    int rc = sqlite3_extended_errcode(db_);
    std::string m = std::string(what) + ": " + sqlite3_errmsg(db_);
    if ((rc & 0xff) == SQLITE_CONSTRAINT) throw StoreError(CHOBO_ERR_INVALID_INPUT, "constraint", m);
    if ((rc & 0xff) == SQLITE_NOMEM) throw StoreError(CHOBO_ERR_NO_MEMORY, "no_memory", m);
    if ((rc & 0xff) == SQLITE_CORRUPT || (rc & 0xff) == SQLITE_NOTADB) throw StoreError(CHOBO_ERR_INTERNAL, "corrupt", m);
    throw StoreError(CHOBO_ERR_INTERNAL, "db_error", m);
}

void Db::exec(const std::string& sql) {
    char* err = nullptr;
    if (sqlite3_exec(db_, sql.c_str(), nullptr, nullptr, &err) != SQLITE_OK) {
        sqlite3_free(err);
        raise("exec");
    }
}

int64_t Db::changes() const { return sqlite3_changes64(db_); }

Stmt::Stmt(Db& db, std::string_view sql) : db_(db), sql_(sql) { st_ = db.take(sql); }
Stmt::~Stmt() { db_.give(sql_, st_); }

Stmt& Stmt::bind(int i, int64_t v) {
    if (sqlite3_bind_int64(st_, i, v) != SQLITE_OK) db_.raise("bind");
    return *this;
}
Stmt& Stmt::bind(int i, std::string_view v) {
    if (sqlite3_bind_text64(st_, i, v.data(), v.size(), SQLITE_TRANSIENT, SQLITE_UTF8) != SQLITE_OK) db_.raise("bind");
    return *this;
}
Stmt& Stmt::bind(int i, std::nullptr_t) {
    if (sqlite3_bind_null(st_, i) != SQLITE_OK) db_.raise("bind");
    return *this;
}
bool Stmt::step() {
    int rc = sqlite3_step(st_);
    if (rc == SQLITE_ROW) return true;
    if (rc == SQLITE_DONE) return false;
    db_.raise("step");
}
void Stmt::reset() {
    sqlite3_reset(st_);
    sqlite3_clear_bindings(st_);
}
int64_t Stmt::i64(int col) const { return sqlite3_column_int64(st_, col); }
bool Stmt::null(int col) const { return sqlite3_column_type(st_, col) == SQLITE_NULL; }
int Stmt::type(int col) const { return sqlite3_column_type(st_, col); }
double Stmt::f64(int col) const { return sqlite3_column_double(st_, col); }
std::string Stmt::text(int col) const {
    const auto* p = reinterpret_cast<const char*>(sqlite3_column_text(st_, col));
    return p ? std::string(p, size_t(sqlite3_column_bytes(st_, col))) : std::string();
}
std::optional<std::string> Stmt::opt_text(int col) const {
    if (null(col)) return std::nullopt;
    return text(col);
}
std::optional<int64_t> Stmt::opt_i64(int col) const {
    if (null(col)) return std::nullopt;
    return i64(col);
}

Tx::Tx(Db& db) : db_(db) {
    if (db_.tx_depth > 0) {  // inside an outer transaction: its commit or rollback decides
        nested_ = true;
        return;
    }
    db_.exec("BEGIN IMMEDIATE");
    db_.tx_depth = 1;
}
Tx::~Tx() {
    if (nested_) return;
    if (!done_) sqlite3_exec(db_.raw(), "ROLLBACK", nullptr, nullptr, nullptr);
    db_.tx_depth = 0;
}
void Tx::commit() {
    if (nested_) return;
    if (db_.before_commit) db_.before_commit();
    db_.exec("COMMIT");
    done_ = true;
    db_.tx_depth = 0;
}

int64_t scalar_i64(Db& db, std::string_view sql) {
    Stmt s(db, sql);
    return s.step() ? s.i64(0) : 0;
}

}  // namespace chobo::store
