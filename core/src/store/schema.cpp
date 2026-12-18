// Schema and forward migrations. PRAGMA user_version is the schema version; every migration runs in
// one transaction, and the undo triggers are regenerated from the live column lists afterwards.
#include "store/schema.h"

#include <vector>

#include "chobo.h"

namespace chobo::store {
namespace {

// v1: the household book.
const char* kV1 = R"SQL(
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE currency(code TEXT PRIMARY KEY, minor_digits INTEGER NOT NULL CHECK(minor_digits BETWEEN 0 AND 4));
CREATE TABLE category_set(id TEXT PRIMARY KEY, label TEXT NOT NULL DEFAULT '');
CREATE TABLE category(
  set_id TEXT NOT NULL REFERENCES category_set(id), id TEXT NOT NULL, label TEXT NOT NULL, ord INTEGER NOT NULL,
  PRIMARY KEY(set_id, id));
CREATE TABLE payment_method(
  id TEXT PRIMARY KEY, class TEXT NOT NULL, label TEXT NOT NULL, brand TEXT, name TEXT, ord INTEGER NOT NULL);
CREATE TABLE fx_rate(
  currency TEXT NOT NULL, month TEXT NOT NULL, rate TEXT NOT NULL,   -- exact decimal text, JPY per unit
  PRIMARY KEY(currency, month));
CREATE TABLE budget(
  set_id TEXT NOT NULL, category TEXT NOT NULL, from_month TEXT NOT NULL, monthly INTEGER NOT NULL CHECK(monthly >= 0),
  PRIMARY KEY(set_id, category, from_month), FOREIGN KEY(set_id, category) REFERENCES category(set_id, id));
CREATE TABLE fixed_item(
  id TEXT PRIMARY KEY, label TEXT NOT NULL, set_id TEXT NOT NULL, category TEXT NOT NULL, payment_method TEXT NOT NULL,
  day INTEGER NOT NULL CHECK(day BETWEEN 1 AND 31), currency TEXT NOT NULL, amount_minor INTEGER NOT NULL,
  from_month TEXT NOT NULL, to_month TEXT, ord INTEGER NOT NULL,
  FOREIGN KEY(set_id, category) REFERENCES category(set_id, id));
-- one intake = one event (receipt, manual entry, import file, import line, fixed item month)
CREATE TABLE intake(
  key TEXT PRIMARY KEY, seq INTEGER NOT NULL UNIQUE, event_id TEXT NOT NULL, line INTEGER,
  kind TEXT NOT NULL CHECK(kind IN ('purchase','file','file_line')),
  source TEXT NOT NULL CHECK(source IN ('receipt','manual','import','fixed','screenshot')),
  received TEXT NOT NULL, purchase_date TEXT, purchase_day INTEGER, count_date TEXT,
  outcome TEXT NOT NULL CHECK(outcome IN ('added','rejected_same_file','rejected_same_receipt','flagged_possible_duplicate')),
  duplicate_of TEXT, decision TEXT CHECK(decision IN ('keep','delete','replace')),
  in_ledger INTEGER NOT NULL DEFAULT 0, total INTEGER, store_key TEXT NOT NULL DEFAULT '',
  file_sha256 TEXT, receipt_key TEXT,
  rid_shop TEXT, rid_datetime TEXT, rid_total INTEGER, rid_number TEXT);   -- receipt identity by content (v1.1)
CREATE INDEX intake_match ON intake(store_key, total, purchase_day) WHERE kind = 'purchase';
CREATE INDEX intake_count ON intake(count_date);
CREATE INDEX intake_event ON intake(event_id);
CREATE TABLE import_file(sha256 TEXT PRIMARY KEY, intake_key TEXT NOT NULL REFERENCES intake(key), file_id TEXT, name TEXT);
CREATE TABLE receipt_seen(content_key TEXT PRIMARY KEY, intake_key TEXT NOT NULL REFERENCES intake(key));
CREATE TABLE log_row(
  row_id TEXT PRIMARY KEY, purchase_id TEXT NOT NULL, intake_key TEXT NOT NULL REFERENCES intake(key),
  source TEXT NOT NULL CHECK(source IN ('receipt','manual','import','fixed','screenshot')),
  date TEXT NOT NULL, set_id TEXT NOT NULL, category TEXT NOT NULL,
  currency TEXT NOT NULL REFERENCES currency(code), amount_minor INTEGER NOT NULL, amount_jpy INTEGER NOT NULL,
  fx_rate TEXT, payment_method TEXT NOT NULL,
  store TEXT NOT NULL, store_key TEXT NOT NULL, claim INTEGER NOT NULL CHECK(claim IN (0,1)), note TEXT NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('pending','posted')),
  -- held: waiting for the user's decision on a possible duplicate (counts nowhere);
  -- live: in the ledger; discarded: the user deleted the duplicate; deleted: removed later (undoable)
  state TEXT NOT NULL CHECK(state IN ('held','live','discarded','deleted')),
  flag TEXT CHECK(flag IN ('possible_duplicate')), file_sha256 TEXT,
  ord INTEGER NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT,
  FOREIGN KEY(set_id, category) REFERENCES category(set_id, id));
CREATE INDEX log_row_date ON log_row(state, date);
CREATE INDEX log_row_intake ON log_row(intake_key);
CREATE TABLE payment_part(
  row_id TEXT NOT NULL REFERENCES log_row(row_id), idx INTEGER NOT NULL, method TEXT NOT NULL, amount INTEGER NOT NULL,
  PRIMARY KEY(row_id, idx));
CREATE TABLE row_link(
  row_id TEXT NOT NULL REFERENCES log_row(row_id), idx INTEGER NOT NULL,
  type TEXT NOT NULL CHECK(type IN ('same_purchase','refund_of','replaces')), target TEXT NOT NULL,
  PRIMARY KEY(row_id, idx));
CREATE INDEX row_link_target ON row_link(target);
CREATE TABLE fixed_actual(
  item_id TEXT NOT NULL REFERENCES fixed_item(id), month TEXT NOT NULL, row_id TEXT NOT NULL REFERENCES log_row(row_id),
  PRIMARY KEY(item_id, month));
-- undo journal: one action per user-level call; undo_log holds the inverse SQL written by triggers
CREATE TABLE undo_action(id INTEGER PRIMARY KEY, label TEXT NOT NULL, at TEXT);
CREATE TABLE undo_log(seq INTEGER PRIMARY KEY, action INTEGER, sql TEXT NOT NULL);
CREATE INDEX undo_log_action ON undo_log(action);
INSERT INTO currency(code, minor_digits) VALUES
  ('JPY',0),('USD',2),('EUR',2),('GBP',2),('CNY',2),('KRW',0),('TWD',2),('HKD',2),('AUD',2),('CAD',2),
  ('SGD',2),('THB',2),('CHF',2),('NZD',2),('PHP',2),('VND',0);
)SQL";

// v2: prepared for v1.1 (screenshots and re-photographed receipts): perceptual image hash on the
// intake and a shop alias table (romanised <-> Japanese names). Nothing in v1 writes them yet.
const char* kV2 = R"SQL(
ALTER TABLE intake ADD COLUMN image_phash TEXT;
CREATE TABLE shop_alias(alias_key TEXT PRIMARY KEY, store_key TEXT NOT NULL, origin TEXT NOT NULL DEFAULT 'user');
)SQL";

// v3: tolerant imports. A line whose category or payment-method label is not in the book's sets is held
// here (parsed values + the unmapped labels) until the user maps the labels (op import_resolve).
const char* kV3 = R"SQL(
CREATE TABLE import_hold(
  key TEXT PRIMARY KEY, event_id TEXT NOT NULL, line INTEGER NOT NULL, received TEXT NOT NULL,
  row TEXT NOT NULL, unmapped TEXT NOT NULL, ord INTEGER NOT NULL);
)SQL";

// v4: user categories and groups, user rules, receipt classification (jev/docs/category-rules-contract.md).
// - category.parent: optional parent (any depth); category.deleted_to: set when the category is deleted
//   (the row stays as the alias deleted -> target, so ids are never reused and old labels still map);
//   category.ord stays the tree position.
// - user_rule: the rule records as given (JSON, key order kept), in book order.
// - receipt_input: the classifier input of every accepted receipt (for apply-to-past) and the
//   classification it got at arrival.
// - book_event: category and rule events (their ids share the namespace of the intake events).
const char* kV4 = R"SQL(
ALTER TABLE category ADD COLUMN parent TEXT;
ALTER TABLE category ADD COLUMN deleted_to TEXT;
CREATE TABLE user_rule(rule_id TEXT PRIMARY KEY, classifier TEXT NOT NULL, record TEXT NOT NULL, ord INTEGER NOT NULL);
CREATE TABLE receipt_input(intake_key TEXT PRIMARY KEY, input TEXT NOT NULL, classification TEXT);
CREATE TABLE book_event(
  event_id TEXT PRIMARY KEY, seq INTEGER NOT NULL, source TEXT NOT NULL, op TEXT NOT NULL, received TEXT NOT NULL,
  result TEXT NOT NULL);
)SQL";

// v5: currencies kept separate (owner ruling 2026-12-13). A foreign row posted without a rate for its month keeps
// its original amount and currency and has no yen amount: log_row.amount_jpy becomes nullable. Removing a NOT NULL
// constraint does not change the stored format, so this uses SQLite's documented in-place procedure (writable_schema
// edit of the CREATE text + schema_version bump; sqlite.org/lang_altertable.html section 7) instead of rebuilding
// the table under its foreign keys. Code in migrate().
const char* kV5 = "";

// v6 (step 1 of the artifact model, docs/store-and-periods.md "Artifacts and items"): the photo / screenshot / entry a
// purchase came from (artifact), its items and adjustments. log_row stays the ledger and becomes the materialised view
// of each artifact's per-category amounts (log_row.artifact_id; the ledger keeps them consistent). The existing
// purchases get their artifacts in the same transaction (Ledger::backfill_artifacts, the migrate hook).
const char* kV6 = R"SQL(
CREATE TABLE artifact(
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL CHECK(kind IN ('receipt_photo','screenshot','manual','import','fixed')),
  file_sha256 TEXT,
  image TEXT NOT NULL DEFAULT 'unknown' CHECK(image IN ('present','absent','unknown')),
  image_w INTEGER, image_h INTEGER, orientation,
  added_at TEXT NOT NULL, scan_date TEXT, purchase_date TEXT NOT NULL, time TEXT,
  shop TEXT NOT NULL, currency TEXT NOT NULL,
  printed_total INTEGER, tax_8 INTEGER, tax_10 INTEGER,   -- minor units of currency
  main_category TEXT NOT NULL, itemised INTEGER NOT NULL CHECK(itemised IN (0,1)),
  lines TEXT NOT NULL DEFAULT '[]',     -- JSON [{text, box?, poly?, row?, score?}], indexes stable
  sources TEXT NOT NULL DEFAULT '{}');  -- JSON {total: [line], shop: [line], date: [line]}
CREATE TABLE item(
  artifact_id TEXT NOT NULL REFERENCES artifact(id), idx INTEGER NOT NULL,
  name TEXT NOT NULL, amount INTEGER NOT NULL, qty INTEGER, tax_rate INTEGER CHECK(tax_rate IN (8,10)),
  category TEXT NOT NULL,
  origin TEXT NOT NULL CHECK(origin IN ('rule','app','user','import','fixed','migrated')),
  removed TEXT,                          -- NULL, or why the item does not count
  price_lines TEXT, name_lines TEXT,     -- JSON [line] (item_suspects sources) or NULL
  PRIMARY KEY(artifact_id, idx));
-- kind receipt: a discount / point use printed on the receipt (amount > 0 reduces, as allocate_receipt);
-- kind row_edit: a per-category correction (amount added to category) that keeps the derived parts equal to the rows
CREATE TABLE adjustment(
  artifact_id TEXT NOT NULL REFERENCES artifact(id), idx INTEGER NOT NULL,
  label TEXT NOT NULL, amount INTEGER NOT NULL, tax_rate INTEGER CHECK(tax_rate IN (8,10)), item_idx INTEGER, category TEXT,
  kind TEXT NOT NULL CHECK(kind IN ('receipt','row_edit')),
  PRIMARY KEY(artifact_id, idx));
ALTER TABLE log_row ADD COLUMN artifact_id TEXT;
CREATE INDEX log_row_artifact ON log_row(artifact_id);
)SQL";

// v7 (schema v6 step 2, 2026-12-13): adjustment kind 'unallocated', the remainder the items do not explain (docs/
// store-and-periods.md "The unallocated remainder"). Widening a CHECK keeps every stored row valid, so this uses the
// same documented in-place procedure as v5. The existing artifacts get their remainder in the same transaction
// (Ledger::backfill_unallocated, the migrate hook).
const char* kV7 = "";

// v8 (2026-12-13, duplicates stage 1, docs/store-and-periods.md "Duplicates (stage 1)"): the groups the user marked
// "separate purchases". key = the group's key (from its sorted member artifact ids), members = JSON [artifact id].
// In the undo journal, so marking a group separate is undone like any other change.
const char* kV8 = R"SQL(
CREATE TABLE dup_separate(key TEXT PRIMARY KEY, members TEXT NOT NULL, decided_at TEXT);
)SQL";

// v9 (2026-12-13, review of skip-user): no table change. Items that the v5 -> v6 migration gave origin "migrated" get
// the origin the history shows (Ledger::repair_migrated_origins, the migrate hook): a manual entry "user", an import
// line "import", a receipt "rule" / "user" against its stored arrival classification.
const char* kV9 = "";

// v10 (pass15f, owner ruling): a budget record may be "no budget from that month on": budget.monthly NULL. Dropping
// NOT NULL and widening the CHECK keeps every stored row valid: the documented in-place procedure (v5, v7).
const char* kV10 = "";

const std::vector<const char*> kMigrations = {kV1, kV2, kV3, kV4, kV5, kV6, kV7, kV8, kV9, kV10};

void migrate_v10(Db& db) {
    const int64_t sv = scalar_i64(db, "PRAGMA schema_version");
    db.exec("PRAGMA writable_schema=ON");
    db.exec("UPDATE sqlite_schema SET sql=replace(sql, 'monthly INTEGER NOT NULL CHECK(monthly >= 0)', "
            "'monthly INTEGER CHECK(monthly IS NULL OR monthly >= 0)') WHERE type='table' AND name='budget'");
    db.exec("PRAGMA schema_version=" + std::to_string(sv + 1));
    db.exec("PRAGMA writable_schema=OFF");
    if (scalar_i64(db, "SELECT count(*) FROM pragma_table_info('budget') WHERE name='monthly' AND \"notnull\"=0") != 1)
        fail_code(CHOBO_ERR_INTERNAL, "migration_failed", "schema v10: budget.monthly is still NOT NULL");
}

void migrate_v7(Db& db) {
    const int64_t sv = scalar_i64(db, "PRAGMA schema_version");
    db.exec("PRAGMA writable_schema=ON");
    db.exec("UPDATE sqlite_schema SET sql=replace(sql, 'kind IN (''receipt'',''row_edit'')', "
            "'kind IN (''receipt'',''row_edit'',''unallocated'')') WHERE type='table' AND name='adjustment'");
    db.exec("PRAGMA schema_version=" + std::to_string(sv + 1));
    db.exec("PRAGMA writable_schema=OFF");
    if (scalar_i64(db, "SELECT count(*) FROM sqlite_schema WHERE name='adjustment' AND sql LIKE '%''unallocated''%'") != 1)
        fail_code(CHOBO_ERR_INTERNAL, "migration_failed", "schema v7: adjustment.kind does not take 'unallocated'");
    // whether the photo file of an artifact is kept (op artifact_photo). Not in the undo journal: deleting a photo
    // cannot be undone, so no undo may bring the flag back.
    db.exec("CREATE TABLE artifact_photo(artifact_id TEXT PRIMARY KEY, present INTEGER NOT NULL CHECK(present IN (0,1)))");
}

void migrate_v5(Db& db) {
    const int64_t sv = scalar_i64(db, "PRAGMA schema_version");
    db.exec("PRAGMA writable_schema=ON");
    db.exec("UPDATE sqlite_schema SET sql=replace(sql, 'amount_jpy INTEGER NOT NULL', 'amount_jpy INTEGER') "
            "WHERE type='table' AND name='log_row'");
    db.exec("PRAGMA schema_version=" + std::to_string(sv + 1));
    db.exec("PRAGMA writable_schema=OFF");
    if (scalar_i64(db, "SELECT count(*) FROM pragma_table_info('log_row') WHERE name='amount_jpy' AND \"notnull\"=0") != 1)
        fail_code(CHOBO_ERR_INTERNAL, "migration_failed", "schema v5: log_row.amount_jpy is still NOT NULL");
}

// Tables whose changes the undo journal records (everything but the journal itself).
const char* kJournaled[] = {"meta", "currency", "category_set", "category", "payment_method", "fx_rate", "budget",
                            "fixed_item", "intake", "import_file", "receipt_seen", "log_row", "payment_part",
                            "row_link", "fixed_actual", "shop_alias", "import_hold", "user_rule",
                            "receipt_input", "book_event", "artifact", "item", "adjustment", "dup_separate"};

void drop_undo_triggers(Db& db) {
    for (const char* t : kJournaled) {
        const std::string T(t);
        db.exec("DROP TRIGGER IF EXISTS undo_" + T + "_i; DROP TRIGGER IF EXISTS undo_" + T + "_u; DROP TRIGGER IF EXISTS undo_" + T + "_d;");
    }
}

void install_undo_triggers(Db& db) {
    for (const char* t : kJournaled) {
        std::vector<std::string> cols;
        {
            Stmt s(db, std::string("SELECT name FROM pragma_table_info('") + t + "')");
            while (s.step()) cols.push_back(s.text(0));
        }
        if (cols.empty()) continue;  // table not present at this version
        std::string T(t);
        std::string upd, ins_cols = "rowid", ins_vals = "'||old.rowid||'";
        for (const auto& c : cols) {
            if (!upd.empty()) upd += ",";
            const std::string q = "\"" + c + "\"";
            upd += q + "='||quote(old." + q + ")||'";
            ins_cols += "," + q;
            ins_vals += ",'||quote(old." + q + ")||'";
        }
        const std::string act = "(SELECT max(id) FROM undo_action)";
        db.exec("DROP TRIGGER IF EXISTS undo_" + T + "_i; DROP TRIGGER IF EXISTS undo_" + T + "_u; DROP TRIGGER IF EXISTS undo_" + T + "_d;");
        db.exec("CREATE TRIGGER undo_" + T + "_i AFTER INSERT ON " + T + " BEGIN INSERT INTO undo_log(action, sql) VALUES(" + act +
                ", 'DELETE FROM " + T + " WHERE rowid='||new.rowid); END;");
        db.exec("CREATE TRIGGER undo_" + T + "_u AFTER UPDATE ON " + T + " BEGIN INSERT INTO undo_log(action, sql) VALUES(" + act +
                ", 'UPDATE " + T + " SET " + upd + " WHERE rowid='||old.rowid); END;");
        db.exec("CREATE TRIGGER undo_" + T + "_d BEFORE DELETE ON " + T + " BEGIN INSERT INTO undo_log(action, sql) VALUES(" + act +
                ", 'INSERT INTO " + T + "(" + ins_cols + ") VALUES(" + ins_vals + ")'); END;");
    }
}

}  // namespace

void set_undo_journal(Db& db, bool on) {
    if (on) install_undo_triggers(db);
    else drop_undo_triggers(db);
}

int schema_latest() { return int(kMigrations.size()); }

int schema_version(Db& db) { return int(scalar_i64(db, "PRAGMA user_version")); }

void migrate(Db& db, int target, const std::function<void(int)>& after) {
    if (target <= 0 || target > schema_latest()) target = schema_latest();
    int v = schema_version(db);
    if (v > schema_latest())
        fail_code(CHOBO_ERR_INVALID_INPUT, "schema_too_new",
                  "database schema " + std::to_string(v) + " is newer than this core (" + std::to_string(schema_latest()) + ")");
    while (v < target) {
        Tx tx(db);
        if (v == 4) migrate_v5(db);
        else if (v == 6) migrate_v7(db);
        else if (v == 9) migrate_v10(db);
        else db.exec(kMigrations[size_t(v)]);
        install_undo_triggers(db);
        if (after) after(v + 1);  // data steps of the migration (v6: the artifacts of existing purchases), same transaction
        db.exec("PRAGMA user_version = " + std::to_string(v + 1));
        tx.commit();
        ++v;
    }
}

}  // namespace chobo::store
