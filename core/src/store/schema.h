#pragma once

#include <functional>

#include "store/db.h"

namespace chobo::store {

int schema_latest();
// The undo journal's triggers off / on again (a migration's data step is not an undo action; journaling it would only
// cost time: the migration runs in one transaction, so a crash leaves the old version).
void set_undo_journal(Db& db, bool on);
int schema_version(Db& db);
// Forward-only: applies every migration from the file's version up to `target` (0 = latest). `after(n)` runs inside
// the transaction of the step to version n, after its schema change (the ledger's data steps).
void migrate(Db& db, int target = 0, const std::function<void(int)>& after = nullptr);

}  // namespace chobo::store
