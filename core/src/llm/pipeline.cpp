#include "llm/pipeline.h"

#include "checks/checks.h"
#include "checks/registration.h"
#include "dates/dates.h"
#include "dates/guard.h"
#include "llm/runtime.h"
#include "util/pyhelp.h"

namespace chobo::llm {

namespace {
// llama-server writes its JSON with error_handler_t::replace (common_json::dump_safe): ill-formed UTF-8
// (e.g. a reply cut inside a character) becomes U+FFFD. Same here.
J utf8_safe(const J& v) { return J::parse(v.dump(-1, ' ', false, J::error_handler_t::replace)); }
}  // namespace

namespace {
// gen_profile: {n, ms since generation start, sample_ms so far} every 50 completion tokens and at the last;
// prompt_batches_ms: one entry per decoded prompt batch
J timings_json(const TurnResult& r) {
    J prof = J::array(), batches = J::array();
    for (const auto& m : r.gen_profile) prof.push_back({{"n", m.n}, {"ms", m.ms}, {"sample_ms", m.sample_ms}});
    for (double b : r.prompt_batches_ms) batches.push_back(b);
    return {{"prompt_ms", r.prompt_ms}, {"gen_ms", r.gen_ms}, {"sample_ms", r.sample_ms}, {"decode_ms", r.decode_ms},
            {"gen_profile", prof}, {"prompt_batches_ms", batches}};
}
}  // namespace

J turn_json(const TurnResult& r) {
    return utf8_safe(J{{"content", r.content},
            {"reasoning_content", r.reasoning_content},
            {"tool_calls", r.tool_calls},
            {"finish_reason", r.finish_reason},
            {"generated_text", r.generated_text},
            {"tokens", r.tokens},
            {"usage", {{"prompt_tokens", r.prompt_tokens}, {"completion_tokens", r.completion_tokens}, {"cached_tokens", r.cached_tokens}}},
            {"timings", timings_json(r)},
            {"state_restored", r.state_restored},
            {"recovered_call", r.recovered_call},
            {"parse_error", r.parse_error.empty() ? J(nullptr) : J(r.parse_error)}});
}

J decide_receipt(const OJ& ocr_lines, const J& content, const J& opts) {
    // as extract_suite.score_receipt in the default mode (date mode "parser", prompt v3b, checks v3b)
    J lines = J::parse(ocr_lines.dump());
    J today = opts.value("today", J());
    if (!today.is_string()) throw PyError("ValueError", "missing today (the scan date)");
    J rules = opts.value("rules", J("safe"));
    J date_in = {{"op", "receipt"}, {"lines", lines}, {"scan_date", today}, {"rules", rules}};
    if (opts.contains("min_date")) date_in["min_date"] = opts.at("min_date");
    J date = dates::run_op(date_in);
    const J& res = date.at("resolution");
    J date_iso = res.at("date");
    bool flagged = date_iso.is_null();

    J pred = nullptr;
    bool json_valid = false;
    if (content.is_string()) {  // extract_suite._parse: json.loads of the reply
        pred = J::parse(content.get<std::string>(), nullptr, false);
        json_valid = !pred.is_discarded();
        if (!json_valid) pred = nullptr;
    }
    J out = {{"json_valid", json_valid}, {"date", date}, {"date_iso", date_iso}, {"date_flagged", flagged}};
    // date guard (docs/llm-runtime.md "Date guard"): flags a filled date that looks unsafe; never changes it
    {
        J date_reasons = J::array();
        const dates::GuardConfig gc = dates::guard_config(opts);
        if (flagged) {
            date_reasons.push_back(res.at("status"));  // the parser's own reason: ambiguous | conflict | none | no_year
        } else {
            J scan = opts.value("scan_date", J());  // the photo's local date (EXIF / import); else today
            if (!scan.is_string()) scan = today;
            std::vector<std::pair<long, std::string>> refs;
            for (const auto& c : res.at("survivors"))
                if (c.value("iso", J()) == date_iso && c.contains("line") && c["line"].is_number_integer())
                    refs.emplace_back(c["line"].get<long>(), c.value("text", std::string()));
            bool second_ran = false;
            J second_iso = nullptr;
            if (opts.contains("alt_ocr") && !opts.at("alt_ocr").is_null()) {
                const J& alt = opts.at("alt_ocr");
                if (!alt.is_object() || !alt.contains("lines")) throw PyError("ValueError", "alt_ocr must be {engine, lines}");
                J alt_in = {{"op", "receipt"}, {"lines", alt.at("lines")}, {"scan_date", today}, {"rules", rules}};
                if (opts.contains("min_date")) alt_in["min_date"] = opts.at("min_date");
                second_iso = dates::run_op(alt_in).at("resolution").at("date");
                second_ran = true;
            }
            for (auto& r : dates::date_guard(date_iso.get<std::string>(), civil::from_iso(scan), lines, refs, second_ran, second_iso, gc))
                date_reasons.push_back(r);
            for (const auto& r : date_reasons)
                if (r == "engines_disagree") out["alt_date"] = second_iso;
        }
        if (!date_reasons.empty()) {
            out["date_reasons"] = date_reasons;
            out["date_max_age_days"] = gc.max_age_days ? J(*gc.max_age_days) : J(nullptr);
            out["date_flagged"] = true;
        }
    }
    // registration number by code (docs/llm-runtime.md): fills a null model answer when the OCR lines hold exactly
    // one anchored candidate passing the check digit; never overrides a model answer
    J reg_source = nullptr, reg_line = nullptr, reg_cands = J::array();
    if (pred.is_object() && pred.contains("registration_number")) {
        if (!pred.at("registration_number").is_null()) {
            reg_source = "model";
        } else if (opts.value("registration_fallback", true)) {
            std::vector<std::string> ls;
            if (lines.is_string()) {
                const std::string& t = lines.get_ref<const std::string&>();
                for (size_t a = 0;;) {
                    size_t b = t.find('\n', a);
                    ls.push_back(t.substr(a, b == std::string::npos ? std::string::npos : b - a));
                    if (b == std::string::npos) break;
                    a = b + 1;
                }
            } else {
                for (const auto& l : lines) ls.push_back((l.is_object() ? l.at("text") : l).get<std::string>());
            }
            J r = checks::registration_fallback(ls);
            reg_cands = r.at("candidates");
            if (!r.at("number").is_null()) {
                pred["registration_number"] = r.at("number");
                reg_source = "code";
                reg_line = r.at("line");
            }
        }
    }
    out["registration_number_source"] = reg_source;
    out["registration_line"] = reg_line;
    out["registration_candidates"] = reg_cands;
    J reasons = J::array();
    if (pred.is_object()) {
        civil::Date t = civil::from_iso(today);
        bool in_window = !flagged && dates::min_date() <= civil::from_iso(date_iso) && civil::from_iso(date_iso) <= t;
        J copts = {{"text", lines.is_string() ? lines : J(nullptr)}, {"today", today}, {"schema", "parser"},
                   {"date_ok", flagged || in_window}};
        if (!lines.is_string()) {  // extract_suite.ocr_text
            std::string text;
            for (size_t i = 0; i < lines.size(); ++i) {
                if (i) text += "\n";
                const J& l = lines[i];
                text += (l.is_object() ? l.at("text") : l).get<std::string>();
            }
            copts["text"] = text;
        }
        J cr = checks::run_check(pred, copts);
        for (auto& [name, ok] : cr.at("checks").items())
            if (!ok.get<bool>()) reasons.push_back("check:" + name);
        out["check"] = cr;
        out["receipt"] = cr.at("data");
    } else {
        reasons.push_back(json_valid ? "not_an_object" : "invalid_json");
        out["check"] = nullptr;
        out["receipt"] = nullptr;
    }
    if (out.at("date_flagged").get<bool>()) reasons.push_back("date_flagged");
    out["reasons"] = reasons;
    out["decision"] = reasons.empty() ? "accept" : "ask";
    return out;
}

}  // namespace chobo::llm
