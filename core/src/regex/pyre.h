// pyre: a small backtracking regex engine with Python `re` semantics (str patterns), for the
// subset of syntax the reference's patterns use. Why not std::regex / RE2 / PCRE2:
//  - std::regex: ECMAScript, no lookbehind, byte/char based, slow; RE2: no lookaround and no
//    backreferences (both used by the reference); PCRE2: close, but its \d, \s and caseless
//    rules differ from Python's (\s and \x1c-\x1f, caseless i/ı/İ, K/K, s/ſ) and every
//    difference would have to be patched in the pattern text.
//  - The reference's semantics are those of a backtracking engine (leftmost match, ordered
//    alternation, greedy quantifiers), so the same algorithm gives the same spans by construction.
// Strings are UTF-32 (code point indexing, like Python str). Character classes use the Unicode
// facts of Python 3.12 (unicode/ucd.h): \d = str.isdecimal, \s = str.isspace. Case-insensitive
// matching (re.I) uses the per-letter equivalence sets measured from Python's `re` (FoldTable).
// Supported: literals, ., [...] with ranges / negation / \d \s \D \S, \d \s \D \S, escapes,
// (...), (?:...), (?P<name>...), (?=...), (?!...), (?<=...), (?<!...) (fixed width),
// ? * + {m} {m,} {m,n} {,n} (greedy and lazy), |, ^, $ (Python: end, or before a final \n),
// backreferences \1-\9, and \b \B with re.ASCII (ascii_word). Anything else is rejected when the pattern is compiled.
#pragma once

#include <array>
#include <cstdint>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace chobo::pyre {

// For each ASCII letter: the code points it matches under re.IGNORECASE (including itself).
struct FoldTable {
    std::array<std::u32string, 128> sets;
};

struct LimitExceeded : std::runtime_error {
    LimitExceeded() : std::runtime_error("regex step budget exceeded") {}
};

struct Match {
    std::vector<long> caps;  // 2 per group, group 0 = whole match; -1 = unset
    int lastindex = -1;
    long start(int g = 0) const { return caps[size_t(2 * g)]; }
    long end(int g = 0) const { return caps[size_t(2 * g + 1)]; }
    bool has(int g) const { return caps[size_t(2 * g)] >= 0; }
    std::u32string str(std::u32string_view s, int g = 0) const {
        return has(g) ? std::u32string(s.substr(size_t(start(g)), size_t(end(g) - start(g)))) : std::u32string();
    }
};

class Regex {
public:
    Regex() = default;
    Regex(std::u32string_view pattern, bool ignorecase, const FoldTable* fold);
    // ascii_word: Python's re.ASCII for \b / \B (word = [A-Za-z0-9_]); without it \b is rejected.
    Regex(std::u32string_view pattern, bool ignorecase, const FoldTable* fold, bool ascii_word);

    // Python pattern.search(s, pos, endpos) / match / fullmatch. endpos = npos: len(s).
    bool search(std::u32string_view s, Match& m, size_t pos = 0, size_t endpos = npos) const;
    bool match(std::u32string_view s, Match& m, size_t pos = 0, size_t endpos = npos) const;
    bool fullmatch(std::u32string_view s, Match& m, size_t pos = 0, size_t endpos = npos) const;
    std::vector<Match> finditer(std::u32string_view s) const;
    std::u32string sub_empty(std::u32string_view s) const;  // pattern.sub("", s)
    // pattern.sub(repl, s) for a template made of literal text and \1..\9 group references (an
    // unmatched group gives ""); other escapes in the template are rejected.
    std::u32string sub(std::u32string_view s, std::u32string_view repl) const;
    // pattern.findall(s): group 1 of every match when the pattern has exactly one group, else the
    // whole match (patterns with two or more groups: use finditer).
    std::vector<std::u32string> findall(std::u32string_view s) const;
    bool search(std::u32string_view s) const {
        Match m;
        return search(s, m);
    }

    int groups() const { return ngroups_; }
    int group_index(std::string_view name) const;  // -1 if absent
    std::string_view group_name(int index) const;   // "" if unnamed

    static constexpr size_t npos = size_t(-1);
    static long step_budget;  // per call; LimitExceeded when exceeded

    struct CharSet {
        std::vector<std::pair<char32_t, char32_t>> ranges;
        bool digit = false, ndigit = false, space = false, nspace = false;
        bool negated = false;
        std::u32string fold_extra;  // sorted: extra code points matched under re.I
        bool test(char32_t c) const;
    };
    enum class K : uint8_t { Char, Any, Seq, Alt, Repeat, Group, Backref, Ahead, Behind, End, Begin, WordB };
    struct Node {
        K k{};
        int cs = -1;
        std::vector<int> kids;
        long min = 0, max = 0;
        bool greedy = true, neg = false;
        int group = 0;
        long width = 0;
    };

private:
    friend struct Exec;
    std::vector<Node> nodes_;
    std::vector<CharSet> sets_;
    int root_ = -1;
    int ngroups_ = 0;
    std::vector<std::string> names_;  // index = group number
    bool run(std::u32string_view s, Match& m, size_t start, size_t endpos, int mode, bool must_advance) const;
};

}  // namespace chobo::pyre
