// Tolerant reading of an expense log as a spreadsheet writes it (Google Sheets / Excel CSV, or a block of
// cells cut out of a larger sheet). Pure functions: no database. The ledger maps the labels and stores
// the rows (ledger.cpp, apply_import).
//
// - Grid: rows of cells with their sheet row numbers. From CSV text or from a JSON array of rows; a
//   rectangular range ({"row", "col", "rows"?, "cols"?}, 1-based, sheet coordinates) can be cut out, so
//   a block found at any offset of a larger tab is read the same way as a whole file.
// - Header: the first non-empty row of the grid. Columns are found by NAME in any order, through the
//   aliases in data/store/import_aliases.json (NFKC, all whitespace removed before comparing).
// - Values: amounts with ¥/￥/円, thousands commas, full-width digits, (123) / -123 / △123 / ▲123 for
//   negatives; dates YYYY/MM/DD, YYYY-MM-DD, YYYY年M月D日, M/D, M月D日, D日 (the last three need the
//   default_year / default_month options), and era forms (令和…) through the dates module.
#pragma once

#include <array>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "util/pyjson.h"

namespace chobo::store::sheet {

struct GridRow {
    int line;  // sheet row number (CSV record number), 1-based
    std::vector<std::string> cells;
};
using Grid = std::vector<GridRow>;

Grid from_csv(std::string_view text);  // throws StoreError(invalid_input) on broken quoting
Grid from_cells(const J& rows);        // [[cell, ...], ...]; numbers and null are accepted as cells
// {"row": r, "col": c, "rows"?: n, "cols"?: m}: rows r..r+n-1 and columns c..c+m-1 (1-based); to the
// end when n / m are left out.
Grid take_range(const Grid& g, const J& range);

enum Field { kDate, kCategory, kAmount, kPayment, kClaim, kStore, kNote, kFieldCount };
const char* field_name(Field f);  // "date", "category", "amount", "payment_method", "claim", "store", "note"

struct Header {
    int line = 0;                         // sheet row of the header
    std::array<int, kFieldCount> col{};   // column index per field, -1 = absent
    std::array<std::string, kFieldCount> name{};  // the header text found
    std::vector<std::string> ignored;     // non-empty headers that name no field, in column order
};
// Finds the header in the first non-empty row; throws invalid_input when a required column is missing
// or a field appears twice.
Header read_header(const Grid& g, size_t& first_data_row);

std::string norm_key(std::string_view s);    // NFKC, all whitespace removed (header names)
std::string norm_label(std::string_view s);  // NFKC, outer whitespace stripped (category / payment labels)

struct DateOptions {
    std::optional<int> default_year, default_month;
    std::string scan_iso;  // the import's received date: reference for era forms
};
// ISO date, or nullopt with `why` set (a clear reason for the user).
std::optional<std::string> parse_date(std::string_view cell, const DateOptions& o, std::string& why);
// Integer yen, or nullopt with `why` set.
std::optional<int64_t> parse_amount(std::string_view cell, std::string& why);
// 請求: 1/0, TRUE/FALSE (any case), ○/×, empty = 0; nullopt otherwise.
std::optional<bool> parse_claim(std::string_view cell);

}  // namespace chobo::store::sheet
