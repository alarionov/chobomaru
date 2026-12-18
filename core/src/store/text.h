// Text keys used by duplicate protection (docs/household-year-fixture.md section 4), with the
// Python reference's exact semantics: NFKC (unicodedata 15.0.0), `re.sub(r"\s+", "")` (str.isspace)
// and str.casefold().
#pragma once

#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace chobo::store {

std::string sha256_hex(std::string_view bytes);
// NFKC, all whitespace removed, casefold. "" for an empty / blank store.
std::string store_key(std::string_view store);
// sha256 hex of the OCR lines, each NFKC with all whitespace removed, joined with "\n".
std::string receipt_content_key(const std::vector<std::string>& ocr_lines);
std::u32string casefold(std::u32string_view s);  // str.casefold()
// A receipt line's text for export with card digits, member / point / phone numbers and the 宛名 name masked
// (mask.cpp; docs/store-and-periods.md "Export masking").
std::string mask_line(const std::string& text);
// mask_line over the lines of one receipt (a 宛名 name on the next line, a card number split over two lines)
std::vector<std::string> mask_lines(const std::vector<std::string>& lines);
// The time of purchase on a receipt: the first "H:MM" / "HH:MM" (hours 0-23, minutes 00-59, NFKC, no digit right
// before or after) in line order, as "HH:MM"; nullopt when none.
std::optional<std::string> receipt_time(const std::vector<std::string>& lines);
// A receipt number after a strict keyword (レシート / 取引 / 伝票 / 会計券 [番号|No|#|:]* digits), NFKC; nullopt when none.
std::optional<std::string> receipt_number(const std::vector<std::string>& lines);

}  // namespace chobo::store
