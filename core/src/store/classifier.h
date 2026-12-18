// Data-driven receipt classifier (jev/docs/category-rules-contract.md §2-§5; reference:
// jev/chobo_jev/classifier.py). A classifier is a data file (format chobo-classifier-v1, embedded from
// data/classifiers/<name>.json): lexicons of shop types and item types, and an ordered list of rule sets
// (user rules, built-in rules, shop memory, ask). The engine knows only these record formats: no category,
// shop type or item type id appears in this code.
#pragma once

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "regex/pyre.h"
#include "store/json_out.h"
#include "util/pyjson.h"

namespace chobo::store::clf {

std::string norm(const std::string& s);  // NFKC, then ASCII A-Z lowercased

// A rule record (built-in and user rules share it), parsed for matching; `rec` is the record itself.
struct Rule {
    std::string id, created, category;
    std::optional<std::string> item_word, item_word_norm, item_type, shop, shop_type, from, until;
    J tax_rate;                                // null = no condition
    bool has_amount = false;
    std::optional<int64_t> amount_min, amount_max;
    bool active = true;
    std::vector<int> spec;                     // specificity: condition ranks, descending
    size_t word_len = 0;                       // code points of norm(item_word)
    bool item_level = false;                   // has an item_word / item_type / tax_rate condition
};
// Parses and validates a rule record; throws StoreError(invalid_input) naming the problem.
Rule parse_rule(const J& rec);

struct Item {
    J name;    // string or null
    J amount;  // integer or anything else (unknown)
    J tax_rate;
};
struct Receipt {
    J store;  // string or null
    std::vector<std::string> lines;
    J date;   // ISO string or null
    J total;  // integer or anything else
    std::vector<Item> items;
    bool discount = false;
};
// {store, lines?, date?, total?, items: [{name, amount, tax_rate}], discount?} (contract §5 input)
Receipt receipt_from_json(const J& j);
J receipt_to_json(const Receipt& r);

struct MemoryEntry {
    std::string category, row_id;
};
using Memory = std::map<std::string, MemoryEntry>;  // store_key -> latest single-row purchase

struct Context {
    std::vector<Rule> user_rules;                 // active user rules of this classifier, in book order
    const Memory* memory = nullptr;               // null: no shop memory (apply to past)
    std::vector<std::string> order;               // category ids in tree pre-order
    std::map<std::string, std::string> alias;     // deleted id -> target (one step; resolved transitively)
    std::string resolve(const std::string& c) const;
};

struct Decision {
    std::optional<std::string> category;
    std::optional<std::string> set, rule;
};

class Classifier {
public:
    // The embedded classifier file `name` (e.g. "household"); throws invalid_input for an unknown name.
    static const Classifier& get(const std::string& name);
    static std::vector<std::string> names();

    explicit Classifier(const J& data);
    const J& data() const { return data_; }
    const std::string& id() const { return id_; }

    std::optional<std::string> shop_type(const J& store, const std::vector<std::string>& lines) const;
    std::optional<std::string> item_type(const std::string& name) const;
    bool knows_shop_type(const std::string& id) const;
    bool knows_item_type(const std::string& id) const;
    std::string shop_type_label(const std::string& id) const;  // the lexicon label, or the id
    std::string item_type_label(const std::string& id) const;

    struct Facts {  // what a rule is matched against
        std::string name_norm;
        std::optional<std::string> type;
        J rate;
        std::string shop_key;
        std::optional<std::string> shop_type;
        J total, date;
    };
    static bool matches(const Rule& r, const Facts& f);
    // the winner among matching rules (conflict order of §5.1); `pos` = position in its set
    static const Rule* best(const std::vector<std::pair<size_t, const Rule*>>& hits);
    Decision decide(const Facts& f, const Context& c) const;
    // The full result record of the contract (reference Classifier.classify, with alias resolution of the
    // built-in actions and ask candidates as in household_ledger.classify_receipt).
    OJ classify(const Receipt& r, const Context& c) const;
    static OJ compact(const OJ& full);  // expected.classification of a fixture

private:
    struct Entry {
        std::string id, label;
        std::vector<pyre::Regex> pats, except;
        std::vector<Entry> subtypes;
        J ask;  // null or {candidates, suggested}
    };
    static Entry entry(const J& e);
    static bool hit(const Entry& e, const std::u32string& text);
    J data_;
    std::string id_;
    int64_t evidence_min_pct_ = 60, split_min_pct_ = 20, split_min_yen_ = 500;
    std::vector<Entry> shop_types_, item_types_;
    struct Set {
        std::string id, kind;
        std::vector<Rule> rules;
    };
    std::vector<Set> sets_;
};

}  // namespace chobo::store::clf
