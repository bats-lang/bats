#!/bin/bash
# bats lint (bats-lang/bats#488): a source line of more than 100 columns, a column being a byte, is a
# finding `file:line: N columns, the width is 100` on stdout and status 1; a package with none prints
# nothing and has status 0; every .bats file under src/ is read, directory by directory in the order
# of their names, and a finding of each line is named in line order. Detail: .claude/rules/lint.md.
# usage: tests/lint/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
. "$(dirname "$0")/../keep-on-fail.sh"
fail() { echo "FAIL: $*" >&2; echo "--- stdout" >&2; cat "$TMP/out" >&2; echo "--- stderr" >&2; cat "$TMP/err" >&2; exit 1; }

line() { printf '%*s\n' "$1" '' | tr ' ' x; } # <columns>: a line of that many bytes
lint() { (cd "$TMP/pkg" && "$BATS" lint "$@") > "$TMP/out" 2> "$TMP/err"; status=$?; }
fresh() { rm -rf "$TMP/pkg"; mkdir -p "$TMP/pkg/src"; }

# the width itself: 100 columns pass, 101 fail
fresh
{ echo short; line 100; echo short; } > "$TMP/pkg/src/lib.bats"
lint
[ "$status" -eq 0 ] || fail "100 columns: status $status, wanted 0"
[ ! -s "$TMP/out" ] || fail "100 columns: printed"
echo "ok   hundred-columns"

fresh
{ echo short; echo short; line 101; echo short; } > "$TMP/pkg/src/lib.bats"
lint
[ "$status" -eq 1 ] || fail "101 columns: status $status, wanted 1"
[ "$(cat "$TMP/out")" = "src/lib.bats:3: 101 columns, the width is 100" ] || fail "101 columns: wrong output"
echo "ok   hundred-and-one-columns"

# the last line has no newline
fresh
{ echo short; printf '%s' "$(line 130)"; } > "$TMP/pkg/src/lib.bats"
lint
[ "$status" -eq 1 ] || fail "last line: status $status, wanted 1"
[ "$(cat "$TMP/out")" = "src/lib.bats:2: 130 columns, the width is 100" ] || fail "last line: wrong output"
echo "ok   last-line-without-newline"

# several long lines in several files, and files that are not .bats are not read
fresh
mkdir -p "$TMP/pkg/src/bin"
{ line 101; echo short; line 250; line 100; line 102; } > "$TMP/pkg/src/lib.bats"
{ echo short; line 999; } > "$TMP/pkg/src/a.bats"
{ echo short; echo short; echo short; line 101; } > "$TMP/pkg/src/bin/main.bats"
line 500 > "$TMP/pkg/src/notes.txt"
lint
[ "$status" -eq 1 ] || fail "several: status $status, wanted 1"
cat > "$TMP/want" <<'WANT'
src/a.bats:2: 999 columns, the width is 100
src/bin/main.bats:4: 101 columns, the width is 100
src/lib.bats:1: 101 columns, the width is 100
src/lib.bats:3: 250 columns, the width is 100
src/lib.bats:5: 102 columns, the width is 100
WANT
cmp -s "$TMP/out" "$TMP/want" || fail "several: wrong output"
[ ! -s "$TMP/err" ] || fail "several: printed on stderr"
echo "ok   several-files"

# a package with files and no long line
fresh
mkdir -p "$TMP/pkg/src/bin"
echo short > "$TMP/pkg/src/lib.bats"
line 100 > "$TMP/pkg/src/bin/main.bats"
lint
[ "$status" -eq 0 ] || fail "clean package: status $status, wanted 0"
[ ! -s "$TMP/out" ] || fail "clean package: printed"
echo "ok   clean-package"

# no src/ is not a package
rm -rf "$TMP/pkg"; mkdir -p "$TMP/pkg"
lint
[ "$status" -eq 2 ] || fail "no src: status $status, wanted 2"
grep -q '^error: bats lint: cannot read src' "$TMP/err" || fail "no src: no message"
echo "ok   no-src (status 2)"

# the command takes no argument
fresh
echo short > "$TMP/pkg/src/lib.bats"
lint src/lib.bats
[ "$status" -eq 2 ] || fail "argument: status $status, wanted 2"
[ ! -s "$TMP/out" ] || fail "argument: printed on stdout"
grep -q '^usage: bats lint' "$TMP/err" || fail "argument: no usage"
echo "ok   argument (usage, status 2)"
