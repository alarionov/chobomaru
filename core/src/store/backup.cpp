// Backup and restore of the household book with SQLite's online backup API.
//
// backup:  a consistent copy of the open book at a given path. The copy is written to "<path>.tmp",
//          checked (quick_check), closed and renamed over <path>, so <path> is either the old file
//          or the complete new copy, never a partial one.
// restore: replaces the open book's content with the content of a backup file. The file is opened
//          read-only and checked first: it must be a SQLite database, pass quick_check, carry a
//          chobo schema version (PRAGMA user_version >= 1 and a meta table) and not be newer than
//          this core ("schema_too_new"). Nothing in the open book changes when a check fails.
//          An older file is migrated forward after the copy (the normal migrations).
#include <cstdio>
#include <filesystem>

#include "chobo.h"
#include "sqlite3.h"
#include "store/ledger.h"
#include "store/schema.h"

namespace chobo::store {
namespace {

std::string path_arg(const J& in) {
    if (!in.is_object() || !in.contains("path") || !in["path"].is_string()) invalid("'path' must be a string");
    return in["path"].get<std::string>();
}

struct RawDb {  // a second connection (the backup target or the restore source)
    sqlite3* db = nullptr;
    RawDb(const std::string& path, int flags, const char* what) {
        if (sqlite3_open_v2(path.c_str(), &db, flags | SQLITE_OPEN_NOMUTEX, nullptr) != SQLITE_OK) {
            std::string m = db ? sqlite3_errmsg(db) : "out of memory";
            sqlite3_close(db);
            db = nullptr;
            fail_code(CHOBO_ERR_INVALID_INPUT, "cannot_open", std::string(what) + " " + path + ": " + m);
        }
        sqlite3_extended_result_codes(db, 1);
        sqlite3_busy_timeout(db, 5000);
    }
    ~RawDb() { sqlite3_close_v2(db); }
    RawDb(const RawDb&) = delete;
    RawDb& operator=(const RawDb&) = delete;

    // first column of the first row as text ("" when there is no row); throws on SQL errors
    std::string scalar(const char* sql, const char* code) {
        sqlite3_stmt* st = nullptr;
        std::string out;
        int rc = sqlite3_prepare_v2(db, sql, -1, &st, nullptr);
        if (rc == SQLITE_OK) {
            rc = sqlite3_step(st);
            if (rc == SQLITE_ROW) {
                const auto* t = reinterpret_cast<const char*>(sqlite3_column_text(st, 0));
                out = t ? t : "";
                rc = SQLITE_OK;
            } else if (rc == SQLITE_DONE) rc = SQLITE_OK;
        }
        std::string m = sqlite3_errmsg(db);
        sqlite3_finalize(st);
        if (rc != SQLITE_OK) fail_code(CHOBO_ERR_INVALID_INPUT, code, m);
        return out;
    }
};

void copy(sqlite3* from, sqlite3* to, const char* what) {
    sqlite3_backup* b = sqlite3_backup_init(to, "main", from, "main");
    if (!b) fail_code(CHOBO_ERR_INTERNAL, "backup_failed", std::string(what) + ": " + sqlite3_errmsg(to));
    int rc = sqlite3_backup_step(b, -1);  // all pages in one step: one consistent read snapshot
    int fin = sqlite3_backup_finish(b);
    if (rc != SQLITE_DONE || fin != SQLITE_OK)
        fail_code((rc & 0xff) == SQLITE_NOMEM ? CHOBO_ERR_NO_MEMORY : CHOBO_ERR_INTERNAL, "backup_failed",
                  std::string(what) + ": " + sqlite3_errstr(rc != SQLITE_DONE ? rc : fin));
}

std::string canonical(const std::string& p) {
    std::error_code ec;
    auto c = std::filesystem::weakly_canonical(std::filesystem::path(p), ec);
    return ec ? p : c.string();
}

std::string main_file(Db& db) {
    const char* f = sqlite3_db_filename(db.raw(), "main");
    return f ? f : "";
}

}  // namespace

OJ Ledger::backup(const J& in) {
    const std::string path = path_arg(in);
    if (path.empty() || path == ":memory:" || path.rfind("file:", 0) == 0) invalid("backup path must be a file path");
    const std::string self = main_file(db_);
    if (!self.empty() && canonical(self) == canonical(path)) invalid("backup path is the open book itself");
    const std::string tmp = path + ".tmp";
    for (const char* s : {"", "-wal", "-shm", "-journal"}) std::remove((tmp + s).c_str());
    int64_t pages = 0;
    {
        RawDb dst(tmp, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, "backup target");
        copy(db_.raw(), dst.db, "backup");
        if (dst.scalar("PRAGMA quick_check", "backup_failed") != "ok") fail_code(CHOBO_ERR_INTERNAL, "backup_failed", "copy fails quick_check");
        // a self-contained single file: no -wal beside it (the copy keeps WAL mode for when it is opened as a book)
        dst.scalar("PRAGMA wal_checkpoint(TRUNCATE)", "backup_failed");
        pages = std::stoll(dst.scalar("PRAGMA page_count", "backup_failed"));
    }
    for (const char* s : {"-wal", "-shm"}) std::remove((tmp + s).c_str());
    std::error_code ec;
    std::filesystem::rename(tmp, path, ec);
    if (ec) {
        std::remove(tmp.c_str());
        fail_code(CHOBO_ERR_INVALID_INPUT, "cannot_open", "backup: cannot move the copy to " + path + ": " + ec.message());
    }
    OJ out = OJ::object();
    out["path"] = path;
    out["schema_version"] = schema_version(db_);
    out["bytes"] = int64_t(std::filesystem::file_size(path, ec));
    out["pages"] = pages;
    return out;
}

OJ Ledger::restore(const J& in) {
    const std::string path = path_arg(in);
    const std::string self = main_file(db_);
    if (!self.empty() && canonical(self) == canonical(path)) invalid("restore path is the open book itself");
    std::error_code ec;
    if (!std::filesystem::is_regular_file(path, ec)) fail_code(CHOBO_ERR_INVALID_INPUT, "cannot_open", "restore: no file " + path);
    RawDb src(path, SQLITE_OPEN_READONLY, "restore source");
    // reading the header detects "file is not a database"
    if (src.scalar("PRAGMA quick_check", "not_a_book") != "ok") fail_code(CHOBO_ERR_INVALID_INPUT, "not_a_book", "restore: the file fails quick_check");
    const int v = std::stoi(src.scalar("PRAGMA user_version", "not_a_book"));
    if (v > schema_latest())
        fail_code(CHOBO_ERR_INVALID_INPUT, "schema_too_new",
                  "backup schema " + std::to_string(v) + " is newer than this core (" + std::to_string(schema_latest()) + ")");
    if (v < 1 || src.scalar("SELECT count(*) FROM sqlite_schema WHERE type='table' AND name='meta'", "not_a_book") != "1")
        fail_code(CHOBO_ERR_INVALID_INPUT, "not_a_book", "restore: the file is not a chobo household book");
    // Atomic (review fix A, 2026-12-13): the backup is copied to a temporary file next to the book and opened there as a
    // book, which runs the same migrations and data steps as an open (run_migrations: the v6 artifacts, the v7
    // remainders, ...). Only a fully migrated copy is copied over the open book, in one backup step (one write
    // transaction): a failure anywhere before leaves the open book exactly as it was.
    const std::string base = !self.empty() ? self : path;
    const std::string tmp = base + ".restore-tmp";
    auto cleanup = [&] {
        for (const char* sfx : {"", "-wal", "-shm", "-journal"}) std::remove((tmp + sfx).c_str());
    };
    cleanup();
    try {
        {
            RawDb t(tmp, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, "restore copy");
            copy(src.db, t.db, "restore");
        }
        Ledger staged(tmp, J{{"create", false}, {"synchronous", "normal"}});
        if (schema_version(staged.db()) != schema_latest())
            fail_code(CHOBO_ERR_INTERNAL, "migration_failed", "restore: the backup did not migrate to the current schema");
        // the touched-artifact TEMP triggers of this connection are dropped while the book's pages are replaced
        drop_artifact_triggers();
        try {
            copy(staged.db().raw(), db_.raw(), "restore");
        } catch (...) {
            if (schema_version(db_) >= 6) artifacts_ready();
            throw;
        }
    } catch (...) {
        cleanup();
        throw;
    }
    cleanup();
    db_.exec("PRAGMA journal_mode=WAL");
    db_.exec("PRAGMA foreign_keys=ON");
    unalloc_ = schema_version(db_) >= 7;
    if (schema_version(db_) >= 6) artifacts_ready();
    OJ out = OJ::object();
    out["path"] = path;
    out["schema_from"] = v;
    out["schema_version"] = schema_version(db_);
    return out;
}

}  // namespace chobo::store
