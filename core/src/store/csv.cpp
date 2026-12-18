#include "store/csv.h"

#include "store/db.h"

namespace chobo::store::csv {

const char* const kHeader = "日付,カテゴリ,金額,支払方法,請求,店舗,メモ";

std::vector<Record> parse(std::string_view t) {
    if (t.substr(0, 3) == "\xEF\xBB\xBF") t.remove_prefix(3);
    std::vector<Record> out;
    Record cur{1, {}};
    std::string f;
    bool quoted = false, was_quoted = false, any = false;
    auto end_field = [&] {
        cur.fields.push_back(std::move(f));
        f.clear();
        was_quoted = false;
    };
    auto end_record = [&] {
        end_field();
        int ln = cur.line;
        bool empty = cur.fields.size() == 1 && cur.fields[0].empty() && !any;
        if (!empty) out.push_back(std::move(cur));
        cur = Record{ln + 1, {}};
        any = false;
    };
    size_t i = 0;
    while (i < t.size()) {
        char c = t[i];
        if (quoted) {
            if (c == '"') {
                if (i + 1 < t.size() && t[i + 1] == '"') {
                    f.push_back('"');
                    i += 2;
                    continue;
                }
                quoted = false;
                ++i;
                continue;
            }
            f.push_back(c);
            ++i;
            continue;
        }
        if (c == '"') {
            if (!f.empty() || was_quoted) invalid("CSV line " + std::to_string(cur.line) + ": quote inside an unquoted field");
            quoted = was_quoted = any = true;
            ++i;
        } else if (c == ',') {
            end_field();
            any = true;
            ++i;
        } else if (c == '\r' && i + 1 < t.size() && t[i + 1] == '\n') {
            end_record();
            i += 2;
        } else if (c == '\n') {
            end_record();
            ++i;
        } else {
            if (was_quoted) invalid("CSV line " + std::to_string(cur.line) + ": text after a closing quote");
            f.push_back(c);
            any = true;
            ++i;
        }
    }
    if (quoted) invalid("CSV line " + std::to_string(cur.line) + ": unterminated quote");
    if (any || !f.empty()) end_record();
    return out;
}

std::string field(std::string_view s) {
    bool q = s.find_first_of(",\"\r\n") != std::string_view::npos ||
             (!s.empty() && (s.front() == ' ' || s.back() == ' ' || s.front() == '\t' || s.back() == '\t'));
    if (!q) return std::string(s);
    std::string o = "\"";
    for (char c : s) {
        if (c == '"') o += "\"\"";
        else o.push_back(c);
    }
    return o + "\"";
}

namespace {
bool formula_start(char c) { return c == '=' || c == '+' || c == '-' || c == '@' || c == '\t' || c == '\r'; }
bool needs_guard(std::string_view s) {
    if (s.empty()) return false;
    if (formula_start(s[0])) return true;
    return s[0] == '\'' && s.size() > 1 && (formula_start(s[1]) || s[1] == '\'');
}
}  // namespace

std::string escape_text(std::string_view s) { return needs_guard(s) ? "'" + std::string(s) : std::string(s); }

std::string unescape_text(std::string_view s) {
    if (s.size() > 1 && s[0] == '\'' && (formula_start(s[1]) || s[1] == '\'')) return std::string(s.substr(1));
    return std::string(s);
}

}  // namespace chobo::store::csv
