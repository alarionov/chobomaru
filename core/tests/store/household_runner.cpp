// Replays the hand-written tiny fixture and every generated household year fixture through the C ABI:
// event outcomes, decisions, every period document (byte- and value-equal), the ledger, the period
// identities, and the CSV round trip. Prints counts and desktop timings; exit 1 on any difference.
//   chobo_household --tiny FILE --dir DIR --tmp DIR [--keep]
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <iostream>

#include "fixture_util.h"

namespace fs = std::filesystem;
using namespace storetest;

namespace {

double ms_since(std::chrono::steady_clock::time_point t) {
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t).count();
}

// Σ by_category = Σ by_payment_method = Σ by_source = total; months add up to quarters and years
int identities(Store& s, const OJ& fx, std::vector<std::string>& diffs) {
    int bad = 0;
    std::map<std::string, int64_t> month_total;
    for (const OJ& spec : fx["period_specs"]) {
        OJ d = parse_ordered(s.period(spec_json(spec)));
        int64_t t = d["total"], c = 0, p = 0, so = 0;
        for (auto& [k, v] : d["by_category"].items()) c += v["actual"].get<int64_t>();
        for (auto& [k, v] : d["by_payment_method"].items()) p += v.get<int64_t>();
        for (auto& [k, v] : d["by_source"].items()) so += v.get<int64_t>();
        if (c != t || p != t || so != t) {
            ++bad;
            diffs.push_back(spec["key"].get<std::string>() + ": identity broken");
        }
        if (spec["kind"] == "month") month_total[spec["start"].get<std::string>().substr(0, 7)] = t;
    }
    for (const OJ& spec : fx["period_specs"]) {
        if (spec["kind"] != "quarter" && spec["kind"] != "year") continue;
        std::string a = spec["start"].get<std::string>().substr(0, 7), z = spec["end"].get<std::string>().substr(0, 7);
        int64_t sum = 0;
        for (auto& [m, t] : month_total)
            if (m >= a && m <= z) sum += t;
        OJ d = parse_ordered(s.period(spec_json(spec)));
        if (sum != d["total"].get<int64_t>()) {
            ++bad;
            diffs.push_back(spec["key"].get<std::string>() + ": months do not add up");
        }
    }
    return bad;
}

// export -> import into an empty store -> period documents equal, except the fields a CSV cannot carry
int round_trip(Store& s, const OJ& fx, const std::string& path, std::vector<std::string>& diffs) {
    std::string csv = s.export_csv();
    fs::remove(path), fs::remove(path + "-wal"), fs::remove(path + "-shm");
    int bad = 0;
    {
        Store t(path);
        OJ setup = setup_doc(fx);
        setup.erase("fixed_items");
        if (fx["expected"].contains("category_set")) {  // v2: the final tree and budgets (labels of the export)
            setup["category_set"]["categories"] = fx["expected"]["category_set"];
            setup["budgets"] = fx["expected"]["budgets"];
            setup.erase("user_rules");
        }
        t.op(chobo::store::py_dumps(setup));
        OJ ev{{"event_id", "rt"}, {"received", fx["book_start"].get<std::string>() + "T00:00:00+09:00"}, {"source", "import"},
              {"file", OJ{{"file_id", "rt"}, {"name", "export.csv"}, {"csv", csv}}}};
        OJ res = parse_ordered(t.apply(chobo::store::py_dumps(ev)));
        for (const OJ& d : res["decisions_needed"]) t.decide(chobo::store::py_dumps(OJ{{"key", d["key"]}, {"decision", "keep"}}));
        if (t.export_csv() != csv) {
            ++bad;
            diffs.push_back("round trip: the re-exported CSV differs");
        }
        for (const OJ& spec : fx["period_specs"]) {
            OJ a = parse_ordered(s.period(spec_json(spec))), b = parse_ordered(t.period(spec_json(spec)));
            for (OJ* d : {&a, &b})
                for (const char* k : {"by_source", "flagged", "deleted_duplicates", "rejected", "pending"}) d->erase(k);
            if (chobo::store::py_dumps(a) != chobo::store::py_dumps(b)) {
                ++bad;
                if (diffs.size() < 40)
                    diffs.push_back("round trip " + spec["key"].get<std::string>() + ":\n  a " + chobo::store::py_dumps(a).substr(0, 900) +
                                    "\n  b " + chobo::store::py_dumps(b).substr(0, 900));
            }
        }
    }
    fs::remove(path), fs::remove(path + "-wal"), fs::remove(path + "-shm");
    return bad;
}

}  // namespace

int main(int argc, char** argv) {
    std::string tiny, dir, tmp = "/tmp";
    bool keep = false;
    std::string sync_cfg;
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--tiny" && i + 1 < argc) tiny = argv[++i];
        else if (a == "--dir" && i + 1 < argc) dir = argv[++i];
        else if (a == "--tmp" && i + 1 < argc) tmp = argv[++i];
        else if (a == "--keep") keep = true;
        else if (a == "--sync" && i + 1 < argc) sync_cfg = std::string("\"synchronous\":\"") + argv[++i] + "\"";
    }
    fs::create_directories(tmp);
    std::vector<std::string> files;
    if (!tiny.empty() && fs::exists(tiny)) files.push_back(tiny);
    else std::cout << "SKIP tiny fixture: not found at " << tiny << "\n";
    if (!dir.empty() && fs::is_directory(dir)) {
        std::vector<std::string> g;
        for (auto& e : fs::directory_iterator(dir))
            if (e.path().extension() == ".json") g.push_back(e.path().string());
        std::sort(g.begin(), g.end());
        files.insert(files.end(), g.begin(), g.end());
    } else std::cout << "SKIP generated fixtures: directory " << dir << " not found\n";

    int total_bad = 0;
    for (const auto& f : files) {
        OJ fx = parse_ordered(read_file(f));
        std::string id = fx["fixture_id"];
        std::string db = tmp + "/" + id + ".db";
        fs::remove(db), fs::remove(db + "-wal"), fs::remove(db + "-shm");
        std::vector<std::string> diffs;
        int bad = 0;
        {
            Store s(db, sync_cfg);
            s.op(chobo::store::py_dumps(setup_doc(fx)));
            ReplayStats rs = replay(s, fx);
            PeriodStats ps = compare_periods(s, fx);
            int ledger = compare_ledger(s, fx, diffs) + compare_end_state(s, fx, diffs);
            int idn = identities(s, fx, diffs);
            int rt = round_trip(s, fx, tmp + "/" + id + "-rt.db", diffs);
            // schema v6: every artifact's derived parts equal its rows after the whole replay
            const std::string chk = s.op("{\"op\":\"artifact_check\"}");
            if (chk != "[]") ++rt, diffs.push_back("artifact_check: " + chk.substr(0, 900));
            // a year document: median of 20 computations of the last year
            OJ year_spec;
            for (const OJ& spec : fx["period_specs"])
                if (spec["kind"] == "year") year_spec = spec;
            std::vector<double> t;
            for (int i = 0; i < 20; ++i) {
                auto t0 = std::chrono::steady_clock::now();
                s.period(spec_json(year_spec));
                t.push_back(ms_since(t0));
            }
            std::sort(t.begin(), t.end());
            auto t0 = std::chrono::steady_clock::now();
            for (const OJ& spec : fx["period_specs"]) s.period(spec_json(spec));
            double all_ms = ms_since(t0);
            s.op("{\"op\":\"info\"}");
            bad = rs.outcome_diffs + ps.value_diffs + ps.byte_diffs + ledger + idn + rt;
            diffs.insert(diffs.begin(), rs.diffs.begin(), rs.diffs.end());
            diffs.insert(diffs.begin(), ps.diffs.begin(), ps.diffs.end());
            std::printf("%-22s events %4d (import lines %3d, decisions %2d) outcome_diffs %d | periods %3d byte_diffs %d "
                        "value_diffs %d | ledger_diffs %d | identity_fails %d | round_trip_diffs %d\n",
                        id.c_str(), rs.events, rs.lines, rs.decisions, rs.outcome_diffs, ps.periods, ps.byte_diffs, ps.value_diffs,
                        ledger, idn, rt);
            std::printf("%-22s desktop: apply all events %.0f ms (%.2f ms/event), year doc %.2f ms (median of 20), all %d periods %.0f ms\n",
                        "", rs.apply_ms, rs.apply_ms / std::max(1, rs.events), t[t.size() / 2], ps.periods, all_ms);
        }
        {  // file size after a checkpoint (WAL folded back into the main file)
            Store s(db);
            s.op("{\"op\":\"info\"}");
        }
        std::printf("%-22s database file %.1f KiB\n", "", double(fs::file_size(db)) / 1024.0);
        for (const auto& d : diffs) std::printf("  DIFF %s\n", d.c_str());
        total_bad += bad;
        if (!keep) fs::remove(db), fs::remove(db + "-wal"), fs::remove(db + "-shm");
    }
    std::printf("%s: %zu fixtures, %d differences\n", total_bad ? "FAIL" : "OK", files.size(), total_bad);
    return total_bad ? 1 : 0;
}
