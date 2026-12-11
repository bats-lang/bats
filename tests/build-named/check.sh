#!/bin/bash
# bats build-named [--only debug|release] [--repository <dir>] (bats-lang/bats#669, keyword: build-named): in a
# checkout of bats at a commit P, one call leaves a compiler that the two compiler checks of a push accept for pin P:
#   check-push's check 2 (the binary knows P: built with BATS_COMMIT=P, src/built.bats)
#   quire's pre-push check 3 (bats.pin beside the binary on PATH reads "<P> <sha256 of the binary>")
# and refuses a working tree that differs from P, a directory git names no commit in, and unknown arguments.
# build-named runs argv[0]: bats has no portable way to name its own binary (no /proc/self/exe), as merge-proof passes itself.
# build-named avenue: no bats subcommand built a compiler at a commit (clone-repository, record-commit do other things).
# usage: tests/build-named/check.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPOSITORY=$2
. "$(dirname "$0")/../keep-on-fail.sh"
PROJECT=$(cd "$(dirname "$0")/../.." && pwd)
unset BATS_COMMIT BATS_REPOSITORY BATS_PATSOPT_MEM_MB BATS_SLOTS BATS_LOCK_DIR BATS_SLOT_HELD
fail() { echo "FAIL: $*" >&2; echo "--- stdout" >&2; cat "$TMP/out" >&2; echo "--- stderr" >&2; cat "$TMP/err" >&2; exit 1; }
git_in() { local d=$1; shift; git -C "$d" -c user.name=t -c user.email=t@example.com "$@"; }

# ---- a checkout of bats at a commit P
SRC=$TMP/bats-src
mkdir -p "$SRC"
cp -R "$PROJECT/bats.toml" "$PROJECT/bats.lock" "$PROJECT/src" "$SRC/"
for d in build bats_modules; do [ -d "$PROJECT/$d" ] && cp -R "$PROJECT/$d" "$SRC/$d"; done
printf 'build/\ndist/\nbats_modules/\n' > "$SRC/.gitignore"
git -C "$SRC" init -q -b main
git_in "$SRC" add -A
git_in "$SRC" commit -q -m source
P=$(git -C "$SRC" rev-parse HEAD)
named() { (cd "$1" && shift && "$BATS" build-named "$@") > "$TMP/out" 2> "$TMP/err"; status=$?; }

# ---- refusals, before anything is built
named "$SRC" --only nightly --repository "$REPOSITORY"
[ "$status" -eq 2 ] || fail "an unknown profile: status $status, wanted 2"
grep -qF "usage: bats build-named [--only debug|release] [--repository <dir>]" "$TMP/err" || fail "an unknown profile: no usage"
named "$SRC" --repository
[ "$status" -eq 2 ] || fail "a flag without its value: status $status, wanted 2"
echo "ok   arguments"
mkdir -p "$TMP/no-git"
named "$TMP/no-git" --only debug --repository "$REPOSITORY"
[ "$status" -eq 1 ] || fail "no git checkout: status $status, wanted 1"
grep -qF "git names no checked-out commit here" "$TMP/err" || fail "no git checkout: not said"
echo "ok   a directory git names no commit in is refused"
printf '(* not committed *)\n' > "$SRC/src/stray.bats"
named "$SRC" --only debug --repository "$REPOSITORY"
[ "$status" -eq 1 ] || fail "an untracked source: status $status, wanted 1"
grep -qF "the working tree differs from the checked-out commit" "$TMP/err" || fail "an untracked source: not said"
grep -qF "src/stray.bats" "$TMP/err" || fail "an untracked source: the file is not named"
rm "$SRC/src/stray.bats"
printf '\n' >> "$SRC/bats.toml"
named "$SRC" --only debug --repository "$REPOSITORY"
[ "$status" -eq 1 ] || fail "a changed tracked file: status $status, wanted 1"
git -C "$SRC" checkout -q -- bats.toml
[ ! -e "$SRC/dist/debug/bats.pin" ] || fail "a refused build left a record"
echo "ok   a working tree that differs from the commit is refused, and nothing is recorded"

# ---- the build: one call
named "$SRC" --only debug --repository "$REPOSITORY"
[ "$status" -eq 0 ] || fail "build-named: status $status"
grep -qxF "bats build-named: built from $P" "$TMP/out" || fail "stdout does not name the commit"
grep -qxF "bats build-named: dist/debug/bats.pin records the build" "$TMP/out" || fail "stdout does not name the record"
[ ! -e "$SRC/dist/release/bats.pin" ] || fail "--only debug recorded a release binary"
echo "ok   one call builds the compiler of the commit"

# ---- quire's pre-push check 3 (scripts/pre-push.py, check_compiler): the bats on PATH has bats.pin beside it,
# "<commit> <sha256>", the sha256 is the binary's and the commit is the pin
found=$(PATH="$SRC/dist/debug:$PATH" command -v bats)
found=$(cd "$(dirname "$found")" && pwd -P)/$(basename "$found")
record=$(dirname "$found")/bats.pin
[ -f "$record" ] || fail "no bats.pin beside $found"
read -r commit recorded extra < "$record"
[ -z "${extra:-}" ] || fail "bats.pin has more than two fields"
[ "$(wc -l < "$record")" -eq 1 ] || fail "bats.pin is not one line"
actual=$(sha256sum "$found" | cut -d' ' -f1)
[ "$recorded" = "$actual" ] || fail "bats.pin records $recorded, the binary is $actual"
[ "$commit" = "$P" ] || fail "bats.pin names $commit, the pin is $P"
echo "ok   pre-push check 3: bats.pin beside the binary names the commit and its sha256"

# ---- check-push's check 2: the binary knows it is built from P (with check 1 and 3 passing around it)
PKG=$TMP/package-repository
git -C "$TMP" init -q -b main package-repository
git_in "$PKG" commit -q --allow-empty -m empty
APP=$TMP/app
mkdir -p "$APP/.github"
git -C "$APP" init -q -b main
git -C "$PKG" rev-parse HEAD > "$APP/.github/repository-version"
printf '%s\n' "$P" > "$APP/.github/bats-version"
git_in "$APP" add -A
git_in "$APP" commit -q -m app
(cd "$APP" && BATS_PATSOPT_MEM_MB=4096 "$found" check-push --repository "$PKG") > "$TMP/out" 2> "$TMP/err" || fail "check-push with the named compiler"
[ "$(cat "$TMP/out")" = "bats check-push: ok (locks, compiler, memory)" ] || fail "check-push: not the all-good line"
# the control: the compiler that ran build-named (unnamed, or named for another commit) fails check 2 in the same app
if (cd "$APP" && BATS_PATSOPT_MEM_MB=4096 "$BATS" check-push --repository "$PKG") > "$TMP/out" 2> "$TMP/err"; then
  fail "the unnamed compiler passed check 2"
fi
grep -qF "bats check-push: check 2 (compiler) failed" "$TMP/err" || fail "the unnamed compiler did not fail check 2"
echo "ok   check-push check 2: the built binary knows its commit"

# ---- a second call of an unchanged checkout records the same
before=$(cat "$record")
named "$SRC" --only debug --repository "$REPOSITORY"
[ "$status" -eq 0 ] || fail "the second build-named: status $status"
[ "$(cat "$record")" = "$before" ] || fail "the second call recorded another line"
[ "$(sha256sum "$found" | cut -d' ' -f1)" = "$recorded" ] || fail "the second call left another binary"
echo "ok   a second call keeps the record"
