#!/bin/sh
# #deprecated marks a #pub fun or fn; bats check --deny-deprecated fails on
# each use of one, naming the use, the function and the package, and without
# the flag nothing changes. A #deprecated that is not right before a #pub fun
# or fn is a lex error (deprecated, .claude/rules/lexer.md).
# usage: tests/deprecated/check.sh <bats-binary>
set -eu
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
HERE=$(cd "$(dirname "$0")" && pwd)
. "$(dirname "$0")/../keep-on-fail.sh"

# calls: two uses (a fun and a template fn), its implements, a comment and a string
cp -R "$HERE/calls" "$TMP/calls"
(cd "$TMP/calls" && "$BATS" check) > "$TMP/calls.log" 2>&1 ||
  { echo "FAIL calls: rejected without the flag"; cat "$TMP/calls.log"; exit 1; }
echo "ok calls without the flag"
if (cd "$TMP/calls" && "$BATS" check --deny-deprecated) > "$TMP/calls.out" 2> "$TMP/calls.err"; then
  echo "FAIL calls: accepted with --deny-deprecated"; exit 1
fi
cmp "$HERE/calls/expected" "$TMP/calls.err" ||
  { echo "FAIL calls: not the expected errors"; diff "$HERE/calls/expected" "$TMP/calls.err" || true; exit 1; }
echo "ok calls with the flag"

# no-call: a deprecated function nothing calls
cp -R "$HERE/no-call" "$TMP/no-call"
(cd "$TMP/no-call" && "$BATS" check --deny-deprecated) > "$TMP/no-call.log" 2>&1 ||
  { echo "FAIL no-call: rejected with --deny-deprecated"; cat "$TMP/no-call.log"; exit 1; }
echo "ok no-call with the flag"

# malformed: the marker before anything but a #pub fun or fn
n=0
malformed() { # <name> <body>
  n=$((n + 1)); d=$TMP/m$n
  mkdir -p "$d/src"
  printf '[package]\nname = "dm%s"\nkind = "lib"\n' "$n" > "$d/bats.toml"
  printf '#include "share/atspre_staload.hats"\n%s\n' "$2" > "$d/src/lib.bats"
  if (cd "$d" && "$BATS" check) > "$d/log" 2>&1; then
    echo "FAIL malformed $1: accepted"; exit 1
  fi
  grep -qF "#deprecated must come right before a '#pub fun' or '#pub fn' declaration" "$d/log" ||
    { echo "FAIL malformed $1: rejected, but not as a malformed #deprecated"; grep error "$d/log" | head -3; exit 1; }
  echo "ok malformed $1"
}
malformed fun-not-pub '#deprecated
fun old (): int = 1'
malformed pub-val '#deprecated
#pub val old: int'
malformed text-after '#deprecated old
#pub fun old (): int
implement old () = 1'
malformed end-of-file '#pub fun old (): int
implement old () = 1
#deprecated'
malformed twice '#deprecated #deprecated
#pub fun old (): int
implement old () = 1'
echo "deprecated: ok"
