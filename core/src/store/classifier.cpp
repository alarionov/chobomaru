#include "store/classifier.h"

#include <algorithm>
#include <mutex>

#include "store/db.h"
#include "store/text.h"
#include "unicode/ucd.h"
#include "util/embedded.h"

namespace chobo::store::clf {
namespace {

const char* const kKinds[] = {"item_word", "item_type", "shop", "shop_type", "tax_rate", "amount"};  // rank 6 .. 1
constexpr const char* kUndecided = "?";

uc::u32 to32(const std::string& s) {
    uc::u32 u;
    if (!uc::utf8_to_u32(s, u)) invalid("text is not valid UTF-8");
    return u;
}

uc::u32 norm32(const std::string& s) {
    uc::u32 n = uc::nfkc(to32(s));
    for (auto& c : n)
        if (c >= U'A' && c <= U'Z') c += 32;
    return n;
}

bool is_int(const J& v) { return v.is_number_integer(); }

std::string str_field(const J& o, const char* k, const std::string& where) {
    auto it = o.find(k);
    if (it == o.end() || !it->is_string()) invalid(where + ": '" + k + "' must be a string");
    return it->get<std::string>();
}

bool iso_date(const std::string& s) {
    if (s.size() != 10 || s[4] != '-' || s[7] != '-') return false;
    for (size_t i : {0, 1, 2, 3, 5, 6, 8, 9})
        if (s[i] < '0' || s[i] > '9') return false;
    return true;
}

}  // namespace

std::string norm(const std::string& s) { return uc::to_utf8(norm32(s)); }

std::string Context::resolve(const std::string& c) const {
    std::string x = c;
    for (size_t guard = 0; guard <= alias.size(); ++guard) {
        auto it = alias.find(x);
        if (it == alias.end()) return x;
        x = it->second;
    }
    return x;
}

// ---------------------------------------------------------------- rules

Rule parse_rule(const J& rec) {
    if (!rec.is_object()) invalid("a rule must be an object");
    Rule r;
    r.id = str_field(rec, "rule_id", "rule");
    const std::string where = "rule " + r.id;
    if (r.id.empty()) invalid("rule: rule_id is empty");
    auto ci = rec.find("conditions");
    if (ci == rec.end() || !ci->is_object() || ci->empty()) invalid(where + ": needs at least one condition");
    const J& c = *ci;
    for (auto it = c.begin(); it != c.end(); ++it)
        if (std::find_if(std::begin(kKinds), std::end(kKinds), [&](const char* k) { return it.key() == k; }) == std::end(kKinds))
            invalid(where + ": unknown condition '" + it.key() + "'");
    int rank = 6;
    for (const char* k : kKinds) {
        if (c.contains(k)) r.spec.push_back(rank);
        --rank;
    }
    if (c.contains("item_word")) {
        r.item_word = str_field(c, "item_word", where);
        uc::u32 w = norm32(*r.item_word);
        if (w.empty()) invalid(where + ": item_word is empty");
        r.item_word_norm = uc::to_utf8(w);
        r.word_len = w.size();
    }
    if (c.contains("item_type")) r.item_type = str_field(c, "item_type", where);
    if (c.contains("shop")) r.shop = str_field(c, "shop", where);
    if (c.contains("shop_type")) r.shop_type = str_field(c, "shop_type", where);
    if (c.contains("tax_rate")) {
        r.tax_rate = c["tax_rate"];
        if (!r.tax_rate.is_number()) invalid(where + ": tax_rate must be a number");
    }
    if (c.contains("amount")) {
        const J& a = c["amount"];
        if (!a.is_object()) invalid(where + ": amount must be {min?, max?}");
        r.has_amount = true;
        for (auto it = a.begin(); it != a.end(); ++it) {
            if (it.key() != "min" && it.key() != "max") invalid(where + ": amount has unknown key " + it.key());
            if (it->is_null()) continue;
            if (!is_int(*it)) invalid(where + ": amount." + it.key() + " must be an integer");
            (it.key() == "min" ? r.amount_min : r.amount_max) = it->get<int64_t>();
        }
        if (r.amount_min && r.amount_max && *r.amount_min > *r.amount_max) invalid(where + ": amount.min > amount.max");
    }
    r.item_level = c.contains("item_word") || c.contains("item_type") || c.contains("tax_rate");
    auto sc = rec.find("scope");
    if (sc != rec.end() && !sc->is_null()) {
        if (!sc->is_object()) invalid(where + ": scope must be null or {from?, until?}");
        for (const char* k : {"from", "until"}) {
            auto v = sc->find(k);
            if (v == sc->end() || v->is_null()) continue;
            if (!v->is_string() || !iso_date(v->get<std::string>())) invalid(where + ": scope." + k + " must be YYYY-MM-DD");
            (std::string(k) == "from" ? r.from : r.until) = v->get<std::string>();
        }
    }
    auto ac = rec.find("action");
    if (ac == rec.end() || !ac->is_object()) invalid(where + ": action must be {category}");
    r.category = str_field(*ac, "category", where + " action");
    auto cr = rec.find("created");
    if (cr != rec.end() && !cr->is_null()) {
        if (!cr->is_string()) invalid(where + ": created must be a date");
        r.created = cr->get<std::string>();
    }
    auto act = rec.find("active");
    if (act != rec.end() && !act->is_null()) {
        if (!act->is_boolean()) invalid(where + ": active must be true or false");
        r.active = act->get<bool>();
    }
    return r;
}

bool Classifier::matches(const Rule& r, const Facts& f) {
    // scope: only when the purchase has a date (reference: rc.get("date") truthy)
    if (f.date.is_string() && !f.date.get_ref<const std::string&>().empty()) {
        const std::string& d = f.date.get_ref<const std::string&>();
        if (r.from && d < *r.from) return false;
        if (r.until && d > *r.until) return false;
    }
    if (r.item_word_norm && f.name_norm.find(*r.item_word_norm) == std::string::npos) return false;
    if (r.item_type && (!f.type || *f.type != *r.item_type)) return false;
    if (r.shop && *r.shop != f.shop_key) return false;
    if (r.shop_type && (!f.shop_type || *f.shop_type != *r.shop_type)) return false;
    if (!r.tax_rate.is_null() && !(r.tax_rate == f.rate)) return false;
    if (r.has_amount) {
        if (!is_int(f.total)) return false;
        int64_t t = f.total.get<int64_t>();
        if (t <= 0 || (r.amount_min && t < *r.amount_min) || (r.amount_max && t > *r.amount_max)) return false;
    }
    return true;
}

const Rule* Classifier::best(const std::vector<std::pair<size_t, const Rule*>>& hits) {
    const std::pair<size_t, const Rule*>* b = nullptr;
    for (const auto& h : hits) {
        if (!b) {
            b = &h;
            continue;
        }
        const Rule &x = *h.second, &y = *b->second;
        // Python max(): a later element replaces the best only when strictly greater
        bool greater;
        if (x.spec != y.spec) greater = x.spec > y.spec;
        else if (x.word_len != y.word_len) greater = x.word_len > y.word_len;
        else if (x.created != y.created) greater = x.created > y.created;
        else greater = h.first > b->first;
        if (greater) b = &h;
    }
    return b ? b->second : nullptr;
}

// ---------------------------------------------------------------- lexicons

Classifier::Entry Classifier::entry(const J& e) {
    Entry x;
    x.id = e.at("id").get<std::string>();
    x.label = e.value("label", x.id);
    for (const char* k : {"patterns", "except"})
        for (const J& p : e.value(k, J::array())) {
            pyre::Regex re(to32(p.get<std::string>()), false, nullptr, true);  // re.ASCII
            (std::string(k) == "patterns" ? x.pats : x.except).push_back(std::move(re));
        }
    for (const J& s : e.value("subtypes", J::array())) x.subtypes.push_back(entry(s));
    if (e.contains("ask") && !e["ask"].is_null()) x.ask = e["ask"];
    return x;
}

bool Classifier::hit(const Entry& e, const std::u32string& text) {
    bool any = std::any_of(e.pats.begin(), e.pats.end(), [&](const pyre::Regex& r) { return r.search(text); });
    return any && std::none_of(e.except.begin(), e.except.end(), [&](const pyre::Regex& r) { return r.search(text); });
}

Classifier::Classifier(const J& data) : data_(data) {
    if (data.value("format", std::string()) != "chobo-classifier-v1") invalid("classifier: format must be chobo-classifier-v1");
    id_ = data.value("classifier_id", std::string());
    const J& p = data.at("params");
    evidence_min_pct_ = p.at("evidence_min_pct").get<int64_t>();
    split_min_pct_ = p.at("split_min_pct").get<int64_t>();
    split_min_yen_ = p.at("split_min_yen").get<int64_t>();
    for (const J& e : data.at("lexicons").at("shop_types")) shop_types_.push_back(entry(e));
    for (const J& e : data.at("lexicons").at("item_types")) item_types_.push_back(entry(e));
    for (const J& s : data.at("rule_sets")) {
        Set set{s.at("id").get<std::string>(), s.at("kind").get<std::string>(), {}};
        if (set.kind == "rules")
            for (const J& r : s.at("rules")) set.rules.push_back(parse_rule(r));
        else if (set.kind != "user" && set.kind != "shop_memory" && set.kind != "ask")
            invalid("classifier: unknown rule-set kind " + set.kind);
        sets_.push_back(std::move(set));
    }
}

const Classifier& Classifier::get(const std::string& name) {
    static std::mutex mu;
    static std::map<std::string, std::unique_ptr<Classifier>> cache;
    std::lock_guard<std::mutex> lock(mu);
    auto it = cache.find(name);
    if (it != cache.end()) return *it->second;
    for (const auto& [n, text] : embedded::classifiers())
        if (n == name) {
            auto c = std::make_unique<Classifier>(J::parse(text));
            return *cache.emplace(name, std::move(c)).first->second;
        }
    invalid("unknown classifier '" + name + "'");
}

std::vector<std::string> Classifier::names() {
    std::vector<std::string> v;
    for (const auto& [n, text] : embedded::classifiers()) v.emplace_back(n);
    return v;
}

std::optional<std::string> Classifier::shop_type(const J& store, const std::vector<std::string>& lines) const {
    uc::u32 text;
    if (store.is_string() && !store.get_ref<const std::string&>().empty()) text = norm32(store.get<std::string>());
    else
        for (size_t i = 0; i < lines.size() && i < 2; ++i) {
            if (i) text.push_back(U' ');
            text += norm32(lines[i]);
        }
    for (const Entry& e : shop_types_)
        if (hit(e, text)) {
            for (const Entry& s : e.subtypes)
                if (hit(s, text)) return s.id;
            return e.id;
        }
    return std::nullopt;
}

std::optional<std::string> Classifier::item_type(const std::string& name) const {
    uc::u32 t = norm32(name);
    for (const Entry& e : item_types_)
        if (hit(e, t)) return e.id;
    return std::nullopt;
}

bool Classifier::knows_shop_type(const std::string& id) const {
    for (const Entry& e : shop_types_) {
        if (e.id == id) return true;
        for (const Entry& s : e.subtypes)
            if (s.id == id) return true;
    }
    return false;
}
bool Classifier::knows_item_type(const std::string& id) const {
    return std::any_of(item_types_.begin(), item_types_.end(), [&](const Entry& e) { return e.id == id; });
}
std::string Classifier::shop_type_label(const std::string& id) const {
    for (const Entry& e : shop_types_) {
        if (e.id == id) return e.label;
        for (const Entry& s : e.subtypes)
            if (s.id == id) return s.label;
    }
    return id;
}
std::string Classifier::item_type_label(const std::string& id) const {
    for (const Entry& e : item_types_)
        if (e.id == id) return e.label;
    return id;
}

// ---------------------------------------------------------------- classification

Decision Classifier::decide(const Facts& f, const Context& c) const {
    for (const Set& s : sets_) {
        if (s.kind == "user" || s.kind == "rules") {
            const std::vector<Rule>& rules = s.kind == "user" ? c.user_rules : s.rules;
            std::vector<std::pair<size_t, const Rule*>> hits;
            for (size_t i = 0; i < rules.size(); ++i)
                if (rules[i].active && matches(rules[i], f)) hits.emplace_back(i, &rules[i]);
            if (!hits.empty()) {
                const Rule* r = best(hits);
                // the built-in file keeps the original ids: its actions pass through the alias map (§5.4)
                std::string cat = s.kind == "rules" ? c.resolve(r->category) : r->category;
                return Decision{cat, s.id, r->id};
            }
        } else if (s.kind == "shop_memory") {
            if (c.memory) {
                auto it = c.memory->find(f.shop_key);
                if (it != c.memory->end()) return Decision{it->second.category, s.id, "memory:" + it->second.row_id};
            }
        } else if (s.kind == "ask") {
            return Decision{std::nullopt, s.id, std::nullopt};
        }
    }
    return Decision{};
}

namespace {
OJ opt(const std::optional<std::string>& s) { return s ? OJ(*s) : OJ(nullptr); }
}  // namespace

OJ Classifier::classify(const Receipt& rc, const Context& c) const {
    const std::optional<std::string> st = shop_type(rc.store, rc.lines);
    Facts base;
    base.shop_key = rc.store.is_string() ? store_key(rc.store.get<std::string>()) : "";
    base.shop_type = st;
    base.total = rc.total;
    base.date = rc.date;

    std::vector<Item> items = rc.items;
    bool any_positive = std::any_of(items.begin(), items.end(), [](const Item& it) {
        return is_int(it.amount) && it.amount.get<int64_t>() > 0;
    });
    const bool virt = !any_positive;
    if (virt) items = {Item{J(""), is_int(rc.total) ? rc.total : J(0), J(nullptr)}};

    OJ out_items = OJ::array();
    std::vector<std::pair<std::string, int64_t>> amounts;  // insertion order, like a Python dict
    auto add_amount = [&](const std::string& k, int64_t a) {
        for (auto& p : amounts)
            if (p.first == k) {
                p.second += a;
                return;
            }
        amounts.emplace_back(k, a);
    };
    int64_t decided = 0, total = 0;
    std::vector<Decision> ds;
    for (size_t i = 0; i < items.size(); ++i) {
        const Item& it = items[i];
        Facts f = base;
        const std::string name = it.name.is_string() ? it.name.get<std::string>() : std::string();
        f.name_norm = norm(name);
        if (!name.empty()) f.type = item_type(name);
        f.rate = it.tax_rate;
        Decision d = decide(f, c);
        ds.push_back(d);
        OJ x = OJ::object();
        x["index"] = int64_t(i);
        x["item_type"] = opt(f.type);
        x["category"] = opt(d.category);
        x["set"] = opt(d.set);
        x["rule"] = opt(d.rule);
        out_items.push_back(x);
        if (is_int(it.amount) && it.amount.get<int64_t>() > 0) {
            int64_t a = it.amount.get<int64_t>();
            add_amount(d.category ? *d.category : kUndecided, a);
            total += a;
            if (d.category) decided += a;
        }
    }
    Facts sf = base;  // shop level: an item without item facts
    sf.rate = J(nullptr);
    Decision shop_level = decide(sf, c);

    auto rank = [&](const std::string& k) {
        auto it = std::find(c.order.begin(), c.order.end(), k);
        return size_t(it - c.order.begin());
    };
    std::vector<std::pair<std::string, int64_t>> known;
    for (const auto& p : amounts)
        if (p.first != kUndecided) known.push_back(p);
    std::optional<std::string> dominant;
    if (virt) {
        dominant = shop_level.category;
        amounts.clear();
        known.clear();
        if (total) amounts.emplace_back(dominant ? *dominant : kUndecided, total);
        if (dominant && total) known.emplace_back(*dominant, total);
        decided = dominant ? total : 0;
    } else if (!known.empty()) {
        int64_t top = 0;
        for (const auto& p : known) top = std::max(top, p.second);
        std::vector<std::string> tied;
        for (const auto& p : known)
            if (p.second == top) tied.push_back(p.first);
        if (shop_level.category && std::find(tied.begin(), tied.end(), *shop_level.category) != tied.end())
            dominant = shop_level.category;
        else
            dominant = *std::min_element(tied.begin(), tied.end(), [&](const std::string& a, const std::string& b) {
                return std::make_pair(rank(a), a) < std::make_pair(rank(b), b);
            });
    }
    std::string label = dominant && (virt || decided * 100 >= evidence_min_pct_ * total) ? *dominant : "ask";
    OJ label_rule = nullptr;
    if (label != "ask") {
        if (virt) label_rule = OJ{{"set", opt(shop_level.set)}, {"rule", opt(shop_level.rule)}};
        else {
            long bi = -1;
            int64_t ba = 0;
            for (size_t i = 0; i < items.size(); ++i) {
                if (!ds[i].category || *ds[i].category != label) continue;
                if (!is_int(items[i].amount) || items[i].amount.get<int64_t>() <= 0) continue;
                int64_t a = items[i].amount.get<int64_t>();
                if (bi < 0 || a > ba) bi = long(i), ba = a;  // largest amount; the first on ties
            }
            label_rule = OJ{{"set", opt(ds[size_t(bi)].set)}, {"rule", opt(ds[size_t(bi)].rule)}};
        }
    }
    OJ split = nullptr;
    bool all_known = std::all_of(items.begin(), items.end(), [](const Item& it) { return is_int(it.amount); });
    bool has_undecided = std::any_of(amounts.begin(), amounts.end(), [](const auto& p) { return p.first == kUndecided; });
    if (label != "ask" && !virt && !rc.discount && !has_undecided && total != 0 && all_known) {
        auto ranked = known;
        std::stable_sort(ranked.begin(), ranked.end(), [&](const auto& a, const auto& b) {
            if (a.second != b.second) return a.second > b.second;
            if (rank(a.first) != rank(b.first)) return rank(a.first) < rank(b.first);
            return a.first < b.first;
        });
        if (ranked.size() >= 2 && ranked[1].second * 100 >= split_min_pct_ * total && ranked[1].second >= split_min_yen_) {
            split = OJ::array();
            for (const auto& [k, v] : ranked)
                if (v >= split_min_yen_ || v * 100 >= split_min_pct_ * total) split.push_back(OJ{{"category", k}, {"amount", v}});
        }
    }
    OJ ask = nullptr;
    if (label == "ask") {
        // the shop type's entry; a subtype without its own ask uses its parent's (contract 1.1, note 6)
        const Entry* info = nullptr;
        for (const Entry& e : shop_types_) {
            if (!st) break;
            if (e.id == *st) info = &e;
            for (const Entry& s : e.subtypes)
                if (s.id == *st) info = s.ask.is_null() ? &e : &s;
        }
        if (info && !info->ask.is_null()) {
            OJ cands = OJ::array();
            std::vector<std::string> seen;
            for (const J& x : info->ask.at("candidates")) {
                std::string r = c.resolve(x.get<std::string>());
                if (std::find(seen.begin(), seen.end(), r) == seen.end()) seen.push_back(r), cands.push_back(r);
            }
            const J& sug = info->ask.at("suggested");
            ask = OJ{{"candidates", cands}, {"suggested", sug.is_string() ? OJ(c.resolve(sug.get<std::string>())) : OJ(nullptr)}};
        } else ask = OJ{{"candidates", nullptr}, {"suggested", nullptr}};
    }
    // amounts sorted: undecided last, then tree order, then id
    std::stable_sort(amounts.begin(), amounts.end(), [&](const auto& a, const auto& b) {
        bool ua = a.first == kUndecided, ub = b.first == kUndecided;
        if (ua != ub) return !ua;
        if (rank(a.first) != rank(b.first)) return rank(a.first) < rank(b.first);
        return a.first < b.first;
    });
    OJ am = OJ::object();
    for (const auto& [k, v] : amounts) am[k] = v;
    OJ out;
    out["shop_type"] = opt(st);
    out["shop_key"] = base.shop_key;
    out["items"] = out_items;
    out["amounts"] = am;
    out["decided"] = decided;
    out["item_total"] = total;
    out["dominant"] = opt(dominant);
    out["label"] = label;
    out["label_rule"] = label_rule;
    out["shop_level"] = OJ{{"category", opt(shop_level.category)}, {"set", opt(shop_level.set)}, {"rule", opt(shop_level.rule)}};
    out["split"] = split;
    out["ask"] = ask;
    return out;
}

OJ Classifier::compact(const OJ& r) {
    OJ items = OJ::array();
    for (const OJ& x : r["items"])
        items.push_back(OJ{{"index", x["index"]}, {"category", x["category"]}, {"set", x["set"]}, {"rule", x["rule"]}});
    return OJ{{"shop_type", r["shop_type"]}, {"label", r["label"]}, {"label_rule", r["label_rule"]}, {"dominant", r["dominant"]},
              {"amounts", r["amounts"]}, {"split", r["split"]}, {"ask", r["ask"]}, {"items", items}};
}

// ---------------------------------------------------------------- input

Receipt receipt_from_json(const J& j) {
    if (!j.is_object()) invalid("receipt input must be an object");
    Receipt r;
    r.store = j.value("store", J(nullptr));
    for (const J& l : j.value("lines", J::array()))
        if (l.is_string()) r.lines.push_back(l.get<std::string>());
    r.date = j.value("date", J(nullptr));
    r.total = j.value("total", J(nullptr));
    for (const J& it : j.value("items", J::array())) {
        if (!it.is_object()) invalid("receipt items must be objects");
        r.items.push_back(Item{it.value("name", J(nullptr)), it.value("amount", J(nullptr)), it.value("tax_rate", J(nullptr))});
    }
    J d = j.value("discount", J(false));
    r.discount = d.is_boolean() ? d.get<bool>() : (d.is_array() ? !d.empty() : !d.is_null());
    return r;
}

J receipt_to_json(const Receipt& r) {
    J items = J::array();
    for (const Item& it : r.items) items.push_back(J{{"name", it.name}, {"amount", it.amount}, {"tax_rate", it.tax_rate}});
    return J{{"store", r.store}, {"lines", r.lines}, {"date", r.date}, {"total", r.total}, {"items", items}, {"discount", r.discount}};
}

}  // namespace chobo::store::clf
