#include "llm/requests.h"

#include "util/embedded.h"
#include "dates/civil.h"
#include "util/pyhelp.h"

#include <map>

namespace chobo::llm {

const OJ& requests_spec() {
    static const OJ s = OJ::parse(embedded::llm_requests_json());
    return s;
}

namespace {

OJ base_payload(OJ messages, int64_t max_tokens) {
    const OJ& r = requests_spec().at("request");
    return {{"model", r.at("model")},
            {"messages", std::move(messages)},
            {"temperature", r.at("temperature")},
            {"seed", r.at("seed")},
            {"max_tokens", max_tokens},
            {"chat_template_kwargs", {{"enable_thinking", r.at("enable_thinking")}}}};
}

std::string ocr_text(const OJ& lines) {  // extract_suite.ocr_text: "\n".join(line["text"])
    if (lines.is_string()) return lines.get<std::string>();
    std::string out;
    bool first = true;
    if (!lines.is_array()) throw PyError("TypeError", "OCR lines must be a list or a string");
    for (const auto& l : lines) {
        if (!first) out += "\n";
        first = false;
        if (l.is_object() && !l.contains("text")) throw PyError("KeyError", "text");
        const OJ& t = l.is_object() ? l.at("text") : l;
        if (!t.is_string()) throw PyError("TypeError", "OCR line text must be a string");
        out += t.get<std::string>();
    }
    return out;
}

}  // namespace

OJ extract_payload(const OJ& ocr_lines, const std::string& date_mode) {
    const OJ& e = requests_spec().at("extract");
    if (!e.at("system").contains(date_mode)) throw PyError("ValueError", "unknown date mode: " + date_mode);
    OJ messages = OJ::array({{{"role", "system"}, {"content", e.at("system").at(date_mode)}},
                           {{"role", "user"}, {"content", e.at("user_prefix").get<std::string>() + ocr_text(ocr_lines)}}});
    OJ p = base_payload(std::move(messages), e.at("max_tokens").get<int64_t>());
    const OJ& schema = e.at("schema").at(date_mode);
    p["response_format"] = {{"type", "json_schema"},
                            {"json_schema", {{"name", schema.value("title", "output")}, {"strict", true}, {"schema", schema}}}};
    return p;
}

namespace {
const OJ& named_template(const std::string& name) {
    static const OJ household = OJ::parse(embedded::llm_household_chat_json());
    if (name == "household") return household;
    throw PyError("ValueError", "unknown request template: " + name);
}
void replace_all(std::string& s, const std::string& from, const std::string& to) {
    for (size_t at = s.find(from); at != std::string::npos; at = s.find(from, at + to.size())) s.replace(at, from.size(), to);
}
// "$CATEGORY_IDS" (a whole value) -> the id list; "$CATEGORY_LIST" inside strings -> "id=label, ..."
OJ fill(const OJ& v, const OJ& ids, const std::string& list) {
    if (v.is_string()) {
        if (v.get<std::string>() == "$CATEGORY_IDS") return ids;
        std::string s = v.get<std::string>();
        replace_all(s, "$CATEGORY_LIST", list);
        return s;
    }
    if (v.is_array()) {  // "$CATEGORY_IDS" as an element: the ids spliced in (e.g. ["$CATEGORY_IDS", "new"])
        OJ out = OJ::array();
        for (const auto& x : v) {
            if (x.is_string() && x.get<std::string>() == "$CATEGORY_IDS")
                for (const auto& id : ids) out.push_back(id);
            else
                out.push_back(fill(x, ids, list));
        }
        return out;
    }
    if (v.is_object()) {
        OJ out = OJ::object();
        for (const auto& [k, x] : v.items()) out[k] = fill(x, ids, list);
        return out;
    }
    return v;
}
}  // namespace

OJ template_payload(const OJ& turn, bool prefix_only) {
    const OJ& tv = turn.at("template");
    const OJ& t = tv.is_string() ? named_template(tv.get<std::string>()) : tv;
    if (!t.is_object()) throw PyError("TypeError", "template must be a name or an object");
    const OJ cats = turn.value("categories", OJ::array());
    if (!cats.is_array() || cats.empty()) throw PyError("ValueError", "categories: a non-empty list of {id, label}");
    OJ ids = OJ::array();
    std::string list;
    for (const auto& c : cats) {
        ids.push_back(c.at("id"));
        list += (list.empty() ? "" : ", ") + c.at("id").get<std::string>() + "=" + c.value("label", c.at("id").get<std::string>());
    }
    std::string system = t.at("system").get<std::string>();
    replace_all(system, "$CATEGORY_LIST", list);
    if (turn.value("strict", true)) system += t.value("strict_prompt", std::string());
    OJ msgs = OJ::array({{{"role", "system"}, {"content", system}}});
    if (!prefix_only) {
        const OJ& in = turn.at("messages");
        if (!in.is_array()) throw PyError("TypeError", "messages must be a list");
        long last_user = -1;
        for (size_t i = 0; i < in.size(); ++i) {
            if (in[i].value("role", "") == "system") throw PyError("ValueError", "messages: the template gives the system message");
            if (in[i].value("role", "") == "user") last_user = long(i);
        }
        const bool norm = turn.value("normalize_user_digits", false);
        for (size_t i = 0; i < in.size(); ++i) {
            OJ m = in[i];
            if (norm && m.value("role", "") == "user" && m.contains("content") && m["content"].is_string())
                m["content"] = halfwidth_digits(m["content"].get<std::string>());
            if (long(i) == last_user && turn.contains("today") && t.contains("user_prefix")) {
                static const char* kDays[] = {"Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"};
                civil::Date d = civil::from_iso(J(turn.at("today").get<std::string>()));
                std::string prefix = t.at("user_prefix").get<std::string>();
                replace_all(prefix, "{today}", turn.at("today").get<std::string>());
                replace_all(prefix, "{weekday}", kDays[(d.ordinal() + 6) % 7]);
                // reply language hint: "reply_language" picks an entry of the template's reply_hints; absent,
                // not a string or unknown -> "" (the prompt is then byte-identical to the one without the field)
                std::string hint;
                const OJ lang = turn.value("reply_language", OJ());
                if (lang.is_string() && t.contains("reply_hints") && t.at("reply_hints").contains(lang.get<std::string>()))
                    hint = t.at("reply_hints").at(lang.get<std::string>()).get<std::string>();
                replace_all(prefix, "{reply_hint}", hint);
                m["content"] = prefix + m.value("content", std::string());
            }
            msgs.push_back(std::move(m));
        }
    }
    OJ p = base_payload(std::move(msgs), turn.value("max_tokens", t.value("max_tokens", int64_t(512))));
    p["tools"] = fill(t.at("tools"), ids, list);
    OJ choice = turn.contains("tool_choice") ? turn.at("tool_choice") : t.value("tool_choice", OJ());
    if (!choice.is_null()) p["tool_choice"] = choice;
    if (turn.contains("tool_opener")) p["tool_opener"] = turn.at("tool_opener");
    if (turn.contains("tool_call_recovery")) p["tool_call_recovery"] = turn.at("tool_call_recovery");
    // guard "find_before_edit" (template field "guards"): propose_row_edit may be called only after a find_rows
    // result; answering a find_rows result directly, only when it holds exactly one row (several rows: ask;
    // none: say so; many: never edit from chat). After a user message the user may have picked a row.
    const OJ guards = t.value("guards", OJ::array());
    if (!prefix_only && std::find(guards.begin(), guards.end(), "find_before_edit") != guards.end()) {
        const OJ& in = turn.at("messages");
        std::map<std::string, std::string> call_name;  // tool_call_id -> name
        bool found_any = false, allow = false;
        for (const auto& m : in) {
            if (m.value("role", "") == "assistant" && m.contains("tool_calls") && m["tool_calls"].is_array())
                for (const auto& c : m["tool_calls"])
                    if (c.contains("id") && c.contains("function")) call_name[c["id"].get<std::string>()] = c["function"].value("name", "");
            if (m.value("role", "") == "tool") {
                const std::string id = m.value("tool_call_id", std::string());
                const std::string name = m.value("name", call_name.count(id) ? call_name[id] : std::string());
                if (name == "find_rows") {
                    found_any = true;
                    OJ r = OJ::parse(m.value("content", std::string("{}")), nullptr, false);
                    const bool one = r.is_object() && r.contains("rows") && r["rows"].is_array() && r["rows"].size() == 1 &&
                                     r.value("total_matches", int64_t(1)) == 1;
                    allow = one;
                }
            }
            if (m.value("role", "") == "user" && found_any) allow = true;  // the user answered after seeing rows
        }
        if (!allow) {
            OJ names = OJ::array();
            for (const auto& tool : p["tools"])
                if (tool["function"]["name"] != "propose_row_edit") names.push_back(tool["function"]["name"]);
            p["chobo_grammar_tools"] = names;
        }
    }
    return p;
}

// normalize_user_digits (experiment): full-width digits, commas and the yen sign typed by the user become their
// NFKC forms ("１，２００" -> "1,200", "￥" -> "¥"); nothing else changes (shop names keep their letters and kana)
std::string halfwidth_digits(const std::string& s) {
    std::string out;
    for (size_t i = 0; i < s.size();) {
        // U+FF10..U+FF19 = EF BC 90..99, U+FF0C = EF BC 8C, U+FFE5 = EF BF A5
        if (i + 2 < s.size() && uint8_t(s[i]) == 0xEF && uint8_t(s[i + 1]) == 0xBC && uint8_t(s[i + 2]) >= 0x90 && uint8_t(s[i + 2]) <= 0x99) {
            out.push_back(char('0' + (uint8_t(s[i + 2]) - 0x90)));
            i += 3;
        } else if (i + 2 < s.size() && uint8_t(s[i]) == 0xEF && uint8_t(s[i + 1]) == 0xBC && uint8_t(s[i + 2]) == 0x8C) {
            out.push_back(',');
            i += 3;
        } else if (i + 2 < s.size() && uint8_t(s[i]) == 0xEF && uint8_t(s[i + 1]) == 0xBF && uint8_t(s[i + 2]) == 0xA5) {
            out += "\xC2\xA5";
            i += 3;
        } else {
            out.push_back(s[i++]);
        }
    }
    return out;
}

J template_calls(const OJ& turn, const J& tool_calls) {
    const OJ& tv = turn.at("template");
    const OJ& t = tv.is_string() ? named_template(tv.get<std::string>()) : tv;
    const OJ drop = t.value("result_drop", OJ::object());
    if (drop.empty()) return tool_calls;
    J out = J::array();
    for (J c : tool_calls) {
        const std::string name = c.value("name", "");
        if (drop.contains(name)) {
            OJ args = OJ::parse(c.value("arguments", std::string("{}")), nullptr, false);
            if (args.is_object()) {
                for (const auto& [k, v] : drop.at(name).items())
                    if (args.contains(k) && args[k] == v) args.erase(k);
                c["arguments"] = args.dump();
            }
        }
        out.push_back(c);
    }
    return out;
}

OJ chat_payload(const OJ& messages, bool strict, const OJ& tools, const OJ& tool_choice) {
    const OJ& c = requests_spec().at("chat");
    if (!messages.is_array()) throw PyError("TypeError", "messages must be a list");
    OJ msgs = OJ::array();
    for (const auto& m : messages) {
        OJ x = m;
        if (strict && m.is_object() && m.value("role", "") == "system")
            x["content"] = m.at("content").get<std::string>() + c.at("strict_prompt").get<std::string>();
        msgs.push_back(std::move(x));
    }
    OJ p = base_payload(std::move(msgs), c.at("max_tokens").get<int64_t>());
    if (!tools.is_null() && !tools.is_array()) throw PyError("TypeError", "tools must be a list");
    p["tools"] = tools.is_null() ? c.at("tools") : tools;
    const OJ& choice = tools.is_null() && tool_choice.is_null() ? c.at("tool_choice") : tool_choice;
    if (!choice.is_null()) p["tool_choice"] = choice;
    return p;
}

}  // namespace chobo::llm
