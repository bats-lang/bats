#!/bin/bash
# bats fetch <url> <file> --sha256 <hex> (bats-lang/bats#667): the file is the URL's bytes when
# their sha256 is the one given; else it is left empty and the status is 1. A local http server
# stands in for the network (keyword: fetch).
# The file is written in place, not renamed from a temporary one: the locked file package (2026.10.26) has no rename or remove (keyword: fetch).
# usage: tests/fetch/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $*" >&2; cat "$TMP/out" "$TMP/err" >&2; exit 1; }

mkdir -p "$TMP/www"
printf 'the pinned bytes\n' > "$TMP/www/pinned.txt"
want=$(sha256sum "$TMP/www/pinned.txt" | cut -d' ' -f1)
wrong=$(printf '%064d' 0)
(cd "$TMP/www" && exec python3 -m http.server 0 --bind 127.0.0.1 > "$TMP/server.log" 2>&1) &
server=$!
trap 'kill $server 2>/dev/null; keep_on_fail_exit' EXIT
for _ in $(seq 1 50); do grep -q 'port' "$TMP/server.log" 2>/dev/null && break; sleep 0.1; done
port=$(sed -n 's/.*port \([0-9][0-9]*\).*/\1/p' "$TMP/server.log" | head -1)
[ -n "$port" ] || fail "no server port"
url="http://127.0.0.1:$port"

run() { "$BATS" fetch "$@" > "$TMP/out" 2> "$TMP/err"; status=$?; }

run "$url/pinned.txt" "$TMP/got" --sha256 "$want"
[ "$status" -eq 0 ] || fail "match: status $status"
cmp "$TMP/got" "$TMP/www/pinned.txt" || fail "match: the file differs"
echo "ok   match (status 0, the bytes)"

run "$url/pinned.txt" "$TMP/bad" --sha256 "$wrong"
[ "$status" -eq 1 ] || fail "mismatch: status $status"
[ -f "$TMP/bad" ] && [ ! -s "$TMP/bad" ] || fail "mismatch: the file was not left empty"
echo "ok   mismatch (status 1, file emptied)"

run "$url/missing.txt" "$TMP/none" --sha256 "$want"
[ "$status" -eq 1 ] || fail "missing: status $status"
echo "ok   missing-url (status 1)"

run --help
[ "$status" -eq 0 ] || fail "help: status $status"
grep -q '^usage: bats fetch <url> <file> --sha256 <hex>' "$TMP/out" || fail "help: no usage"
echo "ok   help (status 0)"

usage() { # <name> <arguments...>
  name=$1; shift
  run "$@"
  [ "$status" -eq 2 ] || fail "$name: status $status, wanted 2"
  grep -q '^usage: bats fetch' "$TMP/err" || fail "$name: no usage"
  echo "ok   $name (usage, status 2)"
}
usage no-arguments
usage no-digest "$url/pinned.txt" "$TMP/x"
usage wrong-flag "$url/pinned.txt" "$TMP/x" --md5 "$want"
usage short-digest "$url/pinned.txt" "$TMP/x" --sha256 abc
usage uppercase-digest "$url/pinned.txt" "$TMP/x" --sha256 "$(echo "$want" | tr a-f A-F)"
usage extra-argument "$url/pinned.txt" "$TMP/x" --sha256 "$want" more
usage empty-url "" "$TMP/x" --sha256 "$want"
