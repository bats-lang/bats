#!/bin/sh
# bats fixtures <dir>, a fixture that is a package (bats-lang/bats#543; the rule is in
# .claude/rules/fixtures.md, "package fixture"): a member with a bats.toml and one
# src/bin/<name>.bats and no snippet.bats is built against the project as uploaded to a
# scratch repository, and its expect is judged by the same matcher as a snippet's.
# Why this is a shell script: as tests/fixtures/list.sh and bless.sh (a bats test cannot plant a
# project and run the built bats in it; bats#284 is the open ticket for a driver in bats).
#
#  * an accept and a reject of the package form pass, beside a snippet fixture in the same directory;
#  * the second run serves both package fixtures from the memo, and judges the reject's expect again;
#  * a wrong expect, a fixture of two bins, and no repository each FAIL;
#  * --list-affected lists a package fixture for any path (fail closed);
#  * the project's files are as they were (the upload records a copy of them, not the checkout);
#  * --bless writes the reject's expect, which the next run passes.
#
# usage: tests/fixtures/package.sh <bats-binary> <repository-dir>
set -u
BATS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
REPO=${2:-}
. "$(dirname "$0")/../keep-on-fail.sh"
unset BATS_COMMIT BATS_COLD BATS_MEMO_DIR XDG_CACHE_HOME BATS_REPOSITORY
export BATS_CACHE_DIR=
fail() { echo "FAIL: $*" >&2; exit 1; }
[ -n "$REPO" ] && [ -d "$REPO" ] || fail "usage: package.sh <bats> <repository-dir>"
REPO=$(cd "$REPO" && pwd)
P=$TMP/proj
mkdir -p "$P/src" "$TMP/tmp"
export TMPDIR=$TMP/tmp
printf '[package]\nname = "fxpkg"\nkind = "lib"\nversion = "1.0.0"\n' > "$P/bats.toml"
printf '#include "share/atspre_staload.hats"\n\n#pub fn one (): int(1)\n\nimplement one () = 1\n\n(* end *)\n' > "$P/src/lib.bats"
FX=$P/fx
# pkg <accept|reject> <name> <the bin's text> [<expect text>]
pkg() {
  d=$FX/$1/$2; mkdir -p "$d/src/bin"
  printf '[package]\nname = "%s"\nkind = "bin"\n\n[dependencies]\n"fxpkg" = ""\n' "$2" > "$d/bats.toml"
  printf '%s\n' "$3" > "$d/src/bin/$2.bats"
  [ $# -lt 4 ] || printf '%s\n' "$4" > "$d/expect"
}
pkg accept uses-one '#include "share/atspre_staload.hats"
#use fxpkg as F

fn two (): int(2) = $F.one() + 1

implement main0 () = println! (two())'
pkg reject one-is-not-two '#include "share/atspre_staload.hats"
#use fxpkg as F

fn claim (): int(2) =
  $F.one()

implement main0 () = println! (claim())'
# a snippet fixture beside them
mkdir -p "$FX/accept/snippet-beside"
printf 'src/lib.bats\n' > "$FX/accept/snippet-beside/file"
printf '(* end *)\n' > "$FX/accept/snippet-beside/before"
printf 'fn g (x: int): int = x\n' > "$FX/accept/snippet-beside/snippet.bats"

MEMO=$TMP/memo
run() { # <log> args...: bats fixtures in the project, its status in $rc
  l=$1; shift
  (cd "$P" && "$BATS" fixtures fx --memo "$MEMO" --work "$TMP/work" "$@") > "$l" 2>&1; rc=$?
}
okline() { grep -q "^ok   $2 ([0-9]* s)" "$1" || { cat "$1"; fail "$3: no ok line for $2"; }; }
memoline() { grep -q "^ok   $2 (0 s) \[memo\]" "$1" || { cat "$1"; fail "$3: $2 not from the memo"; }; }
failed() { grep -q "^FAIL $2" "$1" || { cat "$1"; fail "$3: no FAIL line for $2"; }; }

# ---- --bless writes the reject's expect from the error at the bin's line 5
run "$TMP/b.log" --repository "$REPO" --bless --only reject/one-is-not-two
[ $rc = 0 ] || { cat "$TMP/b.log"; fail "bless: status $rc"; }
[ -f "$FX/reject/one-is-not-two/expect" ] || { cat "$TMP/b.log"; fail "bless wrote no expect"; }
head -2 "$FX/reject/one-is-not-two/expect" > "$TMP/head"
printf 'function claim\nline 5\n' | cmp -s - "$TMP/head" || { cat "$FX/reject/one-is-not-two/expect"; fail "bless: the expect does not name claim at line 5"; }
(cd "$P" && find . -type f ! -path ./fx/reject/one-is-not-two/expect | LC_ALL=C sort | xargs cat | cksum) > "$TMP/after.sum"
cp "$FX/reject/one-is-not-two/expect" "$TMP/expect.blessed"

# ---- a cold run: the accept, the reject and the snippet beside them pass
run "$TMP/c.log" --repository "$REPO" --cold
[ $rc = 0 ] || { cat "$TMP/c.log"; fail "cold: status $rc"; }
okline "$TMP/c.log" accept/uses-one "cold"
okline "$TMP/c.log" reject/one-is-not-two "cold"
okline "$TMP/c.log" accept/snippet-beside "cold"
grep -q '^fixtures: 3 ok, 0 failed$' "$TMP/c.log" || { cat "$TMP/c.log"; fail "cold: not 3 ok"; }

# ---- the next run serves both package fixtures from the memo
run "$TMP/w.log" --repository "$REPO"
[ $rc = 0 ] || { cat "$TMP/w.log"; fail "warm: status $rc"; }
memoline "$TMP/w.log" accept/uses-one "warm"
memoline "$TMP/w.log" reject/one-is-not-two "warm"

# ---- a wrong expect fails, from the memo too (the expect is judged at every run)
sed 's/^line 5$/line 4/' "$TMP/expect.blessed" > "$FX/reject/one-is-not-two/expect"
run "$TMP/x.log" --repository "$REPO"
[ $rc = 1 ] || { cat "$TMP/x.log"; fail "wrong expect: status $rc, not 1"; }
failed "$TMP/x.log" "reject/one-is-not-two: rejected, but not as its expect says: an error is at line 5 of its bin, not 4" "wrong line"
sed 's/^function claim$/function two/' "$TMP/expect.blessed" > "$FX/reject/one-is-not-two/expect"
run "$TMP/y.log" --repository "$REPO"
failed "$TMP/y.log" "reject/one-is-not-two: rejected, but not as its expect says: line 5 of its bin is not in two" "wrong function"
cp "$TMP/expect.blessed" "$FX/reject/one-is-not-two/expect"

# ---- an accept that does not build fails; a bin changed is not served from the memo
cp "$FX/accept/uses-one/src/bin/uses-one.bats" "$TMP/uses-one.bats"
sed 's/int(2) = \$F.one() + 1/int(3) = $F.one() + 1/' "$TMP/uses-one.bats" > "$FX/accept/uses-one/src/bin/uses-one.bats"
run "$TMP/a.log" --repository "$REPO" --only accept/uses-one
[ $rc = 1 ] || { cat "$TMP/a.log"; fail "broken accept: status $rc, not 1"; }
failed "$TMP/a.log" "accept/uses-one: should" "broken accept"
cp "$TMP/uses-one.bats" "$FX/accept/uses-one/src/bin/uses-one.bats"

# ---- a change to the project's source is not served from the memo
cp "$P/src/lib.bats" "$TMP/lib.bats"
sed 's/int(1)/int(2)/; s/= 1$/= 2/' "$TMP/lib.bats" > "$P/src/lib.bats"
run "$TMP/s.log" --repository "$REPO" --only accept/uses-one
[ $rc = 1 ] || { cat "$TMP/s.log"; fail "changed project: status $rc, not 1"; }
failed "$TMP/s.log" "accept/uses-one" "changed project"
cp "$TMP/lib.bats" "$P/src/lib.bats"

# ---- two bins fail
mkdir -p "$FX/accept/two-bins/src/bin"
cp "$FX/accept/uses-one/bats.toml" "$FX/accept/two-bins/bats.toml"
cp "$TMP/uses-one.bats" "$FX/accept/two-bins/src/bin/a.bats"
cp "$TMP/uses-one.bats" "$FX/accept/two-bins/src/bin/b.bats"
run "$TMP/t.log" --repository "$REPO" --only accept/two-bins
[ $rc = 1 ] || { cat "$TMP/t.log"; fail "two bins: status $rc, not 1"; }
failed "$TMP/t.log" "accept/two-bins" "two bins"
rm -r "$FX/accept/two-bins"

# ---- no repository fails, and says what it needs
run "$TMP/n.log" --only accept/uses-one --cold
[ $rc = 1 ] || { cat "$TMP/n.log"; fail "no repository: status $rc, not 1"; }
failed "$TMP/n.log" "accept/uses-one" "no repository"
grep -q 'needs the package repository' "$TMP/n.log" || { cat "$TMP/n.log"; fail "no repository: not said"; }

# ---- --list-affected lists a package fixture for any path (fail closed)
run "$TMP/l.log" --repository "$REPO" --list-affected README.md
grep -qx 'accept/uses-one' "$TMP/l.log" && grep -qx 'reject/one-is-not-two' "$TMP/l.log" || { cat "$TMP/l.log"; fail "list-affected: a package fixture not listed"; }

# ---- the project is as it was, but for the blessed expect
(cd "$P" && find . -type f ! -path ./fx/reject/one-is-not-two/expect | LC_ALL=C sort | xargs cat | cksum) > "$TMP/end.sum"
cmp -s "$TMP/after.sum" "$TMP/end.sum" || fail "the project's files changed"
[ ! -e "$P/build/upload" ] && [ ! -e "$P/docs" ] || fail "the upload wrote into the project"
echo "ok"
