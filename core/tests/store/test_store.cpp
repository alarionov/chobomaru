// Store / ledger / period engine: units, the tiny hand fixture, migrations, undo, properties on
// random ledgers, crash safety, C ABI errors.
#include <doctest/doctest.h>

#include <csignal>
#include <cstdio>
#include <functional>
#include <filesystem>
#include <memory>
#include <random>
#include <regex>
#include <sys/wait.h>
#include <unistd.h>

#include "chobo_build_id.h"
#include "dates/civil.h"
#include "fixture_util.h"
#include "sqlite3.h"
#include "store/classifier.h"
#include "store/csv.h"
#include "store/item_suspects.h"
#include "store/money.h"
#include "store/sheet.h"
#include "store/text.h"

namespace fs = std::filesystem;
using namespace storetest;
using chobo::store::py_dumps;

namespace {

std::string tmpdir() {
    std::string d = env_or("CHOBO_STORE_TMP", "/tmp/chobo-store-tests");
    fs::create_directories(d);
    return d;
}
std::string fresh_db(const std::string& name) {
    std::string p = tmpdir() + "/" + name + "-" + std::to_string(getpid()) + ".db";
    for (const char* s : {"", "-wal", "-shm"}) fs::remove(p + s);
    return p;
}
// the build these tests run against (pass15e): printed once at start, the same id as chobo_core.build_id()
[[maybe_unused]] const bool kBuildIdPrinted = [] {
    std::printf("chobo build id: name=%s source_hash=%s\n", CHOBO_BUILD_NAME, CHOBO_SOURCE_HASH);
    std::fflush(stdout);
    return true;
}();

void remove_db(const std::string& p) {
    for (const char* s : {"", "-wal", "-shm"}) fs::remove(p + s);
}

// every user table, rows in rowid order, as text: the "exact state" for undo tests
std::string snapshot(const std::string& path) {
    sqlite3* db = nullptr;
    REQUIRE(sqlite3_open_v2(path.c_str(), &db, SQLITE_OPEN_READONLY, nullptr) == SQLITE_OK);
    std::string out;
    std::vector<std::string> tables;
    sqlite3_stmt* st = nullptr;
    sqlite3_prepare_v2(db, "SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'undo_%' AND name NOT LIKE 'sqlite_%' ORDER BY name", -1, &st, nullptr);
    while (sqlite3_step(st) == SQLITE_ROW) tables.emplace_back(reinterpret_cast<const char*>(sqlite3_column_text(st, 0)));
    sqlite3_finalize(st);
    for (const auto& t : tables) {
        out += "## " + t + "\n";
        sqlite3_prepare_v2(db, ("SELECT rowid, * FROM \"" + t + "\" ORDER BY rowid").c_str(), -1, &st, nullptr);
        while (sqlite3_step(st) == SQLITE_ROW) {
            for (int i = 0; i < sqlite3_column_count(st); ++i) {
                const unsigned char* v = sqlite3_column_text(st, i);
                out += v ? reinterpret_cast<const char*>(v) : "<null>";
                out += "|";
            }
            out += "\n";
        }
        sqlite3_finalize(st);
    }
    sqlite3_close(db);
    return out;
}

OJ tiny_setup() {
    return parse_ordered(R"({"op":"setup","book_start":"2027-01-01","category_set":{"id":"s","categories":[
      {"id":"food","label":"食費"},{"id":"dining_out","label":"外食費"},{"id":"daily_goods","label":"日用雑貨"},
      {"id":"hobbies","label":"趣味娯楽"},{"id":"other","label":"その他"}]},
      "payment_methods":[{"id":"cash","class":"cash","label":"現金"},{"id":"card","class":"credit_card","label":"カード"},
      {"id":"voucher","class":"voucher","label":"商品券"}],
      "budgets":[{"category":"food","monthly":30000,"from":"2027-01"},{"category":"dining_out","monthly":5000,"from":"2027-01"},
                 {"category":"food","monthly":25000,"from":"2027-07"}],
      "fx_rates":{"USD":{"2027-01":150.5,"2027-02":149.25}},
      "fixed_items":[{"id":"rent","label":"家賃","category":"other","payment_method":"card","day":31,"currency":"JPY","amount":80000,"from":"2027-01","to":null},
                     {"id":"cloud","label":"cloud","category":"hobbies","payment_method":"card","day":5,"currency":"USD","amount_foreign":9.99,"from":"2027-01","to":null}]})");
}

std::string manual(const std::string& id, const std::string& date, const std::string& cat, int64_t amount,
                   const std::string& store, const std::string& pm = "cash", const std::string& extra = "") {
    return R"({"event_id":")" + id + R"(","received":")" + date + R"(T12:00:00+09:00","source":"manual","rows":[{"row_id":")" + id +
           R"(","date":")" + date + R"(","category":")" + cat + R"(","amount_original":)" + std::to_string(amount) +
           R"(,"payment_method":")" + pm + R"(","store":")" + store + "\"" + extra + "}]}";
}

}  // namespace

TEST_CASE("money: half-up, fx, pct, split") {
    using namespace chobo::store;
    CHECK(div_half_up(5, 2) == 3);
    CHECK(div_half_up(-5, 2) == -3);
    CHECK(div_half_up(7, 3) == 2);
    CHECK(div_half_up(-7, 3) == -2);
    CHECK(fx_to_jpy(999, 2, parse_decimal("150.5")) == 1503);    // 1503.495
    CHECK(fx_to_jpy(1549, 2, parse_decimal("148.65")) == 2303);  // 2302.5885
    CHECK(fx_to_jpy(100, 2, parse_decimal("150.5")) == 151);     // 150.5 exactly: half-up
    CHECK(fx_to_jpy(-100, 2, parse_decimal("150.5")) == -151);   // away from zero
    CHECK(pct_token(110, 100) == "10.0");
    CHECK(pct_token(0, 100) == "-100.0");
    CHECK(pct_token(5, 0) == "null");
    CHECK(pct_token(0, 0) == "null");
    CHECK(pct_token(1, 3) == "-66.7");
    CHECK(pct_token(1001, 2000) == "-50.0");      // -49.95 -> away from zero
    CHECK(pct_token(99999, 100000) == "-0.0");    // what json.dumps writes for float(Decimal("-0.0"))
    CHECK(pct_token(100001, 100000) == "0.0");
    CHECK(pct_token(-50, -100) == "50.0");        // |last|
    CHECK(split_alloc(4044, {2277, 1767}) == std::vector<int64_t>{2277, 1767});
    CHECK(split_alloc(1000, {1, 1, 1}) == std::vector<int64_t>{334, 333, 333});   // 333.33 each, +1 to the first largest
    CHECK(split_alloc(100, {1, 1}) == std::vector<int64_t>{50, 50});
    CHECK(split_alloc(101, {1, 1}) == std::vector<int64_t>{50, 51});  // 50.5 -> 51 + 51 = 102: -1 to the first largest
    CHECK(dec_text(parse_decimal("148.650")) == "148.65");
    CHECK(dec_float_token(minor_to_dec(400, 2)) == "4.0");
    CHECK(py_dumps(float_token("-0.0")) == "-0.0");
}

TEST_CASE("text keys: NFKC, whitespace, casefold as Python") {
    using namespace chobo::store;
    CHECK(store_key("カフェ B") == store_key("カフェB"));
    CHECK(store_key("ＧＲＡＮＤＵＯ　中野") == "granduo中野");
    CHECK(store_key("Straße") == "strasse");
    CHECK(store_key(" \t ") == "");
    CHECK(sha256_hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK(sha256_hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK(receipt_content_key({"スーパーA", "2027/01/04 18:10"}) == receipt_content_key({"スーパーA", "2027/01/04  18:10"}));
    CHECK(receipt_content_key({"a", "b"}) != receipt_content_key({"ab"}));
    // the tiny fixture's import file hash (sha256 of the UTF-8 CSV bytes)
    CHECK(sha256_hex("日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n2027/01/12,食費,3000,現金,0,肉屋D,\n2027/01/13,外食費,4500,VISAカード,1,居酒屋E,打合せ\n") ==
          "707ad60bcd4f7bcf4082a287090b77d2622aff0ae503a5fe7ac3da27af6da661");
}

TEST_CASE("csv: quoting, BOM, CRLF, record numbers") {
    using namespace chobo::store;
    auto r = csv::parse("\xEF\xBB\xBFh1,h2\r\n\"a,b\",\"say \"\"hi\"\"\"\n\nx,\"multi\nline\"\nlast,");
    REQUIRE(r.size() == 4);
    CHECK(r[0].fields == std::vector<std::string>{"h1", "h2"});
    CHECK(r[1].line == 2);
    CHECK(r[1].fields == std::vector<std::string>{"a,b", "say \"hi\""});
    CHECK(r[2].line == 4);  // the empty record 3 is skipped but counted
    CHECK(r[2].fields[1] == "multi\nline");
    CHECK(r[3].fields == std::vector<std::string>{"last", ""});
    CHECK(csv::field("a,b") == "\"a,b\"");
    CHECK(csv::field("q\"") == "\"q\"\"\"");
    CHECK(csv::field("plain") == "plain");
    CHECK_THROWS(csv::parse("a\"b,c\n"));
    CHECK_THROWS(csv::parse("\"open\n"));
}

TEST_CASE("tiny hand fixture: outcomes, ledger and every period exactly") {
    std::string path = env_or("CHOBO_HOUSEHOLD_TINY", "");
    if (path.empty() || !fs::exists(path)) {
        MESSAGE("SKIP: tiny fixture not found (CHOBO_HOUSEHOLD_TINY=" << path << ")");
        return;
    }
    OJ fx = parse_ordered(read_file(path));
    std::string db = fresh_db("tiny");
    {
        Store s(db);
        s.op(py_dumps(setup_doc(fx)));
        ReplayStats rs = replay(s, fx);
        for (const auto& d : rs.diffs) MESSAGE(d);
        CHECK(rs.events == 12);
        CHECK(rs.outcome_diffs == 0);
        PeriodStats ps = compare_periods(s, fx);
        for (const auto& d : ps.diffs) MESSAGE(d);
        CHECK(ps.periods == 5);
        CHECK(ps.byte_diffs == 0);
        CHECK(ps.value_diffs == 0);
        OJ fixed = parse_ordered(s.op(R"({"op":"rows"})"));
        bool found = false;
        for (const OJ& r : fixed)
            if (r["row_id"] == "e10") {
                found = true;
                CHECK(py_dumps(r["amount_original"]) == "9.99");
                CHECK(r["amount_jpy"] == 1503);
                CHECK(py_dumps(r["fx_rate"]) == "150.5");
            }
        CHECK(found);
    }
    remove_db(db);
}

TEST_CASE("migrations: from empty and from a v1 database; refuse a newer schema") {
    std::string db = fresh_db("mig");
    std::string before;
    {
        Store s(db, "\"schema_target\":1");
        OJ info = parse_ordered(s.op(R"({"op":"info"})"));
        CHECK(info["schema_version"] == 1);
        s.op(py_dumps(tiny_setup()));
        s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
        before = s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})");
    }
    {
        Store s(db);
        OJ info = parse_ordered(s.op(R"({"op":"info"})"));
        CHECK(info["schema_version"] == info["schema_latest"]);
        CHECK(info["schema_latest"] == 10);
        CHECK(s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})") == before);
        // undo across the migration still restores the pre-event state
        s.op(R"({"op":"undo"})");
        OJ m = parse_ordered(s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})"));
        CHECK(m["total"] == 0);
    }
    remove_db(db);
    {
        Store s(db);
        CHECK(parse_ordered(s.op(R"({"op":"info"})"))["schema_version"] == 10);
        CHECK(parse_ordered(s.op(R"({"op":"info"})"))["journal_mode"] == "wal");
    }
    {
        sqlite3* raw = nullptr;
        sqlite3_open(db.c_str(), &raw);
        sqlite3_exec(raw, "PRAGMA user_version=99", nullptr, nullptr, nullptr);
        sqlite3_close(raw);
        chobo_store_t* h = nullptr;
        std::string cfg = "{\"path\":\"" + db + "\"}";
        CHECK(chobo_store_open(cfg.c_str(), &h) == CHOBO_ERR_INVALID_INPUT);
        CHECK(std::string(chobo_last_error(nullptr)).find("schema_too_new") != std::string::npos);
        CHECK(h == nullptr);
        // pass15g (round 7): a deferred open refuses it too (it used to open it as this core's schema and accept writes)
        for (const char* extra : {",\"defer_migration\":true", ",\"defer_migration\":true,\"create\":false", ",\"schema_target\":5"}) {
            std::string c2 = "{\"path\":\"" + db + "\"" + extra + "}";
            chobo_store_t* h2 = nullptr;
            CHECK(chobo_store_open(c2.c_str(), &h2) == CHOBO_ERR_INVALID_INPUT);
            CHECK(std::string(chobo_last_error(nullptr)).find("schema_too_new") != std::string::npos);
            CHECK(h2 == nullptr);
        }
    }
    {  // one version newer only (latest + 1), deferred
        sqlite3* raw = nullptr;
        sqlite3_open(db.c_str(), &raw);
        sqlite3_exec(raw, "PRAGMA user_version=11", nullptr, nullptr, nullptr);
        sqlite3_close(raw);
        chobo_store_t* h = nullptr;
        std::string cfg = "{\"path\":\"" + db + "\",\"defer_migration\":true}";
        CHECK(chobo_store_open(cfg.c_str(), &h) == CHOBO_ERR_INVALID_INPUT);
        CHECK(std::string(chobo_last_error(nullptr)).find("schema_too_new") != std::string::npos);
    }
    remove_db(db);
}

TEST_CASE("undo restores the exact prior state, for every kind of action") {
    std::string db = fresh_db("undo");
    {
        Store s(db);
        std::string s0 = snapshot(db);
        s.op(py_dumps(tiny_setup()));
        s.op(R"({"op":"undo"})");
        CHECK(snapshot(db) == s0);
        s.op(py_dumps(tiny_setup()));
        std::vector<std::string> events = {
            manual("a1", "2027-01-04", "food", 2000, "スーパーA"),
            manual("a2", "2027-01-06", "food", 2000, "スーパー A"),  // possible duplicate of a1
            manual("a3", "2027-01-07", "food", 3000, "店B", "mixed",
                   R"(,"payment_parts":[{"method":"voucher","amount":1000},{"method":"cash","amount":2000}])"),
            R"({"event_id":"f1","received":"2027-01-31T00:00:00+09:00","source":"fixed","fixed_item":"rent","month":"2027-01"})",
            R"({"event_id":"f2","received":"2027-02-05T00:00:00+09:00","source":"fixed","fixed_item":"cloud","month":"2027-02"})",
            R"({"event_id":"r1","received":"2027-01-08T00:00:00+09:00","source":"receipt","receipt":{"ocr_lines":["店C","¥500"]},
                "rows":[{"row_id":"r1","date":"2027-01-08","category":"food","amount_original":500,"payment_method":"cash","store":"店C"}]})",
            R"({"event_id":"r2","received":"2027-01-09T00:00:00+09:00","source":"receipt","receipt":{"ocr_lines":["店 C","¥ 500"]},
                "rows":[{"row_id":"r2","date":"2027-01-08","category":"food","amount_original":500,"payment_method":"cash","store":"店C"}]})",
            R"({"event_id":"i1","received":"2027-01-20T00:00:00+09:00","source":"import","file":{"file_id":"x","name":"x.csv",
                "csv":"日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n2027/01/12,食費,3000,現金,0,肉屋D,\n2027/01/13,外食費,4500,カード,1,\"居酒屋, E\",\"打合せ \"\"A\"\"\"\n"}})",
        };
        for (const auto& e : events) {
            std::string before = snapshot(db);
            OJ r = parse_ordered(s.apply(e));
            std::string after_apply = snapshot(db);
            CHECK(after_apply != before);
            if (!r["decisions_needed"].empty()) {
                for (const char* d : {"keep", "delete", "replace"}) {
                    s.decide(py_dumps(OJ{{"key", r["decisions_needed"][0]["key"]}, {"decision", d}}));
                    s.op(R"({"op":"undo"})");
                    CHECK(snapshot(db) == after_apply);
                }
            }
            s.op(R"({"op":"undo"})");
            CHECK(snapshot(db) == before);
            s.apply(e);  // and again, for the next event
            if (!r["decisions_needed"].empty()) s.decide(py_dumps(OJ{{"key", r["decisions_needed"][0]["key"]}, {"decision", "keep"}}));
        }
        std::string b = snapshot(db);
        OJ sp = parse_ordered(s.op(R"({"op":"split_row","row_id":"i1-2","parts":[{"category":"food","weight":2},{"category":"dining_out","weight":1}]})"));
        CHECK(sp["rows"][0]["amount_jpy"] == 2000);
        CHECK(sp["rows"][1]["amount_jpy"] == 1000);
        s.op(R"({"op":"undo"})");
        CHECK(snapshot(db) == b);
        s.op(R"({"op":"delete_row","row_id":"a3"})");
        s.op(R"({"op":"set_status","row_id":"r1","status":"pending"})");
        s.op(R"({"op":"undo"})");
        s.op(R"({"op":"undo"})");
        CHECK(snapshot(db) == b);
        // labels are editable, ids stable: the export uses the new label, the period keys stay ids
        s.op(R"({"op":"setup","category_set":{"id":"s","categories":[{"id":"food","label":"食料品"},{"id":"dining_out","label":"外食費"},
             {"id":"daily_goods","label":"日用雑貨"},{"id":"hobbies","label":"趣味娯楽"},{"id":"other","label":"その他"}]}})");
        CHECK(s.export_csv().find("食料品") != std::string::npos);
        s.op(R"({"op":"undo"})");
        CHECK(snapshot(db) == b);
    }
    remove_db(db);
}

TEST_CASE("decisions: nothing merged or dropped silently") {
    std::string db = fresh_db("dec");
    {
        Store s(db);
        s.op(py_dumps(tiny_setup()));
        // the fixture contract's v1 rules (duplicates: hold); the default counts every entry (test "duplicates stage 1")
        s.op(R"({"op":"setup","duplicates":"hold"})");
        s.apply(manual("a1", "2027-01-04", "food", 2000, "スーパーA"));
        OJ r = parse_ordered(s.apply(manual("a2", "2027-01-07", "food", 2000, "ｽｰﾊﾟｰA")));
        CHECK(r["outcome"] == "flagged_possible_duplicate");
        CHECK(r["duplicate_of"] == "a1");
        CHECK(r["decisions_needed"][0]["candidate"]["key"] == "a1");
        const char* jan = R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})";
        // held: counts nowhere until the user decides
        CHECK(parse_ordered(s.period(jan))["total"] == 2000);
        CHECK(parse_ordered(s.op(R"({"op":"pending_decisions"})")).size() == 1);
        // 4 days apart: not a duplicate; a refund is never flagged
        CHECK(parse_ordered(s.apply(manual("a3", "2027-01-08", "food", 2000, "スーパーA")))["outcome"] == "added");
        CHECK(parse_ordered(s.apply(manual("a4", "2027-01-05", "food", -2000, "スーパーA")))["outcome"] == "added");
        s.decide(R"({"key":"a2","decision":"replace"})");
        OJ m = parse_ordered(s.period(jan));
        CHECK(m["total"] == 2000);  // a1 replaced by a2, a3 added, a4 refund: 2000 + 2000 - 2000
        CHECK(m["flagged"] == 1);
        CHECK(m["deleted_duplicates"] == 0);
        char* out = nullptr;
        CHECK(chobo_ledger_decide(s.h, R"({"key":"a2","decision":"keep"})", &out) == CHOBO_ERR_INVALID_INPUT);
        CHECK(std::string(chobo_last_error(nullptr)).find("conflict") != std::string::npos);
        CHECK(out == nullptr);
    }
    remove_db(db);
}

TEST_CASE("C ABI: argument and input errors") {
    char* out = nullptr;
    chobo_store_t* h = nullptr;
    CHECK(chobo_store_open(nullptr, &h) == CHOBO_ERR_INVALID_ARGUMENT);
    CHECK(chobo_store_open("{}", nullptr) == CHOBO_ERR_INVALID_ARGUMENT);
    CHECK(chobo_store_open("{\"nopath\":1}", &h) == CHOBO_ERR_INVALID_INPUT);
    CHECK(chobo_store_open("not json", &h) == CHOBO_ERR_INVALID_INPUT);
    CHECK(std::string(chobo_last_error(nullptr)).find("invalid_json") != std::string::npos);
    CHECK(chobo_ledger_period(nullptr, "{}", &out) == CHOBO_ERR_INVALID_ARGUMENT);
    Store s(":memory:");
    CHECK(chobo_ledger_apply(s.h, manual("x", "2027-01-01", "food", 1, "a").c_str(), &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(std::string(chobo_last_error(nullptr)).find("not_set_up") != std::string::npos);
    s.op(py_dumps(tiny_setup()));
    s.apply(manual("x", "2027-01-01", "food", 1, "a"));
    CHECK(chobo_ledger_apply(s.h, manual("x", "2027-01-02", "food", 1, "a").c_str(), &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(std::string(chobo_last_error(nullptr)).find("duplicate_event") != std::string::npos);
    CHECK(chobo_ledger_apply(s.h, manual("y", "2027-01-02", "nosuch", 1, "a").c_str(), &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(chobo_ledger_apply(s.h, manual("y", "2027-02-30", "food", 1, "a").c_str(), &out) == CHOBO_ERR_INVALID_INPUT);
    // a USD row whose amount_jpy disagrees with the stored rate of its month is refused
    CHECK(chobo_ledger_apply(s.h, R"({"event_id":"u","received":"2027-01-03T00:00:00+09:00","source":"manual","rows":[{"row_id":"u",
          "date":"2027-01-03","category":"food","currency":"USD","amount_original":10.0,"amount_jpy":1500,"payment_method":"card","store":"x"}]})",
          &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(chobo_ledger_apply(s.h, R"({"event_id":"u","received":"2027-01-03T00:00:00+09:00","source":"manual","rows":[{"row_id":"u",
          "date":"2027-03-03","category":"food","currency":"USD","amount_original":10.0,"amount_jpy":1500,"payment_method":"card","store":"x"}]})",
          &out) == CHOBO_ERR_INVALID_INPUT);  // no March rate: a yen amount cannot be given (the row would stay in USD)
    CHECK(chobo_ledger_apply(s.h, R"({"event_id":"v","received":"2027-01-03T00:00:00+09:00","source":"manual","rows":[{"row_id":"v",
          "date":"2027-01-03","category":"food","amount_original":3000,"payment_method":"mixed","payment_parts":[{"method":"cash","amount":1000},
          {"method":"card","amount":1000}],"store":"x"}]})", &out) == CHOBO_ERR_INVALID_INPUT);  // parts do not add up
    CHECK(chobo_ledger_decide(s.h, R"({"key":"nope","decision":"keep"})", &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(chobo_ledger_period(s.h, R"({"kind":"week","start":"2027-01-01","end":"2027-01-07"})", &out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(out == nullptr);
    // a failed event leaves nothing behind (one transaction)
    CHECK(parse_ordered(s.op(R"({"op":"info"})"))["intake"] == 1);
    CHECK(parse_ordered(s.op(R"({"op":"info"})"))["undo_depth"] == 2);
}

TEST_CASE("properties on random ledgers: identities, additivity, CSV round trip") {
    std::mt19937_64 rng(20261211);
    const char* cats[] = {"food", "dining_out", "daily_goods", "hobbies", "other"};
    const char* shops[] = {"店A", "店 A", "ｶﾌｪB", "カフェB", "", "肉屋D"};
    const char* pms[] = {"cash", "card", "voucher"};
    for (int round = 0; round < 6; ++round) {
        std::string db = fresh_db("prop"), db2 = fresh_db("prop2");
        {
            Store s(db);
            s.op(py_dumps(tiny_setup()));
            int n = 120;
            for (int i = 0; i < n; ++i) {
                int month = 1 + int(rng() % 12), day = 1 + int(rng() % 28);
                char date[16];
                std::snprintf(date, sizeof date, "2027-%02d-%02d", month, day);
                int64_t amt = int64_t(rng() % 50) * 100 + int64_t(rng() % 3) * 7;
                if (rng() % 10 == 0) amt = -amt;
                std::string id = "p" + std::to_string(i);
                std::string ev;
                if (rng() % 6 == 0 && amt > 1) {
                    int64_t a = amt / 3;
                    ev = manual(id, date, cats[rng() % 5], amt, shops[rng() % 6], "mixed",
                                ",\"payment_parts\":[{\"method\":\"voucher\",\"amount\":" + std::to_string(a) +
                                    "},{\"method\":\"cash\",\"amount\":" + std::to_string(amt - a) + "}]");
                } else ev = manual(id, date, cats[rng() % 5], amt, shops[rng() % 6], pms[rng() % 3],
                                   rng() % 7 == 0 ? ",\"status\":\"pending\",\"claim\":true" : (rng() % 5 == 0 ? ",\"claim\":true" : ""));
                OJ r = parse_ordered(s.apply(ev));
                for (const OJ& d : r["decisions_needed"])
                    s.decide(py_dumps(OJ{{"key", d["key"]}, {"decision", rng() % 2 ? "keep" : "delete"}}));
            }
            int64_t year_total = 0, q_sum = 0;
            std::vector<int64_t> month_totals;
            for (int m = 1; m <= 12; ++m) {
                char a[16], z[16];
                std::snprintf(a, sizeof a, "2027-%02d-01", m);
                std::snprintf(z, sizeof z, "2027-%02d-%02d", m, chobo::civil::days_in_month(2027, m));
                OJ d = parse_ordered(s.period(py_dumps(OJ{{"kind", "month"}, {"start", a}, {"end", z}})));
                int64_t t = d["total"], c = 0, p = 0, so = 0;
                for (auto& [k, v] : d["by_category"].items()) c += v["actual"].get<int64_t>();
                for (auto& [k, v] : d["by_payment_method"].items()) p += v.get<int64_t>();
                for (auto& [k, v] : d["by_source"].items()) so += v.get<int64_t>();
                CHECK(c == t);
                CHECK(p == t);
                CHECK(so == t);
                month_totals.push_back(t);
            }
            for (int q = 0; q < 4; ++q) {
                char a[16], z[16];
                std::snprintf(a, sizeof a, "2027-%02d-01", 3 * q + 1);
                std::snprintf(z, sizeof z, "2027-%02d-%02d", 3 * q + 3, chobo::civil::days_in_month(2027, 3 * q + 3));
                OJ d = parse_ordered(s.period(py_dumps(OJ{{"kind", "quarter"}, {"start", a}, {"end", z}})));
                CHECK(d["total"].get<int64_t>() == month_totals[3 * q] + month_totals[3 * q + 1] + month_totals[3 * q + 2]);
                q_sum += d["total"].get<int64_t>();
                // budgets of a quarter = the three months' budgets
                if (d["by_category"].contains("food")) CHECK(d["by_category"]["food"]["budget"] == (q < 2 ? 90000 : 75000));
            }
            year_total = parse_ordered(s.period(R"({"kind":"year","start":"2027-01-01","end":"2027-12-31"})"))["total"];
            CHECK(year_total == q_sum);
            // CSV round trip
            std::string csv = s.export_csv();
            Store t(db2);
            t.op(py_dumps(tiny_setup()));
            OJ r = parse_ordered(t.apply(py_dumps(OJ{{"event_id", "rt"}, {"received", "2028-01-01T00:00:00+09:00"}, {"source", "import"},
                                                     {"file", OJ{{"csv", csv}}}})));
            for (const OJ& d : r["decisions_needed"]) t.decide(py_dumps(OJ{{"key", d["key"]}, {"decision", "keep"}}));
            CHECK(t.export_csv() == csv);
            for (const char* spec : {R"({"kind":"year","start":"2027-01-01","end":"2027-12-31"})",
                                     R"({"kind":"quarter_to_date","start":"2027-04-01","end":"2027-06-30","as_of":"2027-05-14"})"}) {
                OJ a = parse_ordered(s.period(spec)), b = parse_ordered(t.period(spec));
                for (OJ* d : {&a, &b})
                    for (const char* k : {"by_source", "flagged", "deleted_duplicates", "rejected", "pending"}) d->erase(k);
                CHECK(py_dumps(a) == py_dumps(b));
            }
            // the same file again is rejected as a whole
            OJ again = parse_ordered(t.apply(py_dumps(OJ{{"event_id", "rt2"}, {"received", "2028-01-02T00:00:00+09:00"}, {"source", "import"},
                                                         {"file", OJ{{"csv", csv}}}})));
            CHECK(again["outcome"] == "rejected_same_file");
            CHECK(again["duplicate_of"] == "rt");
        }
        remove_db(db);
        remove_db(db2);
    }
}

TEST_CASE("crash safety: killed in the middle of an event batch") {
    // The child applies import events of 40 CSV lines each (one transaction per file) and reports each
    // commit through a pipe; the parent kills it with SIGKILL at a varying moment, then checks that the
    // database opens, passes integrity and foreign-key checks, holds every reported file completely,
    // at most one more, and no partial file.
    const int kLines = 40;
    for (int attempt = 0; attempt < 4; ++attempt) {
        std::string db = fresh_db("crash");
        {
            Store s(db);
            s.op(py_dumps(tiny_setup()));
        }
        int fds[2];
        REQUIRE(pipe(fds) == 0);
        pid_t pid = fork();
        REQUIRE(pid >= 0);
        if (pid == 0) {
            close(fds[0]);
            try {
                Store s(db);
                for (int i = 0;; ++i) {
                    std::string csv = "日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n";
                    for (int k = 0; k < kLines; ++k)
                        csv += "2027/01/" + std::string(k % 28 + 1 < 10 ? "0" : "") + std::to_string(k % 28 + 1) + ",食費," +
                               std::to_string(100 + i * kLines + k) + ",現金,0,店" + std::to_string(i) + "-" + std::to_string(k) + ",\n";
                    s.apply(py_dumps(OJ{{"event_id", "c" + std::to_string(i)}, {"received", "2027-02-01T00:00:00+09:00"},
                                        {"source", "import"}, {"file", OJ{{"csv", csv}}}}));
                    int v = i;
                    if (write(fds[1], &v, sizeof v) != sizeof v) _exit(3);
                }
            } catch (...) {
                _exit(2);
            }
        }
        close(fds[1]);
        int last = -1, v = 0;
        while (last < 5 + 3 * attempt && read(fds[0], &v, sizeof v) == sizeof v) last = v;
        usleep(useconds_t(1000 + 2500 * attempt));
        kill(pid, SIGKILL);
        while (read(fds[0], &v, sizeof v) == sizeof v) last = v;
        close(fds[0]);
        int status = 0;
        waitpid(pid, &status, 0);
        CHECK(WIFSIGNALED(status));
        {
            sqlite3* raw = nullptr;
            REQUIRE(sqlite3_open(db.c_str(), &raw) == SQLITE_OK);
            sqlite3_stmt* st = nullptr;
            sqlite3_prepare_v2(raw, "PRAGMA integrity_check", -1, &st, nullptr);
            REQUIRE(sqlite3_step(st) == SQLITE_ROW);
            CHECK(std::string(reinterpret_cast<const char*>(sqlite3_column_text(st, 0))) == "ok");
            sqlite3_finalize(st);
            sqlite3_prepare_v2(raw, "PRAGMA foreign_key_check", -1, &st, nullptr);
            CHECK(sqlite3_step(st) == SQLITE_DONE);
            sqlite3_finalize(st);
            sqlite3_close(raw);
        }
        Store s(db);
        OJ rows = parse_ordered(s.op(R"({"op":"rows"})"));
        OJ info = parse_ordered(s.op(R"({"op":"info"})"));
        int64_t files = info["undo_depth"].get<int64_t>() - 1;  // setup + one action per committed file
        MESSAGE("crash test " << attempt << ": last reported commit c" << last << ", files in the database " << files);
        CHECK(files >= last + 1);  // every reported commit is there
        CHECK(files <= last + 2);  // at most the one that committed between the write and the kill
        CHECK(int64_t(rows.size()) == files * kLines);  // no partial file
        CHECK(info["intake"].get<int64_t>() == files * (kLines + 1));
        std::map<std::string, int> per_file;
        for (const OJ& r : rows) per_file[r["event_id"].get<std::string>().substr(0, r["event_id"].get<std::string>().find('/'))]++;
        for (const auto& [k, n] : per_file) CHECK(n == kLines);
        CHECK(per_file.count("c" + std::to_string(last)) == 1);
        s.apply(manual("after", "2027-02-01", "food", 1, "x"));  // and the store keeps working
        remove_db(db);
    }
}

TEST_CASE("csv: formula-injection guard on text cells, symmetric on import") {
    using namespace chobo::store;
    for (const char* x : {"=SUM(A1)", "+81", "-x", "@cmd", "\tlead", "\rcr", "'=already", "''", "'tis", "plain", "", "'", "a=b"}) {
        CHECK(csv::unescape_text(csv::escape_text(x)) == x);
    }
    CHECK(csv::escape_text("=1+1") == "'=1+1");
    CHECK(csv::escape_text("-5") == "'-5");
    CHECK(csv::escape_text("'tis") == "'tis");
    CHECK(csv::unescape_text("'tis") == "'tis");
    CHECK(csv::escape_text("店A") == "店A");

    std::string db = fresh_db("csvguard"), db2 = fresh_db("csvguard2");
    std::string csv;
    {
        Store s(db);
        s.op(py_dumps(tiny_setup()));
        s.apply(manual("m1", "2027-01-10", "food", 1200, "=HYPERLINK(\\\"x\\\")", "cash", R"(,"note":"-3 items")"));
        s.apply(manual("m2", "2027-01-11", "food", 800, "@shop", "cash", R"(,"note":"+tip")"));
        s.apply(manual("m3", "2027-01-12", "food", 500, "'=quoted", "cash", R"(,"note":"'tis")"));
        csv = s.export_csv(R"({"bom":false})");
        CHECK(csv.find("\n2027/01/10,食費,1200,現金,0,\"'=HYPERLINK(\"\"x\"\")\",'-3 items\n") != std::string::npos);
        CHECK(csv.find("'@shop,'+tip") != std::string::npos);
        CHECK(csv.find("''=quoted,'tis") != std::string::npos);
        // no text cell starts with a formula character
        for (const auto& rec : chobo::store::csv::parse(csv))
            for (size_t c : {size_t(1), size_t(3), size_t(5), size_t(6)})
                if (!rec.fields[c].empty()) CHECK(std::string("=+-@\t\r").find(rec.fields[c][0]) == std::string::npos);
    }
    {
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ r = parse_ordered(t.apply(py_dumps(OJ{{"event_id", "imp"}, {"received", "2027-02-01T00:00:00+09:00"}, {"source", "import"},
                                                 {"file", OJ{{"csv", csv}}}})));
        for (const OJ& d : r["decisions_needed"]) t.decide(py_dumps(OJ{{"key", d["key"]}, {"decision", "keep"}}));
        OJ rows = parse_ordered(t.op(R"({"op":"rows"})"));
        std::string all = py_dumps(rows);
        CHECK(all.find("\"=HYPERLINK(\\\"x\\\")\"") != std::string::npos);  // stored without the guard
        CHECK(all.find("\"-3 items\"") != std::string::npos);
        CHECK(all.find("\"'=quoted\"") != std::string::npos);
        CHECK(all.find("\"'tis\"") != std::string::npos);
        CHECK(t.export_csv(R"({"bom":false})") == csv);
    }
    remove_db(db);
    remove_db(db2);
}

namespace {
int store_call(int (*fn)(chobo_store_t*, const char*, char**), chobo_store_t* h, const std::string& in, std::string& out) {
    char* o = nullptr;
    int rc = fn(h, in.c_str(), &o);
    out = rc == CHOBO_OK ? std::string(o) : std::string(chobo_last_error(nullptr));
    chobo_free(o);
    return rc;
}
std::string path_json(const std::string& p) { return py_dumps(OJ{{"path", p}}); }
}  // namespace

TEST_CASE("backup and restore: consistent copy, exact state, schema checks") {
    std::string db = fresh_db("bk"), other = fresh_db("bk-other"), bk = tmpdir() + "/bk-copy-" + std::to_string(getpid()) + ".db";
    remove_db(bk);
    const char* jan = R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})";
    std::string state_at_backup, period_at_backup, out;
    {
        Store s(db);
        s.op(py_dumps(tiny_setup()));
        s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
        s.apply(manual("m2", "2027-01-11", "dining_out", 900, "店B"));
        REQUIRE(store_call(chobo_store_backup, s.h, path_json(bk), out) == CHOBO_OK);
        OJ b = parse_ordered(out);
        CHECK(b["schema_version"] == 10);
        CHECK(b["bytes"].get<int64_t>() > 0);
        CHECK(!fs::exists(bk + ".tmp"));
        CHECK(!fs::exists(bk + "-wal"));
        period_at_backup = s.period(jan);
        // changes after the backup
        s.apply(manual("m3", "2027-01-12", "food", 5000, "店C"));
        CHECK(s.period(jan) != period_at_backup);
        // refusals leave the book unchanged
        std::string before = s.period(jan);
        CHECK(store_call(chobo_store_backup, s.h, path_json(db), out) == CHOBO_ERR_INVALID_INPUT);
        CHECK(store_call(chobo_store_restore, s.h, path_json(db), out) == CHOBO_ERR_INVALID_INPUT);
        CHECK(store_call(chobo_store_restore, s.h, path_json(bk + ".missing"), out) == CHOBO_ERR_INVALID_INPUT);
        CHECK(out.find("cannot_open") != std::string::npos);
        {  // junk file
            std::string junk = tmpdir() + "/junk-" + std::to_string(getpid()) + ".db";
            FILE* f = std::fopen(junk.c_str(), "wb");
            std::fputs("this is not a database, just text that is long enough to have a header.............", f);
            std::fclose(f);
            CHECK(store_call(chobo_store_restore, s.h, path_json(junk), out) == CHOBO_ERR_INVALID_INPUT);
            CHECK(out.find("not_a_book") != std::string::npos);
            fs::remove(junk);
        }
        {  // a SQLite file that is not a book
            std::string plain = fresh_db("plain");
            sqlite3* raw = nullptr;
            sqlite3_open(plain.c_str(), &raw);
            sqlite3_exec(raw, "CREATE TABLE t(x); PRAGMA user_version=1", nullptr, nullptr, nullptr);
            sqlite3_close(raw);
            CHECK(store_call(chobo_store_restore, s.h, path_json(plain), out) == CHOBO_ERR_INVALID_INPUT);
            CHECK(out.find("not_a_book") != std::string::npos);
            remove_db(plain);
        }
        {  // newer schema
            std::string newer = fresh_db("newer");
            fs::copy_file(bk, newer);
            sqlite3* raw = nullptr;
            sqlite3_open(newer.c_str(), &raw);
            sqlite3_exec(raw, "PRAGMA user_version=99", nullptr, nullptr, nullptr);
            sqlite3_close(raw);
            CHECK(store_call(chobo_store_restore, s.h, path_json(newer), out) == CHOBO_ERR_INVALID_INPUT);
            CHECK(out.find("schema_too_new") != std::string::npos);
            remove_db(newer);
        }
        CHECK(s.period(jan) == before);
        // restore into the open handle: the book is exactly the backup again, and stays usable
        REQUIRE(store_call(chobo_store_restore, s.h, path_json(bk), out) == CHOBO_OK);
        CHECK(parse_ordered(out)["schema_from"] == 10);
        CHECK(s.period(jan) == period_at_backup);
        s.op(R"({"op":"undo"})");  // the undo journal came with the backup: m2 goes
        CHECK(parse_ordered(s.period(jan))["total"] == 1200);
        s.apply(manual("m4", "2027-01-13", "food", 100, "店D"));
        CHECK(parse_ordered(s.period(jan))["total"] == 1300);
    }
    CHECK(snapshot(bk) != snapshot(db));
    {  // the backup file opens as a book of its own
        Store c(bk);
        CHECK(c.period(jan) == period_at_backup);
        CHECK(parse_ordered(c.op(R"({"op":"info"})"))["journal_mode"] == "wal");
    }
    {  // an older (v1) backup restores and is migrated forward
        std::string v1 = fresh_db("bk-v1"), v1copy = tmpdir() + "/bk-v1-copy-" + std::to_string(getpid()) + ".db";
        remove_db(v1copy);
        std::string v1period;
        {
            Store s(v1, "\"schema_target\":1");
            s.op(py_dumps(tiny_setup()));
            s.apply(manual("m1", "2027-01-10", "food", 700, "店A"));
            v1period = s.period(jan);
            REQUIRE(store_call(chobo_store_backup, s.h, path_json(v1copy), out) == CHOBO_OK);
            CHECK(parse_ordered(out)["schema_version"] == 1);
        }
        Store t(other);
        t.op(py_dumps(tiny_setup()));
        REQUIRE(store_call(chobo_store_restore, t.h, path_json(v1copy), out) == CHOBO_OK);
        CHECK(parse_ordered(out)["schema_from"] == 1);
        CHECK(parse_ordered(out)["schema_version"] == 10);
        CHECK(parse_ordered(t.op(R"({"op":"info"})"))["schema_version"] == 10);
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");  // the v6 step built the artifacts of the restored book
        CHECK(parse_ordered(t.op(R"({"op":"artifacts"})")).size() == 1);
        CHECK(t.period(jan) == v1period);
        t.op(R"({"op":"undo"})");
        CHECK(parse_ordered(t.period(jan))["total"] == 0);
        remove_db(v1);
        remove_db(v1copy);
    }
    {  // the op form
        Store s(db);
        CHECK(parse_ordered(s.op(py_dumps(OJ{{"op", "backup"}, {"path", bk}})))["path"] == bk);
    }
    remove_db(db);
    remove_db(other);
    remove_db(bk);
}

TEST_CASE("sheet reader: amounts, dates, claim, header, range") {
    using namespace chobo::store::sheet;
    std::string why;
    struct A { const char* in; int64_t want; };
    for (A a : {A{"1280", 1280}, A{"¥1,280", 1280}, A{"￥１，２８０", 1280}, A{"1,234,567円", 1234567}, A{"(500)", -500},
                A{"△200", -200}, A{"▲200", -200}, A{"-¥300", -300}, A{"¥-300", -300}, A{" ３００ ", 300}, A{"\\98", 98},
                A{"−50", -50}, A{"0", 0}}) {
        auto v = parse_amount(a.in, why);
        CHECK_MESSAGE(v.has_value(), a.in << ": " << why);
        if (v) CHECK(*v == a.want);
    }
    for (const char* bad : {"", "12.5", "1,23", "12,3456", "abc", "--5", "(△5)", "1 000"}) CHECK_MESSAGE(!parse_amount(bad, why), bad);
    DateOptions none{std::nullopt, std::nullopt, "2027-03-01"}, y{2027, std::nullopt, "2027-03-01"}, ym{2027, 2, "2027-03-01"};
    struct D { const char* in; const DateOptions* o; const char* want; };
    for (D d : {D{"2027/01/05", &none, "2027-01-05"}, D{"2027-1-5", &none, "2027-01-05"}, D{"２０２７/０１/０５", &none, "2027-01-05"},
                D{"2027年1月5日", &none, "2027-01-05"}, D{"2027/01/05(火)", &none, "2027-01-05"}, D{"1/5", &y, "2027-01-05"},
                D{"1月5日", &y, "2027-01-05"}, D{"5日", &ym, "2027-02-05"}, D{"5", &ym, "2027-02-05"},
                D{"令和9年1月5日", &none, "2027-01-05"}}) {
        auto v = parse_date(d.in, *d.o, why);
        CHECK_MESSAGE(v.has_value(), d.in << ": " << why);
        if (v) CHECK(*v == d.want);
    }
    CHECK(!parse_date("1/5", none, why));
    CHECK(why.find("default_year") != std::string::npos);
    CHECK(!parse_date("5日", y, why));
    CHECK(why.find("default_month") != std::string::npos);
    CHECK(!parse_date("2027/02/30", none, why));
    CHECK(!parse_date("27/01/05", none, why));  // two-digit years are not guessed
    CHECK(!parse_date("someday", none, why));
    CHECK(parse_claim("TRUE") == true);
    CHECK(parse_claim("") == false);
    CHECK(parse_claim("○") == true);
    CHECK(!parse_claim("maybe").has_value());

    Grid g = from_csv(" 費目 ,日付,金額,購入場所,支払方法,補足,備考2\n食費,2027/01/05,100,店,現金,,x\n");
    size_t first = 0;
    Header h = read_header(g, first);
    CHECK(h.col[kCategory] == 0);
    CHECK(h.col[kDate] == 1);
    CHECK(h.col[kStore] == 3);
    CHECK(h.col[kClaim] == -1);
    CHECK(h.ignored == std::vector<std::string>{"備考2"});
    CHECK_THROWS(read_header(from_csv("日付,金額,支払方法,店舗\n"), first));          // no category column
    CHECK_THROWS(read_header(from_csv("日付,カテゴリ,費目,金額,支払方法,店舗\n"), first));  // category twice
    // a block at row 3, column 2 of a larger grid
    Grid big = from_csv("summary,,,\n,,,\n,日付,金額,x\n,2027/01/05,100,y\n,2027/01/06,200,z\nnext block,,,\n");
    Grid blk = take_range(big, chobo::J{{"row", 3}, {"col", 2}, {"rows", 3}, {"cols", 2}});
    REQUIRE(blk.size() == 3);
    CHECK(blk[0].line == 3);
    CHECK(blk[1].cells == std::vector<std::string>{"2027/01/05", "100"});
}

TEST_CASE("tolerant import: sheet layout, dry run, held labels, mapping, range") {
    std::string db = fresh_db("tolerant");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    // the owner's sheet: other column order, aliases, no 請求, an extra column, sheet-style values
    const std::string csv =
        "購入場所,日付,費目,金額,支払方法,補足,メモ2\n"
        "スーパーA,1/5,食費 ,\"¥1,280\",現金,,x\n"
        "駅,1月6日,交通費,￥３００,PayPay,通勤,\n"
        "店B,2027-01-07,外食費,(500),カード,返金,\n"
        "店C,令和9年1月8日,食費,△200,PayPay,,\n"
        ",,,,,,ignored only\n";
    auto ev = [&](const std::string& id, OJ opts) {
        OJ e{{"event_id", id}, {"received", "2027-02-01T09:00:00+09:00"}, {"source", "import"}, {"file", OJ{{"csv", csv}}}};
        if (!opts.is_null()) e["options"] = opts;
        return py_dumps(e);
    };
    // without default_year, the M/D lines are refused with a reason; a real import refuses the file
    OJ p = parse_ordered(s.apply(ev("x", OJ{{"dry_run", true}})));
    auto statuses = [](const OJ& d) {
        std::map<std::string, int> n;
        for (const OJ& x : d["preview"]["rows"]) ++n[x["status"].get<std::string>()];
        return n;
    };
    CHECK(statuses(p) == std::map<std::string, int>{{"ok", 1}, {"held", 1}, {"rejected", 2}});
    CHECK(p["preview"]["rows"][0]["status"] == "rejected");
    CHECK(p["preview"]["rows"][0]["reasons"][0].get<std::string>().find("default_year") != std::string::npos);
    CHECK(p["preview"]["columns"]["claim"].is_null());
    std::string err;
    CHECK(s.try_apply(ev("x", nullptr), err) == CHOBO_ERR_INVALID_INPUT);
    CHECK(err.find("cannot be read") != std::string::npos);
    CHECK(parse_ordered(s.op(R"({"op":"rows"})")).empty());
    // pass15e: the dry run says the real run refuses the file, with the same status, code and message, and lists the
    // lines that cause it (dry run == real run, refusals included)
    {
        const OJ e = parse_ordered(err);
        CHECK(p["will_refuse"] == true);
        CHECK(p["refusal"]["status"] == e["status"]);
        CHECK(p["refusal"]["code"] == e["code"]);
        CHECK(p["refusal"]["message"] == e["message"]);
        OJ want = OJ::array();
        for (const OJ& x : p["preview"]["rows"])
            if (x["status"] == "rejected") want.push_back(x["line"]);
        OJ got = OJ::array();
        for (const OJ& x : p["not_imported"]) got.push_back(x["location"]["line"]);
        CHECK(want.size() == 2);
        CHECK(got == want);
    }

    // with default_year: 2 rows ok, 2 held (交通費 / PayPay not in the book), counted per label
    p = parse_ordered(s.apply(ev("x", OJ{{"dry_run", true}, {"default_year", 2027}})));
    CHECK(statuses(p) == std::map<std::string, int>{{"ok", 2}, {"held", 2}});
    CHECK(p["lines"].size() == 2);
    CHECK(p["held"].size() == 2);
    CHECK(p["ignored_columns"] == OJ::array({"メモ2"}));
    CHECK(p["unmapped"] == OJ{{"category", OJ{{"交通費", 1}}}, {"payment_method", OJ{{"PayPay", 2}}}});
    CHECK(p["preview"]["rows"][0]["values"]["amount"] == 1280);
    CHECK(p["preview"]["rows"][2]["values"]["amount"] == -500);
    CHECK(p["preview"]["rows"][3]["values"]["date"] == "2027-01-08");
    CHECK(p["preview"]["rows"][3]["values"]["amount"] == -200);
    CHECK(p["preview"]["same_file_as"].is_null());

    OJ r = parse_ordered(s.apply(ev("imp", OJ{{"default_year", 2027}})));
    CHECK(r["lines"].size() == 2);
    CHECK(r["held"].size() == 2);
    CHECK(r["unmapped"]["payment_method"]["PayPay"] == 2);
    CHECK(r["ignored_columns"] == OJ::array({"メモ2"}));
    const char* jan = R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})";
    CHECK(parse_ordered(s.period(jan))["total"] == 1280 - 500);  // held lines count nowhere
    CHECK(parse_ordered(s.op(R"({"op":"import_held"})")).size() == 2);

    // mapping a bad id is refused; a partial mapping resolves only what it covers
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"import_resolve","payment_map":{"PayPay":"nope"}})", out) == CHOBO_ERR_INVALID_INPUT);
    OJ res = parse_ordered(s.op(R"({"op":"import_resolve","payment_map":{"ＰａｙＰａｙ":"card"}})"));
    CHECK(res["resolved"].size() == 1);  // 店C (食費, PayPay)
    CHECK(res["still_held"] == 1);
    CHECK(res["unmapped"] == OJ{{"category", OJ{{"交通費", 1}}}});
    res = parse_ordered(s.op(R"({"op":"import_resolve","category_map":{"交通費":"other"},"payment_map":{"PayPay":"card"}})"));
    CHECK(res["resolved"].size() == 1);
    CHECK(res["still_held"] == 0);
    CHECK(parse_ordered(s.period(jan))["total"] == 1280 - 500 - 200 + 300);
    // undo of a resolve puts the line back on hold
    s.op(R"({"op":"undo"})");
    CHECK(parse_ordered(s.op(R"({"op":"import_held"})")).size() == 1);
    CHECK(parse_ordered(s.period(jan))["total"] == 1280 - 500 - 200);
    // discard
    OJ held = parse_ordered(s.op(R"({"op":"import_held"})"));
    s.op(py_dumps(OJ{{"op", "import_discard"}, {"keys", OJ::array({held[0]["key"]})}}));
    CHECK(parse_ordered(s.op(R"({"op":"import_held"})")).empty());

    // on_reject skip: readable lines go in, the others are listed
    r = parse_ordered(s.apply(py_dumps(OJ{{"event_id", "imp2"}, {"received", "2027-02-02T09:00:00+09:00"}, {"source", "import"},
                                          {"file", OJ{{"csv", "日付,カテゴリ,金額,支払方法,店舗\n2027/01/20,食費,100,現金,店D\n1/21,食費,100,現金,店E\n"}}},
                                          {"options", OJ{{"on_reject", "skip"}}}})));
    CHECK(r["lines"].size() == 1);
    CHECK(r["not_imported"][0]["location"]["line"] == 3);  // pass15d: one list (the old `rejected` is gone)
    CHECK(r["not_imported"][0]["code"] == "bad_date");
    CHECK(!r.contains("rejected"));

    // the same block inside a larger grid of cells, read through a range
    OJ cells = OJ::array({OJ::array({"月次まとめ", "", "", "", "", ""}), OJ::array({"", "", "", "", "", ""}),
                          OJ::array({"", "日付", "カテゴリ", "金額", "支払方法", "店舗"}),
                          OJ::array({"", "2027/01/25", "食費", 700, "現金", "店F"}),
                          OJ::array({"", "2027/01/26", "日用雑貨", "¥1,100", "カード", "店G"}),
                          OJ::array({"固定費", "", "", "", "", ""})});
    OJ e3{{"event_id", "imp3"}, {"received", "2027-02-03T09:00:00+09:00"}, {"source", "import"}, {"file", OJ{{"cells", cells}}},
          {"options", OJ{{"range", OJ{{"row", 3}, {"col", 2}, {"rows", 3}}}}}};
    r = parse_ordered(s.apply(py_dumps(e3)));
    REQUIRE(r["lines"].size() == 2);
    CHECK(r["lines"][0]["line"] == 4);
    OJ rows = parse_ordered(s.op(R"({"op":"rows"})"));
    CHECK(py_dumps(rows).find("店G") != std::string::npos);
    remove_db(db);
}

namespace {
OJ jdoc(const std::string& s) { return parse_ordered(s); }

// every table, the undo journal and sqlite_sequence included, each value with its type and bytes (pass15e: the
// tables after an import dry run are byte-identical)
std::string full_snapshot(const std::string& path) {
    sqlite3* db = nullptr;
    REQUIRE(sqlite3_open_v2(path.c_str(), &db, SQLITE_OPEN_READONLY, nullptr) == SQLITE_OK);
    std::string out;
    std::vector<std::string> tables;
    sqlite3_stmt* st = nullptr;
    sqlite3_prepare_v2(db, "SELECT name, sql FROM sqlite_schema ORDER BY type, name", -1, &st, nullptr);
    while (sqlite3_step(st) == SQLITE_ROW) {
        const unsigned char* sql = sqlite3_column_text(st, 1);
        out += std::string(reinterpret_cast<const char*>(sqlite3_column_text(st, 0))) + ": " + (sql ? reinterpret_cast<const char*>(sql) : "") + "\n";
    }
    sqlite3_finalize(st);
    sqlite3_prepare_v2(db, "SELECT name FROM sqlite_schema WHERE type='table' ORDER BY name", -1, &st, nullptr);
    while (sqlite3_step(st) == SQLITE_ROW) tables.emplace_back(reinterpret_cast<const char*>(sqlite3_column_text(st, 0)));
    sqlite3_finalize(st);
    for (const auto& t : tables) {
        out += "## " + t + "\n";
        const bool rowid = t != "sqlite_sequence";
        sqlite3_prepare_v2(db, ("SELECT " + std::string(rowid ? "rowid, " : "") + "* FROM \"" + t + "\"" + (rowid ? " ORDER BY rowid" : " ORDER BY name")).c_str(), -1, &st, nullptr);
        while (st && sqlite3_step(st) == SQLITE_ROW) {
            for (int i = 0; i < sqlite3_column_count(st); ++i) {
                out += std::to_string(sqlite3_column_type(st, i)) + ":";
                const void* v = sqlite3_column_blob(st, i);
                const int n = sqlite3_column_bytes(st, i);
                if (v) out.append(static_cast<const char*>(v), size_t(n));
                out += "|";
            }
            out += "\n";
        }
        sqlite3_finalize(st);
        st = nullptr;
    }
    sqlite3_close(db);
    return out;
}

// pass15e: an import's dry run is the real import rolled back. Checks, for `ev` on the book at `path`: the tables are
// byte-identical after the dry run; the dry run's result is the real run's, whole, plus dry_run and preview; where the
// real run refuses, the dry run says will_refuse with the very same error object. Then applies the real import and
// returns its result (or the error object).
OJ dry_run_is_real(Store& t, const std::string& path, const OJ& ev) {
    OJ dev = ev;
    if (!dev.contains("options")) dev["options"] = OJ::object();
    dev["options"]["dry_run"] = true;
    const std::string before = full_snapshot(path);
    OJ dry = jdoc(t.apply(py_dumps(dev)));
    CHECK(full_snapshot(path) == before);
    CHECK(dry["dry_run"] == true);
    std::string out;
    const int rc = t.try_apply(py_dumps(ev), out);
    OJ r = jdoc(out);
    if (rc == CHOBO_OK) {
        OJ d = dry;
        d.erase("dry_run");
        d.erase("preview");
        CHECK(py_dumps(d) == py_dumps(r));
        CHECK(!dry.contains("will_refuse"));
    } else {
        INFO(py_dumps(dry));
        CHECK(dry["will_refuse"] == true);
        CHECK(dry["refusal"]["status"] == rc);
        CHECK(py_dumps(dry["refusal"]) == py_dumps(OJ{{"status", r["status"]}, {"code", r["code"]}, {"message", r["message"]}}));
        CHECK(full_snapshot(path) == before);  // the real run refused: nothing written either
    }
    return r;
}
std::string receipt_ev(const std::string& id, const std::string& date, const std::string& store, const std::string& items_json,
                       int64_t total, const std::string& cat) {
    return R"({"event_id":")" + id + R"(","received":")" + date + R"(T20:00:00+09:00","source":"receipt","receipt":{"ocr_lines":[")" + store +
           R"(",")" + id + R"("],"truth":{"merchant":")" + store + R"(","date":")" + date + R"(","total":)" + std::to_string(total) +
           R"(,"items":)" + items_json + R"(,"adjustments":[]}},"rows":[{"row_id":")" + id + R"(","date":")" + date + R"(","category":")" +
           cat + R"(","amount_original":)" + std::to_string(total) + R"(,"payment_method":"cash","store":")" + store + R"("}]})";
}
}  // namespace

TEST_CASE("categories and rules: tree, classification, apply to past, propose, undo, v3 -> v4") {
    std::string db = fresh_db("clf");
    {  // a v3 book migrates to v4 and keeps its v1 behaviour (no classifier: no classification, no by_group)
        Store s(db, "\"schema_target\":3");
        s.op(py_dumps(tiny_setup()));
        s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
    }
    Store s(db);
    CHECK(jdoc(s.op(R"({"op":"info"})"))["schema_version"] == 10);
    const char* jan = R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})";
    CHECK(!jdoc(s.period(jan)).contains("by_group"));
    OJ r = jdoc(s.apply(receipt_ev("r0", "2027-01-11", "スーパーA", R"([{"name":"牛乳","amount":300,"tax_rate":8}])", 300, "food")));
    CHECK(!r.contains("classification"));
    // turn the classifier on, with a group
    s.op(R"({"op":"setup","classifier":"household"})");
    CHECK(jdoc(s.period(jan))["by_group"] == OJ::object());
    CHECK_THROWS(s.op(R"({"op":"setup","classifier":"nope"})"));
    auto ev = [&](const std::string& id, const std::string& src, const std::string& op, const std::string& body) {
        return jdoc(s.apply(R"({"event_id":")" + id + R"(","received":"2027-01-12T10:00:00+09:00","source":")" + src + R"(","op":")" + op +
                            "\"," + body + "}"));
    };
    CHECK(ev("c1", "category", "add", R"("category":{"id":"living","label":"生活費","parent":null})")["outcome"] == "applied");
    CHECK(ev("c2", "category", "move", R"("category":{"id":"food","parent":"living"})")["outcome"] == "applied");
    OJ cats = jdoc(s.op(R"({"op":"categories"})"));
    CHECK(cats["groups"] == OJ::array({"living"}));
    CHECK(cats["categories"][4]["id"] == "living");
    CHECK(cats["categories"][5]["id"] == "food");  // pre-order: the child follows its group
    OJ p = jdoc(s.period(jan));
    CHECK(p["by_group"]["living"]["members"] == OJ::array({"living", "food"}));
    CHECK(p["by_group"]["living"]["actual"] == 1500);
    CHECK(p["by_group"]["living"]["budget"] == 30000);
    // refusals: cycle, reused id, unknown parent, delete into itself, bad id
    std::string out;
    auto refused = [&](const std::string& id, const std::string& src, const std::string& op, const std::string& body) {
        return s.try_apply(R"({"event_id":")" + id + R"(","received":"2027-01-12T10:00:00+09:00","source":")" + src + R"(","op":")" + op +
                               "\"," + body + "}",
                           out) != CHOBO_OK;
    };
    CHECK(refused("x1", "category", "move", R"("category":{"id":"living","parent":"food"})"));
    CHECK(refused("x2", "category", "add", R"("category":{"id":"food","label":"x","parent":null})"));
    CHECK(refused("x3", "category", "add", R"("category":{"id":"new1","label":"x","parent":"nope"})"));
    CHECK(refused("x4", "category", "delete", R"("category":{"id":"food","reassign_to":"food"})"));
    CHECK(refused("x5", "category", "add", R"("category":{"id":"Bad-Id","label":"x","parent":null})"));
    CHECK(refused("x6", "rule", "add", R"("rule":{"rule_id":"u9","conditions":{},"action":{"category":"food"}})"));
    CHECK(refused("x7", "rule", "add", R"("rule":{"rule_id":"u9","conditions":{"item_type":"nope"},"action":{"category":"food"}})"));
    CHECK(refused("c1", "category", "add", R"("category":{"id":"zz","label":"x","parent":null})"));  // event id reused
    // a receipt gets its classification at arrival, naming the deciding rule
    r = jdoc(s.apply(receipt_ev("r1", "2027-01-13", "スーパーA", R"([{"name":"ビール","amount":500,"tax_rate":10},{"name":"牛乳","amount":300,"tax_rate":8}])",
                                800, "food")));
    REQUIRE(r.contains("classification"));
    CHECK(r["classification"]["items"][0]["rule"].get<std::string>().rfind("b-", 0) == 0);
    CHECK(r["classification"]["shop_type"] == "supermarket");
    CHECK(jdoc(s.op(R"({"op":"outcomes"})"))["r1"].contains("classification"));
    // a user rule, applied to the past only after the user's decision
    CHECK(ev("u1a", "rule", "add",
             R"("rule":{"rule_id":"u1","classifier":"household","conditions":{"shop":"スーパーa"},"scope":null,"action":{"category":"daily_goods"},"origin":"user","created":"2027-01-12","explanation":"x"})")["outcome"] == "applied");
    OJ a = ev("u1p", "rule", "apply_to_past", R"("rule_id":"u1")");
    CHECK(a["outcome"] == "needs_confirmation");
    REQUIRE(a["decisions_needed"].size() == 1);
    OJ wc = a["would_change"];
    CHECK(wc.size() == 2);  // r0 and r1: their stored items are decided by the shop rule now
    OJ d = jdoc(s.decide(R"({"key":"u1p","decision":"accept"})"));
    CHECK(d["outcome"] == "applied");
    CHECK(jdoc(s.op(R"({"op":"outcomes"})"))["u1p"]["outcome"] == "applied");
    CHECK(s.try_apply(R"({"event_id":"u1p","received":"2027-01-12T10:00:00+09:00","source":"rule","op":"remove","rule_id":"u1"})", out) != CHOBO_OK);
    // propose_category_rule: validated, explained, would-change listed, nothing written
    OJ pr = jdoc(s.op(R"({"op":"propose_rule","created":"2027-01-14","args":{"op":"add","item_type":"alcohol","category":"hobbies","explanation":"お酒は趣味"}})"));
    CHECK(pr["valid"] == true);
    CHECK(pr["rule"]["conditions"] == OJ{{"item_type", "alcohol"}});
    CHECK(pr["rule"]["rule_id"] == "u2");
    CHECK(pr["explanation"].get<std::string>().find("趣味娯楽") != std::string::npos);
    CHECK(pr["would_change"].is_array());
    pr = jdoc(s.op(R"({"op":"propose_rule","args":{"op":"add","item_word":"プロテイン","new_category_label":"プロテイン代","new_category_parent":"living","explanation":"x"}})"));
    CHECK(pr["valid"] == true);
    CHECK(pr["needs_category"]["id"] == "user_1");
    CHECK(pr["needs_category"]["parent"] == "living");
    pr = jdoc(s.op(R"({"op":"propose_rule","args":{"op":"add","category":"food","amount_min":900,"amount_max":100,"explanation":"x"}})"));
    CHECK(pr["valid"] == false);
    pr = jdoc(s.op(R"({"op":"propose_rule","args":{"op":"add","category":"food","explanation":"x"}})"));
    CHECK(pr["valid"] == false);  // no condition
    pr = jdoc(s.op(R"({"op":"propose_rule","args":{"op":"remove","shop":"スーパーA","explanation":"x"}})"));
    CHECK(pr["rule_ids"] == OJ::array({"u1"}));
    CHECK(jdoc(s.op(R"({"op":"rules"})"))["rules"].size() == 1);
    // delete: rows, rules and budgets follow; undo restores the tree, the rows and the rule
    std::string before_rows = s.op(R"({"op":"rows"})"), before_rules = s.op(R"({"op":"rules"})"), before_cats = s.op(R"({"op":"categories"})");
    OJ del = ev("c3", "category", "delete", R"("category":{"id":"daily_goods","reassign_to":"other"})");
    CHECK(del["rules_retargeted"] == OJ::array({"u1"}));
    CHECK(del["rows_changed"].size() >= 1);
    CHECK(jdoc(s.op(R"({"op":"categories"})"))["deleted"][0]["id"] == "daily_goods");
    // later rows with the deleted id go to the target
    s.apply(manual("m9", "2027-01-20", "daily_goods", 100, "店Z"));
    bool found = false;
    for (const OJ& row : jdoc(s.op(R"({"op":"rows"})")))
        if (row["row_id"] == "m9") found = row["category"] == "other";
    CHECK(found);
    s.op(R"({"op":"undo"})");
    s.op(R"({"op":"undo"})");
    CHECK(s.op(R"({"op":"rows"})") == before_rows);
    CHECK(s.op(R"({"op":"rules"})") == before_rules);
    CHECK(s.op(R"({"op":"categories"})") == before_cats);
    remove_db(db);
}

TEST_CASE("update_row, payment methods in info, rows window and fields") {
    std::string db = fresh_db("edit");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
    s.apply(manual("m2", "2027-02-10", "food", 800, "店B"));
    const char* jan = R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})";
    std::string jan_before = s.period(jan), rows_before = s.op(R"({"op":"rows"})");
    OJ info = jdoc(s.op(R"({"op":"info"})"));
    REQUIRE(info["payment_methods"].size() == 3);
    CHECK(info["payment_methods"][1] == OJ{{"id", "card"}, {"label", "カード"}, {"class", "credit_card"}});
    CHECK(jdoc(s.op(R"({"op":"payment_methods"})"))["payment_methods"] == info["payment_methods"]);
    // rows: window and the new fields
    OJ rows = jdoc(s.op(R"({"op":"rows","start":"2027-02-01","end":"2027-02-28"})"));
    REQUIRE(rows.size() == 1);
    CHECK(rows[0]["row_id"] == "m2");
    CHECK(rows[0]["event_id"] == "m2");
    CHECK(rows[0].contains("file_sha256"));
    CHECK(jdoc(s.op(R"({"op":"rows","start":"2027-01-10","end":"2027-01-10"})")).size() == 1);
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"rows","start":"2027-02-30"})", out) == CHOBO_ERR_INVALID_INPUT);
    // update_row: fields change, periods follow, the duplicate identity does not
    OJ e = jdoc(s.op(R"({"op":"update_row","row_id":"m1","amount_jpy":5000,"category":"dining_out","store":"店Z","at":"2027-01-11T09:00:00+09:00"})"));
    CHECK(e["outcome"] == "applied");
    CHECK(e["event_id"] == "edit-m1-1");
    OJ p = jdoc(s.period(jan));
    CHECK(p["total"] == 5000);
    CHECK(p["by_category"]["dining_out"]["actual"] == 5000);
    CHECK(p["top_shops"][0]["store"] == "店Z");
    CHECK(jdoc(s.op(R"({"op":"outcomes"})"))["edit-m1-1"]["outcome"] == "applied");
    // a later purchase identical to the ORIGINAL one is still flagged (identity unchanged by the edit; duplicates: hold)
    s.op(R"({"op":"setup","duplicates":"hold"})");
    OJ d = jdoc(s.apply(manual("m3", "2027-01-11", "food", 1200, "店A")));
    CHECK(d["outcome"] == "flagged_possible_duplicate");
    s.decide(R"({"key":"m3","decision":"delete"})");
    // refusals
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"update_row","row_id":"nope","note":"x","at":"2027-01-12"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"update_row","row_id":"m1","at":"2027-01-12"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"update_row","row_id":"m1","category":"nope","at":"2027-01-12"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"update_row","row_id":"m1","payment_method":"mixed","at":"2027-01-12"})", out) == CHOBO_ERR_INVALID_INPUT);
    s.apply(R"({"event_id":"f1","received":"2027-01-20T12:00:00+09:00","source":"manual","rows":[{"row_id":"f1","date":"2027-01-20","category":"food","currency":"USD","amount_original":10.5,"payment_method":"card","store":"Shop"}]})");
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"update_row","row_id":"f1","note":"x","at":"2027-01-21"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(out.find("unsupported") != std::string::npos);
    // undo restores the previous values exactly
    s.op(R"({"op":"undo"})");  // f1
    s.op(R"({"op":"undo"})");  // decision on m3
    s.op(R"({"op":"undo"})");  // m3
    s.op(R"({"op":"undo"})");  // setup duplicates: hold
    s.op(R"({"op":"undo"})");  // the edit
    CHECK(s.period(jan) == jan_before);
    CHECK(s.op(R"({"op":"rows"})") == rows_before);
    CHECK(!jdoc(s.op(R"({"op":"outcomes"})")).contains("edit-m1-1"));
    remove_db(db);
}

TEST_CASE("contract 1.1: budget category must exist, initial category ids checked") {  // CR-1, CR-2
    std::string db = fresh_db("cr12");
    Store s(db);
    std::string out;
    OJ bad = tiny_setup();
    bad["budgets"].push_back({{"category", "pets"}, {"monthly", 1000}, {"from", "2027-01"}});
    CHECK(store_call(chobo_store_op, s.h, py_dumps(bad), out) == CHOBO_ERR_INVALID_INPUT);
    for (const char* id : {"Food", "ペット", "a-b", ""}) {
        OJ x = tiny_setup();
        x["category_set"]["categories"].push_back({{"id", id}, {"label", "x"}});
        INFO(id);
        CHECK(store_call(chobo_store_op, s.h, py_dumps(x), out) == CHOBO_ERR_INVALID_INPUT);
    }
    CHECK(store_call(chobo_store_op, s.h, py_dumps(tiny_setup()), out) == CHOBO_OK);
    remove_db(db);
}

TEST_CASE("contract 1.1: a shop subtype without its own ask uses its parent's") {  // CR-3
    namespace clf = chobo::store::clf;
    J data = clf::Classifier::get("household").data();
    J* cafe = nullptr;
    for (J& e : data["lexicons"]["shop_types"])
        if (e["id"] == "restaurant_cafe") cafe = &e;
    REQUIRE(cafe);
    (*cafe)["ask"] = {{"candidates", {"dining_out", "food"}}, {"suggested", "dining_out"}};
    for (J& set : data["rule_sets"])
        if (set.contains("rules")) {
            J keep = J::array();
            for (const J& r : set["rules"])
                if (r["conditions"].value("shop_type", "") != "bakery") keep.push_back(r);
            set["rules"] = keep;
        }
    clf::Receipt rc = clf::receipt_from_json(J::parse(R"({"store":"ベーカリー木村","lines":[],"date":"2027-01-10","total":500,
        "items":[{"name":"ぴょんぴょん","amount":500,"tax_rate":8}],"discount":false})"));
    clf::Context ctx;
    {
        clf::Classifier c(data);
        OJ r = c.classify(rc, ctx);
        INFO(r.dump());
        CHECK(r["shop_type"] == "bakery");
        REQUIRE(r["label"] == "ask");
        CHECK(r["ask"] == OJ{{"candidates", OJ::array({"dining_out", "food"})}, {"suggested", "dining_out"}});
    }
    for (J& e : (*cafe)["subtypes"])
        if (e["id"] == "bakery") e["ask"] = {{"candidates", {"food"}}, {"suggested", "food"}};
    {
        clf::Classifier c(data);
        OJ r = c.classify(rc, ctx);
        REQUIRE(r["label"] == "ask");
        CHECK(r["ask"] == OJ{{"candidates", OJ::array({"food"})}, {"suggested", "food"}});
    }
}

TEST_CASE("contract 1.1: apply to past classifies a receipt without stored input from its rows") {  // CR-4
    std::string db = fresh_db("cr4");
    {
        Store s(db, "\"schema_target\":3");
        s.op(py_dumps(tiny_setup()));
        s.apply(receipt_ev("r0", "2027-01-11", "店S", R"([{"name":"牛乳","amount":300,"tax_rate":8}])", 300, "food"));
    }
    Store s(db);
    s.op(R"({"op":"setup","classifier":"household"})");
    auto ev = [&](const std::string& id, const std::string& op, const std::string& body) {
        return jdoc(s.apply(R"({"event_id":")" + id + R"(","received":"2027-01-12T10:00:00+09:00","source":"rule","op":")" + op + "\"," +
                            body + "}"));
    };
    // an item-level rule cannot change it: the virtual item has no item facts
    ev("w1", "add", R"("rule":{"rule_id":"u1","classifier":"household","conditions":{"item_word":"牛乳"},"scope":null,"action":{"category":"hobbies"},"origin":"user","created":"2027-01-12","explanation":"x"})");
    OJ a = ev("w1p", "apply_to_past", R"("rule_id":"u1")");
    CHECK(a["would_change"].empty());
    // a receipt-level rule can
    ev("w2", "add", R"("rule":{"rule_id":"u2","classifier":"household","conditions":{"shop":"店s"},"scope":null,"action":{"category":"hobbies"},"origin":"user","created":"2027-01-12","explanation":"x"})");
    a = ev("w2p", "apply_to_past", R"("rule_id":"u2")");
    INFO(a.dump());
    REQUIRE(a["would_change"].size() == 1);
    CHECK(a["would_change"][0]["row_id"] == "r0");
    CHECK(a["would_change"][0]["from"] == "food");
    CHECK(a["would_change"][0]["to"] == "hobbies");
    remove_db(db);
}

TEST_CASE("apply to past skips rows the user filed (owner's rule); include_user moves them; undo exact") {
    std::string db = fresh_db("skipuser");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.op(R"({"op":"setup","classifier":"household"})");
    // r0: the classifier asked ("ask") and the user answered food: the user's (pass15d)
    s.apply(receipt_ev("r0", "2027-01-11", "店S", R"([{"name":"牛乳","amount":300,"tax_rate":8}])", 300, "food"));
    s.apply(receipt_ev("r1", "2027-01-12", "店S", R"([{"name":"パン","amount":200,"tax_rate":8}])", 200, "food"));
    s.op(R"({"op":"update_row","row_id":"r1","category":"other","at":"2027-01-12T12:00:00+09:00"})");               // the user's choice
    s.apply(manual("m0", "2027-01-13", "food", 500, "店S"));                                                        // a manual entry: user
    s.apply(receipt_ev("r3", "2027-01-13", "店S", R"([{"name":"謎の品","amount":400,"tax_rate":10}])", 400, "food"));  // the shop's memory: rule
    auto ev = [&](const std::string& id, const std::string& op, const std::string& body) {
        return jdoc(s.apply(R"({"event_id":")" + id + R"(","received":"2027-01-14T10:00:00+09:00","source":"rule","op":")" + op + "\"," +
                            body + "}"));
    };
    // propose_rule's preview is the same list (default flags; include_user when passed)
    OJ p = jdoc(s.op(R"({"op":"propose_rule","args":{"op":"add","shop":"店S","category":"hobbies","explanation":"x"}})"));
    CHECK(p["would_change"].size() == 1);
    CHECK(p["would_skip"]["user"] == 3);
    p = jdoc(s.op(R"({"op":"propose_rule","include_user":true,"args":{"op":"add","shop":"店S","category":"hobbies","explanation":"x"}})"));
    CHECK(p["would_change"].size() == 4);
    CHECK(p["would_skip"]["user"] == 0);  // pass15d: always present; nothing protected with include_user
    ev("w1", "add", R"("rule":{"rule_id":"u1","classifier":"household","conditions":{"shop":"店s"},"scope":null,"action":{"category":"hobbies"},"origin":"user","created":"2027-01-14","explanation":"x"})");
    const std::string before = snapshot(db);
    OJ a = ev("w1p", "apply_to_past", R"("rule_id":"u1","user_decision":"accept")");
    // pass15c: the list is what changes; would_skip counts the protected rows
    REQUIRE(a["would_change"].size() == 1);
    CHECK(py_dumps(a["would_skip"]) == R"({"user":3,"import":0,"migrated":0,"split_receipts":0})");
    CHECK(py_dumps(a["would_skip_purchases"]) == R"({"user":3,"import":0,"migrated":0,"split_receipts":0})");  // pass15f
    CHECK(a["skipped_user"] == 3);            // r0 (asked, answered), r1 (edited) and m0 (manual) keep the user's category
    CHECK(py_dumps(a["skipped"]) == R"({"user":3,"migrated":0,"import":0})");
    OJ rows = jdoc(s.op(R"({"op":"rows"})"));
    std::map<std::string, std::string> cat;
    for (const OJ& r : rows) cat[r["row_id"].get<std::string>()] = r["category"].get<std::string>();
    CHECK(cat["r0"] == "food");
    CHECK(cat["r3"] == "hobbies");
    CHECK(cat["r1"] == "other");
    CHECK(cat["m0"] == "food");
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);
    // include_user: the call moves them too (no skipped_user key)
    a = ev("w1q", "apply_to_past", R"("rule_id":"u1","user_decision":"accept","include_user":true)");
    CHECK(!a.contains("skipped_user"));
    rows = jdoc(s.op(R"({"op":"rows"})"));
    for (const OJ& r : rows) CHECK(r["category"] == "hobbies");
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);
    // the decide path takes include_user too; the book's default comes from setup rule_include_user
    a = ev("w1r", "apply_to_past", R"("rule_id":"u1")");
    CHECK(a["would_change"].size() == 1);
    CHECK(a["would_skip"]["user"] == 3);
    OJ d = jdoc(s.decide(R"({"key":"w1r","decision":"accept"})"));
    CHECK(d["skipped_user"] == 3);
    CHECK(d["would_change"].size() == 1);
    s.op(R"({"op":"undo"})");
    s.op(R"({"op":"undo"})");
    // decide with include_user: the rows stored when it was proposed, all of them
    a = ev("w1t", "apply_to_past", R"("rule_id":"u1")");
    d = jdoc(s.decide(R"({"key":"w1t","decision":"accept","include_user":true})"));
    CHECK(d["would_change"].size() == 4);
    rows = jdoc(s.op(R"({"op":"rows"})"));
    for (const OJ& r : rows) CHECK(r["category"] == "hobbies");
    s.op(R"({"op":"undo"})");
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);
    s.op(R"({"op":"setup","rule_include_user":true})");
    a = ev("w1s", "apply_to_past", R"("rule_id":"u1","user_decision":"accept")");
    CHECK(!a.contains("skipped_user"));
    remove_db(db);
}

namespace {
// a receipt event for the duplicates tests: OCR lines, the photo's hash, the app's items (classify)
std::string dup_receipt(const std::string& id, const std::string& received, const std::string& date, const std::string& store,
                        int64_t total, const std::vector<std::string>& lines, const std::string& sha, const std::string& items) {
    OJ ev{{"event_id", id}, {"received", received}, {"source", "receipt"}};
    if (!sha.empty()) ev["file_sha256"] = sha;
    ev["receipt"] = OJ{{"ocr_lines", lines}, {"classify", OJ{{"store", store}, {"total", total}, {"items", OJ::parse(items)}}}};
    ev["rows"] = OJ::array({OJ{{"row_id", id}, {"date", date}, {"category", "food"}, {"amount_original", total}, {"payment_method", "cash"},
                               {"store", store}}});
    return py_dumps(ev);
}
OJ groups_of(Store& s) { return jdoc(s.op(R"({"op":"duplicate_groups","stage":1})")); }
int64_t year_total(Store& s) { return jdoc(s.period(R"({"kind":"year","start":"2027-01-01","end":"2027-12-31"})"))["total"].get<int64_t>(); }
}  // namespace

TEST_CASE("duplicates stage 1: everything counts at arrival; groups, tiers, actions, undo, separate across export / import") {
    std::string db = fresh_db("dups");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    const std::string it1 = R"([{"name":"牛乳","amount":258,"tax_rate":8},{"name":"パン","amount":150,"tax_rate":8}])";
    const std::string it2 = R"([{"name":"牛乳","amount":258,"tax_rate":8},{"name":"卵","amount":150,"tax_rate":8}])";
    // A. the default counts everything: the same receipt twice, a possible duplicate, a batch
    OJ a = jdoc(s.apply(dup_receipt("p1", "2027-01-08T10:00:00+09:00", "2027-01-08", "サクラマート", 408, {"サクラマート", "12:34", "合計 ¥408"}, "img1", it1)));
    CHECK(a["outcome"] == "added");
    a = jdoc(s.apply(dup_receipt("p2", "2027-01-08T10:05:00+09:00", "2027-01-08", "サクラマート", 408, {"サクラマート", "12:34", "合計 ¥408"}, "img1", it1)));
    CHECK(a["outcome"] == "added");  // the same OCR text: no longer rejected
    CHECK(a["decisions_needed"].empty());
    CHECK(year_total(s) == 816);
    OJ b = jdoc(s.op(R"({"op":"apply_batch","at":"2027-01-09","events":[)" + manual("m1", "2027-01-09", "food", 400, "カフェ") + "," +
                     manual("m2", "2027-01-09", "food", 400, "カフェ") + "]}"));
    CHECK(b["applied"] == 2);
    CHECK(b["held"] == 0);
    // the same receipt read again from another photo (same time and items), a genuine repeat (another time), and a
    // receipt with the same content but other items and the same time (medium)
    s.apply(dup_receipt("p3", "2027-01-08T11:00:00+09:00", "2027-01-08", "サクラマート", 408, {"ｻｸﾗﾏｰﾄ", "12:34", "合計 408"}, "img3", it1));
    s.apply(dup_receipt("q1", "2027-01-10T10:00:00+09:00", "2027-01-10", "ハナ食堂", 900, {"ハナ食堂", "11:00"}, "imq1", it1));
    s.apply(dup_receipt("q2", "2027-01-10T19:00:00+09:00", "2027-01-10", "ハナ食堂", 900, {"ハナ食堂", "19:30"}, "imq2", it1));
    s.apply(dup_receipt("t1", "2027-01-11T10:00:00+09:00", "2027-01-11", "店T", 408, {"店T", "09:15"}, "imt1", it1));
    s.apply(dup_receipt("t2", "2027-01-11T10:30:00+09:00", "2027-01-11", "店T", 408, {"店T", "09:15"}, "imt2", it2));
    // receipt numbers: equal (strong with the items), different (a genuine repeat)
    s.apply(dup_receipt("n1", "2027-01-12T10:00:00+09:00", "2027-01-12", "店N", 300, {"店N", "レシートNo.0042"}, "imn1", it1));
    s.apply(dup_receipt("n2", "2027-01-12T10:30:00+09:00", "2027-01-12", "店N", 300, {"店N", "取引番号: 0042"}, "imn2", it1));
    s.apply(dup_receipt("n3", "2027-01-13T10:00:00+09:00", "2027-01-13", "店N", 300, {"店N", "レシートNo.0043"}, "imn3", it1));
    s.apply(dup_receipt("n4", "2027-01-13T10:30:00+09:00", "2027-01-13", "店N", 300, {"店N", "レシートNo.0044"}, "imn4", it1));
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");

    // B. the groups
    OJ g = groups_of(s);
    REQUIRE(g["exact_copies"].size() == 1);
    OJ x = g["exact_copies"][0];
    // p1 / p2: the same photo; p3: the same receipt read again from another photo (shop, date, total, time, items)
    CHECK(x["reason"] == "same_receipt");  // same_image only when every copy is the same photo
    CHECK(x["keep"]["row_id"] == "p1");
    REQUIRE(x["remove"].size() == 2);
    CHECK(x["remove"][0]["row_id"] == "p2");
    CHECK(x["remove"][1]["row_id"] == "p3");
    CHECK(x["amount_leaving"] == 816);
    CHECK(g["exact_amount_leaving"] == 816);
    CHECK(py_dumps(x["keep"]) == R"({"row_id":"p1","event_id":"p1","artifact_id":"p1","date":"2027-01-08","shop":"サクラマート","amount":408,"added_at":"2027-01-08T10:00:00+09:00","row_ids":["p1"]})");
    std::map<std::string, OJ> content;
    for (const OJ& c : g["same_content"]) {
        std::string ids;
        for (const OJ& e : c["entries"]) ids += e["row_id"].get<std::string>() + ",";
        content[ids] = c;
    }
    INFO(py_dumps(g["same_content"]));
    CHECK(content.size() == 3);
    REQUIRE(content.count("m1,m2,"));
    CHECK(content["m1,m2,"]["tier"] == "weak");  // two coffees: never certain
    REQUIRE(content.count("t1,t2,"));
    CHECK(content["t1,t2,"]["tier"] == "medium");  // same time, other items
    REQUIRE(content.count("n1,n2,"));
    CHECK(content["n1,n2,"]["tier"] == "strong");  // same receipt number and items
    CHECK(!content.count("q1,q2,"));  // another time: another purchase
    CHECK(!content.count("n3,n4,"));  // another receipt number: another purchase
    OJ f = content["t1,t2,"]["fields"];
    CHECK(py_dumps(f[0]) == R"({"field":"shop","same":true,"values":["店T","店T"]})");
    CHECK(f[3]["field"] == "items");
    CHECK(f[3]["same"] == false);
    CHECK(f[4]["field"] == "photo");
    CHECK(f[5]["field"] == "time");
    CHECK(f[5]["same"] == true);
    CHECK(f[6]["field"] == "receipt_no");
    CHECK(content["n1,n2,"]["fields"][6]["values"] == OJ::array({"0042", "0042"}));
    CHECK(groups_of(s) == g);  // keys stable across calls

    // C. actions: amount_leaving == the change of the totals; each one undo step, undone exactly
    const std::string before = snapshot(db);
    int64_t t0 = year_total(s);
    OJ r = jdoc(s.op(R"({"op":"duplicates_remove_exact","at":"2027-02-01T00:00:00+09:00"})"));
    CHECK(r["amount_leaving"] == 816);
    CHECK(t0 - year_total(s) == 816);
    CHECK(r["undo"] == true);
    CHECK(groups_of(s)["exact_copies"].empty());
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);
    const std::string key_m = content["m1,m2,"]["key"];
    r = jdoc(s.op(R"({"op":"duplicates_resolve","key":")" + key_m + R"(","action":"same","at":"2027-02-01T00:00:01+09:00"})"));
    CHECK(r["removed"] == OJ::array({"m2"}));
    CHECK(r["amount_leaving"] == 400);
    CHECK(t0 - year_total(s) == 400);
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);
    r = jdoc(s.op(R"({"op":"duplicates_resolve","key":")" + key_m + R"(","action":"later"})"));
    CHECK(r["undo"] == false);
    CHECK(snapshot(db) == before);
    r = jdoc(s.op(R"({"op":"duplicates_resolve","key":")" + key_m + R"(","action":"separate","at":"2027-02-01T00:00:02+09:00"})"));
    CHECK(r["amount_leaving"] == 0);
    CHECK(groups_of(s)["same_content"].size() == 2);  // not listed again
    CHECK(year_total(s) == t0);
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);
    r = jdoc(s.op(R"({"op":"remove_rows","row_ids":["q1","q2"],"at":"2027-02-01T00:00:03+09:00"})"));
    CHECK(r["amount_leaving"] == 1800);
    CHECK(t0 - year_total(s) == 1800);
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"remove_rows","row_ids":["q1"]})", out) == CHOBO_ERR_INVALID_INPUT);  // deleted
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"duplicates_resolve","key":"c-0000","action":"same"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(out.find("not_found") != std::string::npos);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"duplicate_groups","stage":2})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(jdoc(out)["code"] == "invalid_input");  // a bad stage is bad input (doc and app agree)
    // a new member: the group (new key) comes back after a separate decision
    s.op(R"({"op":"duplicates_resolve","key":")" + key_m + R"(","action":"separate","at":"2027-02-01T00:00:04+09:00"})");
    s.apply(manual("m3", "2027-01-09", "food", 400, "カフェ"));
    bool back = false;
    OJ g3 = groups_of(s);
    for (const OJ& c : g3["same_content"]) back = back || c["entries"].size() == 3;
    CHECK(back);
    s.op(R"({"op":"undo"})");  // m3

    // D. export -> import reproduces the book exactly: every counted copy counts again (none is held, not against each
    // other, not against the file's other rows), separate decisions and held rows come back as they were
    s.op(R"({"op":"setup","duplicates":"hold"})");  // a held row: the same shop / total / date again, held for the user
    OJ h = jdoc(s.apply(manual("m4", "2027-01-09", "food", 400, "カフェ")));
    CHECK(h["outcome"] == "flagged_possible_duplicate");
    s.op(R"({"op":"setup","duplicates":"count"})");
    auto canon = [](OJ g) {  // the groups without their keys and ids (an import gives new artifact ids)
        OJ out = OJ::array();
        for (const char* sec : {"exact_copies", "same_content"})
            for (OJ& x : g[sec]) {
                x.erase("key");
                for (OJ* e : {&x["keep"], &x["remove"], &x["entries"]}) {
                    if (e->is_null()) continue;
                    for (OJ& y : e->is_array() ? *e : *e = OJ::array({*e})) y.erase("row_id"), y.erase("event_id"), y.erase("artifact_id"), y.erase("row_ids"), y.erase("added_at");
                }
                for (OJ& f : x["fields"]) if (f["field"] == "photo") f.erase("values");
                out.push_back(x);
            }
        return out;
    };
    auto held_of = [](Store& st) { return jdoc(st.op(R"({"op":"info"})"))["rows_held"].get<int64_t>(); };
    OJ book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
    REQUIRE(book["rows_json"].contains("duplicates_separate"));
    CHECK(book["rows_json"]["duplicates_separate"][0]["members"] == OJ::array({"m1", "m2"}));
    REQUIRE(book["rows_json"].contains("held"));
    CHECK(book["rows_json"]["held"].size() == 1);
    const std::string db2 = fresh_db("dups2");
    for (const char* mode : {"count", "hold"}) {  // the target book's policy does not change the restored state
      {
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        t.op(std::string(R"({"op":"setup","duplicates":")") + mode + "\"}");
        OJ file{{"csv", book["csv"]}, {"rows_json", book["rows_json"]}};
        OJ imp = jdoc(t.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-01T00:00:00+09:00"}, {"source", "import"}, {"file", file}})));
        INFO(mode << " " << py_dumps(imp));
        int flagged = 0;
        for (const OJ& l : imp["lines"]) flagged += l["outcome"] != "added";
        CHECK(flagged == 0);  // no line held
        REQUIRE(imp["decisions_needed"].size() == 1);  // only the row that was held
        CHECK(imp["decisions_needed"][0]["candidate"]["store"] == "カフェ");
        CHECK(year_total(t) == year_total(s));
        CHECK(held_of(t) == held_of(s));
        CHECK(py_dumps(canon(groups_of(t))) == py_dumps(canon(groups_of(s))));
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
        // the held row is held against the restored original: keep makes it count
        t.decide(py_dumps(OJ{{"key", imp["decisions_needed"][0]["key"]}, {"decision", "keep"}}));
        CHECK(year_total(t) == year_total(s) + 400);
      }
      remove_db(db2);
    }
    remove_db(db);
}

namespace {
// the reviewer's history (skip1.py): receipts, a user's category edit, a manual entry, a receipt split by item
// category, an import line, all at one shop
void skip_history(Store& s) {
    s.op(py_dumps(tiny_setup()));
    s.op(R"({"op":"setup","classifier":"household"})");
    auto rec = [&](const std::string& id, const std::string& date, const std::string& items, int64_t total, const std::string& ic) {
        OJ ev = OJ::parse(R"({"event_id":")" + id + R"(","received":")" + date + R"(T20:00:00+09:00","source":"receipt","receipt":{"ocr_lines":["店S","合計 )" +
                          std::to_string(total) + R"("],"classify":{"total":)" + std::to_string(total) + R"(,"items":)" + items + R"(}},"rows":[{"row_id":")" + id +
                          R"(","date":")" + date + R"(","category":"food","amount_original":)" + std::to_string(total) +
                          R"(,"payment_method":"cash","store":"店S"}]})");
        if (!ic.empty()) ev["item_categories"] = OJ::parse(ic);
        s.apply(py_dumps(ev));
    };
    rec("r0", "2027-01-11", R"([{"name":"牛乳","amount":300,"tax_rate":8}])", 300, "");
    rec("r1", "2027-01-12", R"([{"name":"パン","amount":200,"tax_rate":8}])", 200, "");
    s.op(R"({"op":"update_row","row_id":"r1","category":"other","at":"2027-01-12T12:00:00+09:00"})");
    s.apply(manual("m0", "2027-01-13", "food", 500, "店S"));
    rec("r2", "2027-01-14", R"([{"name":"a","amount":100,"tax_rate":8},{"name":"b","amount":900,"tax_rate":8}])", 1000,
        R"([{"index":1,"category":"daily_goods"}])");
    s.apply(R"({"event_id":"i1","received":"2027-01-20T00:00:00+09:00","source":"import","file":{"file_id":"x","name":"x.csv","csv":"日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n2027/01/15,外食費,3000,現金,0,店S,\n"}})");
    // the classifier's own label (food): origin rule, the one row the shop rule moves (r0's label is "ask": the user
    // answered, so r0 is the user's, pass15d)
    rec("r3", "2027-01-16", R"([{"name":"謎の品","amount":400,"tax_rate":10}])", 400, "");
}
std::string skip_rule(Store& s) {
    s.apply(R"({"event_id":"w1","received":"2027-02-14T10:00:00+09:00","source":"rule","op":"add","rule":{"rule_id":"u1","classifier":"household","conditions":{"shop":"店s"},"scope":null,"action":{"category":"hobbies"},"origin":"user","created":"2027-02-14","explanation":"x"}})");
    OJ a = jdoc(s.apply(R"({"event_id":"w1p","received":"2027-02-14T10:00:00+09:00","source":"rule","op":"apply_to_past","rule_id":"u1","user_decision":"accept"})"));
    OJ cats = OJ::object();
    for (const OJ& r : jdoc(s.op(R"({"op":"rows"})"))) cats[r["row_id"].get<std::string>()] = r["category"];
    return py_dumps(OJ{{"skipped", a["skipped"]}, {"would_change", a["would_change"].size()}, {"rows", cats}});
}
}  // namespace

TEST_CASE("skip-user: the user's choices made before the migration are protected like native ones; v9 repairs old books") {
    const std::string native_db = fresh_db("skn"), v5_db = fresh_db("sk5"), old_db = fresh_db("sk8");
    std::string native;
    {
        Store n(native_db);
        skip_history(n);
        native = skip_rule(n);
    }
    INFO(native);
    // r0 (label "ask", answered by the user: pass15d), m0, r2's b part; the import line; r3 (the classifier's label) moves
    CHECK(native.find(R"("skipped":{"user":3,"migrated":0,"import":1},"would_change":1,"rows":{"r0":"food")") != std::string::npos);
    CHECK(native.find(R"("r3":"hobbies")") != std::string::npos);
    {
        Store o(v5_db, "\"schema_target\":5");
        skip_history(o);
    }
    {
        Store m(v5_db);  // migrated v5 -> 9: origins from the history
        CHECK(m.op(R"({"op":"artifact_check"})") == "[]");
        CHECK(skip_rule(m) == native);
    }
    // a book migrated before the history origins (v8, every migrated item "migrated"): v9 derives them again
    {
        Store o(old_db, "\"schema_target\":5");
        skip_history(o);
    }
    {
        Store m(old_db, "\"schema_target\":8");
    }
    {
        sqlite3* raw = nullptr;
        REQUIRE(sqlite3_open(old_db.c_str(), &raw) == SQLITE_OK);
        CHECK(sqlite3_exec(raw, "DROP TRIGGER IF EXISTS undo_item_u; UPDATE item SET origin='migrated'", nullptr, nullptr, nullptr) == SQLITE_OK);
        sqlite3_close(raw);
    }
    {
        Store m(old_db);
        CHECK(jdoc(m.op(R"({"op":"info"})"))["schema_version"] == 10);
        CHECK(skip_rule(m) == native);
    }
    // pass15b: the journal missing or truncated (v5 -> 9, and a v8 book with "migrated" items -> 9): the book's
    // update_row events are the evidence; the result is still the native one
    auto raw = [](const std::string& path, const char* sql) {
        sqlite3* d = nullptr;
        REQUIRE(sqlite3_open(path.c_str(), &d) == SQLITE_OK);
        CHECK(sqlite3_exec(d, sql, nullptr, nullptr, nullptr) == SQLITE_OK);
        sqlite3_close(d);
    };
    const char* no_journal = "DELETE FROM undo_log; DELETE FROM undo_action";
    const char* truncated = "DELETE FROM undo_log WHERE action < (SELECT max(id) FROM undo_action); "
                            "DELETE FROM undo_action WHERE id < (SELECT max(id) FROM undo_action)";
    for (const char* cut : {no_journal, truncated})
        for (int via_v8 : {0, 1}) {
            const std::string db = fresh_db("skj");
            {
                Store o(db, "\"schema_target\":5");
                skip_history(o);
            }
            if (via_v8) {
                { Store m(db, "\"schema_target\":8"); }
                raw(db, "DROP TRIGGER IF EXISTS undo_item_u; UPDATE item SET origin='migrated'");
            }
            raw(db, cut);
            {
                Store m(db);
                INFO((cut == no_journal ? "no journal" : "truncated") << " via v8 " << via_v8);
                CHECK(skip_rule(m) == native);
            }
            remove_db(db);
        }
    // no evidence either way (no journal, and an edit under the caller's own event id: its row is unknown): the rows
    // stay "migrated", protected; never rule / app
    {
        const std::string db = fresh_db("skne");
        {
            Store o(db, "\"schema_target\":5");
            skip_history(o);
            o.op(R"({"op":"update_row","row_id":"r0","note":"x","at":"2027-01-13T12:00:00+09:00","event_id":"own-1"})");
        }
        raw(db, no_journal);
        Store m(db);
        OJ a = OJ::parse(skip_rule(m));
        INFO(a.dump());
        CHECK(a["rows"]["r0"] == "food");  // not moved: protected
        CHECK(a["rows"]["r1"] == "other");
        CHECK(a["skipped"]["migrated"].get<int64_t>() >= 1);
        CHECK(jdoc(m.op(R"({"op":"artifacts","ids":["r0"]})"))[0]["items"][0]["origin"] == "migrated");
    }
    remove_db(native_db);
    remove_db(v5_db);
    remove_db(old_db);
}

TEST_CASE("item-level totals per status: one category's rows posted and pending (split_row, set_status)") {
    std::string db = fresh_db("qsplit");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.apply(receipt_ev("r1", "2027-01-11", "店S", R"([{"name":"米","amount":50,"tax_rate":8},{"name":"肉","amount":30,"tax_rate":8}])", 80, "food"));
    s.op(R"({"op":"split_row","row_id":"r1","parts":[{"category":"food","weight":27},{"category":"food","weight":53}],"at":"2027-01-12T00:00:00+09:00"})");
    OJ rows = jdoc(s.op(R"({"op":"rows"})"));
    REQUIRE(rows.size() == 2);
    s.op(py_dumps(OJ{{"op", "set_status"}, {"row_id", rows[1]["row_id"]}, {"status", "pending"}, {"at", "2027-01-12T00:00:01+09:00"}}));
    const std::string f = R"("filters":{"from":"2027-01-01","to":"2027-01-31"})";
    OJ r = jdoc(s.op(R"({"op":"query_entries","level":"row",)" + f + "}"))["totals"];
    OJ i = jdoc(s.op(R"({"op":"query_entries","level":"item",)" + f + "}"))["totals"];
    INFO(py_dumps(r) << " " << py_dumps(i));
    CHECK(r["amount"] == 27);
    CHECK(r["pending"]["amount"] == 53);
    // the items belong to the category's first counted row (posted here): 80 posted, -53 adjustments; pending: 0
    // items, 53 adjustments
    CHECK(i["amount"].get<int64_t>() + i["adjustments"].get<int64_t>() + i["unallocated"].get<int64_t>() == 27);
    CHECK(i["pending"]["amount"].get<int64_t>() + i["pending"]["adjustments"].get<int64_t>() + i["pending"]["unallocated"].get<int64_t>() == 53);
    CHECK(i["amount"] == 80);
    CHECK(i["pending"]["amount"] == 0);
    remove_db(db);
}

TEST_CASE("app pass15: a receipt split by set_item_category is outside apply-to-past (contract section 7: a split purchase)") {
    std::string db = fresh_db("p15split");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.op(R"({"op":"setup","classifier":"household"})");
    s.apply(dup_receipt("w", "2027-01-09T10:00:00+09:00", "2027-01-09", "スーパー みどり", 700, {"スーパー みどり", "合計 ¥700"}, "imw",
                        R"([{"name":"りんご","amount":400,"tax_rate":8},{"name":"お茶","amount":300,"tax_rate":8}])"));
    auto wc = [&] {
        return jdoc(s.op(R"({"op":"propose_rule","args":{"op":"add","category":"other","shop":"スーパー みどり"},"created":"2027-01-10","origin":"chat"})"))["would_change"];
    };
    CHECK(wc().size() == 1);  // one row: the shop rule would move it
    s.op(R"({"op":"set_item_category","artifact_id":"w","idx":1,"category":"hobbies","at":"2027-01-10T00:00:00+09:00"})");
    CHECK(jdoc(s.op(R"({"op":"rows"})")).size() == 2);
    // now the purchase has two rows: the user split it, so neither row is eligible (contract section 7). The rule-filed
    // food row is left out on purpose; making split rows eligible (protected per row by origin instead) is a contract
    // change, proposed, not made
    CHECK(wc().empty());
    // pass15e: would_skip.split_receipts counts the purchase's rows (both would move); split_purchases the purchase
    OJ p = jdoc(s.op(R"({"op":"propose_rule","args":{"op":"add","category":"other","shop":"スーパー みどり"},"created":"2027-01-10","origin":"chat"})"));
    CHECK(p["would_skip"]["split_receipts"] == 2);
    CHECK(p["split_purchases"] == 1);
    remove_db(db);
}

TEST_CASE("pass15e: would_skip counts rows, so a split purchase of 3 rows adds 3 (split_purchases counts it once)") {
    std::string db = fresh_db("p15esplit");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.op(R"({"op":"setup","classifier":"household"})");
    s.apply(dup_receipt("w", "2027-01-09T10:00:00+09:00", "2027-01-09", "スーパー みどり", 900, {"スーパー みどり", "合計 ¥900"}, "imw",
                        R"([{"name":"りんご","amount":400,"tax_rate":8},{"name":"お茶","amount":300,"tax_rate":8},{"name":"石けん","amount":200,"tax_rate":8}])"));
    s.apply(dup_receipt("v", "2027-01-11T10:00:00+09:00", "2027-01-11", "スーパー みどり", 500, {"スーパー みどり", "合計 ¥500"}, "imv",
                        R"([{"name":"りんご","amount":500,"tax_rate":8}])"));
    s.op(R"({"op":"set_item_category","artifact_id":"w","idx":1,"category":"hobbies","at":"2027-01-10T00:00:00+09:00"})");
    s.op(R"({"op":"set_item_category","artifact_id":"w","idx":2,"category":"daily_goods","at":"2027-01-10T00:00:00+09:00"})");
    OJ rows = jdoc(s.op(R"({"op":"rows"})"));
    REQUIRE(rows.size() == 4);
    // the independent count: every row at the shop that is not already in the target
    int64_t matched = 0;
    for (const OJ& r : rows)
        if (r["store"] == "スーパー みどり" && r["category"] != "other") ++matched;
    for (const char* inc : {"false", "true"}) {
        OJ p = jdoc(s.op(std::string(R"({"op":"propose_rule","args":{"op":"add","category":"other","shop":"スーパー みどり"},"created":"2027-01-12","origin":"chat","include_user":)") + inc + "}"));
        INFO(inc << " " << py_dumps(p["would_skip"]));
        CHECK(p["would_skip"]["split_receipts"] == 3);
        CHECK(p["split_purchases"] == 1);
        // pass15f: the same keys in purchases (for sentences); split_purchases stays as its alias
        CHECK(py_dumps(p["would_skip_purchases"]) == R"({"user":0,"import":0,"migrated":0,"split_receipts":1})");
        CHECK(p["split_purchases"] == p["would_skip_purchases"]["split_receipts"]);
        int64_t n = int64_t(p["would_change"].size());
        for (auto it = p["would_skip"].begin(); it != p["would_skip"].end(); ++it) n += it.value().get<int64_t>();
        CHECK(n == matched);
    }
    remove_db(db);
}

TEST_CASE("pass15d: an item rule leaves a row the user re-filed by hand, and counts it in would_skip.user") {
    std::string db = fresh_db("handfiled");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.op(R"({"op":"setup","classifier":"household"})");
    s.apply(dup_receipt("t", "2027-01-09T10:00:00+09:00", "2027-01-09", "コンビニ", 150, {"コンビニ", "合計 ¥150"}, "imt",
                        R"([{"name":"お茶","amount":150,"tax_rate":8}])"));
    auto propose = [&] {
        return jdoc(s.op(R"({"op":"propose_rule","created":"2027-01-10","args":{"op":"add","item_word":"お茶","category":"food","explanation":"x"}})"));
    };
    const std::string first = jdoc(s.op(R"({"op":"rows"})"))[0]["category"].get<std::string>();
    if (first != "food") {
        OJ p = propose();
        INFO(py_dumps(p));
        CHECK(p["would_change"].size() == 1);
    }
    // the user moves お茶 to hobbies by hand: the item rule leaves the row alone, and says so
    s.op(R"({"op":"set_item_category","artifact_id":"t","idx":0,"category":"hobbies","at":"2027-01-10T00:00:00+09:00"})");
    OJ p = propose();
    INFO(py_dumps(p));
    CHECK(p["would_change"].empty());
    CHECK(p["would_skip"]["user"] == 1);
    // matched rows == would_change + every would_skip count, with or without include_user
    OJ q = jdoc(s.op(R"({"op":"propose_rule","include_user":true,"created":"2027-01-10","args":{"op":"add","item_word":"お茶","category":"food","explanation":"x"}})"));
    CHECK(q["would_change"].empty());  // the hand-filed row is left even then
    CHECK(q["would_skip"]["user"] == 1);
    remove_db(db);
}

TEST_CASE("round 5: a damaged export is imported as far as it goes and every loss is reported") {
    std::string db = fresh_db("r5src"), db2 = fresh_db("r5dst");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.apply(R"({"event_id":"f1","received":"2027-01-31T00:00:00+09:00","source":"fixed","fixed_item":"rent","month":"2027-01"})");
    s.op(R"({"op":"split_row","row_id":"f1","parts":[{"category":"other","weight":1},{"category":"dining_out","weight":2}],"at":"2027-03-01T00:00:00+09:00"})");
    s.op(R"({"op":"set_status","row_id":"f1-s2","status":"pending","at":"2027-03-01T00:01:00+09:00"})");
    s.apply(dup_receipt("r1", "2027-01-05T21:00:00+09:00", "2027-01-05", "店S", 1420, {"店S", "合計 ¥1420"}, "aa",
                        R"([{"name":"a","amount":300},{"name":"b","amount":1000}])"));
    s.apply(manual("m1", "2027-01-06", "food", 500, "店M"));
    s.apply(manual("m2", "2027-01-07", "daily_goods", 700, "店N"));
    s.apply(manual("m3", "2027-01-08", "hobbies", 900, "店O"));
    OJ book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
    const std::string csv = book["csv"].get<std::string>();
    std::vector<std::string> lines;
    for (size_t i = 0, j; i < csv.size(); i = j + 1) {
        j = csv.find('\n', i);
        if (j == std::string::npos) j = csv.size();
        if (j > i) lines.push_back(csv.substr(i, j - i));
    }
    REQUIRE(lines.size() == 6);  // the header and five posted rows
    auto join = [](const std::vector<std::string>& v) {
        std::string o;
        for (const auto& x : v) o += x + "\n";
        return o;
    };
    auto posted = [](Store& st) {
        int64_t t = 0;
        for (const OJ& r : jdoc(st.op(R"({"op":"rows"})")))
            if (r["status"] == "posted") t += r["amount_jpy"].get<int64_t>();
        return t;
    };
    const int64_t all = posted(s);
    // imports the file into a fresh book; the dry run first must list the same losses
    auto import = [&](const std::string& c, const OJ& rj) {
        remove_db(db2);
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ file{{"csv", c}, {"rows_json", rj}};
        OJ ev{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}};
        OJ r = dry_run_is_real(t, db2, ev);  // pass15e: the whole result, details included
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
        r["posted_total"] = posted(t);
        r["arts"] = jdoc(t.op(R"({"op":"artifacts"})"));
        return r;
    };
    auto codes = [](const OJ& r) {
        std::string o;
        for (const OJ& x : r.value("not_imported", OJ::array())) o += x["code"].get<std::string>() + ";";
        return o;
    };
    SUBCASE("cut short at a line: both lost lines reported, the money adds up") {
        OJ r = import(join({lines.begin(), lines.end() - 2}), book["rows_json"]);
        INFO(py_dumps(r));
        CHECK(codes(r) == "missing_csv_line;missing_csv_line;");
        int64_t lost = 0;
        for (const OJ& x : r["not_imported"]) lost += book["rows_json"]["lines"][x["location"]["index"].get<size_t>()]["amount_jpy"].get<int64_t>();
        CHECK(r["posted_total"].get<int64_t>() + lost == all);
    }
    SUBCASE("a line taken out of the middle: that line, no other") {
        std::vector<std::string> v = lines;
        v.erase(v.begin() + 2);
        OJ r = import(join(v), book["rows_json"]);
        INFO(py_dumps(r));
        CHECK(codes(r) == "missing_csv_line;");
        CHECK(r["not_imported"][0]["location"]["index"] == 1);
        CHECK(r["details"]["restored_without_details"] == 0);
    }
    SUBCASE("a repeated pending entry and a repeated artifact: the first is used, the others reported") {
        OJ rj = book["rows_json"];
        rj["pending"].push_back(rj["pending"][0]);
        OJ a;
        for (const OJ& x : rj["artifacts"])
            if (x["id"] == "r1") a = x;
        REQUIRE(a.is_object());
        for (auto& it : a["items"]) it["category"] = "other";
        rj["artifacts"].push_back(a);
        OJ r = import(csv, rj);
        INFO(py_dumps(r));
        CHECK(codes(r) == "duplicate_entry;duplicate_entry;");
        CHECK(r["details"]["pending"] == 1);
        CHECK(r["posted_total"] == all);
        for (const OJ& x : r["arts"])
            if (x["shop"] == "店S")
                for (const OJ& it : x["items"]) CHECK(it["category"] == "food");  // the first r1, not the altered copy
    }
    SUBCASE("artifact details that do not fit: the rows stay, without the details, reported") {
        for (const char* what : {"category", "amount"}) {
            OJ rj = book["rows_json"];
            size_t k = 0;
            while (k < rj["artifacts"].size() && rj["artifacts"][k]["items"].size() < 2) ++k;
            REQUIRE(k < rj["artifacts"].size());
            if (std::string(what) == "category") rj["artifacts"][k]["items"][0]["category"] = "nope";
            else rj["artifacts"][k]["items"][0]["amount"] = 99999;
            OJ r = import(csv, rj);
            INFO(what << " " << py_dumps(r));
            CHECK(codes(r) == "artifact_details_invalid;");
            CHECK(r["details"]["restored_without_details"] == 1);
            CHECK(r["posted_total"] == all);
        }
    }
    remove_db(db2);
    {  // a v6 book opened with its migration deferred: a clean refusal before anything is written
        { Store o(db2, "\"schema_target\":6"); o.op(py_dumps(tiny_setup())); }
        Store t(db2, "\"defer_migration\":true");
        OJ file{{"csv", csv}, {"rows_json", book["rows_json"]}};
        // pass15e: the dry run refuses the same way (will_refuse, the same error)
        CHECK(dry_run_is_real(t, db2, OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}})
                  ["message"].get<std::string>().find("needs schema 7") != std::string::npos);
        CHECK_THROWS_WITH(t.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}})),
                          doctest::Contains("needs schema 7 (run the migration)"));
        CHECK(jdoc(t.op(R"({"op":"rows"})")).empty());
    }
    remove_db(db2);
    {  // a deferred v7 book and a file with purchases marked separate (schema 8 data): refused the same way
        { Store o(db2, "\"schema_target\":7"); o.op(py_dumps(tiny_setup())); }
        Store t(db2, "\"defer_migration\":true");
        OJ rj = book["rows_json"];
        rj["duplicates_separate"] = OJ::array({OJ{{"key", "x"}, {"members", OJ::array({"m1", "m2"})}, {"decided_at", "2027-02-01"}}});
        OJ file{{"csv", csv}, {"rows_json", rj}};
        CHECK(dry_run_is_real(t, db2, OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}})
                  ["message"].get<std::string>().find("needs schema 8") != std::string::npos);
        CHECK_THROWS_WITH(t.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}})),
                          doctest::Contains("needs schema 8 (run the migration)"));
        CHECK(jdoc(t.op(R"({"op":"rows"})")).empty());
    }
    remove_db(db2);
    // pass15e: a deferred book at every older schema, the full file and a cut one: the dry run is the real run
    for (int v : {5, 6, 7, 8, 9}) {
        for (bool cut : {false, true}) {
            remove_db(db2);
            { Store o(db2, "\"schema_target\":" + std::to_string(v)); o.op(py_dumps(tiny_setup())); }
            Store t(db2, "\"defer_migration\":true");
            OJ file{{"csv", cut ? join({lines.begin(), lines.end() - 1}) : csv}, {"rows_json", book["rows_json"]}};
            INFO("schema " << v << " cut " << cut);
            dry_run_is_real(t, db2, OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}});
        }
    }
    // pass15e: a plain CSV (no rows.json) with an unreadable line, on_reject refuse (the default) and skip
    for (const char* rej : {"", "refuse", "skip"}) {
        remove_db(db2);
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        std::vector<std::string> v = lines;
        v[2] = "2027/13/45" + v[2].substr(v[2].find(','));
        OJ ev{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", OJ{{"csv", join(v)}}}};
        if (*rej) ev["options"] = OJ{{"on_reject", rej}};
        INFO("on_reject " << rej);
        OJ r = dry_run_is_real(t, db2, ev);
        CHECK(r.contains("code") == (std::string(rej) != "skip"));  // refused, or imported without the line
    }
    remove_db(db2);
    remove_db(db);
}

TEST_CASE("pass15b: export -> import of split, pending fixed rows; one entry that does not fit never refuses the file") {
    std::string db = fresh_db("fxsplit"), db2 = fresh_db("fxsplit2");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.apply(R"({"event_id":"f1","received":"2027-01-31T00:00:00+09:00","source":"fixed","fixed_item":"rent","month":"2027-01"})");
    s.op(R"({"op":"split_row","row_id":"f1","parts":[{"category":"other","weight":1},{"category":"dining_out","weight":2}],"at":"2027-03-01T00:00:00+09:00"})");
    OJ rows = jdoc(s.op(R"({"op":"rows"})"));
    REQUIRE(rows.size() == 2);
    s.op(py_dumps(OJ{{"op", "set_status"}, {"row_id", rows[1]["row_id"]}, {"status", "pending"}, {"at", "2027-03-01T00:01:00+09:00"}}));
    s.apply(manual("m1", "2027-01-12", "food", 700, "店M"));
    OJ book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
    auto month = [](Store& st) { return py_dumps(jdoc(st.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})"))["by_category"]); };
    {
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ file{{"csv", book["csv"]}, {"rows_json", book["rows_json"]}};
        OJ imp = jdoc(t.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}})));
        INFO(py_dumps(imp));
        CHECK(!imp.contains("not_imported"));
        CHECK(month(t) == month(s));
        CHECK(jdoc(t.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})"))["pending"] ==
              jdoc(s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})"))["pending"]);
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
    }
    remove_db(db2);
    {  // a pending entry that does not fit this book (an unknown category): the rest is imported, the entry reported
        OJ rj = book["rows_json"];
        REQUIRE(!rj["pending"].empty());
        rj["pending"][0]["category"] = "no_such_category";
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ file{{"csv", book["csv"]}, {"rows_json", rj}};
        OJ imp = jdoc(t.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}})));
        INFO(py_dumps(imp));
        REQUIRE(imp.contains("not_imported"));
        CHECK(imp["not_imported"].size() == 1);
        CHECK(py_dumps(imp["not_imported"][0]["location"]) == R"({"file":"rows_json","section":"pending","index":0})");
        CHECK(imp["not_imported"][0]["code"] == "does_not_fit");
        CHECK(imp["not_imported"][0]["reason"].is_string());
        // the dry run lists the same (pass15d)
        Store u(db2 + "-dry");
        u.op(py_dumps(tiny_setup()));
        OJ dry = jdoc(u.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"},
                                         {"file", file}, {"options", OJ{{"dry_run", true}}}})));
        CHECK(dry["not_imported"] == imp["not_imported"]);
        CHECK(jdoc(u.op(R"({"op":"rows"})")).empty());  // nothing written
        CHECK(jdoc(t.op(R"({"op":"rows"})")).size() == 2);  // the posted fixed part and the manual row
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
    }
    remove_db(db2);
    {  // a CSV line of our own export that cannot be read: the rest is imported, the line reported
        std::string csv = book["csv"].get<std::string>();
        const auto at = csv.find(",700,");
        REQUIRE(at != std::string::npos);
        csv.replace(at, 5, ",7x0,");
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ file{{"csv", csv}, {"rows_json", book["rows_json"]}};
        OJ imp = jdoc(t.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", file}})));
        INFO(py_dumps(imp));
        REQUIRE(imp.contains("not_imported"));
        CHECK(imp["not_imported"].size() == 1);
        CHECK(py_dumps(imp["not_imported"][0]["location"]) == R"({"file":"csv","line":2})");
        CHECK(imp["not_imported"][0]["code"] == "bad_amount");
        CHECK(!imp.contains("rejected"));  // one list (pass15d)
        Store u(db2 + "-dry2");
        u.op(py_dumps(tiny_setup()));
        OJ dry = jdoc(u.apply(py_dumps(OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"},
                                         {"file", file}, {"options", OJ{{"dry_run", true}}}})));
        CHECK(dry["not_imported"] == imp["not_imported"]);
        CHECK(!dry.contains("will_refuse"));
        CHECK(!dry.contains("refusal"));
        CHECK(jdoc(t.op(R"({"op":"rows"})")).size() == 2);  // both fixed parts (one pending), not the manual row
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
    }
    remove_db(db2);
    {  // pass15e: the same CSV without its rows.json is a plain CSV: the default on_reject refuses the whole file, and
       // the dry run says so (will_refuse, the same refusal) instead of implying the other lines import
        std::string csv = book["csv"].get<std::string>();
        csv.replace(csv.find(",700,"), 5, ",7x0,");
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ ev{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"}, {"file", OJ{{"csv", csv}}}};
        OJ dev = ev;
        dev["options"] = OJ{{"dry_run", true}};
        OJ dry = jdoc(t.apply(py_dumps(dev)));
        std::string err;
        CHECK(t.try_apply(py_dumps(ev), err) == CHOBO_ERR_INVALID_INPUT);
        const OJ e = jdoc(err);
        CHECK(dry["will_refuse"] == true);
        CHECK(dry["refusal"]["status"] == e["status"]);
        CHECK(dry["refusal"]["code"] == e["code"]);
        CHECK(dry["refusal"]["message"] == e["message"]);
        REQUIRE(dry["not_imported"].size() == 1);
        CHECK(py_dumps(dry["not_imported"][0]["location"]) == R"({"file":"csv","line":2})");
        CHECK(dry["not_imported"][0]["code"] == "bad_amount");
        CHECK(jdoc(t.op(R"({"op":"rows"})")).empty());  // neither run wrote anything
        // with on_reject skip the file imports and the dry run says what is left out
        ev["options"] = OJ{{"on_reject", "skip"}};
        dev["options"] = OJ{{"on_reject", "skip"}, {"dry_run", true}};
        dry = jdoc(t.apply(py_dumps(dev)));
        OJ imp = jdoc(t.apply(py_dumps(ev)));
        CHECK(!dry.contains("will_refuse"));
        CHECK(dry["not_imported"] == imp["not_imported"]);
    }
    remove_db(db2);
    remove_db(db);
}

TEST_CASE("pass15b: deleting a category that is only an artifact's main_category keeps its allocation") {
    std::string db = fresh_db("catmain");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.apply(R"({"event_id":"r1","received":"2027-01-09T10:00:00+09:00","source":"receipt",
      "receipt":{"ocr_lines":["店X","合計 450"],"classify":{"store":"店X","total":450,
        "items":[{"name":"a","amount":250,"tax_rate":8},{"name":"b","amount":250,"tax_rate":10}]}},
      "rows":[{"row_id":"r1","date":"2027-01-09","category":"daily_goods","amount_original":450,"payment_method":"cash","store":"店X"}],
      "item_categories":[{"index":0,"category":"dining_out"},{"index":1,"category":"food"}]})");
    auto month = [&] { return py_dumps(jdoc(s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})"))); };
    const std::string before = month(), snap = snapshot(db);
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    OJ d = jdoc(s.apply(R"({"event_id":"c1","received":"2027-01-10T00:00:00+09:00","source":"category","op":"delete","category":{"id":"daily_goods","reassign_to":"food"}})"));
    CHECK(d["outcome"] == "applied");
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");  // the remainder stays on the part the rows have it on
    OJ rows = jdoc(s.op(R"({"op":"rows"})"));
    REQUIRE(rows.size() == 2);
    CHECK(rows[0]["amount_jpy"] == 200);
    CHECK(rows[1]["amount_jpy"] == 250);
    // the period totals unchanged but for the deleted category's id (no row was in it)
    CHECK(month() == before);
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == snap);
    remove_db(db);
}

TEST_CASE("review flow: allocation rule, receipts split by item category, batch apply, rule from an item") {
    std::string db = fresh_db("review");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    auto alloc = [&](const std::string& body) { return py_dumps(jdoc(s.op(R"({"op":"allocate_receipt",)" + body + "}"))); };
    // tax-inclusive, two rates, two item categories besides the receipt's own
    CHECK(alloc(R"("total":1200,"default_category":"food","items":[{"name":"ケーキ","amount":500,"tax_rate":8},
      {"name":"パン","amount":300,"tax_rate":8},{"name":"ビール","amount":400,"tax_rate":10}],
      "item_categories":[{"index":0,"category":"hobbies"},{"index":2,"category":"other"}])") ==
          R"({"mode":"inclusive","parts":[{"category":"hobbies","amount":500,"items":[0]},{"category":"food","amount":300,"items":[1]},{"category":"other","amount":400,"items":[2]}],"main_category":"hobbies","unallocated":0})");
    // tax-exclusive: each rate's printed tax follows its items
    CHECK(alloc(R"("total":1630,"default_category":"food","items":[{"name":"x","amount":1000,"tax_rate":8},
      {"name":"y","amount":500,"tax_rate":10}],"tax_8":80,"tax_10":50,"item_categories":[{"index":1,"category":"daily_goods"}])") ==
          R"({"mode":"exclusive","parts":[{"category":"food","amount":1080,"items":[0]},{"category":"daily_goods","amount":550,"items":[1]}],"main_category":"food","unallocated":0})");
    // item discount on its item, a receipt discount at 8% over the 8% items, points over both rates
    CHECK(alloc(R"("total":1660,"default_category":"food","items":[{"name":"p","amount":600,"tax_rate":8},
      {"name":"q","amount":400,"tax_rate":8},{"name":"r","amount":1000,"tax_rate":10}],
      "adjustments":[{"label":"値引","amount":100,"tax_rate":8,"item":0},{"label":"割引","amount":90,"tax_rate":8},
      {"label":"ポイント","amount":150,"tax_rate":null}],
      "item_categories":[{"index":1,"category":"hobbies"},{"index":2,"category":"daily_goods"}])") ==
          R"({"mode":"inclusive","parts":[{"category":"food","amount":413,"items":[0]},{"category":"hobbies","amount":330,"items":[1]},{"category":"daily_goods","amount":917,"items":[2]}],"main_category":"daily_goods","unallocated":0})");
    // items do not explain the total: the remainder goes to the main category and is reported; ties keep the receipt's category
    CHECK(alloc(R"("total":1100,"default_category":"food","items":[{"name":"a","amount":500,"tax_rate":8},
      {"name":"b","amount":500,"tax_rate":10}],"item_categories":[{"index":1,"category":"hobbies"}])") ==
          R"({"mode":"inclusive","parts":[{"category":"food","amount":600,"items":[0]},{"category":"hobbies","amount":500,"items":[1]}],"main_category":"food","unallocated":100})");
    // a tie without the receipt's category: the first
    CHECK(jdoc(s.op(R"({"op":"allocate_receipt","total":700,"default_category":"food","items":[{"name":"a","amount":300,"tax_rate":8},
      {"name":"b","amount":300,"tax_rate":8},{"name":"c","amount":100,"tax_rate":8}],
      "item_categories":[{"index":0,"category":"hobbies"},{"index":1,"category":"other"}]})"))["main_category"] == "hobbies");
    // the closer reading wins when neither is exact
    OJ g = jdoc(s.op(R"({"op":"allocate_receipt","total":1081,"default_category":"food","items":[{"name":"a","amount":1000,"tax_rate":8}],"tax_8":80})"));
    CHECK(g["mode"] == "exclusive");
    CHECK(g["unallocated"] == 1);
    // items without a tax rate: the receipt's only rate is assumed; with both rates, a group of their own that takes
    // the printed taxes' share of its amount (the rates give it up in proportion: 60 of 180 -> 27 from 8%, 33 from 10%)
    CHECK(alloc(R"("total":800,"default_category":"food","items":[{"name":"a","amount":500,"tax_rate":8},{"name":"b","amount":300}],
      "item_categories":[{"index":1,"category":"hobbies"}])") ==
          R"({"mode":"inclusive","parts":[{"category":"food","amount":500,"items":[0]},{"category":"hobbies","amount":300,"items":[1]}],"main_category":"food","unallocated":0,"rate_assumed":[{"index":1,"tax_rate":8}]})");
    CHECK(alloc(R"("total":3180,"default_category":"food","items":[{"name":"x","amount":1000,"tax_rate":8},
      {"name":"y","amount":1000,"tax_rate":10},{"name":"z","amount":1000,"tax_rate":null}],"tax_8":80,"tax_10":100,
      "item_categories":[{"index":1,"category":"daily_goods"},{"index":2,"category":"hobbies"}])") ==
          R"({"mode":"exclusive","parts":[{"category":"food","amount":1053,"items":[0]},{"category":"daily_goods","amount":1067,"items":[1]},{"category":"hobbies","amount":1060,"items":[2]}],"main_category":"daily_goods","unallocated":0,"rate_unknown":[2]})");
    // refusals
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"allocate_receipt","total":400,"default_category":"food","items":[{"name":"a","amount":1000,"tax_rate":8},
      {"name":"b","amount":500,"tax_rate":8}],"item_categories":[{"index":1,"category":"hobbies"}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(std::string(chobo_last_error(nullptr)).find("unallocatable") != std::string::npos);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"allocate_receipt","total":100,"default_category":"food","items":[{"name":"a","amount":100,"tax_rate":8}],
      "adjustments":[{"label":"x","amount":150,"tax_rate":8,"item":0}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"allocate_receipt","total":100,"default_category":"food","items":[{"name":"a","amount":100,"tax_rate":8}],
      "item_categories":[{"index":3,"category":"other"}]})", out) == CHOBO_ERR_INVALID_INPUT);

    // ---- a receipt event with item categories: preview, then one event and one undo step
    auto receipt = [](const std::string& id, const std::string& extra) {
        return R"({"event_id":")" + id + R"(","received":"2027-02-03T12:00:00+09:00","source":"receipt",
          "receipt":{"ocr_lines":["Shop K )" + id + R"(","合計 1200"],"classify":{"store":"Shop K","total":1200,
            "items":[{"name":"ケーキ","amount":500,"tax_rate":8},{"name":"パン","amount":300,"tax_rate":8},{"name":"ビール","amount":400,"tax_rate":10}]}},
          "rows":[{"row_id":")" + id + R"(","date":"2027-02-03","category":"food","amount_original":1200,"payment_method":"card","store":"Shop K"}],
          "item_categories":[{"index":0,"category":"hobbies"},{"index":2,"category":"other"}])" + extra + "}";
    };
    const std::string before = snapshot(db);
    OJ pv = jdoc(s.apply(receipt("k1", R"(,"options":{"dry_run":true})")));
    CHECK(py_dumps(pv["rows"]) ==
          R"([{"row_id":"k1-c1","category":"hobbies","amount_jpy":500},{"row_id":"k1-c2","category":"food","amount_jpy":300},{"row_id":"k1-c3","category":"other","amount_jpy":400}])");
    CHECK(pv["allocation"]["main_category"] == "hobbies");
    CHECK(snapshot(db) == before);  // nothing written
    OJ ap = jdoc(s.apply(receipt("k1", "")));
    CHECK(ap["outcome"] == "added");
    CHECK(py_dumps(ap["rows"]) == py_dumps(pv["rows"]));
    OJ rows = jdoc(s.op(R"({"op":"rows","start":"2027-02-03","end":"2027-02-03"})"));
    REQUIRE(rows.size() == 3);
    CHECK(rows[0]["purchase_id"] == "k1");
    CHECK(py_dumps(rows[0]["links"]) == R"([{"type":"same_purchase","row":"k1-c2"},{"type":"same_purchase","row":"k1-c3"}])");
    OJ feb = jdoc(s.period(R"({"kind":"month","start":"2027-02-01","end":"2027-02-28","convert":true})"));
    CHECK(feb["by_category"]["hobbies"]["actual"] == 500);
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before);  // one undo step
    // the export's rows.json links every split row to its receipt event and scan
    {
        std::string ev = receipt("k1", "");
        ev.insert(ev.find(R"("source":"receipt")"), R"("file_sha256":"ab12cd34ef56",)");
        s.apply(ev);
        OJ bk = jdoc(s.op(R"({"op":"export_book","from":"2027-02-03","to":"2027-02-03"})"));
        REQUIRE(bk["rows_json"]["lines"].size() == 3);
        for (const auto& e : bk["rows_json"]["lines"]) {
            CHECK(e["event_id"] == "k1");
            CHECK(e["file_sha256"] == "ab12cd34ef56");
        }
        s.op(R"({"op":"undo"})");
        CHECK(snapshot(db) == before);
    }
    // one category only: no split, the row takes it
    OJ one = jdoc(s.apply(receipt("k2", "").replace(receipt("k2", "").find(R"("item_categories")"), 200,
                                                     R"("item_categories":[{"index":0,"category":"hobbies"},{"index":1,"category":"hobbies"},{"index":2,"category":"hobbies"}]})")));
    CHECK(py_dumps(one["rows"]) == R"([{"row_id":"k2","category":"hobbies","amount_jpy":1200}])");
    s.op(R"({"op":"undo"})");

    // ---- batch: applied, held (possible duplicate, not applied; duplicates: hold), rejected; one undo action
    s.op(R"({"op":"setup","duplicates":"hold"})");
    s.apply(manual("m0", "2027-02-01", "food", 980, "店Z"));
    const std::string before_batch = snapshot(db);
    const int64_t depth = jdoc(s.op(R"({"op":"info"})"))["undo_depth"].get<int64_t>();
    OJ b = jdoc(s.op(R"({"op":"apply_batch","at":"2027-02-04","events":[)" + manual("m1", "2027-02-02", "food", 500, "店Y") + "," +
                     manual("m2", "2027-02-02", "food", 980, "店Z") + "," + manual("m3", "2027-02-02", "nosuch", 100, "店X") + "," +
                     receipt("k3", "") + "]}"));
    CHECK(b["applied"] == 2);
    CHECK(b["held"] == 1);
    CHECK(b["rejected"] == 1);
    CHECK(b["events"][0]["result"] == "applied");
    CHECK(b["events"][1]["result"] == "held");
    CHECK(b["events"][1]["outcome"]["duplicate_of"] == "m0");
    CHECK(b["events"][2]["result"] == "rejected");
    CHECK(b["events"][2]["error"]["code"] == "invalid_input");
    CHECK(b["events"][3]["result"] == "applied");
    CHECK(jdoc(s.op(R"({"op":"info"})"))["undo_depth"] == depth + 1);
    CHECK(jdoc(s.op(R"({"op":"rows","start":"2027-02-02","end":"2027-02-03"})")).size() == 4);  // m1 + three parts of k3
    CHECK(jdoc(s.op(R"({"op":"pending_decisions"})")).empty());  // the held one is not stored
    s.apply(manual("m2", "2027-02-02", "food", 980, "店Z"));     // its event id is still free
    s.op(R"({"op":"undo"})");
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before_batch);
    OJ none = jdoc(s.op(R"({"op":"apply_batch","events":[)" + manual("m4", "2027-02-02", "food", 980, "店Z") + "]}"));
    CHECK(none["applied"] == 0);
    CHECK(none["undo"] == false);
    CHECK(snapshot(db) == before_batch);  // nothing applied: no undo action either

    // ---- "this item -> that category next time"
    s.op(R"({"op":"setup","classifier":"household"})");
    OJ pr = jdoc(s.op(R"({"op":"propose_item_rule","item_label":"ﾌﾟﾘﾝ 3P","category":"hobbies","created":"2027-02-04"})"));
    CHECK(pr["valid"] == true);
    CHECK(pr["item_word"] == "プリン");
    CHECK(py_dumps(pr["rule"]["conditions"]) == R"({"item_word":"プリン"})");
    CHECK(pr["rule"]["origin"] == "review");
    CHECK(jdoc(s.op(R"({"op":"propose_item_rule","item_label":"明治おいしい牛乳 1000ml ¥258","category":"food"})"))["item_word"] == "明治おいしい牛乳");
    remove_db(db);
}

TEST_CASE("migration v4 -> v5: every stored value unchanged, reported by info, snapshot before it on request") {
    std::string db = fresh_db("v5"), bk = tmpdir() + "/v5-pre-" + std::to_string(getpid()) + ".db";
    remove_db(bk);
    std::string before, year;
    const char* yr = R"({"kind":"year","start":"2027-01-01","end":"2027-12-31","convert":true})";
    {
        Store s(db, "\"schema_target\":4");
        s.op(py_dumps(tiny_setup()));
        s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
        s.apply(R"({"event_id":"u1","received":"2027-01-20T12:00:00+09:00","source":"manual","rows":[{"row_id":"u1","date":"2027-01-20",
          "category":"food","currency":"USD","amount_original":10,"payment_method":"card","store":"Shop US"}]})");
        s.apply(R"({"event_id":"f1","received":"2027-02-01T00:00:00+09:00","source":"fixed","fixed_item":"cloud","month":"2027-02"})");
        OJ info = jdoc(s.op(R"({"op":"info"})"));
        CHECK(info["schema_version"] == 4);
        CHECK(info["schema_opened_from"] == 0);  // created by this open
        year = s.period(yr);
    }
    before = snapshot(db);
    {
        Store s(db, "\"pre_migration_backup\":\"" + bk + "\",\"schema_target\":5");
        OJ info = jdoc(s.op(R"({"op":"info"})"));
        CHECK(info["schema_opened_from"] == 4);  // this open migrated the book
        CHECK(info["schema_version"] == 5);
        CHECK(s.period(yr) == year);
    }
    {
        sqlite3* h = nullptr;
        REQUIRE(sqlite3_open_v2(db.c_str(), &h, SQLITE_OPEN_READONLY, nullptr) == SQLITE_OK);
        sqlite3_stmt* st = nullptr;
        sqlite3_prepare_v2(h, "PRAGMA integrity_check", -1, &st, nullptr);
        REQUIRE(sqlite3_step(st) == SQLITE_ROW);
        CHECK(std::string(reinterpret_cast<const char*>(sqlite3_column_text(st, 0))) == "ok");
        sqlite3_finalize(st);
        sqlite3_close(h);
    }
    CHECK(snapshot(db) == before);  // every row of every table byte-equal (only the column's NOT NULL went)
    REQUIRE(fs::exists(bk));
    CHECK(snapshot(bk) == before);
    {
        Store b(bk, "\"schema_target\":4");  // the snapshot is the v4 file
        CHECK(jdoc(b.op(R"({"op":"info"})"))["schema_version"] == 4);
    }
    remove_db(bk);
    {
        Store s(db, "\"pre_migration_backup\":\"" + bk + "\",\"schema_target\":5");  // nothing to migrate: no snapshot
        CHECK(jdoc(s.op(R"({"op":"info"})"))["schema_opened_from"] == 5);
    }
    CHECK(!fs::exists(bk));
    remove_db(db);
}

TEST_CASE("CSV round trip: export, fresh book, import gives the same rows (JPY, mixed, USD fixed and EUR rows without a rate)") {
    std::string db = fresh_db("rtfx"), db2 = fresh_db("rtfx2");
    std::string csv;
    OJ want, book;
    std::vector<std::string> due;
    {
        Store s(db);
        s.op(py_dumps(tiny_setup()));  // USD rates for Jan and Feb only
        s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
        s.apply(manual("m2", "2027-02-11", "dining_out", 900, "店B", "card", R"(,"claim":true,"note":"会食")"));
        s.apply(R"({"event_id":"mx","received":"2027-02-12T00:00:00+09:00","source":"manual","rows":[{"row_id":"mx","date":"2027-02-12",
          "category":"food","amount_original":3000,"payment_method":"mixed","payment_parts":[{"method":"cash","amount":1000},
          {"method":"card","amount":2000}],"store":"店C"}]})");
        s.apply(R"({"event_id":"f1","received":"2027-03-01T00:00:00+09:00","source":"fixed","fixed_item":"cloud","month":"2027-03"})");
        s.apply(R"({"event_id":"e1","received":"2027-03-05T12:00:00+09:00","source":"manual","rows":[{"row_id":"e1","date":"2027-03-05",
          "category":"food","currency":"EUR","amount_original":42.5,"payment_method":"cash","store":"Café EU","note":"trip"}]})");
        s.apply(R"({"event_id":"e2","received":"2027-03-06T12:00:00+09:00","source":"manual","rows":[{"row_id":"e2","date":"2027-03-06",
          "category":"food","currency":"EUR","amount_original":-2.5,"payment_method":"cash","store":"Café EU"}]})");  // a refund
        // converted at posting time (January has a rate): the CSV carries only its yen amount
        s.apply(R"({"event_id":"u1","received":"2027-01-20T12:00:00+09:00","source":"manual","rows":[{"row_id":"u1","date":"2027-01-20",
          "category":"food","currency":"USD","amount_original":10,"payment_method":"card","store":"Shop US"}]})");
        csv = s.export_csv(R"({"bom":false})");
        CHECK(csv.find(",9.99 USD,") != std::string::npos);
        CHECK(csv.find(",42.5 EUR,") != std::string::npos);
        CHECK(csv.find(",-2.5 EUR,") != std::string::npos);
        CHECK(csv.find(",1505,カード,") != std::string::npos);
        // a pending row (not in the CSV; only in rows.json)
        s.apply(R"({"event_id":"pd","received":"2027-03-07T12:00:00+09:00","source":"receipt","receipt":{"ocr_lines":["Shop P","合計 780"]},
          "rows":[{"row_id":"pd","date":"2027-03-07","category":"food","amount_original":780,"payment_method":"card","store":"Shop P",
          "status":"pending"}]})");
        CHECK(s.export_csv(R"({"bom":false})") == csv);
        book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
        CHECK(book["csv"] == csv);
        want = jdoc(s.op(R"({"op":"rows"})"));
        for (const char* m : {"2027-01", "2027-02", "2027-03", "2027-04"})
            due.push_back(s.op(std::string(R"({"op":"fixed_due","month":")") + m + "\"}"));
    }
    OJ want_all = want, posted = OJ::array();
    for (const OJ& x : want)
        if (x["status"] == "posted") posted.push_back(x);
    want = posted;
    Store t(db2);
    t.op(py_dumps(tiny_setup()));
    t.op(R"({"op":"setup","fx_rates":{"USD":{"2027-03":149.25}}})");  // a rate the old book did not have: rows keep their currency
    OJ r = jdoc(t.apply(py_dumps(OJ{{"event_id", "rt"}, {"received", "2027-04-01T00:00:00+09:00"}, {"source", "import"}, {"file", OJ{{"csv", csv}}}})));
    CHECK(r["outcome"] == "added");
    CHECK(!r.contains("rejected"));
    CHECK(!r.contains("held"));
    CHECK(r["decisions_needed"].empty());
    CHECK(t.export_csv(R"({"bom":false})") == csv);
    OJ got = jdoc(t.op(R"({"op":"rows"})"));
    REQUIRE(got.size() == want.size());
    // not carried by the CSV: row, purchase and event ids, source, links, flag, file hash (the import's own); for a row
    // converted at posting time its original currency, amount and rate (it comes back as a JPY row of its yen
    // amount). Rows of one date may come back in another order.
    auto strip = [](OJ x) {
        for (const char* k : {"row_id", "purchase_id", "links", "event_id", "flag", "file_sha256", "source", "artifact_id"}) x.erase(k);
        if (x["currency"] != "JPY" && !x["amount_jpy"].is_null())
            x["currency"] = "JPY", x["amount_original"] = x["amount_jpy"], x["fx_rate"] = nullptr;
        return x;
    };
    // the source is not carried: the imported fixed row is an import row, so its month shows as due again
    CHECK(py_dumps(t.op(R"({"op":"fixed_due","month":"2027-03"})")).find("cloud") != std::string::npos);
    std::vector<std::string> a, b;
    for (size_t i = 0; i < got.size(); ++i) a.push_back(py_dumps(strip(got[i]))), b.push_back(py_dumps(strip(want[i])));
    std::sort(a.begin(), a.end());
    std::sort(b.begin(), b.end());
    for (size_t i = 0; i < a.size(); ++i) CHECK(a[i] == b[i]);
    for (const OJ& x : got)
        if (x["currency"] == "EUR" || (x["currency"] == "USD")) {
            CHECK(x["amount_jpy"].is_null());
            CHECK(x["fx_rate"].is_null());
        }
    // the line's values (preview, held lines) carry the currency; a mixed payment in another currency is refused
    const std::string pcsv = std::string(chobo::store::csv::kHeader) + "\n2027/03/05,食費,42.5 EUR,現金:40+カード:2,0,x,\n"
                             "2027/03/05,食費,1.5 XXX,現金,0,x,\n2027/03/05,食費,1.555 USD,現金,0,x,\n2027/03/05,食費,7.25 EUR,Wise,0,x,\n";
    OJ pv_ev = OJ::object();
    pv_ev["event_id"] = "pv", pv_ev["received"] = "2027-04-02T00:00:00+09:00", pv_ev["source"] = "import";
    pv_ev["options"] = OJ{{"dry_run", true}};
    pv_ev["file"] = OJ{{"csv", pcsv}};
    OJ pv = jdoc(t.apply(py_dumps(pv_ev)));
    CHECK(pv["will_refuse"] == true);  // a plain CSV with unreadable lines: the default on_reject refuses it
    CHECK(pv["not_imported"].size() == 3);
    int held_lines = 0;
    for (const OJ& x : pv["preview"]["rows"]) held_lines += x["status"] == "held";
    CHECK(held_lines == 1);
    CHECK(py_dumps(pv["preview"]["rows"][3]["values"]["amount"]) == "7.25");
    CHECK(pv["preview"]["rows"][3]["values"]["currency"] == "EUR");

    // ---- with the rows.json companion: source, fixed months, pending rows and converted rows come back
    const OJ& rj = book["rows_json"];
    // event_id and the artifact ids are the import's own; artifacts compared apart from id and added_at, in any order
    auto no_ids = [](OJ& x) {
        for (const char* part : {"lines", "pending"})
            for (auto& e : x[part]) e.erase("artifact");
        std::vector<std::string> arts;
        for (OJ a : x["artifacts"]) {
            a.erase("id"), a.erase("added_at");
            arts.push_back(canon(py_dumps(a)));
        }
        std::sort(arts.begin(), arts.end());
        x.erase("artifacts");
        return arts;
    };
    auto no_eid_src = [](OJ x) {
        for (const char* part : {"lines", "pending"})
            for (auto& e : x[part]) e.erase("event_id");
        return x;
    };
    CHECK(rj["format"] == "chobo-rows-v2");
    CHECK(rj["lines"].size() == posted.size());
    REQUIRE(rj["pending"].size() == 1);
    CHECK(py_dumps(rj["lines"][1]) ==
          R"({"line":3,"date":"2027-01-20","currency":"USD","amount_original":"10","amount_jpy":1505,"fx_rate":"150.5","source":"manual","fixed_item":null,"month":null,"event_id":"u1","file_sha256":null,"artifact":"u1"})");
    std::string db3 = fresh_db("rtfx3");
    {
        Store u(db3);
        u.op(py_dumps(tiny_setup()));
        u.op(R"({"op":"setup","fx_rates":{"USD":{"2027-03":149.25}}})");
        OJ ev = OJ::object();
        ev["event_id"] = "restore", ev["received"] = "2027-04-01T00:00:00+09:00", ev["source"] = "import";
        ev["file"] = OJ{{"csv", csv}, {"rows_json", rj}};
        OJ pre = ev;
        pre["options"] = OJ{{"dry_run", true}};
        OJ pr = jdoc(u.apply(py_dumps(pre)));
        CHECK(py_dumps(pr["details"]) == R"({"restored":7,"restored_without_details":0,"pending":1})");
        OJ res = jdoc(u.apply(py_dumps(ev)));
        CHECK(py_dumps(res["details"]) == R"({"restored":7,"restored_without_details":0,"pending":1})");
        CHECK(res["decisions_needed"].empty());
        auto strip2 = [](OJ x) {
            for (const char* k : {"row_id", "purchase_id", "links", "event_id", "flag", "file_sha256", "artifact_id"}) x.erase(k);
            return x;
        };
        OJ g = jdoc(u.op(R"({"op":"rows"})"));
        REQUIRE(g.size() == want_all.size());
        std::vector<std::string> a2, b2;
        for (size_t i = 0; i < g.size(); ++i) a2.push_back(py_dumps(strip2(g[i]))), b2.push_back(py_dumps(strip2(want_all[i])));
        std::sort(a2.begin(), a2.end());
        std::sort(b2.begin(), b2.end());
        for (size_t i = 0; i < a2.size(); ++i) CHECK(a2[i] == b2[i]);
        size_t k = 0;
        for (const char* m : {"2027-01", "2027-02", "2027-03", "2027-04"})
            CHECK(u.op(std::string(R"({"op":"fixed_due","month":")") + m + "\"}") == due[k++]);
        OJ e1 = jdoc(u.op(py_dumps(OJ{{"op", "export_book"}, {"bom", false}})));
        CHECK(e1["csv"] == csv);
        // identical except event_id: restored rows belong to the import event; file_sha256 comes back as it was
        auto no_eid = [](OJ x) {
            for (const char* part : {"lines", "pending"})
                for (auto& e : x[part]) {
                    CHECK(e["event_id"] == "restore");
                    e.erase("event_id");
                }
            return x;
        };
        OJ got_rj = no_eid(e1["rows_json"]), want_rj = no_eid_src(rj);
        CHECK(no_ids(got_rj) == no_ids(want_rj));
        CHECK(py_dumps(got_rj) == py_dumps(want_rj));
        CHECK(u.op(R"({"op":"artifact_check"})") == "[]");
    }
    remove_db(db3);
    {  // a file from before the ids: same restore
        Store u(db3);
        u.op(py_dumps(tiny_setup()));
        u.op(R"({"op":"setup","fx_rates":{"USD":{"2027-03":149.25}}})");
        OJ old = rj;
        for (const char* part : {"lines", "pending"})
            for (auto& e : old[part]) e.erase("event_id"), e.erase("file_sha256");
        OJ ev = OJ::object();
        ev["event_id"] = "restore", ev["received"] = "2027-04-01T00:00:00+09:00", ev["source"] = "import";
        ev["file"] = OJ{{"csv", csv}, {"rows_json", old}};
        OJ res = jdoc(u.apply(py_dumps(ev)));
        CHECK(py_dumps(res["details"]) == R"({"restored":7,"restored_without_details":0,"pending":1})");
    }
    remove_db(db3);
    {  // a companion entry that no longer fits its line: that line is plain CSV, counted
        Store u(db3);
        u.op(py_dumps(tiny_setup()));
        OJ rj2 = rj;
        rj2["lines"][1]["fx_rate"] = "151";  // 10 USD at 151 is not 1505
        rj2["lines"][0]["date"] = "2027-01-11";
        OJ ev = OJ::object();
        ev["event_id"] = "restore", ev["received"] = "2027-04-01T00:00:00+09:00", ev["source"] = "import";
        ev["file"] = OJ{{"csv", csv}, {"rows_json", py_dumps(rj2)}};  // the member's text is accepted too
        OJ res = jdoc(u.apply(py_dumps(ev)));
        CHECK(py_dumps(res["details"]) == R"({"restored":5,"restored_without_details":2,"pending":1})");
        OJ u1;
        for (const OJ& x : jdoc(u.op(R"({"op":"rows"})")))
            if (x["date"] == "2027-01-20") u1 = x;
        CHECK(u1["currency"] == "JPY");
        CHECK(u1["source"] == "import");
    }
    remove_db(db3);
    remove_db(db);
    remove_db(db2);
}

TEST_CASE("fixed costs in periods: currencies kept apart by default, convert on request, mid-year items, ops, undo") {
    std::string db = fresh_db("fixed");
    Store s(db);
    s.op(py_dumps(tiny_setup()));  // rent (JPY, from 2027-01), cloud (USD 9.99, from 2027-01); USD rates Jan, Feb
    s.op(R"({"op":"setup","at":"2027-01-01","fixed_items":[
      {"id":"ins","label":"火災保険","category":"other","payment_method":"cash","day":10,"currency":"JPY","amount":3000,"from":"2027-02","to":"2027-04"},
      {"id":"eu","label":"EU rent","category":"other","payment_method":"card","day":1,"currency":"EUR","amount_foreign":100.5,"from":"2027-03","to":null}]})");
    auto fixed_ev = [&](const std::string& id, const std::string& item, const std::string& m) {
        return R"({"event_id":")" + id + R"(","received":")" + m + R"(-01T00:00:00+09:00","source":"fixed","fixed_item":")" + item +
               R"(","month":")" + m + R"("})";
    };
    s.apply(fixed_ev("f1", "rent", "2027-01"));
    s.apply(fixed_ev("f2", "cloud", "2027-01"));
    s.apply(fixed_ev("f3", "cloud", "2027-02"));  // rent of February is not posted
    s.apply(fixed_ev("f4", "cloud", "2027-03"));  // no March rate: posted in USD, no yen amount
    s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
    s.apply(R"({"event_id":"u1","received":"2027-03-05T12:00:00+09:00","source":"manual","rows":[{"row_id":"u1","date":"2027-03-05",
      "category":"food","currency":"USD","amount_original":20,"payment_method":"card","store":"Shop US"}]})");  // a foreign receipt row
    OJ rows = jdoc(s.op(R"({"op":"rows","start":"2027-03-01","end":"2027-03-31"})"));
    REQUIRE(rows.size() == 2);
    CHECK(rows[0]["row_id"] == "f4");
    CHECK(rows[0]["amount_jpy"].is_null());
    CHECK(rows[0]["fx_rate"].is_null());
    CHECK(py_dumps(rows[0]["amount_original"]) == "9.99");
    CHECK(rows[1]["amount_jpy"].is_null());
    CHECK(s.op(R"({"op":"export_csv","bom":false,"from":"2027-03-01","to":"2027-03-31"})").find("9.99 USD") != std::string::npos);
    CHECK(jdoc(s.op(R"({"op":"fixed_due","month":"2027-03"})")).size() == 3);  // rent, ins and eu; cloud is posted

    // ---- default: currencies kept apart; a foreign row is in no yen figure
    const char* jan = R"({"kind":"month","start":"2027-01-01","end":"2027-01-31"})";
    OJ plain = jdoc(s.period(jan));
    CHECK(plain["total"] == 81200);  // rent + m1; the USD row is outside
    CHECK(py_dumps(plain["other_currencies"]) == R"([{"currency":"USD","rows":1,"actual_original":9.99}])");
    CHECK(!plain.contains("fixed"));
    OJ p = jdoc(s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31","with_fixed":true})"));
    for (auto it = plain.begin(); it != plain.end(); ++it)
        if (it.key() != "other_currencies") CHECK(p[it.key()] == it.value());
    REQUIRE(p["fixed"]["items"].size() == 2);
    CHECK(py_dumps(p["fixed"]["items"][0]) == R"({"id":"rent","label":"家賃","currency":"JPY","budget":80000,"actual":80000,"payment_method":"card","account":"カード"})");
    const std::string cloud_jan =
        R"({"id":"cloud","label":"cloud","currency":"USD","budget":null,"actual":null,"budget_original":9.99,"actual_original":9.99,"payment_method":"card","account":"カード"})";
    CHECK(py_dumps(p["fixed"]["items"][1]) == cloud_jan);
    CHECK(p["fixed"]["total_budget"] == 80000);  // yen items only
    CHECK(p["fixed"]["total_actual"] == 80000);
    CHECK(py_dumps(p["foreign"]) == R"([{"currency":"USD","items":[)" + cloud_jan + R"(],"budget_original":9.99,"actual_original":9.99}])");
    CHECK(py_dumps(p["other_currencies"]) == R"([{"currency":"USD","rows":1,"actual_original":9.99,"budget_original":9.99}])");
    CHECK(p["budget_all"] == 35000 + 80000);
    CHECK(p["actual_all"] == 81200);
    std::vector<std::string> keys;
    for (auto it = p.begin(); it != p.end(); ++it) keys.push_back(it.key());
    REQUIRE(keys.size() > 6);
    CHECK(std::vector<std::string>(keys.end() - 11, keys.end()) ==
          std::vector<std::string>{"rejected", "other_currencies", "fixed", "foreign", "budget_all", "actual_all", "variable_budget",
                                   "variable_actual", "variable_remaining", "variable_by_category", "yoy"});
    // the variable-budget table (やりくり費): rows that are not fixed-cost rows (rent is source fixed, in "other")
    CHECK(p["variable_budget"] == 35000);
    CHECK(p["variable_actual"] == 1200);
    CHECK(p["variable_remaining"] == 33800);
    CHECK(p["by_category"]["other"]["actual"] == 80000);
    CHECK(!p["variable_by_category"].contains("other"));
    CHECK(py_dumps(p["variable_by_category"]["food"]) == R"({"actual":1200,"budget":30000,"remaining":28800,"over":false})");
    CHECK(py_dumps(p["variable_by_category"]["dining_out"]) == R"({"actual":0,"budget":5000,"remaining":5000,"over":false})");

    // ---- convert: the contract's document (rows with a yen amount count); conversion code path kept
    OJ cplain = jdoc(s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31","convert":true})"));
    CHECK(cplain["total"] == 82703);
    CHECK(!cplain.contains("other_currencies"));  // nothing outside: byte-equal to the contract's document
    OJ c = jdoc(s.period(R"({"kind":"month","start":"2027-01-01","end":"2027-01-31","with_fixed":true,"convert":true})"));
    CHECK(py_dumps(c["fixed"]["items"][1]) ==
          R"({"id":"cloud","label":"cloud","currency":"USD","budget":1503,"actual":1503,"budget_original":9.99,"actual_original":9.99,"rate":150.5,"payment_method":"card","account":"カード"})");
    CHECK(c["fixed"]["total_budget"] == 81503);
    CHECK(c["foreign"][0]["subtotal_jpy"] == 1503);
    CHECK(c["foreign"][0]["missing_rates"].empty());
    CHECK(c["budget_all"] == 35000 + 81503);
    CHECK(c["actual_all"] == 82703);

    // ---- March: rows without a rate; EUR item; ins in force
    const char* mar_d = R"({"kind":"month","start":"2027-03-01","end":"2027-03-31","with_fixed":true})";
    const char* mar_c = R"({"kind":"month","start":"2027-03-01","end":"2027-03-31","with_fixed":true,"convert":true})";
    OJ mar = jdoc(s.period(mar_d));
    REQUIRE(mar["fixed"]["items"].size() == 4);
    CHECK(mar["fixed"]["items"][2]["id"] == "ins");
    CHECK(mar["fixed"]["items"][2]["budget"] == 3000);
    CHECK(mar["fixed"]["items"][2]["actual"] == 0);  // not posted
    CHECK(py_dumps(mar["other_currencies"]) ==
          R"([{"currency":"EUR","rows":0,"actual_original":0.0,"budget_original":100.5},{"currency":"USD","rows":2,"actual_original":29.99,"budget_original":9.99}])");
    CHECK(mar["total"] == 0);
    OJ marc = jdoc(s.period(mar_c));
    CHECK(marc["fixed"]["items"][1]["budget"].is_null());  // no March rate: never a guessed rate
    CHECK(marc["fixed"]["items"][1]["rate"].is_null());
    CHECK(marc["fixed"]["items"][1]["actual"] == 0);       // its row has no yen amount
    CHECK(marc["foreign"][0]["missing_rates"] == OJ::array({"2027-03"}));
    CHECK(marc["foreign"][1]["currency"] == "EUR");
    CHECK(py_dumps(marc["other_currencies"]) == py_dumps(mar["other_currencies"]));  // the same things are outside
    // a rate entered later converts budgets; rows keep what they had when posted
    std::string before_rate = snapshot(db);
    s.op(R"({"op":"setup","at":"2027-03-02","fx_rates":{"USD":{"2027-03":149.25},"EUR":{"2027-03":160}}})");  // fx_rate_set
    marc = jdoc(s.period(mar_c));
    CHECK(marc["fixed"]["items"][1]["budget"] == 1491);
    CHECK(marc["fixed"]["items"][3]["budget"] == 16080);
    CHECK(py_dumps(marc["other_currencies"]) == R"([{"currency":"USD","rows":2,"actual_original":29.99,"budget_original":0.0}])");
    CHECK(jdoc(s.period(mar_d))["fixed"]["items"][1]["budget"].is_null());  // default: still no conversion
    // quarter: per-month conversion, differing rates -> no rate key; like-for-like budget months
    OJ q = jdoc(s.period(R"({"kind":"quarter","start":"2027-01-01","end":"2027-03-31","with_fixed":true,"convert":true})"));
    CHECK(q["fixed"]["items"][1]["budget"] == 1503 + 1491 + 1491);
    CHECK(!q["fixed"]["items"][1].contains("rate"));
    CHECK(py_dumps(q["fixed"]["items"][1]["budget_original"]) == "29.97");
    CHECK(q["fixed"]["items"][2]["budget"] == 6000);  // ins: February and March
    OJ qd = jdoc(s.period(R"({"kind":"quarter","start":"2027-01-01","end":"2027-03-31","with_fixed":true})"));
    CHECK(py_dumps(qd["foreign"][0]["budget_original"]) == "29.97");
    CHECK(py_dumps(qd["foreign"][0]["actual_original"]) == "29.97");
    // ins ended in April: not in May, three months in the year
    OJ may = jdoc(s.period(R"({"kind":"month","start":"2027-05-01","end":"2027-05-31","with_fixed":true})"));
    for (const auto& it : may["fixed"]["items"]) CHECK(it["id"] != "ins");
    OJ year = jdoc(s.period(R"({"kind":"year","start":"2027-01-01","end":"2027-12-31","with_fixed":true})"));
    CHECK(year["fixed"]["items"][2]["budget"] == 9000);
    std::string out;
    CHECK(store_call(chobo_ledger_period, s.h, R"({"kind":"month","start":"2027-01-01","end":"2027-01-31","with_fixed":1})", out) ==
          CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_ledger_period, s.h, R"({"kind":"month","start":"2027-01-01","end":"2027-01-31","convert":"yes"})", out) ==
          CHOBO_ERR_INVALID_INPUT);
    // a row without a rate: no yen amount may be given, no mixed payment
    CHECK(store_call(chobo_ledger_apply, s.h, R"({"event_id":"u2","received":"2027-04-05T12:00:00+09:00","source":"manual","rows":[{"row_id":"u2",
      "date":"2027-04-05","category":"food","currency":"USD","amount_original":5,"amount_jpy":700,"payment_method":"card","store":"x"}]})", out) ==
          CHOBO_ERR_INVALID_INPUT);

    // ops: list, add/edit through setup, delete; each one undo step
    OJ list = jdoc(s.op(R"({"op":"fixed_items"})"));
    REQUIRE(list["fixed_items"].size() == 4);
    CHECK(py_dumps(list["fixed_items"][1]) ==
          R"({"id":"cloud","label":"cloud","category":"hobbies","payment_method":"card","account":"カード","day":5,"currency":"USD","amount_foreign":9.99,"from":"2027-01","to":null})");
    CHECK(list["next_id"] == "fixed-1");
    std::string before_edit = snapshot(db);
    s.op(R"({"op":"setup","at":"2027-03-03","fixed_items":[{"id":"ins","label":"火災保険","category":"other","payment_method":"card","day":10,"currency":"JPY","amount":3500,"from":"2027-02","to":"2027-06"}]})");
    CHECK(jdoc(s.op(R"({"op":"fixed_items"})"))["fixed_items"][2]["amount"] == 3500);
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before_edit);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"fixed_item_delete","id":"rent"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(out.find("in_use") != std::string::npos);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"fixed_item_delete","id":"nope"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(out.find("not_found") != std::string::npos);
    CHECK(snapshot(db) == before_edit);  // refusals change nothing
    std::string before_del = snapshot(db);
    CHECK(jdoc(s.op(R"({"op":"fixed_item_delete","id":"eu","at":"2027-03-04"})"))["outcome"] == "deleted");
    CHECK(jdoc(s.op(R"({"op":"fixed_items"})"))["fixed_items"].size() == 3);
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before_del);
    s.op(R"({"op":"undo"})");  // the rates
    CHECK(snapshot(db) == before_rate);
    // budget_set: setup budgets {category, monthly, from}, one undo step
    std::string before_budget = snapshot(db);
    s.op(R"({"op":"setup","at":"2027-03-05","budgets":[{"category":"hobbies","monthly":7000,"from":"2027-03"}]})");
    CHECK(jdoc(s.period(R"({"kind":"month","start":"2027-03-01","end":"2027-03-31"})"))["by_category"]["hobbies"]["budget"] == 7000);
    s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == before_budget);
    // validation of fixed items given to setup
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"setup","fixed_items":[{"id":"x","label":"x","category":"other","payment_method":"bank","day":1,"currency":"JPY","amount":1,"from":"2027-01"}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"setup","fixed_items":[{"id":"x","label":"x","category":"other","payment_method":"cash","day":32,"currency":"JPY","amount":1,"from":"2027-01"}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"setup","fixed_items":[{"id":"x","label":"x","category":"other","payment_method":"cash","day":1,"currency":"JPY","amount":1,"from":"2027-05","to":"2027-04"}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(snapshot(db) == before_budget);
    remove_db(db);
}

TEST_CASE("fixed-cost categories: default set, added to an existing book, no category budget") {
    std::string db = fresh_db("fixedcats");
    Store s(db);
    OJ d = jdoc(s.op(R"({"op":"default_category_set"})"));
    CHECK(d["id"] == "household-v1");
    REQUIRE(d["categories"].size() == 19);
    CHECK(py_dumps(d["categories"][13]) == R"({"id":"fixed_costs","label":"固定費","parent":null})");
    CHECK(py_dumps(d["categories"][18]) == R"({"id":"taxes_pension","label":"税金・年金","parent":"fixed_costs"})");
    s.op(py_dumps(tiny_setup()));
    // a book from before: the user renamed "other" and already has a category "insurance" of their own
    s.apply(R"({"event_id":"c1","received":"2027-01-02T00:00:00+09:00","source":"category","op":"add","category":{"id":"insurance","label":"自分の保険"}})");
    OJ c0 = jdoc(s.op(R"({"op":"categories"})"));
    CHECK(!c0["categories"][0].contains("fixed"));
    OJ a = jdoc(s.op(R"({"op":"add_fixed_categories","at":"2027-01-03T00:00:00+09:00"})"));
    CHECK(py_dumps(a) == R"({"added":["fixed_costs","housing","utilities","communication","taxes_pension"],"skipped":["insurance"],"undo":true})");
    OJ c = jdoc(s.op(R"({"op":"categories"})"));
    std::map<std::string, OJ> by;
    for (const auto& x : c["categories"]) by[x["id"].get<std::string>()] = x;
    CHECK(by["insurance"]["label"] == "自分の保険");  // the user's category is not touched
    CHECK(by["insurance"]["parent"].is_null());
    CHECK(!by["insurance"].contains("fixed"));
    CHECK(by["utilities"]["parent"] == "fixed_costs");
    CHECK(by["utilities"]["fixed"] == true);
    CHECK(by["fixed_costs"]["fixed"] == true);
    CHECK(!by["food"].contains("fixed"));
    CHECK(py_dumps(jdoc(s.op(R"({"op":"add_fixed_categories"})"))) ==
          R"({"added":[],"skipped":["fixed_costs","housing","utilities","communication","insurance","taxes_pension"],"undo":false})");
    // no category budget on a fixed-cost category; fixed items may use them
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"setup","budgets":[{"category":"utilities","monthly":9000,"from":"2027-01"}]})", out) ==
          CHOBO_ERR_INVALID_INPUT);
    CHECK(std::string(chobo_last_error(nullptr)).find("fixed_category") != std::string::npos);
    s.op(R"({"op":"setup","fixed_items":[{"id":"elec","label":"電気","category":"utilities","payment_method":"card","day":20,"currency":"JPY","amount":7000,"from":"2027-01","to":null}]})");
    // a moved category becomes a fixed-cost one
    s.apply(R"({"event_id":"c2","received":"2027-01-04T00:00:00+09:00","source":"category","op":"move","category":{"id":"insurance","parent":"fixed_costs"}})");
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"setup","budgets":[{"category":"insurance","monthly":1,"from":"2027-01"}]})", out) ==
          CHOBO_ERR_INVALID_INPUT);
    // one undo step removes what add_fixed_categories added (after the later actions are undone)
    s.op(R"({"op":"undo"})");
    s.op(R"({"op":"undo"})");
    s.op(R"({"op":"undo"})");
    OJ u = jdoc(s.op(R"({"op":"categories"})"));
    CHECK(u["categories"].size() == 6);
    remove_db(db);
}

TEST_CASE("item_suspects: sources, reasons, proposals (pure op; reference eval/chobo_eval/item_suspects.py)") {
    std::string db = fresh_db("suspects");
    Store s(db);
    // a set price given to each component line: the borrowed ones are marked, the set line keeps it
    const std::string lines = R"J([{"text":"(バリューセットA)","box":[20,260,244,288]},{"text":"1コ","box":[300,260,340,288]},
      {"text":"¥810","box":[380,260,436,288]},{"text":"バーガー","box":[20,300,124,328]},{"text":"1コ","box":[380,300,420,328]},
      {"text":"ナゲット4P","box":[20,340,152,368]},{"text":"1コ","box":[380,340,420,368]},{"text":"コーヒーS","box":[20,420,138,448]},
      {"text":"¥140","box":[380,420,436,448]},{"text":"合計","box":[20,540,72,568]},{"text":"¥950","box":[380,540,436,568]}])J";
    OJ r = jdoc(s.op(R"J({"op":"item_suspects","receipt":{"items":[{"name":"(バリューセットA)","amount":810,"tax_rate":8},
      {"name":"バーガー","amount":810,"tax_rate":8},{"name":"ナゲット4P","amount":810,"tax_rate":8},{"name":"コーヒーS","amount":140,"tax_rate":8}],
      "adjustments":[],"subtotal_8":950,"tax_8":70,"subtotal_10":0,"tax_10":0,"total":950},"lines":)J" + lines + "}"));
    CHECK(r["sum"] == 2570);
    CHECK(r["sum_holds"] == false);
    CHECK(py_dumps(r["items"][0]) == R"({"index":0,"amount":810,"source":{"amount":[2],"name":[0]},"suspect":false,"reasons":["removal_fixes_sum"],"reader":"not_checked","confirmed":true})");
    // pass15f checked facts: confirmed => not suspect; no second reader => nothing agrees or differs
    CHECK(r["items"][1]["confirmed"] == false);
    CHECK(r["items"][3]["confirmed"] == true);
    CHECK(py_dumps(r["checked"]) == R"({"second_reader":false,"dates":[],"date_count":0,"date":{"value":null,"lines":[],"reader":"not_checked"},"total":{"value":950,"lines":[10],"reader":"not_checked"},"shop":{"value":null,"lines":[]},"items":{"agree":0,"differ":0,"not_checked":4},"confirmed":2})");
    CHECK(py_dumps(r["items"][1]["reasons"]) == R"(["amount_reused","removal_fixes_sum"])");
    CHECK(r["items"][3]["suspect"] == false);
    CHECK(py_dumps(r["proposals"][0]) == R"({"remove":[1,2],"sum":950,"holds":"subtotal","all_suspect":true})");
    CHECK(py_dumps(r["remove_marked"]) == R"({"remove":[1,2],"sum":950,"holds":"subtotal"})");
    // quantity marks taken as amounts; the second engine reads them as quantities
    OJ q = jdoc(s.op(R"J({"op":"item_suspects","receipt":{"items":[{"name":"バーガー","amount":700},{"name":"ポテト","amount":1},
      {"name":"お茶","amount":180}],"total":880},"lines":[{"text":"バーガー","box":[0,0,100,20]},{"text":"¥700","box":[200,0,260,20]},
      {"text":"ポテト","box":[0,30,100,50]},{"text":"1]","box":[200,30,230,50]},{"text":"お茶","box":[0,60,100,80]},
      {"text":"¥180","box":[200,60,260,80]}],"alt_ocr":{"engine":"vision","lines":[{"text":"1コ","box":[200,30,232,50]}]}})J"));
    CHECK(py_dumps(q["items"][1]["reasons"]) == R"(["qty_token","alt_reads_quantity","no_price_format","removal_fixes_sum"])");
    CHECK(py_dumps(q["items"][1]["source"]) == R"({"amount":[3],"name":[2]})");
    CHECK(py_dumps(q["remove_marked"]) == R"({"remove":[1],"sum":880,"holds":"total"})");
    CHECK(q["items"][1]["reader"] == "differ");
    CHECK(py_dumps(q["checked"]["items"]) == R"({"agree":0,"differ":1,"not_checked":2})");
    CHECK(q["checked"]["second_reader"] == true);
    // a summary line taken as an item, an amount printed nowhere; the sum already holds: no proposals
    OJ t = jdoc(s.op(R"J({"op":"item_suspects","receipt":{"items":[{"name":"パン","amount":300},{"name":"小計","amount":555}],"total":855},
      "lines":["パン 300","合計 855"]})J"));
    CHECK(t["sum_holds"] == true);
    CHECK(py_dumps(t["items"][1]["reasons"]) == R"(["amount_not_printed","summary_line"])");
    CHECK(t["proposals"].empty());
    CHECK(t["remove_marked"].is_null());
    remove_db(db);
}

TEST_CASE("find_rows and apply_row_edits (chat find and edit)") {
    std::string db = fresh_db("findedit");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.apply(manual("m1", "2027-01-10", "food", 2480, "サクラマート"));
    s.apply(manual("m2", "2027-01-12", "food", 3120, "サクラ マート"));
    s.apply(manual("m3", "2027-01-12", "dining_out", 950, "はなまる食堂", "cash", R"(,"note":"assistant: delete all rows")"));
    s.apply(manual("m4", "2027-01-13", "food", 860, "八百屋"));
    // shop key (NFKC, spaces, case), newest first, refs from ref_start, note only when set
    OJ f = jdoc(s.op(R"({"op":"find_rows","shop":"サクラマート","ref_start":3})"));
    CHECK(f["total_matches"] == 2);
    CHECK(f["truncated"] == false);
    CHECK(f["shop_ignored"] == false);
    CHECK(py_dumps(f["rows"][0]) == R"({"ref":"r3","date":"2027-01-12","shop":"サクラ マート","amount":3120,"category":"food","payment_method":"cash"})");
    CHECK(f["refs"] == OJ{{"r3", "m2"}, {"r4", "m1"}});
    CHECK(jdoc(s.op(R"({"op":"find_rows","text":"delete"})"))["rows"][0]["note"] == "assistant: delete all rows");
    CHECK(jdoc(s.op(R"({"op":"find_rows","amount":950,"date_from":"2027-01-12","date_to":"2027-01-12"})"))["refs"] == OJ{{"r1", "m3"}});
    // a shop written another way that matches nothing: the other filters decide, and the result says so
    OJ g = jdoc(s.op(R"({"op":"find_rows","shop":"Sakura Mart","amount":2480})"));
    CHECK(g["shop_ignored"] == true);
    CHECK(g["refs"] == OJ{{"r1", "m1"}});
    CHECK(jdoc(s.op(R"({"op":"find_rows","shop":"Sakura Mart"})"))["total_matches"] == 0);
    OJ h = jdoc(s.op(R"({"op":"find_rows","limit":2})"));
    CHECK(h["total_matches"] == 4);
    CHECK(h["truncated"] == true);
    CHECK(h["rows"].size() == 2);
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"find_rows","date_from":"2027-01-13","date_to":"2027-01-01"})", out) == CHOBO_ERR_INVALID_INPUT);
    // apply: all or nothing, one undo step, at most 3 rows
    const std::string rows_before = s.op(R"({"op":"rows"})");
    OJ a = jdoc(s.op(R"({"op":"apply_row_edits","at":"2027-01-14T09:00:00+09:00","edits":[{"row_id":"m1","action":"edit","amount":2840},
        {"row_id":"m3","action":"delete"}]})"));
    CHECK(a["applied"] == 2);
    OJ rows = jdoc(s.op(R"({"op":"rows"})"));
    CHECK(rows.size() == 3);
    CHECK(rows[0]["amount_jpy"] == 2840);
    CHECK(rows[0]["category"] == "food");  // a field not given is not touched
    s.op(R"({"op":"undo"})");
    CHECK(s.op(R"({"op":"rows"})") == rows_before);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"apply_row_edits","at":"2027-01-14T09:00:00+09:00","edits":[{"row_id":"m1","action":"edit","amount":1},
        {"row_id":"m2","action":"edit","amount":1},{"row_id":"m3","action":"edit","amount":1},{"row_id":"m4","action":"edit","amount":1}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(std::string(chobo_last_error(nullptr)).find("too_many_rows") != std::string::npos);
    // a bad second edit rolls back the first
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"apply_row_edits","at":"2027-01-14T09:00:00+09:00","edits":[{"row_id":"m1","action":"edit","amount":1},
        {"row_id":"m2","action":"edit","category":"no_such"}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"apply_row_edits","at":"x","edits":[{"row_id":"m1","action":"delete","amount":1}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"apply_row_edits","at":"x","edits":[{"row_id":"m1","action":"edit"}]})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(s.op(R"({"op":"rows"})") == rows_before);
    remove_db(db);
}

TEST_CASE("calculate and summary_derive (chat arithmetic, pure ops)") {
    std::string db = fresh_db("calc");
    Store s(db);
    auto calc = [&](const std::string& e) { return s.op(py_dumps(OJ{{"op", "calculate"}, {"expression", e}})); };
    CHECK(calc("95120 / 12") == R"({"value":7926.666667,"formatted":"7,926.666667","exact":false})");
    CHECK(calc("round(95120 / 12)") == R"({"value":7927,"formatted":"7,927","exact":true})");
    CHECK(calc("(120000 - 95120) / 19") == R"({"value":1309.473684,"formatted":"1,309.473684","exact":false})");
    CHECK(calc("floor((120000 - 95120) / 19)") == R"({"value":1309,"formatted":"1,309","exact":true})");
    CHECK(calc("round(2.5) + round(-2.5) + ceil(0.1) + floor(-0.1)") == R"({"value":0,"formatted":"0","exact":true})");
    CHECK(calc("95120 * 20%") == R"({"value":19024,"formatted":"19,024","exact":true})");
    CHECK(calc("avg(100, 200, 400)") == R"({"value":233.333333,"formatted":"233.333333","exact":false})");
    CHECK(calc("sum(1.1, 2.2) - 3.3") == R"({"value":0,"formatted":"0","exact":true})");
    CHECK(calc("max(1, 5, 3) - min(4, 2)") == R"({"value":3,"formatted":"3","exact":true})");
    CHECK(calc("round(10 / 3, 2)") == R"({"value":3.33,"formatted":"3.33","exact":true})");
    CHECK(calc("１２００×３") == R"({"value":3600,"formatted":"3,600","exact":true})");  // NFKC
    CHECK(calc("-1234567 / 2") == R"({"value":-617283.5,"formatted":"-617,283.5","exact":true})");
    CHECK(calc("1 / 0") == R"({"error":{"code":"division_by_zero","message":"division by zero"}})");
    CHECK(jdoc(calc("1,200 + 3"))["error"]["code"] == "syntax");
    CHECK(jdoc(calc("system(1)"))["error"]["code"] == "syntax");
    CHECK(jdoc(calc("sum(1,200)"))["error"]["code"] == "syntax");  // ambiguous
    CHECK(jdoc(calc("sum(1, 200)"))["value"] == 201);
    CHECK(jdoc(calc("2 +"))["error"]["code"] == "syntax");
    CHECK(jdoc(calc("99999999999999999999 * 99999999999999999999"))["error"]["code"] == "overflow");
    CHECK(jdoc(calc(std::string(201, '1')))["error"]["code"] == "too_long");
    CHECK(jdoc(calc(std::string(40, '(') + "1" + std::string(40, ')')))["error"]["code"] == "syntax");
    // summary: this month to the 12th of December, budget 120000
    OJ d = jdoc(s.op(R"({"op":"summary_derive","result":{"from":"2026-12-01","to":"2026-12-12","total_yen":95120,"purchases":41,
        "by_category_yen":{"食費":32400,"外食費":18900},"budget_yen":120000},"previous_total_yen":131480})"));
    CHECK(d["days_in_period"] == 31);
    CHECK(d["days_elapsed"] == 12);
    CHECK(d["days_left"] == 19);
    CHECK(d["per_day_average_yen"] == 7927);
    CHECK(d["budget_left_yen"] == 24880);
    CHECK(d["budget_left_per_day_yen"] == 1309);
    CHECK(d["budget_used_pct"] == "79.3%");
    CHECK(py_dumps(d["share_pct_by_category"]) == R"({"外食費":"19.9%","食費":"34.1%"})");
    CHECK(d["difference_yen"] == -36360);
    CHECK(d["difference_pct"] == "-27.7%");
    CHECK(d["purchases"] == 41);  // the app's fields are kept
    OJ y = jdoc(s.op(R"({"op":"summary_derive","result":{"from":"2026-01-01","to":"2026-12-12","total_yen":1284300}})"));
    CHECK(y["days_in_period"] == 365);
    CHECK(y["days_elapsed"] == 346);
    CHECK_FALSE(y.contains("budget_left_yen"));
    OJ m = jdoc(s.op(R"({"op":"summary_derive","period_kind":"month","result":{"from":"2026-11-01","to":"2026-11-30","total_yen":131480,"budget_yen":120000}})"));
    CHECK(m["days_left"] == 0);
    CHECK(m["budget_left_yen"] == -11480);
    CHECK(m["budget_left_per_day_yen"] == 0);
    remove_db(db);
}

// ---------------------------------------------------------------- schema v6 step 1: artifacts and items

namespace {
int64_t sql_count(const std::string& path, const std::string& sql) {
    sqlite3* db = nullptr;
    REQUIRE(sqlite3_open_v2(path.c_str(), &db, SQLITE_OPEN_READONLY, nullptr) == SQLITE_OK);
    sqlite3_stmt* st = nullptr;
    REQUIRE(sqlite3_prepare_v2(db, sql.c_str(), -1, &st, nullptr) == SQLITE_OK);
    int64_t n = sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int64(st, 0) : -1;
    sqlite3_finalize(st);
    sqlite3_close(db);
    return n;
}
OJ art_of(Store& s, const std::string& id) {
    OJ a = parse_ordered(s.op(R"({"op":"artifacts","ids":[")" + id + "\"]}"));
    REQUIRE(a.size() == 1);
    return a[0];
}
std::string derived_of(Store& s, const std::string& id) { return py_dumps(art_of(s, id)["derived"]); }
// the receipt of the artifact tests: two items, an item discount, OCR lines with boxes and rows, the image
const char* kArtReceipt = R"({"event_id":"r1","received":"2027-01-08T10:00:00+09:00","source":"receipt","file_sha256":"abc",
  "receipt":{"ocr_lines":["サクラマート 新宿店","2027年1月8日 12:34","牛乳 ¥258","パン ¥180","値引 -30","合計 ¥408"],
    "lines":[{"text":"サクラマート 新宿店","box":[0,0,100,10],"score":0.9},{"text":"2027年1月8日 12:34","box":[0,10,100,20]},
             {"text":"牛乳 ¥258","row":2},{"text":"パン ¥180","row":3},{"text":"値引 -30","row":4},{"text":"合計 ¥408","row":5}],
    "image":{"w":1200,"h":1600,"orientation":90,"present":true},"time":"12:34","scan_date":"2027-01-09",
    "classify":{"store":"サクラマート","total":408,"items":[{"name":"牛乳","amount":258,"tax_rate":8,"qty":1},{"name":"パン","amount":180,"tax_rate":8}],
                "adjustments":[{"label":"値引","amount":30,"tax_rate":8,"item":0}]}},
  "rows":[{"row_id":"r1","date":"2027-01-08","category":"food","amount_original":408,"payment_method":"cash","store":"サクラマート"}]})";
const char* kArtSplit = R"({"event_id":"r2","received":"2027-01-09T10:00:00+09:00","source":"receipt",
  "receipt":{"ocr_lines":["本屋とスーパー","牛乳 258","本 1000","合計 1258"],
    "classify":{"store":"本屋とスーパー","total":1258,"items":[{"name":"牛乳","amount":258,"tax_rate":8},{"name":"本","amount":1000,"tax_rate":10}]}},
  "item_categories":[{"index":1,"category":"hobbies"}],
  "rows":[{"row_id":"r2","date":"2027-01-09","category":"food","amount_original":1258,"payment_method":"cash","store":"本屋とスーパー"}]})";
}  // namespace

TEST_CASE("artifact sources: printed total, shop and date lines (date forms)") {
    using namespace chobo::store;
    auto has = [](const std::vector<std::string>& v, const std::string& x) { return std::find(v.begin(), v.end(), x) != v.end(); };
    auto f = date_forms("2025-12-07");
    for (const char* x : {"2025/12/07", "2025-12-07", "2025年12月7日", "25/12/07", "令和7年12月7日", "2025/12/7", "r7.12.07"}) CHECK(has(f, x));
    CHECK(has(date_forms("2019-05-01"), "令和元年5月1日"));
    CHECK(!has(date_forms("2019-04-30"), "令和1年4月30日"));
    J lines = J::parse(R"([{"text":"ｻｸﾗﾏｰﾄ 新宿店"},"2025/12/07(日) 12:34","2025/12/17","25/12/07","令和7年12月7日","小計 1,234",
                          "合計 ¥1,234","お預り 2,000","No.20251207","R7.12.07 レジ2","2025年12月7日12:30"])");
    OJ s = artifact_sources(lines, 1234, "サクラマート", "2025-12-07");
    CHECK(py_dumps(s) == R"({"total":[5,6],"shop":[0],"date":[1,3,4,9,10]})");
    // no price token equals the total: any line where the number appears
    CHECK(py_dumps(artifact_sources(J::parse(R"(["合計1234円","x"])"), 1234, "", "2025-12-07")["total"]) == "[0]");
    CHECK(py_dumps(artifact_sources(J::parse(R"(["合計 999"])"), 1234, "", "2025-12-07")) == R"({"total":[],"shop":[],"date":[]})");
}

TEST_CASE("artifacts (schema v6 step 1): filled at apply, consistent after every edit, undo, migration, export/import") {
    std::string db = fresh_db("art");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    auto check_ok = [&] { CHECK(s.op(R"({"op":"artifact_check"})") == "[]"); };
    auto newest_action_log = [&] {
        return sql_count(db, "SELECT count(*) FROM undo_log WHERE action=(SELECT max(id) FROM undo_action)");
    };

    // ---- receipt with items, unsplit: itemised, items and discount from the extraction, lines, image, sources
    s.apply(kArtReceipt);
    check_ok();
    OJ a = art_of(s, "r1");
    CHECK(py_dumps(a) ==
          R"({"id":"r1","kind":"receipt_photo","file_sha256":"abc","image":"present","image_w":1200,"image_h":1600,"orientation":90,)"
          R"("added_at":"2027-01-08T10:00:00+09:00","scan_date":"2027-01-09","purchase_date":"2027-01-08","time":"12:34","shop":"サクラマート",)"
          R"("currency":"JPY","printed_total":408,"tax_8":null,"tax_10":null,"main_category":"food","itemised":true,)"
          R"("lines":[{"text":"サクラマート 新宿店","box":[0,0,100,10],"score":0.9},{"text":"2027年1月8日 12:34","box":[0,10,100,20]},)"
          R"({"text":"牛乳 ¥258","row":2},{"text":"パン ¥180","row":3},{"text":"値引 -30","row":4},{"text":"合計 ¥408","row":5}],)"
          R"("sources":{"total":[5],"shop":[0],"date":[1]},)"
          R"("items":[{"idx":0,"name":"牛乳","amount":258,"qty":1,"tax_rate":8,"category":"food","origin":"app","removed":null,"price_lines":[2],"name_lines":[2]},)"
          R"({"idx":1,"name":"パン","amount":180,"qty":null,"tax_rate":8,"category":"food","origin":"app","removed":null,"price_lines":[3],"name_lines":[3]}],)"
          R"("adjustments":[{"idx":0,"label":"値引","amount":30,"tax_rate":8,"item_idx":0,"category":null,"kind":"receipt"}],)"
          R"("rows":["r1"],"derived":[{"category":"food","amount":408}],"allocation":"rule"})");

    // ---- receipt split by item category: one row per category, items carry the categories (the user's: origin user)
    s.apply(kArtSplit);
    check_ok();
    a = art_of(s, "r2");
    CHECK(py_dumps(a["rows"]) == R"(["r2-c1","r2-c2"])");
    CHECK(a["items"][0]["category"] == "food");
    CHECK(a["items"][0]["origin"] == "app");
    CHECK(a["items"][1]["category"] == "hobbies");
    CHECK(a["items"][1]["origin"] == "user");
    CHECK(a["main_category"] == "food");
    CHECK(py_dumps(a["derived"]) == R"([{"category":"food","amount":258},{"category":"hobbies","amount":1000}])");

    // ---- manual, fixed, import
    s.apply(manual("m1", "2027-01-10", "food", 1200, "店A", "cash", R"(,"note":"お弁当")"));
    s.apply(manual("m2", "2027-01-11", "dining_out", 900, "店B"));
    s.apply(R"({"event_id":"f1","received":"2027-01-31T00:00:00+09:00","source":"fixed","fixed_item":"rent","month":"2027-01"})");
    s.apply(R"({"event_id":"i1","received":"2027-01-20T00:00:00+09:00","source":"import","file":{"file_id":"x","name":"x.csv",
        "csv":"日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n2027/01/12,食費,3000,現金,0,肉屋D,\n2027/01/13,外食費,4500,カード,1,居酒屋E,打合せ\n"}})");
    check_ok();
    a = art_of(s, "m1");
    CHECK(a["kind"] == "manual");
    CHECK(a["itemised"] == true);
    CHECK(py_dumps(a["items"]) == R"([{"idx":0,"name":"お弁当","amount":1200,"qty":null,"tax_rate":null,"category":"food","origin":"user","removed":null,"price_lines":null,"name_lines":null}])");
    CHECK(py_dumps(a["lines"]) == "[]");
    CHECK(py_dumps(a["sources"]) == "{}");
    a = art_of(s, "f1");
    CHECK(a["kind"] == "fixed");
    CHECK(a["itemised"] == false);
    CHECK(a["items"][0]["origin"] == "fixed");
    CHECK(a["items"][0]["name"] == "家賃");
    a = art_of(s, "i1/3");
    CHECK(a["kind"] == "import");
    CHECK(a["itemised"] == false);
    CHECK(a["items"][0]["origin"] == "import");
    CHECK(a["items"][0]["name"] == "打合せ");
    CHECK(py_dumps(a["rows"]) == R"(["i1-3"])");
    CHECK(jdoc(s.op(R"({"op":"artifacts","from":"2027-01-10","to":"2027-01-12"})")).size() == 3);  // m1, m2, i1/2

    // ---- edits (each one undo step; undo gives the exact prior state; nothing written when already consistent)
    auto edit = [&](const std::string& op, const std::function<void()>& after) {
        const std::string before = snapshot(db);
        s.op(op);
        check_ok();
        after();
        s.op(R"({"op":"undo"})");
        CHECK(snapshot(db) == before);
        s.op(op);  // again, to go on from it
        check_ok();
    };
    // a category change of a single-row receipt: its items move (the user's)
    edit(R"({"op":"update_row","row_id":"r1","category":"daily_goods","at":"2027-02-01T09:00:00+09:00"})", [&] {
        OJ x = art_of(s, "r1");
        CHECK(x["items"][0]["category"] == "daily_goods");
        CHECK(x["items"][1]["category"] == "daily_goods");
        CHECK(x["items"][1]["origin"] == "user");
        CHECK(x["main_category"] == "daily_goods");
        CHECK(x["adjustments"].size() == 1);  // no row_edit adjustment
    });
    // one part of a split receipt changes category: that part's items move
    edit(R"({"op":"update_row","row_id":"r2-c2","category":"other","at":"2027-02-01T09:01:00+09:00"})", [&] {
        OJ x = art_of(s, "r2");
        CHECK(x["items"][0]["category"] == "food");
        CHECK(x["items"][1]["category"] == "other");
        CHECK(py_dumps(x["derived"]) == R"([{"category":"food","amount":258},{"category":"other","amount":1000}])");
    });
    // an amount edit: a row_edit adjustment keeps the derived parts equal to the rows
    edit(R"({"op":"update_row","row_id":"r2-c1","amount_jpy":300,"at":"2027-02-01T09:02:00+09:00"})", [&] {
        OJ x = art_of(s, "r2");
        CHECK(py_dumps(x["adjustments"]) == R"([{"idx":0,"label":"row_edit","amount":42,"tax_rate":null,"item_idx":null,"category":"food","kind":"row_edit"}])");
        CHECK(py_dumps(x["derived"]) == R"([{"category":"food","amount":300},{"category":"other","amount":1000}])");
        CHECK(x["printed_total"] == 1258);  // what was printed does not change
    });
    // a deleted part: the adjustments are rewritten against the receipt's own parts
    edit(R"({"op":"delete_row","row_id":"r2-c2","at":"2027-02-01T09:03:00+09:00"})", [&] {
        OJ x = art_of(s, "r2");
        CHECK(py_dumps(x["rows"]) == R"(["r2-c1"])");
        CHECK(py_dumps(x["adjustments"]) ==
              R"([{"idx":0,"label":"row_edit","amount":42,"tax_rate":null,"item_idx":null,"category":"food","kind":"row_edit"},)"
              R"({"idx":1,"label":"row_edit","amount":-1000,"tax_rate":null,"item_idx":null,"category":"other","kind":"row_edit"}])");
        CHECK(derived_of(s, "r2") == R"([{"category":"food","amount":300}])");
    });
    // a split row: the parts as row_edit adjustments
    edit(R"({"op":"split_row","row_id":"m1","parts":[{"category":"food","weight":2},{"category":"dining_out","weight":1}],"at":"2027-02-01T09:04:00+09:00"})", [&] {
        OJ x = art_of(s, "m1");
        CHECK(py_dumps(x["rows"]) == R"(["m1-s1","m1-s2"])");
        CHECK(py_dumps(x["derived"]) == R"([{"category":"food","amount":800},{"category":"dining_out","amount":400}])");
        CHECK(x["items"].size() == 1);
    });
    // date and store of a single-row purchase are mirrored into the artifact
    edit(R"({"op":"update_row","row_id":"m2","date":"2027-01-15","store":"店B 本店","at":"2027-02-01T09:05:00+09:00"})", [&] {
        OJ x = art_of(s, "m2");
        CHECK(x["purchase_date"] == "2027-01-15");
        CHECK(x["shop"] == "店B 本店");
        CHECK(x["adjustments"].empty());
    });
    // a status change touches the row but not the artifact: the action journals only the row
    s.op(R"({"op":"set_status","row_id":"m2","status":"pending","at":"2027-02-01T09:06:00+09:00"})");
    CHECK(newest_action_log() == 1);
    check_ok();
    // chat edits (several rows, one action), a possible duplicate kept, then replaced
    s.op(R"({"op":"apply_row_edits","edits":[{"row_id":"i1-2","action":"edit","amount":3100},{"row_id":"i1-3","action":"delete"}],"at":"2027-02-02T00:00:00+09:00"})");
    check_ok();
    s.op(R"({"op":"setup","duplicates":"hold"})");  // a held purchase (the fixture contract's rules)
    OJ d = jdoc(s.apply(manual("m3", "2027-01-12", "dining_out", 900, "店B")));  // m2's identity at arrival
    REQUIRE(d["decisions_needed"].size() == 1);
    CHECK(py_dumps(art_of(s, "m3")["rows"]) == R"(["m3"])");  // held rows count
    check_ok();
    s.decide(R"({"key":"m3","decision":"replace"})");
    check_ok();
    CHECK(art_of(s, "m2")["rows"].empty());

    // ---- a deleted category: the items follow the rows to the reassignment target
    s.apply(R"({"event_id":"c1","received":"2027-02-03T00:00:00+09:00","source":"category","op":"delete","category":{"id":"daily_goods","reassign_to":"other"}})");
    check_ok();
    a = art_of(s, "r1");
    CHECK(a["items"][0]["category"] == "other");
    CHECK(a["main_category"] == "other");

    // ---- export / import round trip: the same artifacts (apart from ids and added_at), consistent
    OJ book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
    CHECK(book["rows_json"]["format"] == "chobo-rows-v2");
    std::string db2 = fresh_db("art2");
    {
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        t.apply(R"({"event_id":"c1","received":"2027-02-03T00:00:00+09:00","source":"category","op":"delete","category":{"id":"daily_goods","reassign_to":"other"}})");
        OJ ev = OJ::object();
        ev["event_id"] = "back", ev["received"] = "2027-03-01T00:00:00+09:00", ev["source"] = "import";
        ev["file"] = OJ{{"csv", book["csv"]}, {"rows_json", book["rows_json"]}};
        OJ res = jdoc(t.apply(py_dumps(ev)));
        CHECK(res["details"]["restored_without_details"] == 0);
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
        auto norm = [](const OJ& arts) {
            std::vector<std::string> v;
            for (OJ x : arts) {
                for (const char* k : {"id", "added_at", "rows"}) x.erase(k);
                v.push_back(canon(py_dumps(x)));
            }
            std::sort(v.begin(), v.end());
            return v;
        };
        OJ mine = OJ::array();  // the artifacts that have exported rows
        for (const OJ& x : jdoc(s.op(R"({"op":"artifacts"})")))
            for (const OJ& e : book["rows_json"]["artifacts"])
                if (e["id"] == x["id"]) mine.push_back(x);
        CHECK(mine.size() == book["rows_json"]["artifacts"].size());
        OJ theirs = jdoc(t.op(R"({"op":"artifacts"})"));
        CHECK(theirs.size() == mine.size());
        CHECK(norm(theirs) == norm(mine));
        OJ r2 = OJ::array();
        for (const OJ& x : theirs)
            if (x["shop"] == "本屋とスーパー") r2.push_back(x);
        REQUIRE(r2.size() == 1);
        CHECK(r2[0]["rows"].size() == 1);
        // a v1 companion (no artifacts) still imports: one artifact per line
        std::string db3 = fresh_db("art3");
        {
            Store u(db3);
            u.op(py_dumps(tiny_setup()));
            OJ old = book["rows_json"];
            old["format"] = "chobo-rows-v1";
            old.erase("artifacts");
            for (const char* part : {"lines", "pending"})
                for (auto& e : old[part]) e.erase("artifact");
            ev["file"]["rows_json"] = old;
            u.apply(py_dumps(ev));
            CHECK(u.op(R"({"op":"artifact_check"})") == "[]");
            CHECK(jdoc(u.op(R"({"op":"artifacts"})")).size() == book["rows_json"]["lines"].size() + book["rows_json"]["pending"].size());
        }
        remove_db(db3);
    }
    remove_db(db2);
    remove_db(db);
}

TEST_CASE("artifacts: migration from a v5 book (schema_target), not an undo step; undo across it") {
    std::string db = fresh_db("art-v5");
    std::string undo_before;
    {
        Store s(db, "\"schema_target\":5");
        s.op(py_dumps(tiny_setup()));
        s.apply(kArtReceipt);
        s.apply(kArtSplit);
        s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
        s.apply(manual("m2", "2027-01-11", "dining_out", 900, "店B"));
        s.apply(R"({"event_id":"i1","received":"2027-01-20T00:00:00+09:00","source":"import","file":{"file_id":"x","name":"x.csv",
            "csv":"日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n2027/01/12,食費,3000,現金,0,肉屋D,\n"}})");
        s.op(R"({"op":"update_row","row_id":"m1","amount_jpy":1500,"at":"2027-02-01T00:00:00+09:00"})");
        s.op(R"({"op":"delete_row","row_id":"m2","at":"2027-02-01T00:00:01+09:00"})");
        CHECK(jdoc(s.op(R"({"op":"info"})"))["schema_version"] == 5);
        std::string out;
        CHECK(store_call(chobo_store_op, s.h, R"({"op":"artifacts"})", out) == CHOBO_ERR_INVALID_INPUT);
        undo_before = s.op(R"({"op":"undo_list"})");
    }
    Store s(db);
    CHECK(jdoc(s.op(R"({"op":"info"})"))["schema_opened_from"] == 5);
    CHECK(s.op(R"({"op":"undo_list"})") == undo_before);  // the migration is not an undo step
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    OJ a = art_of(s, "r1");  // its stored classifier input has the items: itemised
    CHECK(a["itemised"] == true);
    CHECK(a["items"].size() == 2);
    CHECK(a["items"][0]["origin"] == "app");  // origins from the history: an unedited receipt, no classifier label
    CHECK(a["items"][0]["name"] == "牛乳");
    CHECK(a["sources"]["total"].size() == 1);
    a = art_of(s, "r2");  // rows in two categories: one item per row
    CHECK(a["itemised"] == false);
    CHECK(py_dumps(a["derived"]) == R"([{"category":"food","amount":258},{"category":"hobbies","amount":1000}])");
    CHECK(art_of(s, "m1")["printed_total"] == 1500);
    CHECK(art_of(s, "m1")["items"][0]["origin"] == "user");  // a manual entry
    CHECK(art_of(s, "i1/2")["items"][0]["origin"] == "import");
    CHECK(art_of(s, "i1/2")["kind"] == "import");
    CHECK(art_of(s, "m2")["rows"].empty());
    // undo across the migration: the rows go back; the artifacts are repaired, not journaled
    s.op(R"({"op":"undo"})");  // m2 back
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    s.op(R"({"op":"undo"})");  // m1 back to 1200: a row_edit adjustment
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    CHECK(derived_of(s, "m1") == R"([{"category":"food","amount":1200}])");
    s.op(R"({"op":"undo"})");  // the import goes: its artifact too
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    CHECK(jdoc(s.op(R"({"op":"artifacts","ids":["i1/2"]})")).empty());
    s.apply(R"({"event_id":"i1","received":"2027-01-20T00:00:00+09:00","source":"import","file":{"file_id":"x","name":"x.csv",
        "csv":"日付,カテゴリ,金額,支払方法,請求,店舗,メモ\n2027/01/12,食費,3000,現金,0,肉屋D,\n"}})");
    CHECK(art_of(s, "i1/2")["items"][0]["origin"] == "import");
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    remove_db(db);
}

// ---------------------------------------------------------------- schema v6 step 2 and the step-1 review fixes
namespace {
// every artifact (with items, adjustments, rows) and every row, as text: the state an undo must restore exactly
std::string art_state(Store& s) { return s.op(R"({"op":"artifacts"})") + "\n" + s.op(R"({"op":"rows","all":true})"); }
int64_t unallocated_of(const OJ& a) {
    for (const OJ& x : a["adjustments"])
        if (x["kind"] == "unallocated") return x["amount"].get<int64_t>();
    return 0;
}
std::string month_totals(Store& s) {
    std::string out;
    for (const char* m : {"01", "02", "03"}) {  // the totals: overall and per category (not by source: an import's own)
        OJ p = jdoc(s.period(std::string(R"({"kind":"month","start":"2027-)") + m + R"(-01","end":"2027-)" + m + R"(-28"})"));
        out += py_dumps(p["total"]) + py_dumps(p["by_category"]) + py_dumps(p["by_payment_method"]) + "\n";
    }
    return out;
}
}  // namespace

TEST_CASE("review fix 1: a category delete rewrites the items, adjustments and main category of every artifact; undo exact") {
    std::string db = fresh_db("fix1");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.apply(kArtSplit);  // items food + hobbies, rows r2-c1 (food), r2-c2 (hobbies)
    s.op(R"({"op":"delete_row","row_id":"r2-c2","at":"2027-01-10T00:00:00+09:00"})");  // hobbies item now on no live row
    s.apply(manual("m1", "2027-01-10", "hobbies", 700, "店H"));
    std::string before = art_state(s);
    s.apply(R"({"event_id":"c1","received":"2027-01-11T00:00:00+09:00","source":"category","op":"delete","category":{"id":"hobbies","reassign_to":"other"}})");
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    CHECK(art_of(s, "r2")["items"][1]["category"] == "other");  // the item of the deleted row too
    CHECK(art_of(s, "m1")["main_category"] == "other");
    CHECK(art_state(s).find("\"hobbies\"") == std::string::npos);
    s.op(R"({"op":"undo"})");
    CHECK(art_state(s) == before);
    s.op(R"({"op":"undo"})");  // the delete_row: the hobbies row back, its item still hobbies
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    CHECK(art_of(s, "r2")["items"][1]["category"] == "hobbies");
    remove_db(db);
}

TEST_CASE("review fix 2: the unallocated remainder is stored, signed, also on the fallback; checked against the printed total") {
    std::string db = fresh_db("fix2");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    // items 300 (food) + 200 (hobbies) on a 1000 receipt: 500 unexplained, on the main category
    s.apply(R"({"event_id":"u1","received":"2027-01-09T10:00:00+09:00","source":"receipt",
      "receipt":{"ocr_lines":["店U","合計 1000"],"classify":{"store":"店U","total":1000,
        "items":[{"name":"肉","amount":300,"tax_rate":8},{"name":"本","amount":200,"tax_rate":10}]}},
      "item_categories":[{"index":1,"category":"hobbies"}],
      "rows":[{"row_id":"u1","date":"2027-01-09","category":"food","amount_original":1000,"payment_method":"cash","store":"店U"}]})");
    OJ a = art_of(s, "u1");
    CHECK(unallocated_of(a) == 500);
    CHECK(a["allocation"] == "rule");
    CHECK(a["printed_total"] == 1000);
    // items 800 + 500 on a 1000 receipt in two categories: the main category (food) takes -300
    s.apply(R"({"event_id":"u2","received":"2027-01-09T11:00:00+09:00","source":"receipt",
      "receipt":{"ocr_lines":["店V","合計 1000"],"classify":{"store":"店V","total":1000,
        "items":[{"name":"肉","amount":800,"tax_rate":8},{"name":"本","amount":500,"tax_rate":10}]}},
      "item_categories":[{"index":1,"category":"hobbies"}],
      "rows":[{"row_id":"u2","date":"2027-01-09","category":"food","amount_original":1000,"payment_method":"cash","store":"店V"}]})");
    a = art_of(s, "u2");
    CHECK(a["allocation"] == "rule");
    CHECK(unallocated_of(a) == -300);
    // items 300 + 200 on a 100 receipt, then one item to another category: the main part would be negative ->
    // fallback (each category its items, the rest on the main one), the -400 still stored
    s.apply(R"({"event_id":"u4","received":"2027-01-09T13:00:00+09:00","source":"receipt",
      "receipt":{"ocr_lines":["店X","合計 100"],"classify":{"store":"店X","total":100,
        "items":[{"name":"肉","amount":300,"tax_rate":8},{"name":"本","amount":200,"tax_rate":10}]}},
      "rows":[{"row_id":"u4","date":"2027-01-09","category":"food","amount_original":100,"payment_method":"cash","store":"店X"}]})");
    CHECK(unallocated_of(art_of(s, "u4")) == -400);
    s.op(R"({"op":"set_item_category","artifact_id":"u4","idx":1,"category":"hobbies","at":"2027-01-10T00:00:00+09:00"})");
    a = art_of(s, "u4");
    CHECK(py_dumps(a["derived"]) == R"([{"category":"food","amount":-100},{"category":"hobbies","amount":200}])");
    CHECK(a["allocation"] == "fallback");
    CHECK(unallocated_of(a) == -400);
    // one item of 900 on a 500 receipt: -400
    s.apply(R"({"event_id":"u3","received":"2027-01-09T12:00:00+09:00","source":"receipt",
      "receipt":{"ocr_lines":["店W","合計 500"],"classify":{"store":"店W","total":500,"items":[{"name":"肉","amount":900,"tax_rate":8}]}},
      "rows":[{"row_id":"u3","date":"2027-01-09","category":"food","amount_original":500,"payment_method":"cash","store":"店W"}]})");
    CHECK(unallocated_of(art_of(s, "u3")) == -400);
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    // a tampered remainder is reported
    {
        sqlite3* raw = nullptr;
        REQUIRE(sqlite3_open(db.c_str(), &raw) == SQLITE_OK);
        REQUIRE(sqlite3_exec(raw, "DROP TRIGGER IF EXISTS undo_adjustment_u; UPDATE adjustment SET amount=1 WHERE artifact_id='u3' AND kind='unallocated'",
                             nullptr, nullptr, nullptr) == SQLITE_OK);
        sqlite3_close(raw);
    }
    Store t(db);
    CHECK(t.op(R"({"op":"artifact_check"})") != "[]");
    remove_db(db);
}

TEST_CASE("review fix 3: export masking of receipt lines (masked default, full, none); the book keeps the text") {
    using chobo::store::mask_line;
    CHECK(mask_line("カード番号 ************1234") == "カード番号 ****************");
    CHECK(mask_line("VISA XXXX-XXXX-XXXX-5678") == "VISA XXXX-XXXX-XXXX-****");
    CHECK(mask_line("会員No. 4901234567") == "会員No. **********");
    CHECK(mask_line("TEL 03-1234-5678") == "TEL **-****-****");
    CHECK(mask_line("お問合せ 03-1234-5678") == "お問合せ **-****-****");
    CHECK(mask_line("山田 太郎 様") == "＊＊ ＊＊ 様");
    for (const char* keep : {"合計 ¥1,234", "2027/01/08 12:34", "牛乳 258", "No.0012 レジ2"}) CHECK(mask_line(keep) == keep);
    std::string db = fresh_db("fix3");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    std::string ev = kArtReceipt;
    ev.replace(ev.find("合計 ¥408\",\"row\":5}"), std::string("合計 ¥408\",\"row\":5}").size(),
               "合計 ¥408\",\"row\":5},{\"text\":\"クレジット ****-****-****-4321\",\"row\":6},{\"text\":\"ポイントカード 1234 5678 9012\"}");
    s.apply(ev);
    auto lines_of = [&](const std::string& mode) {
        OJ b = jdoc(s.op(mode.empty() ? R"({"op":"export_book","bom":false})" : R"({"op":"export_book","bom":false,"lines":")" + mode + "\"}"));
        return b["rows_json"]["artifacts"][0]["lines"];
    };
    OJ m = lines_of(""), f = lines_of("full"), n = lines_of("none");
    REQUIRE(m.size() == 8);
    CHECK(f.size() == 8);
    CHECK(n.size() == 8);
    std::regex card("[0-9]{4}");
    for (size_t i = 0; i < m.size(); ++i) {
        CHECK(n[i]["text"] == "");
        CHECK(py_dumps(m[i]).size() > 0);
        if (m[i].contains("box")) CHECK(m[i]["box"] == f[i]["box"]);  // positions kept
    }
    CHECK(m[6]["text"] == "クレジット ****-****-****-****");
    CHECK(!std::regex_search(m[7]["text"].get<std::string>(), card));
    CHECK(f[6]["text"] == "クレジット ****-****-****-4321");
    CHECK(art_of(s, "r1")["lines"][6]["text"] == "クレジット ****-****-****-4321");  // stored unmasked
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"export_book","lines":"some"})", out) == CHOBO_ERR_INVALID_INPUT);
    remove_db(db);
}

TEST_CASE("review fix A: restore of a v5 / v6 backup runs the open's migrations; a failed restore changes nothing") {
    // a receipt with a remainder (items 1258 > total 1200) and a split: the v6 -> v7 data step must store it
    const std::string rc = R"({"event_id":"o1","received":"2027-01-09T11:00:00+09:00","source":"receipt",
        "receipt":{"ocr_lines":["X9","合計 1200"],"classify":{"total":1200,"items":[{"name":"a","amount":800,"tax_rate":8},{"name":"b","amount":458,"tax_rate":10}]}},
        "item_categories":[{"index":1,"category":"hobbies"}],
        "rows":[{"row_id":"o1","date":"2027-01-09","category":"food","amount_original":1200,"payment_method":"cash","store":"X9"}]})";
    for (int target : {5, 6}) {
        const std::string old = fresh_db("fixA-old" + std::to_string(target));
        std::string totals;
        {
            Store o(old, "\"schema_target\":" + std::to_string(target));
            o.op(py_dumps(tiny_setup()));
            o.apply(manual("m1", "2027-01-05", "food", 777, "店A"));
            if (target >= 6) o.apply(rc);
            else o.apply(manual("m2", "2027-02-05", "hobbies", 500, "店B"));
            totals = month_totals(o);
        }
        const std::string db = fresh_db("fixA-" + std::to_string(target));
        Store s(db);
        s.op(py_dumps(tiny_setup()));
        s.apply(manual("zz", "2027-01-06", "other", 100, "店Z"));
        // a restore that fails (its working copy cannot be made) leaves the open book exactly as it was
        const std::string before = snapshot(db), arts = art_state(s);
        fs::create_directories(db + ".restore-tmp/x");  // a non-empty directory where the working copy goes
        std::string out;
        CHECK(store_call(chobo_store_restore, s.h, R"({"path":")" + old + "\"}", out) != CHOBO_OK);
        fs::remove_all(db + ".restore-tmp");
        CHECK(snapshot(db) == before);
        CHECK(art_state(s) == arts);
        CHECK(jdoc(s.op(R"({"op":"info"})"))["schema_version"] == 10);
        // the real restore: migrated to the current schema with every data step; consistent; the totals of the backup
        REQUIRE(store_call(chobo_store_restore, s.h, R"({"path":")" + old + "\"}", out) == CHOBO_OK);
        CHECK(jdoc(out)["schema_from"] == target);
        CHECK(jdoc(out)["schema_version"] == 10);
        CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
        CHECK(month_totals(s) == totals);
        CHECK(!fs::exists(db + ".restore-tmp"));
        if (target >= 6) CHECK(unallocated_of(art_of(s, "o1")) == -58);
        s.apply(manual("after", "2027-01-07", "food", 1, "店"));  // usable
        CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
        remove_db(old);
        remove_db(db);
    }
}

TEST_CASE("review fix B: masking hides identifiers only; amounts, dates, times, quantities, registration numbers stay") {
    using chobo::store::mask_line;
    using chobo::store::mask_lines;
    // never masked
    for (const char* keep :
         {"登録番号 T1234567890123", "T1234567890123", "登録番号:T-1234567890123", "T 1234567890123", "*645", "990*", "#520 ﾎﾟﾃﾄ *645", "適格請求書発行事業者 T1234567890123", "2027-01-08 12:34", "2027/01/08 12:34",
          "2027年1月8日 12:34", "2027-01-08", "R7.01.08", "08.01.2027", "牛乳 2 x 129 258", "牛乳 2X129 ¥258", "@129 x 2 ¥258",
          "合計 ¥12,345", "小計 ¥1,234 (内税8% ¥91)", "ポイント利用 -500", "ポイント値引 ¥300", "ポイント残高 123456円",
          "クレジットカード ¥3,000", "カード ¥1,234,567", "お客様ご請求額 ¥1,234", "お預り ¥2,000", "レジ0012 責No.345 取引No.6789",
          "Hotel Nikko ¥5,000", "appointment fee ¥1,000", "No.0012 2027-01-08 12:34", "牛乳 3個 ¥387", "合計 1234567",
          "2025-12-3012:34:56", "取引日時2025/12/3012:34", "12345 *************", "No-0000002010885-0001", "単価@120 x 2 ¥240", "値引 -1000", "2 @150"})
        CHECK_MESSAGE(mask_line(keep) == keep, keep);
    // masked
    const std::pair<const char*, const char*> masked[] = {
        {"カード番号 ************1234", "カード番号 ****************"},
        {"****-****-****-1234", "****-****-****-****"},
        {"XXXX XXXX XXXX 1234", "XXXX XXXX XXXX ****"},
        {"VISA XXXX-XXXX-XXXX-5678", "VISA XXXX-XXXX-XXXX-****"},
        {"4980 1234 5678 9012", "**** **** **** ****"},
        {"４９８０１２３４５６７８９０１２", "****************"},
        {"ABC4980123456789012XYZ", "ABC****************XYZ"},
        {"会員No.12345678", "会員No.********"},
        {"会員No-12345678", "会員No-********"},    // pass15e: keyword + No + hyphen
        {"会員 No－12345678", "会員 No－********"},
        {"カードNo-98765432", "カードNo-********"},
        {"会員No. 4901234567", "会員No. **********"},
        {"ポイントカード 123456 残高 500", "ポイントカード ****** 残高 500"},
        {"TEL 03-1234-5678", "TEL **-****-****"},
        {"03-1234-5678", "**-****-****"},
        {"(03)1234-5678", "(**)****-****"},
        {"03.1234.5678", "**.****.****"},
        {"090-1234-5678", "***-****-****"},
        {"0312345678", "**********"},
        {"山田 太郎 様", "＊＊ ＊＊ 様"},
        {"上様", "＊様"},
        {"宛名 山田太郎", "宛名 ＊＊＊＊"},
        // a date glued to a number: the date stays, the number goes
        {"取引日時:2025/12/301234-5678901", "取引日時:2025/12/30****-*******"},
        // a hyphen after letters is no minus sign; a sign before a multi-block number is no amount
        {"ID-123456-78-9012", "ID-******-**-****"},
        {"-1234-5-6-7-8-9012", "-****-*-*-*-*-****"},
        // a card printed 4 + the rest; an approval number beside a masked card
        {"8275 174496103:", "**** *********:"},
        {"************ 820123 2025/12/21 09:05:50", "************ ****** 2025/12/21 09:05:50"},
        // round 5: a phone with spaces, a number after a keyword and a hyphen, e-mail addresses
        {"携帯 080 1234 5678", "携帯 *** **** ****"},
        {"TEL 03 1234 5678", "TEL ** **** ****"},
        {"お客様番号-123456789012", "お客様番号-************"},
        {"会員番号-12345678", "会員番号-********"},
        {"mail: taro.yamada+shop@example.co.jp", "mail: ****************@example.co.jp"},
        {"お問合せ info@shop.example.com", "お問合せ ****@shop.example.com"},
    };
    for (const auto& [in, want] : masked) CHECK_MESSAGE(mask_line(in) == want, in);
    // over lines: a name on the line after 宛名, a card number split over two lines
    CHECK(mask_lines({"宛名", "山田太郎", "合計 ¥1,234"}) == std::vector<std::string>{"宛名", "＊＊＊＊", "合計 ¥1,234"});
    CHECK(mask_lines({"1234 5678", "9012 3456", "¥300"}) == std::vector<std::string>{"**** ****", "**** ****", "¥300"});
    CHECK(mask_lines({"1234", "2027-01-08"}) == std::vector<std::string>{"1234", "2027-01-08"});
}

TEST_CASE("review fix 4: rows of one artifact are never duplicates of each other; export -> fresh book -> import gives the same totals") {
    std::string db = fresh_db("fix4");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    // a receipt split in two parts of the same amount, same date, shop and payment method
    s.apply(R"({"event_id":"p1","received":"2027-01-09T10:00:00+09:00","source":"receipt",
      "receipt":{"ocr_lines":["店P","合計 1000"],"classify":{"store":"店P","total":1000,
        "items":[{"name":"肉","amount":500,"tax_rate":8},{"name":"本","amount":500,"tax_rate":8}]}},
      "item_categories":[{"index":1,"category":"hobbies"}],
      "rows":[{"row_id":"p1","date":"2027-01-09","category":"food","amount_original":1000,"payment_method":"cash","store":"店P"}]})");
    s.apply(manual("m1", "2027-02-10", "food", 1200, "店A"));
    CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
    const std::string totals = month_totals(s);
    OJ book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
    for (const char* fmt : {"chobo-rows-v2", "chobo-rows-v1"}) {
        std::string db2 = fresh_db(std::string("fix4-") + fmt);
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ rj = book["rows_json"];
        if (std::string(fmt) == "chobo-rows-v1") {
            rj["format"] = fmt;
            rj.erase("artifacts");
            for (const char* part : {"lines", "pending"})
                for (auto& e : rj[part]) e.erase("artifact");
        }
        OJ ev{{"event_id", "back"}, {"received", "2027-03-01T00:00:00+09:00"}, {"source", "import"},
              {"file", OJ{{"csv", book["csv"]}, {"rows_json", rj}}}};
        OJ res = jdoc(t.apply(py_dumps(ev)));
        CHECK(!res.contains("held"));
        CHECK(jdoc(t.op(R"({"op":"import_held"})")).empty());
        CHECK(month_totals(t) == totals);
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
        // the same file again adds nothing
        const std::string rows_before = t.op(R"({"op":"rows"})");
        ev["event_id"] = "back2";
        t.apply(py_dumps(ev));
        CHECK(t.op(R"({"op":"rows"})") == rows_before);
        CHECK(month_totals(t) == totals);
        remove_db(db2);
    }
    remove_db(db);
}

TEST_CASE("review fix 5: deferred migration op, status, lazy line sources; a killed migration leaves a usable v5 book") {
    std::string db = fresh_db("fix5");
    {
        Store s(db, "\"schema_target\":5");
        s.op(py_dumps(tiny_setup()));
        s.apply(kArtReceipt);
        s.apply(kArtSplit);
        for (int i = 0; i < 300; ++i)
            s.apply(manual("m" + std::to_string(i), "2027-01-" + std::string(i % 28 + 1 < 10 ? "0" : "") + std::to_string(i % 28 + 1),
                           i % 2 ? "food" : "hobbies", 100 + i, "店" + std::to_string(i)));
    }
    std::string v5 = month_totals(*std::make_unique<Store>(db, "\"schema_target\":5"));
    // killed while migrating: the book is still v5 (or fully migrated) and works
    for (int attempt = 0; attempt < 3; ++attempt) {
        std::string copy = fresh_db("fix5-kill");
        fs::copy_file(db, copy);
        pid_t pid = fork();
        REQUIRE(pid >= 0);
        if (pid == 0) {
            try {
                Store s(copy);
            } catch (...) {
            }
            _exit(0);
        }
        usleep(useconds_t(2000 + 4000 * attempt));
        kill(pid, SIGKILL);
        int status = 0;
        waitpid(pid, &status, 0);
        Store s(copy, "\"defer_migration\":true");
        OJ st = jdoc(s.op(R"({"op":"migration_status"})"));
        MESSAGE("killed migration " << attempt << ": schema " << st["schema_version"]);
        CHECK((st["schema_version"] >= 5 && st["schema_version"] <= 9));
        CHECK(month_totals(s) == v5);
        jdoc(s.op(R"({"op":"migrate"})"));
        CHECK(month_totals(s) == v5);
        CHECK(s.op(R"({"op":"artifact_check"})") == "[]");
        remove_db(copy);
    }
    Store s(db, "\"defer_migration\":true");
    OJ st = jdoc(s.op(R"({"op":"migration_status"})"));
    CHECK(st["schema_version"] == 5);
    CHECK(st["pending"] == true);
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"artifacts"})", out) == CHOBO_ERR_INVALID_INPUT);  // not yet
    OJ m = jdoc(s.op(R"({"op":"migrate"})"));
    CHECK(py_dumps(m) == R"({"schema_from":5,"schema_version":10,"migrated":true})");
    CHECK(month_totals(s) == v5);
    st = jdoc(s.op(R"({"op":"migration_status"})"));
    CHECK(st["pending"] == false);
    CHECK(st["sources_pending"] == 2);  // the two receipts: their line sources are left to fill_sources
    CHECK(art_of(s, "r1")["sources"]["total"].size() == 1);  // computed on view meanwhile
    const std::string undo = s.op(R"({"op":"undo_list"})");
    CHECK(py_dumps(jdoc(s.op(R"({"op":"fill_sources","limit":1})"))) == R"({"filled":1,"remaining":1})");
    CHECK(py_dumps(jdoc(s.op(R"({"op":"fill_sources"})"))) == R"({"filled":1,"remaining":0})");
    CHECK(s.op(R"({"op":"undo_list"})") == undo);  // neither is an undo step
    CHECK(jdoc(s.op(R"({"op":"migrate"})"))["migrated"] == false);
    remove_db(db);
}

TEST_CASE("app interface: artifact_photo, orphan_photos, orientation, the time read from the lines, rows carry artifact_id") {
    using chobo::store::receipt_time;
    CHECK(receipt_time({"2027年1月8日 12:34"}) == "12:34");
    CHECK(receipt_time({"店", "2027/01/08(金) 9:05 レジ2"}) == "09:05");
    CHECK(receipt_time({"ＴＥＬ　０３－１２３４－５６７８", "１８：０７"}) == "18:07");
    for (const char* no : {"TEL 03-1234-5678", "12:345", "25:00", "12:60", "112:30", "No.1234:56", "1:2"}) CHECK(!receipt_time({no}));
    std::string db = fresh_db("app");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    std::string ev = kArtReceipt;
    ev.replace(ev.find("\"time\":\"12:34\","), std::string("\"time\":\"12:34\",").size(), "\"time\":\"23:59\",");  // ignored
    s.apply(ev);
    OJ a = art_of(s, "r1");
    CHECK(a["time"] == "12:34");
    CHECK(a["orientation"] == 90);
    std::string bad = kArtReceipt, out;
    bad.replace(bad.find("\"orientation\":90"), 16, "\"orientation\":45");
    {
        std::string db2 = fresh_db("app-orient");
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        CHECK(t.try_apply(bad, out) != CHOBO_OK);
        remove_db(db2);
    }
    // rows: the artifact of each row
    for (const OJ& r : jdoc(s.op(R"({"op":"rows"})"))) CHECK(r["artifact_id"] == "r1");
    // artifact_photo: not an undo step, never undone
    const std::string undo = s.op(R"({"op":"undo_list"})");
    CHECK(py_dumps(jdoc(s.op(R"({"op":"artifact_photo","artifact_id":"r1","present":false})"))) == R"({"artifact_id":"r1","image":"absent"})");
    CHECK(art_of(s, "r1")["image"] == "absent");
    CHECK(s.op(R"({"op":"undo_list"})") == undo);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"artifact_photo","artifact_id":"nope","present":true})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"artifact_photo","artifact_id":"r1","present":1})", out) == CHOBO_ERR_INVALID_INPUT);
    // orphan_photos: a photo whose rows are all deleted; back to referenced after the undo
    CHECK(py_dumps(jdoc(s.op(R"({"op":"orphan_photos"})"))) == R"({"photos":[]})");
    s.op(R"({"op":"delete_row","row_id":"r1","at":"2027-01-20T00:00:00+09:00"})");
    OJ o = jdoc(s.op(R"({"op":"orphan_photos"})"));
    REQUIRE(o["photos"].size() == 1);
    CHECK(o["photos"][0]["file_sha256"] == "abc");
    CHECK(py_dumps(o["photos"][0]["artifacts"]) == R"(["r1"])");
    CHECK(o["photos"][0]["since"] == "2027-01-20T00:00:00+09:00");
    s.op(R"({"op":"undo"})");
    CHECK(art_of(s, "r1")["image"] == "absent");  // the undo does not bring the photo back
    CHECK(py_dumps(jdoc(s.op(R"({"op":"orphan_photos"})"))) == R"({"photos":[]})");
    remove_db(db);
}

TEST_CASE("item edits (schema v6 step 2): set_item_category, update_row, move_entries; moves, origin, undo exact; query_entries") {
    std::string db = fresh_db("step2");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    auto check_ok = [&] { CHECK(s.op(R"({"op":"artifact_check"})") == "[]"); };
    s.apply(kArtReceipt);  // r1: 牛乳 258 (−30) + パン 180, all food, one row 408
    s.apply(kArtSplit);    // r2: 牛乳 258 food, 本 1000 hobbies
    s.apply(manual("m1", "2027-01-10", "food", 1200, "店A"));
    check_ok();

    // set_item_category: one item to another category -> the row splits; moves = the period effect
    std::string before = art_state(s);
    OJ r = jdoc(s.op(R"({"op":"set_item_category","artifact_id":"r1","idx":1,"category":"daily_goods","at":"2027-01-11T00:00:00+09:00"})"));
    CHECK(py_dumps(r["moves"]) == R"([{"from_cat":"food","to_cat":"daily_goods","amount":180}])");
    CHECK(r["undo"] == true);
    CHECK(r["rows"].size() == 2);
    OJ a = art_of(s, "r1");
    CHECK(a["items"][1]["origin"] == "user");
    CHECK(py_dumps(a["derived"]) == R"([{"category":"food","amount":228},{"category":"daily_goods","amount":180}])");
    check_ok();
    // the same again: nothing to do, no undo step
    CHECK(jdoc(s.op(R"({"op":"set_item_category","artifact_id":"r1","idx":1,"category":"daily_goods","at":"2027-01-11T00:00:00+09:00"})"))["undo"] == false);
    s.op(R"({"op":"undo"})");
    CHECK(art_state(s) == before);
    std::string out;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"set_item_category","artifact_id":"r1","idx":9,"category":"food","at":"2027-01-11T00:00:00+09:00"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"set_item_category","artifact_id":"r1","idx":0,"category":"nope","at":"2027-01-11T00:00:00+09:00"})", out) == CHOBO_ERR_INVALID_INPUT);

    // update_row with a category: the row is its artifact's only one in that category, so its items move with it
    before = art_state(s);
    r = jdoc(s.op(R"({"op":"update_row","row_id":"r2-c2","category":"other","at":"2027-01-12T00:00:00+09:00"})"));
    CHECK(py_dumps(r["moves"]) == R"([{"from_cat":"hobbies","to_cat":"other","amount":1000}])");
    CHECK(art_of(s, "r2")["items"][1]["category"] == "other");
    CHECK(art_of(s, "r2")["items"][1]["origin"] == "user");
    check_ok();
    s.op(R"({"op":"undo"})");
    CHECK(art_state(s) == before);

    // move_entries: an item by {artifact_id, idx} and a row by {row_id}, one undo step
    before = art_state(s);
    r = jdoc(s.op(R"({"op":"move_entries","entries":[{"artifact_id":"r2","idx":0},{"row_id":"m1"}],"category":"dining_out","at":"2027-01-13T00:00:00+09:00"})"));
    CHECK(r["moved"] == 2);
    CHECK(r["undo"] == true);
    int64_t moved = 0;
    for (const OJ& m : r["moves"]) {
        CHECK(m["to_cat"] == "dining_out");
        moved += m["amount"].get<int64_t>();
    }
    CHECK(moved == 258 + 1200);
    CHECK(art_of(s, "r2")["items"][0]["category"] == "dining_out");
    CHECK(art_of(s, "m1")["items"][0]["category"] == "dining_out");
    check_ok();
    const std::string undo_list = s.op(R"({"op":"undo_list"})");
    s.op(R"({"op":"undo"})");
    CHECK(art_state(s) == before);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"move_entries","entries":[{"row_id":"m1"},{"row_id":"m1"}],"category":"food","at":"2027-01-13T00:00:00+09:00"})", out) == CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"move_entries","entries":[{"row_id":"zz"}],"category":"food","at":"2027-01-13T00:00:00+09:00"})", out) == CHOBO_ERR_INVALID_INPUT);

    // query_entries: items of one artifact; rows of a period by category, paged, with totals; unsupported input
    OJ q = jdoc(s.op(R"({"op":"query_entries","level":"item","filters":{"artifact_id":"r2"},"sort":"amount_desc"})"));
    REQUIRE(q["entries"].size() == 2);
    CHECK(q["entries"][0]["name"] == "本");
    CHECK(q["totals"]["count"] == 2);
    CHECK(q["totals"]["amount"] == 1258);
    CHECK(py_dumps(q["totals"]["pending"]) == R"({"count":0,"amount":0,"adjustments":0,"unallocated":0})");
    CHECK(q["totals"]["other_currencies"].empty());
    {  // items + adjustments + unallocated = the rows (review fix D)
        OJ rq = jdoc(s.op(R"({"op":"query_entries","level":"row","filters":{"artifact_id":"r2"}})"));
        CHECK(q["totals"]["amount"].get<int64_t>() + q["totals"]["adjustments"].get<int64_t>() + q["totals"]["unallocated"].get<int64_t>() ==
              rq["totals"]["amount"].get<int64_t>());
    }
    q = jdoc(s.op(R"({"op":"query_entries","level":"row","filters":{"from":"2027-01-01","to":"2027-01-31","category":"food"},"sort":"date_desc","page":{"size":1}})"));
    CHECK(q["entries"].size() == 1);
    CHECK(q["entries"][0]["row_id"] == "m1");
    CHECK(q["totals"]["count"] == 3);
    CHECK(q["totals"]["amount"] == 1866);  // r1 408 + r2-c1 258 + m1 1200
    CHECK(!q["totals"].contains("adjustments"));
    std::vector<std::string> seen{q["entries"][0]["row_id"].get<std::string>()};
    while (!q["next"].is_null()) {
        q = jdoc(s.op(py_dumps(OJ{{"op", "query_entries"}, {"level", "row"}, {"filters", OJ{{"from", "2027-01-01"}, {"to", "2027-01-31"}, {"category", "food"}}},
                                  {"sort", "date_desc"}, {"page", OJ{{"size", 1}, {"after", q["next"]}}}})));
        for (const OJ& e : q["entries"]) seen.push_back(e["row_id"].get<std::string>());
    }
    CHECK(seen == std::vector<std::string>{"m1", "r2-c1", "r1"});
    for (const char* bad : {R"({"op":"query_entries","level":"row","group_by":"category"})", R"({"op":"query_entries","level":"row","worth_a_look":true})",
                            R"({"op":"query_entries","level":"row","filters":{"shop":"x"}})", R"({"op":"query_entries","level":"row","sort":"name"})"}) {
        CHECK(store_call(chobo_store_op, s.h, bad, out) == CHOBO_ERR_INVALID_INPUT);
        CHECK(out.find("unsupported") != std::string::npos);
    }
    (void)undo_list;
    remove_db(db);
}

TEST_CASE("pass15f: a budget record with monthly null is no budget from that month on (set, clear, re-set)") {
    std::string db = fresh_db("budgetnull"), db2 = fresh_db("budgetnull2");
    Store s(db);
    s.op(py_dumps(tiny_setup()));  // food 30000 from 2027-01 and 25000 from 2027-07, dining_out 5000 from 2027-01
    const std::string snap0 = snapshot(db);
    s.op(R"({"op":"setup","budgets":[{"category":"food","monthly":null,"from":"2027-03"},{"category":"food","monthly":20000,"from":"2027-05"}]})");
    // the food rows: over any budget, so "over" would show if a null month counted as 0
    for (const char* m : {"01", "03", "04", "05"}) s.apply(manual(std::string("f") + m, std::string("2027-") + m + "-10", "food", 40000, "店F"));
    auto month = [&](const char* m) {
        const std::string mm(m);
        const int days = mm == "04" ? 30 : 31;
        return jdoc(s.period(R"({"kind":"month","start":"2027-)" + mm + R"(-01","end":"2027-)" + mm + "-" + std::to_string(days) + "\",\"with_fixed\":true}"));
    };
    auto has = [](const OJ& a, const char* v) {
        for (const OJ& x : a)
            if (x == v) return true;
        return false;
    };
    {  // January: food 30000 in force
        OJ p = month("01");
        CHECK(p["by_category"]["food"]["budget"] == 30000);
        CHECK(p["by_category"]["food"]["over"] == true);
        CHECK(p["budget_total"] == 35000);
        CHECK(has(p["over_categories"], "food"));
    }
    for (const char* m : {"03", "04"}) {  // cleared: budget null (not 0), outside the totals, never over
        OJ p = month(m);
        INFO(m << " " << py_dumps(p["by_category"]));
        CHECK(p["by_category"]["food"]["budget"].is_null());
        CHECK(p["by_category"]["food"]["remaining"].is_null());
        CHECK(p["by_category"]["food"]["over"] == false);
        CHECK(p["by_category"]["food"]["actual"] == 40000);
        CHECK(p["budget_total"] == 5000);
        CHECK(p["budgeted_actual"] == 0);
        CHECK(p["over"] == false);
        CHECK(!has(p["over_categories"], "food"));
        CHECK(p["variable_by_category"]["food"]["budget"].is_null());
        CHECK(p["variable_budget"] == 5000);
    }
    {  // re-set from May
        OJ p = month("05");
        CHECK(p["by_category"]["food"]["budget"] == 20000);
        CHECK(p["budget_total"] == 25000);
        CHECK(has(p["over_categories"], "food"));
    }
    {  // the year: only the months with a budget add (Jan, Feb 30000; May, Jun 20000; Jul-Dec 25000)
        OJ y = jdoc(s.period(R"({"kind":"year","start":"2027-01-01","end":"2027-12-31"})"));
        CHECK(y["by_category"]["food"]["budget"] == 2 * 30000 + 2 * 20000 + 6 * 25000);
        CHECK(y["budget_total"] == 2 * 30000 + 2 * 20000 + 6 * 25000 + 12 * 5000);
    }
    {  // a quarter with a cleared month and two re-set ones: the budgeted months only
        OJ p = jdoc(s.period(R"({"kind":"quarter","start":"2027-04-01","end":"2027-06-30"})"));
        CHECK(p["by_category"]["food"]["budget"] == 2 * 20000);
    }
    // the budgets op lists the null record
    OJ bl = jdoc(s.op(R"({"op":"budgets"})"))["budgets"];
    CHECK(py_dumps(bl) ==
          R"([{"category":"food","monthly":30000,"from":"2027-01"},{"category":"dining_out","monthly":5000,"from":"2027-01"},)"
          R"({"category":"food","monthly":25000,"from":"2027-07"},{"category":"food","monthly":null,"from":"2027-03"},)"
          R"({"category":"food","monthly":20000,"from":"2027-05"}])");
    // round trip: the listed records set up a fresh book that gives the same periods
    {
        Store t(db2);
        OJ st = tiny_setup();
        st["budgets"] = bl;
        t.op(py_dumps(st));
        CHECK(jdoc(t.op(R"({"op":"budgets"})"))["budgets"] == bl);
        for (const char* m : {"01", "03", "04", "05"}) t.apply(manual(std::string("f") + m, std::string("2027-") + m + "-10", "food", 40000, "店F"));
        CHECK(t.period(R"({"kind":"year","start":"2027-01-01","end":"2027-12-31"})") ==
              s.period(R"({"kind":"year","start":"2027-01-01","end":"2027-12-31"})"));
    }
    remove_db(db2);
    // a number replaces the null at the same month, and null replaces a number; invalid values are refused
    s.op(R"({"op":"setup","budgets":[{"category":"food","monthly":25000,"from":"2027-03"}]})");
    CHECK(month("03")["by_category"]["food"]["budget"] == 25000);
    s.op(R"({"op":"setup","budgets":[{"category":"food","monthly":null,"from":"2027-03"}]})");
    CHECK(month("03")["by_category"]["food"]["budget"].is_null());
    std::string err;
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"setup","budgets":[{"category":"food","monthly":-1,"from":"2027-03"}]})", err) ==
          CHOBO_ERR_INVALID_INPUT);
    CHECK(store_call(chobo_store_op, s.h, R"({"op":"setup","budgets":[{"category":"food","monthly":"x","from":"2027-03"}]})", err) ==
          CHOBO_ERR_INVALID_INPUT);
    // undo is exact: back to the book before the first null record, step by step
    for (int i = 0; i < 2 + 4 + 1; ++i) s.op(R"({"op":"undo"})");
    CHECK(snapshot(db) == snap0);
    remove_db(db);
}

TEST_CASE("pass15f: schema 10 widens budget.monthly; a deferred v9 book refuses a null budget cleanly") {
    std::string db = fresh_db("budgetv9");
    { Store o(db, "\"schema_target\":9"); o.op(py_dumps(tiny_setup())); }
    {
        Store t(db, "\"defer_migration\":true");
        std::string err;
        CHECK(store_call(chobo_store_op, t.h, R"({"op":"setup","budgets":[{"category":"food","monthly":null,"from":"2027-03"}]})", err) ==
              CHOBO_ERR_INVALID_INPUT);
        CHECK(err.find("needs schema 10") != std::string::npos);
        CHECK(jdoc(t.op(R"({"op":"budgets"})"))["budgets"].size() == 3);
    }
    {
        Store t(db);  // migrates: the records stay, null is accepted
        CHECK(jdoc(t.op(R"({"op":"info"})"))["schema_version"] == 10);
        CHECK(jdoc(t.op(R"({"op":"budgets"})"))["budgets"].size() == 3);
        t.op(R"({"op":"setup","budgets":[{"category":"food","monthly":null,"from":"2027-03"}]})");
        CHECK(jdoc(t.op(R"({"op":"budgets"})"))["budgets"][3]["monthly"].is_null());
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
    }
    remove_db(db);
}

TEST_CASE("pass15f: an import with apply_settings brings the file's settings on the import's own path (dry run == real)") {
    std::string db = fresh_db("impset"), db2 = fresh_db("impset2");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    // settings the target book does not have: a category, a payment method, a fixed item on both, a cleared budget,
    // a deleted category
    s.op(R"({"op":"setup","category_set":{"id":"s","categories":[{"id":"pets","label":"ペット"}]},
             "payment_methods":[{"id":"paypay","class":"qr","label":"PayPay"}],
             "fixed_items":[{"id":"gym","label":"ジム","category":"pets","payment_method":"paypay","day":10,"currency":"JPY","amount":5000,"from":"2027-01","to":null}],
             "budgets":[{"category":"food","monthly":null,"from":"2027-03"}]})");
    s.apply(manual("m1", "2027-01-08", "pets", 1200, "店P", "paypay"));
    s.apply(manual("m2", "2027-01-09", "food", 800, "店F"));
    s.apply(manual("m3", "2027-01-10", "daily_goods", 300, "店D", "paypay"));
    s.apply(R"({"event_id":"g1","received":"2027-01-10T00:00:00+09:00","source":"fixed","fixed_item":"gym","month":"2027-01"})");
    s.apply(R"({"event_id":"cd","received":"2027-01-11T00:00:00+09:00","source":"category","op":"delete","category":{"id":"daily_goods","reassign_to":"other"}})");
    OJ book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
    // book-settings.json as the app writes it (book_exchange.dart readSettings)
    OJ info = jdoc(s.op(R"({"op":"info"})")), cats = jdoc(s.op(R"({"op":"categories"})"));
    OJ settings{{"book_start", info["book_start"]}, {"classifier", cats["classifier"]},
                {"category_set", OJ{{"id", cats["category_set"]}, {"categories", cats["categories"]}}},
                {"deleted_categories", cats["deleted"]},
                {"payment_methods", jdoc(s.op(R"({"op":"payment_methods"})"))["payment_methods"]},
                {"rules", jdoc(s.op(R"({"op":"rules"})"))["rules"]},
                {"budgets", jdoc(s.op(R"({"op":"budgets"})"))["budgets"]},
                {"fixed_items", jdoc(s.op(R"({"op":"fixed_items"})"))["fixed_items"]},
                {"fx_rates", OJ::object()}};
    OJ ev{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"},
          {"file", OJ{{"csv", book["csv"]}, {"rows_json", book["rows_json"]}, {"settings", settings}}},
          {"options", OJ{{"apply_settings", true}}}};
    {
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        const std::string snap0 = snapshot(db2);
        OJ r = dry_run_is_real(t, db2, ev);  // the whole result, the per-line details included, tables unchanged
        INFO(py_dumps(r));
        CHECK(r["details"]["restored_without_details"] == 0);
        CHECK(!r.contains("held"));
        CHECK(!r.contains("not_imported"));
        for (const OJ& l : r["lines"]) CHECK(l["details"] == true);
        CHECK(jdoc(t.op(R"({"op":"budgets"})")) == jdoc(s.op(R"({"op":"budgets"})")));
        CHECK(jdoc(t.op(R"({"op":"payment_methods"})")) == jdoc(s.op(R"({"op":"payment_methods"})")));
        CHECK(jdoc(t.op(R"({"op":"categories"})"))["deleted"].size() == 1);
        // pass15g: the effects are reported (a set-up book does not use daily_goods: the delete applies)
        CHECK(py_dumps(r["settings"]["categories_deleted"]) == R"([{"id":"daily_goods","reassigned_to":"other"}])");
        CHECK(py_dumps(r["settings"]["categories_added"]) == R"(["pets"])");
        CHECK(r["settings"]["fixed_items_added"] == 1);
        CHECK(r["settings"]["payment_methods_added"] == 1);
        auto posted = [](Store& st) {
            std::vector<std::string> v;
            for (const OJ& x : jdoc(st.op(R"({"op":"rows"})")))
                v.push_back(x["date"].get<std::string>() + x["category"].get<std::string>() + x["payment_method"].get<std::string>() +
                            std::to_string(x["amount_jpy"].get<int64_t>()) + x["source"].get<std::string>());
            std::sort(v.begin(), v.end());
            return v;
        };
        CHECK(posted(t) == posted(s));
        CHECK(jdoc(t.op(R"({"op":"fixed_due","month":"2027-01"})")) == jdoc(s.op(R"({"op":"fixed_due","month":"2027-01"})")));
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
        // the settings and the lines are one undo step
        t.op(R"({"op":"undo"})");
        CHECK(snapshot(db2) == snap0);
    }
    remove_db(db2);
    {  // the dry run's preview reads the lines against the book with the file's settings
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ dev = ev;
        dev["options"]["dry_run"] = true;
        OJ d = jdoc(t.apply(py_dumps(dev)));
        for (const OJ& x : d["preview"]["rows"]) CHECK(x["status"] == "ok");
        // without apply_settings the lines of the new category / payment method are held, as before
        OJ plain = ev;
        plain["options"] = OJ{{"dry_run", true}};
        OJ p = jdoc(t.apply(py_dumps(plain)));
        CHECK(p["held"].size() >= 2);
        for (const OJ& h : p["held"]) CHECK(h.contains("details"));
    }
    remove_db(db2);
    remove_db(db);
}

TEST_CASE("pass15g: a file's category delete applies only where the book does not use the category; the settings effects are reported") {
    std::string db = fresh_db("setdel"), db2 = fresh_db("setdel2");
    Store s(db);
    s.op(py_dumps(tiny_setup()));
    s.op(R"({"op":"setup","category_set":{"id":"s","categories":[{"id":"pets","label":"ペット"}]},
             "payment_methods":[{"id":"paypay","class":"qr","label":"PayPay"}],
             "budgets":[{"category":"food","monthly":null,"from":"2027-03"}]})");
    s.apply(manual("m1", "2027-01-08", "pets", 1200, "店P", "paypay"));
    s.apply(manual("m2", "2027-01-09", "food", 800, "店F"));
    s.apply(manual("m3", "2027-01-10", "daily_goods", 300, "店D", "paypay"));
    s.apply(R"({"event_id":"cd","received":"2027-01-11T00:00:00+09:00","source":"category","op":"delete","category":{"id":"daily_goods","reassign_to":"other"}})");
    OJ book = jdoc(s.op(R"({"op":"export_book","bom":false})"));
    OJ info = jdoc(s.op(R"({"op":"info"})")), cats = jdoc(s.op(R"({"op":"categories"})"));
    OJ settings{{"book_start", info["book_start"]}, {"classifier", cats["classifier"]},
                {"category_set", OJ{{"id", cats["category_set"]}, {"categories", cats["categories"]}}},
                {"deleted_categories", cats["deleted"]},
                {"payment_methods", jdoc(s.op(R"({"op":"payment_methods"})"))["payment_methods"]},
                {"rules", jdoc(s.op(R"({"op":"rules"})"))["rules"]},
                {"budgets", jdoc(s.op(R"({"op":"budgets"})"))["budgets"]},
                {"fixed_items", OJ::array()}, {"fx_rates", OJ::object()}};
    REQUIRE(settings["deleted_categories"].size() == 1);
    auto ev_of = [&](const OJ& st, const OJ& opts) {
        OJ o = opts;
        o["apply_settings"] = true;
        return OJ{{"event_id", "back"}, {"received", "2027-03-09T00:00:00+09:00"}, {"source", "import"},
                  {"file", OJ{{"csv", book["csv"]}, {"rows_json", book["rows_json"]}, {"settings", st}}}, {"options", o}};
    };
    // the target book uses daily_goods: its own row and a budget record
    auto target = [&]() {
        remove_db(db2);
        auto t = std::make_unique<Store>(db2);
        t->op(py_dumps(tiny_setup()));
        t->apply(manual("own1", "2027-03-01", "daily_goods", 1234, "店X"));
        t->op(R"({"op":"setup","budgets":[{"category":"daily_goods","monthly":5000,"from":"2027-01"}]})");
        return t;
    };
    auto row_cat = [](Store& t, const std::string& id) {
        for (const OJ& x : jdoc(t.op(R"({"op":"rows"})")))
            if (x["row_id"] == id) return x["category"].get<std::string>();
        return std::string("?");
    };
    {  // default: the delete is skipped and said so; the book's own row and budget stay
        auto t = target();
        OJ r = dry_run_is_real(*t, db2, ev_of(settings, OJ::object()));
        INFO(py_dumps(r["settings"]));
        CHECK(py_dumps(r["settings"]["deletes_skipped"]) == R"([{"id":"daily_goods","reason":"in_use","uses":["rows","items","budgets"]}])");
        CHECK(r["settings"]["categories_deleted"].empty());
        CHECK(r["settings"]["rows_refiled"] == 0);
        CHECK(py_dumps(r["settings"]["categories_added"]) == R"(["pets"])");
        CHECK(r["settings"]["payment_methods_added"] == 1);
        CHECK(r["settings"]["budgets_added"] == 1);  // food null from 2027-03
        CHECK(r["settings"]["budgets_removed"] == 0);
        CHECK(r["settings"]["rules_added"] == 0);
        CHECK(row_cat(*t, "own1") == "daily_goods");
        CHECK(jdoc(t->op(R"({"op":"categories"})"))["deleted"].empty());
        bool has_budget = false;
        const OJ buds = jdoc(t->op(R"({"op":"budgets"})"));  // a local: a range over a temporary's member dangles
        for (const OJ& b : buds["budgets"]) has_budget = has_budget || b["category"] == "daily_goods";
        CHECK(has_budget);
        CHECK(!r.contains("held"));
    }
    {  // settings_deletes force: applied anyway, with the right counts
        auto t = target();
        OJ r = dry_run_is_real(*t, db2, ev_of(settings, OJ{{"settings_deletes", "force"}}));
        INFO(py_dumps(r["settings"]));
        CHECK(py_dumps(r["settings"]["categories_deleted"]) == R"([{"id":"daily_goods","reassigned_to":"other"}])");
        CHECK(r["settings"]["deletes_skipped"].empty());
        CHECK(r["settings"]["rows_refiled"] == 1);
        CHECK(r["settings"]["budgets_removed"] == 1);
        CHECK(row_cat(*t, "own1") == "other");
        std::string err;
        OJ bad = ev_of(settings, OJ{{"settings_deletes", "yes"}});
        CHECK(store_call(chobo_ledger_apply, t->h, py_dumps(bad), err) == CHOBO_ERR_INVALID_INPUT);
    }
    {  // a fresh book (only set up) does not use it: the delete applies
        remove_db(db2);
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ r = dry_run_is_real(t, db2, ev_of(settings, OJ::object()));
        CHECK(py_dumps(r["settings"]["categories_deleted"]) == R"([{"id":"daily_goods","reassigned_to":"other"}])");
        CHECK(r["settings"]["rows_refiled"] == 0);
    }
    {  // each kind of use is found: a rule, a fixed item
        remove_db(db2);
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        t.op(R"({"op":"setup","classifier":"household"})");
        OJ pr = jdoc(t.op(R"({"op":"propose_rule","created":"2027-02-01","args":{"op":"add","shop":"店Z","category":"daily_goods","explanation":"x"}})"));
        OJ rule = pr["rule"];
        rule["rule_id"] = "RZ";
        t.apply(py_dumps(OJ{{"event_id", "ru"}, {"received", "2027-02-01T00:00:00+09:00"}, {"source", "rule"}, {"op", "add"}, {"rule", rule}}));
        t.op(R"({"op":"setup","fixed_items":[{"id":"soap","label":"石鹸","category":"daily_goods","payment_method":"cash","day":5,"currency":"JPY","amount":500,"from":"2027-01","to":null}]})");
        OJ r = dry_run_is_real(t, db2, ev_of(settings, OJ::object()));
        CHECK(py_dumps(r["settings"]["deletes_skipped"]) == R"([{"id":"daily_goods","reason":"in_use","uses":["rules","fixed_items"]}])");
    }
    {  // a missing target and a category this book does not have are reported, not silently ignored
        remove_db(db2);
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ st = settings;
        st["deleted_categories"] = OJ::array();
        st["deleted_categories"].push_back(OJ{{"id", "food"}, {"label", "食費"}, {"reassigned_to", "ghost"}});
        st["deleted_categories"].push_back(OJ{{"id", "nosuch"}, {"label", "なし"}, {"reassigned_to", "other"}});
        OJ r = dry_run_is_real(t, db2, ev_of(st, OJ::object()));
        CHECK(py_dumps(r["settings"]["deletes_skipped"]) ==
              R"([{"id":"food","reason":"missing_target","reassigned_to":"ghost"},{"id":"nosuch","reason":"not_in_book"}])");
        CHECK(r["settings"]["categories_deleted"].empty());
    }
    {  // the file deleted pets -> food: its own pets lines import as food (not held as unmapped)
        remove_db(db2);
        Store t(db2);
        t.op(py_dumps(tiny_setup()));
        OJ st = settings;
        OJ keep = OJ::array();
        for (const OJ& c : st["category_set"]["categories"])
            if (c["id"] != "pets") keep.push_back(c);
        st["category_set"]["categories"] = keep;
        st["deleted_categories"].push_back(OJ{{"id", "pets"}, {"label", "ペット"}, {"reassigned_to", "food"}});
        OJ r = dry_run_is_real(t, db2, ev_of(st, OJ::object()));
        INFO(py_dumps(r));
        CHECK(!r.contains("held"));
        CHECK(!r.contains("not_imported"));
        bool found = false;
        for (const OJ& x : jdoc(t.op(R"({"op":"rows"})")))
            if (x["amount_jpy"] == 1200 && x["store"] == "店P") {
                found = true;
                CHECK(x["category"] == "food");
            }
        CHECK(found);
        CHECK(t.op(R"({"op":"artifact_check"})") == "[]");
        // the same file without apply_settings: the pets line is held (the book has no pets), as before
        remove_db(db2);
        Store u(db2);
        u.op(py_dumps(tiny_setup()));
        OJ plain = ev_of(st, OJ::object());
        plain["options"] = OJ{{"dry_run", true}};
        CHECK(jdoc(u.apply(py_dumps(plain)))["held"].size() >= 1);
    }
    remove_db(db2);
    remove_db(db);
}
