#include "fixture_util.h"

#include <chrono>
#include <set>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <stdexcept>

namespace storetest {

std::string read_file(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    if (!f) throw std::runtime_error("cannot read " + path);
    std::stringstream ss;
    ss << f.rdbuf();
    return ss.str();
}

OJ parse_ordered(const std::string& text) { return OJ::parse(text); }

std::string env_or(const char* name, const std::string& def) {
    const char* v = std::getenv(name);
    return v && *v ? v : def;
}

namespace {
std::string take(int rc, char* out, const char* what) {
    if (rc != CHOBO_OK) {
        chobo_free(out);
        throw std::runtime_error(std::string(what) + " failed (" + std::to_string(rc) + "): " + chobo_last_error(nullptr));
    }
    std::string s(out);
    chobo_free(out);
    return s;
}
}  // namespace

Store::Store(const std::string& path, const std::string& extra_cfg) {
    std::string cfg = "{\"path\":" + chobo::store::py_dumps(OJ(path)) + (extra_cfg.empty() ? "" : "," + extra_cfg) + "}";
    if (chobo_store_open(cfg.c_str(), &h) != CHOBO_OK) throw std::runtime_error(std::string("open: ") + chobo_last_error(nullptr));
}
Store::~Store() { chobo_store_close(h); }
std::string Store::op(const std::string& j) {
    char* o = nullptr;
    int rc = chobo_store_op(h, j.c_str(), &o);  // before reading o
    return take(rc, o, "op");
}
std::string Store::apply(const std::string& j) {
    char* o = nullptr;
    int rc = chobo_ledger_apply(h, j.c_str(), &o);  // before reading o
    return take(rc, o, "apply");
}
std::string Store::decide(const std::string& j) {
    char* o = nullptr;
    int rc = chobo_ledger_decide(h, j.c_str(), &o);  // before reading o
    return take(rc, o, "decide");
}
std::string Store::period(const std::string& j) {
    char* o = nullptr;
    int rc = chobo_ledger_period(h, j.c_str(), &o);  // before reading o
    return take(rc, o, "period");
}
std::string Store::export_csv(const std::string& j) {
    char* o = nullptr;
    int rc = chobo_store_export_csv(h, j.c_str(), &o);  // before reading o
    return take(rc, o, "export_csv");
}
int Store::try_apply(const std::string& j, std::string& out) {
    char* o = nullptr;
    int rc = chobo_ledger_apply(h, j.c_str(), &o);
    out = rc == CHOBO_OK ? std::string(o) : std::string(chobo_last_error(nullptr));
    chobo_free(o);
    return rc;
}

OJ setup_doc(const OJ& fx) {
    OJ s;
    s["op"] = "setup";
    for (const char* k : {"book_start", "base_currency", "category_set", "payment_methods", "budgets", "fx_rates", "fixed_items",
                          "classifier", "user_rules"})
        if (fx.contains(k)) s[k] = fx[k];
    // the fixture contract's rules (docs/store-and-periods.md "Duplicates (stage 1)"): a fixture document without these
    // keys means the same receipt is rejected and a possible duplicate held, and apply-to-past moves every listed row
    s["duplicates"] = fx.contains("duplicates") ? fx["duplicates"] : OJ("hold");
    s["rule_include_user"] = fx.contains("rule_include_user") ? fx["rule_include_user"] : OJ(true);
    return s;
}

std::string canon(const std::string& t) { return chobo::canonical_dump(J::parse(t)); }

std::string spec_json(const OJ& spec) {
    OJ s;
    for (const char* k : {"kind", "start", "end", "as_of"})
        if (spec.contains(k)) s[k] = spec[k];
    s["convert"] = true;  // the contract's documents count converted foreign rows (the core's default keeps them apart)
    return chobo::store::py_dumps(s);
}

namespace {
void note(std::vector<std::string>& v, const std::string& s) {
    if (v.size() < 40) v.push_back(s);
}
std::string str_or_null(const OJ& v) { return v.is_null() ? "null" : v.get<std::string>(); }
}  // namespace

ReplayStats replay(Store& s, const OJ& fx) {
    ReplayStats st;
    auto t0 = std::chrono::steady_clock::now();
    for (const OJ& ev : fx["events"]) {
        ++st.events;
        OJ in = ev;
        in.erase("expected");  // the core never sees the expected outcome or the user's later answer
        in.erase("user_decision");
        if (ev["source"] != "import") in.erase("rows"), in["rows"] = ev["rows"];
        else in.erase("rows");  // imports: the core reads the CSV itself
        OJ res = parse_ordered(s.apply(chobo::store::py_dumps(in)));
        const OJ& exp = ev["expected"];
        const std::string eid = ev["event_id"];
        if (ev["source"] == "category" || ev["source"] == "rule") {  // v2: compare the whole outcome document
            const OJ needed = res["decisions_needed"];
            for (const OJ& d : needed) {  // apply_to_past: the user's answer after seeing the list
                ++st.decisions;
                OJ q{{"key", d["key"]}, {"decision", ev.contains("user_decision") ? ev["user_decision"] : OJ("decline")}};
                res = parse_ordered(s.decide(chobo::store::py_dumps(q)));
                res.erase("key"), res.erase("decision");
            }
            res.erase("event_id"), res.erase("decisions_needed");
            if (chobo::store::py_dumps(res) != chobo::store::py_dumps(exp)) {
                ++st.outcome_diffs;
                note(st.diffs, eid + ": " + chobo::store::py_dumps(res) + "\n    expected " + chobo::store::py_dumps(exp));
            }
            continue;
        }
        if (exp.contains("classification")) {
            OJ got = nullptr;
            if (res.contains("classification")) {
                const OJ& r = res["classification"];
                OJ items = OJ::array();
                for (const OJ& x : r["items"])
                    items.push_back(OJ{{"index", x["index"]}, {"category", x["category"]}, {"set", x["set"]}, {"rule", x["rule"]}});
                got = OJ{{"shop_type", r["shop_type"]}, {"label", r["label"]}, {"label_rule", r["label_rule"]}, {"dominant", r["dominant"]},
                         {"amounts", r["amounts"]}, {"split", r["split"]}, {"ask", r["ask"]}, {"items", items}};
            }
            if (chobo::store::py_dumps(got) != chobo::store::py_dumps(exp["classification"])) {
                ++st.outcome_diffs;
                note(st.diffs, eid + ": classification " + chobo::store::py_dumps(got) + "\n    expected " +
                                   chobo::store::py_dumps(exp["classification"]));
            }
        }
        if (res["outcome"] != exp["outcome"] || res["duplicate_of"] != exp["duplicate_of"]) {
            ++st.outcome_diffs;
            note(st.diffs, eid + ": outcome " + res["outcome"].get<std::string>() + "/" + str_or_null(res["duplicate_of"]) +
                               " expected " + exp["outcome"].get<std::string>() + "/" + str_or_null(exp["duplicate_of"]));
        }
        // decisions, in the order the core asks for them
        std::map<std::string, std::string> wanted;  // key -> decision
        std::map<std::string, const OJ*> expected_by_key;
        if (ev["source"] == "import") {
            std::map<int64_t, const OJ*> by_line;
            for (const OJ& ir : ev["rows"]) by_line[ir["line"].get<int64_t>()] = &ir;
            const OJ& lines = res.contains("lines") ? res["lines"] : OJ::array();
            if (lines.size() != by_line.size()) {
                ++st.outcome_diffs;
                note(st.diffs, eid + ": " + std::to_string(lines.size()) + " CSV lines, expected " + std::to_string(by_line.size()));
            }
            for (const OJ& l : lines) {
                ++st.lines;
                auto it = by_line.find(l["line"].get<int64_t>());
                if (it == by_line.end()) {
                    ++st.outcome_diffs;
                    note(st.diffs, eid + ": unexpected line " + l["line"].dump());
                    continue;
                }
                const OJ& ie = (*it->second)["expected"];
                if (l["outcome"] != ie["outcome"] || l["duplicate_of"] != ie["duplicate_of"]) {
                    ++st.outcome_diffs;
                    note(st.diffs, l["key"].get<std::string>() + ": outcome " + l["outcome"].get<std::string>() + "/" +
                                       str_or_null(l["duplicate_of"]) + " expected " + ie["outcome"].get<std::string>() + "/" +
                                       str_or_null(ie["duplicate_of"]));
                }
                wanted[l["key"]] = it->second->contains("user_decision") ? (*it->second)["user_decision"].get<std::string>() : "keep";
                expected_by_key[l["key"]] = &ie;
            }
        } else {
            wanted[eid] = ev.contains("user_decision") ? ev["user_decision"].get<std::string>() : "keep";
            expected_by_key[eid] = &exp;
        }
        for (const OJ& d : res["decisions_needed"]) {
            const std::string key = d["key"];
            ++st.decisions;
            OJ q{{"key", key}, {"decision", wanted[key]}};
            OJ r = parse_ordered(s.decide(chobo::store::py_dumps(q)));
            const OJ* e = expected_by_key[key];
            if (!e || !e->contains("user_decision") || (*e)["user_decision"] != r["decision"]) {
                ++st.outcome_diffs;
                note(st.diffs, key + ": decision " + r["decision"].get<std::string>() + " not expected");
            }
        }
    }
    st.apply_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
    return st;
}

PeriodStats compare_periods(Store& s, const OJ& fx) {
    PeriodStats ps;
    for (const OJ& spec : fx["period_specs"]) {
        ++ps.periods;
        const std::string key = spec["key"];
        std::string got = s.period(spec_json(spec));
        if (!fx["expected"]["periods"].contains(key)) {
            ++ps.value_diffs, ++ps.byte_diffs;
            note(ps.diffs, key + ": no expected document");
            continue;
        }
        std::string want = chobo::store::py_dumps(fx["expected"]["periods"][key]);
        if (got != want) {
            ++ps.byte_diffs;
            if (canon(got) != canon(want)) {
                ++ps.value_diffs;
                note(ps.diffs, key + ":\n  got  " + got.substr(0, 1500) + "\n  want " + want.substr(0, 1500));
            } else note(ps.diffs, key + ": same values, different bytes (key order)");
        }
    }
    return ps;
}

int compare_ledger(Store& s, const OJ& fx, std::vector<std::string>& diffs) {
    if (!fx["expected"].contains("ledger")) return 0;
    J got = J::parse(s.op("{\"op\":\"rows\"}"));
    for (J& r : got) r.erase("file_sha256"), r.erase("artifact_id");  // a row's source file and artifact: not in the fixture's ledger
    J want = J::parse(chobo::store::py_dumps(fx["expected"]["ledger"]));
    int n = 0;
    if (got.size() != want.size()) {
        ++n;
        note(diffs, "ledger: " + std::to_string(got.size()) + " rows, expected " + std::to_string(want.size()));
    }
    for (size_t i = 0; i < std::min(got.size(), want.size()); ++i)
        if (chobo::canonical_dump(got[i]) != chobo::canonical_dump(want[i])) {
            ++n;
            note(diffs, "ledger row " + std::to_string(i) + ":\n  got  " + chobo::canonical_dump(got[i]) + "\n  want " +
                            chobo::canonical_dump(want[i]));
        }
    return n;
}


int compare_end_state(Store& s, const OJ& fx, std::vector<std::string>& diffs) {
    const OJ& e = fx["expected"];
    int bad = 0;
    auto cmp = [&](const char* what, const OJ& got, const OJ& want) {
        if (chobo::store::py_dumps(got) != chobo::store::py_dumps(want)) {
            ++bad;
            note(diffs, std::string("end state ") + what + ":\n  core " + chobo::store::py_dumps(got).substr(0, 1500) + "\n  want " +
                            chobo::store::py_dumps(want).substr(0, 1500));
        }
    };
    if (e.contains("category_set")) cmp("category_set", parse_ordered(s.op(R"({"op":"categories"})"))["categories"], e["category_set"]);
    if (e.contains("user_rules")) cmp("user_rules", parse_ordered(s.op(R"({"op":"rules"})"))["rules"], e["user_rules"]);
    if (e.contains("budgets")) cmp("budgets", parse_ordered(s.op(R"({"op":"budgets"})"))["budgets"], e["budgets"]);
    return bad;
}

}  // namespace storetest
