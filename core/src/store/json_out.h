// Documents of the store keep the key order the contract defines (category-set order, payment-method
// order, ...). They are written exactly as Python's json.dumps(doc, ensure_ascii=False,
// separators=(",", ":")) writes the same dict, without sorting keys.
#pragma once

#include <string>

#include <nlohmann/json.hpp>

namespace chobo::store {

using OJ = nlohmann::ordered_json;

std::string py_dumps(const OJ& v);
// a JSON number token that is exact decimal text ("-6.1", "148.65", "-0.0") as a float value; its
// py_float_repr is the same text (at most 15 significant digits)
OJ float_token(const std::string& decimal_text);

}  // namespace chobo::store
