#include "regex/pyre.h"

#include <algorithm>
#include <utility>

#include "unicode/ucd.h"

namespace chobo::pyre {

long Regex::step_budget = 5'000'000;

namespace {

struct SyntaxError : std::runtime_error {
    explicit SyntaxError(const std::string& m) : std::runtime_error("pyre: " + m) {}
};

// Non-owning reference to a continuation `bool(long)`.
class Cont {
public:
    template <class F>
    Cont(F& f) : obj_(&f), fn_([](void* o, long i) { return (*static_cast<F*>(o))(i); }) {}  // NOLINT
    bool operator()(long i) const { return fn_(obj_, i); }

private:
    void* obj_;
    bool (*fn_)(void*, long);
};

}  // namespace

bool Regex::CharSet::test(char32_t c) const {
    bool in = false;
    for (auto& r : ranges)
        if (c >= r.first && c <= r.second) { in = true; break; }
    if (!in && digit && uc::is_decimal(c)) in = true;
    if (!in && ndigit && !uc::is_decimal(c)) in = true;
    if (!in && space && uc::is_space(c)) in = true;
    if (!in && nspace && !uc::is_space(c)) in = true;
    if (!in && !fold_extra.empty() && std::binary_search(fold_extra.begin(), fold_extra.end(), c)) in = true;
    return in != negated;
}

// ---------------------------------------------------------------- parser

namespace {

struct Parser {
    std::u32string_view p;
    size_t i = 0;
    bool icase;
    const FoldTable* fold;
    std::vector<Regex::Node>& nodes;
    std::vector<Regex::CharSet>& sets;
    int& ngroups;
    std::vector<std::string>& names;
    bool ascii_word = false;

    bool eof() const { return i >= p.size(); }
    char32_t peek() const { return p[i]; }

    int add(Regex::Node n) {
        nodes.push_back(std::move(n));
        return int(nodes.size() - 1);
    }

    void apply_fold(Regex::CharSet& cs) {
        if (!icase) return;
        std::u32string extra;
        for (char32_t L = 'A'; L <= 'z'; ++L) {
            if (!((L >= 'A' && L <= 'Z') || (L >= 'a' && L <= 'z'))) continue;
            Regex::CharSet raw = cs;
            raw.negated = false;
            raw.fold_extra.clear();
            if (!raw.test(L)) continue;
            if (!fold) throw SyntaxError("re.I needs a fold table");
            extra += fold->sets[L];
        }
        std::sort(extra.begin(), extra.end());
        extra.erase(std::unique(extra.begin(), extra.end()), extra.end());
        cs.fold_extra = extra;
    }

    int charnode(Regex::CharSet cs) {
        apply_fold(cs);
        sets.push_back(std::move(cs));
        Regex::Node n;
        n.k = Regex::K::Char;
        n.cs = int(sets.size() - 1);
        return add(n);
    }

    int literal(char32_t c) {
        Regex::CharSet cs;
        cs.ranges.push_back({c, c});
        return charnode(cs);
    }

    int alt() {
        std::vector<int> branches{seq()};
        while (!eof() && peek() == U'|') {
            ++i;
            branches.push_back(seq());
        }
        if (branches.size() == 1) return branches[0];
        Regex::Node n;
        n.k = Regex::K::Alt;
        n.kids = std::move(branches);
        return add(n);
    }

    int seq() {
        Regex::Node n;
        n.k = Regex::K::Seq;
        while (!eof() && peek() != U'|' && peek() != U')') n.kids.push_back(quantified(atom()));
        return add(n);
    }

    bool read_int(long& v) {
        size_t s = i;
        v = 0;
        while (!eof() && peek() >= U'0' && peek() <= U'9') v = v * 10 + long(p[i++] - U'0');
        return i > s;
    }

    int quantified(int a) {
        while (!eof()) {
            long mn, mx;
            char32_t c = peek();
            size_t save = i;
            if (c == U'?') { mn = 0; mx = 1; ++i; }
            else if (c == U'*') { mn = 0; mx = -1; ++i; }
            else if (c == U'+') { mn = 1; mx = -1; ++i; }
            else if (c == U'{') {
                ++i;
                long lo = 0, hi = -1;
                bool has_lo = read_int(lo);
                if (!eof() && peek() == U'}') {
                    if (!has_lo) { i = save; return a; }
                    hi = lo;
                    ++i;
                } else if (!eof() && peek() == U',') {
                    ++i;
                    long h;
                    if (read_int(h)) hi = h;
                    if (eof() || peek() != U'}') { i = save; return a; }
                    ++i;
                } else { i = save; return a; }  // literal '{' (Python treats it so)
                mn = lo;
                mx = hi;
            } else return a;
            Regex::Node n;
            n.k = Regex::K::Repeat;
            n.min = mn;
            n.max = mx < 0 ? long(1) << 40 : mx;
            n.kids = {a};
            if (!eof() && peek() == U'?') { n.greedy = false; ++i; }
            if (!eof() && peek() == U'+') throw SyntaxError("possessive quantifier");
            a = add(n);
        }
        return a;
    }

    void class_escape(Regex::CharSet& cs, char32_t& lit, bool& is_lit) {
        char32_t e = p[i++];
        is_lit = false;
        switch (e) {
            case U'd': cs.digit = true; return;
            case U'D': cs.ndigit = true; return;
            case U's': cs.space = true; return;
            case U'S': cs.nspace = true; return;
            case U'n': lit = U'\n'; break;
            case U't': lit = U'\t'; break;
            case U'r': lit = U'\r'; break;
            case U'f': lit = U'\f'; break;
            case U'v': lit = U'\v'; break;
            default:
                if ((e >= U'a' && e <= U'z') || (e >= U'A' && e <= U'Z') || (e >= U'0' && e <= U'9'))
                    throw SyntaxError("unsupported escape in class");
                lit = e;
        }
        is_lit = true;
    }

    int cls() {
        Regex::CharSet cs;
        if (!eof() && peek() == U'^') { cs.negated = true; ++i; }
        bool first = true;
        while (true) {
            if (eof()) throw SyntaxError("unterminated class");
            char32_t c = p[i];
            if (c == U']' && !first) { ++i; break; }
            first = false;
            char32_t lo;
            bool is_lit = true;
            if (c == U'\\') { ++i; class_escape(cs, lo, is_lit); }
            else { lo = c; ++i; }
            if (!is_lit) continue;
            if (i + 1 < p.size() && p[i] == U'-' && p[i + 1] != U']') {
                ++i;
                char32_t hi;
                bool hl = true;
                if (p[i] == U'\\') { ++i; class_escape(cs, hi, hl); }
                else hi = p[i++];
                if (!hl) throw SyntaxError("bad range");
                if (hi < lo) throw SyntaxError("bad range order");
                cs.ranges.push_back({lo, hi});
            } else cs.ranges.push_back({lo, lo});
        }
        return charnode(cs);
    }

    int atom() {
        char32_t c = p[i++];
        switch (c) {
            case U'(': return group();
            case U'[': return cls();
            case U'.': { Regex::Node n; n.k = Regex::K::Any; return add(n); }
            case U'$': { Regex::Node n; n.k = Regex::K::End; return add(n); }
            case U'^': { Regex::Node n; n.k = Regex::K::Begin; return add(n); }
            case U'*': case U'+': case U'?': throw SyntaxError("nothing to repeat");
            case U'\\': {
                if (eof()) throw SyntaxError("trailing backslash");
                char32_t e = p[i++];
                if (e >= U'1' && e <= U'9') {
                    Regex::Node n;
                    n.k = Regex::K::Backref;
                    n.group = int(e - U'0');
                    if (icase) throw SyntaxError("backreference under re.I not supported");
                    if (n.group > ngroups) throw SyntaxError("bad backreference");
                    return add(n);
                }
                Regex::CharSet cs;
                switch (e) {
                    case U'd': cs.digit = true; return charnode(cs);
                    case U'D': cs.ndigit = true; return charnode(cs);
                    case U's': cs.space = true; return charnode(cs);
                    case U'S': cs.nspace = true; return charnode(cs);
                    case U'n': return literal(U'\n');
                    case U't': return literal(U'\t');
                    case U'b': case U'B': {
                        if (!ascii_word) throw SyntaxError("\\b needs re.ASCII");
                        Regex::Node n;
                        n.k = Regex::K::WordB;
                        n.neg = e == U'B';
                        return add(n);
                    }
                    default:
                        if ((e >= U'a' && e <= U'z') || (e >= U'A' && e <= U'Z') || (e >= U'0' && e <= U'9'))
                            throw SyntaxError("unsupported escape");
                        return literal(e);
                }
            }
            default: return literal(c);
        }
    }

    int group() {
        Regex::Node n;
        if (!eof() && peek() == U'?') {
            ++i;
            char32_t t = p[i++];
            if (t == U':') {
                int a = alt();
                expect_close();
                return a;
            }
            if (t == U'=' || t == U'!') {
                n.k = Regex::K::Ahead;
                n.neg = t == U'!';
            } else if (t == U'<' && (p[i] == U'=' || p[i] == U'!')) {
                n.k = Regex::K::Behind;
                n.neg = p[i] == U'!';
                ++i;
            } else if (t == U'P' && p[i] == U'<') {
                ++i;
                std::string name;
                while (!eof() && peek() != U'>') name.push_back(char(p[i++]));
                ++i;
                n.k = Regex::K::Group;
                n.group = ++ngroups;
                names.resize(size_t(ngroups) + 1);
                names[size_t(n.group)] = name;
            } else throw SyntaxError("unsupported group type");
        } else {
            n.k = Regex::K::Group;
            n.group = ++ngroups;
            names.resize(size_t(ngroups) + 1);
        }
        int a = alt();
        expect_close();
        n.kids = {a};
        if (n.k == Regex::K::Behind) n.width = width(a);
        return add(n);
    }

    void expect_close() {
        if (eof() || peek() != U')') throw SyntaxError("missing )");
        ++i;
    }

    long width(int idx) {
        const Regex::Node& n = nodes[size_t(idx)];
        switch (n.k) {
            case Regex::K::Char: case Regex::K::Any: return 1;
            case Regex::K::Seq: { long w = 0; for (int k : n.kids) w += width(k); return w; }
            case Regex::K::Alt: {
                long w = width(n.kids[0]);
                for (int k : n.kids)
                    if (width(k) != w) throw SyntaxError("look-behind requires fixed-width pattern");
                return w;
            }
            case Regex::K::Repeat:
                if (n.min != n.max) throw SyntaxError("look-behind requires fixed-width pattern");
                return n.min * width(n.kids[0]);
            case Regex::K::Group: return width(n.kids[0]);
            case Regex::K::Ahead: case Regex::K::Behind: case Regex::K::End: case Regex::K::Begin: case Regex::K::WordB: return 0;
            default: throw SyntaxError("look-behind requires fixed-width pattern");
        }
    }
};

}  // namespace

Regex::Regex(std::u32string_view pattern, bool ignorecase, const FoldTable* fold) : Regex(pattern, ignorecase, fold, false) {}

Regex::Regex(std::u32string_view pattern, bool ignorecase, const FoldTable* fold, bool ascii_word) {
    names_.resize(1);
    Parser ps{pattern, 0, ignorecase, fold, nodes_, sets_, ngroups_, names_, ascii_word};
    root_ = ps.alt();
    if (!ps.eof()) throw SyntaxError("unbalanced )");
    names_.resize(size_t(ngroups_) + 1);
}

int Regex::group_index(std::string_view name) const {
    for (size_t g = 1; g < names_.size(); ++g)
        if (names_[g] == name) return int(g);
    return -1;
}

std::string_view Regex::group_name(int index) const {
    return index > 0 && size_t(index) < names_.size() ? std::string_view(names_[size_t(index)]) : std::string_view();
}

// ---------------------------------------------------------------- matcher

struct Exec {
    const Regex& re;
    const char32_t* s;
    long n;
    std::vector<long> caps;
    int lastindex = -1;
    long steps = 0;

    void tick() {
        if (++steps > Regex::step_budget) throw LimitExceeded();
    }

    bool single(const Regex::Node& nd, long i) const {
        if (i >= n) return false;
        if (nd.k == Regex::K::Any) return s[i] != U'\n';
        return re.sets_[size_t(nd.cs)].test(s[i]);
    }

    bool m(int idx, long i, Cont k) {
        tick();
        const Regex::Node& nd = re.nodes_[size_t(idx)];
        switch (nd.k) {
            case Regex::K::Char:
            case Regex::K::Any:
                return single(nd, i) && k(i + 1);
            case Regex::K::Seq:
                return seq(nd, 0, i, k);
            case Regex::K::Alt: {
                for (int kid : nd.kids) {
                    auto saved = caps;
                    int sl = lastindex;
                    if (m(kid, i, k)) return true;
                    caps = std::move(saved);
                    lastindex = sl;
                }
                return false;
            }
            case Regex::K::Repeat: {
                const Regex::Node& child = re.nodes_[size_t(nd.kids[0])];
                if (child.k == Regex::K::Char || child.k == Regex::K::Any) {
                    long c = 0;
                    while (c < nd.max && single(child, i + c)) { ++c; tick(); }
                    if (c < nd.min) return false;
                    if (nd.greedy) {
                        for (long j = c; j >= nd.min; --j)
                            if (k(i + j)) return true;
                    } else {
                        for (long j = nd.min; j <= c; ++j)
                            if (k(i + j)) return true;
                    }
                    return false;
                }
                return rep(nd, 0, i, k);
            }
            case Regex::K::Group: {
                int g = nd.group;
                auto next = [&](long j) {
                    long ps = caps[size_t(2 * g)], pe = caps[size_t(2 * g + 1)];
                    int pl = lastindex;
                    caps[size_t(2 * g)] = i;
                    caps[size_t(2 * g + 1)] = j;
                    lastindex = g;
                    if (k(j)) return true;
                    caps[size_t(2 * g)] = ps;
                    caps[size_t(2 * g + 1)] = pe;
                    lastindex = pl;
                    return false;
                };
                return m(nd.kids[0], i, Cont(next));
            }
            case Regex::K::Backref: {
                long gs = caps[size_t(2 * nd.group)], ge = caps[size_t(2 * nd.group + 1)];
                if (gs < 0) return false;
                long len = ge - gs;
                if (i + len > n) return false;
                for (long q = 0; q < len; ++q)
                    if (s[i + q] != s[gs + q]) return false;
                return k(i + len);
            }
            case Regex::K::Ahead: {
                auto acc = [](long) { return true; };
                if (nd.neg) {
                    auto saved = caps;
                    int sl = lastindex;
                    bool r = m(nd.kids[0], i, Cont(acc));
                    caps = std::move(saved);
                    lastindex = sl;
                    return !r && k(i);
                }
                return m(nd.kids[0], i, Cont(acc)) && k(i);
            }
            case Regex::K::Behind: {
                bool r = false;
                auto saved = caps;
                int sl = lastindex;
                if (i - nd.width >= 0) {
                    auto acc = [&](long j) { return j == i; };
                    r = m(nd.kids[0], i - nd.width, Cont(acc));
                }
                if (nd.neg) {
                    caps = std::move(saved);
                    lastindex = sl;
                    return !r && k(i);
                }
                return r && k(i);
            }
            case Regex::K::End:
                return (i == n || (i + 1 == n && s[i] == U'\n')) && k(i);
            case Regex::K::Begin:
                return i == 0 && k(i);
            case Regex::K::WordB: {  // re.ASCII: \w = [A-Za-z0-9_]
                auto w = [](char32_t c) { return c == U'_' || (c >= U'0' && c <= U'9') || (c >= U'a' && c <= U'z') || (c >= U'A' && c <= U'Z'); };
                bool a = i > 0 && w(s[size_t(i - 1)]), b = i < n && w(s[size_t(i)]);
                return ((a != b) != nd.neg) && k(i);
            }
        }
        return false;
    }

    bool seq(const Regex::Node& nd, size_t idx, long i, Cont k) {
        if (idx == nd.kids.size()) return k(i);
        auto next = [&](long j) { return seq(nd, idx + 1, j, k); };
        return m(nd.kids[idx], i, Cont(next));
    }

    bool rep(const Regex::Node& nd, long count, long i, Cont k) {
        tick();
        auto more = [&]() {
            if (count >= nd.max) return false;
            auto next = [&](long j) {
                if (j == i && count >= nd.min) return false;  // no progress: stop iterating
                return rep(nd, count + 1, j, k);
            };
            auto saved = caps;
            int sl = lastindex;
            if (m(nd.kids[0], i, Cont(next))) return true;
            caps = std::move(saved);
            lastindex = sl;
            return false;
        };
        if (nd.greedy) {
            if (more()) return true;
            return count >= nd.min && k(i);
        }
        if (count >= nd.min && k(i)) return true;
        return more();
    }
};

// mode: 0 search, 1 match, 2 fullmatch
bool Regex::run(std::u32string_view s, Match& mt, size_t start, size_t endpos, int mode, bool must_advance) const {
    if (endpos == npos || endpos > s.size()) endpos = s.size();
    Exec ex{*this, s.data(), long(endpos), {}, -1, 0};
    for (long st = long(start); st <= long(endpos); ++st) {
        ex.caps.assign(size_t(2 * (ngroups_ + 1)), -1);
        ex.lastindex = -1;
        long found = -1;
        bool adv = must_advance && st == long(start);
        auto fin = [&](long j) {
            if (mode == 2 && j != long(endpos)) return false;
            if (adv && j == st) return false;
            found = j;
            return true;
        };
        if (ex.m(root_, st, Cont(fin))) {
            ex.caps[0] = st;
            ex.caps[1] = found;
            mt.caps = ex.caps;
            mt.lastindex = ex.lastindex;
            return true;
        }
        if (mode != 0) return false;
    }
    return false;
}

bool Regex::search(std::u32string_view s, Match& m, size_t pos, size_t endpos) const {
    return pos <= s.size() && run(s, m, pos, endpos, 0, false);
}
bool Regex::match(std::u32string_view s, Match& m, size_t pos, size_t endpos) const {
    return pos <= s.size() && run(s, m, pos, endpos, 1, false);
}
bool Regex::fullmatch(std::u32string_view s, Match& m, size_t pos, size_t endpos) const {
    return pos <= s.size() && run(s, m, pos, endpos, 2, false);
}

std::vector<Match> Regex::finditer(std::u32string_view s) const {
    std::vector<Match> out;
    size_t pos = 0;
    bool must_advance = false;
    while (pos <= s.size()) {
        Match m;
        if (!run(s, m, pos, npos, 0, must_advance)) break;
        must_advance = m.end() == m.start();
        pos = size_t(m.end());
        out.push_back(std::move(m));
    }
    return out;
}

std::u32string Regex::sub_empty(std::u32string_view s) const {
    std::u32string out;
    size_t last = 0;
    for (const Match& m : finditer(s)) {
        out.append(s.substr(last, size_t(m.start()) - last));
        last = size_t(m.end());
    }
    out.append(s.substr(last));
    return out;
}

std::u32string Regex::sub(std::u32string_view s, std::u32string_view repl) const {
    std::u32string out;
    size_t last = 0;
    for (const Match& m : finditer(s)) {
        out.append(s.substr(last, size_t(m.start()) - last));
        for (size_t i = 0; i < repl.size(); ++i) {
            if (repl[i] != U'\\') {
                out.push_back(repl[i]);
                continue;
            }
            if (i + 1 >= repl.size() || repl[i + 1] < U'1' || repl[i + 1] > U'9')
                throw std::runtime_error("pyre: unsupported replacement template");
            int g = int(repl[++i] - U'0');
            if (g > ngroups_) throw std::runtime_error("pyre: invalid group reference");
            if (m.has(g)) out.append(s.substr(size_t(m.start(g)), size_t(m.end(g) - m.start(g))));
        }
        last = size_t(m.end());
    }
    out.append(s.substr(last));
    return out;
}

std::vector<std::u32string> Regex::findall(std::u32string_view s) const {
    if (ngroups_ > 1) throw std::runtime_error("pyre: findall with several groups");
    std::vector<std::u32string> out;
    for (const Match& m : finditer(s)) out.push_back(m.str(s, ngroups_ == 1 ? 1 : 0));
    return out;
}

}  // namespace chobo::pyre
