// Unicode facts as the Python reference sees them (Python 3.12, unicodedata 15.0.0), from the
// embedded data/unicode/ucd.txt (tools/spec/gen_ucd.py). Strings are UTF-32 (one element per
// code point, like Python `str` indexing).
#pragma once

#include <string>
#include <string_view>

namespace chobo::uc {

using u32 = std::u32string;
using u32v = std::u32string_view;

bool utf8_to_u32(std::string_view in, u32& out);   // false on ill-formed UTF-8 (or surrogates)
std::string to_utf8(u32v s);

u32 nfkc(u32v s);                 // unicodedata.normalize("NFKC", s)
u32 nfc(u32v s);                  // unicodedata.normalize("NFC", s) (passwords of the export container)
int decimal_value(char32_t c);    // str.isdecimal -> 0..9, else -1   (re `\d`, int())
bool is_decimal(char32_t c);
bool is_digit(char32_t c);        // str.isdigit
bool is_space(char32_t c);        // str.isspace (re `\s`, str.strip())
bool is_alpha(char32_t c);        // str.isalpha
u32 strip(u32v s);                // str.strip()
std::string unicode_version();

}  // namespace chobo::uc
