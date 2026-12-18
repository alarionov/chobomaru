// The error model of src/chobo.cpp (chobo_last_error, the exception guard, caller-frees strings),
// shared with the store ABI in src/store/store_abi.cpp. Defined at the end of src/chobo.cpp.
#pragma once

#include <functional>
#include <string>

#include "util/pyjson.h"

namespace chobo::abi {

int guarded_call(const std::function<int()>& f);  // the same exception -> status mapping as every chobo_* call
int set_error(int status, const char* code, const std::string& message);
int set_ok();
char* dup_string(const std::string& s);           // malloc'ed copy, released with chobo_free
J parse_input(const char* s);                     // size limit + JSON parse, as for every other input

}  // namespace chobo::abi
