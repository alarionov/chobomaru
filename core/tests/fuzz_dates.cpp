// Random-input fuzzer for chobo_dates(), chobo_check() and chobo_tax() (no libFuzzer: the toolchain here is GCC). Runs under
// ASan+UBSan in the sanitizer preset. Each iteration builds an input from three generators:
// raw random bytes, structurally valid {"op": ...} documents with random date-ish text, and
// mutations of those. A watchdog aborts if one call takes longer than --hang-ms.
//   chobo_fuzz --seconds N [--seed S] [--hang-ms 5000]
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <thread>
#include <vector>

#include <nlohmann/json.hpp>

#include "chobo.h"

namespace {

const char* kFrags[] = {
    "2026", "年", "5", "月", "11", "日", "/", "-", ".", "令和", "平成", "昭和", "R", "H", "S", "元", "㋿", "Reiwa", "heisei",
    "REİWA", "reıwa", "January", "Feb", "sept", "1st", " ", "　", "\t", "(", ")", "（月）", "(Mon)", "14:30", "14時30分",
    "〜", "~", "から", "ー", "－", "ポイント", "有効期限", "前回", "領収", "返品", "キャンペーン", "まで", "'", "’", "25", "04",
    "27", "13", "12", "2025", "99", "0", "00", "２０２６", "١٢", "٣", "०", "①", "²", "𝟐", "¥", "\\", "$", "#", "%", ",", ":",
    "ﾎﾟｲﾝﾄ", "e\xcc\x81", "\xe1\x84\x80\xe1\x85\xa1", "K", "ſ", "\n", "昨日", "yesterday", "先月末", "end of last month", "29",
    "02", "31", "9999", "0001", "合計", "T1234567890123", "No.", "0469-2026-01-02-32-0157",
};
const char* kOps[] = {"receipt", "resolve", "find", "find_no_year", "parse", "convert", "line_context",
                      "relative", "parse_rules", "rules_label", "yy_window", "is_iso", "choice", "suggested", "bogus"};
const char* kRules[] = {"safe", "baseline", "all", "all-R4b", "safe+yy_reiwa", "baseline,R2", "R9", "", "-", "+safe"};

std::string rand_text(std::mt19937_64& r) {
    std::string s;
    int n = int(r() % 12);
    for (int i = 0; i < n; ++i) {
        if (r() % 8 == 0) {  // random code point
            uint32_t cp = uint32_t(r() % 0x30000);
            if (cp >= 0xD800 && cp < 0xE000) cp = 0x41;
            if (cp == 0) cp = 0x20;
            char buf[5] = {};
            if (cp < 0x80) buf[0] = char(cp);
            else if (cp < 0x800) { buf[0] = char(0xC0 | (cp >> 6)); buf[1] = char(0x80 | (cp & 0x3F)); }
            else if (cp < 0x10000) { buf[0] = char(0xE0 | (cp >> 12)); buf[1] = char(0x80 | ((cp >> 6) & 0x3F)); buf[2] = char(0x80 | (cp & 0x3F)); }
            else { buf[0] = char(0xF0 | (cp >> 18)); buf[1] = char(0x80 | ((cp >> 12) & 0x3F)); buf[2] = char(0x80 | ((cp >> 6) & 0x3F)); buf[3] = char(0x80 | (cp & 0x3F)); }
            s += buf;
        } else s += kFrags[r() % (sizeof kFrags / sizeof *kFrags)];
    }
    return s;
}

std::string rand_date(std::mt19937_64& r) {
    char b[16];
    int y = int(r() % 3 == 0 ? r() % 10001 : 2000 + r() % 40);
    std::snprintf(b, sizeof b, "%04d-%02d-%02d", y, int(r() % 13), int(r() % 32));
    return r() % 10 == 0 ? std::string("20260101") : std::string(b);
}

std::string long_line(std::mt19937_64& r) {  // pathological lengths for the backtracking engine
    const char* unit[] = {" ", "1", "1 ", "2026/", "12", "\xe3\x80\x80", "-1", "R1"};
    std::string s, u = unit[r() % 8];
    size_t n = 1 + r() % 6000;
    for (size_t i = 0; i < n; ++i) s += u;
    return s + (r() % 2 ? "x" : "");
}

nlohmann::json rand_lines(std::mt19937_64& r) {
    if (r() % 64 == 0) return nlohmann::json::array({long_line(r)});
    if (r() % 4 == 0) return rand_text(r);
    nlohmann::json a = nlohmann::json::array();
    int n = int(r() % 6);
    for (int i = 0; i < n; ++i) {
        switch (r() % 6) {
            case 0: a.push_back({{"text", rand_text(r)}}); break;
            case 1: a.push_back(int(r() % 100)); break;
            case 2: a.push_back(nullptr); break;
            default: a.push_back(rand_text(r));
        }
    }
    return a;
}

std::string structured(std::mt19937_64& r, chobo_t* h) {
    nlohmann::json in = {{"op", kOps[r() % (sizeof kOps / sizeof *kOps)]}};
    in["lines"] = rand_lines(r);
    in["text"] = r() % 5 ? nlohmann::json(rand_text(r)) : nlohmann::json(int(r() % 5));
    in["line"] = rand_text(r);
    in["scan_date"] = rand_date(r);
    in["today"] = rand_date(r);
    if (r() % 3 == 0) in["min_date"] = rand_date(r);
    in["rules"] = kRules[r() % (sizeof kRules / sizeof *kRules)];
    in["spec"] = in["rules"];
    in["annotate"] = bool(r() % 2);
    in["yy_reiwa"] = bool(r() % 2);
    if (r() % 2) {  // feed real candidates / resolutions back in
        nlohmann::json q = {{"op", "receipt"}, {"lines", rand_lines(r)}, {"scan_date", "2026-12-10"}};
        char* out = nullptr;
        if (chobo_dates(h, q.dump().c_str(), &out) == CHOBO_OK) {
            auto res = nlohmann::json::parse(out);
            in["resolution"] = res["resolution"];
            in["candidates"] = res["resolution"]["candidates"];
            if (r() % 3 == 0 && !in["candidates"].empty()) in["candidates"][0].erase("iso");
        }
        chobo_free(out);
    }
    return in.dump();
}

std::string mutate(std::string s, std::mt19937_64& r) {
    int k = 1 + int(r() % 4);
    for (int i = 0; i < k && !s.empty(); ++i) {
        size_t p = r() % s.size();
        switch (r() % 4) {
            case 0: s[p] = char(r() % 256); break;
            case 1: s.erase(p, 1 + r() % 8); break;
            case 2: s.insert(p, s.substr(r() % s.size(), r() % 16)); break;
            default: s.insert(p, 1, "{}[]\",:\\u"[r() % 10]);
        }
    }
    return s;
}

std::atomic<long> g_call_start_ms{0};
std::atomic<bool> g_done{false};
std::atomic<long> g_iter{0};

long now_ms() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

}  // namespace

// chobo_check / chobo_tax inputs: a valid answer with random corruptions, texts from fragments and long rows
nlohmann::json rand_value(std::mt19937_64& r) {
    switch (r() % 9) {
        case 0: return nullptr;
        case 1: return bool(r() % 2);
        case 2: return int64_t(r() % 2000) - 100;
        case 3: return int64_t(r() % 2 ? 1'000'000'000'000'000 : -1'000'000'000'000'000) + int64_t(r() % 3) - 1;
        case 4: return 1.5;
        case 5: return nlohmann::json::array();
        case 6: return nlohmann::json::object();
        default: return rand_text(r);
    }
}

std::string check_input(std::mt19937_64& r) {
    nlohmann::json a = nlohmann::json::parse(R"({"merchant":"店","date_text":"2026/12/01","registration_number":null,
        "items":[{"name":"パン","amount":630,"tax_rate":8},{"name":"おにぎり","amount":160,"tax_rate":8}],
        "adjustments":[{"label":"値引","amount":58,"tax_rate":8}],"subtotal_8":790,"tax_8":58,"subtotal_10":0,
        "tax_10":null,"total":790})");
    const char* keys[] = {"merchant", "date_text", "registration_number", "items", "adjustments", "subtotal_8", "tax_8",
                          "subtotal_10", "tax_10", "total", "extra"};
    for (int i = int(r() % 4); i > 0; --i) {
        std::string k = keys[r() % 11];
        if (r() % 5 == 0) a.erase(k);
        else if (r() % 3 == 0 && a.contains("items") && a["items"].is_array() && !a["items"].empty())
            a["items"][r() % a["items"].size()][r() % 2 ? "amount" : "name"] = rand_value(r);
        else a[k] = rand_value(r);
    }
    std::string text;
    for (int i = int(r() % 10); i > 0; --i) text += (r() % 16 ? rand_text(r) : long_line(r)) + "\n";
    nlohmann::json in = {{"op", r() % 8 ? "check" : "printed_amounts"}, {"answer", a}, {"text", text},
                         {"today", r() % 10 ? std::string("2026-12-10") : rand_date(r)},
                         {"schema", r() % 2 ? "model" : "parser"}, {"date_ok", r() % 3 ? nlohmann::json(nullptr) : nlohmann::json(true)}};
    return in.dump();
}

std::string tax_input(std::mt19937_64& r) {
    const char* ops[] = {"div_round", "exact_tax", "tax_for", "summarize", "x"};
    const char* modes[] = {"floor", "half_up", "ceil", "banker"};
    nlohmann::json items = nlohmann::json::array();
    for (int i = int(r() % 5); i > 0; --i) items.push_back({{"amount", rand_value(r)}, {"tax_rate", r() % 2 ? 8 : 10}});
    nlohmann::json in = {{"op", ops[r() % 5]}, {"num", rand_value(r)}, {"den", rand_value(r)}, {"subtotal", rand_value(r)},
                         {"rate", r() % 2 ? nlohmann::json(8) : rand_value(r)}, {"inclusive", bool(r() % 2)},
                         {"mode", modes[r() % 4]}, {"items", items}};
    return in.dump();
}

int main(int argc, char** argv) {
    long seconds = 10, hang_ms = 5000;
    uint64_t seed = 1;
    for (int i = 1; i + 1 < argc; i += 2) {
        if (!std::strcmp(argv[i], "--seconds")) seconds = std::atol(argv[i + 1]);
        else if (!std::strcmp(argv[i], "--seed")) seed = std::strtoull(argv[i + 1], nullptr, 10);
        else if (!std::strcmp(argv[i], "--hang-ms")) hang_ms = std::atol(argv[i + 1]);
    }
    chobo_t* h = nullptr;
    if (chobo_open(nullptr, &h) != CHOBO_OK) return 2;
    std::thread watchdog([&] {
        while (!g_done) {
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
            long st = g_call_start_ms;
            if (st && now_ms() - st > hang_ms) {
                std::fprintf(stderr, "HANG (> %ld ms) at iteration %ld, seed %llu\n", hang_ms, g_iter.load(),
                             (unsigned long long)seed);
                std::abort();
            }
        }
    });
    std::mt19937_64 r(seed);
    long end = now_ms() + seconds * 1000, n = 0, ok = 0, errs[8] = {};
    long max_ms = 0;
    while (now_ms() < end) {
        std::string in;
        int api = int(r() % 4);  // 0, 1: chobo_dates; 2: chobo_check (op form); 3: chobo_tax
        switch (r() % 3) {
            case 0: { in.resize(r() % 64); for (auto& c : in) c = char(r() % 256); break; }
            case 1: in = api == 2 ? check_input(r) : api == 3 ? tax_input(r) : structured(r, h); break;
            default: in = mutate(api == 2 ? check_input(r) : api == 3 ? tax_input(r) : structured(r, h), r);
        }
        g_iter = n;
        char* out = nullptr;
        long t0 = now_ms();
        g_call_start_ms = t0;
        int rc = api == 2 ? chobo_check(h, nullptr, in.c_str(), &out)
                 : api == 3 ? chobo_tax(h, in.c_str(), &out)
                            : chobo_dates(h, in.c_str(), &out);
        g_call_start_ms = 0;
        max_ms = std::max(max_ms, now_ms() - t0);
        if (rc == CHOBO_OK) {
            ++ok;
            if (!out) { std::fprintf(stderr, "OK without output\n"); std::abort(); }
            auto parsed = nlohmann::json::parse(out);  // output must be valid JSON
            (void)parsed;
        } else {
            if (out) { std::fprintf(stderr, "error with output\n"); std::abort(); }
            ++errs[rc & 7];
            auto err = nlohmann::json::parse(chobo_last_error(h));
            (void)err;
        }
        chobo_free(out);
        ++n;
    }
    g_done = true;
    watchdog.join();
    chobo_close(h);
    std::printf("fuzz: %ld inputs in %ld s (seed %llu): %ld ok, errors invalid_input=%ld limit=%ld internal=%ld; "
                "slowest call %ld ms\n",
                n, seconds, (unsigned long long)seed, ok, errs[CHOBO_ERR_INVALID_INPUT], errs[CHOBO_ERR_LIMIT],
                errs[CHOBO_ERR_INTERNAL], max_ms);
    return errs[CHOBO_ERR_INTERNAL] ? 1 : 0;
}
