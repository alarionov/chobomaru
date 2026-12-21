# Third-party code used by the core (pinned)

Sources are NOT in this repository. They live in `<work dir>/third_party/` and the build finds them
through the CMake cache variable `CHOBO_THIRD_PARTY_DIR` (the presets set it). Fetched 2026-12-11.
`core/scripts/fetch-third-party.sh <dir>` fetches the pinned versions below into such a folder and checks their hashes.

| Name | Version / commit | Licence | Where | sha256 |
|---|---|---|---|---|
| doctest | v2.5.3 (tag commit 2d0a9359a60c51affe2a9bebb1be1dca47868151) | MIT | `third_party/doctest/` (tests only) | `174ebc4e769928959614789c5b4e9c3d0a0f81a62bb608756b127bfebfb21331` (github archive v2.5.3.tar.gz) |
| nlohmann/json | v3.12.0, single header `json.hpp` | MIT | `third_party/nlohmann/json.hpp` | `aaf127c04cb31c406e5b04a63f1ae89369fccde6d8fa7cdda1ed4f32dfc5de63` (release asset json.hpp) |
| nanobind | 3.1.0 (PyPI) | BSD-3-Clause | build-time dependency of `bindings/python` (pip) | wheel `96984dbe8154ffb86e653b1b60aaeed6985c710c5e75ad0279eb87943c66292d`, sdist `6661e3dc1434d78781ccf7913442d90361dab395c3424efadb63bbb6ddea7ea3` |
| llama.cpp | tag b13132 = commit 756aea708a097e27c1aa437c4f1a2059c592ab8a (2026-12-09) | MIT | `third_party/llama.cpp/` (shallow clone; only with `CHOBO_WITH_LLAMA=ON`) | `git archive --prefix=llama.cpp/ HEAD` tar: `25ca5b6c17e795e3bbdc7aa42cb6203c2be92ea8c6dbe638bf906772987f28ef` |
| nlohmann/json (llama.cpp copy) | v3.12.0 + llama.cpp's `json-deep-nesting.patch` (deep-nesting stack-overflow fixes backported from nlohmann develop) | MIT | `third_party/llama.cpp/vendor/nlohmann/json.hpp`, part of the llama.cpp archive above | `08f19bbcc66ff3082f5caf58867b1232987dba98d82e2b29d870722fce42776b` (file) |
| tiny test model (generated) | `tools/testmodel/make_tiny_gguf.py`: random llama, 2 layers, n_embd 64, n_ctx_train 8192, vocab = llama.cpp `models/ggml-vocab-llama-spm.gguf` (MIT, in the archive above) + `<\|im_start\|>`/`<\|im_end\|>`; LoRA rank 4. Our own weights and ChatML-style template | MIT | `<work dir>/testmodel/` (tests only, regenerated, not in the repo) | `tiny-llama.gguf` `64c5e031a150f86b8738a0c6b4cb79f0d3bc9f4d61f98699014dc58fdcc48d99`, `tiny-lora.gguf` `7feb34e9dc391d7a60649e964583f9f355d714bdcd88b96d69d78c8dd05fd140` |
| numpy | 2.3.5 (PyPI) | BSD-3-Clause | `<work dir>/venv`, only for `make_tiny_gguf.py` (gguf-py) | from PyPI via uv (hash in uv cache) |
| SQLite amalgamation | 3.55.0 (`sqlite-amalgamation-3550000.zip` from sqlite.org/2026, fetched 2026-12-11; zip SHA3-256 `d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214` = the hash published on sqlite.org/download.html) | public domain | `third_party/sqlite/sqlite3.c`, `sqlite3.h` (compiled as C into `chobo_sqlite`, see `src/store/store.cmake`) | zip `c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782`; `sqlite3.c` `d16663a4682aed21b2e595c68d94758b94c1efba655636093cf18f12b4c1df5a`; `sqlite3.h` `40f64c4288bb9ec835d5f8926bfcbb610e715af625d4041a4d82beaaa3945ed6` |
| Monocypher | 4.0.3 (`monocypher-4.0.3.tar.gz` from monocypher.org/download, fetched 2026-12-12; its SHA-512 `40904ada…8f965` equals the published `.sha512`; `src/` is identical to GitHub tag 4.0.3 apart from the version line `__git__` → `4.0.3`) | CC0-1.0 or BSD-2-Clause (dual) | `third_party/monocypher/src/monocypher.{c,h}` (compiled as C into `chobo_monocypher`, see `CMakeLists.txt`); its `tests/` kept for the self-test | tar.gz `8cc9bc341a66249016db9bd70e9142d8d0aef9945973744b1ac05dbc55d8ee66`; `monocypher.c` `57eb914fc88136119bd41655cccb8c250048bf54d470540625186f8ab16f64be`; `monocypher.h` `c494da712122da7ff679fdcf318a5317e84972b6c950fe9d896212947797facd` |

With `CHOBO_WITH_LLAMA=ON` the whole core is compiled against llama.cpp's patched json.hpp (one copy per
process: two different 3.12.0 bodies under the same inline namespace are an ODR violation, seen as a crash in
`dump()`). The patch only bounds recursion depth; outputs are unchanged (the golden sets pass on both builds).
`llama-common` (chat templates, json-schema-to-grammar, samplers, chat parsers) is linked; its vendored
cpp-httplib is linked PRIVATE into it but no network symbol reaches `libchobo.so` (test `no_network_symbols`).
The store (slice 4) compiles against the same json.hpp (checked per translation unit with `-M` in the
llama build). SHA-256 has one implementation in the core, `src/util/sha256.{h,cpp}` (own code, FIPS 180-4
vectors in `tests/test_util.cpp`), used by the store and the model runtime; llama.cpp's `vendor/hash` is no
longer linked by the core.

Reference server for the equality tests (not linked, not shipped): `llama-server` from the same b13132 tree,
CPU only, built in `<work dir>/build/server-cpu` with the core's ggml options (RelWithDebInfo, GGML_NATIVE OFF,
OpenMP, static) so both run the same CPU kernels.

Build tools (not linked): CMake 4.5.1 and Ninja 1.13.2 from PyPI in `<work dir>/venv`;
scikit-build-core 1.1.2; CPython 3.12.13 (uv, python-build-standalone) for the binding venv,
because the system Python 3.12.3 has no development headers. GCC 13.3.0.

Data compiled into the core (part of `chobo_spec_hash()`), generated from the frozen reference:
- `data/rules/dates_spec.json`: `tools/spec/extract_dates_spec.py` (regex patterns, keyword tables,
  constants, `re.IGNORECASE` equivalence sets of the reference interpreter).
- `data/unicode/ucd.txt`: `tools/spec/gen_ucd.py` from Python 3.12 `unicodedata` (Unicode 15.0.0),
  Unicode data licence (Unicode-3.0, permissive).
- `data/classifiers/<name>.json` (format chobo-classifier-v1; today `household.json`):
  `tools/spec/extract_classifier_spec.py` copies `jev/chobo_jev/data/classifier-*.json` unchanged except
  for an added `source` {file, sha256}. Every file under `data/` is in the spec hash, so a changed
  classifier changes `chobo_spec_hash()` (the hash changed on 2026-12-11 when household.json was added).

## Why nlohmann/json

Header-only, MIT, widely fuzzed, strict RFC 8259 parsing with UTF-8 validation, and a generic
value type: candidate dictionaries pass through the date logic with all their keys, exactly as the
Python dicts do. Its objects are `std::map`, so keys come out in byte order, which equals Python's
`sort_keys` order for UTF-8. Output is written by our own canonical serializer
(`src/util/pyjson.cpp`), byte-equal to `json.dumps(sort_keys=True, ensure_ascii=False,
separators=(",", ":"))`. Smaller parsers (e.g. json.h, cJSON) would need a hand-written value
model and duplicate-key / surrogate handling; simdjson is larger and read-only.

## Why no regex library

`std::regex` (no lookbehind, slow), RE2 (no lookaround or backreferences, which the reference
uses) and PCRE2 (different `\s`, `\d` and caseless rules) would each diverge from Python `re`.
`src/regex/pyre.cpp` is a small backtracking engine with Python semantics for exactly the syntax
in the reference's patterns, reading the pattern text verbatim from `dates_spec.json`.

Monocypher (2026-12-12): chosen over libsodium for the export container (docs/export-container.md) because
it is two C files with no build system, no assembly and no platform detection. It therefore builds the same
way, offline, for iOS, Android, Windows and Linux, inside the core's own CMake. It provides exactly what the
container needs: Argon2id, XChaCha20-Poly1305 with an incremental (chunked) interface, and `crypto_wipe`.
libsodium has the same primitives but would need its own autotools/CMake port per platform. Obtained once by
`curl` into `<work dir>/downloads/monocypher/` (the build never fetches anything). The checks:
- the tarball's SHA-512 against the published one;
- `src/` against the GitHub tag archive;
- the library's own test suite (`tests/test.c`, "All tests OK!") built and run on this PC;
- the core's tests repeat the RFC 9106 Argon2id and the draft-irtf-cfrg-xchacha A.3.1 vectors.
