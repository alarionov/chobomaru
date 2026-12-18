// CSV in the owner's log layout (docs/household-year-fixture.md section 3, "import"):
// header 日付,カテゴリ,金額,支払方法,請求,店舗,メモ. RFC 4180 quoting; records end with LF or CRLF.
#pragma once

#include <string>
#include <string_view>
#include <vector>

namespace chobo::store::csv {

extern const char* const kHeader;  // 日付,カテゴリ,金額,支払方法,請求,店舗,メモ
inline constexpr size_t kColumns = 7;

struct Record {
    int line;  // 1-based record number; the header is line 1
    std::vector<std::string> fields;
};

// Parses the whole text (a leading UTF-8 BOM is skipped). Empty records are skipped (their number
// is still counted). Throws StoreError(invalid_input) on an unterminated quote or a quote inside an
// unquoted field.
std::vector<Record> parse(std::string_view text);
std::string field(std::string_view s);  // quoted when it contains , " CR or LF, or leading/trailing spaces

// Formula-injection guard for TEXT cells (category, payment, store, note; never the amount column,
// whose negative numbers must stay numbers). A cell starting with = + - @ TAB or CR gets a leading
// apostrophe; so does one that already starts with an apostrophe followed by one of those or by
// another apostrophe, which makes unescape_text(escape_text(x)) == x for every x. unescape_text
// removes exactly that one apostrophe and leaves any other text (e.g. "'tis") alone.
std::string escape_text(std::string_view s);
std::string unescape_text(std::string_view s);

}  // namespace chobo::store::csv
