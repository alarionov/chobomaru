// The model requests of the app, built exactly as the harness builds them (eval/chobo_eval/client.py
// ChatClient.build_payload, extract_suite.messages_for, tools_suite.messages_for "strict"), from
// core/data/llm/requests.json (extracted by tools/spec/extract_llm_spec.py). The result is the
// OpenAI-style chat request the harness sends to llama-server; the runtime renders it with llama.cpp's
// own chat code, as llama-server does.
#pragma once

#include <string>

#include "util/pyjson.h"

namespace chobo::llm {

// Key order matters (the chat template renders objects in order): requests are ordered JSON.
using OJ = nlohmann::ordered_json;

const OJ& requests_spec();

// {"model","messages","temperature","seed","max_tokens","chat_template_kwargs","response_format"} for the
// OCR lines of one receipt (list of strings or {"text"} objects, or one string), date mode "parser"|"model".
OJ extract_payload(const OJ& ocr_lines, const std::string& date_mode = "parser");

// A chat turn: the messages as given (system message first); strict = append the strict tool prompt to
// the system message (the harness's "strict" variant); tools from the spec.
// A chat request built from a request template (data/llm/<name>.json; "household" = household_chat.json):
// turn = {"template": name | template object (same format, for tuning), "categories": [{"id", "label"}]
// (the live tree, pre-order), "today"?: "YYYY-MM-DD" (prefixed to the last user message), "messages": the
// conversation without the system message, "strict"?=true, "tool_choice"?, "max_tokens"?}. With
// prefix_only, the system message alone (for chobo_mode_prepare: the fixed prefix of every turn).
OJ template_payload(const OJ& turn, bool prefix_only = false);
// The model's tool calls in the template's terms: "result_drop" {tool: {argument: value}} removes an argument
// that only steers the model (e.g. category "new": the contract's call leaves category out).
J template_calls(const OJ& turn, const J& tool_calls);

// tools / tool_choice: the caller's (null: the harness's built-in tools and tool choice)
OJ chat_payload(const OJ& messages, bool strict = true, const OJ& tools = OJ(), const OJ& tool_choice = OJ());

// full-width digits, commas and the yen sign -> NFKC (turn option normalize_user_digits)
std::string halfwidth_digits(const std::string& s);

}  // namespace chobo::llm
