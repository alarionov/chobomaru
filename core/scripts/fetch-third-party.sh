#!/bin/bash
# Fetches the core's pinned third-party sources (versions and hashes: core/THIRD_PARTY.md) into one folder and
# checks every hash. The build never fetches anything itself: pass the folder to CMake as CHOBO_THIRD_PARTY_DIR.
#   core/scripts/fetch-third-party.sh <dir>            fetch what is missing, then verify everything
#   core/scripts/fetch-third-party.sh --verify <dir>   verify an existing folder only (no network)
# Layout written (what core/CMakeLists.txt reads):
#   <dir>/doctest/doctest/doctest.h   doctest v2.5.3 (tests only)
#   <dir>/nlohmann/json.hpp           nlohmann/json v3.12.0
#   <dir>/llama.cpp/                  llama.cpp tag b13132 (git clone, depth 1)
#   <dir>/sqlite/sqlite3.{c,h}        SQLite amalgamation 3.55.0
#   <dir>/monocypher/src/monocypher.{c,h}  Monocypher 4.0.3
# Needs: curl, git, unzip, tar, shasum (macOS) or sha256sum (Linux).
set -euo pipefail
verify_only=0
if [ "${1:-}" = --verify ]; then verify_only=1; shift; fi
[ $# -eq 1 ] || { echo "usage: $0 [--verify] <third-party dir>" >&2; exit 2; }
mkdir -p "$1"
TP=$(cd "$1" && pwd)

sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
fail=0
check() { # <file> <sha256>
  if [ ! -f "$1" ]; then echo "MISSING: $1" >&2; fail=1; return; fi
  local got; got=$(sha256 "$1")
  if [ "$got" = "$2" ]; then echo "ok: ${1#"$TP"/} sha256 $2"; else echo "MISMATCH: $1 sha256 $got, expected $2" >&2; fail=1; fi
}
download() { # <url> <file> <sha256>
  curl -fsSL -o "$2" "$1"
  local got; got=$(sha256 "$2")
  [ "$got" = "$3" ] || { echo "MISMATCH: $1 sha256 $got, expected $3" >&2; exit 1; }
}

LLAMA_TAG=b13132
LLAMA_COMMIT=756aea708a097e27c1aa437c4f1a2059c592ab8a

if [ "$verify_only" = 0 ]; then
  T=$(mktemp -d "${TMPDIR:-/tmp}/chobo-tp.XXXXXX"); trap 'rm -rf "$T"' EXIT
  if [ ! -f "$TP/doctest/doctest/doctest.h" ]; then
    download https://github.com/doctest/doctest/archive/refs/tags/v2.5.3.tar.gz "$T/doctest.tar.gz" \
      174ebc4e769928959614789c5b4e9c3d0a0f81a62bb608756b127bfebfb21331
    mkdir -p "$TP/doctest" && tar -xzf "$T/doctest.tar.gz" -C "$TP/doctest" --strip-components 1
  fi
  if [ ! -f "$TP/nlohmann/json.hpp" ]; then
    mkdir -p "$TP/nlohmann"
    download https://github.com/nlohmann/json/releases/download/v3.12.0/json.hpp "$TP/nlohmann/json.hpp" \
      aaf127c04cb31c406e5b04a63f1ae89369fccde6d8fa7cdda1ed4f32dfc5de63
  fi
  if [ ! -d "$TP/llama.cpp" ]; then
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$LLAMA_TAG" https://github.com/ggml-org/llama.cpp "$TP/llama.cpp"
  fi
  if [ ! -f "$TP/sqlite/sqlite3.c" ]; then
    download https://www.sqlite.org/2026/sqlite-amalgamation-3550000.zip "$T/sqlite.zip" \
      c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782
    (cd "$T" && unzip -q sqlite.zip)
    mkdir -p "$TP/sqlite" && cp "$T"/sqlite-amalgamation-3550000/sqlite3.c "$T"/sqlite-amalgamation-3550000/sqlite3.h "$TP/sqlite/"
  fi
  if [ ! -f "$TP/monocypher/src/monocypher.c" ]; then
    download https://monocypher.org/download/monocypher-4.0.3.tar.gz "$T/monocypher.tar.gz" \
      8cc9bc341a66249016db9bd70e9142d8d0aef9945973744b1ac05dbc55d8ee66
    mkdir -p "$TP/monocypher" && tar -xzf "$T/monocypher.tar.gz" -C "$TP/monocypher" --strip-components 1
  fi
fi

# ---- verify (the file hashes in core/THIRD_PARTY.md)
[ -f "$TP/doctest/doctest/doctest.h" ] && echo "ok: doctest/doctest/doctest.h present (v2.5.3: the archive hash is checked on download)" \
  || { echo "MISSING: $TP/doctest/doctest/doctest.h (needed for the core tests only)" >&2; fail=1; }
check "$TP/nlohmann/json.hpp" aaf127c04cb31c406e5b04a63f1ae89369fccde6d8fa7cdda1ed4f32dfc5de63
check "$TP/sqlite/sqlite3.c" d16663a4682aed21b2e595c68d94758b94c1efba655636093cf18f12b4c1df5a
check "$TP/sqlite/sqlite3.h" 40f64c4288bb9ec835d5f8926bfcbb610e715af625d4041a4d82beaaa3945ed6
check "$TP/monocypher/src/monocypher.c" 57eb914fc88136119bd41655cccb8c250048bf54d470540625186f8ab16f64be
check "$TP/monocypher/src/monocypher.h" c494da712122da7ff679fdcf318a5317e84972b6c950fe9d896212947797facd
check "$TP/llama.cpp/vendor/nlohmann/json.hpp" 08f19bbcc66ff3082f5caf58867b1232987dba98d82e2b29d870722fce42776b
if [ -d "$TP/llama.cpp/.git" ]; then
  got=$(git -C "$TP/llama.cpp" rev-parse HEAD)
  if [ "$got" = "$LLAMA_COMMIT" ]; then echo "ok: llama.cpp at $LLAMA_TAG ($got)"; else echo "MISMATCH: llama.cpp at $got, expected $LLAMA_COMMIT ($LLAMA_TAG)" >&2; fail=1; fi
else
  echo "note: $TP/llama.cpp has no .git: its commit cannot be checked here (only its vendored json.hpp above)"
fi
[ "$fail" = 0 ] || { echo "FAILED: see above" >&2; exit 1; }
echo "OK: third-party sources in $TP"
