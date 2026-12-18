// JSON helpers that mirror Python semantics: canonical dumps (json.dumps(sort_keys=True,
// ensure_ascii=False, separators=(",", ":"))), truthiness, and the exception a Python function
// would raise (PyError, reported through chobo_last_error as "py_exception").
#pragma once

#include <stdexcept>
#include <string>

#include <nlohmann/json.hpp>

namespace chobo {

using J = nlohmann::json;

struct PyError : std::runtime_error {
    std::string type;  // Python exception class name: ValueError, KeyError, TypeError, ...
    PyError(std::string t, const std::string& msg) : std::runtime_error(msg), type(std::move(t)) {}
};

std::string canonical_dump(const J& v);  // byte-equal to the reference's canonical form
std::string py_float_repr(double d);
bool truthy(const J& v);                 // Python bool(x)

}  // namespace chobo
