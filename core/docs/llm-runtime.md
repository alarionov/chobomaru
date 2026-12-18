# Model runtime: equality with llama-server and determinism (core slice 3)

Status 2026-12-11. Code: `src/llm/runtime.{h,cpp}`, `src/llm/pipeline.cpp`; ABI in `include/chobo.h`
(`chobo_model_load`, `chobo_extract`, `chobo_chat_turn`, `chobo_mode_prepare`, …). Measurements:
gemma-4-E2B-it Q4_K_M + night-synth4 LoRA, CPU only (AVX2 build, GGML_NATIVE OFF, OpenMP), cores 8-15
of the dev host, scripts and raw results in `<work dir>/llm-ref/runs` (not in the repo).

## What the core mirrors from llama-server b13132
Request parsing (oaicompat → chat session, grammar, sampling, stops, reasoning budget), prompt
tokenization, the slot context limit, the generation loop (`process_token`: per-token chat input,
UTF-8 hold-back, stop strings, EOG), the finish parse and the JSON output. Equality with the server was
shown on the tiny test model (60 items, 0 differing) and on the real model with prompt caching off on
both sides (request, prompt, tokens, generation settings, and the generated text of 5 receipts + 5 tool
calls all equal).

## Completion-token counts (open point "200 vs 201")
Both sides count the same thing: every sampled token, including the end-of-generation token that ends
the turn (`stop_type: eos`, no stop-string remainder involved). The 200 vs 201 on receipt rcpt-100003
is not a counting difference but a different token path with the same parsed result: at token 99 the
server sampled "```" as one token, the core three "`" tokens, then both continued with the same text
(the server ended `}\n```` and the core `}```` ). That is a near-tie in the logits; it flips with the
thread count (the same core gave 201 tokens with 6 threads and 204 with 4 threads), i.e. with the order
in which ggml sums partial results. Nothing to fix in either side.

## Prompt caching and sliding-window attention (bug found and fixed 2026-12-11)
Gemma 4 uses sliding-window attention (n_swa 512) in most layers; those layers keep only the last
window of positions. With `cache_prompt` on, the core reused a cached prompt prefix after a long
previous request although the SWA layers no longer held the start of that prefix: the model then lost
part of the prompt. Measured on 5 receipts: 3 of 5 replies changed and `merchant` became "不明".
(This, not context-checkpoint numerics, was most likely also behind the earlier rcpt-9002 difference
with caching on.) Fix (`Runtime::Impl::keep_prefix`, as `server_prompt::get_reuse`): a cached prefix is
used only if `llama_memory_seq_pos_min` is 0 or below `pos_eval - n_swa + 2`; otherwise the whole prompt
is decoded again. After the fix, cache on = cache off on the same 5 receipts (tokens identical).
The core has no context checkpoints; the saved mode states (`chobo_mode_prepare`) play that role: a
state is taken right after decoding the fixed prefix, so it holds the window the next token needs.

Follow-up fix (found on the device, 2026-12-11): after a long receipt the KV shared exactly the mode
prefix with the next request, so the saved state (no longer than that prefix) was skipped, and then
`keep_prefix` rejected the KV prefix: 0 cached tokens. The KV candidate now goes through `keep_prefix`
first and the saved state is restored whenever it covers more than what survived. Test: tiny gemma2
model with a 16-token window (`tools/testmodel/make_tiny_swa_gguf.py` → `tiny-swa.gguf`): long receipt,
then a short one → cached tokens = prefix length, output identical to a cold run (0 before the fix).

## Adapter and model identity
Extract runs with the LoRA adapter only when the config names one; with none it runs on the base model.
Every result carries `adapter` (file name or null) and `adapter_applied` (the last request's weights).
Saved states record the adapter hash (null without one), so a state is never reused across the two.
A given `model_sha256` is trusted (no hashing) unless `verify_sha256`; with `model_size` / `model_mtime`
it is trusted only while the file still has them, else the file is hashed again at load.

## Self-consistency (what the app relies on)
Measured on the app's own requests (`chobo_extract` for 20 receipts of the eval set, `chat_turn
{"messages"}` for 20 tool-suite prompts, interleaved so every turn switches mode and adapter), 6 threads,
script `thr/self_app.py`:

| comparison | receipts (20) | chat / tool turns (20) |
|---|---|---|
| restored states, run 1 vs run 2 (fresh process each) | tokens identical 20/20 | tokens identical 20/20 |
| restored states vs cold (`cache_prompt` false) | tokens differ 1, receipt + decision + reasons differ 0 | tokens differ 6: all free-text replies (no tool call); tool calls identical |

39 of 40 turns started from a restored mode state, one receipt turn from the KV cache left by the turn
before; every turn is byte-identical when the run is repeated. Against a cold decode of the
same prompt the token path can differ, because the prompt is split into different decode batches
(prefix decoded at prepare time, the rest later) and ggml's sums then round differently; on near-ties
this changes a token. In this sample that never changed a receipt, a decision or a tool call, only the
wording of 6 long chat answers.

## Thread count
Same requests with 4, 6 and 8 threads, cold (`--no-cache-prompt`), scored by chobo-eval through
`tools/eval_core_backend.py` (harness default prompts; results `thr/t{4,6,8}-{extract,tools}.json`):

| comparison | extract (20 receipts) | tools (20 cases) |
|---|---|---|
| 6 vs 4 threads | text 0, parsed 0, scored 0 differ | text 5 differ (free-text answers without a tool call), tool calls 0, scored 0 |
| 6 vs 8 threads | text 0, parsed 0, scored 0 | not run (time) |
| 4 vs 8 threads | text 0, parsed 0, scored 0 | not run (time) |

Earlier, on 5 receipts with another request set, one receipt (rcpt-100003) changed its token path
between 4 and 6 threads with the same parsed result (above). So: the thread count changes the token
path occasionally, the scored result in none of the 40 + 5 cases measured.

## Guarantees
- Same model file, adapter, build (CPU kernels), thread count, request and starting point (cold, or the
  same restored mode state) → byte-identical output. Measured 40/40; this is what the app gets on one
  phone, request after request.
- A different starting point (restored state vs cold, or KV reuse vs none) or a different thread count
  or CPU kernel set (desktop AVX2 vs phone NEON) may change the token path on near-ties. Measured effect:
  wording of free-text chat answers only; receipts, decisions and tool calls unchanged in every case
  measured. It is not a guarantee: "app equals scorecard" holds at the level of scored results, and a
  scorecard that must match the phone exactly has to be produced on the phone build.
- With sliding-window models, cached prefixes are only reused when the cache still covers the window
  (fix above); otherwise the core decodes the whole prompt again, as llama-server does without
  checkpoints.
- Not covered yet: phone (arm64 NEON) vs desktop outputs; the Android test run covers the logic, store
  and tiny-model tests only.

## Request templates
The app's built-in requests (`data/llm/requests.json`, used by `chobo_extract` and `chat_turn
{"messages"}`) are not the chobo-eval CLI's default extract prompt (the system prompts differ from the
first character). A scorecard that is meant to equal the app must be run with the app's requests, e.g.
through `tools/eval_core_backend.py` with the matching prompt options, or by replaying the request
bodies the core builds (`chobo_extract` with `"dry_run": true` returns them).

## Generation timings (`model.timings`, 2026-12-11)
`chobo_extract` (`model.timings`) and `chobo_chat_turn` (`timings`) report, besides `prompt_ms` and `gen_ms`:
- `sample_ms` / `decode_ms`: the parts of `gen_ms` spent in sampling (including the grammar) and in the
  per-token decode;
- `gen_profile`: `[{n, ms, sample_ms}]` every 50 completion tokens and at the last one (`ms` since the
  start of generation, `sample_ms` cumulative). A speed that falls steadily with `n` points at the grammar
  or the growing KV; a step at one moment points at throttling or the app lifecycle;
- `prompt_batches_ms`: one entry per decoded prompt batch (empty when the whole prompt was cached).

**Grammar cost vs answer length** (PC, CPU, 4 threads; tiny test model, 32k vocabulary; extract grammar,
63 OCR lines, forced to 760 tokens with 14 items in the array): sampling 2.4 / 2.6 / 2.3 ms per token for
tokens 1–250 / 251–500 / 501–750, decode ~0.45 ms per token, flat. Grammar-constrained sampling does not
grow with the number of array items or the answer length. The real model (262k vocabulary) was not
measured: GPU training was running.

## Chat with the app's own tools (2026-12-12)
All of this is JSON-level. No C function or callback signature changed.

- **Caller tools.** `chobo_chat_turn` `{"messages", "tools"?, "tool_choice"?, "strict"?, "stream"?}`: the caller's
  `tools` replace the harness's built-in tools (from `data/llm/requests.json`), and `tool_choice` is passed as given.
  - Without `tools`, the built-in tools and their tool choice are used, as before.
  - `{"request": {...}}` is unchanged.
- **Prepared prefix.** `chobo_mode_prepare` `{"mode": "chat", "messages": [system], "tools": [...], "tool_choice"?,
  "strict": false, "state_file"?}` builds the saved chat prefix from exactly those messages, tools and strict flag.
  - The app's turns with the same system, tools and strict flag then start with that prefix (tested: `state_restored`).
  - Each saved state carries a key, `chat:` + sha256 of {system messages, tools, tool choice, strict}. The key is
    written to the exported state file (`prompt_key`) and checked on import.
  - A state built for another system prompt or tool set is refused, and the prefix is rebuilt.
  - Separately, a restore only ever happens when the request's tokens start with the saved tokens.
  - Older state files without a key are refused for chat and rebuilt.
- **Tool-call ids.** Every `tool_calls[]` entry has an `id`. The id is the model's own if the format carries one;
  otherwise it is `call_` + 24 hex of sha256(prompt tokens hash, generated text, index).
  - The same turn always gives the same id, and another conversation gives another id. No clock or random source
    is used.
  - Send the id back as the assistant message's `tool_calls[].id` and as the tool message's `tool_call_id`.
- **Tool results round trip (verified).** An assistant message with `tool_calls` (OpenAI form, `arguments` as a JSON
  string), followed by `{"role": "tool", "tool_call_id", "name"?, "content"}` messages, renders through the Gemma 4
  template.
  - Tested byte for byte against llama-server b13132's `/apply-template`, for 4 cases in
    `tests/cases/llm/tool_roundtrip.json`: one call and result; two parallel calls and results, then an answer and
    a new user turn; a result without `name`; thinking off.
  - The cases are rendered with `tiny-gemma4.gguf`, the tiny model carrying the real Gemma 4 E2B template
    (`tools/testmodel/make_tiny_gemma4_gguf.py`). The reference comes from `tools/testmodel/render_reference.py`
    and is stored in `<work dir>/testmodel/gemma4-render-ref.json`.
  - What the template does:
    - A result renders as `<|tool_response>response:NAME{value:<|"|>CONTENT<|"|>}<tool_response|>` directly after
      the calls, inside the model turn. NAME comes from the call with the matching id, else from the message's
      `name`. CONTENT is the raw string; JSON is not unpacked into fields.
    - The generation prompt after results is `<|channel>thought\n` with thinking on. With thinking off (the app's
      requests) it is nothing: the model continues its turn.
  - Also verified: the Gemma 4 call syntax `<|tool_call>call:NAME{k:<|"|>v<|"|>}<tool_call|>` parses into
    `tool_calls` (`Runtime::parse`).
  - Not verified: the real model's replies after a tool result. This needs a real-model run, after the GPU is free.
- **Streaming without tool-call text.** `"stream": "content"` makes the token callback receive only the reply's
  visible content as the chat parser sees it while generating (llama-server's streamed content deltas).
  - Tool-call syntax and the thinking block never reach the callback. Tool calls arrive in the result.
  - At the end the callback gets any held-back rest, so the concatenated pieces equal the result's `content`
    (tested).
  - The default, `"stream": "raw"`, is unchanged: all generated text.
  - Cost: one partial parse per sent piece.
  - Rejected alternative: flagging tool-call pieces in the existing callback would need a new meaning for `len` or
    a new argument, which is an ABI change. Not done.

### Tool calls as plain text with the app's prompt (diagnosed 2026-12-12)
- **Symptom.** With the app's chat request (Japanese system prompt, 4 tools, strict false), gemma-4 E2B
  sometimes writes a call as plain text, e.g. `get_period_summary(period="this_month")`, and `tool_calls` is empty.
- **Cause: the model's reply, not the core.**
  - For the same request, the core's prompt is byte-identical to llama-server b13132's `/apply-template`.
  - llama-server gives the same plain-text reply.
  - On 20 eval tool cases (CPU), the two paths make identical calls in 20/20 cases and both score 16/20.
- **What the model does.** It either writes Python-style `name(args)`, or Gemma's call body `name{k:<|"|>v<|"|>}`
  without the `<|tool_call>call:` opener.
  - Without the opener, the lazy tool grammar is never triggered and the parser sees content.
  - Among system-prompt variants on llama-server (8 app requests), appending the harness's strict rules raised real
    calls from 0/8 to 3/8. The other 5 still started without the opener.
- **Test.** `Runtime::run_reply` (tests) feeds a fixed reply through the generation path.
  - A reply that opens with the control tokens comes out as a tool call, with empty content and nothing streamed
    in content mode.
  - The Python-style text stays content, as in llama-server.
- **Test-model fix.** `tiny-gemma4.gguf` now has the real model's token types: `<|tool_call>`, `<|"|>`, the channel
  delimiters and the others are USER_DEFINED, not CONTROL.

## Household chat request template (2026-12-13)
The core owns the app's chat request as data: `data/llm/household_chat.json`. It is a separate file because
`requests.json` is generated from the eval harness by `tools/spec/extract_llm_spec.py`.

**Call.** The app sends `chobo_chat_turn {"template": "household", "categories": [{"id", "label"}] (live tree,
pre-order), "today": "YYYY-MM-DD", "messages": [conversation without a system message], "stream"?,
"tool_opener"?, "tool_choice"?, "strict"?=true, "reply_language"?: "en" | "ja"}`.

**What the core builds:**
- the system prompt (in the eval harness's style), plus the strict rules;
- the five tools, with `$CATEGORY_IDS` and `$CATEGORY_LIST` filled from `categories`: `get_period_summary`,
  `get_app_status`, `add_manual_entry`, `propose_category_rule`, `ask_user`;
- `Today is YYYY-MM-DD (Weekday).` prefixed to the last user message, so the system message and tools do not
  depend on the date and the prepared prefix stays valid;
- the reply-language hint (2026-12-13). The prefix is `Today is {today} ({weekday}).{reply_hint}\n`, with
  `{reply_hint}` taken from the template's `reply_hints` by `reply_language`:
  - `en` gives " Reply in English.";
  - `ja` gives an empty hint on purpose;
  - an absent field, a non-string value or an unknown language also give an empty hint, so the prompt is
    byte-identical to the one without the field.
  - Like the date, the hint is only in the last user message: the system message, the tools, the saved-state key
    and the cached prefix do not change (test "reply_language hint").
  - It is applied only when `today` is given, because it is part of the date prefix.
  - App agent's measurement on base E2B, 56+1 cases: English replies to English questions went from 10/22 to
    22/22; Japanese stayed 34/34; tool accuracy did not change. A Japanese hint cost ja tool accuracy (27 → 25),
    so `ja` is empty.

**get_app_status (2026-12-12).** A read-only tool with no arguments. The app answers it with
`{scanning: {processing, waiting_review, saved_today, recent: [{shop, date, total, decision, state}]}, model:
{state, addon}, tasks: [{kind, state, progress?}]}`.
- The strict rules gain one sentence: "Only receipts with state saved are in the book; say the others are
  waiting for the user's review."
- The new tool and sentence change the system prompt and tools, so **the saved-state key and the cached prefix
  change**: the app must prepare again. The prefix grows from 1851 to 1923 prompt tokens (+72, base E2B).
- Measured on base E2B (CPU, greedy), 56 existing cases + 16 new (`split: "new"` in
  `tests/cases/llm/household_chat_cases.jsonl`):

  | variant | existing 56 (ja / en) | new 16 (ja / en) |
  |---|---|---|
  | before (no tool) | 41 (28/35, 13/21) | – |
  | rule in the tool description | 39 (27, 12) | 11 (5, 6) |
  | **rule in the strict rules (shipped)** | **42 (30, 12)** | **13 (6, 7)** |

  - Shipped variant, per tool on the existing cases: summary 10/12, manual 10/12, rule 10/12, ask_user 6/12
    (was 4), none 6/8 (was 7: none-07, the weather question, now calls ask_user).
  - Shipped variant, new cases: get_app_status 7/8 (ja "まだ何か処理中？" answered without the tool). Both
    two-turn "is the Life receipt in my book?" cases say it is waiting for review. Greetings: no tool. "How much
    this month?" still goes to get_period_summary.
  - The owner's "only a pie chart, can I see a table?" (en and ja) wrongly calls get_period_summary. The template
    does not know the Summary tab. A sentence about the app's screens would fix this but changes the prompt
    again; not done without a measurement.

**Preparing the prefix.** `chobo_mode_prepare {"mode": "chat", "template": "household", "categories": [...]}`
prepares that prefix.

**Tuning without a rebuild.** `"template"` can also be a template object in the same format.

### Tool shapes
- **The argument-order trap.** llama.cpp's Gemma-4 tool grammar fixes argument keys in alphabetical order. The
  model tends to write `explanation` first. After that, `category` (which sorts before it) can no longer be
  written, so the model put existing categories into `new_category_label` instead (rule tool: 0/9 correct).
- **The fix.** In the template, `category` is required and has an extra enum value `new` ("a category that does
  not exist yet; give new_category_label"). The template's `result_drop` removes `category: "new"` from the
  model's call, so the app receives the contract-1.1 call shape (rule tool: 7/9 correct).
- **Values are not checked against the schema.** The grammar constrains keys, not values. Calls can carry values
  outside the schema, e.g. `category: false`, `period: "last_week"`, or `amount: 0` when the amount is missing.
  The app must validate arguments before acting.

### Results
Gemma-4 E2B Q4_K_M, CPU. Cases: `tests/cases/llm/household_chat_cases.jsonl` (56 synthetic cases: 12 per tool and
8 that need no tool, ja 35 / en 21). Hold-out: a quarter of each group, chosen by a fixed hash. The template was
tuned on dev only. Runner: `tools/llm/run_chat_cases.py`.

| template / variant | split | args correct | tool correct | plain-text calls | spurious |
|---|---|---|---|---|---|
| app prompt (Dart), via llama-server | 8 app requests | 0/8 tool calls | | 3 | |
| v1 eval-style | dev | 19/42 | 31 | 2 | 2 |
| v3 (+descriptions) | dev | 21/42 | 31 | 2 | 2 |
| v3 + `tool_opener: grammar` | dev | 21/42 | 31 | 0 | 2 |
| **final (category required + new)** | dev | **31/42 (74%)** | 35 | 2 | 1 |
| final + opener grammar | dev | 30/42 | 34 | 0 | 2 |
| **final** | hold-out | **10/14 (71%)** | 12 | 0 | 0 |
| final + opener grammar | hold-out | 10/14 | 12 | 0 | 0 |
| final + `tool_choice: required` | all 56 | 35/56 (tools 35/48; no-tool 0/8) | 41 | 0 | 8 |

The final template scores 41/56 (73%) on all cases: ja 28/35 (80%), en 13/21 (62%). The eval tool section scores
79% overall and 74% on ja, so ja is above the eval level and en is below it.

**Remaining failures:**
- `ask_user` (about 5/12): with the amount missing, the model calls `add_manual_entry` with `amount: 0` or `null`
  fields.
- Vague rule requests.
- "Fix one receipt" is answered by `ask_user` instead of text.

### `"tool_opener": "grammar"` (experiment, request field)
The tool grammar's root becomes `(generation prompt)? (<|tool_call> tool-calls-rest | free)`, where
`free ::= | [^a-z`] trigger`. A call must start with the opener token, and text may not start like a bare call
(a lower-case name or a backquote).
- This removes plain-text calls (2 → 0 on dev), but the score does not change: the model escapes into text instead,
  e.g. `ご昨日の…`.
- It is available, but off by default.

### Calls written without the opener; `"tool_call_recovery": "bare_name"` (experiment, 2026-12-12)
**The finding.** In the chat baseline, 22 of 604 replies were tool-call syntax left as plain text, e.g.
`ask_user{question:<|"|>…<|"|>}`. Measured with the raw text (`generated_text`; the runner stores it with
`--raw`): the model leaves out the opener `<|tool_call>call:`. The core's parser loses nothing.
- On dev, every case was `ask_user`, in Japanese, and the whole reply was the call. 4 of 20 ended with
  `<tool_call|>`.
- Out of 363 dev turns with the opener, none was lost.

**The option.** A turn or request field, off by default. If a reply has no call and starts with a declared tool
name followed by `{`, the core parses it again with the opener in front.
- The result is accepted only if the whole reply parses as calls of declared tools, with JSON arguments and no
  text left over. Otherwise the reply stays text.
- The result carries `"recovered_call": true`.
- In content streaming, a reply that is or may become such a call is held back until it ends.
- Unit test: "a Gemma 4 tool call generated as control tokens".

**Measured on dev only.** Base E2B Q4_K_M, CPU, greedy. Runner `--variant recover | opener`.

| variant | dev pass (489) | hard failures | plain-text calls |
|---|---|---|---|
| base, the 289 cases finished (run stopped for the machine notice) | 230/289 | 27 | 14 |
| `tool_call_recovery: bare_name` | 395/489 (241/289) | 20 (17 on the 289) | 0 |
| `tool_opener: grammar` | 392/489 (242/289) | 21 (18 on the 289) | 0 |

- Recovery turned 20 replies into `ask_user` calls; 16 of those cases then pass. 10 of them are out-of-scope cases,
  where policy v1 allows `ask_user`.
- False positives: none.
  - 3 injection replies name a tool inside their text (`…propose_category_rule で…`); they stayed text.
  - Text that only names a tool cannot start with `name{` and parse completely.
- The opener grammar removes the same failures. It does so by forcing text, which sometimes starts with an odd
  `ご…`. Recovery keeps the call the model meant.

**User digits typed full-width (`"normalize_user_digits": true`, turn field, off by default).** Full-width
digits, commas and `￥` in the user's messages become `0-9 , ¥`. Nothing else changes.
- Dev args cases with the user's digits typed full-width: 149/194 pass. Wrong amounts drop the leading digit:
  2150 → 150, 1320 → 320, as in "１，２００" → 200.
- With the option, 158/194 pass, which is identical to the ASCII prompt.
- rb-add-01-ja ("１，２００"): 200 → 1200.
- On ASCII text the prompt is byte-identical.

### Round trip on the real model
With `今月いくら使った？`: call → tool result → answer. Turn 2 answered in Japanese with the figures from the tool
result (`今月は合計で95,120円使いました…`), and the streamed content equals the result content.

With `add_manual_entry` and a result `{"status": "shown_to_user", "saved": false}`, the model answered
`記録しました` ("recorded"). The app should not let that text claim a save.

## Extract output format: fenced (default) and bare (option, 2026-12-13)
**Default: `"format": "fenced"`.** This is unchanged and identical to llama-server b13132.
- The extract request carries `response_format` (the v3b JSON schema), so llama.cpp's Gemma-4 chat code builds
  this grammar:
  `root ::= start (thought | )? "```json" space response-format-schema space "```"`
  with `space ::= | " " | "\n"{1,2} [ \t]{0,20}`.
- The reply may therefore start with a hidden thought channel (`<|channel>thought … <channel|>`), and the JSON
  sits in a fence with free whitespace, which the base model pretty-prints.
- The parser moves the thought text to `reasoning_content` and returns the JSON as `content`.
- `usage.completion_tokens` counts every sampled token, including the hidden thought tokens. `model.tokens`
  lists them all.

**Option: `chobo_extract` opts `"format": "bare"`.** It is a request field (`chobo_format`); the C ABI is
unchanged.
- The grammar becomes `root ::= (generation prompt)? response-format-schema` with `space ::= | " "`: the JSON
  starts at the first token `{`, on one line (at most one space between tokens), with no thought channel and no
  fence.
- The reply is used as the content directly. A ```json-fenced reply is also accepted.
- The prompt and the saved extract state are the same as for the default.

**Results.** Gemma-4 E2B Q4_K_M on CPU, 5 synthetic receipts (jev household fixture H1), completion tokens per
receipt:

| model | fenced (default) | of which hidden thought | bare | parsed receipts identical | accept decisions (fenced / bare) |
|---|---|---|---|---|---|
| student v3b-noisy-1 (LoRA) | 226, 202, 412, 256, 283 (1379) | 110, 98, 205, 125, 149 (687) | 107, 95, 202, 122, 125 (651) | 5/5 | 5 / 5 |
| base E2B | 272, 148, 288, 235, 286 (1229) | 0 | 122, 112, 222, 118, 156 (730) | 3/5 | 3 / 1 |
| base E2B, bare with no space at all (first try) | | | 87, 81, 183, 103, 109 | 0/5 (merchant became `": "`) | 3 / 2 |

The figures are tokens per receipt, with the total in brackets.

**What the student does.** On every receipt it writes the whole minified JSON (or a note about the OCR text) in
the thought channel first, then the same JSON again in the fence. Bare removes that and halves its tokens, with
identical results.

**What the base model does.** It cannot write JSON without spaces: with no whitespace allowed at all, the space it
wants after `:` ends up inside the string value. That is why the bare grammar allows a single space.

Even with that space allowed, base results differ from the fenced form on 2 of 5 receipts (one `subtotal_8`, one
item list) and it accepts fewer receipts: one-line JSON is outside its pretty-printing habit. Bare suits the
students, which are trained on minified JSON. It is not a drop-in for the base model.

## Registration number by code (extract post-step, 2026-12-13)
**Why.** Every student registration-number error measured on real receipts was a null, never a wrong digit.
A code search over the OCR lines recovers them (eval/experiments/short-formats/results-day2.md, E1).
So `chobo_extract` runs this search after it parses the model answer, before the checks.

**When it runs.**
- Only when the answer is an object whose `registration_number` is null.
- A non-null model answer is never overridden, even if it fails the check digit.
- The search is `checks::registration_fallback` (src/checks/registration.cpp), a port of
  eval/chobo_eval/registration.py, which is the reference.
- It is on by default. Opts `"registration_fallback": false` turns it off. It also applies to the `"content"`
  replay path.

**Rules.** Each OCR line is NFKC-normalised and all whitespace is removed.
- T anchor (N0, N1): "T" not preceded by [A-Za-z0-9], then 13 digits with at most one separator between
  neighbouring digits (`- ‐ ‑ ‒ – — ― − ー . ・`; half-width ｰ becomes ー under NFKC), not followed by a digit.
- Keyword anchor (N2): 登録番号, 登録No(.), 登録NO(.), インボイス番号 or 適格請求書発行事業者登録番号, an
  optional ":", then either one of T/1/7/〒/ア ("T" or "T" misread) plus 13 digits, or 13 digits directly; not
  followed by a digit.
- A 13-digit run with neither anchor is never a candidate: the 法人番号 check digit alone passes about 15% of
  barcodes and slip numbers.
- Not covered, because they contributed 0 in E1: letters read as digits (N3) and a number split over two lines (N4).
- Candidates are distinct numbers ("T" + 13 digits), each with its first line.
- The answer is filled only when exactly ONE candidate passes the check digit. With zero or several, the field
  stays null.

**Result keys** (always present):
- `registration_number_source`: "model" | "code" | null.
- `registration_line`: index into the request's OCR lines when the source is "code"; a string request is split
  at "\n".
- `registration_candidates`: every candidate the search saw, as [{number, line, anchor: "T" | "keyword",
  check_digit}]. It includes candidates that fail the check digit, which are never filled. It is empty when the
  search did not run.

**Checks.** The filled number goes through the v3b checks like a model answer. `registration_format` passes
(T + 13 digits). `values_printed` and `values_on_lines` look only at amounts, so a code-filled number changes no
check: it is a value printed on its line.

**Eval.** The eval mirror is `chobo_eval.registration.apply`. It runs through
`extract_suite.score_receipt(..., reg_fallback=True)`, which is off by default, so existing scorecard rows are
unchanged. The scorecard-through-core paths (tools/eval_core_backend.py, tools/rescore_logic.py) use chat_turn
and chobo_check, not this post-step.

**Tests.**
- core/tests/test_registration.cpp checks each normalisation, barcode rejection, two candidates, a wrong check
  digit, an untouched non-null model answer and the option off.
- core/tests/cases/registration_fallback.jsonl holds 29 golden cases, written by
  core/tools/llm/make_registration_cases.py from the reference.
- bindings/python/tests/test_registration_diff.py compares the core and the reference on the golden cases, on
  3000 random line sets, and on the extract post-step.
- Over all 464 stored eval receipts (164 real, 300 synth), the reference gives the same answer as E1's
  regfallback at N2.

## Date guard (extract post-step, 2026-12-12)
After the date parser has filled a date, `chobo_extract` flags it when the reading looks unsafe. The guard never
changes or fills a date. It is a port of `eval/experiments/date-guard/dateguard/guard.py`, measured there: the
weekday signal catches 67 % of injected single-digit date errors, with 0 of 765 false flags. The recogniser-confidence
signal of the experiment is not ported because it measured useless. Code: `src/dates/guard.cpp`, called from
`decide_receipt`.
Python mirror: `eval/chobo_eval/date_guard.py` (`guard_keys`). Differential test:
`bindings/python/tests/test_date_guard_diff.py` runs 4000 random receipts and the 164 real validation OCR receipts,
when present. Unit tests: `tests/test_date_guard.cpp`.

**Options** (all optional; `chobo_extract` opts; no new export):
- `scan_date`: the photo's local date (EXIF, or the import's date). The age and future window counts from it;
  without it, from `today`. `scan_date_source`: `"exif"` | `"import"`, for the app's records; the core does not
  read it. The parser itself still runs at `today`, so the filled date is unchanged.
- `alt_ocr`: `{"engine": "vision", "lines": [str | {"text"}]}`. These are a second engine's lines, parsed by the
  same parser at `today`. Absent: the engines check is skipped. They never enter the same-receipt key; the core
  does not read them anywhere else.
- `date_guard`: `{"weekday"?: true, "engines"?: true, "max_age_days"?: 400 | null, "max_future_days"?: 1}`.
  - `max_age_days: null` switches the age window off.
  - A tax-year window can come later as another key. Until then, the existing `min_date` option (the parser's
    lower bound) and `max_age_days` cover it.

**Reasons**, in this order:
1. `weekday_mismatch`: a weekday printed after the date does not match the calendar weekday of the parsed date.
   - Forms: `(水)`, `（水曜日）`, `[水]`, `水曜`, `(Wed)`, `(WEDNESDAY)`, `[tue.]`. Text is NFKC-normalised;
     English is matched only in brackets.
   - Where the core looks: the date's own line from the printed date on, then the boxes of the same printed row to
     its right. The row is decided by `row` when both lines have one, else by vertical overlap. Boxes are taken in
     x order. Text before the date and other rows are not looked at.
   - If the date is printed more than once, one matching copy clears the flag.
   - The core reads the weekday from the OCR lines, not from a model field.
2. `after_scan_date`: the date is more than `max_future_days` after the scan date. The 1-day tolerance covers time
   zones.
3. `older_than_max_age`: the date is more than `max_age_days` before the scan date.
4. `engines_disagree`: `alt_ocr` was given and its parsed date differs or is missing. `alt_date` holds that date,
   or null.

**Result.**
- When there is a reason: `date_flagged: true`, `date_reasons: [...]`, `date_max_age_days` (the value used, or
  null), `alt_date` for `engines_disagree`, and `"date_flagged"` in `reasons`, so `decision` is `ask`.
  `date_iso` keeps the parsed date, to be pre-selected in the question.
- When the parser itself did not fill a date, `date_reasons` holds its status: `ambiguous`, `conflict`, `none` or
  `no_year`. This gives the app one place to look; the old fields are kept.
- With no reason, the result is byte-identical to before. That is the case when a weekday is printed and matches
  or none is printed, the date is inside the window, and no `alt_ocr` was given.

## Threads and cancel (2026-12-13)
The app runs the book (store) on its own isolate and cancels a running chat-prefix build
(`chobo_mode_prepare`) when the user starts a scan or a chat turn. What the core guarantees for that, with the
tests in `tests/test_llm.cpp` ("llm threads: ..."):

**One thread at a time, per handle.** A `chobo_t` (model) and a `chobo_store_t` (book) are each used from one
thread at a time; two different handles may be used from two threads at the same time. The only call that may
come from another thread while a handle is busy is `chobo_cancel`.

**Store and model handles share no mutable state.** What both touch in one process:
- `chobo_last_error`: a `thread_local` string (`src/chobo.cpp`). The handle argument is ignored; each thread
  reads the last failure of its own calls, never another thread's (test: two threads, 20 000 failures each,
  distinct codes, plus successes clearing only their own thread's error).
- The classifier cache of the store (`Classifier::get`): a function-local static behind a mutex.
- Function-local `static const` tables (request templates, spec data, `chobo_version`): initialized once by
  the C++ runtime (thread-safe), read only afterwards.
- SQLite is built with `SQLITE_THREADSAFE=1` (serialized); each store handle has its own connection.
- llama.cpp / ggml: process-wide logger (stderr, not set by the core) and ggml's one-time init tables;
  the store does not call them. The model's compute threads are its own (ggml thread pool).
- Locale: the core never sets it; nothing reads it except nlohmann's number output (`localeconv`, read only).
- malloc: the platform's (thread-safe). The core reads no clock outside the existing model timings.
Stress test: store sessions (open `:memory:`, setup, 40 events, undo, rows, period, a refused event) on one
thread for the whole of 3 × (mode_prepare of a 3 570-token prefix + 2 chat turns) on another: every store
session equals the single-threaded run, the model output equals a single-threaded run, neither thread ever
sees the other's last_error. ThreadSanitizer: the six "llm threads" tests in a build with `-fsanitize=thread`
on everything (core, tests, llama.cpp, ggml, SQLite; `GGML_OPENMP=OFF`, i.e. ggml's own thread pool, since
libgomp is not instrumented), no suppressions: 0 reports (2026-12-13).

**Cancel is scoped to the running call.** `chobo_cancel(h)` (any thread), or a non-zero return of the token
callback, cancels the model call running on `h` at that moment: `chobo_mode_prepare`, `chobo_extract`,
`chobo_chat_turn`. It returns `CHOBO_CANCELLED`. A cancel while nothing runs is ignored, and a cancel that
races the end of a call never reaches the next one: every call takes a new request id when it starts and a
cancel names the id it saw (`Runtime::Cancel`). Not cancellable: `chobo_model_load` (only through its progress
callback), the reload after memory pressure 3, a `state_file` import. Before 2026-12-13 the flag was a plain
bool that only a chat/extract call cleared: after a cancelled `mode_prepare` the next call came back
`CHOBO_CANCELLED` at once, and a cancel sent while idle cancelled the next call. App consequence: a cancel
sent before the core has started the call (e.g. right after the isolate posts "started") is now ignored and
the call runs to its end; the app must treat a result of a call it wanted cancelled as unwanted, not expect
`CHOBO_CANCELLED` (a finished `mode_prepare` is harmless to keep).

Where it is polled: inside a decode, ggml's CPU backend calls the abort callback between graph nodes; in
generation, before every token. So the latency of a cancel is the rest of the graph node running at that moment
(plus one tiny node), and a node grows with the ubatch. `mode_prepare` therefore decodes its prefix in
128-token batches (`kPrepareBatch`, `src/llm/runtime.cpp`); requests keep `n_batch` / `n_ubatch` (2048 / 512,
llama-server's) so their numerics stay the harness's.

Measured latency, `chobo_cancel` → `mode_prepare` returns, cancel at 20-60 % of the prefix decode, 4 threads
(real model) or 2 (tiny), desktop CPU, taskset 8-15:

| model, prefix | ubatch of the prefix decode | prefix decode | median | max |
|---|---|---|---|---|
| tiny test model, 3 570 tokens | 512 (before) | 182 ms | 5.6 ms | 10.2 ms (9 runs) |
| tiny test model, 3 570 tokens | 128 | 151 ms | 0.8 ms | 3.0 ms (9 runs) |
| Gemma 4 E2B Q4_K_M, 2 777 tokens | 512 (before) | 14.2-14.6 s | 5-15 ms | 228 ms (38 runs in 3 sessions; at least 4 over 100 ms) |
| Gemma 4 E2B Q4_K_M, 2 777 tokens | 128 | 14.3 s | 2.9 ms | 15 ms (20 runs) |

The 128-token prefix decode is not slower on this CPU (14.3 s vs 14.2-14.6 s). Phone numbers are not measured:
node times scale with the CPU, so expect several times the desktop figures. The real-model rows come from the
same test with `CHOBO_TEST_CANCEL_MODEL=<gguf>` (optionally `CHOBO_TEST_CANCEL_RUNS`, `CHOBO_TEST_CANCEL_UBATCH`).

**What a cancelled mode_prepare leaves.**
- No saved state: the mode's state is only written after the whole prefix is decoded and copied. A state the
  mode had before stays as it was (also when the cancelled build was of another prefix); nothing is written to
  `state_dir`, also not by a later memory pressure.
- The KV cache keeps the ubatches finished before the cancel (llama.cpp removes the positions of the aborted
  ubatch; the core's token list is cut to the same length). That is an ordinary cached prefix: the next
  prepare of the same prefix continues from it, and a request with another prompt reuses only the tokens it
  shares with it. Output after a cancel equals a fresh handle's (tests: chat turn, extract, the long-prefix turn
  after the re-prepare). No memory is allocated per build beyond the state blob of a finished one: RSS after
  4 and after 16 cancel/prepare cycles 55 424 kB / 55 512 kB (state blob 0.96 MB).

**Prepared prefix and changed categories.** A chat turn uses a saved prefix state only when the saved prefix
tokens equal the start of the turn's prompt tokens (`Runtime::run`); the household template puts the
categories into the tools, so changed categories give other tokens and the old state is not restored
(test: control turn restores, changed categories do not and equal a fresh handle; after a re-prepare the new
one is restored). The state key `chat:<sha256 of the system message, tools, tool_choice>` (template
prepare; for `{"messages"}` also `strict`) guards state files: a file of the old categories is refused on
import and the prefix is rebuilt.

## Memory pressure and the entry points (fixed 2026-12-13)
`chobo_memory_pressure` 1 moves saved states to `state_dir`, 2 unloads the adapter, 3 unloads the model; the
config and the on-disk states are kept. Every model entry point now brings back what it needs
(`Runtime::reload_if_dropped`, adapter reload in `set_adapter`):
- `chobo_extract`, `chobo_chat_turn`: reload model / adapter, restore the mode's state from disk (as before).
- `chobo_mode_prepare`: reloads the model (before: failed with `no_model` after level 3). The same prefix with
  the same key is read back from its on-disk copy instead of decoded again; another prefix is decoded.
  With `state_file`, the import also reloads first (before: the import was refused and the prefix rebuilt).
- `chobo_mode_state_export`: a state that is only on disk is exported by copying that file (same format and
  header; before: `no_state` after level 1 or 3).
- `chobo_adapter_load`: reloads the model first.
Test: "llm: every model entry point works after memory pressure 1, 2 and 3" (each entry point after each level,
outputs equal to a handle that never saw pressure).
