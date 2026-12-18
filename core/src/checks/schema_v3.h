// Hand-written validator for exactly eval/chobo_eval/data/receipt_schema_v3.json (Draft 2020-12), in
// two variants: "model" (the schema as is) and "parser" (date_text removed from properties and
// required, as extract_suite._schema_v3_no_date). Not a general JSON-schema validator: the core
// checks at start-up that the embedded schema's sha256 is the one this code was written for.
//
// Output: every violation as a stable code "<JSON pointer of the instance>:<keyword>", plus the
// missing name for `required` ("/items/0:required:amount"). The set is the one python-jsonschema's
// iter_errors yields for the same instance (tools/golden maps each error to this code); an empty
// set means valid.
#pragma once

#include <string>
#include <vector>

#include "util/pyjson.h"

namespace chobo::checks {

std::vector<std::string> schema_v3_errors(const J& data, bool with_date_text);

// sha256 of receipt_schema_v3.json that this validator implements
inline constexpr const char* kSchemaV3Sha256 = "bf0070b8371de5f741e5718663dfb47e8992df4b3c8d03eb1e47f7df4b852604";

}  // namespace chobo::checks
