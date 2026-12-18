// Golden runner: feeds every case of one or more JSONL files to the core and requires
// byte-equal canonical output (or the same Python exception type). Same comparison as the
// Python-binding differential test, but runs under the sanitizers.
//   chobo_golden <cases.jsonl>... [--max-diffs N] [--quiet]
// A case: {"id", "source"?, "api"?, "input": {...}, "expect": "<canonical JSON>"} or {..., "error": "KeyError"};
// api: absent = chobo_dates, "tax" = chobo_tax, "check" = chobo_check(NULL, input) (op form).
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <map>
#include <string>

#include <nlohmann/json.hpp>

#include "chobo.h"

int main(int argc, char** argv) {
    int max_diffs = 20;
    bool quiet = false;
    std::vector<std::string> files;
    for (int i = 1; i < argc; ++i) {
        if (!std::strcmp(argv[i], "--max-diffs") && i + 1 < argc) max_diffs = std::atoi(argv[++i]);
        else if (!std::strcmp(argv[i], "--quiet")) quiet = true;
        else files.emplace_back(argv[i]);
    }
    chobo_t* h = nullptr;
    if (chobo_open("{}", &h) != CHOBO_OK) {
        std::cerr << "chobo_open failed: " << chobo_last_error(nullptr) << "\n";
        return 2;
    }
    std::map<std::string, std::pair<long, long>> per_source;  // cases, diffs
    long total = 0, diffs = 0;
    for (const auto& path : files) {
        std::ifstream f(path);
        if (!f) {
            std::cerr << "cannot open " << path << "\n";
            return 2;
        }
        std::string line;
        while (std::getline(f, line)) {
            if (line.empty() || line[0] == '#') continue;
            auto c = nlohmann::json::parse(line);
            std::string src = c.value("source", "cases");
            std::string input = c.at("input").dump(-1, ' ', false, nlohmann::json::error_handler_t::strict);
            char* out = nullptr;
            std::string api = c.value("api", "dates");
            int rc = api == "tax"     ? chobo_tax(h, input.c_str(), &out)
                     : api == "check" ? chobo_check(h, nullptr, input.c_str(), &out)
                                      : chobo_dates(h, input.c_str(), &out);
            std::string got;
            if (rc == CHOBO_OK) {
                got = out;
            } else {
                auto e = nlohmann::json::parse(chobo_last_error(h));
                got = "error:" + e.value("py_exception", e.value("code", "?"));
            }
            chobo_free(out);
            std::string want = c.contains("error") ? "error:" + c["error"].get<std::string>() : c.at("expect").get<std::string>();
            ++total;
            ++per_source[src].first;
            if (got != want) {
                ++diffs;
                ++per_source[src].second;
                if (diffs <= max_diffs) {
                    std::cout << "DIFF " << c.value("id", "?") << "\n  input: " << input.substr(0, 400)
                              << "\n  want:  " << want.substr(0, 600) << "\n  got:   " << got.substr(0, 600) << "\n";
                    if (rc != CHOBO_OK) std::cout << "  error: " << chobo_last_error(h) << "\n";
                }
            }
        }
    }
    chobo_close(h);
    if (!quiet || diffs)
        for (auto& [s, v] : per_source) std::cout << s << ": " << v.first << " cases, " << v.second << " differences\n";
    std::cout << "total: " << total << " cases, " << diffs << " differences\n";
    return diffs ? 1 : (total ? 0 : 3);
}
